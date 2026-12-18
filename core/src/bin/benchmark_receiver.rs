use beside_core::identity::load_or_generate_device_identity;
use beside_core::protocol::messages::{ManifestEntry, TransferDecision};
use beside_core::transfer::receiver::{receive_transfer_with_batch_approval, TransferReceived};
use beside_core::transport::tls::create_trust_store_server_tls_config_with_holder;
use std::path::PathBuf;
use std::sync::Arc;
use std::time::Duration;
use tokio::net::TcpListener;
use tokio_rustls::TlsAcceptor;
use uuid::Uuid;

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let args: Vec<String> = std::env::args().collect();
    let port = if args.len() > 1 {
        args[1].parse::<u16>().unwrap_or(61734)
    } else {
        61734
    };

    let (config_dir, dest_dir) = if cfg!(target_os = "android") {
        (
            PathBuf::from("/data/local/tmp/bench_config"),
            PathBuf::from("/sdcard/Download/BesideBench/Received"),
        )
    } else {
        let user_profile = std::env::var("USERPROFILE").unwrap_or_else(|_| ".".into());
        (
            PathBuf::from(&user_profile)
                .join("Documents")
                .join("beside_config"),
            PathBuf::from(&user_profile)
                .join("Downloads")
                .join("Beside"),
        )
    };
    std::fs::create_dir_all(&dest_dir)?;

    let cert = load_or_generate_device_identity(&config_dir, "Thisal Laptop")?;
    println!("[BENCH_RECV] Loaded identity: {}", cert.fingerprint);

    let check_fn = Arc::new(|_fp: &str| true);
    let server_cfg = create_trust_store_server_tls_config_with_holder(&cert, check_fn, None)?;
    let acceptor = TlsAcceptor::from(Arc::new(server_cfg));

    let addr = format!("0.0.0.0:{}", port);
    let listener = TcpListener::bind(&addr).await?;
    println!(
        "[BENCH_RECV] Listening on {} (saving to {})",
        addr,
        dest_dir.display()
    );

    loop {
        let (tcp_stream, peer_addr) = listener.accept().await?;
        let _ = tcp_stream.set_nodelay(true);
        println!("[BENCH_RECV] Accepted TCP from {}", peer_addr);

        let acceptor_clone = acceptor.clone();
        let dest_dir_clone = dest_dir.clone();

        tokio::spawn(async move {
            match acceptor_clone.accept(tcp_stream).await {
                Ok(mut tls_stream) => {
                    let (_, session) = tls_stream.get_ref();
                    println!("[BENCH_RECV] TLS handshake succeeded with {}. Version: {:?}, CipherSuite: {:?}", 
                        peer_addr, session.protocol_version(), session.negotiated_cipher_suite());
                    let res = receive_transfer_with_batch_approval(
                        &mut tls_stream,
                        &dest_dir_clone,
                        100 * 1024 * 1024 * 1024,
                        |_id: Uuid, _size: u64, _preview: &str| TransferDecision::Accept,
                        |_id: Uuid, _name: &str, _size: u64| TransferDecision::Accept,
                        |_id: Uuid, _count: u32, _total: u64, _manifest: &[ManifestEntry]| {
                            TransferDecision::Accept
                        },
                        None,
                        Duration::from_secs(60),
                        None,
                        None,
                    )
                    .await;

                    match res {
                        Ok(transfer) => match transfer {
                            TransferReceived::Batch(b) => {
                                println!(
                                    "[BENCH_RECV_DONE] Batch {}: {}/{} files ({} bytes)",
                                    b.transfer_id, b.succeeded_files, b.total_files, b.total_bytes
                                );
                            }
                            TransferReceived::File(path) => {
                                println!("[BENCH_RECV_DONE] File saved at {}", path.display());
                            }
                            _ => println!("[BENCH_RECV_DONE] Other transfer completed"),
                        },
                        Err(e) => {
                            eprintln!("[BENCH_RECV_ERR] Transfer failed: {}", e);
                        }
                    }
                }
                Err(e) => {
                    eprintln!(
                        "[BENCH_RECV_ERR] TLS handshake failed from {}: {}",
                        peer_addr, e
                    );
                }
            }
        });
    }
}
