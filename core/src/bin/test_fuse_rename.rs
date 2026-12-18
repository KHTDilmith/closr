use std::fs::File;
use std::path::Path;

fn main() {
    let test_dir = Path::new("/sdcard/Download/BesideBench/fuse_rename_test");
    let _ = std::fs::remove_dir_all(test_dir);
    std::fs::create_dir_all(test_dir).unwrap();

    let src = test_dir.join("src.txt");
    let dst = test_dir.join("dst.txt");
    let link = test_dir.join("link.txt");

    std::fs::write(&src, b"source data").unwrap();
    std::fs::write(&dst, b"existing data").unwrap();

    // 1. Test hard_link on FUSE
    let link_res = std::fs::hard_link(&src, &link);
    println!("TEST 1 - hard_link on FUSE: {:?}", link_res);

    // 2. Test renameat2 RENAME_NOREPLACE (flag 1) on Android FUSE
    #[cfg(target_os = "android")]
    {
        use std::ffi::CString;
        use std::os::unix::ffi::OsStrExt;
        let c_src = CString::new(src.as_os_str().as_bytes()).unwrap();
        let c_dst = CString::new(dst.as_os_str().as_bytes()).unwrap();

        // SYS_renameat2 is 276 on aarch64
        let ret = unsafe {
            libc::syscall(
                libc::SYS_renameat2,
                libc::AT_FDCWD,
                c_src.as_ptr(),
                libc::AT_FDCWD,
                c_dst.as_ptr(),
                1u32, // RENAME_NOREPLACE
            )
        };
        let err = std::io::Error::last_os_error();
        println!(
            "TEST 2 (collision) - renameat2(RENAME_NOREPLACE) ret: {}, err: {:?}",
            ret,
            if ret < 0 { Some(err) } else { None }
        );

        let non_exist = test_dir.join("non_exist.txt");
        let c_non_exist = CString::new(non_exist.as_os_str().as_bytes()).unwrap();
        let ret2 = unsafe {
            libc::syscall(
                libc::SYS_renameat2,
                libc::AT_FDCWD,
                c_src.as_ptr(),
                libc::AT_FDCWD,
                c_non_exist.as_ptr(),
                1u32, // RENAME_NOREPLACE
            )
        };
        let err2 = std::io::Error::last_os_error();
        println!(
            "TEST 2 (no collision) - renameat2(RENAME_NOREPLACE) ret: {}, err: {:?}",
            ret2,
            if ret2 < 0 { Some(err2) } else { None }
        );
    }

    // 3. Test directory fsync on FUSE
    let dir_file = File::open(test_dir);
    match dir_file {
        Ok(f) => {
            let sync_res = f.sync_all();
            println!("TEST 3 - dir.sync_all() on FUSE: {:?}", sync_res);
        }
        Err(e) => {
            println!("TEST 3 - open dir on FUSE failed: {:?}", e);
        }
    }
}
