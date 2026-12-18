pub mod device_id;
pub mod keystore;
pub mod license;
pub mod trust_store;

#[cfg(windows)]
pub mod dpapi;

pub use device_id::*;
pub use keystore::set_keystore_dek;
pub use license::*;
pub use trust_store::*;

use crate::crypto::cert::DeviceCert;
use crate::error::BesideError;
use std::path::Path;

/// Loads or generates a device identity certificate and private key.
/// On Windows, the private key is persisted encrypted via Windows DPAPI (`device_key.enc`).
/// On Android / Unix, the private key is persisted encrypted via AES-256-GCM (`device_key.enc`)
/// backed by the Android Keystore hardware module.
pub fn load_or_generate_device_identity(
    dir: &Path,
    device_name: &str,
) -> Result<DeviceCert, BesideError> {
    std::fs::create_dir_all(dir)?;

    let cert_path = dir.join("device_cert.der");
    let key_path = dir.join("device_key.enc");
    #[cfg(not(windows))]
    let legacy_key_path = dir.join("device_key.der");

    // Migrate legacy plaintext `device_key.der` on non-Windows to encrypted `device_key.enc`
    #[cfg(not(windows))]
    if cert_path.exists() && !key_path.exists() && legacy_key_path.exists() {
        let raw_key = std::fs::read(&legacy_key_path)?;
        let encrypted_key = keystore::protect_data(dir, &raw_key)?;
        std::fs::write(&key_path, encrypted_key)?;
        let _ = std::fs::remove_file(&legacy_key_path);
    }

    if cert_path.exists() && key_path.exists() {
        let cert_der = std::fs::read(&cert_path)?;
        let key_bytes = std::fs::read(&key_path)?;

        #[cfg(windows)]
        let key_der = dpapi::unprotect_data(&key_bytes)?;
        #[cfg(not(windows))]
        let key_der = keystore::unprotect_data(dir, &key_bytes)?;

        let dev_cert = DeviceCert::from_der(cert_der, key_der)
            .map_err(|e| BesideError::Transfer(format!("Failed to load cert: {}", e)))?;
        return Ok(dev_cert);
    }

    let dev_cert = DeviceCert::generate(device_name)
        .map_err(|e| BesideError::Transfer(format!("Failed to generate cert: {}", e)))?;

    std::fs::write(&cert_path, &dev_cert.cert_der)?;

    #[cfg(windows)]
    let key_to_write = dpapi::protect_data(&dev_cert.key_der)?;
    #[cfg(not(windows))]
    let key_to_write = keystore::protect_data(dir, &dev_cert.key_der)?;

    std::fs::write(&key_path, key_to_write)?;

    Ok(dev_cert)
}

#[cfg(test)]
mod tests {
    use super::*;
    use tempfile::tempdir;

    #[test]
    fn test_load_or_generate_roundtrip() {
        let tmp = tempdir().unwrap();
        let cert1 = load_or_generate_device_identity(tmp.path(), "My Test Device").unwrap();
        assert_eq!(cert1.fingerprint.len(), 64);

        // Reload should produce identical fingerprint and cert
        let cert2 = load_or_generate_device_identity(tmp.path(), "My Test Device").unwrap();
        assert_eq!(cert1.fingerprint, cert2.fingerprint);
        assert_eq!(cert1.cert_der, cert2.cert_der);
        assert_eq!(cert1.key_der, cert2.key_der);
    }
}
