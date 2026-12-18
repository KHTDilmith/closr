use crate::error::BesideError;
use std::mem::MaybeUninit;
use std::ptr::{null, null_mut};
use windows_sys::Win32::Security::Cryptography::{
    CryptProtectData, CryptUnprotectData, CRYPTPROTECT_UI_FORBIDDEN, CRYPT_INTEGER_BLOB,
};

/// Encrypts raw data using Windows DPAPI, tying the key to the current Windows user account.
pub fn protect_data(data: &[u8]) -> Result<Vec<u8>, BesideError> {
    unsafe {
        let in_blob = CRYPT_INTEGER_BLOB {
            cbData: data.len() as u32,
            pbData: data.as_ptr() as *mut u8,
        };
        let mut out_blob: MaybeUninit<CRYPT_INTEGER_BLOB> = MaybeUninit::uninit();

        let ret = CryptProtectData(
            &in_blob,
            null(),
            null(),
            null_mut(),
            null(),
            CRYPTPROTECT_UI_FORBIDDEN,
            out_blob.as_mut_ptr(),
        );

        if ret == 0 {
            return Err(BesideError::Transfer(format!(
                "DPAPI CryptProtectData failed with error {}",
                std::io::Error::last_os_error()
            )));
        }

        let out = out_blob.assume_init();
        let slice = std::slice::from_raw_parts(out.pbData, out.cbData as usize);
        let result = slice.to_vec();

        windows_sys::Win32::Foundation::LocalFree(out.pbData as _);
        Ok(result)
    }
}

/// Decrypts data using Windows DPAPI tied to the current Windows user account.
pub fn unprotect_data(encrypted: &[u8]) -> Result<Vec<u8>, BesideError> {
    unsafe {
        let in_blob = CRYPT_INTEGER_BLOB {
            cbData: encrypted.len() as u32,
            pbData: encrypted.as_ptr() as *mut u8,
        };
        let mut out_blob: MaybeUninit<CRYPT_INTEGER_BLOB> = MaybeUninit::uninit();

        let ret = CryptUnprotectData(
            &in_blob,
            null_mut(),
            null(),
            null_mut(),
            null(),
            CRYPTPROTECT_UI_FORBIDDEN,
            out_blob.as_mut_ptr(),
        );

        if ret == 0 {
            return Err(BesideError::Transfer(format!(
                "DPAPI CryptUnprotectData failed with error {}",
                std::io::Error::last_os_error()
            )));
        }

        let out = out_blob.assume_init();
        let slice = std::slice::from_raw_parts(out.pbData, out.cbData as usize);
        let result = slice.to_vec();

        windows_sys::Win32::Foundation::LocalFree(out.pbData as _);
        Ok(result)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_dpapi_roundtrip() {
        let original = b"secret-ed25519-private-key-bytes";
        let encrypted = protect_data(original).expect("protect failed");
        assert_ne!(encrypted, original);

        let decrypted = unprotect_data(&encrypted).expect("unprotect failed");
        assert_eq!(decrypted, original);
    }
}
