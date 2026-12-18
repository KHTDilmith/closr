use beside_core::crypto::cert::DeviceCert;
use beside_core::protocol::messages::TransferDecision;
use beside_core::transfer::receiver::{receive_file, receive_text};
use beside_core::transfer::sender::{send_file, send_text};
use beside_core::transport::tls::{create_client_tls_config, create_server_tls_config};
use rustls::pki_types::ServerName;
use std::sync::Arc;
use tempfile::tempdir;
use tokio::io::{duplex, AsyncWriteExt};
use tokio::sync::watch;
use tokio_rustls::{TlsAcceptor, TlsConnector};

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

#[tokio::test]
async fn test_send_and_receive_text_after_approval() {
    let (mut client_stream, mut server_stream) = create_tls_pair().await;

    let payload = "Hello Beside! Ultra-fast local file & text sharing.";
    let receiver_task = tokio::spawn(async move {
        receive_text(&mut server_stream, |_transfer_id, size, preview| {
            assert_eq!(size, payload.len() as u64);
            assert!(preview.contains("Hello Beside!"));
            TransferDecision::Accept
        })
        .await
        .unwrap()
    });

    let send_res = send_text(&mut client_stream, payload).await;
    assert!(send_res.is_ok());

    let received = receiver_task.await.unwrap();
    assert_eq!(received, Some(payload.to_string()));
}

#[tokio::test]
async fn test_text_declined_by_receiver() {
    let (mut client_stream, mut server_stream) = create_tls_pair().await;

    let payload = "Secret draft";
    let receiver_task = tokio::spawn(async move {
        receive_text(&mut server_stream, |_id, _size, _preview| {
            TransferDecision::Decline
        })
        .await
        .unwrap()
    });

    let send_res = send_text(&mut client_stream, payload).await;
    assert!(send_res.is_err());

    let received = receiver_task.await.unwrap();
    assert_eq!(received, None);
}

#[tokio::test]
async fn test_text_exceeding_1mb_rejected() {
    let (mut client_stream, _server_stream) = create_tls_pair().await;

    // 1 MB + 1 byte
    let large_text = "x".repeat(1_048_576 + 1);
    let send_res = send_text(&mut client_stream, &large_text).await;
    assert!(send_res.is_err());
    let err_msg = format!("{:?}", send_res.err());
    assert!(err_msg.contains("exceeds 1 MB cap"));
}

#[tokio::test]
async fn test_streamed_file_transfer_sha256_verified() {
    let (mut client_stream, mut server_stream) = create_tls_pair().await;
    let temp_dir = tempdir().unwrap();
    let dest_dir = temp_dir.path().to_path_buf();

    // 5 MB of generated test data
    let file_data = vec![0x42u8; 5 * 1024 * 1024];
    let file_size = file_data.len() as u64;

    let dest_dir_clone = dest_dir.clone();
    let receiver_task = tokio::spawn(async move {
        receive_file(
            &mut server_stream,
            &dest_dir_clone,
            100 * 1024 * 1024, // 100 MB available
            |_id, _name, _size| TransferDecision::Accept,
            None,
        )
        .await
        .unwrap()
    });

    let cursor = std::io::Cursor::new(file_data.clone());
    let send_res = send_file(
        &mut client_stream,
        "sample_document.pdf",
        file_size,
        cursor,
        None,
    )
    .await;

    assert!(send_res.is_ok(), "File send failed: {:?}", send_res.err());

    let final_path = receiver_task.await.unwrap().expect("File should be saved");
    assert_eq!(final_path.file_name().unwrap(), "sample_document.pdf");
    assert!(final_path.exists());

    // Verify received file content bit-for-bit
    let saved_bytes = tokio::fs::read(&final_path).await.unwrap();
    assert_eq!(saved_bytes.len(), file_data.len());
    assert_eq!(saved_bytes, file_data);

    // Verify no leftover .part files exist
    let mut entries = tokio::fs::read_dir(&dest_dir).await.unwrap();
    while let Some(entry) = entries.next_entry().await.unwrap() {
        assert!(
            !entry.file_name().to_string_lossy().ends_with(".part"),
            "Leftover .part file found: {:?}",
            entry.file_name()
        );
    }
}

#[tokio::test]
async fn test_streamed_file_hash_mismatch_detected() {
    let (mut client_stream, mut server_stream) = create_tls_pair().await;
    let temp_dir = tempdir().unwrap();
    let dest_dir = temp_dir.path().to_path_buf();

    let dest_dir_clone = dest_dir.clone();
    let receiver_task = tokio::spawn(async move {
        receive_file(
            &mut server_stream,
            &dest_dir_clone,
            50 * 1024 * 1024,
            |_id, _name, _size| TransferDecision::Accept,
            None,
        )
        .await
    });

    // Sender sends FileTransferRequest for 100 bytes, streams 100 bytes of zeros,
    // but sends a forged/wrong sha256_final in FileTransferComplete
    use beside_core::protocol::messages::{ControlMessage, TransferDecision as TD};
    use beside_core::transfer::session::{read_message_with_timeout, write_message};
    use uuid::Uuid;

    let transfer_id = Uuid::new_v4();
    let req = ControlMessage::FileTransferRequest {
        version: beside_core::PROTOCOL_VERSION,
        transfer_id,
        file_name: "corrupted.bin".to_string(),
        file_size: 100,
        mime_type: None,
    };
    write_message(&mut client_stream, &req).await.unwrap();

    let resp = read_message_with_timeout(&mut client_stream, 10)
        .await
        .unwrap();
    match resp {
        ControlMessage::TransferResponse { decision, .. } => assert_eq!(decision, TD::Accept),
        other => panic!("Unexpected response: {:?}", other),
    }

    // Stream 100 bytes
    client_stream.write_all(&[0u8; 100]).await.unwrap();
    client_stream.flush().await.unwrap();

    // Send intentionally WRONG hash
    let fake_hash = "0000000000000000000000000000000000000000000000000000000000000000";
    let comp = ControlMessage::FileTransferComplete {
        version: beside_core::PROTOCOL_VERSION,
        transfer_id,
        sha256_final: fake_hash.to_string(),
    };
    write_message(&mut client_stream, &comp).await.unwrap();

    let recv_res = receiver_task.await.unwrap();
    assert!(recv_res.is_err(), "Receiver must reject hash mismatch");

    // Assert .part was deleted and no final file exists
    let mut entries = tokio::fs::read_dir(&dest_dir).await.unwrap();
    let mut count = 0;
    while (entries.next_entry().await.unwrap()).is_some() {
        count += 1;
    }
    assert_eq!(
        count, 0,
        "No files or partials should remain on hash mismatch"
    );
}

#[tokio::test]
async fn test_insufficient_storage_rejected() {
    let (mut client_stream, mut server_stream) = create_tls_pair().await;
    let temp_dir = tempdir().unwrap();

    let dest_dir = temp_dir.path().to_path_buf();
    let receiver_task = tokio::spawn(async move {
        receive_file(
            &mut server_stream,
            &dest_dir,
            5 * 1024 * 1024, // Only 5 MB available
            |_id, _name, _size| TransferDecision::Accept,
            None,
        )
        .await
    });

    let cursor = std::io::Cursor::new(vec![0u8; 1024]);
    // Request sending a 20 MB file when receiver only has 5 MB (+ 10 MB margin)
    let send_res = send_file(
        &mut client_stream,
        "huge.bin",
        20 * 1024 * 1024,
        cursor,
        None,
    )
    .await;

    assert!(send_res.is_err());
    let recv_res = receiver_task.await.unwrap();
    assert!(recv_res.is_err());
}

#[tokio::test]
async fn test_cancel_mid_transfer_by_sender() {
    let (mut client_stream, mut server_stream) = create_tls_pair().await;
    let temp_dir = tempdir().unwrap();
    let dest_dir = temp_dir.path().to_path_buf();

    let (cancel_tx, cancel_rx) = watch::channel(false);

    let dest_dir_clone = dest_dir.clone();
    let receiver_task = tokio::spawn(async move {
        receive_file(
            &mut server_stream,
            &dest_dir_clone,
            50 * 1024 * 1024,
            |_id, _name, _size| TransferDecision::Accept,
            None,
        )
        .await
    });

    // Cancel after initiating send
    let send_task = tokio::spawn(async move {
        let cursor = tokio::io::repeat(0x55);
        send_file(
            &mut client_stream,
            "cancelled.dat",
            10 * 1024 * 1024,
            cursor,
            Some(cancel_rx),
        )
        .await
    });

    // Trigger cancellation
    tokio::time::sleep(tokio::time::Duration::from_millis(50)).await;
    let _ = cancel_tx.send(true);

    let send_res = send_task.await.unwrap();
    assert!(send_res.is_err());

    let _ = receiver_task.await;

    // Verify .part file cleanup
    let mut entries = tokio::fs::read_dir(&dest_dir).await.unwrap();
    let mut part_found = false;
    while let Some(entry) = entries.next_entry().await.unwrap() {
        if entry.file_name().to_string_lossy().ends_with(".part") {
            part_found = true;
        }
    }
    assert!(
        !part_found,
        "Partial .part file must be cleaned up on cancel"
    );
}

#[tokio::test]
async fn test_cancel_mid_transfer_by_receiver() {
    let (mut client_stream, mut server_stream) = create_tls_pair().await;
    let temp_dir = tempdir().unwrap();
    let dest_dir = temp_dir.path().to_path_buf();

    let (cancel_tx, cancel_rx) = watch::channel(false);

    let dest_dir_clone = dest_dir.clone();
    let receiver_task = tokio::spawn(async move {
        receive_file(
            &mut server_stream,
            &dest_dir_clone,
            50 * 1024 * 1024,
            |_id, _name, _size| TransferDecision::Accept,
            Some(cancel_rx),
        )
        .await
    });

    let send_task = tokio::spawn(async move {
        let cursor = tokio::io::repeat(0xAA);
        send_file(
            &mut client_stream,
            "receiver_cancelled.dat",
            10 * 1024 * 1024,
            cursor,
            None,
        )
        .await
    });

    // Trigger receiver cancellation
    tokio::time::sleep(tokio::time::Duration::from_millis(50)).await;
    let _ = cancel_tx.send(true);

    let recv_res = receiver_task.await.unwrap();
    assert!(recv_res.is_err());

    let _ = send_task.await;

    // Verify .part cleanup
    let mut entries = tokio::fs::read_dir(&dest_dir).await.unwrap();
    let mut count = 0;
    while (entries.next_entry().await.unwrap()).is_some() {
        count += 1;
    }
    assert_eq!(count, 0, "All partials must be deleted on receiver cancel");
}

#[tokio::test]
async fn test_interrupted_socket_cleans_up_part_file() {
    let (mut client_stream, mut server_stream) = create_tls_pair().await;
    let temp_dir = tempdir().unwrap();
    let dest_dir = temp_dir.path().to_path_buf();

    let dest_dir_clone = dest_dir.clone();
    let receiver_task = tokio::spawn(async move {
        receive_file(
            &mut server_stream,
            &dest_dir_clone,
            50 * 1024 * 1024,
            |_id, _name, _size| TransferDecision::Accept,
            None,
        )
        .await
    });

    // Start sending then abruptly drop client_stream
    use beside_core::protocol::messages::ControlMessage;
    use beside_core::transfer::session::{read_message_with_timeout, write_message};
    use uuid::Uuid;

    let transfer_id = Uuid::new_v4();
    let req = ControlMessage::FileTransferRequest {
        version: beside_core::PROTOCOL_VERSION,
        transfer_id,
        file_name: "interrupted.bin".to_string(),
        file_size: 1_000_000,
        mime_type: None,
    };
    write_message(&mut client_stream, &req).await.unwrap();
    let _ = read_message_with_timeout(&mut client_stream, 10)
        .await
        .unwrap();

    // Send 10 KB then drop
    client_stream.write_all(&[0x11u8; 10240]).await.unwrap();
    client_stream.flush().await.unwrap();
    drop(client_stream); // ABRUPT DISCONNECT

    let recv_res = receiver_task.await.unwrap();
    assert!(
        recv_res.is_err(),
        "Receiver must report error on interrupted stream"
    );

    // Verify .part file was deleted
    let mut entries = tokio::fs::read_dir(&dest_dir).await.unwrap();
    let mut part_count = 0;
    while let Some(entry) = entries.next_entry().await.unwrap() {
        if entry.file_name().to_string_lossy().ends_with(".part") {
            part_count += 1;
        }
    }
    assert_eq!(
        part_count, 0,
        "No partial file should be left after socket interruption"
    );
}

#[tokio::test]
async fn test_stalled_stream_timeout() {
    tokio::time::pause(); // Enable virtual time

    let (mut client_stream, mut server_stream) = create_tls_pair().await;
    let temp_dir = tempdir().unwrap();
    let dest_dir = temp_dir.path().to_path_buf();

    let receiver_task = tokio::spawn(async move {
        receive_file(
            &mut server_stream,
            &dest_dir,
            50 * 1024 * 1024,
            |_id, _name, _size| TransferDecision::Accept,
            None,
        )
        .await
    });

    use beside_core::protocol::messages::ControlMessage;
    use beside_core::transfer::session::{read_message_with_timeout, write_message};
    use uuid::Uuid;

    let transfer_id = Uuid::new_v4();
    let req = ControlMessage::FileTransferRequest {
        version: beside_core::PROTOCOL_VERSION,
        transfer_id,
        file_name: "stalled.bin".to_string(),
        file_size: 1_000_000,
        mime_type: None,
    };
    write_message(&mut client_stream, &req).await.unwrap();
    let _ = read_message_with_timeout(&mut client_stream, 10)
        .await
        .unwrap();

    // Now client stops sending ANY bytes (simulating stalled network)
    // Advance virtual time by 16 seconds (exceeding STALLED_STREAM_TIMEOUT_SECS = 15)
    tokio::time::advance(tokio::time::Duration::from_secs(16)).await;

    let recv_res = receiver_task.await.unwrap();
    assert!(
        recv_res.is_err(),
        "Receiver must time out on stalled stream"
    );
    let err = recv_res.unwrap_err();
    match err {
        beside_core::error::BesideError::Protocol(
            beside_core::error::ProtocolError::StalledStream {
                timeout_secs,
                context,
            },
        ) => {
            assert_eq!(timeout_secs, 15);
            assert_eq!(context, "reading streamed chunk from network");
        }
        other => panic!("Expected StalledStream error, got: {:?}", other),
    }
}

#[tokio::test]
async fn test_configurable_stall_detection_aborts_with_stalled_stream_error() {
    use beside_core::error::{BesideError, ProtocolError};
    use beside_core::protocol::messages::ControlMessage;
    use beside_core::transfer::receiver::receive_file_with_stall_timeout;
    use beside_core::transfer::session::{read_message_with_timeout, write_message};
    use std::time::Duration;
    use uuid::Uuid;

    let (mut client_stream, mut server_stream) = create_tls_pair().await;
    let temp_dir = tempdir().unwrap();
    let dest_dir = temp_dir.path().to_path_buf();

    // Use a short 100ms configurable stall timeout
    let stall_timeout = Duration::from_millis(100);

    let receiver_task = tokio::spawn(async move {
        receive_file_with_stall_timeout(
            &mut server_stream,
            &dest_dir,
            50 * 1024 * 1024,
            |_id, _name, _size| TransferDecision::Accept,
            None,
            stall_timeout,
        )
        .await
    });

    let transfer_id = Uuid::new_v4();
    let req = ControlMessage::FileTransferRequest {
        version: beside_core::PROTOCOL_VERSION,
        transfer_id,
        file_name: "stall_injected.bin".to_string(),
        file_size: 1_000_000,
        mime_type: None,
    };
    write_message(&mut client_stream, &req).await.unwrap();
    let _ = read_message_with_timeout(&mut client_stream, 10)
        .await
        .unwrap();

    // Send 1 chunk then stall (sleep 250ms, exceeding the 100ms stall timeout)
    client_stream.write_all(&[0x42u8; 1024]).await.unwrap();
    client_stream.flush().await.unwrap();
    tokio::time::sleep(Duration::from_millis(250)).await;

    let recv_res = receiver_task.await.unwrap();
    assert!(recv_res.is_err(), "Must abort when stream stalls");

    match recv_res.unwrap_err() {
        BesideError::Protocol(ProtocolError::StalledStream { context, .. }) => {
            assert_eq!(context, "reading streamed chunk from network");
        }
        other => panic!("Expected ProtocolError::StalledStream, got {:?}", other),
    }

    // Verify temp file cleanup and final file never created
    assert!(
        !temp_dir.path().join("stall_injected.bin").exists(),
        "Killed/stalled transfer must NEVER leave a partial file under the final name"
    );
}

#[tokio::test]
async fn test_windowed_throughput_floor_sluggish_event_and_consecutive_abort() {
    use beside_core::error::{BesideError, ProtocolError};
    use beside_core::protocol::messages::ControlMessage;
    use beside_core::transfer::receiver::receive_file_with_throughput_monitor;
    use beside_core::transfer::session::{read_message_with_timeout, write_message};
    use beside_core::transfer::throughput::{ThroughputFloorConfig, TransferProgressEvent};
    use std::time::Duration;
    use tokio::sync::mpsc;
    use uuid::Uuid;

    let (mut client_stream, mut server_stream) = create_tls_pair().await;
    let temp_dir = tempdir().unwrap();
    let dest_dir = temp_dir.path().to_path_buf();

    // 50ms window, 50 KB floor per window, abort after 2 consecutive breaches
    let floor_cfg = ThroughputFloorConfig {
        window_duration: Duration::from_millis(60),
        min_bytes_per_window: 50_000,
        max_consecutive_breaches: 2,
    };

    let (event_tx, mut event_rx) = mpsc::unbounded_channel();

    let receiver_task = tokio::spawn(async move {
        receive_file_with_throughput_monitor(
            &mut server_stream,
            &dest_dir,
            50 * 1024 * 1024,
            |_id, _name, _size| TransferDecision::Accept,
            None,
            Duration::from_secs(15),
            Some(floor_cfg),
            Some(event_tx),
        )
        .await
    });

    let transfer_id = Uuid::new_v4();
    let req = ControlMessage::FileTransferRequest {
        version: beside_core::PROTOCOL_VERSION,
        transfer_id,
        file_name: "trickle_abort.bin".to_string(),
        file_size: 500_000,
        mime_type: None,
    };
    write_message(&mut client_stream, &req).await.unwrap();
    let _ = read_message_with_timeout(&mut client_stream, 10)
        .await
        .unwrap();

    // Trickle: send 100 bytes every 35ms (well within 15s per-chunk stall timeout, but far below 50 KB / 60ms floor)
    for _ in 0..8 {
        if client_stream.write_all(&[0x11u8; 100]).await.is_err() {
            break;
        }
        let _ = client_stream.flush().await;
        tokio::time::sleep(Duration::from_millis(35)).await;
    }

    let recv_res = receiver_task.await.unwrap();
    assert!(
        recv_res.is_err(),
        "Must abort when floor breached 2 consecutive windows"
    );

    match recv_res.unwrap_err() {
        BesideError::Protocol(ProtocolError::ThroughputFloorBreached {
            consecutive_windows,
            ..
        }) => {
            assert_eq!(consecutive_windows, 2);
        }
        other => panic!("Expected ThroughputFloorBreached, got {:?}", other),
    }

    // Verify SluggishStream event was dispatched before final abort
    let mut saw_sluggish = false;
    while let Ok(event) = event_rx.try_recv() {
        if let TransferProgressEvent::SluggishStream {
            consecutive_breaches,
            ..
        } = event
        {
            if consecutive_breaches == 1 {
                saw_sluggish = true;
            }
        }
    }
    assert!(
        saw_sluggish,
        "Must emit SluggishStream event on first breach"
    );
    assert!(!temp_dir.path().join("trickle_abort.bin").exists());
}

#[tokio::test]
async fn test_windowed_throughput_floor_recovery_prevents_abort() {
    use beside_core::protocol::messages::{ControlMessage, FileTransferStatus};
    use beside_core::transfer::receiver::receive_file_with_throughput_monitor;
    use beside_core::transfer::session::{read_message_with_timeout, write_message};
    use beside_core::transfer::throughput::{ThroughputFloorConfig, TransferProgressEvent};
    use sha2::{Digest, Sha256};
    use std::time::Duration;
    use tokio::sync::mpsc;
    use uuid::Uuid;

    let (mut client_stream, mut server_stream) = create_tls_pair().await;
    let temp_dir = tempdir().unwrap();
    let dest_dir = temp_dir.path().to_path_buf();

    // 60ms window, 5000 bytes floor per window, abort after 2 consecutive breaches
    let floor_cfg = ThroughputFloorConfig {
        window_duration: Duration::from_millis(60),
        min_bytes_per_window: 5000,
        max_consecutive_breaches: 2,
    };

    let (event_tx, mut event_rx) = mpsc::unbounded_channel();
    let file_size: u64 = 8000;

    let receiver_task = tokio::spawn(async move {
        receive_file_with_throughput_monitor(
            &mut server_stream,
            &dest_dir,
            50 * 1024 * 1024,
            |_id, _name, _size| TransferDecision::Accept,
            None,
            Duration::from_secs(15),
            Some(floor_cfg),
            Some(event_tx),
        )
        .await
    });

    let transfer_id = Uuid::new_v4();
    let req = ControlMessage::FileTransferRequest {
        version: beside_core::PROTOCOL_VERSION,
        transfer_id,
        file_name: "recovered.bin".to_string(),
        file_size,
        mime_type: None,
    };
    write_message(&mut client_stream, &req).await.unwrap();
    let _ = read_message_with_timeout(&mut client_stream, 10)
        .await
        .unwrap();

    let mut hasher = Sha256::new();

    // Window 1: Trickle 100 bytes at T=0, wait 70ms, trickle 100 bytes at T=70ms -> triggers window 1 breach (< 5000 floor)
    let chunk1a = vec![0x33u8; 100];
    hasher.update(&chunk1a);
    client_stream.write_all(&chunk1a).await.unwrap();
    client_stream.flush().await.unwrap();
    tokio::time::sleep(Duration::from_millis(70)).await;

    let chunk1b = vec![0x33u8; 100];
    hasher.update(&chunk1b);
    client_stream.write_all(&chunk1b).await.unwrap();
    client_stream.flush().await.unwrap();
    tokio::time::sleep(Duration::from_millis(30)).await;

    // Window 2: Send remaining 7800 bytes (> 5000 floor) -> Recovered!
    let chunk2 = vec![0x33u8; 7800];
    hasher.update(&chunk2);
    client_stream.write_all(&chunk2).await.unwrap();
    client_stream.flush().await.unwrap();

    let sha256_final = format!("{:x}", hasher.finalize());
    let complete_msg = ControlMessage::FileTransferComplete {
        version: beside_core::PROTOCOL_VERSION,
        transfer_id,
        sha256_final,
    };
    write_message(&mut client_stream, &complete_msg)
        .await
        .unwrap();

    let ack: ControlMessage = read_message_with_timeout(&mut client_stream, 10)
        .await
        .unwrap();
    assert!(matches!(
        ack,
        ControlMessage::FileTransferAck {
            status: FileTransferStatus::Success,
            ..
        }
    ));

    let recv_res = receiver_task.await.unwrap();
    assert!(
        recv_res.is_ok(),
        "Must succeed after recovering from first sluggish window"
    );

    // Verify SluggishStream was received for window 1
    let mut saw_sluggish = false;
    while let Ok(event) = event_rx.try_recv() {
        if let TransferProgressEvent::SluggishStream {
            consecutive_breaches: 1,
            ..
        } = event
        {
            saw_sluggish = true;
        }
    }
    assert!(saw_sluggish);
    assert!(temp_dir.path().join("recovered.bin").exists());
}
