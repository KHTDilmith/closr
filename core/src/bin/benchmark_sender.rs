use beside_core::identity::load_or_generate_device_identity;
use beside_core::transfer::sender::{send_batch_with_throughput_monitor, BatchSendItem};
use beside_core::transfer::throughput::TransferProgressEvent;
use beside_core::transport::tls::create_client_tls_config;
use rustls::pki_types::ServerName;
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::time::{Duration, Instant};
use tokio::net::TcpStream;
use tokio::sync::mpsc;
use tokio_rustls::TlsConnector;

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let args: Vec<String> = std::env::args().collect();
    if args.len() < 4 {
        eprintln!("Usage: benchmark_sender <peer_addr> <peer_fp> <file_or_dir>");
        std::process::exit(1);
    }

    let peer_addr = &args[1];
    let peer_fp = &args[2];
    let file_path = &args[3];

    let config_dir = if args.len() > 4 {
        PathBuf::from(&args[4])
    } else {
        let user_profile = std::env::var("USERPROFILE").unwrap_or_else(|_| ".".into());
        PathBuf::from(user_profile)
            .join("Documents")
            .join("beside_config")
    };
    let dev_name = if args.len() > 5 {
        args[5].as_str()
    } else {
        "Thisal Laptop"
    };
    let cert = load_or_generate_device_identity(&config_dir, dev_name)?;
    println!("[BENCH] Sender fingerprint: {}", cert.fingerprint);

    let p = Path::new(file_path);
    let mut items = Vec::new();
    if p.is_dir() {
        for entry in std::fs::read_dir(p)? {
            let entry = entry?;
            let path = entry.path();
            if path.is_file() {
                let size = entry.metadata()?.len();
                let dir_name = p.file_name().unwrap().to_string_lossy().to_string();
                let os_name = entry.file_name();
                let file_name = os_name.to_string_lossy();
                let relpath = format!("{}/{}", dir_name, file_name);
                items.push(BatchSendItem {
                    relpath,
                    full_path: path,
                    size,
                    mtime: None,
                });
            }
        }
    } else {
        let size = std::fs::metadata(p)?.len();
        items.push(BatchSendItem {
            relpath: p.file_name().unwrap().to_string_lossy().to_string(),
            full_path: p.to_path_buf(),
            size,
            mtime: None,
        });
    }

    let total_bytes: u64 = items.iter().map(|i| i.size).sum();
    println!(
        "[BENCH] Connecting to {} with peer_fp {}...",
        peer_addr, peer_fp
    );
    println!(
        "[BENCH] Prepared {} items ({} bytes).",
        items.len(),
        total_bytes
    );

    let t_init = Instant::now();
    let tcp_stream = TcpStream::connect(peer_addr).await?;
    let _ = tcp_stream.set_nodelay(true);
    let tcp_connect_ms = t_init.elapsed().as_secs_f64() * 1000.0;
    let t_tls_start = Instant::now();
    let tls_config = create_client_tls_config(&cert, peer_fp)?;
    let connector = TlsConnector::from(Arc::new(tls_config));
    let server_name = ServerName::try_from("localhost".to_string())?;
    let mut tls_stream = connector.connect(server_name, tcp_stream).await?;
    let tls_handshake_ms = t_tls_start.elapsed().as_secs_f64() * 1000.0;
    let (_, session) = tls_stream.get_ref();
    println!(
        "[BENCH] TLS connected. Version: {:?}, CipherSuite: {:?}",
        session.protocol_version(),
        session.negotiated_cipher_suite()
    );
    println!(
        "[TIMING] tcp_connect_ms={:.2} tls_handshake_ms={:.2}",
        tcp_connect_ms, tls_handshake_ms
    );
    let (event_tx, mut event_rx) = mpsc::unbounded_channel::<TransferProgressEvent>();

    let t_stream_start = Arc::new(tokio::sync::Mutex::new(None));
    let t_stream_clone = t_stream_start.clone();

    tokio::spawn(async move {
        while let Some(evt) = event_rx.recv().await {
            if let TransferProgressEvent::Progress {
                bytes_transferred: 0,
                ..
            } = evt
            {
                let mut guard = t_stream_clone.lock().await;
                if guard.is_none() {
                    *guard = Some(Instant::now());
                }
            }
        }
    });

    let res = send_batch_with_throughput_monitor(
        &mut tls_stream,
        items,
        None,
        Duration::from_secs(60),
        None,
        Some(event_tx),
    )
    .await?;

    let t_end = Instant::now();
    let total_elapsed = t_end.duration_since(t_init);
    let stream_elapsed = {
        let guard = t_stream_start.lock().await;
        guard
            .map(|t| t_end.duration_since(t))
            .unwrap_or(total_elapsed)
    };

    let total_sec = total_elapsed.as_secs_f64();
    let stream_sec = stream_elapsed.as_secs_f64();
    let mb = total_bytes as f64 / (1024.0 * 1024.0);

    let stream_mb_s = mb / stream_sec;
    let stream_mbps = (total_bytes as f64 * 8.0) / (stream_sec * 1_000_000.0);

    let total_mb_s = mb / total_sec;
    let total_mbps = (total_bytes as f64 * 8.0) / (total_sec * 1_000_000.0);

    println!("[BENCH_RESULT] TransferId: {}", res.transfer_id);
    println!("[BENCH_RESULT] TotalFiles: {}", res.total_files);
    println!("[BENCH_RESULT] TotalBytes: {}", res.total_bytes);
    println!("[BENCH_RESULT] Succeeded: {}", res.succeeded_files);
    println!("[BENCH_RESULT] Failures: {:?}", res.failed_files);
    println!("[BENCH_RESULT] TotalEndToEndSec: {:.4}", total_sec);
    println!("[BENCH_RESULT] StreamDurationSec: {:.4}", stream_sec);
    println!("[BENCH_RESULT] StreamThroughputMBs: {:.4}", stream_mb_s);
    println!("[BENCH_RESULT] StreamThroughputMbps: {:.4}", stream_mbps);
    println!("[BENCH_RESULT] EndToEndThroughputMBs: {:.4}", total_mb_s);
    println!("[BENCH_RESULT] EndToEndThroughputMbps: {:.4}", total_mbps);

    Ok(())
}
