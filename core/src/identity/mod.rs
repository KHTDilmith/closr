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
use std::sync::Mutex;

/// Serialises identity creation inside the process. Without it two threads calling
/// `load_or_generate_device_identity` at first start (UI bootstrap + license check) each generated a
/// different keypair and interleaved the writes, leaving a cert that did not match the key on disk.
static IDENTITY_LOCK: Mutex<()> = Mutex::new(());

/// Atomically writes `data` to `path` (unique temp file -> fsync -> rename). The temp file is created
/// with owner-only permissions (0600) on Unix so secrets are never world-readable, not even briefly.
pub(crate) fn write_private_file_atomic(path: &Path, data: &[u8]) -> Result<(), BesideError> {
    use std::io::Write;
    let tmp = path.with_extension(format!("tmp.{}", uuid::Uuid::new_v4()));
    let result = (|| -> std::io::Result<()> {
        let mut opts = std::fs::OpenOptions::new();
        opts.write(true).create_new(true);
        #[cfg(unix)]
        {
            use std::os::unix::fs::OpenOptionsExt;
            opts.mode(0o600);
        }
        let mut f = opts.open(&tmp)?;
        f.write_all(data)?;
        f.sync_all()?;
        drop(f);
        std::fs::rename(&tmp, path)
    })();
    if let Err(e) = result {
        let _ = std::fs::remove_file(&tmp);
        return Err(e.into());
    }
    Ok(())
}

/// Loads or generates a device identity certificate and private key.
/// On Windows, the private key is persisted encrypted via Windows DPAPI (`device_key.enc`).
/// On Android / Unix, the private key is persisted encrypted via AES-256-GCM (`device_key.enc`)
/// backed by the Android Keystore hardware module.
pub fn load_or_generate_device_identity(
    dir: &Path,
    device_name: &str,
) -> Result<DeviceCert, BesideError> {
    let _guard = IDENTITY_LOCK.lock().unwrap_or_else(|e| e.into_inner());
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
        write_private_file_atomic(&key_path, &encrypted_key)?;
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

    #[cfg(windows)]
    let key_to_write = dpapi::protect_data(&dev_cert.key_der)?;
    #[cfg(not(windows))]
    let key_to_write = keystore::protect_data(dir, &dev_cert.key_der)?;

    // Key first, certificate last: the "identity exists" test requires BOTH files, so a crash between
    // the two writes can never produce a cert whose key is missing or mismatched.
    write_private_file_atomic(&key_path, &key_to_write)?;
    write_private_file_atomic(&cert_path, &dev_cert.cert_der)?;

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

#[cfg(test)]
mod hardening_tests {
    use super::*;
    use tempfile::tempdir;

    #[test]
    fn concurrent_first_start_yields_one_consistent_identity() {
        let dir = tempdir().unwrap();
        let path = dir.path().to_path_buf();
        let handles: Vec<_> = (0..8)
            .map(|_| {
                let p = path.clone();
                std::thread::spawn(move || load_or_generate_device_identity(&p, "Race").unwrap().fingerprint)
            })
            .collect();
        let fps: Vec<String> = handles.into_iter().map(|h| h.join().unwrap()).collect();
        assert!(fps.windows(2).all(|w| w[0] == w[1]), "all threads must agree: {:?}", fps);
        // and it must still load cleanly afterwards
        assert_eq!(load_or_generate_device_identity(&path, "Race").unwrap().fingerprint, fps[0]);
    }

    #[cfg(unix)]
    #[test]
    fn private_files_are_owner_only() {
        use std::os::unix::fs::PermissionsExt;
        let dir = tempdir().unwrap();
        load_or_generate_device_identity(dir.path(), "Perm").unwrap();
        for name in ["device_key.enc", ".keystore_dek"] {
            let mode = std::fs::metadata(dir.path().join(name)).unwrap().permissions().mode();
            assert_eq!(mode & 0o077, 0, "{} must not be group/world accessible", name);
        }
    }
}
