use std::fs::{File, OpenOptions};
use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::time::Instant;

fn run_multithread_baseline(dest_dir: &Path, num_threads: usize, total_files: usize) -> (f64, f64) {
    let _ = std::fs::remove_dir_all(dest_dir);
    std::fs::create_dir_all(dest_dir).unwrap();

    let files_per_thread = total_files / num_threads;
    let payload = Arc::new(vec![0xAAu8; 100 * 1024]);
    let dest_dir = Arc::new(dest_dir.to_path_buf());

    let t0 = Instant::now();
    let mut handles = Vec::new();

    for tid in 0..num_threads {
        let payload = Arc::clone(&payload);
        let dest_dir = Arc::clone(&dest_dir);
        let handle = std::thread::spawn(move || {
            let mut file_times = Vec::new();
            for i in 0..files_per_thread {
                let tf_start = Instant::now();
                let part_path = dest_dir.join(format!("thread_{}_file_{}.part", tid, i));
                let final_path = dest_dir.join(format!("thread_{}_file_{}.dat", tid, i));

                // 1. Open .part & write & sync1
                let mut f = OpenOptions::new()
                    .write(true)
                    .create_new(true)
                    .open(&part_path)
                    .unwrap();
                f.write_all(&payload).unwrap();
                f.flush().unwrap();
                f.sync_all().unwrap();
                drop(f);

                // 2. Baseline copy to final destination & sync2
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
                    dst.sync_all().unwrap();
                }

                // 3. Remove .part
                std::fs::remove_file(&part_path).unwrap();

                file_times.push(tf_start.elapsed().as_secs_f64() * 1000.0);
            }
            file_times
        });
        handles.push(handle);
    }

    for h in handles {
        h.join().unwrap();
    }
    let elapsed = t0.elapsed().as_secs_f64();
    let ms_per_file = elapsed / total_files as f64 * 1000.0;
    (elapsed, ms_per_file)
}

fn main() {
    let base_dir = PathBuf::from("/sdcard/Download/BesideBench/fuse_scaling");
    println!("=== BASELINE FUSE MULTI-THREAD SCALING (50x100 KB, EXACT BASELINE SEQUENCE) ===");

    // Randomized order of 5 repeats for 1, 2, 4 threads: 15 runs total
    let mut schedule = Vec::new();
    for _ in 0..5 {
        schedule.push(1);
        schedule.push(2);
        schedule.push(4);
    }
    // Simple deterministic shuffle
    let mut seed = 42u64;
    for i in (1..schedule.len()).rev() {
        seed = seed.wrapping_mul(6364136223846793005).wrapping_add(1);
        let j = (seed % (i as u64 + 1)) as usize;
        schedule.swap(i, j);
    }

    let mut res1 = Vec::new();
    let mut res2 = Vec::new();
    let mut res4 = Vec::new();

    for (step, &threads) in schedule.iter().enumerate() {
        let (elapsed, ms_per_file) = run_multithread_baseline(&base_dir, threads, 50);
        println!(
            "Run {:02}/15 [Threads: {}]: elapsed: {:.3} s, ms/file: {:.2} ms",
            step + 1,
            threads,
            elapsed,
            ms_per_file
        );
        match threads {
            1 => res1.push(elapsed),
            2 => res2.push(elapsed),
            4 => res4.push(elapsed),
            _ => unreachable!(),
        }
    }

    fn stats(v: &[f64]) -> (f64, f64, f64) {
        let mut s = v.to_vec();
        s.sort_by(|a, b| a.partial_cmp(b).unwrap());
        let mean = s.iter().sum::<f64>() / s.len() as f64;
        let med = s[s.len() / 2];
        let sd = (s.iter().map(|x| (x - mean).powi(2)).sum::<f64>() / (s.len() - 1) as f64).sqrt();
        (med, mean, sd)
    }

    println!("\n=== FUSE BASELINE SCALING SUMMARY (5 REPEATS EACH) ===");
    let (med1, mean1, sd1) = stats(&res1);
    let (med2, mean2, sd2) = stats(&res2);
    let (med4, mean4, sd4) = stats(&res4);

    println!(
        "1 Worker : Median={:.3}s, Mean={:.3}s +- {:.3}s, Speedup=1.00x",
        med1, mean1, sd1
    );
    println!(
        "2 Workers: Median={:.3}s, Mean={:.3}s +- {:.3}s, Speedup={:.2}x",
        med2,
        mean2,
        sd2,
        mean1 / mean2
    );
    println!(
        "4 Workers: Median={:.3}s, Mean={:.3}s +- {:.3}s, Speedup={:.2}x",
        med4,
        mean4,
        sd4,
        mean1 / mean4
    );
}
