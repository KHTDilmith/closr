use beside_core::crypto::cert::DeviceCert;
use beside_core::protocol::messages::TransferDecision;
use beside_core::transfer::receiver::receive_file;
use beside_core::transfer::sender::send_file;
use beside_core::transport::tls::{create_client_tls_config, create_server_tls_config};
use rustls::pki_types::ServerName;
use sha2::{Digest, Sha256};
use std::pin::Pin;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::Arc;
use std::task::{Context, Poll};
use tempfile::tempdir;
use tokio::io::{AsyncRead, ReadBuf};
use tokio::net::{TcpListener, TcpStream};
use tokio_rustls::{TlsAcceptor, TlsConnector};

#[cfg(windows)]
fn get_process_memory() -> (u64, u64) {
    use std::mem::MaybeUninit;
    use windows_sys::Win32::System::ProcessStatus::{
        K32GetProcessMemoryInfo, PROCESS_MEMORY_COUNTERS_EX,
    };
    use windows_sys::Win32::System::Threading::GetCurrentProcess;

    unsafe {
        let mut counters: MaybeUninit<PROCESS_MEMORY_COUNTERS_EX> = MaybeUninit::uninit();
        let handle = GetCurrentProcess();
        let size = std::mem::size_of::<PROCESS_MEMORY_COUNTERS_EX>() as u32;

        if K32GetProcessMemoryInfo(handle, counters.as_mut_ptr() as *mut _, size) != 0 {
            let counters = counters.assume_init();
            (counters.PrivateUsage as u64, counters.WorkingSetSize as u64)
        } else {
            (0, 0)
        }
    }
}

#[cfg(not(windows))]
fn get_process_memory() -> (u64, u64) {
    (0, 0)
}

/// A deterministic, bounded 1 GB streaming reader that generates bytes on the fly
/// without allocating 1 GB in memory.
struct StreamingPatternReader {
    total_bytes: u64,
    bytes_read: u64,
    hasher: Sha256,
    transferred_counter: Arc<AtomicU64>,
}

impl StreamingPatternReader {
    fn new(total_bytes: u64, counter: Arc<AtomicU64>) -> Self {
        Self {
            total_bytes,
            bytes_read: 0,
            hasher: Sha256::new(),
            transferred_counter: counter,
        }
    }

    fn finalize_hash(self) -> String {
        let result = self.hasher.finalize();
        let mut hex = String::with_capacity(64);
        for b in result {
            use std::fmt::Write;
            let _ = write!(&mut hex, "{:02x}", b);
        }
        hex
    }
}

impl AsyncRead for StreamingPatternReader {
    fn poll_read(
        mut self: Pin<&mut Self>,
        _cx: &mut Context<'_>,
        buf: &mut ReadBuf<'_>,
    ) -> Poll<std::io::Result<()>> {
        let remaining = self.total_bytes - self.bytes_read;
        if remaining == 0 {
            return Poll::Ready(Ok(()));
        }

        let to_fill = std::cmp::min(remaining, buf.remaining() as u64) as usize;
        // Generate chunk pattern in a fixed reusable buffer
        let mut chunk = vec![0u8; to_fill];
        let offset = self.bytes_read;
        for (i, byte) in chunk.iter_mut().enumerate() {
            *byte = ((offset + i as u64) % 251) as u8;
        }

        self.hasher.update(&chunk);
        buf.put_slice(&chunk);

        self.bytes_read += to_fill as u64;
        self.transferred_counter
            .store(self.bytes_read, Ordering::Relaxed);

        Poll::Ready(Ok(()))
    }
}

#[tokio::test]
#[ignore = "1 GB in-process benchmark takes ~160s CPU in debug mode; run explicitly with: cargo test --test memory_benchmark_1gb -- --ignored"]
async fn test_1gb_loopback_flat_memory() {
    let one_gb: u64 = 1024 * 1024 * 1024; // 1,073,741,824 bytes

    // 1. Set up TCP loopback listener and TLS mutual auth
    let server_cert = DeviceCert::generate("Server").unwrap();
    let client_cert = DeviceCert::generate("Client").unwrap();

    let server_cfg = create_server_tls_config(&server_cert, &client_cert.fingerprint).unwrap();
    let client_cfg = create_client_tls_config(&client_cert, &server_cert.fingerprint).unwrap();

    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let local_addr = listener.local_addr().unwrap();

    let acceptor = TlsAcceptor::from(Arc::new(server_cfg));
    let connector = TlsConnector::from(Arc::new(client_cfg));

    let temp_dir = tempdir().unwrap();
    let dest_dir = temp_dir.path().to_path_buf();

    // 2. Memory baseline
    let (baseline_private, baseline_ws) = get_process_memory();
    println!("\n=======================================================");
    println!("1 GB LOOPBACK MEMORY BENCHMARK");
    println!("=======================================================");
    println!(
        "Baseline Memory -> Private Bytes: {:.2} MB, Working Set: {:.2} MB",
        baseline_private as f64 / (1024.0 * 1024.0),
        baseline_ws as f64 / (1024.0 * 1024.0)
    );

    let transferred_counter = Arc::new(AtomicU64::new(0));
    let progress = transferred_counter.clone();

    // 3. Spawn memory sampling background task
    let sampling_stop = Arc::new(std::sync::atomic::AtomicBool::new(false));
    let stop_signal = sampling_stop.clone();

    let sampler_task = tokio::spawn(async move {
        let mut checkpoints = [false; 5]; // 0%, 25%, 50%, 75%, 100%
        let targets = [0u64, one_gb / 4, one_gb / 2, (3 * one_gb) / 4, one_gb];
        let labels = ["0%", "25%", "50%", "75%", "100%"];
        let mut results = Vec::new();
        let mut peak_private = 0u64;
        let mut peak_ws = 0u64;

        while !stop_signal.load(Ordering::Relaxed) {
            let current = progress.load(Ordering::Relaxed);
            let (priv_bytes, ws) = get_process_memory();
            if priv_bytes > peak_private {
                peak_private = priv_bytes;
            }
            if ws > peak_ws {
                peak_ws = ws;
            }

            for i in 0..5 {
                if !checkpoints[i] && current >= targets[i] {
                    checkpoints[i] = true;
                    results.push((labels[i], current, priv_bytes, ws));
                    println!(
                        "[{:>4}] Transferred: {:>10} bytes | Private: {:>7.2} MB | WS: {:>7.2} MB | ΔPrivate: {:>+6.2} MB",
                        labels[i],
                        current,
                        priv_bytes as f64 / (1024.0 * 1024.0),
                        ws as f64 / (1024.0 * 1024.0),
                        (priv_bytes as i64 - baseline_private as i64) as f64 / (1024.0 * 1024.0)
                    );
                }
            }
            tokio::time::sleep(tokio::time::Duration::from_millis(20)).await;
        }

        (results, peak_private, peak_ws)
    });

    // 4. Start receiver
    let dest_dir_clone = dest_dir.clone();
    let receiver_task = tokio::spawn(async move {
        let (tcp_stream, _) = listener.accept().await.unwrap();
        let mut tls_stream = acceptor.accept(tcp_stream).await.unwrap();
        receive_file(
            &mut tls_stream,
            &dest_dir_clone,
            10 * 1024 * 1024 * 1024, // 10 GB available
            |_id, _name, _size| TransferDecision::Accept,
            None,
        )
        .await
        .unwrap()
    });

    // 5. Start sender
    let sender_counter = transferred_counter.clone();
    let sender_task = tokio::spawn(async move {
        let tcp_stream = TcpStream::connect(local_addr).await.unwrap();
        let server_name = ServerName::try_from("localhost").unwrap().to_owned();
        let mut tls_stream = connector.connect(server_name, tcp_stream).await.unwrap();

        let reader = StreamingPatternReader::new(one_gb, sender_counter);
        let send_res = send_file(&mut tls_stream, "benchmark_1gb.dat", one_gb, reader, None).await;
        send_res
    });

    let send_res = sender_task.await.unwrap();
    assert!(
        send_res.is_ok(),
        "1 GB file send failed: {:?}",
        send_res.err()
    );

    let final_path = receiver_task.await.unwrap().expect("File should be saved");
    assert!(final_path.exists());

    // Stop sampler and collect readings
    sampling_stop.store(true, Ordering::Relaxed);
    let (_checkpoints, peak_private, peak_ws) = sampler_task.await.unwrap();

    // 6. Verify received file size and SHA-256 hash
    let metadata = tokio::fs::metadata(&final_path).await.unwrap();
    assert_eq!(
        metadata.len(),
        one_gb,
        "Received file size must be exactly 1 GB"
    );

    // Compute expected hash by running the pattern generator once through Sha256
    let dummy_counter = Arc::new(AtomicU64::new(0));
    let mut expected_reader = StreamingPatternReader::new(one_gb, dummy_counter);
    let mut buf = vec![0u8; 64 * 1024];
    loop {
        use tokio::io::AsyncReadExt;
        let n = expected_reader.read(&mut buf).await.unwrap();
        if n == 0 {
            break;
        }
    }
    let expected_hash = expected_reader.finalize_hash();

    // Compute actual hash from the saved file on disk (using streaming 64 KB chunks)
    let mut saved_file = tokio::fs::File::open(&final_path).await.unwrap();
    let mut disk_hasher = Sha256::new();
    let mut disk_buf = vec![0u8; 64 * 1024];
    loop {
        use tokio::io::AsyncReadExt;
        let n = saved_file.read(&mut disk_buf).await.unwrap();
        if n == 0 {
            break;
        }
        disk_hasher.update(&disk_buf[..n]);
    }
    let disk_result = disk_hasher.finalize();
    let mut actual_hash = String::with_capacity(64);
    for b in disk_result {
        use std::fmt::Write;
        let _ = write!(&mut actual_hash, "{:02x}", b);
    }

    println!("-------------------------------------------------------");
    println!("Expected SHA-256: {}", expected_hash);
    println!("Actual   SHA-256: {}", actual_hash);
    assert_eq!(actual_hash, expected_hash, "File hash MUST match!");

    let (final_private, final_ws) = get_process_memory();
    println!("-------------------------------------------------------");
    println!(
        "Final Memory    -> Private: {:.2} MB, Working Set: {:.2} MB",
        final_private as f64 / (1024.0 * 1024.0),
        final_ws as f64 / (1024.0 * 1024.0)
    );
    println!(
        "Peak Memory     -> Private: {:.2} MB, Working Set: {:.2} MB",
        peak_private as f64 / (1024.0 * 1024.0),
        peak_ws as f64 / (1024.0 * 1024.0)
    );

    let delta_private = peak_private.saturating_sub(baseline_private);
    println!(
        "Peak - Baseline ΔPrivate: {:.2} MB (threshold: 50.00 MB)",
        delta_private as f64 / (1024.0 * 1024.0)
    );
    println!("=======================================================\n");

    // Clean up received 1 GB file
    let _ = tokio::fs::remove_file(&final_path).await;
    assert!(!final_path.exists(), "Cleaned up 1 GB test file");

    // Assert memory flatness constraint (NFR-5: bounded memory, peak - baseline < 50 MB)
    #[cfg(windows)]
    {
        assert!(
            delta_private < 50 * 1024 * 1024,
            "Memory growth exceeded 50 MB limit! Peak ΔPrivate was {:.2} MB",
            delta_private as f64 / (1024.0 * 1024.0)
        );
    }
}
