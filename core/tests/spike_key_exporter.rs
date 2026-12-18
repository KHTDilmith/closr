use beside_core::crypto::cert::DeviceCert;
use beside_core::transport::tls::{create_client_tls_config, create_server_tls_config};
use rustls::pki_types::ServerName;
use std::sync::Arc;
use tokio::io::duplex;
use tokio_rustls::{TlsAcceptor, TlsConnector};

#[tokio::test]
async fn test_spike_rustls_export_keying_material() {
    let alice_cert = DeviceCert::generate("Alice").unwrap();
    let bob_cert = DeviceCert::generate("Bob").unwrap();

    let server_cfg = create_server_tls_config(&bob_cert, &alice_cert.fingerprint).unwrap();
    let client_cfg = create_client_tls_config(&alice_cert, &bob_cert.fingerprint).unwrap();

    let acceptor = TlsAcceptor::from(Arc::new(server_cfg));
    let connector = TlsConnector::from(Arc::new(client_cfg));

    let (client_io, server_io) = duplex(16384);

    let server_fut = tokio::spawn(async move { acceptor.accept(server_io).await.unwrap() });

    let server_name = ServerName::try_from("localhost").unwrap().to_owned();
    let client_stream = connector.connect(server_name, client_io).await.unwrap();
    let server_stream = server_fut.await.unwrap();

    let label = b"EXPORTER-beside-pairing-v1";
    let context = b"context-alice-bob";

    let mut alice_ekm = [0u8; 32];
    let res_alice =
        client_stream
            .get_ref()
            .1
            .export_keying_material(&mut alice_ekm, label, Some(context));
    assert!(
        res_alice.is_ok(),
        "Client export_keying_material should succeed"
    );

    let mut bob_ekm = [0u8; 32];
    let res_bob =
        server_stream
            .get_ref()
            .1
            .export_keying_material(&mut bob_ekm, label, Some(context));
    assert!(
        res_bob.is_ok(),
        "Server export_keying_material should succeed"
    );

    // Both sides must derive identical exported keying material
    assert_ne!(alice_ekm, [0u8; 32]);
    assert_eq!(
        alice_ekm, bob_ekm,
        "Legitimate endpoints MUST produce identical exported keying material"
    );
}

#[tokio::test]
async fn test_spike_mitm_produces_different_keying_material() {
    let alice_cert = DeviceCert::generate("Alice").unwrap();
    let eve_cert = DeviceCert::generate("Eve MITM").unwrap();
    let bob_cert = DeviceCert::generate("Bob").unwrap();

    // Session 1: Alice <-> Eve (Eve acts as server to Alice)
    let eve_server_cfg = create_server_tls_config(&eve_cert, &alice_cert.fingerprint).unwrap();
    let alice_client_cfg = create_client_tls_config(&alice_cert, &eve_cert.fingerprint).unwrap();

    let eve_acceptor = TlsAcceptor::from(Arc::new(eve_server_cfg));
    let alice_connector = TlsConnector::from(Arc::new(alice_client_cfg));
    let (alice_io, eve_server_io) = duplex(16384);

    let eve_server_fut =
        tokio::spawn(async move { eve_acceptor.accept(eve_server_io).await.unwrap() });
    let server_name = ServerName::try_from("localhost").unwrap().to_owned();
    let alice_stream = alice_connector
        .connect(server_name.clone(), alice_io)
        .await
        .unwrap();
    let _eve_stream1 = eve_server_fut.await.unwrap();

    // Session 2: Eve <-> Bob (Eve acts as client to Bob)
    let bob_server_cfg = create_server_tls_config(&bob_cert, &eve_cert.fingerprint).unwrap();
    let eve_client_cfg = create_client_tls_config(&eve_cert, &bob_cert.fingerprint).unwrap();

    let bob_acceptor = TlsAcceptor::from(Arc::new(bob_server_cfg));
    let eve_connector = TlsConnector::from(Arc::new(eve_client_cfg));
    let (eve_client_io, bob_server_io) = duplex(16384);

    let bob_server_fut =
        tokio::spawn(async move { bob_acceptor.accept(bob_server_io).await.unwrap() });
    let _eve_stream2 = eve_connector
        .connect(server_name, eve_client_io)
        .await
        .unwrap();
    let bob_stream = bob_server_fut.await.unwrap();

    // Export keying material from Alice's session and Bob's session
    let label = b"EXPORTER-beside-pairing-v1";
    let context = b"context-alice-bob";

    let mut alice_ekm = [0u8; 32];
    alice_stream
        .get_ref()
        .1
        .export_keying_material(&mut alice_ekm, label, Some(context))
        .unwrap();

    let mut bob_ekm = [0u8; 32];
    bob_stream
        .get_ref()
        .1
        .export_keying_material(&mut bob_ekm, label, Some(context))
        .unwrap();

    // In a MITM attack terminating two TLS sessions, EKM MUST differ!
    assert_ne!(
        alice_ekm, bob_ekm,
        "MITM sessions MUST produce different exported keying material!"
    );

    // Derived 8-digit SAS codes also mismatch
    let alice_code = u32::from_be_bytes(alice_ekm[0..4].try_into().unwrap()) % 100_000_000;
    let bob_code = u32::from_be_bytes(bob_ekm[0..4].try_into().unwrap()) % 100_000_000;
    assert_ne!(
        alice_code, bob_code,
        "Derived 8-digit codes MUST mismatch under MITM (Alice: {:08}, Bob: {:08})",
        alice_code, bob_code
    );
}
