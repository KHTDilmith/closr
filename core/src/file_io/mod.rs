pub mod rename;
pub mod sanitize;
pub mod writer;

pub use rename::*;
pub use sanitize::*;
pub use writer::*;

use std::path::Path;

/// Queries the operating system for the actual free disk space (in bytes) available
/// to the current user at `path` (or its nearest existing ancestor directory).
pub fn query_available_disk_space(path: &Path) -> u64 {
    let mut target = path.to_path_buf();
    while !target.exists() {
        if !target.pop() {
            target = std::env::current_dir().unwrap_or_else(|_| Path::new(".").to_path_buf());
            break;
        }
    }

    #[cfg(windows)]
    {
        use std::os::windows::ffi::OsStrExt;
        #[link(name = "kernel32")]
        extern "system" {
            fn GetDiskFreeSpaceExW(
                lpDirectoryName: *const u16,
                lpFreeBytesAvailableToCaller: *mut u64,
                lpTotalNumberOfBytes: *mut u64,
                lpTotalNumberOfFreeBytes: *mut u64,
            ) -> i32;
        }

        let wide: Vec<u16> = target
            .as_os_str()
            .encode_wide()
            .chain(std::iter::once(0))
            .collect();
        let mut free_available: u64 = 0;
        let mut total_bytes: u64 = 0;
        let mut total_free: u64 = 0;
        let ok = unsafe {
            GetDiskFreeSpaceExW(
                wide.as_ptr(),
                &mut free_available,
                &mut total_bytes,
                &mut total_free,
            )
        };
        if ok != 0 {
            return free_available;
        }
        0
    }

    #[cfg(unix)]
    {
        use std::ffi::CString;
        use std::os::unix::ffi::OsStrExt;
        if let Ok(c_path) = CString::new(target.as_os_str().as_bytes()) {
            unsafe {
                let mut stat: libc::statvfs = std::mem::zeroed();
                if libc::statvfs(c_path.as_ptr(), &mut stat) == 0 {
                    let block_size = if stat.f_frsize > 0 {
                        stat.f_frsize as u64
                    } else {
                        stat.f_bsize as u64
                    };
                    return (stat.f_bavail as u64).saturating_mul(block_size);
                }
            }
        }
        0
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use tempfile::tempdir;

    #[test]
    fn test_query_available_disk_space_returns_real_nonzero_bytes() {
        let tmp = tempdir().unwrap();
        let avail = query_available_disk_space(tmp.path());
        assert!(avail > 0, "Expected non-zero free disk space, got 0");
    }
}
