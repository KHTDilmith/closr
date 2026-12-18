use beside_core::error::{BesideError, FileError, PathSanitizeError, ProtocolError};
use beside_core::protocol::frame::{read_frame, write_frame};
use beside_core::protocol::messages::{ControlMessage, TransferDecision};
use beside_core::transfer::receiver::receive_batch;
use std::fs;
use std::path::Path;
use tempfile::tempdir;
use tokio::io::duplex;

fn load_fixture(name: &str) -> Vec<u8> {
    let manifest_dir = Path::new(env!("CARGO_MANIFEST_DIR"));
    let fixture_path = manifest_dir
        .join("tests")
        .join("fixtures")
        .join("adversarial")
        .join(name);
    fs::read(&fixture_path)
        .unwrap_or_else(|e| panic!("Failed to read fixture {:?}: {}", fixture_path, e))
}

#[tokio::test]
async fn test_fixture_manifest_traversal_rejected() {
    let payload = load_fixture("manifest_traversal.json");
    let (mut client, mut server) = duplex(65536);
    let temp = tempdir().expect("tempdir");
    let dest_dir = temp.path().to_path_buf();

    let server_task = tokio::spawn(async move {
        receive_batch(
            &mut server,
            &dest_dir,
            10 * 1024 * 1024 * 1024,
            |_id, _count, _bytes, _manifest| TransferDecision::Accept,
            None,
        )
        .await
    });

    write_frame(&mut client, &payload)
        .await
        .expect("write_frame");

    // Receiver should send TransferResponse declining before reading any further
    let resp_bytes = read_frame(&mut client).await.expect("read_frame resp");
    let resp = ControlMessage::deserialize(&resp_bytes).expect("deserialize resp");
    match resp {
        ControlMessage::TransferResponse { decision, .. } => {
            assert_eq!(decision, TransferDecision::Decline);
        }
        other => panic!("Expected TransferResponse, got {:?}", other),
    }

    let server_res = server_task.await.expect("server join");
    match server_res {
        Err(BesideError::File(FileError::Path(PathSanitizeError::Traversal(_)))) => {}
        other => panic!("Expected PathSanitizeError::Traversal, got {:?}", other),
    }

    // Verify 0 files created
    let entries: Vec<_> = fs::read_dir(temp.path()).expect("read_dir").collect();
    assert_eq!(
        entries.len(),
        0,
        "Files were written to disk on traversal attempt"
    );
}

#[tokio::test]
async fn test_fixture_manifest_reserved_name_rejected() {
    let payload = load_fixture("manifest_reserved_name.json");
    let (mut client, mut server) = duplex(65536);
    let temp = tempdir().expect("tempdir");
    let dest_dir = temp.path().to_path_buf();

    let server_task = tokio::spawn(async move {
        receive_batch(
            &mut server,
            &dest_dir,
            10 * 1024 * 1024 * 1024,
            |_id, _count, _bytes, _manifest| TransferDecision::Accept,
            None,
        )
        .await
    });

    write_frame(&mut client, &payload)
        .await
        .expect("write_frame");

    let resp_bytes = read_frame(&mut client).await.expect("read_frame resp");
    let resp = ControlMessage::deserialize(&resp_bytes).expect("deserialize resp");
    match resp {
        ControlMessage::TransferResponse { decision, .. } => {
            assert_eq!(decision, TransferDecision::Decline);
        }
        other => panic!("Expected TransferResponse, got {:?}", other),
    }

    let server_res = server_task.await.expect("server join");
    match server_res {
        Err(BesideError::File(FileError::Path(PathSanitizeError::WindowsReservedName(_)))) => {}
        other => panic!(
            "Expected PathSanitizeError::WindowsReservedName, got {:?}",
            other
        ),
    }

    let entries: Vec<_> = fs::read_dir(temp.path()).expect("read_dir").collect();
    assert_eq!(
        entries.len(),
        0,
        "Files were written to disk on reserved name attempt"
    );
}

#[tokio::test]
async fn test_fixture_manifest_bidi_spoof_rejected() {
    let payload = load_fixture("manifest_bidi_spoof.json");
    let (mut client, mut server) = duplex(65536);
    let temp = tempdir().expect("tempdir");
    let dest_dir = temp.path().to_path_buf();

    let server_task = tokio::spawn(async move {
        receive_batch(
            &mut server,
            &dest_dir,
            10 * 1024 * 1024 * 1024,
            |_id, _count, _bytes, _manifest| TransferDecision::Accept,
            None,
        )
        .await
    });

    write_frame(&mut client, &payload)
        .await
        .expect("write_frame");

    let resp_bytes = read_frame(&mut client).await.expect("read_frame resp");
    let resp = ControlMessage::deserialize(&resp_bytes).expect("deserialize resp");
    match resp {
        ControlMessage::TransferResponse { decision, .. } => {
            assert_eq!(decision, TransferDecision::Decline);
        }
        other => panic!("Expected TransferResponse, got {:?}", other),
    }

    let server_res = server_task.await.expect("server join");
    match server_res {
        Err(BesideError::File(FileError::Path(PathSanitizeError::BidiControlCharacter(_)))) => {}
        other => panic!(
            "Expected PathSanitizeError::BidiControlCharacter, got {:?}",
            other
        ),
    }

    let entries: Vec<_> = fs::read_dir(temp.path()).expect("read_dir").collect();
    assert_eq!(
        entries.len(),
        0,
        "Files were written to disk on BiDi spoof attempt"
    );
}

#[tokio::test]
async fn test_fixture_manifest_unknown_fields_rejected() {
    let payload = load_fixture("manifest_unknown_fields.json");
    let (mut client, mut server) = duplex(65536);
    let temp = tempdir().expect("tempdir");
    let dest_dir = temp.path().to_path_buf();

    let server_task = tokio::spawn(async move {
        receive_batch(
            &mut server,
            &dest_dir,
            10 * 1024 * 1024 * 1024,
            |_id, _count, _bytes, _manifest| TransferDecision::Accept,
            None,
        )
        .await
    });

    write_frame(&mut client, &payload)
        .await
        .expect("write_frame");

    let server_res = server_task.await.expect("server join");
    match server_res {
        Err(BesideError::Protocol(ProtocolError::Json(_))) => {}
        other => panic!(
            "Expected ProtocolError::Json due to unknown field, got {:?}",
            other
        ),
    }

    let entries: Vec<_> = fs::read_dir(temp.path()).expect("read_dir").collect();
    assert_eq!(
        entries.len(),
        0,
        "Files were written to disk on unknown field attempt"
    );
}

#[tokio::test]
async fn test_fixture_manifest_oversized_entry_rejected() {
    let payload = load_fixture("manifest_oversized_entry.json");
    let (mut client, mut server) = duplex(65536);
    let temp = tempdir().expect("tempdir");
    let dest_dir = temp.path().to_path_buf();

    let server_task = tokio::spawn(async move {
        receive_batch(
            &mut server,
            &dest_dir,
            100 * 1024 * 1024 * 1024, // 100 GB available, but 100 TB requested
            |_id, _count, _bytes, _manifest| TransferDecision::Accept,
            None,
        )
        .await
    });

    write_frame(&mut client, &payload)
        .await
        .expect("write_frame");

    let resp_bytes = read_frame(&mut client).await.expect("read_frame resp");
    let resp = ControlMessage::deserialize(&resp_bytes).expect("deserialize resp");
    match resp {
        ControlMessage::TransferResponse { decision, .. } => {
            assert_eq!(decision, TransferDecision::InsufficientStorage);
        }
        other => panic!(
            "Expected TransferResponse::InsufficientStorage, got {:?}",
            other
        ),
    }

    let server_res = server_task.await.expect("server join");
    match server_res {
        Err(BesideError::File(FileError::InsufficientStorage { .. })) => {}
        other => panic!("Expected FileError::InsufficientStorage, got {:?}", other),
    }

    let entries: Vec<_> = fs::read_dir(temp.path()).expect("read_dir").collect();
    assert_eq!(
        entries.len(),
        0,
        "Files were written to disk on oversized entry attempt"
    );
}
