use crate::error::BesideError;
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::sync::{Mutex, MutexGuard};
use std::time::SystemTime;

static TRUST_STORE_LOCK: Mutex<()> = Mutex::new(());

/// Synchronously locks the trust store for short reload -> recompute -> mutate -> save sections.
/// Recovers from lock poisoning using `unwrap_or_else(|e| e.into_inner())`.
/// MUST NEVER be held across an `.await`.
pub fn lock_trust_store() -> MutexGuard<'static, ()> {
    TRUST_STORE_LOCK.lock().unwrap_or_else(|e| e.into_inner())
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum PeerTrustState {
    Unknown,
    Paired,
    Trusted, // Defined in architecture; auto-accept NOT built in v1
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct PeerEntry {
    pub fingerprint: String,
    pub device_name: String,
    pub state: PeerTrustState,
    pub paired_at_secs: u64,
    pub last_seen_secs: u64,
    /// Persistent device identifier.
    /// NOTE: device_id is an untrusted claim supplied by the peer and MUST NEVER
    /// be used for access control, cryptographic verification, or silent replacement.
    /// It is used strictly for identity-change detection and user warnings.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub device_id: Option<String>,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct TrustStore {
    pub version: u32,
    pub peers: HashMap<String, PeerEntry>,
    #[serde(skip)]
    file_path: Option<PathBuf>,
}

impl TrustStore {
    pub fn new() -> Self {
        Self {
            version: 1,
            peers: HashMap::new(),
            file_path: None,
        }
    }

    /// Internal shared parsing helper.
    fn parse_file(path: &Path) -> Result<TrustStore, BesideError> {
        let content = std::fs::read_to_string(path)?;
        let mut store = serde_json::from_str::<TrustStore>(&content)
            .map_err(|e| BesideError::Transfer(format!("Failed to parse trust store: {}", e)))?;
        store.file_path = Some(path.to_path_buf());
        Ok(store)
    }

    /// Loads the trust store from disk.
    /// If the file is corrupt, fails closed: backs up the file to .corrupt.<timestamp>,
    /// prints a warning to stderr, and initializes a clean, empty store.
    pub fn load_or_create(path: &Path) -> Result<Self, BesideError> {
        if !path.exists() {
            let mut store = Self::new();
            store.file_path = Some(path.to_path_buf());
            let _ = store.save_to(path);
            return Ok(store);
        }

        match Self::parse_file(path) {
            Ok(store) => Ok(store),
            Err(e) => {
                // Fail closed on corruption: backup corrupt file and reset
                let timestamp = SystemTime::now()
                    .duration_since(SystemTime::UNIX_EPOCH)
                    .unwrap_or_default()
                    .as_secs();
                let backup_path = path.with_extension(format!("corrupt.{}", timestamp));
                let _ = std::fs::rename(path, &backup_path);

                eprintln!(
                    "WARNING: Trust store file was corrupted ({}) and has been backed up to {}. Paired devices were reset.",
                    e,
                    backup_path.display()
                );

                let mut clean_store = Self::new();
                clean_store.file_path = Some(path.to_path_buf());
                let _ = clean_store.save_to(path);
                Ok(clean_store)
            }
        }
    }

    /// Reloads the trust store from disk non-destructively.
    /// If the file is missing, treats it as a non-fatal no-op.
    /// If the file contains invalid JSON or read fails, returns Err without
    /// modifying the existing in-memory store or backing up/deleting the file.
    pub fn reload_from_disk(&mut self) -> Result<(), BesideError> {
        let path = match self.file_path.as_ref() {
            Some(p) => p,
            None => {
                return Err(BesideError::Transfer(
                    "Cannot reload trust store without an associated file path".to_string(),
                ))
            }
        };

        if !path.exists() {
            return Ok(());
        }

        let loaded = Self::parse_file(path)?;
        self.version = loaded.version;
        self.peers = loaded.peers;
        Ok(())
    }

    /// Atomically saves the trust store to disk via a .tmp file with durable sync_all().
    pub fn save_to(&self, path: &Path) -> Result<(), BesideError> {
        if let Some(parent) = path.parent() {
            std::fs::create_dir_all(parent)?;
        }

        let tmp_path = path.with_extension(format!("tmp.{}", uuid::Uuid::new_v4()));
        let data = serde_json::to_vec_pretty(self)
            .map_err(|e| BesideError::Transfer(format!("Serialization error: {}", e)))?;

        let write_result = (|| -> std::io::Result<()> {
            let mut file = std::fs::File::create(&tmp_path)?;
            std::io::Write::write_all(&mut file, &data)?;
            file.sync_all()?;
            std::fs::rename(&tmp_path, path)
        })();
        if let Err(e) = write_result {
            // never leave stray `trust.tmp.<uuid>` files behind on a failed save
            let _ = std::fs::remove_file(&tmp_path);
            return Err(e.into());
        }
        Ok(())
    }

    pub fn save(&self) -> Result<(), BesideError> {
        if let Some(ref path) = self.file_path {
            self.save_to(path)
        } else {
            Ok(())
        }
    }

    pub fn is_paired(&self, fingerprint: &str) -> bool {
        let fp_lower = fingerprint.to_lowercase();
        if let Some(peer) = self.peers.get(&fp_lower) {
            matches!(peer.state, PeerTrustState::Paired | PeerTrustState::Trusted)
        } else {
            false
        }
    }

    pub fn get_peer(&self, fingerprint: &str) -> Option<&PeerEntry> {
        let fp_lower = fingerprint.to_lowercase();
        self.peers.get(&fp_lower)
    }

    pub fn find_by_device_id(&self, device_id: &str) -> Option<&PeerEntry> {
        let dev_id_lower = device_id.to_lowercase();
        let mut matches: Vec<&PeerEntry> = self
            .peers
            .values()
            .filter(|p| {
                p.device_id.as_deref().map(|id| id.to_lowercase()) == Some(dev_id_lower.clone())
            })
            .collect();

        // Deterministic ordering: oldest paired_at_secs first, then fingerprint
        matches.sort_by(|a, b| {
            a.paired_at_secs
                .cmp(&b.paired_at_secs)
                .then_with(|| a.fingerprint.cmp(&b.fingerprint))
        });
        matches.into_iter().next()
    }

    pub fn add_peer(&mut self, fingerprint: &str, device_name: &str, state: PeerTrustState) {
        self.add_peer_with_device_id(fingerprint, device_name, state, None);
    }

    pub fn add_peer_with_device_id(
        &mut self,
        fingerprint: &str,
        device_name: &str,
        state: PeerTrustState,
        device_id: Option<String>,
    ) {
        let now = SystemTime::now()
            .duration_since(SystemTime::UNIX_EPOCH)
            .unwrap_or_default()
            .as_secs();
        let fp_lower = fingerprint.to_lowercase();

        let (paired_at, existing_dev_id) = if let Some(existing) = self.peers.get(&fp_lower) {
            (existing.paired_at_secs, existing.device_id.clone())
        } else {
            (now, None)
        };

        // If new device_id is provided, use it; otherwise preserve existing device_id
        let resolved_dev_id = device_id.or(existing_dev_id);

        self.peers.insert(
            fp_lower.clone(),
            PeerEntry {
                fingerprint: fp_lower,
                device_name: device_name.to_string(),
                state,
                paired_at_secs: paired_at,
                last_seen_secs: now,
                device_id: resolved_dev_id,
            },
        );
    }

    /// Replaces an existing peer pin with a new fingerprint atomically under lock.
    /// Preserves or updates device name and device ID as consented by user.
    pub fn replace_peer_pin(
        &mut self,
        old_fingerprint: &str,
        new_fingerprint: &str,
        device_name: &str,
        state: PeerTrustState,
        device_id: Option<String>,
    ) -> Result<(), BesideError> {
        let old_fp_lower = old_fingerprint.to_lowercase();
        let new_fp_lower = new_fingerprint.to_lowercase();
        let now = SystemTime::now()
            .duration_since(SystemTime::UNIX_EPOCH)
            .unwrap_or_default()
            .as_secs();

        let existing_dev_id = self.peers.remove(&old_fp_lower).and_then(|p| p.device_id);
        let resolved_dev_id = device_id.or(existing_dev_id);

        self.peers.insert(
            new_fp_lower.clone(),
            PeerEntry {
                fingerprint: new_fp_lower,
                device_name: device_name.to_string(),
                state,
                paired_at_secs: now,
                last_seen_secs: now,
                device_id: resolved_dev_id,
            },
        );

        self.save()
    }

    pub fn revoke(&mut self, fingerprint: &str) -> bool {
        let fp_lower = fingerprint.to_lowercase();
        self.peers.remove(&fp_lower).is_some()
    }

    /// Updates the stored display name of an already-trusted peer (e.g. after the peer
    /// renamed itself). The trust relationship is keyed by fingerprint, so this never
    /// creates a second entry, never changes the trust state and never resets `paired_at`.
    /// Returns `true` only if an existing entry's name actually changed.
    pub fn update_device_name(&mut self, fingerprint: &str, device_name: &str) -> bool {
        let fp_lower = fingerprint.to_lowercase();
        match self.peers.get_mut(&fp_lower) {
            Some(entry) if entry.device_name != device_name && !device_name.trim().is_empty() => {
                entry.device_name = device_name.to_string();
                entry.last_seen_secs = SystemTime::now()
                    .duration_since(SystemTime::UNIX_EPOCH)
                    .unwrap_or_default()
                    .as_secs();
                true
            }
            _ => false,
        }
    }

    pub fn list_peers(&self) -> Vec<PeerEntry> {
        self.peers.values().cloned().collect()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use tempfile::tempdir;

    #[test]
    fn test_trust_store_crud() {
        let tmp = tempdir().unwrap();
        let path = tmp.path().join("trust_store.json");

        let mut store = TrustStore::load_or_create(&path).unwrap();
        assert_eq!(store.list_peers().len(), 0);

        let fp = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";
        assert!(!store.is_paired(fp));

        store.add_peer(fp, "Alice Phone", PeerTrustState::Paired);
        assert!(store.is_paired(fp));
        store.save().unwrap();

        // Reload
        let mut reloaded = TrustStore::load_or_create(&path).unwrap();
        assert!(reloaded.is_paired(fp));
        assert_eq!(reloaded.list_peers().len(), 1);
        assert_eq!(reloaded.list_peers()[0].device_name, "Alice Phone");

        // Revoke
        assert!(reloaded.revoke(fp));
        assert!(!reloaded.is_paired(fp));
        reloaded.save().unwrap();

        let reloaded2 = TrustStore::load_or_create(&path).unwrap();
        assert!(!reloaded2.is_paired(fp));
    }

    #[test]
    fn test_rename_updates_name_without_new_entry_or_repairing() {
        let tmp = tempdir().unwrap();
        let path = tmp.path().join("trust_store.json");
        let mut store = TrustStore::load_or_create(&path).unwrap();
        let fp = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";
        store.add_peer(fp, "Old Name", PeerTrustState::Paired);
        let paired_at = store.get_peer(fp).unwrap().paired_at_secs;

        assert!(store.update_device_name(fp, "New Name"));
        assert!(
            !store.update_device_name(fp, "New Name"),
            "no-op when unchanged"
        );
        assert!(
            !store.update_device_name(&"f".repeat(64), "Stranger"),
            "unknown fp is never added"
        );
        store.save().unwrap();

        let reloaded = TrustStore::load_or_create(&path).unwrap();
        assert_eq!(
            reloaded.list_peers().len(),
            1,
            "rename must not create a second entry"
        );
        assert!(reloaded.is_paired(fp), "rename must not reset pairing");
        let entry = reloaded.get_peer(fp).unwrap();
        assert_eq!(entry.device_name, "New Name");
        assert_eq!(entry.paired_at_secs, paired_at);
    }

    #[test]
    fn test_two_peers_with_same_name_are_independent() {
        let mut store = TrustStore::new();
        let fp_a = "a".repeat(64);
        let fp_b = "b".repeat(64);
        store.add_peer(&fp_a, "Pixel", PeerTrustState::Paired);
        store.add_peer(&fp_b, "Pixel", PeerTrustState::Paired);
        assert_eq!(store.list_peers().len(), 2);
        assert!(store.revoke(&fp_a));
        assert!(!store.is_paired(&fp_a));
        assert!(
            store.is_paired(&fp_b),
            "revoking one must not affect the same-named other"
        );
    }

    #[test]
    fn test_trust_store_corruption_fails_closed() {
        let tmp = tempdir().unwrap();
        let path = tmp.path().join("trust_store.json");

        // Write corrupt JSON
        std::fs::write(&path, b"INVALID JSON CONTENT { [ }").unwrap();

        let store = TrustStore::load_or_create(&path).unwrap();
        // Fails closed -> starts clean
        assert_eq!(store.list_peers().len(), 0);

        // Corrupt file was moved to .corrupt.<timestamp>
        let corrupt_files: Vec<_> = std::fs::read_dir(tmp.path())
            .unwrap()
            .filter_map(|e| e.ok())
            .filter(|e| e.file_name().to_string_lossy().contains("corrupt"))
            .collect();

        assert_eq!(
            corrupt_files.len(),
            1,
            "Must backup corrupted store to .corrupt.<timestamp>"
        );
    }

    #[test]
    fn test_reload_from_disk_is_non_destructive_on_corruption() {
        let tmp = tempdir().unwrap();
        let path = tmp.path().join("trust_store.json");
        let mut store = TrustStore::load_or_create(&path).unwrap();

        let fp = "1".repeat(64);
        store.add_peer(&fp, "Alice", PeerTrustState::Paired);
        store.save().unwrap();
        assert_eq!(store.list_peers().len(), 1);

        // Intentionally overwrite on-disk file with invalid JSON
        std::fs::write(&path, b"MALFORMED JSON NOT DESTROYED").unwrap();

        // reload_from_disk must return Err AND keep in-memory peers intact without creating .corrupt files
        let res = store.reload_from_disk();
        assert!(res.is_err(), "reload_from_disk must return Err on parse failure");
        assert_eq!(store.list_peers().len(), 1, "In-memory peers must be preserved");

        let corrupt_files: Vec<_> = std::fs::read_dir(tmp.path())
            .unwrap()
            .filter_map(|e| e.ok())
            .filter(|e| e.file_name().to_string_lossy().contains("corrupt"))
            .collect();
        assert_eq!(corrupt_files.len(), 0, "reload_from_disk must not create .corrupt files");
    }

    #[test]
    fn test_find_by_device_id_and_replace_peer_pin() {
        let tmp = tempdir().unwrap();
        let path = tmp.path().join("trust_store.json");
        let mut store = TrustStore::load_or_create(&path).unwrap();

        let fp_old = "2".repeat(64);
        let fp_new = "3".repeat(64);
        let dev_id = "bsid-1111-2222-3333-444455556666";

        store.add_peer_with_device_id(
            &fp_old,
            "Bob Phone",
            PeerTrustState::Paired,
            Some(dev_id.to_string()),
        );
        store.save().unwrap();

        // Find by device_id
        let found = store.find_by_device_id(dev_id);
        assert!(found.is_some());
        assert_eq!(found.unwrap().fingerprint, fp_old);

        // Replace pin
        store
            .replace_peer_pin(
                &fp_old,
                &fp_new,
                "Bob Phone Reinstalled",
                PeerTrustState::Paired,
                Some(dev_id.to_string()),
            )
            .unwrap();

        assert!(!store.is_paired(&fp_old), "Old pin must be removed");
        assert!(store.is_paired(&fp_new), "New pin must be paired");
        let new_entry = store.get_peer(&fp_new).unwrap();
        assert_eq!(new_entry.device_name, "Bob Phone Reinstalled");
        assert_eq!(new_entry.device_id.as_deref(), Some(dev_id));
    }

    #[test]
    fn test_lock_trust_store_poison_recovery() {
        // Force a panic while holding the lock in a child thread
        let _ = std::panic::catch_unwind(|| {
            let _guard = lock_trust_store();
            panic!("Intentional panic to test poison recovery");
        });

        // Next lock must not panic and succeed via unwrap_or_else(|e| e.into_inner())
        let guard = lock_trust_store();
        drop(guard);
    }
}
