use crate::error::FileError;
use std::path::{Path, PathBuf};

/// Splits a filename into its stem and extension.
/// e.g. "report.tar.gz" -> ("report.tar", Some("gz")), "notes" -> ("notes", None).
pub fn split_stem_and_ext(filename: &str) -> (&str, Option<&str>) {
    match filename.rfind('.') {
        Some(idx) if idx > 0 && idx < filename.len() - 1 => {
            (&filename[..idx], Some(&filename[idx + 1..]))
        }
        _ => (filename, None),
    }
}

#[cfg(unix)]
fn atomic_rename_noreplace(from: &Path, to: &Path) -> std::io::Result<()> {
    use std::ffi::CString;
    use std::os::unix::ffi::OsStrExt;

    let from_c = CString::new(from.as_os_str().as_bytes())
        .map_err(|e| std::io::Error::new(std::io::ErrorKind::InvalidInput, e))?;
    let to_c = CString::new(to.as_os_str().as_bytes())
        .map_err(|e| std::io::Error::new(std::io::ErrorKind::InvalidInput, e))?;

    #[cfg(target_os = "android")]
    let ret = unsafe {
        libc::syscall(
            libc::SYS_renameat2,
            libc::AT_FDCWD,
            from_c.as_ptr(),
            libc::AT_FDCWD,
            to_c.as_ptr(),
            1u32, // RENAME_NOREPLACE
        )
    };

    #[cfg(all(target_os = "linux", not(target_os = "android")))]
    let ret = unsafe {
        libc::renameat2(
            libc::AT_FDCWD,
            from_c.as_ptr(),
            libc::AT_FDCWD,
            to_c.as_ptr(),
            libc::RENAME_NOREPLACE,
        )
    };

    #[cfg(not(any(target_os = "android", target_os = "linux")))]
    let ret = -1; // Fallback on other Unixes without renameat2

    if ret == 0 {
        Ok(())
    } else {
        Err(std::io::Error::last_os_error())
    }
}

#[cfg(windows)]
fn atomic_rename_noreplace(from: &Path, to: &Path) -> std::io::Result<()> {
    use std::os::windows::ffi::OsStrExt;
    let mut from_wide: Vec<u16> = from.as_os_str().encode_wide().collect();
    from_wide.push(0);
    let mut to_wide: Vec<u16> = to.as_os_str().encode_wide().collect();
    to_wide.push(0);

    #[link(name = "kernel32")]
    extern "system" {
        fn MoveFileExW(
            lpExistingFileName: *const u16,
            lpNewFileName: *const u16,
            dwFlags: u32,
        ) -> i32;
    }

    let ret = unsafe {
        MoveFileExW(
            from_wide.as_ptr(),
            to_wide.as_ptr(),
            0, // 0 = Do NOT replace existing
        )
    };
    if ret != 0 {
        Ok(())
    } else {
        let err = std::io::Error::last_os_error();
        // ERROR_FILE_EXISTS (80) or ERROR_ALREADY_EXISTS (183)
        if err.raw_os_error() == Some(80) || err.raw_os_error() == Some(183) {
            Err(std::io::Error::new(std::io::ErrorKind::AlreadyExists, err))
        } else {
            Err(err)
        }
    }
}

#[cfg(not(any(unix, windows)))]
fn atomic_rename_noreplace(_from: &Path, _to: &Path) -> std::io::Result<()> {
    Err(std::io::Error::new(std::io::ErrorKind::Unsupported, "unsupported platform"))
}

/// Atomically finalizes a .part file into the destination directory without overwriting.
/// Uses native atomic rename without replace (`renameat2` on Linux/Android, `MoveFileExW` on Windows)
/// to eliminate redundant userland data copy and double fsync.
/// If a collision occurs, retries with `name (1).ext`, `name (2).ext`, and so on.
/// Gracefully falls back to bounded streaming copy if atomic rename is not supported by the filesystem (e.g. EXDEV).
pub async fn finalize_part_file(
    part_path: &Path,
    dest_dir: &Path,
    sanitized_name: &str,
) -> Result<PathBuf, FileError> {
    tokio::fs::create_dir_all(dest_dir).await?;

    let (stem, ext) = split_stem_and_ext(sanitized_name);
    let mut counter = 0usize;

    loop {
        let candidate_name = if counter == 0 {
            sanitized_name.to_string()
        } else {
            match ext {
                Some(ext_str) => format!("{} ({}).{}", stem, counter, ext_str),
                None => format!("{} ({})", stem, counter),
            }
        };

        let candidate_path = dest_dir.join(&candidate_name);

        // Fast path: Attempt atomic non-replacing rename
        match atomic_rename_noreplace(part_path, &candidate_path) {
            Ok(()) => {
                #[cfg(unix)]
                {
                    if let Ok(dir_file) = std::fs::File::open(dest_dir) {
                        let _ = dir_file.sync_all();
                    }
                }
                return Ok(candidate_path);
            }
            Err(e) if e.kind() == std::io::ErrorKind::AlreadyExists || e.raw_os_error() == Some(17) => {
                // Destination exists; try next numbered candidate
                counter += 1;
                continue;
            }
            Err(_) => {
                // If atomic rename returned unsupported / cross-device (EXDEV),
                // fall through to safe claim-and-stream copy fallback.
            }
        }

        // Fallback path: Claim destination file with create_new(true) and stream copy
        match tokio::fs::OpenOptions::new()
            .write(true)
            .create_new(true)
            .open(&candidate_path)
            .await
        {
            Ok(file) => {
                // Keep the claim only once its contents are durable. Drop also runs on cancellation.
                struct Claim<'a>(Option<&'a Path>);
                impl Drop for Claim<'_> {
                    fn drop(&mut self) {
                        if let Some(path) = self.0 {
                            let _ = std::fs::remove_file(path);
                        }
                    }
                }
                let mut claim = Claim(Some(&candidate_path));
                let mut claimed_file = file;
                let mut part_file = tokio::fs::File::open(part_path).await?;
                tokio::io::copy(&mut part_file, &mut claimed_file).await?;
                claimed_file.sync_all().await?;

                drop(claimed_file);
                drop(part_file);
                claim.0 = None;
                drop(claim);

                // Clean up .part file
                let _ = tokio::fs::remove_file(part_path).await;

                return Ok(candidate_path);
            }
            Err(e) if e.kind() == std::io::ErrorKind::AlreadyExists => {
                counter += 1;
            }
            Err(e) => return Err(FileError::Io(e)),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use tempfile::tempdir;
    use tokio::io::AsyncWriteExt;

    #[tokio::test]
    async fn test_auto_rename_on_collision() {
        let dir = tempdir().unwrap();
        let dest_dir = dir.path();

        // 1. Create an existing "file.txt"
        let existing = dest_dir.join("file.txt");
        let mut f = tokio::fs::File::create(&existing).await.unwrap();
        f.write_all(b"existing content").await.unwrap();
        f.sync_all().await.unwrap();
        drop(f);

        // 2. Create a .part file
        let part_path = dest_dir.join("incoming.part");
        let mut p = tokio::fs::File::create(&part_path).await.unwrap();
        p.write_all(b"new incoming content 1").await.unwrap();
        p.sync_all().await.unwrap();
        drop(p);

        // 3. Finalize: should create file (1).txt
        let final1 = finalize_part_file(&part_path, dest_dir, "file.txt")
            .await
            .unwrap();
        assert_eq!(final1.file_name().unwrap(), "file (1).txt");
        assert!(!part_path.exists());

        // Verify original was not overwritten
        let existing_data = tokio::fs::read(&existing).await.unwrap();
        assert_eq!(existing_data, b"existing content");

        // 4. Create another .part file and finalize: should create file (2).txt
        let part_path2 = dest_dir.join("incoming2.part");
        let mut p2 = tokio::fs::File::create(&part_path2).await.unwrap();
        p2.write_all(b"new incoming content 2").await.unwrap();
        p2.sync_all().await.unwrap();
        drop(p2);

        let final2 = finalize_part_file(&part_path2, dest_dir, "file.txt")
            .await
            .unwrap();
        assert_eq!(final2.file_name().unwrap(), "file (2).txt");
    }

    #[tokio::test]
    async fn test_concurrent_same_name_transfers() {
        let dir = tempdir().unwrap();
        let dest_dir = dir.path().to_path_buf();

        let part1 = dest_dir.join("tx1.part");
        let part2 = dest_dir.join("tx2.part");

        tokio::fs::write(&part1, b"content from transfer 1")
            .await
            .unwrap();
        tokio::fs::write(&part2, b"content from transfer 2")
            .await
            .unwrap();

        let d1 = dest_dir.clone();
        let p1 = part1.clone();
        let t1 =
            tokio::spawn(async move { finalize_part_file(&p1, &d1, "photo.jpg").await.unwrap() });

        let d2 = dest_dir.clone();
        let p2 = part2.clone();
        let t2 =
            tokio::spawn(async move { finalize_part_file(&p2, &d2, "photo.jpg").await.unwrap() });

        let (res1, res2) = tokio::join!(t1, t2);
        let path1 = res1.unwrap();
        let path2 = res2.unwrap();

        // Both succeeded and created distinct files
        assert_ne!(path1, path2);
        assert!(path1.exists());
        assert!(path2.exists());

        let names: Vec<String> = vec![
            path1.file_name().unwrap().to_str().unwrap().to_string(),
            path2.file_name().unwrap().to_str().unwrap().to_string(),
        ];
        assert!(names.contains(&"photo.jpg".to_string()));
        assert!(names.contains(&"photo (1).jpg".to_string()));

        // Verify neither content was overwritten
        let data1 = tokio::fs::read(&path1).await.unwrap();
        let data2 = tokio::fs::read(&path2).await.unwrap();
        assert!(
            (data1 == b"content from transfer 1" && data2 == b"content from transfer 2")
                || (data1 == b"content from transfer 2" && data2 == b"content from transfer 1")
        );
    }

    #[tokio::test]
    async fn test_retry_after_interrupted_transfer_overwrites_part() {
        let dir = tempdir().unwrap();
        let dest_dir = dir.path();

        // Orphaned stale part file from crash
        let stale_part = dest_dir.join("orphaned_crash.part");
        tokio::fs::write(&stale_part, b"partial junk from crash")
            .await
            .unwrap();

        // New transfer comes in for "document.pdf"
        let new_part = dest_dir.join("new_incoming.part");
        tokio::fs::write(&new_part, b"complete valid pdf data")
            .await
            .unwrap();

        let finalized = finalize_part_file(&new_part, dest_dir, "document.pdf")
            .await
            .unwrap();
        assert_eq!(finalized.file_name().unwrap(), "document.pdf");
        assert_eq!(
            tokio::fs::read(&finalized).await.unwrap(),
            b"complete valid pdf data"
        );
        assert!(stale_part.exists());
    }

    #[tokio::test]
    async fn failed_copy_releases_destination() {
        let dir = tempdir().unwrap();
        let missing = dir.path().join("absent.part");
        assert!(finalize_part_file(&missing, dir.path(), "document").await.is_err());
        assert!(!dir.path().join("document").exists());
    }
}
