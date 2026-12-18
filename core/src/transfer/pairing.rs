use crate::error::BesideError;
use crate::identity::device_id::is_persistent_device_id;
use crate::identity::trust_store::lock_trust_store;
use crate::identity::{PeerTrustState, TrustStore};
use crate::protocol::frame::{read_frame, write_frame};
use crate::protocol::messages::ControlMessage;
use crate::PROTOCOL_VERSION;
use ring::rand::{SecureRandom, SystemRandom};
use sha2::{Digest, Sha256};
use std::fmt::Write as _;
use tokio::io::{split, AsyncRead, AsyncWrite};
use uuid::Uuid;

async fn send_msg<W: AsyncWrite + Unpin>(
    writer: &mut W,
    msg: &ControlMessage,
) -> Result<(), BesideError> {
    let payload = msg.serialize()?;
    write_frame(writer, &payload).await?;
    Ok(())
}

async fn recv_msg<R: AsyncRead + Unpin>(reader: &mut R) -> Result<ControlMessage, BesideError> {
    let frame = read_frame(reader).await?;
    let msg = ControlMessage::deserialize(&frame)?;
    Ok(msg)
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum PairingResult {
    Success {
        peer_fingerprint: String,
        peer_device_name: String,
    },
    DeclinedLocally,
    DeclinedByPeer,
    Cancelled,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PairingPrompt {
    pub peer_device_name: String,
    pub sas_code: String,
    pub replace_target_fingerprint: Option<String>,
}

/// Generates 32 cryptographically secure random bytes for the pairing nonce.
pub fn generate_pairing_nonce() -> Result<[u8; 32], BesideError> {
    let rng = SystemRandom::new();
    let mut nonce = [0u8; 32];
    rng.fill(&mut nonce)
        .map_err(|_| BesideError::Transfer("Failed to generate secure random nonce".into()))?;
    Ok(nonce)
}

/// Encodes raw bytes to lowercase hexadecimal string.
pub fn encode_hex(bytes: &[u8]) -> String {
    let mut s = String::with_capacity(bytes.len() * 2);
    for b in bytes {
        let _ = write!(&mut s, "{:02x}", b);
    }
    s
}

/// Decodes lowercase hexadecimal string to raw bytes.
pub fn decode_hex(hex: &str) -> Result<Vec<u8>, BesideError> {
    if !hex.len().is_multiple_of(2) {
        return Err(BesideError::Protocol("Hex string has odd length".into()));
    }
    let mut bytes = Vec::with_capacity(hex.len() / 2);
    for i in (0..hex.len()).step_by(2) {
        let byte = u8::from_str_radix(&hex[i..i + 2], 16)
            .map_err(|_| BesideError::Protocol("Invalid hex character".into()))?;
        bytes.push(byte);
    }
    Ok(bytes)
}

/// Computes SHA-256 commitment of (nonce || local_fingerprint).
pub fn compute_pairing_commitment(nonce: &[u8; 32], local_fingerprint: &str) -> String {
    let mut hasher = Sha256::new();
    hasher.update(nonce);
    hasher.update(local_fingerprint.to_lowercase().as_bytes());
    encode_hex(&hasher.finalize())
}

/// Verifies that peer_commitment matches SHA-256(peer_nonce || peer_fingerprint) in constant time.
pub fn verify_pairing_commitment(
    peer_commitment: &str,
    peer_nonce: &[u8; 32],
    peer_fingerprint: &str,
) -> bool {
    let expected = compute_pairing_commitment(peer_nonce, peer_fingerprint);
    let actual_lower = peer_commitment.trim().to_ascii_lowercase();
    crate::crypto::constant_time_eq(expected.as_bytes(), actual_lower.as_bytes())
}

/// Derives the 8-digit Short Authentication String (SAS) from the TLS Exported Keying Material (EKM)
/// combined with the sorted nonces of both devices.
/// The code is deterministic for both devices and formatted as exactly 8 digits with leading zeros.
pub fn derive_sas_8digit(ekm: &[u8; 32], local_nonce: &[u8; 32], peer_nonce: &[u8; 32]) -> String {
    let (n1, n2) = if local_nonce <= peer_nonce {
        (local_nonce, peer_nonce)
    } else {
        (peer_nonce, local_nonce)
    };

    let mut hasher = Sha256::new();
    hasher.update(ekm);
    hasher.update(n1);
    hasher.update(n2);
    let hash = hasher.finalize();

    // Derive from 64-bit value to remove modulo bias
    let num = u64::from_be_bytes([
        hash[0], hash[1], hash[2], hash[3], hash[4], hash[5], hash[6], hash[7],
    ]);
    let sas_code = num % 100_000_000;
    format!("{:08}", sas_code)
}

/// Computes the TLS 1.3 Exported Keying Material context string by sorting the two fingerprints.
pub fn compute_ekm_context(fp_a: &str, fp_b: &str) -> Vec<u8> {
    let mut fps = [fp_a.to_lowercase(), fp_b.to_lowercase()];
    fps.sort();
    format!("{}:{}", fps[0], fps[1]).into_bytes()
}

/// Executes the commit-then-reveal pairing protocol over an established TLS 1.3 stream.
///
/// Enforces:
/// 1. Only pairing messages permitted; any transfer message terminates connection immediately.
/// 2. Both sides commit to nonces before revealing.
/// 3. Nonces are verified against commitments.
/// 4. 8-digit SAS code is derived from TLS EKM + nonces and NEVER transmitted over the wire.
/// 5. Peer is saved to trust store ONLY IF both local user confirmed and peer confirmed.
#[allow(clippy::too_many_arguments)]
pub async fn run_pairing_session<IO, F, Fut>(
    io: IO,
    local_device_name: &str,
    local_fingerprint: &str,
    peer_fingerprint: &str,
    ekm: [u8; 32],
    trust_store: &mut TrustStore,
    local_device_id: Uuid,
    confirm_callback: F,
) -> Result<PairingResult, BesideError>
where
    IO: AsyncRead + AsyncWrite + Unpin + Send + 'static,
    F: FnOnce(PairingPrompt) -> Fut + Send + 'static,
    Fut: std::future::Future<Output = bool> + Send + 'static,
{
    let (mut read_half, mut write_half) = split(io);
    let transfer_id = Uuid::new_v4();
    let instance_id = local_device_id;

    // 1. Generate local nonce & compute commitment
    let local_nonce = generate_pairing_nonce()?;
    let local_commitment = compute_pairing_commitment(&local_nonce, local_fingerprint);

    let local_commit_msg = ControlMessage::PairingCommitment {
        version: PROTOCOL_VERSION,
        transfer_id,
        commitment: local_commitment,
        device_name: local_device_name.to_string(),
        instance_id,
    };

    // Send local commitment and read peer commitment concurrently
    let ((), peer_commit_msg) = tokio::try_join!(
        send_msg(&mut write_half, &local_commit_msg),
        recv_msg(&mut read_half)
    )?;

    // Strict mode isolation check
    if !peer_commit_msg.is_pairing_message() {
        return Err(BesideError::Protocol(
            "Transfer message received on pairing session; terminating".into(),
        ));
    }

    let (peer_commitment, peer_device_name, peer_instance_id) = match peer_commit_msg {
        ControlMessage::PairingCommitment {
            commitment,
            device_name,
            instance_id,
            ..
        } => (commitment, device_name, instance_id),
        other => {
            return Err(BesideError::Protocol(
                format!("Expected PairingCommitment, got {:?}", other).into(),
            ));
        }
    };

    // 2. Reveal phase: send local nonce and receive peer nonce
    let local_reveal_msg = ControlMessage::PairingReveal {
        version: PROTOCOL_VERSION,
        transfer_id,
        nonce: encode_hex(&local_nonce),
    };

    let ((), peer_reveal_msg) = tokio::try_join!(
        send_msg(&mut write_half, &local_reveal_msg),
        recv_msg(&mut read_half)
    )?;

    if !peer_reveal_msg.is_pairing_message() {
        return Err(BesideError::Protocol(
            "Transfer message received on pairing session; terminating".into(),
        ));
    }

    let peer_nonce_bytes = match peer_reveal_msg {
        ControlMessage::PairingReveal { nonce, .. } => {
            let bytes = decode_hex(&nonce)?;
            if bytes.len() != 32 {
                return Err(BesideError::Protocol(
                    "Peer nonce must be exactly 32 bytes".into(),
                ));
            }
            let mut arr = [0u8; 32];
            arr.copy_from_slice(&bytes);
            arr
        }
        other => {
            return Err(BesideError::Protocol(
                format!("Expected PairingReveal, got {:?}", other).into(),
            ));
        }
    };

    // 3. Verify peer commitment
    if !verify_pairing_commitment(&peer_commitment, &peer_nonce_bytes, peer_fingerprint) {
        let cancel_msg = ControlMessage::CancelTransfer {
            version: PROTOCOL_VERSION,
            transfer_id,
            reason: "Pairing commitment mismatch".into(),
        };
        let _ = send_msg(&mut write_half, &cancel_msg).await;
        return Err(BesideError::Protocol(
            "Peer pairing commitment mismatch; possible MITM attempt".into(),
        ));
    }

    // 4. Derive 8-digit SAS code (never transmitted over wire!)
    let sas_code = derive_sas_8digit(&ekm, &local_nonce, &peer_nonce_bytes);

    // Compute expected replacement target based on persistent device ID
    let expected_replace_target: Option<String> = if is_persistent_device_id(&peer_instance_id) {
        trust_store
            .find_by_device_id(&peer_instance_id.to_string())
            .filter(|p| p.fingerprint != peer_fingerprint.to_lowercase())
            .map(|p| p.fingerprint.clone())
    } else {
        None
    };

    // 5. Prompt user callback with peer device name, 8-digit code, and replace target.
    // Concurrently watch the peer stream: if the peer sends CancelTransfer or disconnects,
    // cancel immediately so the user dialog does not hang. If the peer sends an early
    // PairingConfirm, buffer it and wait for the local user's decision.
    let prompt = PairingPrompt {
        peer_device_name: peer_device_name.clone(),
        sas_code,
        replace_target_fingerprint: expected_replace_target.clone(),
    };

    let user_prompt_fut = confirm_callback(prompt);
    tokio::pin!(user_prompt_fut);

    let mut buffered_peer_confirm: Option<ControlMessage> = None;
    let mut local_confirmed = false;
    let mut session_cancelled = false;

    loop {
        tokio::select! {
            decision = &mut user_prompt_fut => {
                local_confirmed = decision;
                break;
            }
            peer_msg_res = recv_msg(&mut read_half) => {
                match peer_msg_res {
                    Ok(msg) => {
                        match msg {
                            ControlMessage::PairingConfirm { .. } => {
                                buffered_peer_confirm = Some(msg);
                            }
                            ControlMessage::CancelTransfer { .. } => {
                                tracing::info!("Peer cancelled pairing session while prompt was open");
                                session_cancelled = true;
                                break;
                            }
                            other => {
                                return Err(BesideError::Protocol(
                                    format!("Unexpected message while waiting for user confirmation: {:?}", other).into(),
                                ));
                            }
                        }
                    }
                    Err(e) => {
                        tracing::warn!("Peer disconnected while prompt was open: {:?}", e);
                        session_cancelled = true;
                        break;
                    }
                }
            }
        }
    }

    if session_cancelled {
        return Ok(PairingResult::Cancelled);
    }

    // Check store integrity & consent BEFORE sending our PairingConfirm.
    // If disk reload fails or trust state changed concurrently, decline to prevent
    // the peer from saving asymmetrically upon receiving our confirm.
    if local_confirmed {
        let _guard = lock_trust_store();
        if let Err(e) = trust_store.reload_from_disk() {
            tracing::warn!("Failed to reload trust store before confirm: {:?}", e);
            local_confirmed = false;
        } else {
            let current_replace_target = if is_persistent_device_id(&peer_instance_id) {
                trust_store
                    .find_by_device_id(&peer_instance_id.to_string())
                    .filter(|p| p.fingerprint != peer_fingerprint.to_lowercase())
                    .map(|p| p.fingerprint.clone())
            } else {
                None
            };
            if expected_replace_target != current_replace_target {
                tracing::warn!("Trust state changed concurrently; declining to prevent unconsented replacement");
                local_confirmed = false;
            }
        }
    }

    // 6. Exchange confirmations
    let local_confirm_msg = ControlMessage::PairingConfirm {
        version: PROTOCOL_VERSION,
        transfer_id,
        user_confirmed: local_confirmed,
    };

    let peer_confirm_msg = match buffered_peer_confirm {
        Some(msg) => {
            send_msg(&mut write_half, &local_confirm_msg).await?;
            msg
        }
        None => {
            let ((), msg) = tokio::try_join!(
                send_msg(&mut write_half, &local_confirm_msg),
                recv_msg(&mut read_half)
            )?;
            msg
        }
    };

    if !peer_confirm_msg.is_pairing_message() {
        return Err(BesideError::Protocol(
            "Transfer message received on pairing session; terminating".into(),
        ));
    }

    let peer_confirmed = match peer_confirm_msg {
        ControlMessage::PairingConfirm { user_confirmed, .. } => user_confirmed,
        ControlMessage::CancelTransfer { .. } => {
            return Ok(PairingResult::Cancelled);
        }
        other => {
            return Err(BesideError::Protocol(
                format!("Expected PairingConfirm, got {:?}", other).into(),
            ));
        }
    };

    // Send informational PairingAck
    let ack_status = if local_confirmed && peer_confirmed {
        "paired"
    } else {
        "declined"
    };
    let ack_msg = ControlMessage::PairingAck {
        version: PROTOCOL_VERSION,
        transfer_id,
        status: ack_status.to_string(),
    };
    let _ = send_msg(&mut write_half, &ack_msg).await;

    // 7. Save peer ONLY IF (a) local user confirmed AND (b) peer confirmed
    if local_confirmed && peer_confirmed {
        let dev_id_opt = if is_persistent_device_id(&peer_instance_id) {
            Some(peer_instance_id.to_string())
        } else {
            None
        };

        // Strictly synchronous critical section: lock is never held across any .await
        {
            let _guard = lock_trust_store();

            if let Some(ref old_fp) = expected_replace_target {
                trust_store.replace_peer_pin(
                    old_fp,
                    peer_fingerprint,
                    &peer_device_name,
                    PeerTrustState::Paired,
                    dev_id_opt,
                )?;
            } else {
                trust_store.add_peer_with_device_id(
                    peer_fingerprint,
                    &peer_device_name,
                    PeerTrustState::Paired,
                    dev_id_opt,
                );
                trust_store.save()?;
            }
        }

        Ok(PairingResult::Success {
            peer_fingerprint: peer_fingerprint.to_lowercase(),
            peer_device_name,
        })
    } else if !local_confirmed {
        Ok(PairingResult::DeclinedLocally)
    } else {
        Ok(PairingResult::DeclinedByPeer)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use tempfile::tempdir;
    use tokio::io::duplex;

    #[test]
    fn test_sas_8digit_derivation_deterministic_and_padded() {
        let ekm = [42u8; 32];
        let nonce_a = [1u8; 32];
        let nonce_b = [2u8; 32];

        let sas_alice = derive_sas_8digit(&ekm, &nonce_a, &nonce_b);
        let sas_bob = derive_sas_8digit(&ekm, &nonce_b, &nonce_a);

        assert_eq!(
            sas_alice, sas_bob,
            "Both sides must derive identical SAS code"
        );
        assert_eq!(sas_alice.len(), 8, "SAS code must be exactly 8 digits");
        assert!(
            sas_alice.chars().all(|c| c.is_ascii_digit()),
            "SAS code must only contain decimal digits"
        );

        // Different nonces produce different code
        let nonce_c = [3u8; 32];
        let sas_diff_nonce = derive_sas_8digit(&ekm, &nonce_a, &nonce_c);
        assert_ne!(sas_alice, sas_diff_nonce);

        // Different EKM produces different code
        let diff_ekm = [99u8; 32];
        let sas_diff_ekm = derive_sas_8digit(&diff_ekm, &nonce_a, &nonce_b);
        assert_ne!(sas_alice, sas_diff_ekm);
    }

    #[tokio::test]
    async fn test_pairing_session_success_both_confirmed() {
        let tmp_a = tempdir().unwrap();
        let tmp_b = tempdir().unwrap();
        let mut store_a = TrustStore::load_or_create(&tmp_a.path().join("store.json")).unwrap();
        let mut store_b = TrustStore::load_or_create(&tmp_b.path().join("store.json")).unwrap();

        let fp_a = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
        let fp_b = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb";
        let ekm = [7u8; 32];

        let (stream_a, stream_b) = duplex(16384);

        let sas_a_captured = std::sync::Arc::new(std::sync::Mutex::new(String::new()));
        let sas_b_captured = std::sync::Arc::new(std::sync::Mutex::new(String::new()));

        let sas_a_clone = sas_a_captured.clone();
        let sas_b_clone = sas_b_captured.clone();

        let dev_id_a = crate::identity::device_id::generate_persistent_device_id().unwrap();
        let dev_id_b = crate::identity::device_id::generate_persistent_device_id().unwrap();

        let task_a = tokio::spawn(async move {
            run_pairing_session(
                stream_a,
                "Alice Device",
                fp_a,
                fp_b,
                ekm,
                &mut store_a,
                dev_id_a,
                move |prompt| {
                    *sas_a_clone.lock().unwrap() = prompt.sas_code;
                    async { true } // Alice confirms
                },
            )
            .await
            .map(|res| (res, store_a))
        });

        let task_b = tokio::spawn(async move {
            run_pairing_session(
                stream_b,
                "Bob Device",
                fp_b,
                fp_a,
                ekm,
                &mut store_b,
                dev_id_b,
                move |prompt| {
                    *sas_b_clone.lock().unwrap() = prompt.sas_code;
                    async { true } // Bob confirms
                },
            )
            .await
            .map(|res| (res, store_b))
        });

        let (res_a, res_b) = tokio::try_join!(task_a, task_b).unwrap();
        let (pair_a, updated_store_a) = res_a.unwrap();
        let (pair_b, updated_store_b) = res_b.unwrap();

        assert_eq!(
            pair_a,
            PairingResult::Success {
                peer_fingerprint: fp_b.to_string(),
                peer_device_name: "Bob Device".to_string(),
            }
        );
        assert_eq!(
            pair_b,
            PairingResult::Success {
                peer_fingerprint: fp_a.to_string(),
                peer_device_name: "Alice Device".to_string(),
            }
        );

        // Both stores now have each other paired!
        assert!(updated_store_a.is_paired(fp_b));
        assert!(updated_store_b.is_paired(fp_a));

        // SAS codes matched
        assert_eq!(
            *sas_a_captured.lock().unwrap(),
            *sas_b_captured.lock().unwrap()
        );
    }

    #[tokio::test]
    async fn test_pairing_session_declined_by_local_user() {
        let tmp_a = tempdir().unwrap();
        let tmp_b = tempdir().unwrap();
        let mut store_a = TrustStore::load_or_create(&tmp_a.path().join("store.json")).unwrap();
        let mut store_b = TrustStore::load_or_create(&tmp_b.path().join("store.json")).unwrap();

        let fp_a = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
        let fp_b = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb";
        let ekm = [7u8; 32];

        let (stream_a, stream_b) = duplex(16384);

        let dev_id_a = crate::identity::device_id::generate_persistent_device_id().unwrap();
        let dev_id_b = crate::identity::device_id::generate_persistent_device_id().unwrap();

        let task_a = tokio::spawn(async move {
            run_pairing_session(
                stream_a,
                "Alice",
                fp_a,
                fp_b,
                ekm,
                &mut store_a,
                dev_id_a,
                |_prompt| async { false }, // Alice DECLINES
            )
            .await
            .map(|res| (res, store_a))
        });

        let task_b = tokio::spawn(async move {
            run_pairing_session(
                stream_b,
                "Bob",
                fp_b,
                fp_a,
                ekm,
                &mut store_b,
                dev_id_b,
                |_prompt| async { true }, // Bob confirms
            )
            .await
            .map(|res| (res, store_b))
        });

        let (res_a, res_b) = tokio::try_join!(task_a, task_b).unwrap();
        let (pair_a, updated_store_a) = res_a.unwrap();
        let (pair_b, updated_store_b) = res_b.unwrap();

        assert_eq!(pair_a, PairingResult::DeclinedLocally);
        assert_eq!(pair_b, PairingResult::DeclinedByPeer);

        // Neither store saves the peer
        assert!(!updated_store_a.is_paired(fp_b));
        assert!(!updated_store_b.is_paired(fp_a));
    }

    #[tokio::test]
    async fn test_pairing_commitment_mismatch_aborts() {
        let tmp = tempdir().unwrap();
        let mut store = TrustStore::load_or_create(&tmp.path().join("store.json")).unwrap();

        let fp_alice = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
        let fp_bob = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb";
        let ekm = [1u8; 32];

        let (stream_alice, mut stream_attacker) = duplex(16384);

        let dev_id_alice = crate::identity::device_id::generate_persistent_device_id().unwrap();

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

        // Attacker sends a commitment
        let attacker_fake_commitment =
            "00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff";
        let commit_msg = ControlMessage::PairingCommitment {
            version: PROTOCOL_VERSION,
            transfer_id: Uuid::new_v4(),
            commitment: attacker_fake_commitment.to_string(),
            device_name: "Attacker Bob".to_string(),
            instance_id: Uuid::new_v4(),
        };
        send_msg(&mut stream_attacker, &commit_msg).await.unwrap();

        // Attacker receives Alice's commitment
        let _alice_commit = recv_msg(&mut stream_attacker).await.unwrap();

        // Attacker sends a nonce that does NOT hash to attacker_fake_commitment
        let bad_nonce = [99u8; 32];
        let reveal_msg = ControlMessage::PairingReveal {
            version: PROTOCOL_VERSION,
            transfer_id: Uuid::new_v4(),
            nonce: encode_hex(&bad_nonce),
        };
        send_msg(&mut stream_attacker, &reveal_msg).await.unwrap();

        // Alice must detect the mismatch and abort with error!
        let alice_res = alice_fut.await.unwrap();
        assert!(
            alice_res.is_err(),
            "Pairing commitment mismatch must cause session to abort"
        );
    }

    #[tokio::test]
    async fn test_strict_mode_isolation_transfer_message_rejected() {
        let tmp = tempdir().unwrap();
        let mut store = TrustStore::load_or_create(&tmp.path().join("store.json")).unwrap();

        let fp_alice = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
        let fp_bob = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb";
        let ekm = [1u8; 32];

        let (stream_alice, mut stream_violator) = duplex(16384);

        let dev_id_alice = crate::identity::device_id::generate_persistent_device_id().unwrap();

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

        // Violator sends a transfer message instead of a pairing message!
        let transfer_msg = ControlMessage::SendTextRequest {
            version: PROTOCOL_VERSION,
            transfer_id: Uuid::new_v4(),
            text_size: 10,
            preview: "Hello".to_string(),
        };
        send_msg(&mut stream_violator, &transfer_msg).await.unwrap();

        let alice_res = alice_fut.await.unwrap();
        assert!(
            alice_res.is_err(),
            "Pairing session must reject transfer messages immediately"
        );
    }

    #[tokio::test]
    async fn test_zero_logging_guarantee() {
        // Amendment 5: Never log the exported keying material, nonces, commitments or the 8-digit
        // code. The code is printed only to the user's terminal. Add a check or test.
        use std::sync::{Arc, Mutex};
        use tracing_subscriber::fmt::MakeWriter;

        #[derive(Clone)]
        struct LogCapture(Arc<Mutex<Vec<u8>>>);
        impl<'a> MakeWriter<'a> for LogCapture {
            type Writer = CaptureWriter;
            fn make_writer(&'a self) -> Self::Writer {
                CaptureWriter(self.0.clone())
            }
        }
        struct CaptureWriter(Arc<Mutex<Vec<u8>>>);
        impl std::io::Write for CaptureWriter {
            fn write(&mut self, buf: &[u8]) -> std::io::Result<usize> {
                self.0.lock().unwrap().extend_from_slice(buf);
                Ok(buf.len())
            }
            fn flush(&mut self) -> std::io::Result<()> {
                Ok(())
            }
        }

        let logs = Arc::new(Mutex::new(Vec::new()));
        let subscriber = tracing_subscriber::fmt()
            .with_writer(LogCapture(logs.clone()))
            .with_max_level(tracing::Level::TRACE)
            .finish();

        let tmp_a = tempdir().unwrap();
        let tmp_b = tempdir().unwrap();
        let mut store_a = TrustStore::load_or_create(&tmp_a.path().join("store.json")).unwrap();
        let mut store_b = TrustStore::load_or_create(&tmp_b.path().join("store.json")).unwrap();

        let fp_a = "1111111111111111111111111111111111111111111111111111111111111111";
        let fp_b = "2222222222222222222222222222222222222222222222222222222222222222";
        let ekm = [0x5au8; 32];

        let (stream_a, stream_b) = duplex(16384);
        let sas_code_captured = Arc::new(Mutex::new(String::new()));
        let sas_capture_clone = sas_code_captured.clone();

        let dev_id_a = crate::identity::device_id::generate_persistent_device_id().unwrap();
        let dev_id_b = crate::identity::device_id::generate_persistent_device_id().unwrap();

        tracing::subscriber::with_default(subscriber, || async {
            let task_a = tokio::spawn(async move {
                run_pairing_session(
                    stream_a,
                    "Alice Device",
                    fp_a,
                    fp_b,
                    ekm,
                    &mut store_a,
                    dev_id_a,
                    move |prompt| {
                        *sas_capture_clone.lock().unwrap() = prompt.sas_code;
                        async { true }
                    },
                )
                .await
            });

            let task_b = tokio::spawn(async move {
                run_pairing_session(
                    stream_b,
                    "Bob Device",
                    fp_b,
                    fp_a,
                    ekm,
                    &mut store_b,
                    dev_id_b,
                    |_prompt| async { true },
                )
                .await
            });

            let _ = tokio::try_join!(task_a, task_b).unwrap();
        })
        .await;

        let log_output = String::from_utf8_lossy(&logs.lock().unwrap()).to_string();
        let sas_code = sas_code_captured.lock().unwrap().clone();
        assert_eq!(sas_code.len(), 8);

        // Verify: The 8-digit code NEVER appears anywhere in the logs
        assert!(
            !log_output.contains(&sas_code),
            "8-digit SAS code MUST NEVER be logged!"
        );

        // Verify: EKM hex NEVER appears anywhere in the logs
        let ekm_hex = encode_hex(&ekm);
        assert!(
            !log_output.contains(&ekm_hex),
            "Exported keying material MUST NEVER be logged!"
        );
    }

    #[test]
    fn test_v020_deserialization_accepts_custom_v8_instance_id() {
        use crate::identity::device_id::generate_persistent_device_id;

        let persistent_id = generate_persistent_device_id().unwrap();
        let json_payload = format!(
            r#"{{"type":"pairing_commitment","version":2,"transfer_id":"00000000-0000-0000-0000-000000000000","commitment":"abcd","device_name":"Device A","instance_id":"{}"}}"#,
            persistent_id
        );

        let parsed: Result<ControlMessage, _> = serde_json::from_str(&json_payload);
        assert!(parsed.is_ok(), "v0.2.0 parser must accept RFC 9562 v8 instance_id without error");
        if let Ok(ControlMessage::PairingCommitment { instance_id, .. }) = parsed {
            assert_eq!(instance_id, persistent_id);
        } else {
            panic!("Expected PairingCommitment");
        }
    }

    #[tokio::test]
    async fn test_pairing_persistent_id_stored_and_ephemeral_id_not_stored() {
        let tmp = tempdir().unwrap();
        let mut store = TrustStore::load_or_create(&tmp.path().join("store.json")).unwrap();

        let fp_alice = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
        let fp_bob = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb";
        let ekm = [10u8; 32];

        // 1. Peer sends a persistent BSID device_id
        let persistent_id = crate::identity::device_id::generate_persistent_device_id().unwrap();
        let (stream_alice, stream_bob) = duplex(16384);
        let bob_store_path = tmp.path().join("store_bob.json");

        let task_alice = tokio::spawn(async move {
            run_pairing_session(
                stream_alice,
                "Alice",
                fp_alice,
                fp_bob,
                ekm,
                &mut store,
                persistent_id,
                |_prompt| async { true },
            )
            .await
            .map(|res| (res, store))
        });

        let task_bob = tokio::spawn(async move {
            let mut store_bob = TrustStore::load_or_create(&bob_store_path).unwrap();
            run_pairing_session(
                stream_bob,
                "Bob",
                fp_bob,
                fp_alice,
                ekm,
                &mut store_bob,
                persistent_id,
                |_prompt| async { true },
            )
            .await
        });

        let (res_alice, res_bob) = tokio::try_join!(task_alice, task_bob).unwrap();
        assert!(res_bob.is_ok());
        let (_, updated_store) = res_alice.unwrap();

        let bob_entry = updated_store.get_peer(fp_bob).unwrap();
        assert_eq!(
            bob_entry.device_id.as_deref(),
            Some(persistent_id.to_string().as_str()),
            "Persistent device_id must be stored"
        );

        // 2. Peer sends an ephemeral random v0.2.0 UUID
        let fp_charlie = "cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc";
        let ephemeral_id = Uuid::new_v4();
        let mut store_alice = updated_store;
        let (stream_alice2, stream_charlie) = duplex(16384);
        let charlie_store_path = tmp.path().join("store_charlie.json");

        let task_alice2 = tokio::spawn(async move {
            run_pairing_session(
                stream_alice2,
                "Alice",
                fp_alice,
                fp_charlie,
                ekm,
                &mut store_alice,
                persistent_id,
                |_prompt| async { true },
            )
            .await
            .map(|res| (res, store_alice))
        });

        let task_charlie = tokio::spawn(async move {
            let mut store_charlie = TrustStore::load_or_create(&charlie_store_path).unwrap();
            run_pairing_session(
                stream_charlie,
                "Charlie",
                fp_charlie,
                fp_alice,
                ekm,
                &mut store_charlie,
                ephemeral_id,
                |_prompt| async { true },
            )
            .await
        });

        let (res_alice2, res_charlie) = tokio::try_join!(task_alice2, task_charlie).unwrap();
        assert!(res_charlie.is_ok());
        let (_, final_store) = res_alice2.unwrap();

        let charlie_entry = final_store.get_peer(fp_charlie).unwrap();
        assert_eq!(
            charlie_entry.device_id, None,
            "Ephemeral random v0.2.0 ID must NEVER be stored"
        );
    }

    #[tokio::test]
    async fn test_pairing_replace_on_device_id_match() {
        let tmp = tempdir().unwrap();
        let mut store = TrustStore::load_or_create(&tmp.path().join("store.json")).unwrap();

        let fp_alice = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
        let fp_bob_old = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb";
        let fp_bob_new = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbc";
        let ekm = [20u8; 32];
        let bob_persistent_id = crate::identity::device_id::generate_persistent_device_id().unwrap();

        // Initially store Bob with old fingerprint
        store.add_peer_with_device_id(
            fp_bob_old,
            "Bob Phone",
            PeerTrustState::Paired,
            Some(bob_persistent_id.to_string()),
        );
        store.save().unwrap();
        assert!(store.is_paired(fp_bob_old));

        // Now Bob re-pairs with a new fingerprint (reinstalled) but same device_id
        let (stream_alice, stream_bob) = duplex(16384);
        let alice_persistent_id = crate::identity::device_id::generate_persistent_device_id().unwrap();

        let bob_old_str = fp_bob_old.to_string();
        let task_alice = tokio::spawn(async move {
            run_pairing_session(
                stream_alice,
                "Alice",
                fp_alice,
                fp_bob_new,
                ekm,
                &mut store,
                alice_persistent_id,
                move |prompt| {
                    let expected_old = bob_old_str.clone();
                    async move {
                        assert_eq!(
                            prompt.replace_target_fingerprint.as_deref(),
                            Some(expected_old.as_str()),
                            "Must flag replacement of old fingerprint"
                        );
                        true
                    }
                },
            )
            .await
            .map(|res| (res, store))
        });

        let task_bob = tokio::spawn(async move {
            let mut store_bob = TrustStore::load_or_create(&tmp.path().join("store_bob.json")).unwrap();
            run_pairing_session(
                stream_bob,
                "Bob Phone",
                fp_bob_new,
                fp_alice,
                ekm,
                &mut store_bob,
                bob_persistent_id,
                |_prompt| async { true },
            )
            .await
        });

        let (res_alice, res_bob) = tokio::try_join!(task_alice, task_bob).unwrap();
        assert!(res_bob.is_ok());
        let (_, updated_store) = res_alice.unwrap();

        // Old fingerprint removed, new fingerprint paired
        assert!(!updated_store.is_paired(fp_bob_old));
        assert!(updated_store.is_paired(fp_bob_new));
        assert_eq!(updated_store.list_peers().len(), 1);
    }

    #[tokio::test]
    async fn test_pairing_consent_mismatch_aborts() {
        let tmp = tempdir().unwrap();
        let store_path = tmp.path().join("store.json");
        let mut store = TrustStore::load_or_create(&store_path).unwrap();

        let fp_alice = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
        let fp_bob_old = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb";
        let fp_bob_new = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbc";
        let ekm = [30u8; 32];
        let bob_persistent_id = crate::identity::device_id::generate_persistent_device_id().unwrap();

        // Initially store Bob with old fingerprint
        store.add_peer_with_device_id(
            fp_bob_old,
            "Bob Phone",
            PeerTrustState::Paired,
            Some(bob_persistent_id.to_string()),
        );
        store.save().unwrap();

        let (stream_alice, stream_bob) = duplex(16384);
        let alice_persistent_id = crate::identity::device_id::generate_persistent_device_id().unwrap();
        let store_path_clone = store_path.clone();

        let task_alice = tokio::spawn(async move {
            run_pairing_session(
                stream_alice,
                "Alice",
                fp_alice,
                fp_bob_new,
                ekm,
                &mut store,
                alice_persistent_id,
                move |_prompt| {
                    let p = store_path_clone.clone();
                    async move {
                        // While the user prompt is open, Bob is revoked in Settings on disk!
                        let mut external_store = TrustStore::load_or_create(&p).unwrap();
                        external_store.revoke(fp_bob_old);
                        external_store.save().unwrap();
                        true
                    }
                },
            )
            .await
            .map(|res| (res, store))
        });

        let bob_store_path = tmp.path().join("store_bob.json");
        let task_bob = tokio::spawn(async move {
            let mut store_bob = TrustStore::load_or_create(&bob_store_path).unwrap();
            run_pairing_session(
                stream_bob,
                "Bob Phone",
                fp_bob_new,
                fp_alice,
                ekm,
                &mut store_bob,
                bob_persistent_id,
                |_prompt| async { true },
            )
            .await
            .map(|res| (res, store_bob))
        });

        let (res_alice, res_bob) = tokio::try_join!(task_alice, task_bob).unwrap();
        let (alice_res, final_store_alice) = res_alice.unwrap();
        let (bob_res, final_store_bob) = res_bob.unwrap();

        assert_eq!(alice_res, PairingResult::DeclinedLocally);
        assert_eq!(bob_res, PairingResult::DeclinedByPeer);

        // Bob MUST NOT have saved Alice when Alice declined on consent mismatch
        assert!(!final_store_bob.is_paired(fp_alice), "Bob must NOT save Alice when Alice declines on consent mismatch");
        // Alice MUST NOT have saved Bob's new fingerprint
        assert!(!final_store_alice.is_paired(fp_bob_new), "Alice must NOT save Bob's new fingerprint");
        drop(tmp);
    }

    #[tokio::test]
    async fn test_pairing_decline_leaves_pin_intact() {
        let tmp = tempdir().unwrap();
        let mut store = TrustStore::load_or_create(&tmp.path().join("store.json")).unwrap();

        let fp_alice = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
        let fp_bob_old = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb";
        let fp_bob_new = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbc";
        let ekm = [40u8; 32];
        let bob_persistent_id = crate::identity::device_id::generate_persistent_device_id().unwrap();

        store.add_peer_with_device_id(
            fp_bob_old,
            "Bob Phone",
            PeerTrustState::Paired,
            Some(bob_persistent_id.to_string()),
        );
        store.save().unwrap();

        let (stream_alice, stream_bob) = duplex(16384);
        let alice_persistent_id = crate::identity::device_id::generate_persistent_device_id().unwrap();

        let task_alice = tokio::spawn(async move {
            run_pairing_session(
                stream_alice,
                "Alice",
                fp_alice,
                fp_bob_new,
                ekm,
                &mut store,
                alice_persistent_id,
                |_prompt| async { false }, // User DECLINES replacement
            )
            .await
            .map(|res| (res, store))
        });

        let task_bob = tokio::spawn(async move {
            let mut store_bob = TrustStore::load_or_create(&tmp.path().join("store_bob.json")).unwrap();
            run_pairing_session(
                stream_bob,
                "Bob Phone",
                fp_bob_new,
                fp_alice,
                ekm,
                &mut store_bob,
                bob_persistent_id,
                |_prompt| async { true },
            )
            .await
        });

        let (res_alice, _) = tokio::try_join!(task_alice, task_bob).unwrap();
        let (pairing_res, final_store) = res_alice.unwrap();
        assert_eq!(pairing_res, PairingResult::DeclinedLocally);

        // Old pin must still be intact!
        assert!(final_store.is_paired(fp_bob_old));
        assert!(!final_store.is_paired(fp_bob_new));
    }

    #[tokio::test]
    async fn test_pairing_reload_error_aborts_without_saving() {
        let tmp = tempdir().unwrap();
        let store_path = tmp.path().join("store.json");
        let mut store = TrustStore::load_or_create(&store_path).unwrap();

        let fp_alice = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
        let fp_bob = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb";
        let ekm = [50u8; 32];
        let bob_persistent_id = crate::identity::device_id::generate_persistent_device_id().unwrap();
        let alice_persistent_id = crate::identity::device_id::generate_persistent_device_id().unwrap();

        let (stream_alice, stream_bob) = duplex(16384);
        let store_path_clone = store_path.clone();

        let task_alice = tokio::spawn(async move {
            run_pairing_session(
                stream_alice,
                "Alice",
                fp_alice,
                fp_bob,
                ekm,
                &mut store,
                alice_persistent_id,
                move |_prompt| {
                    let p = store_path_clone.clone();
                    async move {
                        // Intentionally corrupt store on disk while prompt is open
                        std::fs::write(&p, b"CORRUPT_JSON_DATA_DURING_PROMPT").unwrap();
                        true
                    }
                },
            )
            .await
            .map(|res| (res, store))
        });

        let bob_store_path = tmp.path().join("store_bob.json");
        let task_bob = tokio::spawn(async move {
            let mut store_bob = TrustStore::load_or_create(&bob_store_path).unwrap();
            run_pairing_session(
                stream_bob,
                "Bob Phone",
                fp_bob,
                fp_alice,
                ekm,
                &mut store_bob,
                bob_persistent_id,
                |_prompt| async { true },
            )
            .await
            .map(|res| (res, store_bob))
        });

        let (res_alice, res_bob) = tokio::try_join!(task_alice, task_bob).unwrap();
        let (alice_res, final_store_alice) = res_alice.unwrap();
        let (bob_res, final_store_bob) = res_bob.unwrap();

        assert_eq!(alice_res, PairingResult::DeclinedLocally);
        assert_eq!(bob_res, PairingResult::DeclinedByPeer);

        // Neither side saves on reload error
        assert!(!final_store_bob.is_paired(fp_alice), "Bob must NOT save Alice when Alice fails closed on reload error");
        assert!(!final_store_alice.is_paired(fp_bob), "Alice must NOT save Bob");
        drop(tmp);
    }

    #[tokio::test]
    async fn test_pairing_commit_disk_write_failure_aborts() {
        let tmp = tempdir().unwrap();
        let store_path_alice = tmp.path().join("store_alice.json");
        let mut store_alice = TrustStore::load_or_create(&store_path_alice).unwrap();

        let fp_alice = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
        let fp_bob = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb";
        let ekm = [60u8; 32];
        let bob_persistent_id = crate::identity::device_id::generate_persistent_device_id().unwrap();
        let alice_persistent_id = crate::identity::device_id::generate_persistent_device_id().unwrap();

        let (stream_alice, stream_bob) = duplex(16384);
        let alice_store_path_for_bob = store_path_alice.clone();

        let task_alice = tokio::spawn(async move {
            run_pairing_session(
                stream_alice,
                "Alice",
                fp_alice,
                fp_bob,
                ekm,
                &mut store_alice,
                alice_persistent_id,
                |_prompt| async { true }, // Alice confirms; pre-check passes
            )
            .await
        });

        let bob_store_path = tmp.path().join("store_bob.json");
        let task_bob = tokio::spawn(async move {
            let mut store_bob = TrustStore::load_or_create(&bob_store_path).unwrap();
            run_pairing_session(
                stream_bob,
                "Bob Phone",
                fp_bob,
                fp_alice,
                ekm,
                &mut store_bob,
                bob_persistent_id,
                move |_prompt| {
                    let p = alice_store_path_for_bob.clone();
                    async move {
                        // After Alice passed her pre-check and while confirm exchange is in flight,
                        // inject disk write failure at Alice's commit point by replacing her target file with a directory
                        let _ = std::fs::remove_file(&p);
                        std::fs::create_dir_all(&p).unwrap();
                        true
                    }
                },
            )
            .await
        });

        let (res_alice, _res_bob) = tokio::try_join!(task_alice, task_bob).unwrap();
        assert!(
            res_alice.is_err(),
            "Failure during commit disk write MUST cause Alice to abort with an Err"
        );
        drop(tmp);
    }

    #[tokio::test]
    async fn test_pairing_peer_cancels_while_prompt_open_aborts_immediately() {
        let tmp = tempfile::tempdir().unwrap();
        let store_path_alice = tmp.path().join("store_alice.json");
        let mut store_alice = TrustStore::load_or_create(&store_path_alice).unwrap();

        let fp_alice = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
        let fp_bob = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb";
        let ekm = [61u8; 32];
        let bob_persistent_id = crate::identity::device_id::generate_persistent_device_id().unwrap();
        let alice_persistent_id = crate::identity::device_id::generate_persistent_device_id().unwrap();

        let (stream_alice, mut stream_bob) = duplex(16384);

        // Bob performs initial pairing exchange (commit, reveal), then sends CancelTransfer while Alice prompt is open
        let task_bob = tokio::spawn(async move {
            let (mut r, mut w) = split(&mut stream_bob);
            // 1. Commit
            let bob_nonce = generate_pairing_nonce().unwrap();
            let commit_bob = ControlMessage::PairingCommitment {
                version: PROTOCOL_VERSION,
                transfer_id: Uuid::new_v4(),
                commitment: compute_pairing_commitment(&bob_nonce, fp_bob),
                device_name: "Bob".to_string(),
                instance_id: bob_persistent_id,
            };
            let ((), _alice_commit) = tokio::try_join!(send_msg(&mut w, &commit_bob), recv_msg(&mut r)).unwrap();
            // 2. Reveal
            let reveal_bob = ControlMessage::PairingReveal {
                version: PROTOCOL_VERSION,
                transfer_id: Uuid::new_v4(),
                nonce: encode_hex(&bob_nonce),
            };
            let ((), _alice_reveal) = tokio::try_join!(send_msg(&mut w, &reveal_bob), recv_msg(&mut r)).unwrap();

            // Now Alice's prompt is open. Bob sends CancelTransfer!
            let cancel = ControlMessage::CancelTransfer {
                version: PROTOCOL_VERSION,
                transfer_id: Uuid::new_v4(),
                reason: "User cancelled pairing".to_string(),
            };
            send_msg(&mut w, &cancel).await.unwrap();
        });

        // Alice prompt would wait for 10 seconds, but should be cancelled immediately by Bob's cancel!
        let start = std::time::Instant::now();
        let alice_res = run_pairing_session(
            stream_alice,
            "Alice",
            fp_alice,
            fp_bob,
            ekm,
            &mut store_alice,
            alice_persistent_id,
            |_prompt| async {
                tokio::time::sleep(std::time::Duration::from_secs(10)).await;
                true
            },
        )
        .await;

        task_bob.await.unwrap();

        assert_eq!(alice_res.unwrap(), PairingResult::Cancelled);
        assert!(start.elapsed() < std::time::Duration::from_secs(2), "Alice must abort immediately when peer cancels");
        assert!(!store_alice.is_paired(fp_bob), "Alice must NOT save Bob on cancellation");
        drop(tmp);
    }

    #[tokio::test]
    async fn test_pairing_peer_disconnects_while_prompt_open_aborts() {
        let tmp = tempfile::tempdir().unwrap();
        let store_path_alice = tmp.path().join("store_alice.json");
        let mut store_alice = TrustStore::load_or_create(&store_path_alice).unwrap();

        let fp_alice = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
        let fp_bob = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb";
        let ekm = [62u8; 32];
        let bob_persistent_id = crate::identity::device_id::generate_persistent_device_id().unwrap();
        let alice_persistent_id = crate::identity::device_id::generate_persistent_device_id().unwrap();

        let (stream_alice, mut stream_bob) = duplex(16384);

        let task_bob = tokio::spawn(async move {
            let (mut r, mut w) = split(&mut stream_bob);
            let bob_nonce = generate_pairing_nonce().unwrap();
            let commit_bob = ControlMessage::PairingCommitment {
                version: PROTOCOL_VERSION,
                transfer_id: Uuid::new_v4(),
                commitment: compute_pairing_commitment(&bob_nonce, fp_bob),
                device_name: "Bob".to_string(),
                instance_id: bob_persistent_id,
            };
            let ((), _alice_commit) = tokio::try_join!(send_msg(&mut w, &commit_bob), recv_msg(&mut r)).unwrap();
            let reveal_bob = ControlMessage::PairingReveal {
                version: PROTOCOL_VERSION,
                transfer_id: Uuid::new_v4(),
                nonce: encode_hex(&bob_nonce),
            };
            let ((), _alice_reveal) = tokio::try_join!(send_msg(&mut w, &reveal_bob), recv_msg(&mut r)).unwrap();

            // Bob abruptly disconnects / drops connection while Alice prompt is open
            drop(r);
            drop(w);
            drop(stream_bob);
        });

        let start = std::time::Instant::now();
        let alice_res = run_pairing_session(
            stream_alice,
            "Alice",
            fp_alice,
            fp_bob,
            ekm,
            &mut store_alice,
            alice_persistent_id,
            |_prompt| async {
                tokio::time::sleep(std::time::Duration::from_secs(10)).await;
                true
            },
        )
        .await;

        task_bob.await.unwrap();

        assert_eq!(alice_res.unwrap(), PairingResult::Cancelled);
        assert!(start.elapsed() < std::time::Duration::from_secs(2), "Alice must abort promptly when peer disconnects");
        assert!(!store_alice.is_paired(fp_bob));
        drop(tmp);
    }

    #[tokio::test]
    async fn test_pairing_peer_confirms_early_while_prompt_open_buffers_and_succeeds() {
        let tmp = tempfile::tempdir().unwrap();
        let store_path_alice = tmp.path().join("store_alice.json");
        let store_path_bob = tmp.path().join("store_bob.json");
        let mut store_alice = TrustStore::load_or_create(&store_path_alice).unwrap();
        let mut store_bob = TrustStore::load_or_create(&store_path_bob).unwrap();

        let fp_alice = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
        let fp_bob = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb";
        let ekm = [63u8; 32];
        let bob_persistent_id = crate::identity::device_id::generate_persistent_device_id().unwrap();
        let alice_persistent_id = crate::identity::device_id::generate_persistent_device_id().unwrap();

        let (stream_alice, stream_bob) = duplex(16384);

        // Alice prompt is delayed by 80ms
        let task_alice = tokio::spawn(async move {
            run_pairing_session(
                stream_alice,
                "Alice",
                fp_alice,
                fp_bob,
                ekm,
                &mut store_alice,
                alice_persistent_id,
                |_prompt| async {
                    tokio::time::sleep(std::time::Duration::from_millis(80)).await;
                    true
                },
            )
            .await
            .map(|res| (res, store_alice))
        });

        // Bob confirms immediately without delay -> sends PairingConfirm early
        let task_bob = tokio::spawn(async move {
            run_pairing_session(
                stream_bob,
                "Bob",
                fp_bob,
                fp_alice,
                ekm,
                &mut store_bob,
                bob_persistent_id,
                |_prompt| async { true },
            )
            .await
            .map(|res| (res, store_bob))
        });

        let (alice_out, bob_out) = tokio::try_join!(task_alice, task_bob).unwrap();
        let (res_alice, final_store_alice) = alice_out.unwrap();
        let (res_bob, final_store_bob) = bob_out.unwrap();

        assert_eq!(res_alice, PairingResult::Success {
            peer_fingerprint: fp_bob.to_string(),
            peer_device_name: "Bob".to_string(),
        });
        assert_eq!(res_bob, PairingResult::Success {
            peer_fingerprint: fp_alice.to_string(),
            peer_device_name: "Alice".to_string(),
        });

        assert!(final_store_alice.is_paired(fp_bob));
        assert!(final_store_bob.is_paired(fp_alice));
        drop(tmp);
    }
}
