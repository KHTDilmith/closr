use crate::error::BesideError;
use ring::aead::{Aad, LessSafeKey, Nonce, UnboundKey, AES_256_GCM, NONCE_LEN};
use ring::rand::{SecureRandom, SystemRandom};
use std::path::Path;
use std::sync::{Mutex, OnceLock};

static ANDROID_KEYSTORE_DEK: OnceLock<Mutex<Option<[u8; 32]>>> = OnceLock::new();

fn dek_slot() -> &'static Mutex<Option<[u8; 32]>> {
    ANDROID_KEYSTORE_DEK.get_or_init(|| Mutex::new(None))
}

/// Sets the 32-byte Data Encryption Key (DEK) unwrapped by the Android Keystore hardware module.
pub fn set_keystore_dek(dek: [u8; 32]) {
    if let Ok(mut guard) = dek_slot().lock() {
        *guard = Some(dek);
    }
}

fn decode_hex_32(hex: &str) -> Option<[u8; 32]> {
    let trimmed = hex.trim();
    if trimmed.len() != 64 {
        return None;
    }
    let mut out = [0u8; 32];
    for (i, chunk) in trimmed.as_bytes().chunks(2).enumerate() {
        let s = std::str::from_utf8(chunk).ok()?;
        out[i] = u8::from_str_radix(s, 16).ok()?;
    }
    Some(out)
}

fn resolve_dek(dir: &Path) -> Result<[u8; 32], BesideError> {
    if let Ok(mut guard) = dek_slot().lock() {
        if let Some(dek) = *guard {
            return Ok(dek);
        }
        // Check if Android MainActivity unwrapped the hardware-backed AndroidKeyStore DEK
        if let Ok(hex) = std::env::var("BESIDE_KEYSTORE_DEK_HEX") {
            if let Some(dek) = decode_hex_32(&hex) {
                *guard = Some(dek);
                std::env::remove_var("BESIDE_KEYSTORE_DEK_HEX");
                return Ok(dek);
            }
        }
    }

    // Fallback for standalone CLI / unit tests when Android Keystore runtime is not attached:
    // persist a 32-byte key in `.keystore_dek` with restrictive permissions.
    let fallback_path = dir.join(".keystore_dek");
    if fallback_path.exists() {
        let bytes = std::fs::read(&fallback_path)?;
        if bytes.len() == 32 {
            let mut dek = [0u8; 32];
            dek.copy_from_slice(&bytes);
            return Ok(dek);
        }
        // Fail closed: never silently overwrite an existing (possibly truncated) DEK,
        // doing so would permanently orphan every key already encrypted with it.
        return Err(BesideError::Transfer(format!(
            "Keystore DEK file {} is corrupt (expected 32 bytes, found {}); refusing to overwrite it",
            fallback_path.display(),
            bytes.len()
        )));
    }

    let rng = SystemRandom::new();
    let mut dek = [0u8; 32];
    rng.fill(&mut dek)
        .map_err(|_| BesideError::Transfer("Failed to generate random DEK".into()))?;

    // Create atomically with 0600 from the first byte so the DEK is never
    // world-readable (previous code wrote with the default umask, then chmod'ed).
    let mut opts = std::fs::OpenOptions::new();
    opts.write(true).create_new(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        opts.mode(0o600);
    }
    match opts.open(&fallback_path) {
        Ok(mut f) => {
            std::io::Write::write_all(&mut f, &dek)?;
            f.sync_all()?;
        }
        Err(e) if e.kind() == std::io::ErrorKind::AlreadyExists => {
            // Lost a creation race with another thread/process: use the winner's key.
            let bytes = std::fs::read(&fallback_path)?;
            if bytes.len() != 32 {
                return Err(BesideError::Transfer("Keystore DEK file is incomplete".into()));
            }
            dek.copy_from_slice(&bytes);
        }
        Err(e) => return Err(e.into()),
    }

    Ok(dek)
}

/// Encrypts raw private key bytes using AES-256-GCM (`ring::aead::AES_256_GCM`)
/// with a key backed by the Android Keystore.
pub fn protect_data(dir: &Path, plaintext: &[u8]) -> Result<Vec<u8>, BesideError> {
    let dek = resolve_dek(dir)?;
    let unbound_key = UnboundKey::new(&AES_256_GCM, &dek)
        .map_err(|_| BesideError::Transfer("Failed to initialize AES-256-GCM key".into()))?;
    let key = LessSafeKey::new(unbound_key);

    let rng = SystemRandom::new();
    let mut nonce_bytes = [0u8; NONCE_LEN];
    rng.fill(&mut nonce_bytes)
        .map_err(|_| BesideError::Transfer("Failed to generate AES-GCM nonce".into()))?;
    let nonce = Nonce::assume_unique_for_key(nonce_bytes);

    let mut in_out = plaintext.to_vec();
    key.seal_in_place_append_tag(nonce, Aad::from(b"beside-device-key-v1"), &mut in_out)
        .map_err(|_| BesideError::Transfer("AES-256-GCM encryption failed".into()))?;

    let mut out = Vec::with_capacity(NONCE_LEN + in_out.len());
    out.extend_from_slice(&nonce_bytes);
    out.extend_from_slice(&in_out);
    Ok(out)
}

/// Decrypts AES-256-GCM encrypted private key bytes (`ring::aead::AES_256_GCM`)
/// using the key backed by the Android Keystore.
pub fn unprotect_data(dir: &Path, encrypted: &[u8]) -> Result<Vec<u8>, BesideError> {
    if encrypted.len() <= NONCE_LEN + AES_256_GCM.tag_len() {
        return Err(BesideError::Transfer(
            "Encrypted key blob is too short".into(),
        ));
    }

    let dek = resolve_dek(dir)?;
    let unbound_key = UnboundKey::new(&AES_256_GCM, &dek)
        .map_err(|_| BesideError::Transfer("Failed to initialize AES-256-GCM key".into()))?;
    let key = LessSafeKey::new(unbound_key);

    let mut nonce_bytes = [0u8; NONCE_LEN];
    nonce_bytes.copy_from_slice(&encrypted[..NONCE_LEN]);
    let nonce = Nonce::assume_unique_for_key(nonce_bytes);

    let mut in_out = encrypted[NONCE_LEN..].to_vec();
    let plaintext = key
        .open_in_place(nonce, Aad::from(b"beside-device-key-v1"), &mut in_out)
        .map_err(|_| {
            BesideError::Transfer(
                "AES-256-GCM decryption failed (invalid key or tampered blob)".into(),
            )
        })?;

    Ok(plaintext.to_vec())
}

#[cfg(test)]
mod tests {
    use super::*;
    use tempfile::tempdir;

    #[test]
    fn test_keystore_aes_gcm_roundtrip_and_tamper_detection() {
        let tmp = tempdir().unwrap();
        let original = b"secret-ed25519-pkcs8-private-key-der";
        let encrypted = protect_data(tmp.path(), original).expect("encrypt failed");
        assert_ne!(encrypted, original);

        let decrypted = unprotect_data(tmp.path(), &encrypted).expect("decrypt failed");
        assert_eq!(decrypted, original);

        // Tamper with ciphertext byte and verify authentication tag rejection
        let mut tampered = encrypted.clone();
        let last = tampered.len() - 1;
        tampered[last] ^= 0x01;
        assert!(unprotect_data(tmp.path(), &tampered).is_err());
    }

    #[test]
    fn test_corrupt_dek_file_is_never_overwritten() {
        let tmp = tempdir().unwrap();
        let dek_path = tmp.path().join(".keystore_dek");
        std::fs::write(&dek_path, [7u8; 5]).unwrap();
        assert!(protect_data(tmp.path(), b"x").is_err());
        // The truncated file must be left untouched for forensic recovery.
        assert_eq!(std::fs::read(&dek_path).unwrap(), vec![7u8; 5]);
    }

    #[cfg(unix)]
    #[test]
    fn test_fallback_dek_file_is_created_owner_only() {
        use std::os::unix::fs::PermissionsExt;
        let tmp = tempdir().unwrap();
        protect_data(tmp.path(), b"x").unwrap();
        let mode = std::fs::metadata(tmp.path().join(".keystore_dek"))
            .unwrap()
            .permissions()
            .mode()
            & 0o777;
        assert_eq!(mode, 0o600);
    }
}
