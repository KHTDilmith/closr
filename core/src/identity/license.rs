use crate::error::BesideError;
use crate::identity::load_or_generate_device_identity;
use ring::signature::{Ed25519KeyPair, KeyPair, UnparsedPublicKey, ED25519};
use serde::{Deserialize, Serialize};
use std::fmt::Write as _;
use std::path::Path;
use std::time::{SystemTime, UNIX_EPOCH};

/// Embedded 32-byte Ed25519 Vendor Public Key for Beside Pro offline license verification.
/// Private seed is stored exclusively in Cloudflare Worker Secrets (`VENDOR_PRIVATE_KEY_SEED_HEX`)
/// and local `.env.production.local` (untracked).
pub const VENDOR_PUBLIC_KEY_BYTES: [u8; 32] = [
    0xae, 0xfd, 0x7e, 0xc8, 0x52, 0x5f, 0xd5, 0x73, 0xbb, 0x0d, 0x7f, 0x04, 0x6e, 0x46, 0x09, 0x3a,
    0x5f, 0x1b, 0x9f, 0x17, 0xbe, 0x71, 0xbd, 0xd7, 0x2f, 0x03, 0x63, 0xb7, 0xa1, 0xf5, 0x15, 0x55,
];

/// Deterministic RFC 8032 test public key (its private seed is the all-zero seed and is therefore
/// PUBLIC KNOWLEDGE). It is accepted ONLY in unit tests or when the explicit, opt-in
/// `test-license-key` Cargo feature is enabled. It is NEVER accepted merely because
/// `debug_assertions` is on (previous behaviour let anyone forge Pro certificates on debug builds).
#[cfg(any(test, feature = "test-license-key"))]
pub const TEST_VENDOR_PUBLIC_KEY_BYTES: [u8; 32] = [
    0x3b, 0x6a, 0x27, 0xbc, 0xce, 0xb6, 0xa4, 0x2d, 0x62, 0xa3, 0xa8, 0xd0, 0x2a, 0x6f, 0x0d, 0x73,
    0x65, 0x32, 0x15, 0x77, 0x1d, 0xe2, 0x43, 0xa6, 0x3a, 0xc0, 0x48, 0xa1, 0x8b, 0x59, 0xda, 0x29,
];

/// Free-tier limits enforced by both Rust Core and Flutter UI.
pub const FREE_MAX_FILE_SIZE_BYTES: u64 = 1_048_576; // 1 MB
pub const FREE_MAX_FILES_PER_TRANSFER: usize = 1;
pub const FREE_MAX_TEXT_CHARS: usize = 40;
pub const FREE_MAX_TRUSTED_DEVICES: usize = 1;
pub const FREE_MAX_RECIPIENTS_PER_TRANSFER: usize = 1;
pub const FREE_MAX_DEVICE_GROUPS: usize = 0;

/// Offline grace period (14 days in seconds) during which an expired license certificate
/// remains valid offline before falling back to Beside Free.
pub const OFFLINE_GRACE_PERIOD_SECS: u64 = 14 * 86_400;

/// Offline Ed25519-signed Pro license certificate stored in `<config_dir>/pro_license.json`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ProLicenseCert {
    pub license_id: String,
    pub device_fingerprint: String,
    pub tier: String,
    pub issued_at: u64,
    pub expires_at: Option<u64>,
    pub signature_hex: String,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum LicenseStatus {
    Free,
    Pro(ProLicenseCert),
}

impl ProLicenseCert {
    /// Returns the canonical byte string signed by the Vendor Ed25519 private key:
    /// `b"BESIDE-LICENSE-v1:<license_id>:<device_fingerprint>:<tier>:<issued_at>:<expires_at_or_0>"`
    pub fn canonical_message(&self) -> Vec<u8> {
        let expires = self.expires_at.unwrap_or(0);
        // Legacy-compatible wire/signature prefix — must not be renamed (existing Ed25519 certs & v0.3.0 worker signatures).
        format!(
            "BESIDE-LICENSE-v1:{}:{}:{}:{}:{}",
            self.license_id.trim(),
            self.device_fingerprint.trim().to_lowercase(),
            self.tier.trim().to_lowercase(),
            self.issued_at,
            expires
        )
        .into_bytes()
    }

    /// Verifies the Ed25519 signature and device binding against the given vendor public key
    /// and local device SPKI fingerprint.
    pub fn verify_with_public_key(
        &self,
        local_device_fingerprint: &str,
        vendor_public_key: &[u8; 32],
        now_unix_secs: u64,
    ) -> Result<(), BesideError> {
        if self.tier.trim().to_lowercase() != "pro" {
            return Err(BesideError::Transfer(format!(
                "Invalid license tier '{}': expected 'pro'",
                self.tier
            )));
        }

        if self.license_id.trim().is_empty() {
            return Err(BesideError::Transfer("License ID cannot be empty".into()));
        }
        // The canonical signed message is ':'-delimited; reject IDs that could blur field boundaries.
        if self.license_id.contains(':') || self.license_id.chars().any(|c| c.is_control()) {
            return Err(BesideError::Transfer(
                "License ID contains forbidden characters".into(),
            ));
        }

        let cert_fp = self.device_fingerprint.trim().to_lowercase();
        let local_fp = local_device_fingerprint.trim().to_lowercase();
        if cert_fp.len() != 64
            || !crate::crypto::constant_time_eq(cert_fp.as_bytes(), local_fp.as_bytes())
        {
            return Err(BesideError::Transfer(
                "License certificate is bound to a different device fingerprint".into(),
            ));
        }

        if let Some(exp) = self.expires_at {
            if exp > 0 && now_unix_secs > exp.saturating_add(OFFLINE_GRACE_PERIOD_SECS) {
                return Err(BesideError::Transfer(
                    "Pro license certificate has expired".into(),
                ));
            }
        }

        let sig_bytes = decode_hex(&self.signature_hex).ok_or_else(|| {
            BesideError::Transfer("Invalid hex encoding in license signature".into())
        })?;
        if sig_bytes.len() != 64 {
            return Err(BesideError::Transfer(
                "Ed25519 signature must be 64 bytes (128 hex chars)".into(),
            ));
        }

        let canonical = self.canonical_message();
        let pub_key = UnparsedPublicKey::new(&ED25519, vendor_public_key);
        pub_key.verify(&canonical, &sig_bytes).map_err(|_| {
            BesideError::Transfer(
                "Cryptographic Ed25519 signature verification failed for Pro license".into(),
            )
        })?;

        Ok(())
    }

    /// Verifies the certificate using the embedded `VENDOR_PUBLIC_KEY_BYTES` and current system time.
    pub fn verify(&self, local_device_fingerprint: &str) -> Result<(), BesideError> {
        let now = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap_or_default()
            .as_secs();
        let res =
            self.verify_with_public_key(local_device_fingerprint, &VENDOR_PUBLIC_KEY_BYTES, now);
        #[cfg(any(test, feature = "test-license-key"))]
        if res.is_err() {
            return self.verify_with_public_key(
                local_device_fingerprint,
                &TEST_VENDOR_PUBLIC_KEY_BYTES,
                now,
            );
        }
        res
    }
}

/// Signs a `ProLicenseCert` using a 32-byte Ed25519 private seed (64 hex chars).
pub fn sign_pro_license_cert(
    vendor_private_seed_hex: &str,
    license_id: &str,
    device_fingerprint: &str,
    issued_at: u64,
    expires_at: Option<u64>,
) -> Result<ProLicenseCert, BesideError> {
    let seed_bytes = decode_hex(vendor_private_seed_hex)
        .ok_or_else(|| BesideError::Transfer("Invalid vendor private seed hex".into()))?;
    if seed_bytes.len() != 32 {
        return Err(BesideError::Transfer(
            "Vendor Ed25519 private seed must be 32 bytes (64 hex characters)".into(),
        ));
    }

    let keypair = Ed25519KeyPair::from_seed_unchecked(&seed_bytes).map_err(|_| {
        BesideError::Transfer("Failed to construct Ed25519KeyPair from seed".into())
    })?;

    let mut cert = ProLicenseCert {
        license_id: license_id.trim().to_string(),
        device_fingerprint: device_fingerprint.trim().to_lowercase(),
        tier: "pro".to_string(),
        issued_at,
        expires_at,
        signature_hex: String::new(),
    };

    let msg = cert.canonical_message();
    let sig = keypair.sign(&msg);
    cert.signature_hex = encode_hex(sig.as_ref());
    Ok(cert)
}

/// Generates a random 32-byte Ed25519 vendor seed and returns `(private_seed_hex, public_key_hex, public_key_rust_array_str)`.
pub fn generate_vendor_keypair() -> Result<(String, String, String), BesideError> {
    use ring::rand::{SecureRandom, SystemRandom};
    let rng = SystemRandom::new();
    let mut seed = [0u8; 32];
    rng.fill(&mut seed)
        .map_err(|_| BesideError::Transfer("Failed to generate random vendor seed".into()))?;
    let keypair = Ed25519KeyPair::from_seed_unchecked(&seed)
        .map_err(|_| BesideError::Transfer("Failed to derive Ed25519 keypair".into()))?;
    let pub_bytes = keypair.public_key().as_ref();

    let priv_hex = encode_hex(&seed);
    let pub_hex = encode_hex(pub_bytes);
    let mut rust_arr = String::from("[\n    ");
    for (i, b) in pub_bytes.iter().enumerate() {
        let _ = write!(&mut rust_arr, "0x{:02x}, ", b);
        if i == 15 {
            rust_arr.push_str("\n    ");
        }
    }
    rust_arr.push_str("\n]");

    Ok((priv_hex, pub_hex, rust_arr))
}

/// Derives the 32-byte Ed25519 public key from a 32-byte private seed hex.
pub fn derive_vendor_public_key(vendor_private_seed_hex: &str) -> Result<[u8; 32], BesideError> {
    let seed_bytes = decode_hex(vendor_private_seed_hex)
        .ok_or_else(|| BesideError::Transfer("Invalid vendor private seed hex".into()))?;
    if seed_bytes.len() != 32 {
        return Err(BesideError::Transfer(
            "Vendor Ed25519 private seed must be 32 bytes (64 hex characters)".into(),
        ));
    }
    let keypair = Ed25519KeyPair::from_seed_unchecked(&seed_bytes).map_err(|_| {
        BesideError::Transfer("Failed to construct Ed25519KeyPair from seed".into())
    })?;
    let mut out = [0u8; 32];
    out.copy_from_slice(keypair.public_key().as_ref());
    Ok(out)
}

/// Path to `pro_license.json` inside `config_dir`.
pub fn license_file_path(config_dir: &Path) -> std::path::PathBuf {
    config_dir.join("pro_license.json")
}

/// Loads and cryptographically verifies the local `pro_license.json` in `config_dir`
/// against the local device's SPKI fingerprint.
pub fn verify_local_pro_license(config_dir: &Path) -> LicenseStatus {
    let path = license_file_path(config_dir);
    if !path.exists() {
        return LicenseStatus::Free;
    }

    let content = match std::fs::read_to_string(&path) {
        Ok(c) => c,
        Err(_) => return LicenseStatus::Free,
    };

    let cert: ProLicenseCert = match serde_json::from_str(&content) {
        Ok(c) => c,
        Err(_) => return LicenseStatus::Free,
    };

    let dev_cert = match load_or_generate_device_identity(config_dir, "Beside Device") {
        Ok(d) => d,
        Err(_) => return LicenseStatus::Free,
    };

    if cert.verify(&dev_cert.fingerprint).is_ok() {
        LicenseStatus::Pro(cert)
    } else {
        LicenseStatus::Free
    }
}

static STORE_PRO_UNLOCKED: std::sync::atomic::AtomicBool =
    std::sync::atomic::AtomicBool::new(false);

/// Sets the in-process Microsoft Store Pro entitlement flag.
pub fn set_store_pro_unlocked_flag(unlocked: bool) {
    STORE_PRO_UNLOCKED.store(unlocked, std::sync::atomic::Ordering::SeqCst);
}

/// Returns the current value of the in-process Microsoft Store Pro entitlement flag.
pub fn is_store_pro_unlocked_flag() -> bool {
    STORE_PRO_UNLOCKED.load(std::sync::atomic::Ordering::SeqCst)
}

/// Returns `true` if Pro is unlocked (`STORE_PRO_UNLOCKED` under feature `store`,
/// or a valid `pro_license.json` in `config_dir` otherwise).
pub fn is_pro_unlocked(config_dir: &Path) -> bool {
    #[cfg(feature = "store")]
    {
        let _ = config_dir;
        is_store_pro_unlocked_flag()
    }
    #[cfg(not(feature = "store"))]
    {
        matches!(verify_local_pro_license(config_dir), LicenseStatus::Pro(_))
    }
}

/// Enforces Beside Pro license policy for multi-recipient transfers (`recipient_count > FREE_MAX_RECIPIENTS_PER_TRANSFER`).
/// Free tier is strictly capped at 1 recipient per transfer; Beside Pro unlocks simultaneous multi-device sharing.
pub fn enforce_multi_send_license_policy(
    config_dir: &Path,
    recipient_count: usize,
) -> Result<(), BesideError> {
    if recipient_count == 0 {
        return Err(BesideError::Transfer(
            "At least one recipient device is required for transfer".into(),
        ));
    }
    if recipient_count > FREE_MAX_RECIPIENTS_PER_TRANSFER && !is_pro_unlocked(config_dir) {
        return Err(BesideError::Transfer(format!(
            "BESIDE_PRO_REQUIRED: Beside Free supports sending to {} device at a time (got {}). Upgrade to Beside Pro for simultaneous multi-device sharing.",
            FREE_MAX_RECIPIENTS_PER_TRANSFER, recipient_count
        )));
    }
    Ok(())
}

/// Enforces Beside Pro license policy for creating, editing, or sending to Device Groups.
/// On downgrade to Free, existing group data on disk is preserved untouched, but group operations and sends require Pro.
pub fn enforce_device_group_license_policy(config_dir: &Path) -> Result<(), BesideError> {
    if !is_pro_unlocked(config_dir) {
        return Err(BesideError::Transfer(
            "BESIDE_PRO_REQUIRED: Device Groups are a Beside Pro feature. Upgrade to Beside Pro to create and share with device groups."
                .into(),
        ));
    }
    Ok(())
}

/// Verifies a JSON-encoded `ProLicenseCert` string against the local device identity and
/// atomically saves it to `<config_dir>/pro_license.json`.
pub fn verify_and_save_pro_license(
    config_dir: &Path,
    cert_json: &str,
) -> Result<ProLicenseCert, BesideError> {
    std::fs::create_dir_all(config_dir)?;
    let cert: ProLicenseCert = serde_json::from_str(cert_json)
        .map_err(|e| BesideError::Transfer(format!("Invalid license certificate JSON: {}", e)))?;

    let dev_cert = load_or_generate_device_identity(config_dir, "Beside Device")?;
    cert.verify(&dev_cert.fingerprint)?;

    let path = license_file_path(config_dir);
    let tmp_path = path.with_extension(format!("tmp.{}", uuid::Uuid::new_v4()));
    let pretty = serde_json::to_vec_pretty(&cert)
        .map_err(|e| BesideError::Transfer(format!("Serialization error: {}", e)))?;
    {
        use std::io::Write;
        let mut f = std::fs::File::create(&tmp_path)?;
        f.write_all(&pretty)?;
        f.sync_all()?;
    }
    if let Err(e) = std::fs::rename(&tmp_path, &path) {
        let _ = std::fs::remove_file(&tmp_path);
        return Err(e.into());
    }

    Ok(cert)
}

/// Removes the local `pro_license.json` file, reverting the device to Beside Free.
pub fn deactivate_local_pro_license(config_dir: &Path) -> Result<bool, BesideError> {
    let path = license_file_path(config_dir);
    if path.exists() {
        std::fs::remove_file(&path)?;
        Ok(true)
    } else {
        Ok(false)
    }
}

pub fn encode_hex(bytes: &[u8]) -> String {
    let mut out = String::with_capacity(bytes.len() * 2);
    for b in bytes {
        let _ = write!(&mut out, "{:02x}", b);
    }
    out
}

pub fn decode_hex(hex: &str) -> Option<Vec<u8>> {
    let trimmed = hex.trim();
    if trimmed.len() % 2 != 0 {
        return None;
    }
    let mut out = Vec::with_capacity(trimmed.len() / 2);
    for chunk in trimmed.as_bytes().chunks(2) {
        let s = std::str::from_utf8(chunk).ok()?;
        out.push(u8::from_str_radix(s, 16).ok()?);
    }
    Some(out)
}

#[cfg(test)]
mod tests {
    use super::*;
    use tempfile::tempdir;

    static STORE_TEST_MUTEX: std::sync::Mutex<()> = std::sync::Mutex::new(());
    fn lock_store_test() -> std::sync::MutexGuard<'static, ()> {
        STORE_TEST_MUTEX.lock().unwrap_or_else(|e| e.into_inner())
    }

    // RFC 8032 Ed25519 test vector 1:
    // Seed (all 0x00): 0000000000000000000000000000000000000000000000000000000000000000
    // Public Key:      3b6a27bcceb6a42d62a3a8d02a6f0d73653215771de243a63ac048a18b59da29
    const TEST_VENDOR_SEED_HEX: &str =
        "0000000000000000000000000000000000000000000000000000000000000000";

    #[test]
    fn test_vendor_public_key_matches_default_constant() {
        let derived = derive_vendor_public_key(TEST_VENDOR_SEED_HEX).unwrap();
        assert_eq!(derived, TEST_VENDOR_PUBLIC_KEY_BYTES);
        assert_ne!(VENDOR_PUBLIC_KEY_BYTES, TEST_VENDOR_PUBLIC_KEY_BYTES);
    }

    #[test]
    fn test_valid_pro_license_sign_and_verify_roundtrip() {
        let _guard = lock_store_test();
        set_store_pro_unlocked_flag(false);
        let tmp = tempdir().unwrap();
        let dev = load_or_generate_device_identity(tmp.path(), "Test PC").unwrap();
        assert!(!is_pro_unlocked(tmp.path()));

        let cert = sign_pro_license_cert(
            TEST_VENDOR_SEED_HEX,
            "BESIDE-PRO-ABCD-1234-EFGH",
            &dev.fingerprint,
            1_761_177_600,
            None,
        )
        .unwrap();

        let json = serde_json::to_string(&cert).unwrap();
        let saved = verify_and_save_pro_license(tmp.path(), &json).unwrap();
        assert_eq!(saved.license_id, "BESIDE-PRO-ABCD-1234-EFGH");
        #[cfg(feature = "store")]
        set_store_pro_unlocked_flag(true);
        assert!(is_pro_unlocked(tmp.path()));

        // Deactivate reverts to Free
        assert!(deactivate_local_pro_license(tmp.path()).unwrap());
        #[cfg(feature = "store")]
        set_store_pro_unlocked_flag(false);
        assert!(!is_pro_unlocked(tmp.path()));
    }

    #[test]
    fn test_anti_copy_wrong_device_fingerprint_rejected() {
        let _guard = lock_store_test();
        set_store_pro_unlocked_flag(false);
        let tmp_pc1 = tempdir().unwrap();
        let tmp_pc2 = tempdir().unwrap();
        let dev1 = load_or_generate_device_identity(tmp_pc1.path(), "PC 1").unwrap();
        let _dev2 = load_or_generate_device_identity(tmp_pc2.path(), "PC 2").unwrap();

        // License signed for PC 1
        let cert_for_pc1 = sign_pro_license_cert(
            TEST_VENDOR_SEED_HEX,
            "BESIDE-PRO-1111-2222-3333",
            &dev1.fingerprint,
            1_761_177_600,
            None,
        )
        .unwrap();
        let json = serde_json::to_string(&cert_for_pc1).unwrap();

        // Attempting to activate or copy `pro_license.json` onto PC 2 MUST fail
        let err = verify_and_save_pro_license(tmp_pc2.path(), &json).unwrap_err();
        assert!(err
            .to_string()
            .contains("bound to a different device fingerprint"));

        // Even if the user manually copies `pro_license.json` into PC 2's config_dir on disk:
        std::fs::write(license_file_path(tmp_pc2.path()), &json).unwrap();
        assert!(!is_pro_unlocked(tmp_pc2.path()));
    }

    #[test]
    fn test_tampered_payload_or_signature_rejected() {
        let tmp = tempdir().unwrap();
        let dev = load_or_generate_device_identity(tmp.path(), "Test Phone").unwrap();

        let mut cert = sign_pro_license_cert(
            TEST_VENDOR_SEED_HEX,
            "BESIDE-PRO-9999-8888-7777",
            &dev.fingerprint,
            1_761_177_600,
            None,
        )
        .unwrap();

        // Tamper with license_id
        cert.license_id = "BESIDE-PRO-HACK-ED00-0000".to_string();
        assert!(cert.verify(&dev.fingerprint).is_err());

        // Restore license_id, tamper with last byte of signature
        cert.license_id = "BESIDE-PRO-9999-8888-7777".to_string();
        let mut sig_bytes = decode_hex(&cert.signature_hex).unwrap();
        sig_bytes[63] ^= 0xff;
        cert.signature_hex = encode_hex(&sig_bytes);
        assert!(cert.verify(&dev.fingerprint).is_err());
    }

    #[test]
    fn test_expired_license_rejected() {
        let tmp = tempdir().unwrap();
        let dev = load_or_generate_device_identity(tmp.path(), "Test Phone").unwrap();

        let cert = sign_pro_license_cert(
            TEST_VENDOR_SEED_HEX,
            "BESIDE-PRO-EXPR-0000-1111",
            &dev.fingerprint,
            1_700_000_000,
            Some(1_700_086_400),
        )
        .unwrap();

        // Verify within 14-day offline grace period succeeds
        let grace_res = cert.verify_with_public_key(
            &dev.fingerprint,
            &TEST_VENDOR_PUBLIC_KEY_BYTES,
            1_700_086_400 + 1,
        );
        assert!(grace_res.is_ok());

        // Verify at timestamp after 14-day offline grace period fails
        let res = cert.verify_with_public_key(
            &dev.fingerprint,
            &TEST_VENDOR_PUBLIC_KEY_BYTES,
            1_700_086_400 + OFFLINE_GRACE_PERIOD_SECS + 1,
        );
        assert!(res.is_err());
    }

    #[test]
    fn test_multi_send_and_device_group_license_policy_and_downgrade() {
        let _guard = lock_store_test();
        set_store_pro_unlocked_flag(false);
        let tmp = tempdir().unwrap();
        let dev = load_or_generate_device_identity(tmp.path(), "Test PC").unwrap();

        // 0 recipients is always rejected
        assert!(enforce_multi_send_license_policy(tmp.path(), 0).is_err());

        // Free tier allows 1 recipient, blocks >= 2 recipients and Device Groups
        assert!(enforce_multi_send_license_policy(tmp.path(), 1).is_ok());
        let multi_err = enforce_multi_send_license_policy(tmp.path(), 2).unwrap_err();
        assert!(multi_err.to_string().contains("BESIDE_PRO_REQUIRED"));
        let group_err = enforce_device_group_license_policy(tmp.path()).unwrap_err();
        assert!(group_err.to_string().contains("BESIDE_PRO_REQUIRED"));

        // Activate Pro license -> unlocks multi-recipient sends and Device Groups
        let cert = sign_pro_license_cert(
            TEST_VENDOR_SEED_HEX,
            "BESIDE-PRO-MULT-2026-0001",
            &dev.fingerprint,
            1_761_177_600,
            None,
        )
        .unwrap();
        let json = serde_json::to_string(&cert).unwrap();
        verify_and_save_pro_license(tmp.path(), &json).unwrap();
        #[cfg(feature = "store")]
        set_store_pro_unlocked_flag(true);

        assert!(enforce_multi_send_license_policy(tmp.path(), 2).is_ok());
        assert!(enforce_multi_send_license_policy(tmp.path(), 5).is_ok());
        assert!(enforce_device_group_license_policy(tmp.path()).is_ok());

        // Downgrade to Free -> immediately re-gates multi-send and Device Groups
        deactivate_local_pro_license(tmp.path()).unwrap();
        #[cfg(feature = "store")]
        set_store_pro_unlocked_flag(false);
        assert!(enforce_multi_send_license_policy(tmp.path(), 1).is_ok());
        assert!(enforce_multi_send_license_policy(tmp.path(), 2).is_err());
        assert!(enforce_device_group_license_policy(tmp.path()).is_err());
    }

    #[test]
    fn test_store_pro_atomic_flag_behavior() {
        let _guard = lock_store_test();
        set_store_pro_unlocked_flag(false);
        let tmp = tempdir().unwrap();
        let dev = load_or_generate_device_identity(tmp.path(), "Store PC").unwrap();
        let cert = sign_pro_license_cert(
            TEST_VENDOR_SEED_HEX,
            "BESIDE-PRO-STOR-2026-0001",
            &dev.fingerprint,
            1_761_177_600,
            None,
        )
        .unwrap();
        let json = serde_json::to_string(&cert).unwrap();
        verify_and_save_pro_license(tmp.path(), &json).unwrap();

        #[cfg(feature = "store")]
        {
            // Store feature ignores pro_license.json and uses only the atomic flag.
            assert!(!is_pro_unlocked(tmp.path()));
            set_store_pro_unlocked_flag(true);
            assert!(is_pro_unlocked(tmp.path()));
            set_store_pro_unlocked_flag(false);
            assert!(!is_pro_unlocked(tmp.path()));
        }

        #[cfg(not(feature = "store"))]
        {
            // Direct builds check pro_license.json even when the store flag is toggled.
            set_store_pro_unlocked_flag(false);
            assert!(is_pro_unlocked(tmp.path()));
            deactivate_local_pro_license(tmp.path()).unwrap();
            set_store_pro_unlocked_flag(true);
            assert!(!is_pro_unlocked(tmp.path()));
            set_store_pro_unlocked_flag(false);
        }
    }
}

#[cfg(test)]
mod hardening_tests {
    use super::*;

    const SEED: &str = "0000000000000000000000000000000000000000000000000000000000000000";

    #[test]
    fn license_id_with_delimiter_is_rejected() {
        let fp = "a".repeat(64);
        let cert = sign_pro_license_cert(SEED, "EVIL:ID", &fp, 1, None).unwrap();
        assert!(cert.verify_with_public_key(&fp, &TEST_VENDOR_PUBLIC_KEY_BYTES, 2).is_err());
    }

    #[test]
    fn test_key_is_not_the_production_key() {
        assert_ne!(VENDOR_PUBLIC_KEY_BYTES, TEST_VENDOR_PUBLIC_KEY_BYTES);
    }

    #[test]
    fn decode_hex_rejects_odd_and_invalid() {
        assert!(decode_hex("abc").is_none());
        assert!(decode_hex("zz").is_none());
        assert_eq!(decode_hex("0aFF").unwrap(), vec![0x0a, 0xff]);
    }
}
