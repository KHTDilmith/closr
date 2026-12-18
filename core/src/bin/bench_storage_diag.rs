use sha2::{Digest, Sha256};
use std::fs::{File, OpenOptions};
use std::io::{Read, Write};
use std::path::Path;
use std::time::Instant;

fn run_diagnostic(dest_dir: &Path, label: &str) {
    let _ = std::fs::remove_dir_all(dest_dir);
    std::fs::create_dir_all(dest_dir).unwrap();

    let num_files = 50;
    let file_size = 100 * 1024; // 100 KB
    let payload = vec![0x55u8; file_size];

    let mut open_times = Vec::new();
    let mut write_times = Vec::new();
    let mut fsync1_times = Vec::new();
    let mut hash_times = Vec::new();
    let mut copy_times = Vec::new();
    let mut fsync2_times = Vec::new();
    let mut unlink_times = Vec::new();
    let mut total_per_file = Vec::new();

    let t_all_start = Instant::now();

    for i in 0..num_files {
        let t_file_start = Instant::now();
        let part_path = dest_dir.join(format!("file_{}.part", i));
        let final_path = dest_dir.join(format!("file_{}.dat", i));

        // 1. Open .part file
        let t0 = Instant::now();
        let mut part = OpenOptions::new()
            .write(true)
            .create_new(true)
            .open(&part_path)
            .unwrap();
        open_times.push(t0.elapsed().as_secs_f64() * 1000.0);

        // 2. Write payload
        let t1 = Instant::now();
        part.write_all(&payload).unwrap();
        part.flush().unwrap();
        write_times.push(t1.elapsed().as_secs_f64() * 1000.0);

        // 3. Fsync #1
        let t2 = Instant::now();
        part.sync_all().unwrap();
        fsync1_times.push(t2.elapsed().as_secs_f64() * 1000.0);
        drop(part);

        // 4. Compute SHA-256
        let t3 = Instant::now();
        let mut hasher = Sha256::new();
        hasher.update(&payload);
        let _hash = hasher.finalize();
        hash_times.push(t3.elapsed().as_secs_f64() * 1000.0);

        // 5. Finalize copy (re-read & copy)
        let t4 = Instant::now();
        {
            let mut src = File::open(&part_path).unwrap();
            let mut dst = OpenOptions::new()
                .write(true)
                .create_new(true)
                .open(&final_path)
                .unwrap();
            let mut buf = [0u8; 65536];
            loop {
                let n = src.read(&mut buf).unwrap();
                if n == 0 {
                    break;
                }
                dst.write_all(&buf[..n]).unwrap();
            }
            dst.flush().unwrap();

            // 6. Fsync #2
            let t5 = Instant::now();
            dst.sync_all().unwrap();
            fsync2_times.push(t5.elapsed().as_secs_f64() * 1000.0);
        }
        copy_times.push(t4.elapsed().as_secs_f64() * 1000.0 - fsync2_times.last().unwrap());

        // 7. Unlink .part
        let t6 = Instant::now();
        std::fs::remove_file(&part_path).unwrap();
        unlink_times.push(t6.elapsed().as_secs_f64() * 1000.0);

        total_per_file.push(t_file_start.elapsed().as_secs_f64() * 1000.0);
    }

    let t_all_elapsed = t_all_start.elapsed().as_secs_f64();

    fn stats(v: &[f64]) -> (f64, f64, f64, f64) {
        let mut s = v.to_vec();
        s.sort_by(|a, b| a.partial_cmp(b).unwrap());
        let mean = s.iter().sum::<f64>() / s.len() as f64;
        let med = s[s.len() / 2];
        let p90 = s[(s.len() as f64 * 0.90) as usize];
        let p99 = s[(s.len() as f64 * 0.98) as usize];
        (med, mean, p90, p99)
    }

    let (tot_med, tot_mean, tot_p90, tot_p99) = stats(&total_per_file);
    let (open_med, open_mean, _, _) = stats(&open_times);
    let (wr_med, wr_mean, _, _) = stats(&write_times);
    let (fs1_med, fs1_mean, _, _) = stats(&fsync1_times);
    let (h_med, h_mean, _, _) = stats(&hash_times);
    let (cp_med, cp_mean, _, _) = stats(&copy_times);
    let (fs2_med, fs2_mean, _, _) = stats(&fsync2_times);
    let (un_med, un_mean, _, _) = stats(&unlink_times);

    println!("==========================================================");
    println!("STORAGE DIAGNOSTIC: {}", label);
    println!("Path: {}", dest_dir.display());
    println!(
        "Total 50 Files (5.12 MB): {:.3}s ({:.2} MB/s)",
        t_all_elapsed,
        5.0 / t_all_elapsed
    );
    println!(
        "Per-File Total ms:  Median={:.2}ms | Mean={:.2}ms | p90={:.2}ms | p99={:.2}ms",
        tot_med, tot_mean, tot_p90, tot_p99
    );
    println!(
        "  - Open .part:     Median={:.2}ms (Mean={:.2}ms)",
        open_med, open_mean
    );
    println!(
        "  - Write 100 KB:   Median={:.2}ms (Mean={:.2}ms)",
        wr_med, wr_mean
    );
    println!(
        "  - Fsync #1:       Median={:.2}ms (Mean={:.2}ms)",
        fs1_med, fs1_mean
    );
    println!(
        "  - SHA-256:        Median={:.2}ms (Mean={:.2}ms)",
        h_med, h_mean
    );
    println!(
        "  - Copy to dest:   Median={:.2}ms (Mean={:.2}ms)",
        cp_med, cp_mean
    );
    println!(
        "  - Fsync #2:       Median={:.2}ms (Mean={:.2}ms)",
        fs2_med, fs2_mean
    );
    println!(
        "  - Unlink .part:   Median={:.2}ms (Mean={:.2}ms)",
        un_med, un_mean
    );
    println!("==========================================================");

    // Also output JSON for scripting
    println!("[DIAG_JSON] {{\"label\": \"{}\", \"total_sec\": {:.4}, \"per_file_med\": {:.2}, \"fsync1_med\": {:.2}, \"fsync2_med\": {:.2}, \"copy_med\": {:.2}}}",
        label, t_all_elapsed, tot_med, fs1_med, fs2_med, cp_med);
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    if args.len() > 1 && args[1] == "--both" {
        run_diagnostic(
            Path::new("/sdcard/Download/BesideBench/diag_real"),
            "Real Destination (/sdcard FUSE)",
        );
        run_diagnostic(
            Path::new("/data/local/tmp/diag_private"),
            "App-Private Directory (Internal ext4)",
        );
    } else if args.len() > 2 {
        run_diagnostic(Path::new(&args[1]), &args[2]);
    } else {
        run_diagnostic(Path::new("diag_real"), "Local Test");
    }
}
