use beside_core::crypto::cert::DeviceCert;
use beside_core::identity::{load_or_generate_device_identity, PeerTrustState, TrustStore};
use beside_core::transport::tls::{create_client_tls_config, create_trust_store_server_tls_config};
use rustls::pki_types::ServerName;
use std::sync::{Arc, Mutex};
use tempfile::tempdir;
use tokio::io::duplex;
use tokio_rustls::{TlsAcceptor, TlsConnector};

#[tokio::test]
async fn test_trust_store_revocation_without_listener_restart() {
    // Proves that revoking a peer in the trust store immediately causes the next
    // transfer connection to be rejected by the server WITHOUT restarting the listener!
    let tmp = tempdir().unwrap();
    let store_path = tmp.path().join("trust_store.json");

    let server_cert = DeviceCert::generate("Server").unwrap();
    let client_cert = DeviceCert::generate("Client").unwrap();

    let shared_store = Arc::new(Mutex::new(TrustStore::load_or_create(&store_path).unwrap()));

    // Initially, peer is paired in the trust store
    shared_store.lock().unwrap().add_peer(
        &client_cert.fingerprint,
        "Client",
        PeerTrustState::Paired,
    );
    shared_store.lock().unwrap().save().unwrap();

    // The listener creates a server TLS config with TrustStoreClientCertVerifier checking the store live
    let check_store = shared_store.clone();
    let check_fn = Arc::new(move |fp: &str| check_store.lock().unwrap().is_paired(fp));
    let server_cfg = create_trust_store_server_tls_config(&server_cert, check_fn).unwrap();
    let acceptor = TlsAcceptor::from(Arc::new(server_cfg));

    // Connection 1: Client connects while paired -> Handshake succeeds
    let client_cfg1 = create_client_tls_config(&client_cert, &server_cert.fingerprint).unwrap();
    let connector1 = TlsConnector::from(Arc::new(client_cfg1));
    let (c1_io, s1_io) = duplex(4096);

    let acceptor_clone1 = acceptor.clone();
    let server_fut1 = tokio::spawn(async move { acceptor_clone1.accept(s1_io).await });
    let server_name = ServerName::try_from("localhost").unwrap().to_owned();
    let client_conn1 = connector1.connect(server_name.clone(), c1_io).await;
    let server_conn1 = server_fut1.await.unwrap();

    assert!(
        client_conn1.is_ok(),
        "Initial handshake while paired must succeed"
    );
    assert!(server_conn1.is_ok());

    // LIVE REVOCATION: Alice revokes Bob while the server listener is STILL RUNNING!
    shared_store
        .lock()
        .unwrap()
        .revoke(&client_cert.fingerprint);
    shared_store.lock().unwrap().save().unwrap();

    // Connection 2: Bob attempts another connection with the SAME running listener -> Handshake FAILS!
    let client_cfg2 = create_client_tls_config(&client_cert, &server_cert.fingerprint).unwrap();
    let connector2 = TlsConnector::from(Arc::new(client_cfg2));
    let (c2_io, s2_io) = duplex(4096);

    let acceptor_clone2 = acceptor.clone();
    let server_fut2 = tokio::spawn(async move { acceptor_clone2.accept(s2_io).await });
    let mut client_conn2 = connector2.connect(server_name, c2_io).await;
    let _server_conn2 = server_fut2.await.unwrap();

    let client_err = match client_conn2 {
        Err(e) => Some(e),
        Ok(ref mut stream) => {
            use tokio::io::{AsyncReadExt, AsyncWriteExt};
            let _ = stream.write_all(b"PING").await;
            let mut buf = [0u8; 10];
            stream.read(&mut buf).await.err()
        }
    };

    println!("Client error: {:?}", client_err);
    assert!(client_err.is_some(), "Client must observe handshake/read failure upon revocation");
    let io_err = client_err.unwrap();
    assert!(
        beside_core::transport::is_rustls_trust_rejection_io(&io_err),
        "Client error must be recognized as a typed rustls trust rejection"
    );
    let beside_err = beside_core::error::BesideError::Io(io_err);
    assert!(
        beside_err.is_trust_rejection(),
        "BesideError must classify the alert as trust rejection"
    );
}

#[tokio::test]
async fn test_tls13_rejection_timing_and_typed_alert() {
    let tmp_server = tempdir().unwrap();
    let tmp_client = tempdir().unwrap();
    let server_cert = load_or_generate_device_identity(tmp_server.path(), "Receiver").unwrap();
    let client_cert = load_or_generate_device_identity(tmp_client.path(), "Sender").unwrap();

    // Receiver's check_fn rejects all peers (unpaired or revoked)
    let check_fn = Arc::new(|_fp: &str| false);
    let server_cfg = create_trust_store_server_tls_config(&server_cert, check_fn).unwrap();
    let acceptor = TlsAcceptor::from(Arc::new(server_cfg));

    let client_cfg = create_client_tls_config(&client_cert, &server_cert.fingerprint).unwrap();
    let connector = TlsConnector::from(Arc::new(client_cfg));
    let (client_io, server_io) = duplex(4096);

    let server_fut = tokio::spawn(async move {
        // Accept may return Err or Ok depending on flight processing
        if let Ok(mut stream) = acceptor.accept(server_io).await {
            use tokio::io::AsyncReadExt;
            let mut buf = [0u8; 32];
            let _ = stream.read(&mut buf).await;
        }
    });

    let server_name = ServerName::try_from("localhost").unwrap().to_owned();
    let mut client_res = connector.connect(server_name, client_io).await;

    let observed_io_err = match client_res {
        Err(e) => e,
        Ok(ref mut stream) => {
            use tokio::io::{AsyncReadExt, AsyncWriteExt};
            let _ = stream.write_all(b"PING").await;
            let mut buf = [0u8; 16];
            stream.read(&mut buf).await.expect_err("First read/write must fail with peer's fatal TLS alert")
        }
    };

    let _ = server_fut.await;

    // Verify it is a typed Rustls Error matching AlertReceived(AccessDenied)
    let rustls_err = observed_io_err
        .get_ref()
        .and_then(|e| e.downcast_ref::<rustls::Error>())
        .expect("Underlying error must be downcastable to typed rustls::Error");

    match rustls_err {
        rustls::Error::AlertReceived(desc) => {
            assert_eq!(
                *desc,
                rustls::AlertDescription::AccessDenied,
                "Receiver MUST emit fatal alert AccessDenied upon trust rejection"
            );
        }
        other => panic!("Expected AlertReceived(AccessDenied), got: {:?}", other),
    }

    assert!(
        beside_core::transport::is_rustls_trust_rejection_io(&observed_io_err),
        "is_rustls_trust_rejection_io must return true"
    );
}

#[test]
fn test_trust_store_corruption_fails_closed_and_creates_backup() {
    let tmp = tempdir().unwrap();
    let path = tmp.path().join("trust_store.json");

    // Write corrupted JSON
    std::fs::write(&path, b"{\"version\": 1, \"peers\": { CORRUPTED_DATA").unwrap();

    // Load store: must fail closed and start with empty peers
    let store = TrustStore::load_or_create(&path).unwrap();
    assert_eq!(store.list_peers().len(), 0);

    // Verify .corrupt file exists
    let entries: Vec<_> = std::fs::read_dir(tmp.path())
        .unwrap()
        .filter_map(|e| e.ok())
        .filter(|e| e.file_name().to_string_lossy().contains("corrupt"))
        .collect();

    assert_eq!(
        entries.len(),
        1,
        "Must produce a .corrupt.<timestamp> backup file"
    );
}

#[test]
#[cfg(windows)]
fn test_windows_dpapi_private_key_persistence() {
    let tmp = tempdir().unwrap();

    // Generate and persist
    let cert1 = load_or_generate_device_identity(tmp.path(), "Windows Device").unwrap();
    assert!(tmp.path().join("device_cert.der").exists());
    assert!(tmp.path().join("device_key.enc").exists());

    // Ensure device_key.enc is NOT plaintext key_der
    let encrypted_on_disk = std::fs::read(tmp.path().join("device_key.enc")).unwrap();
    assert_ne!(
        encrypted_on_disk, cert1.key_der,
        "Private key on disk MUST be encrypted via DPAPI, not plaintext"
    );

    // Reload from disk and unprotect
    let cert2 = load_or_generate_device_identity(tmp.path(), "Windows Device").unwrap();
    assert_eq!(cert1.fingerprint, cert2.fingerprint);
    assert_eq!(cert1.key_der, cert2.key_der);
}

#[tokio::test]
async fn test_live_verifier_rejection_and_acceptance_after_pin_replace() {
    // Proves that when a peer pin is replaced (or revoked) in the trust store,
    // the running TLS listener immediately rejects the old pin and accepts the new pin
    // WITHOUT requiring any listener restart!
    let tmp = tempdir().unwrap();
    let store_path = tmp.path().join("trust_store.json");

    let server_cert = DeviceCert::generate("Server").unwrap();
    let client_old_cert = DeviceCert::generate("Client Old Key").unwrap();
    let client_new_cert = DeviceCert::generate("Client New Key").unwrap();

    let shared_store = Arc::new(Mutex::new(TrustStore::load_or_create(&store_path).unwrap()));

    // Initially, Client Old is paired
    shared_store.lock().unwrap().add_peer(
        &client_old_cert.fingerprint,
        "Client Device",
        PeerTrustState::Paired,
    );
    shared_store.lock().unwrap().save().unwrap();

    // The listener creates a server TLS config with check_fn checking the store live
    let check_store = shared_store.clone();
    let check_fn = Arc::new(move |fp: &str| check_store.lock().unwrap().is_paired(fp));
    let server_cfg = create_trust_store_server_tls_config(&server_cert, check_fn).unwrap();
    let acceptor = TlsAcceptor::from(Arc::new(server_cfg));

    // Phase 1: Client Old connects -> Handshake succeeds
    {
        let client_cfg = create_client_tls_config(&client_old_cert, &server_cert.fingerprint).unwrap();
        let connector = TlsConnector::from(Arc::new(client_cfg));
        let (c_io, s_io) = duplex(4096);
        let acceptor_clone = acceptor.clone();
        let server_fut = tokio::spawn(async move { acceptor_clone.accept(s_io).await });
        let server_name = ServerName::try_from("localhost").unwrap().to_owned();
        let client_conn = connector.connect(server_name, c_io).await;
        let server_conn = server_fut.await.unwrap();
        assert!(client_conn.is_ok(), "Client Old must be accepted while paired");
        assert!(server_conn.is_ok());
    }

    // Phase 2: Client New connects before replacement -> Handshake FAILS
    {
        let client_cfg = create_client_tls_config(&client_new_cert, &server_cert.fingerprint).unwrap();
        let connector = TlsConnector::from(Arc::new(client_cfg));
        let (c_io, s_io) = duplex(4096);
        let acceptor_clone = acceptor.clone();
        let server_fut = tokio::spawn(async move {
            if let Ok(mut stream) = acceptor_clone.accept(s_io).await {
                use tokio::io::AsyncReadExt;
                let mut buf = [0u8; 16];
                let _ = stream.read(&mut buf).await;
            }
        });
        let server_name = ServerName::try_from("localhost").unwrap().to_owned();
        let mut client_conn = connector.connect(server_name, c_io).await;
        let _ = server_fut.await;
        let client_err = match client_conn {
            Err(e) => Some(e),
            Ok(ref mut s) => {
                use tokio::io::{AsyncReadExt, AsyncWriteExt};
                let _ = s.write_all(b"PING").await;
                let mut buf = [0u8; 16];
                s.read(&mut buf).await.err()
            }
        };
        assert!(client_err.is_some(), "Client New must be rejected before replacement");
    }

    // Phase 3: LIVE PIN REPLACEMENT on the running server
    shared_store.lock().unwrap().replace_peer_pin(
        &client_old_cert.fingerprint,
        &client_new_cert.fingerprint,
        "Client Device (Replaced)",
        PeerTrustState::Paired,
        None,
    ).unwrap();

    // Phase 4: Client Old connects after replacement -> Handshake FAILS!
    {
        let client_cfg = create_client_tls_config(&client_old_cert, &server_cert.fingerprint).unwrap();
        let connector = TlsConnector::from(Arc::new(client_cfg));
        let (c_io, s_io) = duplex(4096);
        let acceptor_clone = acceptor.clone();
        let server_fut = tokio::spawn(async move {
            if let Ok(mut stream) = acceptor_clone.accept(s_io).await {
                use tokio::io::AsyncReadExt;
                let mut buf = [0u8; 16];
                let _ = stream.read(&mut buf).await;
            }
        });
        let server_name = ServerName::try_from("localhost").unwrap().to_owned();
        let mut client_conn = connector.connect(server_name, c_io).await;
        let _ = server_fut.await;
        let client_err = match client_conn {
            Err(e) => Some(e),
            Ok(ref mut s) => {
                use tokio::io::{AsyncReadExt, AsyncWriteExt};
                let _ = s.write_all(b"PING").await;
                let mut buf = [0u8; 16];
                s.read(&mut buf).await.err()
            }
        };
        assert!(client_err.is_some(), "Client Old must be rejected immediately after pin replacement");
    }

    // Phase 5: Client New connects after replacement -> Handshake SUCCEEDS!
    {
        let client_cfg = create_client_tls_config(&client_new_cert, &server_cert.fingerprint).unwrap();
        let connector = TlsConnector::from(Arc::new(client_cfg));
        let (c_io, s_io) = duplex(4096);
        let acceptor_clone = acceptor.clone();
        let server_fut = tokio::spawn(async move { acceptor_clone.accept(s_io).await });
        let server_name = ServerName::try_from("localhost").unwrap().to_owned();
        let client_conn = connector.connect(server_name, c_io).await;
        let server_conn = server_fut.await.unwrap();
        assert!(client_conn.is_ok(), "Client New must be accepted immediately after pin replacement");
        assert!(server_conn.is_ok());
    }
}
