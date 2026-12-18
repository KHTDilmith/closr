use beside_core::crypto::cert::DeviceCert;
use beside_core::identity::{
    deactivate_local_pro_license, load_or_generate_device_identity, sign_pro_license_cert,
    verify_and_save_pro_license, VENDOR_PUBLIC_KEY_BYTES,
};
use beside_core::protocol::messages::{ControlMessage, TransferDecision};
use beside_core::transfer::multi_sender::{
    clamp_concurrency_cap, send_to_multiple_peers, send_to_multiple_peers_with_license_check,
    MultiPeerEventType, MultiPeerPayload, MultiPeerProgressEvent, MultiPeerTarget,
};
use beside_core::transfer::receiver::receive_batch;
use beside_core::transfer::sender::{
    resnapshot_batch_send_items, send_batch, snapshot_batch_send_item, BatchSendItem,
};
use beside_core::transfer::session::{read_message_with_timeout, write_message};
use beside_core::transport::tls::{create_client_tls_config, create_server_tls_config};
use beside_core::PROTOCOL_VERSION;
use rustls::pki_types::ServerName;
use std::fs;
use std::io::Write;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::Arc;
use std::time::Duration;
use tempfile::tempdir;
use tokio::io::{duplex, AsyncReadExt};
use tokio::net::TcpListener;
use tokio::sync::{mpsc, watch, Barrier};
use tokio_rustls::{TlsAcceptor, TlsConnector};

const TEST_VENDOR_SEED_HEX: &str =
    "0000000000000000000000000000000000000000000000000000000000000000";

#[tokio::test]
async fn test_multi_peer_fanout_mixed_outcomes_4_receivers() {
    let sender_cert = DeviceCert::generate("Sender PC").unwrap();
    let sender_fp = sender_cert.fingerprint.clone();

    // Prepare 2 source files on sender disk
    let src_dir = tempdir().unwrap();
    let file1_path = src_dir.path().join("report.txt");
    let file2_path = src_dir.path().join("metrics.bin");
    let file1_bytes = b"Beside multi-device local-first report payload.\n".repeat(128);
    let file2_bytes = vec![0x5A_u8; 96 * 1024]; // 96 KB (multiple 64 KB chunks)
    fs::write(&file1_path, &file1_bytes).unwrap();
    fs::write(&file2_path, &file2_bytes).unwrap();

    let batch_items = vec![
        snapshot_batch_send_item("report.txt".to_string(), file1_path.clone()).unwrap(),
        snapshot_batch_send_item("data/metrics.bin".to_string(), file2_path.clone()).unwrap(),
    ];

    // -------------------------------------------------------------------------
    // Receiver 1: Accepts immediately and receives full batch
    // -------------------------------------------------------------------------
    let r1_cert = DeviceCert::generate("Office Desktop").unwrap();
    let r1_fp = r1_cert.fingerprint.clone();
    let r1_dir = tempdir().unwrap();
    let r1_save_path = r1_dir.path().to_path_buf();
    let r1_listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let r1_addr = r1_listener.local_addr().unwrap().to_string();
    let sender_fp_r1 = sender_fp.clone();

    let r1_task = tokio::spawn(async move {
        let (tcp, _) = r1_listener.accept().await.unwrap();
        let server_cfg = create_server_tls_config(&r1_cert, &sender_fp_r1).unwrap();
        let acceptor = TlsAcceptor::from(Arc::new(server_cfg));
        let mut tls = acceptor.accept(tcp).await.unwrap();
        receive_batch(
            &mut tls,
            &r1_save_path,
            1024 * 1024 * 1024,
            |_id, _count, _bytes, _manifest| TransferDecision::Accept,
            None,
        )
        .await
        .unwrap()
    });

    // -------------------------------------------------------------------------
    // Receiver 2: Delays approval by 120ms, then accepts and receives full batch
    // -------------------------------------------------------------------------
    let r2_cert = DeviceCert::generate("Living Room Tablet").unwrap();
    let r2_fp = r2_cert.fingerprint.clone();
    let r2_dir = tempdir().unwrap();
    let r2_save_path = r2_dir.path().to_path_buf();
    let r2_listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let r2_addr = r2_listener.local_addr().unwrap().to_string();
    let sender_fp_r2 = sender_fp.clone();

    let r2_task = tokio::spawn(async move {
        let (tcp, _) = r2_listener.accept().await.unwrap();
        let server_cfg = create_server_tls_config(&r2_cert, &sender_fp_r2).unwrap();
        let acceptor = TlsAcceptor::from(Arc::new(server_cfg));
        let mut tls = acceptor.accept(tcp).await.unwrap();
        receive_batch(
            &mut tls,
            &r2_save_path,
            1024 * 1024 * 1024,
            |_id, _count, _bytes, _manifest| {
                std::thread::sleep(Duration::from_millis(120));
                TransferDecision::Accept
            },
            None,
        )
        .await
        .unwrap()
    });

    // -------------------------------------------------------------------------
    // Receiver 3: Explicitly declines the batch transfer
    // -------------------------------------------------------------------------
    let r3_cert = DeviceCert::generate("Work Phone").unwrap();
    let r3_fp = r3_cert.fingerprint.clone();
    let r3_dir = tempdir().unwrap();
    let r3_save_path = r3_dir.path().to_path_buf();
    let r3_listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let r3_addr = r3_listener.local_addr().unwrap().to_string();
    let sender_fp_r3 = sender_fp.clone();

    let r3_task = tokio::spawn(async move {
        let (tcp, _) = r3_listener.accept().await.unwrap();
        let server_cfg = create_server_tls_config(&r3_cert, &sender_fp_r3).unwrap();
        let acceptor = TlsAcceptor::from(Arc::new(server_cfg));
        let mut tls = acceptor.accept(tcp).await.unwrap();
        receive_batch(
            &mut tls,
            &r3_save_path,
            1024 * 1024 * 1024,
            |_id, _count, _bytes, _manifest| TransferDecision::Decline,
            None,
        )
        .await
        .unwrap()
    });

    // -------------------------------------------------------------------------
    // Receiver 4: Accepts BatchTransferRequest then drops connection mid-stream
    // -------------------------------------------------------------------------
    let r4_cert = DeviceCert::generate("Unstable Laptop").unwrap();
    let r4_fp = r4_cert.fingerprint.clone();
    let r4_listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let r4_addr = r4_listener.local_addr().unwrap().to_string();
    let sender_fp_r4 = sender_fp.clone();

    let r4_task = tokio::spawn(async move {
        let (tcp, _) = r4_listener.accept().await.unwrap();
        let server_cfg = create_server_tls_config(&r4_cert, &sender_fp_r4).unwrap();
        let acceptor = TlsAcceptor::from(Arc::new(server_cfg));
        let mut tls = acceptor.accept(tcp).await.unwrap();
        let req = read_message_with_timeout(&mut tls, 10).await.unwrap();
        if let ControlMessage::BatchTransferRequest { transfer_id, .. } = req {
            let resp = ControlMessage::TransferResponse {
                version: PROTOCOL_VERSION,
                transfer_id,
                decision: TransferDecision::Accept,
                reason: None,
            };
            write_message(&mut tls, &resp).await.unwrap();
            // Read a few bytes of the first file header/payload then abruptly drop the stream
            let mut small_buf = [0u8; 16];
            let _ = tls.read(&mut small_buf).await;
            drop(tls);
        }
    });

    let targets = vec![
        MultiPeerTarget::new(r1_addr, r1_fp.clone(), "Office Desktop"),
        MultiPeerTarget::new(r2_addr, r2_fp.clone(), "Living Room Tablet"),
        MultiPeerTarget::new(r3_addr, r3_fp.clone(), "Work Phone"),
        MultiPeerTarget::new(r4_addr, r4_fp.clone(), "Unstable Laptop"),
    ];

    let (event_tx, mut event_rx) = mpsc::unbounded_channel::<MultiPeerProgressEvent>();

    let summary = send_to_multiple_peers(
        &sender_cert,
        targets,
        MultiPeerPayload::Batch(batch_items),
        beside_core::DEFAULT_MAX_CONCURRENT_PEER_TRANSFERS_WINDOWS,
        Duration::from_secs(5),
        Duration::from_secs(5),
        Some(event_tx),
    )
    .await
    .expect("fan-out coordinator should complete and return per-peer outcomes");

    // Verify aggregate counts: 2 succeeded, 1 declined, 1 failed, 0 cancelled
    assert_eq!(summary.outcomes.len(), 4);
    assert_eq!(summary.succeeded_count(), 2);
    assert_eq!(summary.declined_count(), 1);
    assert_eq!(summary.failed_count(), 1);
    assert_eq!(summary.cancelled_count(), 0);

    // Verify individual outcomes in target order
    assert_eq!(summary.outcomes[0].peer_fingerprint, r1_fp);
    assert_eq!(summary.outcomes[0].status, MultiPeerEventType::Success);
    assert_eq!(summary.outcomes[0].succeeded_files, 2);

    assert_eq!(summary.outcomes[1].peer_fingerprint, r2_fp);
    assert_eq!(summary.outcomes[1].status, MultiPeerEventType::Success);
    assert_eq!(summary.outcomes[1].succeeded_files, 2);

    assert_eq!(summary.outcomes[2].peer_fingerprint, r3_fp);
    assert_eq!(summary.outcomes[2].status, MultiPeerEventType::Declined);
    assert_eq!(summary.outcomes[2].succeeded_files, 0);

    assert_eq!(summary.outcomes[3].peer_fingerprint, r4_fp);
    assert_eq!(summary.outcomes[3].status, MultiPeerEventType::Failed);
    assert_eq!(summary.outcomes[3].succeeded_files, 0);

    // Verify receiver tasks and disk files
    let r1_res = r1_task.await.unwrap().expect("r1 should receive batch");
    assert_eq!(r1_res.succeeded_files, 2);
    assert_eq!(
        fs::read(r1_dir.path().join("report.txt")).unwrap(),
        file1_bytes
    );
    assert_eq!(
        fs::read(r1_dir.path().join("data/metrics.bin")).unwrap(),
        file2_bytes
    );

    let r2_res = r2_task.await.unwrap().expect("r2 should receive batch");
    assert_eq!(r2_res.succeeded_files, 2);
    assert_eq!(
        fs::read(r2_dir.path().join("report.txt")).unwrap(),
        file1_bytes
    );
    assert_eq!(
        fs::read(r2_dir.path().join("data/metrics.bin")).unwrap(),
        file2_bytes
    );

    let r3_res = r3_task.await.unwrap();
    assert!(r3_res.is_none(), "declined receiver should return None");
    assert!(!r3_dir.path().join("report.txt").exists());

    r4_task.await.unwrap();

    // Verify progress events were emitted for all 4 peers
    let mut events = Vec::new();
    while let Ok(ev) = event_rx.try_recv() {
        events.push(ev);
    }
    for fp in [&r1_fp, &r2_fp, &r3_fp, &r4_fp] {
        assert!(
            events
                .iter()
                .any(|e| &e.peer_fingerprint == fp && e.event_type == MultiPeerEventType::Queued),
            "Peer {} should emit Queued event",
            fp
        );
        assert!(
            events.iter().any(
                |e| &e.peer_fingerprint == fp && e.event_type == MultiPeerEventType::Connecting
            ),
            "Peer {} should emit Connecting event",
            fp
        );
        assert!(
            events
                .iter()
                .any(|e| &e.peer_fingerprint == fp && e.event_type.is_terminal()),
            "Peer {} should emit a terminal event",
            fp
        );
    }
}

#[tokio::test]
async fn test_multi_peer_semaphore_concurrency_cap_and_queued_cancel() {
    let sender_cert = DeviceCert::generate("Sender Phone").unwrap();
    let sender_fp = sender_cert.fingerprint.clone();

    let active_receivers = Arc::new(AtomicUsize::new(0));
    let max_observed_concurrent = Arc::new(AtomicUsize::new(0));
    let barrier = Arc::new(Barrier::new(2));

    let mut targets = Vec::new();
    let mut cancel_txs = Vec::new();

    // Spin up 3 receivers; cap concurrency at 2 (Android default)
    // Receiver 3 will be cancelled while still Queued waiting for a semaphore permit!
    for i in 0..3 {
        let r_cert = DeviceCert::generate(&format!("Peer {}", i)).unwrap();
        let r_fp = r_cert.fingerprint.clone();
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap().to_string();
        let sender_fp_clone = sender_fp.clone();
        let active_clone = active_receivers.clone();
        let max_clone = max_observed_concurrent.clone();
        let barrier_clone = barrier.clone();

        if i < 2 {
            tokio::spawn(async move {
                let (tcp, _) = listener.accept().await.unwrap();
                let cur = active_clone.fetch_add(1, Ordering::SeqCst) + 1;
                max_clone.fetch_max(cur, Ordering::SeqCst);

                // Both of the first 2 receivers synchronize at the barrier to prove 2 run in parallel
                barrier_clone.wait().await;
                tokio::time::sleep(Duration::from_millis(60)).await;

                let server_cfg = create_server_tls_config(&r_cert, &sender_fp_clone).unwrap();
                let acceptor = TlsAcceptor::from(Arc::new(server_cfg));
                let mut tls = acceptor.accept(tcp).await.unwrap();
                let _ =
                    beside_core::transfer::receiver::receive_text(&mut tls, |_id, _sz, _prev| {
                        TransferDecision::Accept
                    })
                    .await;
                active_clone.fetch_sub(1, Ordering::SeqCst);
            });
        }

        let (cancel_tx, cancel_rx) = watch::channel(false);
        cancel_txs.push(cancel_tx);
        targets
            .push(MultiPeerTarget::new(addr, r_fp, format!("Peer {}", i)).with_cancel(cancel_rx));
    }

    // Cancel Peer 2 before it can acquire a semaphore permit
    cancel_txs[2].send(true).unwrap();

    let summary = send_to_multiple_peers(
        &sender_cert,
        targets,
        MultiPeerPayload::Text("Hello concurrent group".to_string()),
        beside_core::DEFAULT_MAX_CONCURRENT_PEER_TRANSFERS_ANDROID, // 2
        Duration::from_secs(5),
        Duration::from_secs(5),
        None,
    )
    .await
    .unwrap();

    assert_eq!(
        max_observed_concurrent.load(Ordering::SeqCst),
        2,
        "Concurrency should reach but never exceed max_concurrent = 2"
    );
    assert_eq!(summary.succeeded_count(), 2);
    assert_eq!(summary.cancelled_count(), 1);
    assert_eq!(summary.outcomes[2].status, MultiPeerEventType::Cancelled);
}

#[tokio::test]
async fn test_mid_send_file_modification_fails_per_file_not_batch_and_resnapshot_warns() {
    let server_cert = DeviceCert::generate("Server").unwrap();
    let client_cert = DeviceCert::generate("Client").unwrap();

    let server_cfg = create_server_tls_config(&server_cert, &client_cert.fingerprint).unwrap();
    let client_cfg = create_client_tls_config(&client_cert, &server_cert.fingerprint).unwrap();

    let acceptor = TlsAcceptor::from(Arc::new(server_cfg));
    let connector = TlsConnector::from(Arc::new(client_cfg));
    let (client_io, server_io) = duplex(128 * 1024);

    let server_fut = tokio::spawn(async move { acceptor.accept(server_io).await.unwrap() });
    let server_name = ServerName::try_from("localhost").unwrap().to_owned();
    let mut client_stream = connector.connect(server_name, client_io).await.unwrap();
    let mut server_stream = server_fut.await.unwrap();

    let src_dir = tempdir().unwrap();
    let dest_dir = tempdir().unwrap();

    let file1_path = src_dir.path().join("growing.log");
    let file2_path = src_dir.path().join("stable.txt");
    fs::write(&file1_path, b"Initial log content").unwrap();
    fs::write(&file2_path, b"Stable file content that must arrive intact").unwrap();

    // Snapshot both files
    let snap1 = snapshot_batch_send_item("growing.log".to_string(), file1_path.clone()).unwrap();
    let snap2 = snapshot_batch_send_item("stable.txt".to_string(), file2_path.clone()).unwrap();
    let initial_items = vec![snap1, snap2];

    // Now simulate file1 growing on disk after snapshot (e.g. another process appends to it)
    {
        let mut f = fs::OpenOptions::new()
            .append(true)
            .open(&file1_path)
            .unwrap();
        f.write_all(b" - appended bytes after snapshot!").unwrap();
        f.flush().unwrap();
    }

    let items_for_send = initial_items.clone();
    let dest_path = dest_dir.path().to_path_buf();

    let recv_task = tokio::spawn(async move {
        receive_batch(
            &mut server_stream,
            &dest_path,
            1024 * 1024 * 100,
            |_id, _count, _bytes, _manifest| TransferDecision::Accept,
            None,
        )
        .await
        .unwrap()
        .unwrap()
    });

    let send_res = send_batch(&mut client_stream, items_for_send, None)
        .await
        .expect("Batch should complete without aborting the entire session");
    let recv_res = recv_task.await.unwrap();

    // File 1 ("growing.log") failed per-file, while File 2 ("stable.txt") succeeded!
    assert_eq!(send_res.succeeded_files, 1);
    assert_eq!(send_res.failed_files.len(), 1);
    assert_eq!(send_res.failed_files[0].relpath, "growing.log");
    assert!(
        send_res.failed_files[0]
            .error
            .contains("modified before transfer started"),
        "Expected distinct pre-header modification reason, got: {}",
        send_res.failed_files[0].error
    );

    assert_eq!(recv_res.succeeded_files, 1);
    assert_eq!(recv_res.failed_files.len(), 1);
    assert_eq!(recv_res.failed_files[0].relpath, "growing.log");
    assert!(!dest_dir.path().join("growing.log").exists());
    assert_eq!(
        fs::read(dest_dir.path().join("stable.txt")).unwrap(),
        b"Stable file content that must arrive intact"
    );

    // Retry semantics: re-snapshotting detects that "growing.log" changed and returns its updated snapshot
    let (resnapshotted, modified_relpaths) = resnapshot_batch_send_items(&initial_items).unwrap();
    assert_eq!(modified_relpaths, vec!["growing.log".to_string()]);
    assert!(resnapshotted[0].size > initial_items[0].size);
    assert_eq!(resnapshotted[1].size, initial_items[1].size);
}

#[tokio::test]
async fn test_mid_stream_file_growth_caught_by_post_read_check() {
    use std::pin::Pin;
    use std::task::{Context, Poll};
    use tokio::io::{AsyncRead, AsyncWrite, ReadBuf};

    struct MutateFileDuringChunkStream<S> {
        inner: S,
        target_file: std::path::PathBuf,
        bytes_written_total: usize,
        mutated: bool,
    }

    impl<S: AsyncRead + Unpin> AsyncRead for MutateFileDuringChunkStream<S> {
        fn poll_read(
            mut self: Pin<&mut Self>,
            cx: &mut Context<'_>,
            buf: &mut ReadBuf<'_>,
        ) -> Poll<std::io::Result<()>> {
            Pin::new(&mut self.inner).poll_read(cx, buf)
        }
    }

    impl<S: AsyncWrite + Unpin> AsyncWrite for MutateFileDuringChunkStream<S> {
        fn poll_write(
            mut self: Pin<&mut Self>,
            cx: &mut Context<'_>,
            buf: &[u8],
        ) -> Poll<std::io::Result<usize>> {
            // Once the first 64 KB file chunk is being written (past the small control messages),
            // deterministically append to the file on disk mid-stream!
            if !self.mutated && self.bytes_written_total > 512 && buf.len() >= 1024 {
                self.mutated = true;
                if let Ok(mut f) = fs::OpenOptions::new().append(true).open(&self.target_file) {
                    let _ = f.write_all(b"EXTRA_MID_STREAM_BYTES");
                    let _ = f.flush();
                }
            }
            let poll = Pin::new(&mut self.inner).poll_write(cx, buf);
            if let Poll::Ready(Ok(n)) = poll {
                self.bytes_written_total += n;
            }
            poll
        }

        fn poll_flush(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<std::io::Result<()>> {
            Pin::new(&mut self.inner).poll_flush(cx)
        }

        fn poll_shutdown(
            mut self: Pin<&mut Self>,
            cx: &mut Context<'_>,
        ) -> Poll<std::io::Result<()>> {
            Pin::new(&mut self.inner).poll_shutdown(cx)
        }
    }

    let server_cert = DeviceCert::generate("Server").unwrap();
    let client_cert = DeviceCert::generate("Client").unwrap();

    let server_cfg = create_server_tls_config(&server_cert, &client_cert.fingerprint).unwrap();
    let client_cfg = create_client_tls_config(&client_cert, &server_cert.fingerprint).unwrap();

    let acceptor = TlsAcceptor::from(Arc::new(server_cfg));
    let connector = TlsConnector::from(Arc::new(client_cfg));
    let (client_io, server_io) = duplex(64 * 1024);

    let server_fut = tokio::spawn(async move { acceptor.accept(server_io).await.unwrap() });
    let server_name = ServerName::try_from("localhost").unwrap().to_owned();
    let client_stream = connector.connect(server_name, client_io).await.unwrap();
    let mut server_stream = server_fut.await.unwrap();

    let src_dir = tempdir().unwrap();
    let dest_dir = tempdir().unwrap();

    let file1_path = src_dir.path().join("mutating_mid_stream.bin");
    let file2_path = src_dir.path().join("second_ok.txt");
    fs::write(&file1_path, vec![0x41_u8; 128 * 1024]).unwrap();
    fs::write(&file2_path, b"Second file after mid-stream mutation").unwrap();

    let snap1 = BatchSendItem {
        relpath: "mutating_mid_stream.bin".to_string(),
        full_path: file1_path.clone(),
        size: 128 * 1024,
        mtime: None,
    };
    let snap2 = snapshot_batch_send_item("second_ok.txt".to_string(), file2_path.clone()).unwrap();

    let mut wrapped_client = MutateFileDuringChunkStream {
        inner: client_stream,
        target_file: file1_path.clone(),
        bytes_written_total: 0,
        mutated: false,
    };
    let dest_path = dest_dir.path().to_path_buf();

    let recv_task = tokio::spawn(async move {
        receive_batch(
            &mut server_stream,
            &dest_path,
            1024 * 1024 * 100,
            |_id, _count, _bytes, _manifest| TransferDecision::Accept,
            None,
        )
        .await
        .unwrap()
        .unwrap()
    });

    let send_res = send_batch(&mut wrapped_client, vec![snap1, snap2], None)
        .await
        .expect("Batch should finish cleanly even when file 1 grows mid-stream");
    let recv_res = recv_task.await.unwrap();

    assert!(wrapped_client.mutated);
    assert_eq!(send_res.succeeded_files, 1);
    assert_eq!(send_res.failed_files.len(), 1);
    assert_eq!(send_res.failed_files[0].relpath, "mutating_mid_stream.bin");
    assert!(send_res.failed_files[0]
        .error
        .contains("modified during transfer"));

    assert_eq!(recv_res.succeeded_files, 1);
    assert_eq!(recv_res.failed_files.len(), 1);
    assert!(!dest_dir.path().join("mutating_mid_stream.bin").exists());
    assert_eq!(
        fs::read(dest_dir.path().join("second_ok.txt")).unwrap(),
        b"Second file after mid-stream mutation"
    );
}

#[tokio::test]
async fn test_multi_peer_license_gating_in_core() {
    let tmp = tempdir().unwrap();
    let dev = load_or_generate_device_identity(tmp.path(), "Sender PC").unwrap();
    assert_ne!(VENDOR_PUBLIC_KEY_BYTES, [0u8; 32]);
    beside_core::identity::set_store_pro_unlocked_flag(false);

    let targets = vec![
        MultiPeerTarget::new("127.0.0.1:9", "a".repeat(64), "Peer A"),
        MultiPeerTarget::new("127.0.0.1:9", "b".repeat(64), "Peer B"),
    ];

    // 1. Free tier rejects >= 2 targets before even attempting network connections
    let free_err = send_to_multiple_peers_with_license_check(
        tmp.path(),
        "Sender PC",
        targets.clone(),
        MultiPeerPayload::Text("test".to_string()),
        4,
        Duration::from_millis(50),
        Duration::from_millis(50),
        None,
    )
    .await
    .unwrap_err();
    assert!(free_err.to_string().contains("BESIDE_PRO_REQUIRED"));

    // 2. Activate Pro license -> passes license gate
    let cert = sign_pro_license_cert(
        TEST_VENDOR_SEED_HEX,
        "BESIDE-PRO-GATE-2026-0001",
        &dev.fingerprint,
        1_761_177_600,
        None,
    )
    .unwrap();
    let json = serde_json::to_string(&cert).unwrap();
    verify_and_save_pro_license(tmp.path(), &json).unwrap();
    beside_core::identity::set_store_pro_unlocked_flag(true);

    let pro_summary = send_to_multiple_peers_with_license_check(
        tmp.path(),
        "Sender PC",
        targets.clone(),
        MultiPeerPayload::Text("test".to_string()),
        4,
        Duration::from_millis(100),
        Duration::from_millis(100),
        None,
    )
    .await
    .expect("Pro license should pass license check");
    assert_eq!(pro_summary.outcomes.len(), 2);

    // 3. Deactivate Pro license (downgrade to Free) -> re-blocks multi-recipient send
    deactivate_local_pro_license(tmp.path()).unwrap();
    beside_core::identity::set_store_pro_unlocked_flag(false);
    let downgraded_err = send_to_multiple_peers_with_license_check(
        tmp.path(),
        "Sender PC",
        targets,
        MultiPeerPayload::Text("test".to_string()),
        4,
        Duration::from_millis(50),
        Duration::from_millis(50),
        None,
    )
    .await
    .unwrap_err();
    assert!(downgraded_err.to_string().contains("BESIDE_PRO_REQUIRED"));
}

#[tokio::test]
async fn test_concurrency_cap_clamp_bounds() {
    assert_eq!(
        clamp_concurrency_cap(0),
        1,
        "0 must clamp up to 1 so semaphore never deadlocks"
    );
    assert_eq!(
        clamp_concurrency_cap(beside_core::DEFAULT_MAX_CONCURRENT_PEER_TRANSFERS_ANDROID),
        2
    );
    assert_eq!(
        clamp_concurrency_cap(beside_core::DEFAULT_MAX_CONCURRENT_PEER_TRANSFERS_WINDOWS),
        4
    );
    assert_eq!(
        clamp_concurrency_cap(100),
        beside_core::MAX_CONCURRENT_PEER_TRANSFERS_HARD_CAP,
        "100 must clamp down to MAX_CONCURRENT_PEER_TRANSFERS_HARD_CAP (8)"
    );

    // Also verify send_to_multiple_peers executes without deadlock when passed 0 or 100
    let sender_cert = DeviceCert::generate("Clamp Sender").unwrap();
    for cap in [0usize, 100usize] {
        let summary = send_to_multiple_peers(
            &sender_cert,
            vec![MultiPeerTarget::new(
                "127.0.0.1:9",
                "c".repeat(64),
                "Unreachable Peer",
            )],
            MultiPeerPayload::Text("clamp test".to_string()),
            cap,
            Duration::from_millis(50),
            Duration::from_millis(50),
            None,
        )
        .await
        .unwrap();
        assert_eq!(summary.outcomes.len(), 1);
        assert_eq!(summary.outcomes[0].status, MultiPeerEventType::Failed);
    }
}
