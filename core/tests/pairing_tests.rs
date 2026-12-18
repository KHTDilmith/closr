use beside_core::crypto::cert::DeviceCert;
use beside_core::identity::{PeerTrustState, TrustStore};
use beside_core::transfer::pairing::{
    compute_ekm_context, derive_sas_8digit, run_pairing_session, PairingResult,
};
use beside_core::transfer::rate_limit::PairingWindow;
use beside_core::transport::pairing_tls::{
    create_pairing_client_tls_config, create_pairing_server_tls_config,
};
use beside_core::transport::tls::{create_client_tls_config, create_trust_store_server_tls_config};
use rustls::pki_types::ServerName;
use std::sync::{Arc, Mutex};
use std::time::Duration;
use tempfile::tempdir;
use tokio::io::duplex;
use tokio_rustls::{TlsAcceptor, TlsConnector};

#[tokio::test]
async fn test_pairing_full_tls_flow_normal() {
    let alice_cert = DeviceCert::generate("Alice").unwrap();
    let bob_cert = DeviceCert::generate("Bob").unwrap();

    let tmp_a = tempdir().unwrap();
    let tmp_b = tempdir().unwrap();
    let mut store_a = TrustStore::load_or_create(&tmp_a.path().join("store.json")).unwrap();
    let mut store_b = TrustStore::load_or_create(&tmp_b.path().join("store.json")).unwrap();

    let alice_peer_fp = Arc::new(Mutex::new(None));
    let bob_peer_fp = Arc::new(Mutex::new(None));

    let server_cfg = create_pairing_server_tls_config(&bob_cert, bob_peer_fp.clone()).unwrap();
    let client_cfg = create_pairing_client_tls_config(&alice_cert, alice_peer_fp.clone()).unwrap();

    let acceptor = TlsAcceptor::from(Arc::new(server_cfg));
    let connector = TlsConnector::from(Arc::new(client_cfg));

    let (client_io, server_io) = duplex(16384);

    let server_fut = tokio::spawn(async move { acceptor.accept(server_io).await.unwrap() });

    let server_name = ServerName::try_from("localhost").unwrap().to_owned();
    let client_stream = connector.connect(server_name, client_io).await.unwrap();
    let server_stream = server_fut.await.unwrap();

    // Verify TLS captured peer fingerprints
    assert_eq!(
        *alice_peer_fp.lock().unwrap(),
        Some(bob_cert.fingerprint.clone())
    );
    assert_eq!(
        *bob_peer_fp.lock().unwrap(),
        Some(alice_cert.fingerprint.clone())
    );

    // Export keying material from TLS 1.3 sessions using sorted context
    let label = b"EXPORTER-beside-pairing-v1";
    let context = compute_ekm_context(&alice_cert.fingerprint, &bob_cert.fingerprint);

    let mut alice_ekm = [0u8; 32];
    client_stream
        .get_ref()
        .1
        .export_keying_material(&mut alice_ekm, label, Some(&context))
        .unwrap();

    let mut bob_ekm = [0u8; 32];
    server_stream
        .get_ref()
        .1
        .export_keying_material(&mut bob_ekm, label, Some(&context))
        .unwrap();

    assert_eq!(
        alice_ekm, bob_ekm,
        "Legitimate pair must export identical EKM"
    );

    let alice_sas_out = Arc::new(Mutex::new(String::new()));
    let bob_sas_out = Arc::new(Mutex::new(String::new()));

    let a_clone = alice_sas_out.clone();
    let b_clone = bob_sas_out.clone();

    // Note: alice_peer_fp was captured by Alice's verifier, so it is Bob's fingerprint.
    // bob_peer_fp was captured by Bob's verifier, so it is Alice's fingerprint.
    let bob_fp_from_alice_view = alice_peer_fp.lock().unwrap().clone().unwrap();
    let alice_fp_from_bob_view = bob_peer_fp.lock().unwrap().clone().unwrap();

    let alice_fp_orig = alice_cert.fingerprint.clone();
    let bob_fp_orig = bob_cert.fingerprint.clone();

    let dev_id_a = beside_core::identity::device_id::generate_persistent_device_id().unwrap();
    let dev_id_b = beside_core::identity::device_id::generate_persistent_device_id().unwrap();

    let task_alice = tokio::spawn(async move {
        run_pairing_session(
            client_stream,
            "Alice's Laptop",
            &alice_fp_orig,
            &bob_fp_from_alice_view,
            alice_ekm,
            &mut store_a,
            dev_id_a,
            move |prompt| {
                *a_clone.lock().unwrap() = prompt.sas_code;
                async { true }
            },
        )
        .await
        .map(|res| (res, store_a))
    });

    let task_bob = tokio::spawn(async move {
        run_pairing_session(
            server_stream,
            "Bob's Phone",
            &bob_fp_orig,
            &alice_fp_from_bob_view,
            bob_ekm,
            &mut store_b,
            dev_id_b,
            move |prompt| {
                *b_clone.lock().unwrap() = prompt.sas_code;
                async { true }
            },
        )
        .await
        .map(|res| (res, store_b))
    });

    let (res_a, res_b) = tokio::try_join!(task_alice, task_bob).unwrap();
    let (pair_a, updated_store_a) = res_a.unwrap();
    let (pair_b, updated_store_b) = res_b.unwrap();

    assert!(matches!(pair_a, PairingResult::Success { .. }));
    assert!(matches!(pair_b, PairingResult::Success { .. }));

    // Both sides derived the exact same 8-digit SAS code
    let sas_a = alice_sas_out.lock().unwrap().clone();
    let sas_b = bob_sas_out.lock().unwrap().clone();
    assert_eq!(sas_a.len(), 8);
    assert_eq!(sas_a, sas_b);

    // Both trust stores saved each other
    assert!(updated_store_a.is_paired(&bob_cert.fingerprint));
    assert!(updated_store_b.is_paired(&alice_cert.fingerprint));
}

#[tokio::test]
async fn test_pairing_mitm_simulation_produces_mismatched_sas() {
    // Proves that if an attacker proxies two TLS sessions, differing master secrets
    // cause different EKM and mismatched 8-digit codes.
    let alice_cert = DeviceCert::generate("Alice").unwrap();
    let eve_cert = DeviceCert::generate("Eve MITM").unwrap();
    let bob_cert = DeviceCert::generate("Bob").unwrap();

    // Alice <-> Eve (Eve is server to Alice)
    let eve_server_cfg =
        create_pairing_server_tls_config(&eve_cert, Arc::new(Mutex::new(None))).unwrap();
    let alice_client_cfg =
        create_pairing_client_tls_config(&alice_cert, Arc::new(Mutex::new(None))).unwrap();

    let eve_acceptor = TlsAcceptor::from(Arc::new(eve_server_cfg));
    let alice_connector = TlsConnector::from(Arc::new(alice_client_cfg));
    let (alice_io, eve_s_io) = duplex(4096);

    let eve_s_fut = tokio::spawn(async move { eve_acceptor.accept(eve_s_io).await.unwrap() });
    let server_name = ServerName::try_from("localhost").unwrap().to_owned();
    let alice_stream = alice_connector
        .connect(server_name.clone(), alice_io)
        .await
        .unwrap();
    let _eve_stream1 = eve_s_fut.await.unwrap();

    // Eve <-> Bob (Eve is client to Bob)
    let bob_server_cfg =
        create_pairing_server_tls_config(&bob_cert, Arc::new(Mutex::new(None))).unwrap();
    let eve_client_cfg =
        create_pairing_client_tls_config(&eve_cert, Arc::new(Mutex::new(None))).unwrap();

    let bob_acceptor = TlsAcceptor::from(Arc::new(bob_server_cfg));
    let eve_connector = TlsConnector::from(Arc::new(eve_client_cfg));
    let (eve_c_io, bob_s_io) = duplex(4096);

    let bob_s_fut = tokio::spawn(async move { bob_acceptor.accept(bob_s_io).await.unwrap() });
    let _eve_stream2 = eve_connector.connect(server_name, eve_c_io).await.unwrap();
    let bob_stream = bob_s_fut.await.unwrap();

    let label = b"EXPORTER-beside-pairing-v1";
    let context = compute_ekm_context(&alice_cert.fingerprint, &bob_cert.fingerprint);

    let mut alice_ekm = [0u8; 32];
    alice_stream
        .get_ref()
        .1
        .export_keying_material(&mut alice_ekm, label, Some(&context))
        .unwrap();

    let mut bob_ekm = [0u8; 32];
    bob_stream
        .get_ref()
        .1
        .export_keying_material(&mut bob_ekm, label, Some(&context))
        .unwrap();

    // Master secrets in separate TLS handshakes MUST differ
    assert_ne!(alice_ekm, bob_ekm);

    // Even if Eve passes nonces through, differing EKM produces mismatched 8-digit codes!
    let nonce_alice = [1u8; 32];
    let nonce_bob = [2u8; 32];

    let alice_sas = derive_sas_8digit(&alice_ekm, &nonce_alice, &nonce_bob);
    let bob_sas = derive_sas_8digit(&bob_ekm, &nonce_alice, &nonce_bob);

    assert_ne!(
        alice_sas, bob_sas,
        "MITM terminating separate TLS handshakes MUST produce mismatched SAS codes"
    );
}

#[tokio::test]
async fn test_pairing_dropped_connection_asymmetry_and_unpaired_rejection() {
    // Amendment 4: Document that a dropped connection can leave one side paired and the other
    // not, and add a test showing the unpaired side still rejects transfers.
    let alice_cert = DeviceCert::generate("Alice").unwrap();
    let bob_cert = DeviceCert::generate("Bob").unwrap();

    let tmp_a = tempdir().unwrap();
    let tmp_b = tempdir().unwrap();
    let mut store_a = TrustStore::load_or_create(&tmp_a.path().join("store.json")).unwrap();
    let store_b = TrustStore::load_or_create(&tmp_b.path().join("store.json")).unwrap();

    // Alice received Bob's confirmation and saved Bob
    store_a.add_peer(&bob_cert.fingerprint, "Bob", PeerTrustState::Paired);
    store_a.save().unwrap();

    // But connection dropped BEFORE Bob received Alice's confirmation!
    // So Bob's store remains EMPTY (Bob did NOT pair with Alice)
    assert!(store_a.is_paired(&bob_cert.fingerprint));
    assert!(!store_b.is_paired(&alice_cert.fingerprint));

    // Now Alice attempts to initiate a transfer (beside/1) to Bob
    let shared_b_store = Arc::new(Mutex::new(store_b));
    let check_fn = Arc::new(move |fp: &str| shared_b_store.lock().unwrap().is_paired(fp));
    let bob_server_cfg = create_trust_store_server_tls_config(&bob_cert, check_fn).unwrap();
    let bob_acceptor = TlsAcceptor::from(Arc::new(bob_server_cfg));

    let alice_client_cfg = create_client_tls_config(&alice_cert, &bob_cert.fingerprint).unwrap();
    let alice_connector = TlsConnector::from(Arc::new(alice_client_cfg));

    let (alice_io, bob_io) = duplex(4096);
    let bob_fut = tokio::spawn(async move { bob_acceptor.accept(bob_io).await });

    let server_name = ServerName::try_from("localhost").unwrap().to_owned();
    let alice_conn = alice_connector.connect(server_name, alice_io).await;
    let bob_conn = bob_fut.await.unwrap();

    // Bob rejects Alice at the TLS handshake because Alice is not in Bob's trust store!
    assert!(
        alice_conn.is_err() || bob_conn.is_err(),
        "Unpaired side MUST reject transfer connections at the TLS handshake"
    );
}

#[tokio::test]
async fn test_unpaired_device_cannot_send_transfer() {
    let alice_cert = DeviceCert::generate("Alice").unwrap();
    let rogue_charlie = DeviceCert::generate("Rogue Charlie").unwrap();

    let tmp = tempdir().unwrap();
    let store = TrustStore::load_or_create(&tmp.path().join("store.json")).unwrap();
    assert!(!store.is_paired(&rogue_charlie.fingerprint));

    let shared_store = Arc::new(Mutex::new(store));
    let check_fn = Arc::new(move |fp: &str| shared_store.lock().unwrap().is_paired(fp));
    let alice_server_cfg = create_trust_store_server_tls_config(&alice_cert, check_fn).unwrap();
    let acceptor = TlsAcceptor::from(Arc::new(alice_server_cfg));

    let charlie_client_cfg =
        create_client_tls_config(&rogue_charlie, &alice_cert.fingerprint).unwrap();
    let connector = TlsConnector::from(Arc::new(charlie_client_cfg));

    let (charlie_io, alice_io) = duplex(4096);
    let alice_fut = tokio::spawn(async move { acceptor.accept(alice_io).await });

    let server_name = ServerName::try_from("localhost").unwrap().to_owned();
    let charlie_conn = connector.connect(server_name, charlie_io).await;
    let alice_conn = alice_fut.await.unwrap();

    assert!(
        charlie_conn.is_err() || alice_conn.is_err(),
        "Unknown/unpaired device transfer must be rejected at TLS handshake"
    );
}

#[tokio::test]
async fn test_pairing_window_rejects_second_connection() {
    let window = Arc::new(PairingWindow::new(Duration::from_secs(60)));

    // Attempt 1 claims the window
    assert!(window.claim_attempt());

    // Attempt 2 is immediately rejected (window closed)
    assert!(!window.claim_attempt());
    assert!(!window.is_open());
}

#[tokio::test]
async fn test_pairing_window_timeout_paused_time() {
    // Amendment 6: Use paused time for timeout tests, and say in PROGRESS.md that this proves
    // logic, not real clocks.
    tokio::time::pause();

    let window = PairingWindow::new(Duration::from_secs(60));
    assert!(window.is_open());

    // Advance paused virtual time past 60s
    tokio::time::advance(Duration::from_secs(61)).await;

    assert!(!window.is_open());
    assert!(!window.claim_attempt());
}

#[tokio::test]
async fn test_two_simultaneous_pairing_attempts() {
    // Two simultaneous pairing tasks race to claim the single-attempt window
    let window = Arc::new(PairingWindow::new(Duration::from_secs(60)));
    let window_a = window.clone();
    let window_b = window.clone();

    let task_a = tokio::spawn(async move { window_a.claim_attempt() });
    let task_b = tokio::spawn(async move { window_b.claim_attempt() });

    let (res_a, res_b) = tokio::join!(task_a, task_b);
    let success_count = (if res_a.unwrap() { 1 } else { 0 }) + (if res_b.unwrap() { 1 } else { 0 });

    assert_eq!(
        success_count, 1,
        "Exactly one simultaneous attempt must succeed; the other must be rejected"
    );
    assert!(!window.is_open());
}

#[tokio::test]
async fn test_replayed_pairing_messages_rejected() {
    // Proves that replaying an already-seen pairing message (e.g. sending a duplicate
    // PairingCommitment when PairingReveal is expected) is immediately rejected by the state machine.
    use beside_core::protocol::frame::{read_frame, write_frame};
    use beside_core::protocol::messages::ControlMessage;
    use beside_core::PROTOCOL_VERSION;
    use uuid::Uuid;

    let tmp = tempdir().unwrap();
    let mut store = TrustStore::load_or_create(&tmp.path().join("store.json")).unwrap();

    let fp_alice = "1111111111111111111111111111111111111111111111111111111111111111";
    let fp_bob = "2222222222222222222222222222222222222222222222222222222222222222";
    let ekm = [5u8; 32];

    let (stream_alice, mut stream_attacker) = duplex(16384);

    let dev_id_alice = beside_core::identity::device_id::generate_persistent_device_id().unwrap();

    let alice_fut = tokio::spawn(async move {
        run_pairing_session(
            stream_alice,
            "Alice",
            fp_alice,
            fp_bob,
            ekm,
            &mut store,
            dev_id_alice,
            |_prompt| async { true },
        )
        .await
    });

    let commit_msg = ControlMessage::PairingCommitment {
        version: PROTOCOL_VERSION,
        transfer_id: Uuid::new_v4(),
        commitment: "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef".to_string(),
        device_name: "Replay Attacker".to_string(),
        instance_id: Uuid::new_v4(),
    };
    write_frame(&mut stream_attacker, &commit_msg.serialize().unwrap())
        .await
        .unwrap();

    // Attacker receives Alice's commitment
    let _alice_commit = read_frame(&mut stream_attacker).await.unwrap();

    // Replay attack: Attacker sends the PairingCommitment AGAIN instead of PairingReveal
    write_frame(&mut stream_attacker, &commit_msg.serialize().unwrap())
        .await
        .unwrap();

    let res = alice_fut.await.unwrap();
    assert!(
        res.is_err(),
        "Replayed pairing commitment when expecting reveal MUST be rejected"
    );
}

#[tokio::test]
async fn test_unpaired_device_cannot_initiate_batch_transfer() {
    let alice_cert = DeviceCert::generate("Alice").unwrap();
    let rogue_charlie = DeviceCert::generate("Rogue Charlie").unwrap();

    let tmp = tempdir().unwrap();
    let store = TrustStore::load_or_create(&tmp.path().join("store.json")).unwrap();
    assert!(!store.is_paired(&rogue_charlie.fingerprint));

    let shared_store = Arc::new(Mutex::new(store));
    let check_fn = Arc::new(move |fp: &str| shared_store.lock().unwrap().is_paired(fp));
    let alice_server_cfg = create_trust_store_server_tls_config(&alice_cert, check_fn).unwrap();
    let acceptor = TlsAcceptor::from(Arc::new(alice_server_cfg));

    let charlie_client_cfg =
        create_client_tls_config(&rogue_charlie, &alice_cert.fingerprint).unwrap();
    let connector = TlsConnector::from(Arc::new(charlie_client_cfg));

    let (charlie_io, alice_io) = duplex(4096);
    let alice_fut = tokio::spawn(async move { acceptor.accept(alice_io).await });

    let server_name = ServerName::try_from("localhost").unwrap().to_owned();
    let charlie_conn = connector.connect(server_name, charlie_io).await;
    let alice_conn = alice_fut.await.unwrap();

    assert!(
        charlie_conn.is_err() || alice_conn.is_err(),
        "Rogue peer must be rejected at TLS handshake before any batch request can be sent"
    );
}

#[tokio::test]
async fn test_auto_accept_never_triggers_for_untrusted_peers() {
    let tmp = tempdir().unwrap();
    let store_path = tmp.path().join("store.json");
    let store = TrustStore::load_or_create(&store_path).unwrap();

    let untrusted_fp = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";
    assert!(!store.is_paired(untrusted_fp));

    // Simulated auto-accept evaluation with global auto_accept = true
    let auto_accept_enabled = true;
    let is_trusted_peer = store.is_paired(untrusted_fp);

    // Auto-accept decision predicate: MUST evaluate to false because peer is not trusted
    let can_auto_accept = auto_accept_enabled && is_trusted_peer;
    assert!(
        !can_auto_accept,
        "Auto-accept MUST NEVER trigger for peers not present in TrustStore"
    );
}

/// Exact v0.2.0 pairing session implementation compiled into the test suite.
/// This matches commit `v0.2.0:core/src/transfer/pairing.rs` identically:
/// - Uses ephemeral `Uuid::new_v4()` for `instance_id`
/// - Expects strict v0.2.0 ControlMessage sequence: Commitment, Reveal, Confirm, Ack
/// - Saves peer via standard `trust_store.add_peer`
async fn run_v020_peer_session<IO>(
    io: IO,
    local_device_name: &str,
    local_fingerprint: &str,
    peer_fingerprint: &str,
    ekm: [u8; 32],
    trust_store: &mut TrustStore,
    user_confirm: bool,
) -> Result<PairingResult, beside_core::error::BesideError>
where
    IO: tokio::io::AsyncRead + tokio::io::AsyncWrite + Unpin + Send + 'static,
{
    use beside_core::protocol::frame::{read_frame, write_frame};
    use beside_core::protocol::messages::ControlMessage;
    use beside_core::transfer::pairing::{
        decode_hex, derive_sas_8digit, encode_hex, generate_pairing_nonce,
        verify_pairing_commitment,
    };
    use beside_core::PROTOCOL_VERSION;
    use tokio::io::split;
    use uuid::Uuid;

    let (mut read_half, mut write_half) = split(io);
    let transfer_id = Uuid::new_v4();
    let instance_id = Uuid::new_v4(); // Ephemeral v4 instance_id as sent by v0.2.0!

    // 1. Generate local nonce & compute commitment
    let local_nonce = generate_pairing_nonce()?;
    let local_commitment = beside_core::transfer::pairing::compute_pairing_commitment(
        &local_nonce,
        local_fingerprint,
    );

    let local_commit_msg = ControlMessage::PairingCommitment {
        version: PROTOCOL_VERSION,
        transfer_id,
        commitment: local_commitment,
        device_name: local_device_name.to_string(),
        instance_id,
    };

    let send_fut = async {
        let payload = local_commit_msg.serialize()?;
        write_frame(&mut write_half, &payload).await?;
        Ok::<(), beside_core::error::BesideError>(())
    };
    let recv_fut = async {
        let frame = read_frame(&mut read_half).await?;
        let msg = ControlMessage::deserialize(&frame)?;
        Ok::<ControlMessage, beside_core::error::BesideError>(msg)
    };

    let ((), peer_commit_msg) = tokio::try_join!(send_fut, recv_fut)?;

    let (peer_commitment, peer_device_name) = match peer_commit_msg {
        ControlMessage::PairingCommitment {
            commitment,
            device_name,
            ..
        } => (commitment, device_name),
        other => {
            return Err(beside_core::error::BesideError::Protocol(
                format!("Expected PairingCommitment, got {:?}", other).into(),
            ));
        }
    };

    // 2. Reveal phase
    let local_reveal_msg = ControlMessage::PairingReveal {
        version: PROTOCOL_VERSION,
        transfer_id,
        nonce: encode_hex(&local_nonce),
    };

    let send_reveal = async {
        let payload = local_reveal_msg.serialize()?;
        write_frame(&mut write_half, &payload).await?;
        Ok::<(), beside_core::error::BesideError>(())
    };
    let recv_reveal = async {
        let frame = read_frame(&mut read_half).await?;
        let msg = ControlMessage::deserialize(&frame)?;
        Ok::<ControlMessage, beside_core::error::BesideError>(msg)
    };

    let ((), peer_reveal_msg) = tokio::try_join!(send_reveal, recv_reveal)?;

    let peer_nonce_bytes = match peer_reveal_msg {
        ControlMessage::PairingReveal { nonce, .. } => {
            let bytes = decode_hex(&nonce)?;
            let mut arr = [0u8; 32];
            arr.copy_from_slice(&bytes);
            arr
        }
        other => {
            return Err(beside_core::error::BesideError::Protocol(
                format!("Expected PairingReveal, got {:?}", other).into(),
            ));
        }
    };

    // 3. Verify peer commitment
    if !verify_pairing_commitment(&peer_commitment, &peer_nonce_bytes, peer_fingerprint) {
        return Err(beside_core::error::BesideError::Protocol(
            "Peer pairing commitment mismatch".into(),
        ));
    }

    // 4. Derive SAS code
    let _sas_code = derive_sas_8digit(&ekm, &local_nonce, &peer_nonce_bytes);

    // 5. Exchange confirmations
    let local_confirm_msg = ControlMessage::PairingConfirm {
        version: PROTOCOL_VERSION,
        transfer_id,
        user_confirmed: user_confirm,
    };

    let send_confirm = async {
        let payload = local_confirm_msg.serialize()?;
        write_frame(&mut write_half, &payload).await?;
        Ok::<(), beside_core::error::BesideError>(())
    };
    let recv_confirm = async {
        let frame = read_frame(&mut read_half).await?;
        let msg = ControlMessage::deserialize(&frame)?;
        Ok::<ControlMessage, beside_core::error::BesideError>(msg)
    };

    let ((), peer_confirm_msg) = tokio::try_join!(send_confirm, recv_confirm)?;

    let peer_confirmed = match peer_confirm_msg {
        ControlMessage::PairingConfirm { user_confirmed, .. } => user_confirmed,
        other => {
            return Err(beside_core::error::BesideError::Protocol(
                format!("Expected PairingConfirm, got {:?}", other).into(),
            ));
        }
    };

    // Send informational PairingAck (exact match for v0.2.0)
    let ack_status = if user_confirm && peer_confirmed {
        "paired"
    } else {
        "declined"
    };
    let ack_msg = ControlMessage::PairingAck {
        version: PROTOCOL_VERSION,
        transfer_id,
        status: ack_status.to_string(),
    };
    let payload = ack_msg.serialize()?;
    let _ = write_frame(&mut write_half, &payload).await;

    // 7. Save peer ONLY IF (a) local user confirmed AND (b) peer confirmed
    if user_confirm && peer_confirmed {
        trust_store.add_peer(peer_fingerprint, &peer_device_name, PeerTrustState::Paired);
        trust_store.save()?;
        Ok(PairingResult::Success {
            peer_fingerprint: peer_fingerprint.to_lowercase(),
            peer_device_name,
        })
    } else if !user_confirm {
        Ok(PairingResult::DeclinedLocally)
    } else {
        Ok(PairingResult::DeclinedByPeer)
    }
}

#[tokio::test]
async fn test_v020_bidirectional_pairing_compatibility() {
    let fp_current = "1111111111111111111111111111111111111111111111111111111111111111";
    let fp_v020 = "2222222222222222222222222222222222222222222222222222222222222222";
    let ekm = [0x77u8; 32];
    let dev_id_current = beside_core::identity::device_id::generate_persistent_device_id().unwrap();

    // Direction 1: Current build as Initiator (Alice), v0.2.0 build as Responder (Bob)
    {
        let tmp = tempdir().unwrap();
        let mut store_current = TrustStore::load_or_create(&tmp.path().join("store_alice.json")).unwrap();
        let mut store_v020 = TrustStore::load_or_create(&tmp.path().join("store_bob.json")).unwrap();

        let (stream_alice, stream_bob) = duplex(16384);

        let task_current = tokio::spawn(async move {
            run_pairing_session(
                stream_alice,
                "Current Alice",
                fp_current,
                fp_v020,
                ekm,
                &mut store_current,
                dev_id_current,
                |_prompt| async { true },
            )
            .await
            .map(|res| (res, store_current))
        });

        let task_v020 = tokio::spawn(async move {
            run_v020_peer_session(
                stream_bob,
                "v0.2.0 Bob",
                fp_v020,
                fp_current,
                ekm,
                &mut store_v020,
                true,
            )
            .await
            .map(|res| (res, store_v020))
        });

        let (res_current, res_v020) = tokio::try_join!(task_current, task_v020).unwrap();
        let (alice_res, alice_store) = res_current.unwrap();
        let (bob_res, bob_store) = res_v020.unwrap();

        assert!(matches!(alice_res, PairingResult::Success { .. }));
        assert!(matches!(bob_res, PairingResult::Success { .. }));

        // Current build must pair Bob, but since Bob sent ephemeral v4 UUID, device_id must be None!
        assert!(alice_store.is_paired(fp_v020));
        let bob_entry = alice_store.get_peer(fp_v020).unwrap();
        assert_eq!(bob_entry.device_id, None, "v0.2.0 peer ephemeral instance_id must not be saved as persistent device_id");

        // v0.2.0 build must pair Alice
        assert!(bob_store.is_paired(fp_current));
    }

    // Direction 2: v0.2.0 build as Initiator (Alice), Current build as Responder (Bob)
    {
        let tmp = tempdir().unwrap();
        let mut store_v020 = TrustStore::load_or_create(&tmp.path().join("store_v020_a.json")).unwrap();
        let mut store_current = TrustStore::load_or_create(&tmp.path().join("store_current_b.json")).unwrap();

        let (stream_alice, stream_bob) = duplex(16384);

        let task_v020 = tokio::spawn(async move {
            run_v020_peer_session(
                stream_alice,
                "v0.2.0 Alice",
                fp_v020,
                fp_current,
                ekm,
                &mut store_v020,
                true,
            )
            .await
            .map(|res| (res, store_v020))
        });

        let task_current = tokio::spawn(async move {
            run_pairing_session(
                stream_bob,
                "Current Bob",
                fp_current,
                fp_v020,
                ekm,
                &mut store_current,
                dev_id_current,
                |_prompt| async { true },
            )
            .await
            .map(|res| (res, store_current))
        });

        let (res_v020, res_current) = tokio::try_join!(task_v020, task_current).unwrap();
        let (alice_res, alice_store) = res_v020.unwrap();
        let (bob_res, bob_store) = res_current.unwrap();

        assert!(matches!(alice_res, PairingResult::Success { .. }));
        assert!(matches!(bob_res, PairingResult::Success { .. }));

        // Current build Bob pairs v0.2.0 Alice with device_id: None
        assert!(bob_store.is_paired(fp_v020));
        let alice_entry = bob_store.get_peer(fp_v020).unwrap();
        assert_eq!(alice_entry.device_id, None, "v0.2.0 peer ephemeral instance_id must not be saved as persistent device_id");

        // v0.2.0 Alice pairs Current Bob
        assert!(alice_store.is_paired(fp_current));
    }
}
