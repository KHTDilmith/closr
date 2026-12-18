//! Team / Enterprise **managed policy** engine.
//!
//! Personal installs never see any of this: with no `admin_pubkey.hex` in the config directory the
//! device is [`PolicyStatus::Unmanaged`] and every check is a no-op.
//!
//! A device becomes *managed* when IT drops two files into its config directory:
//!
//! * `admin_pubkey.hex`      - 64 hex chars, the organisation's Ed25519 admin public key
//! * `managed_policy.json`   - a [`SignedPolicy`] produced by `closr policy-sign`
//!
//! Security properties:
//! * **Signed** - the policy is an Ed25519 signature over the exact JSON bytes; users cannot edit it.
//! * **Fail-closed** - a missing / tampered / malformed policy on a managed device *locks* incoming
//!   transfers instead of silently falling back to "allow everything".
//! * **Anti-rollback** - every policy carries a monotonically increasing `serial`; the highest serial
//!   ever seen is persisted in `policy_state.json` and older policies are rejected.

use crate::error::BesideError;
use crate::identity::license::{decode_hex, encode_hex};
use ring::signature::{Ed25519KeyPair, UnparsedPublicKey, ED25519};
use serde::{Deserialize, Serialize};
use std::path::Path;
use std::time::{SystemTime, UNIX_EPOCH};

const POLICY_SIGNING_PREFIX: &[u8] = b"CLOSR-POLICY-v1:";
pub const ADMIN_PUBKEY_FILE: &str = "admin_pubkey.hex";
pub const MANAGED_POLICY_FILE: &str = "managed_policy.json";
pub const POLICY_STATE_FILE: &str = "policy_state.json";

/// A daily window (in minutes since midnight at `utc_offset_minutes`) during which incoming
/// transfers are refused. `start == end` means "no quiet hours". `start > end` wraps midnight.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct QuietHours {
    pub start_minute: u32,
    pub end_minute: u32,
    #[serde(default)]
    pub utc_offset_minutes: i32,
}

impl QuietHours {
    pub fn contains(&self, unix_secs: u64) -> bool {
        if self.start_minute == self.end_minute {
            return false;
        }
        let local = unix_secs as i64 + self.utc_offset_minutes as i64 * 60;
        let minute = (local.rem_euclid(86_400) / 60) as u32;
        if self.start_minute < self.end_minute {
            minute >= self.start_minute && minute < self.end_minute
        } else {
            minute >= self.start_minute || minute < self.end_minute
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields, default)]
pub struct TransferPolicy {
    pub org_name: String,
    /// Monotonic policy revision (anti-rollback).
    pub serial: u64,
    pub max_file_size_bytes: Option<u64>,
    pub max_files_per_transfer: Option<u32>,
    pub max_total_bytes_per_transfer: Option<u64>,
    /// Extensions (no dot, case-insensitive) that are always refused, e.g. `["exe","scr","bat"]`.
    pub blocked_extensions: Vec<String>,
    /// When non-empty, ONLY these extensions are accepted.
    pub allowed_extensions: Vec<String>,
    /// When non-empty, only these SPKI fingerprints may send to this device.
    pub allowed_peer_fingerprints: Vec<String>,
    pub allow_text: bool,
    pub max_text_chars: Option<usize>,
    /// Setting this to `false` forces a human to approve every transfer.
    pub allow_auto_accept: bool,
    pub quiet_hours: Option<QuietHours>,
}

impl Default for TransferPolicy {
    fn default() -> Self {
        Self {
            org_name: String::new(),
            serial: 0,
            max_file_size_bytes: None,
            max_files_per_transfer: None,
            max_total_bytes_per_transfer: None,
            blocked_extensions: Vec::new(),
            allowed_extensions: Vec::new(),
            allowed_peer_fingerprints: Vec::new(),
            allow_text: true,
            max_text_chars: None,
            allow_auto_accept: true,
            quiet_hours: None,
        }
    }
}

/// Why an incoming transfer was refused. `code` is stable and machine-readable (audit logs / UI).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PolicyViolation {
    pub code: &'static str,
    pub message: String,
}

impl std::fmt::Display for PolicyViolation {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "[{}] {}", self.code, self.message)
    }
}

fn violation(code: &'static str, message: impl Into<String>) -> PolicyViolation {
    PolicyViolation {
        code,
        message: message.into(),
    }
}

fn normalized_extension(name: &str) -> String {
    let base = name.rsplit('/').next().unwrap_or(name);
    match base.rfind('.') {
        Some(i) if i > 0 && i + 1 < base.len() => base[i + 1..].trim().to_ascii_lowercase(),
        _ => String::new(),
    }
}

fn normalize_list(list: &[String]) -> Vec<String> {
    list.iter()
        .map(|e| e.trim().trim_start_matches('.').to_ascii_lowercase())
        .filter(|e| !e.is_empty())
        .collect()
}

pub fn now_unix_secs() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_secs()
}

impl TransferPolicy {
    /// Structural validation performed when a policy is signed and when it is loaded.
    pub fn validate(&self) -> Result<(), BesideError> {
        if let Some(q) = &self.quiet_hours {
            if q.start_minute >= 1440 || q.end_minute >= 1440 || q.utc_offset_minutes.abs() > 14 * 60 {
                return Err(BesideError::Transfer(
                    "quiet_hours values out of range (0..1439 minutes, offset within +/-14h)".into(),
                ));
            }
        }
        for fp in &self.allowed_peer_fingerprints {
            let f = fp.trim();
            if f.len() != 64 || !f.chars().all(|c| c.is_ascii_hexdigit()) {
                return Err(BesideError::Transfer(format!(
                    "allowed_peer_fingerprints entry '{}' is not a 64-char hex SHA-256 fingerprint",
                    fp
                )));
            }
        }
        if self.max_file_size_bytes == Some(0) || self.max_files_per_transfer == Some(0) {
            return Err(BesideError::Transfer(
                "size / count limits of 0 would block every transfer; use allowed_peer_fingerprints instead"
                    .into(),
            ));
        }
        Ok(())
    }

    pub fn check_peer(&self, peer_fingerprint: &str, unix_secs: u64) -> Result<(), PolicyViolation> {
        if let Some(q) = &self.quiet_hours {
            if q.contains(unix_secs) {
                return Err(violation(
                    "QUIET_HOURS",
                    "Incoming transfers are disabled during organisation quiet hours",
                ));
            }
        }
        let allow = normalize_list(&self.allowed_peer_fingerprints);
        if !allow.is_empty() && !allow.contains(&peer_fingerprint.trim().to_ascii_lowercase()) {
            return Err(violation(
                "PEER_NOT_ALLOWED",
                "This device is not on the organisation's allowed sender list",
            ));
        }
        Ok(())
    }

    fn check_extension(&self, name: &str) -> Result<(), PolicyViolation> {
        let ext = normalized_extension(name);
        if normalize_list(&self.blocked_extensions).contains(&ext) {
            return Err(violation(
                "EXTENSION_BLOCKED",
                format!("Files of type '.{}' are blocked by policy", ext),
            ));
        }
        let allow = normalize_list(&self.allowed_extensions);
        if !allow.is_empty() && !allow.contains(&ext) {
            return Err(violation(
                "EXTENSION_NOT_ALLOWED",
                format!("Only {} files are allowed by policy", allow.join(", ")),
            ));
        }
        Ok(())
    }

    pub fn check_file(
        &self,
        peer_fingerprint: &str,
        file_name: &str,
        size: u64,
        unix_secs: u64,
    ) -> Result<(), PolicyViolation> {
        self.check_peer(peer_fingerprint, unix_secs)?;
        self.check_extension(file_name)?;
        if let Some(max) = self.max_file_size_bytes {
            if size > max {
                return Err(violation(
                    "FILE_TOO_LARGE",
                    format!("File is {} bytes; the policy limit is {} bytes", size, max),
                ));
            }
        }
        if let Some(max) = self.max_total_bytes_per_transfer {
            if size > max {
                return Err(violation("TRANSFER_TOO_LARGE", "Transfer exceeds the policy size limit"));
            }
        }
        Ok(())
    }

    /// `entries` = `(relative_path, size_bytes)` for every file in a batch manifest.
    pub fn check_batch(
        &self,
        peer_fingerprint: &str,
        entries: &[(String, u64)],
        unix_secs: u64,
    ) -> Result<(), PolicyViolation> {
        self.check_peer(peer_fingerprint, unix_secs)?;
        if let Some(max) = self.max_files_per_transfer {
            if entries.len() as u64 > max as u64 {
                return Err(violation(
                    "TOO_MANY_FILES",
                    format!("{} files offered; the policy limit is {}", entries.len(), max),
                ));
            }
        }
        let mut total: u64 = 0;
        for (name, size) in entries {
            self.check_extension(name)?;
            if let Some(max) = self.max_file_size_bytes {
                if *size > max {
                    return Err(violation(
                        "FILE_TOO_LARGE",
                        format!("'{}' is {} bytes; the policy limit is {} bytes", name, size, max),
                    ));
                }
            }
            total = total.saturating_add(*size);
        }
        if let Some(max) = self.max_total_bytes_per_transfer {
            if total > max {
                return Err(violation("TRANSFER_TOO_LARGE", "Batch exceeds the policy size limit"));
            }
        }
        Ok(())
    }

    pub fn check_text(
        &self,
        peer_fingerprint: &str,
        chars: usize,
        unix_secs: u64,
    ) -> Result<(), PolicyViolation> {
        self.check_peer(peer_fingerprint, unix_secs)?;
        if !self.allow_text {
            return Err(violation("TEXT_BLOCKED", "Text / clipboard messages are disabled by policy"));
        }
        if let Some(max) = self.max_text_chars {
            if chars > max {
                return Err(violation(
                    "TEXT_TOO_LONG",
                    format!("Message has {} characters; the policy limit is {}", chars, max),
                ));
            }
        }
        Ok(())
    }
}

/// A policy plus the admin signature over its exact JSON bytes.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct SignedPolicy {
    pub policy_json: String,
    pub signature_hex: String,
}

fn signing_message(policy_json: &str) -> Vec<u8> {
    let mut m = POLICY_SIGNING_PREFIX.to_vec();
    m.extend_from_slice(policy_json.as_bytes());
    m
}

/// Signs `policy` with a 32-byte Ed25519 admin seed (64 hex chars).
pub fn sign_policy(admin_seed_hex: &str, policy: &TransferPolicy) -> Result<SignedPolicy, BesideError> {
    policy.validate()?;
    let seed = decode_hex(admin_seed_hex)
        .filter(|s| s.len() == 32)
        .ok_or_else(|| BesideError::Transfer("Admin seed must be 64 hex characters".into()))?;
    let kp = Ed25519KeyPair::from_seed_unchecked(&seed)
        .map_err(|_| BesideError::Transfer("Invalid Ed25519 admin seed".into()))?;
    let policy_json = serde_json::to_string(policy)
        .map_err(|e| BesideError::Transfer(format!("Policy serialization failed: {}", e)))?;
    let sig = kp.sign(&signing_message(&policy_json));
    Ok(SignedPolicy {
        policy_json,
        signature_hex: encode_hex(sig.as_ref()),
    })
}

/// Verifies the signature and returns the parsed, validated policy.
pub fn verify_signed_policy(
    signed: &SignedPolicy,
    admin_public_key: &[u8; 32],
) -> Result<TransferPolicy, BesideError> {
    let sig = decode_hex(&signed.signature_hex)
        .filter(|s| s.len() == 64)
        .ok_or_else(|| BesideError::Transfer("Policy signature must be 128 hex characters".into()))?;
    UnparsedPublicKey::new(&ED25519, admin_public_key)
        .verify(&signing_message(&signed.policy_json), &sig)
        .map_err(|_| BesideError::Transfer("Policy signature verification failed".into()))?;
    let policy: TransferPolicy = serde_json::from_str(&signed.policy_json)
        .map_err(|e| BesideError::Transfer(format!("Invalid policy JSON: {}", e)))?;
    policy.validate()?;
    Ok(policy)
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum PolicyStatus {
    /// Personal device: no organisation, nothing is enforced.
    Unmanaged,
    /// Organisation policy verified and active.
    Managed(TransferPolicy),
    /// Device is enrolled but the policy is missing / invalid / rolled back: incoming transfers are refused.
    Locked(String),
}

impl PolicyStatus {
    pub fn is_managed(&self) -> bool {
        !matches!(self, PolicyStatus::Unmanaged)
    }

    fn locked_violation(reason: &str) -> PolicyViolation {
        violation(
            "POLICY_LOCKED",
            format!("Managed device is locked until a valid policy is installed: {}", reason),
        )
    }

    pub fn evaluate_file(&self, peer_fp: &str, name: &str, size: u64, now: u64) -> Result<(), PolicyViolation> {
        match self {
            PolicyStatus::Unmanaged => Ok(()),
            PolicyStatus::Managed(p) => p.check_file(peer_fp, name, size, now),
            PolicyStatus::Locked(r) => Err(Self::locked_violation(r)),
        }
    }

    pub fn evaluate_batch(&self, peer_fp: &str, entries: &[(String, u64)], now: u64) -> Result<(), PolicyViolation> {
        match self {
            PolicyStatus::Unmanaged => Ok(()),
            PolicyStatus::Managed(p) => p.check_batch(peer_fp, entries, now),
            PolicyStatus::Locked(r) => Err(Self::locked_violation(r)),
        }
    }

    pub fn evaluate_text(&self, peer_fp: &str, chars: usize, now: u64) -> Result<(), PolicyViolation> {
        match self {
            PolicyStatus::Unmanaged => Ok(()),
            PolicyStatus::Managed(p) => p.check_text(peer_fp, chars, now),
            PolicyStatus::Locked(r) => Err(Self::locked_violation(r)),
        }
    }

    /// Whether zero-click auto-accept may be used on this device.
    pub fn auto_accept_allowed(&self) -> bool {
        match self {
            PolicyStatus::Unmanaged => true,
            PolicyStatus::Managed(p) => p.allow_auto_accept,
            PolicyStatus::Locked(_) => false,
        }
    }
}

/// Loads the managed policy for `config_dir` (see module docs for the enrolment files).
pub fn load_managed_policy(config_dir: &Path) -> PolicyStatus {
    let key_path = config_dir.join(ADMIN_PUBKEY_FILE);
    if !key_path.exists() {
        return PolicyStatus::Unmanaged;
    }

    let admin_key: [u8; 32] = match std::fs::read_to_string(&key_path)
        .ok()
        .and_then(|s| decode_hex(s.trim()))
        .and_then(|v| <[u8; 32]>::try_from(v).ok())
    {
        Some(k) => k,
        None => return PolicyStatus::Locked("admin_pubkey.hex is not a valid 32-byte hex key".into()),
    };

    let raw = match std::fs::read_to_string(config_dir.join(MANAGED_POLICY_FILE)) {
        Ok(r) => r,
        Err(_) => return PolicyStatus::Locked("no managed_policy.json installed".into()),
    };
    let signed: SignedPolicy = match serde_json::from_str(&raw) {
        Ok(s) => s,
        Err(e) => return PolicyStatus::Locked(format!("managed_policy.json is malformed: {}", e)),
    };
    let policy = match verify_signed_policy(&signed, &admin_key) {
        Ok(p) => p,
        Err(e) => return PolicyStatus::Locked(e.to_string()),
    };

    // Anti-rollback
    let state_path = config_dir.join(POLICY_STATE_FILE);
    let last_serial = std::fs::read_to_string(&state_path)
        .ok()
        .and_then(|s| serde_json::from_str::<serde_json::Value>(&s).ok())
        .and_then(|v| v.get("serial").and_then(|s| s.as_u64()))
        .unwrap_or(0);
    if policy.serial < last_serial {
        return PolicyStatus::Locked(format!(
            "policy serial {} is older than the last installed serial {} (rollback refused)",
            policy.serial, last_serial
        ));
    }
    if policy.serial > last_serial {
        let _ = crate::identity::write_private_file_atomic(
            &state_path,
            format!("{{\"serial\":{}}}", policy.serial).as_bytes(),
        );
    }
    PolicyStatus::Managed(policy)
}

#[cfg(test)]
mod tests {
    use super::*;
    use tempfile::tempdir;

    const SEED: &str = "0000000000000000000000000000000000000000000000000000000000000000";
    const PUB_HEX: &str = "3b6a27bcceb6a42d62a3a8d02a6f0d73653215771de243a63ac048a18b59da29";
    const FP: &str = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";

    fn strict() -> TransferPolicy {
        TransferPolicy {
            org_name: "Acme".into(),
            serial: 5,
            max_file_size_bytes: Some(10_000),
            max_files_per_transfer: Some(3),
            blocked_extensions: vec![".EXE".into(), "bat".into()],
            ..Default::default()
        }
    }

    #[test]
    fn blocks_extension_case_insensitive_and_size() {
        let p = strict();
        assert_eq!(p.check_file(FP, "Setup.ExE", 10, 0).unwrap_err().code, "EXTENSION_BLOCKED");
        assert_eq!(p.check_file(FP, "a.txt", 20_000, 0).unwrap_err().code, "FILE_TOO_LARGE");
        assert!(p.check_file(FP, "a.txt", 100, 0).is_ok());
    }

    #[test]
    fn allowlist_and_batch_limits() {
        let mut p = strict();
        p.allowed_extensions = vec!["pdf".into()];
        assert_eq!(p.check_file(FP, "a.png", 1, 0).unwrap_err().code, "EXTENSION_NOT_ALLOWED");
        let entries: Vec<(String, u64)> = (0..4).map(|i| (format!("d/{}.pdf", i), 1)).collect();
        assert_eq!(p.check_batch(FP, &entries, 0).unwrap_err().code, "TOO_MANY_FILES");
        assert!(p.check_batch(FP, &entries[..2], 0).is_ok());
    }

    #[test]
    fn peer_allowlist_text_and_quiet_hours() {
        let mut p = strict();
        p.allowed_peer_fingerprints = vec![FP.to_uppercase()];
        assert!(p.check_peer(FP, 0).is_ok());
        assert_eq!(p.check_peer(&"b".repeat(64), 0).unwrap_err().code, "PEER_NOT_ALLOWED");
        p.allow_text = false;
        assert_eq!(p.check_text(FP, 3, 0).unwrap_err().code, "TEXT_BLOCKED");

        // 22:00 -> 06:00 UTC wraps midnight
        let q = QuietHours { start_minute: 22 * 60, end_minute: 6 * 60, utc_offset_minutes: 0 };
        assert!(q.contains(23 * 3600));
        assert!(q.contains(3 * 3600));
        assert!(!q.contains(12 * 3600));
        let none = QuietHours { start_minute: 5, end_minute: 5, utc_offset_minutes: 0 };
        assert!(!none.contains(5 * 60));
    }

    #[test]
    fn sign_verify_roundtrip_and_tamper_detection() {
        let pk: [u8; 32] = decode_hex(PUB_HEX).unwrap().try_into().unwrap();
        let signed = sign_policy(SEED, &strict()).unwrap();
        assert_eq!(verify_signed_policy(&signed, &pk).unwrap(), strict());

        let mut tampered = signed.clone();
        tampered.policy_json = tampered.policy_json.replace("10000", "99999999");
        assert!(verify_signed_policy(&tampered, &pk).is_err());

        let wrong_key = [7u8; 32];
        assert!(verify_signed_policy(&signed, &wrong_key).is_err());
    }

    #[test]
    fn invalid_policy_cannot_be_signed() {
        let mut p = strict();
        p.max_file_size_bytes = Some(0);
        assert!(sign_policy(SEED, &p).is_err());
        let mut p = strict();
        p.allowed_peer_fingerprints = vec!["nothex".into()];
        assert!(sign_policy(SEED, &p).is_err());
    }

    #[test]
    fn unmanaged_by_default_and_managed_when_enrolled() {
        let dir = tempdir().unwrap();
        assert_eq!(load_managed_policy(dir.path()), PolicyStatus::Unmanaged);

        std::fs::write(dir.path().join(ADMIN_PUBKEY_FILE), PUB_HEX).unwrap();
        // enrolled but no policy => fail closed
        assert!(matches!(load_managed_policy(dir.path()), PolicyStatus::Locked(_)));

        let signed = sign_policy(SEED, &strict()).unwrap();
        std::fs::write(dir.path().join(MANAGED_POLICY_FILE), serde_json::to_string(&signed).unwrap()).unwrap();
        let st = load_managed_policy(dir.path());
        assert!(matches!(st, PolicyStatus::Managed(_)));
        assert!(st.evaluate_file(FP, "x.exe", 1, 0).is_err());
        assert!(st.evaluate_file(FP, "x.txt", 1, 0).is_ok());
    }

    #[test]
    fn tampered_file_locks_device_and_rollback_is_refused() {
        let dir = tempdir().unwrap();
        std::fs::write(dir.path().join(ADMIN_PUBKEY_FILE), PUB_HEX).unwrap();

        let mut p9 = strict();
        p9.serial = 9;
        let s9 = sign_policy(SEED, &p9).unwrap();
        std::fs::write(dir.path().join(MANAGED_POLICY_FILE), serde_json::to_string(&s9).unwrap()).unwrap();
        assert!(matches!(load_managed_policy(dir.path()), PolicyStatus::Managed(_)));

        // Attacker swaps in an older, genuinely signed (more permissive) policy
        let p2 = TransferPolicy { serial: 2, ..Default::default() };
        let s2 = sign_policy(SEED, &p2).unwrap();
        std::fs::write(dir.path().join(MANAGED_POLICY_FILE), serde_json::to_string(&s2).unwrap()).unwrap();
        match load_managed_policy(dir.path()) {
            PolicyStatus::Locked(r) => assert!(r.contains("rollback")),
            other => panic!("expected lock, got {:?}", other),
        }
        let locked = load_managed_policy(dir.path());
        assert_eq!(locked.evaluate_text(FP, 1, 0).unwrap_err().code, "POLICY_LOCKED");
        assert!(!locked.auto_accept_allowed());

        // Garbage policy => locked as well
        std::fs::write(dir.path().join(MANAGED_POLICY_FILE), "{not json").unwrap();
        assert!(matches!(load_managed_policy(dir.path()), PolicyStatus::Locked(_)));
    }

    #[test]
    fn unknown_policy_fields_are_rejected() {
        let r: Result<TransferPolicy, _> = serde_json::from_str(r#"{"max_file_size":5}"#);
        assert!(r.is_err(), "typos in a security policy must not be silently ignored");
    }
}
