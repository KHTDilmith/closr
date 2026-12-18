use crate::error::ProtocolError;
use crate::{MAX_TEXT_PREVIEW_CHARS, MAX_TEXT_SIZE, PROTOCOL_VERSION};
use serde::{Deserialize, Serialize};
use uuid::Uuid;

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum TransferDecision {
    Accept,
    Decline,
    InsufficientStorage,
    Busy,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum FileTransferStatus {
    Success,
    HashMismatch,
    IoError,
    Cancelled,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct ManifestEntry {
    pub file_index: u32,
    pub relpath: String,
    pub size: u64,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub mtime: Option<u64>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct BatchFileFailure {
    pub file_index: u32,
    pub relpath: String,
    pub error: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case", deny_unknown_fields)]
pub enum ControlMessage {
    // Session setup
    SessionInit {
        version: u32,
        device_name: String,
        instance_id: Uuid,
    },
    SessionAck {
        version: u32,
        device_name: String,
        instance_id: Uuid,
        status: String,
    },

    // Pairing (ALPN beside-pair/1 only)
    PairingCommitment {
        version: u32,
        transfer_id: Uuid,
        commitment: String,
        device_name: String,
        instance_id: Uuid,
    },
    PairingReveal {
        version: u32,
        transfer_id: Uuid,
        nonce: String,
    },
    PairingConfirm {
        version: u32,
        transfer_id: Uuid,
        user_confirmed: bool,
    },
    PairingAck {
        version: u32,
        transfer_id: Uuid,
        status: String,
    },

    // Text Transfer
    SendTextRequest {
        version: u32,
        transfer_id: Uuid,
        text_size: u64,
        preview: String,
    },
    TransferResponse {
        version: u32,
        transfer_id: Uuid,
        decision: TransferDecision,
        #[serde(skip_serializing_if = "Option::is_none")]
        reason: Option<String>,
    },
    TransferAck {
        version: u32,
        transfer_id: Uuid,
        status: String,
    },

    // Single File Transfer (v1 / v2 compatible)
    FileTransferRequest {
        version: u32,
        transfer_id: Uuid,
        file_name: String,
        file_size: u64,
        #[serde(skip_serializing_if = "Option::is_none")]
        mime_type: Option<String>,
    },
    FileTransferComplete {
        version: u32,
        transfer_id: Uuid,
        sha256_final: String,
    },
    FileTransferAck {
        version: u32,
        transfer_id: Uuid,
        status: FileTransferStatus,
    },

    // Batch Session (v2)
    BatchTransferRequest {
        version: u32,
        transfer_id: Uuid,
        total_files: u32,
        total_bytes: u64,
        files: Vec<ManifestEntry>,
    },
    BatchFileHeader {
        version: u32,
        transfer_id: Uuid,
        file_index: u32,
        relpath: String,
        file_size: u64,
        #[serde(skip_serializing_if = "Option::is_none")]
        mtime: Option<u64>,
    },
    BatchFileSkip {
        version: u32,
        transfer_id: Uuid,
        file_index: u32,
        relpath: String,
        reason: String,
    },
    BatchTransferSummary {
        version: u32,
        transfer_id: Uuid,
        succeeded_files: u32,
        failed_files: Vec<BatchFileFailure>,
    },
    BatchTransferAck {
        version: u32,
        transfer_id: Uuid,
        status: String,
    },

    // Cancellation & Error
    CancelTransfer {
        version: u32,
        transfer_id: Uuid,
        reason: String,
    },
    ProtocolError {
        version: u32,
        code: String,
        message: String,
    },
}

impl ControlMessage {
    pub fn version(&self) -> u32 {
        match self {
            ControlMessage::SessionInit { version, .. } => *version,
            ControlMessage::SessionAck { version, .. } => *version,
            ControlMessage::PairingCommitment { version, .. } => *version,
            ControlMessage::PairingReveal { version, .. } => *version,
            ControlMessage::PairingConfirm { version, .. } => *version,
            ControlMessage::PairingAck { version, .. } => *version,
            ControlMessage::SendTextRequest { version, .. } => *version,
            ControlMessage::TransferResponse { version, .. } => *version,
            ControlMessage::TransferAck { version, .. } => *version,
            ControlMessage::FileTransferRequest { version, .. } => *version,
            ControlMessage::FileTransferComplete { version, .. } => *version,
            ControlMessage::FileTransferAck { version, .. } => *version,
            ControlMessage::BatchTransferRequest { version, .. } => *version,
            ControlMessage::BatchFileHeader { version, .. } => *version,
            ControlMessage::BatchFileSkip { version, .. } => *version,
            ControlMessage::BatchTransferSummary { version, .. } => *version,
            ControlMessage::BatchTransferAck { version, .. } => *version,
            ControlMessage::CancelTransfer { version, .. } => *version,
            ControlMessage::ProtocolError { version, .. } => *version,
        }
    }

    pub fn is_pairing_message(&self) -> bool {
        matches!(
            self,
            ControlMessage::PairingCommitment { .. }
                | ControlMessage::PairingReveal { .. }
                | ControlMessage::PairingConfirm { .. }
                | ControlMessage::PairingAck { .. }
                | ControlMessage::CancelTransfer { .. }
                | ControlMessage::ProtocolError { .. }
        )
    }

    pub fn is_transfer_message(&self) -> bool {
        matches!(
            self,
            ControlMessage::SessionInit { .. }
                | ControlMessage::SessionAck { .. }
                | ControlMessage::SendTextRequest { .. }
                | ControlMessage::TransferResponse { .. }
                | ControlMessage::TransferAck { .. }
                | ControlMessage::FileTransferRequest { .. }
                | ControlMessage::FileTransferComplete { .. }
                | ControlMessage::FileTransferAck { .. }
                | ControlMessage::BatchTransferRequest { .. }
                | ControlMessage::BatchFileHeader { .. }
                | ControlMessage::BatchFileSkip { .. }
                | ControlMessage::BatchTransferSummary { .. }
                | ControlMessage::BatchTransferAck { .. }
                | ControlMessage::CancelTransfer { .. }
                | ControlMessage::ProtocolError { .. }
        )
    }

    pub fn serialize(&self) -> Result<Vec<u8>, ProtocolError> {
        serde_json::to_vec(self).map_err(ProtocolError::from)
    }

    pub fn deserialize(bytes: &[u8]) -> Result<Self, ProtocolError> {
        // 1. Enforce no duplicate keys across any JSON object in the input
        let mut de_dups = serde_json::Deserializer::from_slice(bytes);
        NoDuplicateKeys::deserialize(&mut de_dups).map_err(ProtocolError::from)?;

        // 2. Deserialize ControlMessage with deny_unknown_fields and reject trailing bytes
        let mut de = serde_json::Deserializer::from_slice(bytes);
        let msg: ControlMessage = serde::Deserialize::deserialize(&mut de)?;
        de.end().map_err(ProtocolError::from)?;

        if msg.version() != PROTOCOL_VERSION {
            return Err(ProtocolError::VersionMismatch {
                expected: PROTOCOL_VERSION,
                got: msg.version(),
            });
        }
        msg.validate()?;
        Ok(msg)
    }

    pub fn validate(&self) -> Result<(), ProtocolError> {
        match self {
            ControlMessage::SendTextRequest {
                text_size, preview, ..
            } => {
                if *text_size > MAX_TEXT_SIZE as u64 {
                    return Err(ProtocolError::InvalidFrame(format!(
                        "Text size {} exceeds max {}",
                        text_size, MAX_TEXT_SIZE
                    )));
                }
                if preview.chars().count() > MAX_TEXT_PREVIEW_CHARS {
                    return Err(ProtocolError::InvalidFrame(format!(
                        "Text preview exceeds {} chars",
                        MAX_TEXT_PREVIEW_CHARS
                    )));
                }
            }
            ControlMessage::FileTransferRequest { file_name, .. } => {
                if file_name.len() > crate::MAX_FILENAME_BYTES {
                    return Err(ProtocolError::InvalidFrame(format!(
                        "Filename exceeds {} bytes",
                        crate::MAX_FILENAME_BYTES
                    )));
                }
            }
            ControlMessage::BatchTransferRequest {
                total_files,
                total_bytes,
                files,
                ..
            } => {
                if files.len() > crate::MAX_MANIFEST_ENTRIES {
                    return Err(ProtocolError::InvalidFrame(format!(
                        "Manifest entry count {} exceeds max {}",
                        files.len(),
                        crate::MAX_MANIFEST_ENTRIES
                    )));
                }
                if *total_files != files.len() as u32 {
                    return Err(ProtocolError::InvalidFrame(format!(
                        "Manifest total_files {} does not match entries len {}",
                        total_files,
                        files.len()
                    )));
                }
                let calc_bytes: u64 = files.iter().map(|f| f.size).sum();
                if *total_bytes != calc_bytes {
                    return Err(ProtocolError::InvalidFrame(format!(
                        "Manifest total_bytes {} does not match sum of file sizes {}",
                        total_bytes, calc_bytes
                    )));
                }
            }
            ControlMessage::BatchFileHeader { relpath, .. } if relpath.is_empty() => {
                return Err(ProtocolError::InvalidFrame(
                    "BatchFileHeader relpath cannot be empty".to_string(),
                ));
            }
            ControlMessage::BatchFileHeader { .. } => {}
            _ => {}
        }
        Ok(())
    }
}

/// Visitor that recursively checks that no JSON object contains duplicate keys.
struct NoDuplicateKeys;

impl<'de> serde::de::Deserialize<'de> for NoDuplicateKeys {
    fn deserialize<D>(deserializer: D) -> Result<Self, D::Error>
    where
        D: serde::de::Deserializer<'de>,
    {
        struct ValueVisitor;

        impl<'de> serde::de::Visitor<'de> for ValueVisitor {
            type Value = NoDuplicateKeys;

            fn expecting(&self, formatter: &mut std::fmt::Formatter) -> std::fmt::Result {
                formatter.write_str("any valid JSON value without duplicate keys")
            }

            fn visit_bool<E>(self, _v: bool) -> Result<Self::Value, E> {
                Ok(NoDuplicateKeys)
            }
            fn visit_i64<E>(self, _v: i64) -> Result<Self::Value, E> {
                Ok(NoDuplicateKeys)
            }
            fn visit_u64<E>(self, _v: u64) -> Result<Self::Value, E> {
                Ok(NoDuplicateKeys)
            }
            fn visit_f64<E>(self, _v: f64) -> Result<Self::Value, E> {
                Ok(NoDuplicateKeys)
            }
            fn visit_str<E>(self, _v: &str) -> Result<Self::Value, E> {
                Ok(NoDuplicateKeys)
            }
            fn visit_string<E>(self, _v: String) -> Result<Self::Value, E> {
                Ok(NoDuplicateKeys)
            }
            fn visit_none<E>(self) -> Result<Self::Value, E> {
                Ok(NoDuplicateKeys)
            }
            fn visit_some<D>(self, deserializer: D) -> Result<Self::Value, D::Error>
            where
                D: serde::de::Deserializer<'de>,
            {
                NoDuplicateKeys::deserialize(deserializer)
            }
            fn visit_unit<E>(self) -> Result<Self::Value, E> {
                Ok(NoDuplicateKeys)
            }

            fn visit_seq<A>(self, mut seq: A) -> Result<Self::Value, A::Error>
            where
                A: serde::de::SeqAccess<'de>,
            {
                while let Some(NoDuplicateKeys) = seq.next_element()? {}
                Ok(NoDuplicateKeys)
            }

            fn visit_map<A>(self, mut map: A) -> Result<Self::Value, A::Error>
            where
                A: serde::de::MapAccess<'de>,
            {
                let mut seen_keys = std::collections::HashSet::new();
                while let Some(key) = map.next_key::<String>()? {
                    if !seen_keys.insert(key.clone()) {
                        return Err(serde::de::Error::custom(format!(
                            "Duplicate key '{}' in JSON object",
                            key
                        )));
                    }
                    let NoDuplicateKeys = map.next_value()?;
                }
                Ok(NoDuplicateKeys)
            }
        }

        deserializer.deserialize_any(ValueVisitor)
    }
}
