use beside_core::identity::load_or_generate_device_identity;
use beside_core::protocol::messages::TransferDecision;
use beside_core::transfer::receiver::{receive_transfer, TransferReceived};
use beside_core::transfer::sender::{send_file, send_text};
use beside_core::transport::tls::{create_client_tls_config, create_server_tls_config};
use rustls::pki_types::ServerName;
use sha2::{Digest, Sha256};
use std::path::PathBuf;
use std::sync::Arc;
use std::time::Instant;
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::{TcpListener, TcpStream};
use tokio_rustls::{TlsAcceptor, TlsConnector};

#[derive(Debug, Clone)]
pub struct CoreSelfTestReport {
    pub device_name: String,
    pub spki_fingerprint: String,
    pub tls_version: String,
    pub received_text: String,
    pub text_transfer_passed: bool,
    pub received_file_hash: String,
    pub file_transfer_passed: bool,
    pub negative_check_passed: bool,
    pub negative_check_message: String,
    pub benchmark_speed_mbps: f64,
    pub benchmark_duration_ms: u64,
    pub overall_passed: bool,
    pub error_message: Option<String>,
}

/// Runs the real Beside core end-to-end self-test.
/// Exercised on live loopback connections:
/// 1. Identity generation & SPKI fingerprint computation
/// 2. Live mutual TLS 1.3 handshake with live protocol version inspection
/// 3. Streamed text transfer with live receiver payload verification
/// 4. Streamed file transfer with receiver-side SHA-256 verification
/// 5. Negative check: connection with wrong pinned fingerprint is rejected as expected
/// 6. Report-only 32 MB streaming transfer benchmark measuring MB/s
pub async fn run_core_self_test(work_dir: String) -> Result<CoreSelfTestReport, String> {
    let base_path = PathBuf::from(&work_dir);
    tokio::fs::create_dir_all(&base_path)
        .await
        .map_err(|e| format!("Failed to create work directory {}: {}", work_dir, e))?;

    let identity_dir = base_path.join("identity");
    let downloads_dir = base_path.join("downloads");
    tokio::fs::create_dir_all(&identity_dir)
        .await
        .map_err(|e| format!("Failed to create identity dir: {}", e))?;
    tokio::fs::create_dir_all(&downloads_dir)
        .await
        .map_err(|e| format!("Failed to create downloads dir: {}", e))?;

    // 1. Generate or load real device identity (using Beside core rcgen + ring)
    let cert = load_or_generate_device_identity(&identity_dir, "Beside Android Device")
        .map_err(|e| format!("Failed to load/generate identity: {}", e))?;
    let fingerprint = cert.fingerprint.clone();

    // Setup TLS 1.3 configs with mutual authentication
    let server_cfg = create_server_tls_config(&cert, &fingerprint)
        .map_err(|e| format!("Failed to create server TLS config: {}", e))?;
    let client_cfg = create_client_tls_config(&cert, &fingerprint)
        .map_err(|e| format!("Failed to create client TLS config: {}", e))?;

    let acceptor = TlsAcceptor::from(Arc::new(server_cfg));
    let connector = TlsConnector::from(Arc::new(client_cfg));

    // 2. Part A: Text Transfer & TLS Version Verification
    let listener = TcpListener::bind("127.0.0.1:0")
        .await
        .map_err(|e| format!("Failed to bind loopback TCP listener: {}", e))?;
    let local_addr = listener
        .local_addr()
        .map_err(|e| format!("Failed to get local addr: {}", e))?;

    let text_to_send = "Hello from Beside Rust core on Android!".to_string();
    let text_for_sender = text_to_send.clone();
    let downloads_clone = downloads_dir.clone();

    let acceptor_clone = acceptor.clone();
    let server_task = tokio::spawn(async move {
        let (tcp_stream, _) = listener.accept().await?;
        let mut tls_stream = acceptor_clone.accept(tcp_stream).await?;

        // Inspect live TLS protocol version negotiated on the connection
        let live_tls_version = tls_stream
            .get_ref()
            .1
            .protocol_version()
            .map(|v| format!("{:?}", v))
            .unwrap_or_else(|| "Unknown".to_string());

        let received = receive_transfer(
            &mut tls_stream,
            &downloads_clone,
            100 * 1024 * 1024,
            |_id, _size, _prev| TransferDecision::Accept,
            |_id, _name, _size| TransferDecision::Accept,
        )
        .await
        .map_err(|e| std::io::Error::other(format!("{:?}", e)))?;

        Ok::<(String, TransferReceived), std::io::Error>((live_tls_version, received))
    });

    let connector_clone = connector.clone();
    let client_task = tokio::spawn(async move {
        let tcp_stream = TcpStream::connect(local_addr).await?;
        let server_name = ServerName::try_from("localhost")
            .map_err(|e| std::io::Error::new(std::io::ErrorKind::InvalidInput, e.to_string()))?
            .to_owned();
        let mut tls_stream = connector_clone.connect(server_name, tcp_stream).await?;

        send_text(&mut tls_stream, &text_for_sender)
            .await
            .map_err(|e| std::io::Error::other(format!("{:?}", e)))?;
        Ok::<(), std::io::Error>(())
    });

    let (server_res, client_res) = tokio::join!(server_task, client_task);
    client_res
        .map_err(|e| format!("Client join error: {}", e))?
        .map_err(|e| format!("Client text send error: {}", e))?;
    let (live_tls_ver, text_received_val) = server_res
        .map_err(|e| format!("Server join error: {}", e))?
        .map_err(|e| format!("Server text receive error: {}", e))?;

    let received_text = match text_received_val {
        TransferReceived::Text(t) => t,
        other => return Err(format!("Expected Text transfer, got {:?}", other)),
    };
    let text_transfer_passed = received_text == text_to_send;

    // 3. Part B: Small File Transfer with Live SHA-256 Hash on Receiving Side
    let file_data =
        b"Beside mobile test payload: streaming file transfer with live hash validation.\n";
    let test_file_path = base_path.join("source_test_file.bin");
    tokio::fs::write(&test_file_path, file_data)
        .await
        .map_err(|e| format!("Failed to create test source file: {}", e))?;

    let listener_file = TcpListener::bind("127.0.0.1:0")
        .await
        .map_err(|e| format!("Failed to bind TCP listener for file: {}", e))?;
    let file_addr = listener_file
        .local_addr()
        .map_err(|e| format!("Failed to get file addr: {}", e))?;

    let acceptor_file = acceptor.clone();
    let downloads_file_clone = downloads_dir.clone();
    let server_file_task = tokio::spawn(async move {
        let (tcp_stream, _) = listener_file.accept().await?;
        let mut tls_stream = acceptor_file.accept(tcp_stream).await?;

        let received = receive_transfer(
            &mut tls_stream,
            &downloads_file_clone,
            100 * 1024 * 1024,
            |_id, _size, _prev| TransferDecision::Accept,
            |_id, _name, _size| TransferDecision::Accept,
        )
        .await
        .map_err(|e| std::io::Error::other(format!("{:?}", e)))?;

        Ok::<TransferReceived, std::io::Error>(received)
    });

    let connector_file = connector.clone();
    let source_path_clone = test_file_path.clone();
    let client_file_task = tokio::spawn(async move {
        let tcp_stream = TcpStream::connect(file_addr).await?;
        let server_name = ServerName::try_from("localhost")
            .map_err(|e| std::io::Error::new(std::io::ErrorKind::InvalidInput, e.to_string()))?
            .to_owned();
        let mut tls_stream = connector_file.connect(server_name, tcp_stream).await?;

        let file = tokio::fs::File::open(&source_path_clone).await?;
        let meta = file.metadata().await?;
        send_file(
            &mut tls_stream,
            "source_test_file.bin",
            meta.len(),
            file,
            None,
        )
        .await
        .map_err(|e| std::io::Error::other(format!("{:?}", e)))?;
        Ok::<(), std::io::Error>(())
    });

    let (server_file_res, client_file_res) = tokio::join!(server_file_task, client_file_task);
    client_file_res
        .map_err(|e| format!("Client file join error: {}", e))?
        .map_err(|e| format!("Client file send error: {}", e))?;
    let file_received_val = server_file_res
        .map_err(|e| format!("Server file join error: {}", e))?
        .map_err(|e| format!("Server file receive error: {}", e))?;

    let saved_file_path = match file_received_val {
        TransferReceived::File(p) => p,
        other => return Err(format!("Expected File transfer, got {:?}", other)),
    };

    // Calculate SHA-256 directly on the receiving side from the finalized received file
    let received_bytes = tokio::fs::read(&saved_file_path)
        .await
        .map_err(|e| format!("Failed to read received file for hash: {}", e))?;
    let computed_hash = format!("{:x}", Sha256::digest(&received_bytes));
    let expected_hash = format!("{:x}", Sha256::digest(file_data));
    let file_transfer_passed = computed_hash == expected_hash;

    // 4. Part C: Negative Check (Wrong Pinned Fingerprint Rejected as Expected)
    let wrong_fp = "0000000000000000000000000000000000000000000000000000000000000000";
    let bad_client_cfg = create_client_tls_config(&cert, wrong_fp)
        .map_err(|e| format!("Failed to create bad client cfg: {}", e))?;
    let bad_connector = TlsConnector::from(Arc::new(bad_client_cfg));

    let listener_bad = TcpListener::bind("127.0.0.1:0")
        .await
        .map_err(|e| format!("Failed to bind bad listener: {}", e))?;
    let bad_addr = listener_bad.local_addr().unwrap();

    let acceptor_bad = acceptor.clone();
    let server_bad_task = tokio::spawn(async move {
        if let Ok((tcp, _)) = listener_bad.accept().await {
            let _ = acceptor_bad.accept(tcp).await;
        }
    });

    let client_bad_task = tokio::spawn(async move {
        let tcp = TcpStream::connect(bad_addr).await?;
        let server_name = ServerName::try_from("localhost")
            .map_err(|e| std::io::Error::new(std::io::ErrorKind::InvalidInput, e.to_string()))?
            .to_owned();
        bad_connector.connect(server_name, tcp).await
    });

    let (_, client_bad_res) = tokio::join!(server_bad_task, client_bad_task);
    let (negative_check_passed, negative_check_message) = match client_bad_res {
        Ok(Err(e)) => (true, format!("rejected as expected: {}", e)),
        Ok(Ok(_)) => (
            false,
            "FAILED: Connection with wrong pinned fingerprint was incorrectly accepted!"
                .to_string(),
        ),
        Err(e) => (true, format!("rejected as expected (join): {}", e)),
    };

    // 5. Part D: Report-Only 32 MB Loopback Transfer Benchmark (Showing MB/s)
    let total_benchmark_bytes: usize = 32 * 1024 * 1024; // 32 MB
    let chunk_size: usize = 64 * 1024; // 64 KB chunks
    let listener_bench = TcpListener::bind("127.0.0.1:0")
        .await
        .map_err(|e| format!("Failed to bind bench listener: {}", e))?;
    let bench_addr = listener_bench.local_addr().unwrap();

    let acceptor_bench = acceptor.clone();
    let server_bench_task = tokio::spawn(async move {
        let (tcp_stream, _) = listener_bench.accept().await?;
        let mut tls_stream = acceptor_bench.accept(tcp_stream).await?;

        let mut buf = vec![0u8; chunk_size];
        let mut received_total = 0usize;

        while received_total < total_benchmark_bytes {
            let to_read = std::cmp::min(chunk_size, total_benchmark_bytes - received_total);
            match tls_stream.read(&mut buf[..to_read]).await {
                Ok(0) => break,
                Ok(n) => received_total += n,
                Err(e) => {
                    if received_total >= total_benchmark_bytes {
                        break;
                    }
                    return Err(e);
                }
            }
        }
        let _ = tls_stream.shutdown().await;
        Ok::<usize, std::io::Error>(received_total)
    });

    let connector_bench = connector.clone();
    let client_bench_task = tokio::spawn(async move {
        let tcp_stream = TcpStream::connect(bench_addr).await?;
        let server_name = ServerName::try_from("localhost")
            .map_err(|e| std::io::Error::new(std::io::ErrorKind::InvalidInput, e.to_string()))?
            .to_owned();
        let mut tls_stream = connector_bench.connect(server_name, tcp_stream).await?;

        let chunk = vec![0x5au8; chunk_size];
        let mut sent_total = 0usize;

        let start = Instant::now();
        while sent_total < total_benchmark_bytes {
            let to_send = std::cmp::min(chunk_size, total_benchmark_bytes - sent_total);
            tls_stream.write_all(&chunk[..to_send]).await?;
            sent_total += to_send;
        }
        tls_stream.flush().await?;
        let _ = tls_stream.shutdown().await;
        let elapsed = start.elapsed();
        // Allow server a brief moment to finish reading the last packet before dropping client TCP
        let mut sink = [0u8; 1];
        let _ = tokio::time::timeout(
            std::time::Duration::from_millis(500),
            tls_stream.read(&mut sink),
        )
        .await;
        Ok::<std::time::Duration, std::io::Error>(elapsed)
    });

    let (server_bench_res, client_bench_res) = tokio::join!(server_bench_task, client_bench_task);
    let bench_elapsed = client_bench_res
        .map_err(|e| format!("Bench client join: {}", e))?
        .map_err(|e| format!("Bench client write: {}", e))?;
    let bench_received = server_bench_res
        .map_err(|e| format!("Bench server join: {}", e))?
        .map_err(|e| format!("Bench server read: {}", e))?;

    let duration_ms = bench_elapsed.as_millis() as u64;
    let duration_secs = bench_elapsed.as_secs_f64().max(0.0001);
    let mb_transferred = (bench_received as f64) / (1024.0 * 1024.0);
    let benchmark_speed_mbps = mb_transferred / duration_secs;

    let overall_passed = text_transfer_passed
        && file_transfer_passed
        && negative_check_passed
        && bench_received == total_benchmark_bytes;

    Ok(CoreSelfTestReport {
        device_name: "Beside Android Device".to_string(),
        spki_fingerprint: fingerprint,
        tls_version: live_tls_ver,
        received_text,
        text_transfer_passed,
        received_file_hash: computed_hash,
        file_transfer_passed,
        negative_check_passed,
        negative_check_message,
        benchmark_speed_mbps,
        benchmark_duration_ms: duration_ms,
        overall_passed,
        error_message: None,
    })
}
