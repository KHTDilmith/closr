use beside_core::protocol::messages::{ControlMessage, ManifestEntry, TransferDecision};
use beside_core::PROTOCOL_VERSION;
use proptest::prelude::*;
use uuid::Uuid;

fn proptest_config() -> ProptestConfig {
    let cases = std::env::var("BESIDE_PROPTEST_CASES")
        .or_else(|_| std::env::var("PROPTEST_CASES"))
        .ok()
        .and_then(|s| s.parse().ok())
        .unwrap_or(1000);

    ProptestConfig {
        cases,
        failure_persistence: None,
        ..ProptestConfig::default()
    }
}

fn arbitrary_uuid() -> impl Strategy<Value = Uuid> {
    any::<[u8; 16]>().prop_map(Uuid::from_bytes)
}

fn arbitrary_valid_control_message() -> impl Strategy<Value = ControlMessage> {
    prop_oneof![
        // SessionInit
        (any::<String>(), arbitrary_uuid()).prop_map(|(name, id)| {
            ControlMessage::SessionInit {
                version: PROTOCOL_VERSION,
                device_name: name,
                instance_id: id,
            }
        }),
        // SessionAck
        (any::<String>(), arbitrary_uuid(), any::<String>()).prop_map(|(name, id, status)| {
            ControlMessage::SessionAck {
                version: PROTOCOL_VERSION,
                device_name: name,
                instance_id: id,
                status,
            }
        }),
        // PairingCommitment
        (
            arbitrary_uuid(),
            any::<String>(),
            any::<String>(),
            arbitrary_uuid()
        )
            .prop_map(|(tid, commit, name, iid)| {
                ControlMessage::PairingCommitment {
                    version: PROTOCOL_VERSION,
                    transfer_id: tid,
                    commitment: commit,
                    device_name: name,
                    instance_id: iid,
                }
            }),
        // PairingReveal
        (arbitrary_uuid(), any::<String>()).prop_map(|(tid, nonce)| {
            ControlMessage::PairingReveal {
                version: PROTOCOL_VERSION,
                transfer_id: tid,
                nonce,
            }
        }),
        // PairingConfirm
        (arbitrary_uuid(), any::<bool>()).prop_map(|(tid, confirmed)| {
            ControlMessage::PairingConfirm {
                version: PROTOCOL_VERSION,
                transfer_id: tid,
                user_confirmed: confirmed,
            }
        }),
        // SendTextRequest
        (arbitrary_uuid(), 0u64..1024, "[a-zA-Z0-9 ]{0,100}").prop_map(|(tid, size, prev)| {
            ControlMessage::SendTextRequest {
                version: PROTOCOL_VERSION,
                transfer_id: tid,
                text_size: size,
                preview: prev,
            }
        }),
        // TransferResponse
        (
            arbitrary_uuid(),
            prop_oneof![
                Just(TransferDecision::Accept),
                Just(TransferDecision::Decline),
                Just(TransferDecision::InsufficientStorage),
                Just(TransferDecision::Busy),
            ],
            prop::option::of("[a-zA-Z0-9 ]{0,50}")
        )
            .prop_map(|(tid, decision, reason)| {
                ControlMessage::TransferResponse {
                    version: PROTOCOL_VERSION,
                    transfer_id: tid,
                    decision,
                    reason,
                }
            }),
        // FileTransferRequest
        (arbitrary_uuid(), "[a-zA-Z0-9_.-]{1,50}", 0u64..100_000_000).prop_map(
            |(tid, name, size)| {
                ControlMessage::FileTransferRequest {
                    version: PROTOCOL_VERSION,
                    transfer_id: tid,
                    file_name: name,
                    file_size: size,
                    mime_type: None,
                }
            }
        ),
        // BatchTransferRequest
        (
            arbitrary_uuid(),
            prop::collection::vec((0u32..100, "[a-zA-Z0-9_/.-]{1,30}", 0u64..10_000), 1..10)
        )
            .prop_map(|(tid, raw_entries)| {
                let files: Vec<ManifestEntry> = raw_entries
                    .into_iter()
                    .enumerate()
                    .map(|(idx, (_, relpath, size))| ManifestEntry {
                        file_index: idx as u32,
                        relpath,
                        size,
                        mtime: Some(1700000000 + idx as u64),
                    })
                    .collect();
                let total_files = files.len() as u32;
                let total_bytes = files.iter().map(|f| f.size).sum();
                ControlMessage::BatchTransferRequest {
                    version: PROTOCOL_VERSION,
                    transfer_id: tid,
                    total_files,
                    total_bytes,
                    files,
                }
            }),
        // BatchFileHeader
        (
            arbitrary_uuid(),
            0u32..50,
            "[a-zA-Z0-9_/.-]{1,30}",
            0u64..1_000_000
        )
            .prop_map(|(tid, idx, rel, size)| {
                ControlMessage::BatchFileHeader {
                    version: PROTOCOL_VERSION,
                    transfer_id: tid,
                    file_index: idx,
                    relpath: rel,
                    file_size: size,
                    mtime: Some(1700000000),
                }
            }),
        // BatchTransferSummary
        (arbitrary_uuid(), 0u32..100).prop_map(|(tid, succ)| {
            ControlMessage::BatchTransferSummary {
                version: PROTOCOL_VERSION,
                transfer_id: tid,
                succeeded_files: succ,
                failed_files: vec![],
            }
        }),
        // CancelTransfer
        (arbitrary_uuid(), any::<String>()).prop_map(|(tid, reason)| {
            ControlMessage::CancelTransfer {
                version: PROTOCOL_VERSION,
                transfer_id: tid,
                reason,
            }
        }),
    ]
}

proptest! {
    #![proptest_config(proptest_config())]

    #[test]
    fn prop_decoder_arbitrary_bytes_never_panics(bytes in prop::collection::vec(any::<u8>(), 0..2048)) {
        // Invariant: Arbitrary bytes into ControlMessage::deserialize never panics, never hangs
        let _ = ControlMessage::deserialize(&bytes);
    }

    #[test]
    fn prop_valid_messages_roundtrip(msg in arbitrary_valid_control_message()) {
        let serialized = msg.serialize().expect("serialize valid message");
        let decoded = ControlMessage::deserialize(&serialized).expect("deserialize valid message");
        prop_assert_eq!(msg, decoded, "Decoded message does not equal original");
    }

    #[test]
    fn prop_mutated_messages_bit_flips_never_panic(
        msg in arbitrary_valid_control_message(),
        mutation_index in 0usize..100,
        flip_mask in 1u8..=255,
    ) {
        let mut serialized = msg.serialize().expect("serialize");
        if !serialized.is_empty() {
            let idx = mutation_index % serialized.len();
            serialized[idx] ^= flip_mask;
            // Invariant: bit-flipped message never panics or hangs
            let _ = ControlMessage::deserialize(&serialized);
        }
    }

    #[test]
    fn prop_mutated_messages_truncation_never_panics(
        msg in arbitrary_valid_control_message(),
        trunc_percent in 0usize..100,
    ) {
        let serialized = msg.serialize().expect("serialize");
        let trunc_len = (serialized.len() * trunc_percent) / 100;
        let truncated = &serialized[..trunc_len];
        // Invariant: truncated message returns Err or Ok, never panics
        let _ = ControlMessage::deserialize(truncated);
    }

    #[test]
    fn prop_mutated_messages_insertions_never_panic(
        msg in arbitrary_valid_control_message(),
        insert_pos in 0usize..100,
        extra_bytes in prop::collection::vec(any::<u8>(), 1..32),
    ) {
        let mut serialized = msg.serialize().expect("serialize");
        let pos = insert_pos % (serialized.len() + 1);
        serialized.splice(pos..pos, extra_bytes);
        // Invariant: inserted bytes never cause panic
        let _ = ControlMessage::deserialize(&serialized);
    }

    #[test]
    fn prop_unknown_fields_always_rejected(
        msg in arbitrary_valid_control_message(),
        unknown_key in "[a-z_]{3,12}",
        unknown_val in any::<u64>(),
    ) {
        let serialized = msg.serialize().expect("serialize");
        if let Ok(mut json_val) = serde_json::from_slice::<serde_json::Value>(&serialized) {
            if let Some(obj) = json_val.as_object_mut() {
                // Ensure key doesn't clash with existing field
                let key = format!("adversarial_injected_{}", unknown_key);
                obj.insert(key, serde_json::Value::Number(unknown_val.into()));
                let mutated_bytes = serde_json::to_vec(&json_val).expect("to_vec");
                let result = ControlMessage::deserialize(&mutated_bytes);
                prop_assert!(
                    result.is_err(),
                    "Deserializer accepted injected unknown field: {:?}",
                    result
                );
            }
        }
    }

    #[test]
    fn prop_trailing_bytes_always_rejected(
        msg in arbitrary_valid_control_message(),
        trailing in prop::collection::vec(any::<u8>(), 1..16),
    ) {
        let mut serialized = msg.serialize().expect("serialize");
        // Ensure trailing byte is not ASCII whitespace which serde might legitimately skip
        let non_ws = trailing.iter().any(|&b| !matches!(b, b' ' | b'\t' | b'\r' | b'\n'));
        if non_ws {
            serialized.extend_from_slice(&trailing);
            let result = ControlMessage::deserialize(&serialized);
            prop_assert!(
                result.is_err(),
                "Deserializer accepted non-whitespace trailing bytes"
            );
        }
    }

    #[test]
    fn prop_duplicate_keys_always_rejected(
        msg in arbitrary_valid_control_message(),
    ) {
        let serialized = msg.serialize().expect("serialize");
        // Inject duplicate "version": 2 into the raw JSON
        if let Ok(s) = std::str::from_utf8(&serialized) {
            if let Some(rest) = s.strip_prefix('{') {
                let duplicate_json = format!("{{\"version\":{},{}", PROTOCOL_VERSION, rest);
                let result = ControlMessage::deserialize(duplicate_json.as_bytes());
                prop_assert!(
                    result.is_err(),
                    "Deserializer accepted duplicate JSON object key"
                );
            }
        }
    }
}
