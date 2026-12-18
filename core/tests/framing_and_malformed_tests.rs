use beside_core::error::ProtocolError;
use beside_core::protocol::frame::{read_frame, write_frame};
use beside_core::protocol::messages::ControlMessage;
use beside_core::{MAX_CONTROL_MESSAGE_SIZE, MAX_FILENAME_BYTES};
use tokio::io::duplex;

#[tokio::test]
async fn test_frame_size_boundary_and_oversized_rejection() {
    let (mut client, mut server) = duplex(128 * 1024);

    // 1. Max allowed size: 64 KB (65,536 bytes)
    let max_payload = vec![b'x'; MAX_CONTROL_MESSAGE_SIZE];
    tokio::spawn(async move {
        write_frame(&mut client, &max_payload).await.unwrap();
    });

    let received = read_frame(&mut server).await.unwrap();
    assert_eq!(received.len(), MAX_CONTROL_MESSAGE_SIZE);

    // 2. Oversized payload: 65,537 bytes rejected on write
    let (mut client2, _) = duplex(128 * 1024);
    let oversized = vec![b'x'; MAX_CONTROL_MESSAGE_SIZE + 1];
    let res = write_frame(&mut client2, &oversized).await;
    assert!(res.is_err());
    match res.unwrap_err() {
        ProtocolError::OversizedMessage { actual, max } => {
            assert_eq!(actual, MAX_CONTROL_MESSAGE_SIZE + 1);
            assert_eq!(max, MAX_CONTROL_MESSAGE_SIZE);
        }
        other => panic!("Expected OversizedMessage, got {:?}", other),
    }

    // 3. Oversized header length on read triggers OversizedMessage
    let (mut client3, mut server3) = duplex(1024);
    tokio::spawn(async move {
        use tokio::io::AsyncWriteExt;
        let fake_len = ((MAX_CONTROL_MESSAGE_SIZE + 100) as u32).to_be_bytes();
        client3.write_all(&fake_len).await.unwrap();
        client3.flush().await.unwrap();
    });

    let read_res = read_frame(&mut server3).await;
    assert!(read_res.is_err());
    match read_res.unwrap_err() {
        ProtocolError::OversizedMessage { actual, max } => {
            assert_eq!(actual, MAX_CONTROL_MESSAGE_SIZE + 100);
            assert_eq!(max, MAX_CONTROL_MESSAGE_SIZE);
        }
        other => panic!("Expected OversizedMessage on read, got {:?}", other),
    }
}

#[tokio::test]
async fn test_malformed_json_control_message() {
    let corrupt_json = b"{\"type\":\"session_init\",\"version\":1, unquoted_broken";
    let res = ControlMessage::deserialize(corrupt_json);
    assert!(res.is_err());
    match res.unwrap_err() {
        ProtocolError::Json(_) => {}
        other => panic!("Expected ProtocolError::Json, got {:?}", other),
    }
}

#[tokio::test]
async fn test_unsupported_protocol_version() {
    let future_msg = br#"{
        "type": "session_init",
        "version": 99,
        "device_name": "Future Phone",
        "instance_id": "00000000-0000-0000-0000-000000000000"
    }"#;

    let res = ControlMessage::deserialize(future_msg);
    assert!(res.is_err());
    match res.unwrap_err() {
        ProtocolError::VersionMismatch { expected, got } => {
            assert_eq!(expected, beside_core::PROTOCOL_VERSION);
            assert_eq!(got, 99);
        }
        other => panic!("Expected VersionMismatch, got {:?}", other),
    }
}

#[tokio::test]
async fn test_overlong_filename_validation() {
    let overlong_name = "b".repeat(MAX_FILENAME_BYTES + 1);
    let msg = ControlMessage::FileTransferRequest {
        version: beside_core::PROTOCOL_VERSION,
        transfer_id: uuid::Uuid::new_v4(),
        file_name: overlong_name,
        file_size: 1000,
        mime_type: None,
    };
    let serialized = serde_json::to_vec(&msg).unwrap();
    let res = ControlMessage::deserialize(&serialized);
    assert!(res.is_err());
    match res.unwrap_err() {
        ProtocolError::InvalidFrame(err_msg) => {
            assert!(err_msg.contains("Filename exceeds"));
        }
        other => panic!(
            "Expected InvalidFrame for overlong filename, got {:?}",
            other
        ),
    }
}

#[test]
fn test_unknown_fields_rejected() {
    let json_with_extra = br#"{
        "type": "session_init",
        "version": 2,
        "device_name": "TestDevice",
        "instance_id": "00000000-0000-0000-0000-000000000000",
        "unrecognized_field": "exploit"
    }"#;
    let res = ControlMessage::deserialize(json_with_extra);
    assert!(res.is_err(), "Should reject unknown fields");
    let err_str = format!("{:?}", res.unwrap_err());
    assert!(
        err_str.contains("unknown field") || err_str.contains("unrecognized_field"),
        "Error should cite unknown field, got: {}",
        err_str
    );

    // Also test unknown field in nested ManifestEntry
    let json_manifest_extra = br#"{
        "type": "batch_transfer_request",
        "version": 2,
        "transfer_id": "00000000-0000-0000-0000-000000000000",
        "total_files": 1,
        "total_bytes": 100,
        "files": [
            {
                "file_index": 0,
                "relpath": "doc.txt",
                "size": 100,
                "attacker_tag": "injected"
            }
        ]
    }"#;
    let res2 = ControlMessage::deserialize(json_manifest_extra);
    assert!(
        res2.is_err(),
        "Should reject unknown field in ManifestEntry"
    );
}

#[test]
fn test_trailing_bytes_after_json_rejected() {
    let json_with_trailing = br#"{
        "type": "session_init",
        "version": 2,
        "device_name": "TestDevice",
        "instance_id": "00000000-0000-0000-0000-000000000000"
    }   extra_garbage"#;
    let res = ControlMessage::deserialize(json_with_trailing);
    assert!(res.is_err(), "Should reject trailing characters");

    let json_with_second_doc = br#"{
        "type": "session_init",
        "version": 2,
        "device_name": "TestDevice",
        "instance_id": "00000000-0000-0000-0000-000000000000"
    }{"type":"session_ack","version":2}"#;
    let res2 = ControlMessage::deserialize(json_with_second_doc);
    assert!(res2.is_err(), "Should reject second concatenated JSON doc");
}

#[test]
fn test_duplicate_keys_in_json_rejected() {
    // Duplicate at top level
    let duplicate_top_level = br#"{
        "type": "session_init",
        "version": 2,
        "version": 2,
        "device_name": "TestDevice",
        "instance_id": "00000000-0000-0000-0000-000000000000"
    }"#;
    let res = ControlMessage::deserialize(duplicate_top_level);
    assert!(res.is_err(), "Should reject duplicate key 'version'");
    let err_str = format!("{:?}", res.unwrap_err());
    assert!(
        err_str.contains("Duplicate key"),
        "Error should cite duplicate key, got: {}",
        err_str
    );

    // Duplicate in nested ManifestEntry
    let duplicate_nested = br#"{
        "type": "batch_transfer_request",
        "version": 2,
        "transfer_id": "00000000-0000-0000-0000-000000000000",
        "total_files": 1,
        "total_bytes": 100,
        "files": [
            {
                "file_index": 0,
                "relpath": "doc.txt",
                "relpath": "other.txt",
                "size": 100
            }
        ]
    }"#;
    let res2 = ControlMessage::deserialize(duplicate_nested);
    assert!(
        res2.is_err(),
        "Should reject duplicate key 'relpath' in nested entry"
    );
    let err_str2 = format!("{:?}", res2.unwrap_err());
    assert!(
        err_str2.contains("Duplicate key"),
        "Error should cite duplicate key, got: {}",
        err_str2
    );
}
