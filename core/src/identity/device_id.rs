use crate::error::BesideError;
use ring::rand::{SecureRandom, SystemRandom};
use std::path::Path;
use std::sync::OnceLock;
use std::time::{SystemTime, UNIX_EPOCH};
use uuid::Uuid;

static CACHED_DEVICE_ID: OnceLock<Uuid> = OnceLock::new();

/// Magic 4-byte marker at the start of persistent device IDs: "BSID" (0x42, 0x53, 0x49, 0x44).
/// Distinguishes persistent Beside >= 0.2.1 device IDs from v0.2.0 random session UUIDs.
/// Legacy-compatible wire/storage marker — must not be renamed.
pub const BESIDE_DEVICE_ID_MAGIC: [u8; 4] = *b"BSID";

/// Generates a new persistent device ID encoded as an RFC 9562 Version 8 (Custom) UUID.
/// Bytes 0..4 carry `BESIDE_DEVICE_ID_MAGIC`.
pub fn generate_persistent_device_id() -> Result<Uuid, BesideError> {
    let rng = SystemRandom::new();
    let mut bytes = [0u8; 16];
    rng.fill(&mut bytes)
        .map_err(|e| BesideError::Transfer(format!("RNG error: {}", e)))?;

    // Magic prefix
    bytes[0..4].copy_from_slice(&BESIDE_DEVICE_ID_MAGIC);

    // RFC 9562 Version 8 (Custom)
    bytes[6] = (bytes[6] & 0x0f) | 0x80;

    // RFC 4122 Variant 1 (0b10xxxxxx)
    bytes[8] = (bytes[8] & 0x3f) | 0x80;

    Ok(Uuid::from_bytes(bytes))
}

/// Checks whether a given UUID carries the persistent device ID compatibility signal.
/// Returns true if and only if the UUID starts with `BESIDE_DEVICE_ID_MAGIC`.
pub fn is_persistent_device_id(id: &Uuid) -> bool {
    id.as_bytes()[0..4] == BESIDE_DEVICE_ID_MAGIC
}

/// Returns the cached device ID if available, or loads/generates and caches it.
pub fn get_or_load_device_id(config_dir: &Path) -> Result<Uuid, BesideError> {
    if let Some(&id) = CACHED_DEVICE_ID.get() {
        return Ok(id);
    }
    let id = load_or_generate_device_id(config_dir)?;
    let _ = CACHED_DEVICE_ID.set(id);
    Ok(id)
}

/// Atomically writes a device ID to disk via a .tmp file with durable sync_all().
fn atomic_write_device_id(path: &Path, id: &Uuid) -> Result<(), BesideError> {
    if let Some(parent) = path.parent() {
        std::fs::create_dir_all(parent)?;
    }
    let tmp_path = path.with_extension(format!("tmp.{}", Uuid::new_v4()));
    {
        let mut file = std::fs::File::create(&tmp_path)?;
        std::io::Write::write_all(&mut file, id.to_string().as_bytes())?;
        file.sync_all()?;
    }
    std::fs::rename(&tmp_path, path)?;
    Ok(())
}

/// Loads the persistent device ID from `config_dir/device_id`.
/// If the file does not exist, a new persistent device ID is generated and saved atomically.
/// If the file is corrupt or does not contain a persistent ID, it is backed up to
/// `device_id.corrupt.<timestamp>` and a fresh persistent device ID is generated and saved.
pub fn load_or_generate_device_id(config_dir: &Path) -> Result<Uuid, BesideError> {
    std::fs::create_dir_all(config_dir)?;
    let device_id_path = config_dir.join("device_id");

    if device_id_path.exists() {
        let content = std::fs::read_to_string(&device_id_path)?;
        match Uuid::parse_str(content.trim()) {
            Ok(parsed) if is_persistent_device_id(&parsed) => Ok(parsed),
            _ => {
                // File corrupted or not a valid persistent ID -> backup and regenerate
                let ts = SystemTime::now()
                    .duration_since(UNIX_EPOCH)
                    .unwrap_or_default()
                    .as_secs();
                let backup_path = config_dir.join(format!("device_id.corrupt.{}", ts));
                let _ = std::fs::rename(&device_id_path, backup_path);

                let new_id = generate_persistent_device_id()?;
                atomic_write_device_id(&device_id_path, &new_id)?;
                Ok(new_id)
            }
        }
    } else {
        let new_id = generate_persistent_device_id()?;
        atomic_write_device_id(&device_id_path, &new_id)?;
        Ok(new_id)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use tempfile::tempdir;

    #[test]
    fn test_persistent_device_id_magic_and_compatibility() {
        let id = generate_persistent_device_id().unwrap();
        assert!(is_persistent_device_id(&id));
        assert_eq!(&id.as_bytes()[0..4], b"BSID");

        // Ephemeral v0.2.0 style random v4 UUID
        let v020_random_id = Uuid::new_v4();
        assert!(
            !is_persistent_device_id(&v020_random_id),
            "Random v0.2.0 UUID must not be recognized as persistent device ID"
        );
    }

    #[test]
    fn test_load_or_generate_creates_and_persists() {
        let tmp = tempdir().unwrap();
        let id1 = load_or_generate_device_id(tmp.path()).unwrap();
        assert!(is_persistent_device_id(&id1));

        // Subsequent load returns exact same ID
        let id2 = load_or_generate_device_id(tmp.path()).unwrap();
        assert_eq!(id1, id2);
    }

    #[test]
    fn test_corrupt_device_id_backed_up_and_regenerated() {
        let tmp = tempdir().unwrap();
        let dev_id_path = tmp.path().join("device_id");

        // Write corrupt contents
        std::fs::write(&dev_id_path, b"NOT_A_VALID_UUID_AT_ALL").unwrap();

        let new_id = load_or_generate_device_id(tmp.path()).unwrap();
        assert!(is_persistent_device_id(&new_id));

        // Check backup file exists
        let corrupt_files: Vec<_> = std::fs::read_dir(tmp.path())
            .unwrap()
            .filter_map(|e| e.ok())
            .filter(|e| e.file_name().to_string_lossy().contains("device_id.corrupt"))
            .collect();
        assert_eq!(corrupt_files.len(), 1, "Must backup corrupted device_id file");
    }
}
