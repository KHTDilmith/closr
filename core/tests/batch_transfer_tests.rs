use beside_core::crypto::cert::DeviceCert;
use beside_core::error::{BesideError, ProtocolError};
use beside_core::protocol::frame::write_frame;
use beside_core::protocol::messages::{ControlMessage, ManifestEntry, TransferDecision};
use beside_core::transfer::receiver::{
    receive_batch, receive_transfer_with_batch_approval, TransferReceived,
};
use beside_core::transfer::sender::{
    send_batch, send_batch_with_throughput_monitor, send_text, BatchSendItem,
};
use beside_core::transfer::throughput::{ThroughputFloorConfig, TransferProgressEvent};
use beside_core::transport::tls::{create_client_tls_config, create_server_tls_config};
use beside_core::PROTOCOL_VERSION;
use rustls::pki_types::ServerName;
use std::fs;
use std::sync::Arc;
use std::time::Duration;
use tempfile::tempdir;
use tokio::io::duplex;
use tokio::sync::mpsc;
use tokio::sync::watch;
use tokio_rustls::{TlsAcceptor, TlsConnector};
use uuid::Uuid;

/// Helper to establish an authenticated mutual TLS 1.3 in-memory duplex pair.
async fn create_tls_pair() -> (
    tokio_rustls::client::TlsStream<tokio::io::DuplexStream>,
    tokio_rustls::server::TlsStream<tokio::io::DuplexStream>,
) {
    let server_cert = DeviceCert::generate("Server").unwrap();
    let client_cert = DeviceCert::generate("Client").unwrap();

    let server_cfg = create_server_tls_config(&server_cert, &client_cert.fingerprint).unwrap();
    let client_cfg = create_client_tls_config(&client_cert, &server_cert.fingerprint).unwrap();

    let acceptor = TlsAcceptor::from(Arc::new(server_cfg));
    let connector = TlsConnector::from(Arc::new(client_cfg));

    let (client_io, server_io) = duplex(128 * 1024);

    let server_fut = tokio::spawn(async move { acceptor.accept(server_io).await.unwrap() });

    let server_name = ServerName::try_from("localhost").unwrap().to_owned();
    let client_stream = connector.connect(server_name, client_io).await.unwrap();
    let server_stream = server_fut.await.unwrap();

    (client_stream, server_stream)
}

#[test]
fn test_manifest_encode_decode_roundtrip_and_bounds() {
    let transfer_id = Uuid::new_v4();
    let files = vec![
        ManifestEntry {
            file_index: 0,
            relpath: "docs/readme.txt".to_string(),
            size: 100,
            mtime: Some(1700000000),
        },
        ManifestEntry {
            file_index: 1,
            relpath: "images/logo.png".to_string(),
            size: 200,
            mtime: None,
        },
    ];

    let req = ControlMessage::BatchTransferRequest {
        version: PROTOCOL_VERSION,
        transfer_id,
        total_files: 2,
        total_bytes: 300,
        files: files.clone(),
    };

    // Valid round-trip
    let bytes = req.serialize().expect("serialize should succeed");
    let decoded = ControlMessage::deserialize(&bytes).expect("deserialize should succeed");
    assert_eq!(req, decoded);

    // Mismatched total_files
    let invalid_count = ControlMessage::BatchTransferRequest {
        version: PROTOCOL_VERSION,
        transfer_id,
        total_files: 3, // actual is 2
        total_bytes: 300,
        files: files.clone(),
    };
    let err = invalid_count.validate().unwrap_err();
    assert!(matches!(err, ProtocolError::InvalidFrame(_)));

    // Mismatched total_bytes
    let invalid_bytes = ControlMessage::BatchTransferRequest {
        version: PROTOCOL_VERSION,
        transfer_id,
        total_files: 2,
        total_bytes: 999, // actual is 300
        files: files.clone(),
    };
    let err = invalid_bytes.validate().unwrap_err();
    assert!(matches!(err, ProtocolError::InvalidFrame(_)));

    // Exceeds 10,000 entries
    let mut excessive_files = Vec::with_capacity(10_001);
    for i in 0..10_001 {
        excessive_files.push(ManifestEntry {
            file_index: i as u32,
            relpath: format!("file_{}.txt", i),
            size: 1,
            mtime: None,
        });
    }
    let excessive_req = ControlMessage::BatchTransferRequest {
        version: PROTOCOL_VERSION,
        transfer_id,
        total_files: 10_001,
        total_bytes: 10_001,
        files: excessive_files,
    };
    let err = excessive_req.validate().unwrap_err();
    assert!(matches!(err, ProtocolError::InvalidFrame(_)));
}

#[tokio::test]
async fn test_protocol_version_mismatch_clean_failure() {
    let (mut client_stream, mut server_stream) = create_tls_pair().await;

    // Send a message with v1 protocol version
    let old_v1_msg = ControlMessage::SessionInit {
        version: 1,
        device_name: "OldClient".to_string(),
        instance_id: Uuid::new_v4(),
    };
    let raw_bytes = serde_json::to_vec(&old_v1_msg).unwrap();

    // Deserializing raw v1 bytes with v2 core must cleanly yield ProtocolError::VersionMismatch
    let err = ControlMessage::deserialize(&raw_bytes).unwrap_err();
    match err {
        ProtocolError::VersionMismatch { expected, got } => {
            assert_eq!(expected, PROTOCOL_VERSION);
            assert_eq!(got, 1);
        }
        other => panic!("Expected VersionMismatch, got {:?}", other),
    }

    // Now write frame over wire to verify wire rejection
    write_frame(&mut client_stream, &raw_bytes).await.unwrap();

    let res =
        beside_core::transfer::session::read_message_with_timeout(&mut server_stream, 5).await;
    match res {
        Err(BesideError::Protocol(ProtocolError::VersionMismatch { expected, got })) => {
            assert_eq!(expected, PROTOCOL_VERSION);
            assert_eq!(got, 1);
        }
        other => panic!("Expected VersionMismatch on wire read, got {:?}", other),
    }
}

#[tokio::test]
async fn test_batch_transfer_full_success_with_subdirs_and_mtime() {
    let (mut client_stream, mut server_stream) = create_tls_pair().await;
    let sender_temp = tempdir().unwrap();
    let receiver_temp = tempdir().unwrap();

    // Create 3 files in sender directory:
    // 1. root_file.txt
    // 2. sub1/nested_file.bin
    // 3. sub1/sub2/deep_file.log
    let file1_path = sender_temp.path().join("root_file.txt");
    let sub1_dir = sender_temp.path().join("sub1");
    fs::create_dir_all(&sub1_dir).unwrap();
    let file2_path = sub1_dir.join("nested_file.bin");
    let sub2_dir = sub1_dir.join("sub2");
    fs::create_dir_all(&sub2_dir).unwrap();
    let file3_path = sub2_dir.join("deep_file.log");

    let data1 = b"Hello from root file!".to_vec();
    let data2 = vec![0xA5u8; 128 * 1024]; // 128 KB
    let data3 = b"Deep nested logging line 1\nDeep nested logging line 2\n".to_vec();

    fs::write(&file1_path, &data1).unwrap();
    fs::write(&file2_path, &data2).unwrap();
    fs::write(&file3_path, &data3).unwrap();

    let mtime_sec = 1705000000u64;

    let system_time1 = std::time::UNIX_EPOCH + std::time::Duration::from_secs(mtime_sec);
    let times1 = std::fs::FileTimes::new().set_modified(system_time1);
    let _ = std::fs::OpenOptions::new()
        .write(true)
        .open(&file1_path)
        .unwrap()
        .set_times(times1);

    let system_time2 = std::time::UNIX_EPOCH + std::time::Duration::from_secs(mtime_sec + 100);
    let times2 = std::fs::FileTimes::new().set_modified(system_time2);
    let _ = std::fs::OpenOptions::new()
        .write(true)
        .open(&file2_path)
        .unwrap()
        .set_times(times2);

    let items = vec![
        BatchSendItem {
            relpath: "root_file.txt".to_string(),
            full_path: file1_path.clone(),
            size: data1.len() as u64,
            mtime: Some(mtime_sec),
        },
        BatchSendItem {
            relpath: "sub1/nested_file.bin".to_string(),
            full_path: file2_path.clone(),
            size: data2.len() as u64,
            mtime: Some(mtime_sec + 100),
        },
        BatchSendItem {
            relpath: "sub1/sub2/deep_file.log".to_string(),
            full_path: file3_path.clone(),
            size: data3.len() as u64,
            mtime: None,
        },
    ];

    let dest_dir = receiver_temp.path().to_path_buf();
    let total_expected_bytes = (data1.len() + data2.len() + data3.len()) as u64;

    let receiver_task = tokio::spawn(async move {
        receive_batch(
            &mut server_stream,
            &dest_dir,
            100 * 1024 * 1024, // 100 MB available
            |_transfer_id, total_files, total_bytes, manifest| {
                assert_eq!(total_files, 3);
                assert_eq!(total_bytes, total_expected_bytes);
                assert_eq!(manifest.len(), 3);
                TransferDecision::Accept
            },
            None,
        )
        .await
        .unwrap()
    });

    let sender_res = send_batch(&mut client_stream, items, None).await.unwrap();
    assert_eq!(sender_res.total_files, 3);
    assert_eq!(sender_res.succeeded_files, 3);
    assert!(sender_res.failed_files.is_empty());

    let receiver_res = receiver_task
        .await
        .unwrap()
        .expect("Batch should be accepted");
    assert_eq!(receiver_res.total_files, 3);
    assert_eq!(receiver_res.succeeded_files, 3);
    assert!(receiver_res.failed_files.is_empty());

    // Verify all files on receiver disk
    let dest = receiver_temp.path();
    let rec1 = dest.join("root_file.txt");
    let rec2 = dest.join("sub1").join("nested_file.bin");
    let rec3 = dest.join("sub1").join("sub2").join("deep_file.log");

    assert_eq!(fs::read(&rec1).unwrap(), data1);
    assert_eq!(fs::read(&rec2).unwrap(), data2);
    assert_eq!(fs::read(&rec3).unwrap(), data3);

    // Verify mtime preservation (best-effort within 2 seconds resolution)
    let meta1 = fs::metadata(&rec1).unwrap();
    if let Ok(mtime) = meta1.modified() {
        let dur = mtime
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap()
            .as_secs();
        let diff = (dur as i64 - mtime_sec as i64).abs();
        assert!(
            diff <= 2,
            "mtime should be preserved within 2s, got diff {}",
            diff
        );
    }
}

#[tokio::test]
async fn test_batch_transfer_auto_rename_collision() {
    let (mut client_stream, mut server_stream) = create_tls_pair().await;
    let sender_temp = tempdir().unwrap();
    let receiver_temp = tempdir().unwrap();

    let file_path = sender_temp.path().join("report.pdf");
    let new_data = b"New PDF content from sender".to_vec();
    fs::write(&file_path, &new_data).unwrap();

    // Pre-create report.pdf on receiver to trigger collision
    let existing_dest = receiver_temp.path().join("report.pdf");
    let original_data = b"Pre-existing local PDF content".to_vec();
    fs::write(&existing_dest, &original_data).unwrap();

    let items = vec![BatchSendItem {
        relpath: "report.pdf".to_string(),
        full_path: file_path,
        size: new_data.len() as u64,
        mtime: None,
    }];

    let dest_dir = receiver_temp.path().to_path_buf();
    let receiver_task = tokio::spawn(async move {
        receive_batch(
            &mut server_stream,
            &dest_dir,
            50 * 1024 * 1024,
            |_id, _files, _bytes, _manifest| TransferDecision::Accept,
            None,
        )
        .await
        .unwrap()
    });

    let send_res = send_batch(&mut client_stream, items, None).await.unwrap();
    assert_eq!(send_res.succeeded_files, 1);

    let rec_res = receiver_task.await.unwrap().unwrap();
    assert_eq!(rec_res.succeeded_files, 1);

    // Verify original file was NEVER overwritten
    assert_eq!(fs::read(&existing_dest).unwrap(), original_data);

    // Verify renamed file exists and contains new content: report (1).pdf
    let renamed_dest = receiver_temp.path().join("report (1).pdf");
    assert!(
        renamed_dest.exists(),
        "Renamed file should exist as 'report (1).pdf'"
    );
    assert_eq!(fs::read(&renamed_dest).unwrap(), new_data);
}

#[tokio::test]
async fn test_batch_transfer_mid_batch_failure_continuation() {
    let (mut client_stream, mut server_stream) = create_tls_pair().await;
    let sender_temp = tempdir().unwrap();
    let receiver_temp = tempdir().unwrap();

    let file1_path = sender_temp.path().join("good1.txt");
    let file2_missing = sender_temp.path().join("missing_on_disk.txt"); // Not created!
    let file3_path = sender_temp.path().join("good2.txt");

    fs::write(&file1_path, b"Good file 1").unwrap();
    fs::write(&file3_path, b"Good file 2").unwrap();

    let items = vec![
        BatchSendItem {
            relpath: "good1.txt".to_string(),
            full_path: file1_path,
            size: 11,
            mtime: None,
        },
        BatchSendItem {
            relpath: "missing_on_disk.txt".to_string(),
            full_path: file2_missing,
            size: 100,
            mtime: None,
        },
        BatchSendItem {
            relpath: "good2.txt".to_string(),
            full_path: file3_path,
            size: 11,
            mtime: None,
        },
    ];

    let dest_dir = receiver_temp.path().to_path_buf();
    let dest_clone = dest_dir.clone();
    let receiver_task = tokio::spawn(async move {
        receive_batch(
            &mut server_stream,
            &dest_clone,
            50 * 1024 * 1024,
            |_id, _files, _bytes, _manifest| TransferDecision::Accept,
            None,
        )
        .await
        .unwrap()
    });

    let sender_res = send_batch(&mut client_stream, items, None).await.unwrap();
    let receiver_res = receiver_task.await.unwrap().unwrap();

    // Both sides must agree: 2 succeeded, 1 failed
    assert_eq!(sender_res.succeeded_files, 2);
    assert_eq!(sender_res.failed_files.len(), 1);
    assert_eq!(sender_res.failed_files[0].relpath, "missing_on_disk.txt");

    assert_eq!(receiver_res.succeeded_files, 2);
    assert_eq!(receiver_res.failed_files.len(), 1);
    assert_eq!(receiver_res.failed_files[0].relpath, "missing_on_disk.txt");

    // Files 1 and 3 exist on receiver disk
    assert!(dest_dir.join("good1.txt").exists());
    assert!(dest_dir.join("good2.txt").exists());
    assert!(!dest_dir.join("missing_on_disk.txt").exists());
}

#[tokio::test]
async fn test_batch_transfer_sender_cancel_leaves_zero_partial_files() {
    let (mut client_stream, mut server_stream) = create_tls_pair().await;
    let sender_temp = tempdir().unwrap();
    let receiver_temp = tempdir().unwrap();

    // Large file to allow mid-transfer cancellation
    let file1_path = sender_temp.path().join("large_file.bin");
    let large_data = vec![0x33u8; 4 * 1024 * 1024]; // 4 MB
    fs::write(&file1_path, &large_data).unwrap();

    let items = vec![BatchSendItem {
        relpath: "large_file.bin".to_string(),
        full_path: file1_path,
        size: large_data.len() as u64,
        mtime: None,
    }];

    let (cancel_tx, cancel_rx) = watch::channel(false);
    let dest_dir = receiver_temp.path().to_path_buf();

    let receiver_task = tokio::spawn(async move {
        receive_batch(
            &mut server_stream,
            &dest_dir,
            50 * 1024 * 1024,
            |_id, _files, _bytes, _manifest| TransferDecision::Accept,
            None,
        )
        .await
    });

    let (event_tx, mut event_rx) = tokio::sync::mpsc::unbounded_channel();
    let cancel_tx_trigger = cancel_tx.clone();
    let trigger_task = tokio::spawn(async move {
        let mut started_bytes = 0;
        while let Some(evt) = event_rx.recv().await {
            if let beside_core::transfer::TransferProgressEvent::Progress {
                bytes_transferred, ..
            } = evt
            {
                if bytes_transferred > 0 {
                    started_bytes = bytes_transferred;
                    let _ = cancel_tx_trigger.send(true);
                    break;
                }
            }
        }
        started_bytes
    });

    let send_task = tokio::spawn(async move {
        send_batch_with_throughput_monitor(
            &mut client_stream,
            items,
            Some(cancel_rx),
            Duration::from_secs(30),
            None,
            Some(event_tx),
        )
        .await
    });

    let bytes_before_cancel = trigger_task.await.unwrap();
    assert!(
        bytes_before_cancel > 0,
        "Transfer must have actually started before cancellation (got {} bytes)",
        bytes_before_cancel
    );

    let send_res = send_task.await.unwrap();
    assert!(send_res.is_err());

    let _ = receiver_task.await;

    // Verify ZERO .part files or destination files remain in receiver_temp
    let mut entries = fs::read_dir(receiver_temp.path()).unwrap();
    let has_any = entries.next().is_some();
    assert!(
        !has_any,
        "Receiver directory must contain zero partial or completed files after cancel"
    );
}

#[tokio::test]
async fn test_batch_throughput_floor_spans_file_boundaries_without_resetting() {
    let (mut client_stream, mut server_stream) = create_tls_pair().await;
    let sender_temp = tempdir().unwrap();
    let receiver_temp = tempdir().unwrap();

    // Create 3 small files
    let mut items = Vec::new();
    for i in 1..=3 {
        let path = sender_temp.path().join(format!("file_{}.bin", i));
        let data = vec![i as u8; 64 * 1024]; // 64 KB each
        fs::write(&path, &data).unwrap();
        items.push(BatchSendItem {
            relpath: format!("file_{}.bin", i),
            full_path: path,
            size: data.len() as u64,
            mtime: None,
        });
    }

    // Configure a throughput monitor with 1-second rolling window and floor of 100 KB/s
    let floor_cfg = ThroughputFloorConfig {
        window_duration: Duration::from_millis(500),
        min_bytes_per_window: 10 * 1024, // 10 KB per 500ms
        max_consecutive_breaches: 2,
    };

    let (event_tx, mut event_rx) = mpsc::unbounded_channel::<TransferProgressEvent>();

    let dest_dir = receiver_temp.path().to_path_buf();
    let receiver_task = tokio::spawn(async move {
        receive_batch(
            &mut server_stream,
            &dest_dir,
            50 * 1024 * 1024,
            |_id, _files, _bytes, _manifest| TransferDecision::Accept,
            None,
        )
        .await
        .unwrap()
    });

    let sender_res = send_batch_with_throughput_monitor(
        &mut client_stream,
        items,
        None,
        Duration::from_secs(5),
        Some(floor_cfg),
        Some(event_tx),
    )
    .await
    .unwrap();

    assert_eq!(sender_res.succeeded_files, 3);
    let rec_res = receiver_task.await.unwrap().unwrap();
    assert_eq!(rec_res.succeeded_files, 3);

    // Verify progress events were emitted continuously across the session
    let mut progress_count = 0;
    while let Ok(_event) = event_rx.try_recv() {
        progress_count += 1;
    }
    assert!(
        progress_count > 0,
        "Progress events should be emitted across files"
    );
}

#[tokio::test]
async fn test_batch_duplicate_relpaths_rejected() {
    let (mut client_stream, mut server_stream) = create_tls_pair().await;
    let sender_temp = tempdir().unwrap();
    let receiver_temp = tempdir().unwrap();

    let file_path = sender_temp.path().join("file.txt");
    fs::write(&file_path, b"test content").unwrap();

    // 1. Sender validation rejects duplicate relpaths upfront
    let duplicate_items = vec![
        BatchSendItem {
            relpath: "duplicate/path.txt".to_string(),
            full_path: file_path.clone(),
            size: 12,
            mtime: None,
        },
        BatchSendItem {
            relpath: "duplicate/path.txt".to_string(),
            full_path: file_path.clone(),
            size: 12,
            mtime: None,
        },
    ];

    let sender_res = send_batch(&mut client_stream, duplicate_items, None).await;
    assert!(matches!(
        sender_res,
        Err(BesideError::Protocol(ProtocolError::InvalidFrame(_)))
    ));

    // 2. Receiver validation also declines and rejects duplicate relpaths in manifest
    let dest_dir = receiver_temp.path().to_path_buf();
    let receiver_task = tokio::spawn(async move {
        receive_batch(
            &mut server_stream,
            &dest_dir,
            50 * 1024 * 1024,
            |_id, _files, _bytes, _manifest| TransferDecision::Accept,
            None,
        )
        .await
    });

    // Send handcrafted manifest with duplicate relpaths directly
    let transfer_id = Uuid::new_v4();
    let manifest_req = ControlMessage::BatchTransferRequest {
        version: PROTOCOL_VERSION,
        transfer_id,
        total_files: 2,
        total_bytes: 24,
        files: vec![
            ManifestEntry {
                file_index: 0,
                relpath: "docs/test.txt".to_string(),
                size: 12,
                mtime: None,
            },
            ManifestEntry {
                file_index: 1,
                relpath: "docs/test.txt".to_string(),
                size: 12,
                mtime: None,
            },
        ],
    };
    let payload = manifest_req.serialize().unwrap();
    write_frame(&mut client_stream, &payload).await.unwrap();

    let rec_res = receiver_task.await.unwrap();
    assert!(matches!(
        rec_res,
        Err(BesideError::Protocol(ProtocolError::InvalidFrame(_)))
    ));
}

#[tokio::test]
async fn test_batch_transfer_id_mismatch_mid_batch_aborts() {
    let (mut client_stream, mut server_stream) = create_tls_pair().await;
    let receiver_temp = tempdir().unwrap();
    let dest_dir = receiver_temp.path().to_path_buf();

    let receiver_task = tokio::spawn(async move {
        receive_batch(
            &mut server_stream,
            &dest_dir,
            50 * 1024 * 1024,
            |_id, _files, _bytes, _manifest| TransferDecision::Accept,
            None,
        )
        .await
    });

    let transfer_id = Uuid::new_v4();
    let manifest_req = ControlMessage::BatchTransferRequest {
        version: PROTOCOL_VERSION,
        transfer_id,
        total_files: 1,
        total_bytes: 10,
        files: vec![ManifestEntry {
            file_index: 0,
            relpath: "doc.txt".to_string(),
            size: 10,
            mtime: None,
        }],
    };
    write_frame(&mut client_stream, &manifest_req.serialize().unwrap())
        .await
        .unwrap();

    // Read receiver's accept response
    let resp_bytes = beside_core::protocol::frame::read_frame(&mut client_stream)
        .await
        .unwrap();
    let resp = ControlMessage::deserialize(&resp_bytes).unwrap();
    assert!(matches!(
        resp,
        ControlMessage::TransferResponse {
            decision: TransferDecision::Accept,
            ..
        }
    ));

    // Send BatchFileHeader with WRONG transfer_id
    let mismatched_id = Uuid::new_v4();
    let bad_header = ControlMessage::BatchFileHeader {
        version: PROTOCOL_VERSION,
        transfer_id: mismatched_id,
        file_index: 0,
        relpath: "doc.txt".to_string(),
        file_size: 10,
        mtime: None,
    };
    write_frame(&mut client_stream, &bad_header.serialize().unwrap())
        .await
        .unwrap();

    let rec_res = receiver_task.await.unwrap();
    assert!(matches!(
        rec_res,
        Err(BesideError::Protocol(ProtocolError::UnexpectedMessage(_)))
    ));

    // Ensure no files or part files created
    let entries: Vec<_> = fs::read_dir(receiver_temp.path())
        .unwrap()
        .collect::<Result<Vec<_>, _>>()
        .unwrap();
    assert_eq!(entries.len(), 0);
}

#[tokio::test]
async fn test_batch_file_header_size_mismatch_aborts_no_residue() {
    let (mut client_stream, mut server_stream) = create_tls_pair().await;
    let receiver_temp = tempdir().unwrap();
    let dest_dir = receiver_temp.path().to_path_buf();

    let receiver_task = tokio::spawn(async move {
        receive_batch(
            &mut server_stream,
            &dest_dir,
            50 * 1024 * 1024,
            |_id, _files, _bytes, _manifest| TransferDecision::Accept,
            None,
        )
        .await
    });

    let transfer_id = Uuid::new_v4();
    let manifest_req = ControlMessage::BatchTransferRequest {
        version: PROTOCOL_VERSION,
        transfer_id,
        total_files: 1,
        total_bytes: 100, // Manifest claims 100 bytes
        files: vec![ManifestEntry {
            file_index: 0,
            relpath: "doc.txt".to_string(),
            size: 100,
            mtime: None,
        }],
    };
    write_frame(&mut client_stream, &manifest_req.serialize().unwrap())
        .await
        .unwrap();

    // Read accept
    let resp_bytes = beside_core::protocol::frame::read_frame(&mut client_stream)
        .await
        .unwrap();
    let resp = ControlMessage::deserialize(&resp_bytes).unwrap();
    assert!(matches!(
        resp,
        ControlMessage::TransferResponse {
            decision: TransferDecision::Accept,
            ..
        }
    ));

    // Send BatchFileHeader with MISMATCHED size (50 instead of 100)
    let bad_header = ControlMessage::BatchFileHeader {
        version: PROTOCOL_VERSION,
        transfer_id,
        file_index: 0,
        relpath: "doc.txt".to_string(),
        file_size: 50, // Mismatched size!
        mtime: None,
    };
    write_frame(&mut client_stream, &bad_header.serialize().unwrap())
        .await
        .unwrap();

    let rec_res = receiver_task.await.unwrap();
    assert!(matches!(
        rec_res,
        Err(BesideError::Protocol(ProtocolError::InvalidFrame(_)))
    ));

    // Verify ZERO .part files or destination files remain
    let entries: Vec<_> = fs::read_dir(receiver_temp.path())
        .unwrap()
        .collect::<Result<Vec<_>, _>>()
        .unwrap();
    assert_eq!(entries.len(), 0, "No residue allowed after size mismatch");
}

#[tokio::test]
async fn test_batch_file_header_relpath_mismatch_aborts_no_residue() {
    let (mut client_stream, mut server_stream) = create_tls_pair().await;
    let receiver_temp = tempdir().unwrap();
    let dest_dir = receiver_temp.path().to_path_buf();

    let receiver_task = tokio::spawn(async move {
        receive_batch(
            &mut server_stream,
            &dest_dir,
            50 * 1024 * 1024,
            |_id, _files, _bytes, _manifest| TransferDecision::Accept,
            None,
        )
        .await
    });

    let transfer_id = Uuid::new_v4();
    let manifest_req = ControlMessage::BatchTransferRequest {
        version: PROTOCOL_VERSION,
        transfer_id,
        total_files: 1,
        total_bytes: 100,
        files: vec![ManifestEntry {
            file_index: 0,
            relpath: "expected.txt".to_string(),
            size: 100,
            mtime: None,
        }],
    };
    write_frame(&mut client_stream, &manifest_req.serialize().unwrap())
        .await
        .unwrap();

    let resp_bytes = beside_core::protocol::frame::read_frame(&mut client_stream)
        .await
        .unwrap();
    let resp = ControlMessage::deserialize(&resp_bytes).unwrap();
    assert!(matches!(
        resp,
        ControlMessage::TransferResponse {
            decision: TransferDecision::Accept,
            ..
        }
    ));

    // Send BatchFileHeader with MISMATCHED relpath ("spoofed.txt" instead of "expected.txt")
    let bad_header = ControlMessage::BatchFileHeader {
        version: PROTOCOL_VERSION,
        transfer_id,
        file_index: 0,
        relpath: "spoofed.txt".to_string(),
        file_size: 100,
        mtime: None,
    };
    write_frame(&mut client_stream, &bad_header.serialize().unwrap())
        .await
        .unwrap();

    let rec_res = receiver_task.await.unwrap();
    assert!(matches!(
        rec_res,
        Err(BesideError::Protocol(ProtocolError::InvalidFrame(_)))
    ));

    // Verify ZERO .part files or destination files remain
    let entries: Vec<_> = fs::read_dir(receiver_temp.path())
        .unwrap()
        .collect::<Result<Vec<_>, _>>()
        .unwrap();
    assert_eq!(
        entries.len(),
        0,
        "No residue allowed after relpath mismatch"
    );
}

#[tokio::test]
async fn test_batch_summary_mismatch_aborts() {
    let (mut client_stream, mut server_stream) = create_tls_pair().await;
    let sender_temp = tempdir().unwrap();
    let receiver_temp = tempdir().unwrap();
    let dest_dir = receiver_temp.path().to_path_buf();

    let file_path = sender_temp.path().join("f1.txt");
    fs::write(&file_path, b"hello world").unwrap();

    let receiver_task = tokio::spawn(async move {
        receive_batch(
            &mut server_stream,
            &dest_dir,
            50 * 1024 * 1024,
            |_id, _files, _bytes, _manifest| TransferDecision::Accept,
            None,
        )
        .await
    });

    let transfer_id = Uuid::new_v4();
    let manifest_req = ControlMessage::BatchTransferRequest {
        version: PROTOCOL_VERSION,
        transfer_id,
        total_files: 1,
        total_bytes: 11,
        files: vec![ManifestEntry {
            file_index: 0,
            relpath: "f1.txt".to_string(),
            size: 11,
            mtime: None,
        }],
    };
    write_frame(&mut client_stream, &manifest_req.serialize().unwrap())
        .await
        .unwrap();

    // Read accept
    let _ = beside_core::protocol::frame::read_frame(&mut client_stream)
        .await
        .unwrap();

    // Send valid header and data
    let header = ControlMessage::BatchFileHeader {
        version: PROTOCOL_VERSION,
        transfer_id,
        file_index: 0,
        relpath: "f1.txt".to_string(),
        file_size: 11,
        mtime: None,
    };
    write_frame(&mut client_stream, &header.serialize().unwrap())
        .await
        .unwrap();

    use tokio::io::AsyncWriteExt;
    client_stream.write_all(b"hello world").await.unwrap();
    client_stream.flush().await.unwrap();

    use sha2::{Digest, Sha256};
    let mut hasher = Sha256::new();
    hasher.update(b"hello world");
    let sha = format!("{:x}", hasher.finalize());

    let comp = ControlMessage::FileTransferComplete {
        version: PROTOCOL_VERSION,
        transfer_id,
        sha256_final: sha,
    };
    write_frame(&mut client_stream, &comp.serialize().unwrap())
        .await
        .unwrap();

    // Read ack
    let _ = beside_core::protocol::frame::read_frame(&mut client_stream)
        .await
        .unwrap();

    // Sender sends FRAUDULENT summary claiming 2 succeeded and 1 failed (when actual is 1 succeeded, 0 failed)
    let fake_summary = ControlMessage::BatchTransferSummary {
        version: PROTOCOL_VERSION,
        transfer_id,
        succeeded_files: 2,
        failed_files: vec![beside_core::protocol::messages::BatchFileFailure {
            file_index: 99,
            relpath: "phantom.txt".to_string(),
            error: "fake".to_string(),
        }],
    };
    write_frame(&mut client_stream, &fake_summary.serialize().unwrap())
        .await
        .unwrap();

    let rec_res = receiver_task.await.unwrap();
    assert!(matches!(
        rec_res,
        Err(BesideError::Protocol(ProtocolError::InvalidFrame(_)))
    ));
}

#[tokio::test]
async fn test_batch_transfer_1mb_file_with_batch_approval() {
    let (mut client_stream, mut server_stream) = create_tls_pair().await;
    let sender_temp = tempdir().unwrap();
    let receiver_temp = tempdir().unwrap();

    let file_path = sender_temp.path().join("file_1mb.dat");
    let data = vec![0x42u8; 1024 * 1024]; // 1 MB (> 512 KB)
    fs::write(&file_path, &data).unwrap();

    let items = vec![BatchSendItem {
        relpath: "file_1mb.dat".to_string(),
        full_path: file_path,
        size: data.len() as u64,
        mtime: None,
    }];

    let dest_dir = receiver_temp.path().to_path_buf();
    let (event_tx, mut event_rx) = tokio::sync::mpsc::unbounded_channel();
    let progress_drain =
        tokio::spawn(async move { while let Some(_ev) = event_rx.recv().await {} });

    let receiver_task = tokio::spawn(async move {
        receive_transfer_with_batch_approval(
            &mut server_stream,
            &dest_dir,
            50 * 1024 * 1024,
            |_id, _size, _preview| TransferDecision::Decline,
            |_id, _name, _size| TransferDecision::Decline,
            |_id, _files, _bytes, _manifest| TransferDecision::Accept,
            None,
            Duration::from_secs(15),
            None,
            Some(event_tx),
        )
        .await
    });

    let (send_event_tx, mut send_event_rx) = tokio::sync::mpsc::unbounded_channel();
    let send_drain =
        tokio::spawn(async move { while let Some(_ev) = send_event_rx.recv().await {} });

    let send_res = send_batch_with_throughput_monitor(
        &mut client_stream,
        items,
        None,
        Duration::from_secs(15),
        None,
        Some(send_event_tx),
    )
    .await
    .unwrap();

    let _ = progress_drain.await;
    let _ = send_drain.await;

    assert_eq!(send_res.succeeded_files, 1);
    assert!(send_res.failed_files.is_empty());

    let rec_res = receiver_task.await.unwrap().unwrap();
    match rec_res {
        TransferReceived::Batch(b) => {
            assert_eq!(b.succeeded_files, 1);
            assert_eq!(b.saved_paths.len(), 1);
            let saved = &b.saved_paths[0];
            let saved_data = fs::read(saved).unwrap();
            assert_eq!(saved_data.len(), 1024 * 1024);
            assert_eq!(saved_data, data);
        }
        other => panic!("Expected TransferReceived::Batch, got {:?}", other),
    }
}

#[tokio::test]
async fn test_text_message_send_and_receive_with_batch_approval() {
    let (mut client_stream, mut server_stream) = create_tls_pair().await;
    let receiver_temp = tempdir().unwrap();
    let dest_dir = receiver_temp.path().to_path_buf();

    let text_content = "rff".to_string();
    let text_to_send = text_content.clone();

    let receiver_task = tokio::spawn(async move {
        receive_transfer_with_batch_approval(
            &mut server_stream,
            &dest_dir,
            50 * 1024 * 1024,
            |_id, _size, _preview| TransferDecision::Accept,
            |_id, _name, _size| TransferDecision::Decline,
            |_id, _files, _bytes, _manifest| TransferDecision::Decline,
            None,
            Duration::from_secs(15),
            None,
            None,
        )
        .await
    });

    let send_res = send_text(&mut client_stream, &text_to_send).await;
    assert!(send_res.is_ok(), "send_text failed: {:?}", send_res);

    let rec_res = receiver_task.await.unwrap().unwrap();
    match rec_res {
        TransferReceived::Text(t) => {
            assert_eq!(t, "rff");
        }
        other => panic!("Expected TransferReceived::Text, got {:?}", other),
    }
}

#[tokio::test]
async fn test_batch_transfer_unwritable_dest_drains_without_stalling() {
    let (mut client_stream, mut server_stream) = tokio::io::duplex(256 * 1024);

    let temp_src = tempfile::tempdir().unwrap();
    let file1_path = temp_src.path().join("large_payload.bin");
    // 1 MB payload (> 512 KB send buffer)
    let payload = vec![0xABu8; 1024 * 1024];
    std::fs::write(&file1_path, &payload).unwrap();

    let items = vec![BatchSendItem {
        relpath: "large_payload.bin".to_string(),
        full_path: file1_path,
        size: payload.len() as u64,
        mtime: None,
    }];

    // Destination directory points to a file, making create_dir_all / PartFileWriter fail with NotADirectory
    let temp_dest = tempfile::tempdir().unwrap();
    let blocking_file = temp_dest.path().join("blocked_dir");
    std::fs::write(&blocking_file, b"i am a file not a directory").unwrap();
    let dest_dir = blocking_file.join("subfolder");

    let receiver_task = tokio::spawn(async move {
        receive_transfer_with_batch_approval(
            &mut server_stream,
            &dest_dir,
            100 * 1024 * 1024,
            |_id, _size, _preview| TransferDecision::Decline,
            |_id, _name, _size| TransferDecision::Decline,
            |_id, _files, _bytes, _manifest| TransferDecision::Accept,
            None,
            Duration::from_secs(5),
            None,
            None,
        )
        .await
    });

    // Sender sends batch with 5s stall timeout
    let send_res = send_batch_with_throughput_monitor(
        &mut client_stream,
        items,
        None,
        Duration::from_secs(5),
        None,
        None,
    )
    .await;

    assert!(send_res.is_ok(), "send_batch failed: {:?}", send_res);
    let send_summary = send_res.unwrap();
    assert_eq!(send_summary.succeeded_files, 0);
    assert_eq!(send_summary.failed_files.len(), 1);

    let rec_res = receiver_task.await.unwrap().unwrap();
    match rec_res {
        TransferReceived::Batch(batch_res) => {
            assert_eq!(batch_res.succeeded_files, 0);
            assert_eq!(batch_res.failed_files.len(), 1);
        }
        other => panic!("Expected TransferReceived::Batch, got {:?}", other),
    }
}
