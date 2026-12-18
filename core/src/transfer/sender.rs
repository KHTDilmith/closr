#![allow(clippy::too_many_arguments)]
use crate::error::{BesideError, FileError, ProtocolError};
use crate::file_io::sanitize::sanitize_filename;
use crate::protocol::messages::{ControlMessage, FileTransferStatus, TransferDecision};
use crate::transfer::session::{read_message_with_timeout, write_message};
use crate::{
    CONTROL_READ_TIMEOUT_SECS, DEFAULT_CHUNK_SIZE, MAX_TEXT_PREVIEW_CHARS, MAX_TEXT_SIZE,
    PROTOCOL_VERSION, RESPONSE_WAIT_TIMEOUT_SECS, STALLED_STREAM_TIMEOUT_SECS,
};
use sha2::{Digest, Sha256};
use std::time::Duration;
use tokio::io::{AsyncRead, AsyncReadExt, AsyncWrite, AsyncWriteExt};
use tokio::sync::watch;
use uuid::Uuid;

/// Sends text to a connected peer.
/// Sends metadata & preview first. Content is streamed ONLY after the receiver accepts.
pub async fn send_text<S: AsyncRead + AsyncWrite + Unpin>(
    stream: &mut S,
    text: &str,
) -> Result<Uuid, BesideError> {
    let text_bytes = text.as_bytes();
    if text_bytes.len() > MAX_TEXT_SIZE {
        return Err(BesideError::Transfer(format!(
            "Text size {} bytes exceeds 1 MB cap; send as a file instead",
            text_bytes.len()
        )));
    }

    let transfer_id = Uuid::new_v4();
    let preview: String = text.chars().take(MAX_TEXT_PREVIEW_CHARS).collect();

    // 1. Send text transfer request (preview only, no content)
    let req = ControlMessage::SendTextRequest {
        version: PROTOCOL_VERSION,
        transfer_id,
        text_size: text_bytes.len() as u64,
        preview,
    };
    write_message(stream, &req).await?;

    // 2. Wait for receiver response (up to 60s)
    let resp = read_message_with_timeout(stream, RESPONSE_WAIT_TIMEOUT_SECS).await?;
    match resp {
        ControlMessage::TransferResponse {
            transfer_id: resp_id,
            decision,
            reason,
            ..
        } if resp_id == transfer_id => {
            if decision != TransferDecision::Accept {
                return Err(BesideError::Transfer(format!(
                    "Receiver declined text transfer: {:?} (reason: {:?})",
                    decision, reason
                )));
            }
        }
        other => {
            return Err(BesideError::Protocol(ProtocolError::UnexpectedMessage(
                format!("Expected TransferResponse, got {:?}", other),
            )));
        }
    }

    // 3. Receiver accepted: stream the raw text bytes
    tokio::time::timeout(Duration::from_secs(STALLED_STREAM_TIMEOUT_SECS), async {
        stream.write_all(text_bytes).await?;
        stream.flush().await?;
        Ok::<(), std::io::Error>(())
    })
    .await
    .map_err(|_| ProtocolError::StalledStream {
        timeout_secs: STALLED_STREAM_TIMEOUT_SECS,
        context: "streaming text content",
    })??;

    // 4. Await TransferAck
    let ack = read_message_with_timeout(stream, CONTROL_READ_TIMEOUT_SECS).await?;
    match ack {
        ControlMessage::TransferAck {
            transfer_id: ack_id,
            status,
            ..
        } if ack_id == transfer_id => {
            if status == "success" {
                Ok(transfer_id)
            } else {
                Err(BesideError::Transfer(format!(
                    "TransferAck returned non-success: {}",
                    status
                )))
            }
        }
        other => Err(BesideError::Protocol(ProtocolError::UnexpectedMessage(
            format!("Expected TransferAck, got {:?}", other),
        ))),
    }
}

use crate::transfer::throughput::{
    ThroughputFloorConfig, ThroughputMonitor, TransferProgressEvent,
};
use tokio::sync::mpsc::UnboundedSender;

/// Streams a file to a connected peer with bounded memory (64 KB chunks), on-the-fly hashing,
/// and a default stall timeout of 15 seconds.
pub async fn send_file<S: AsyncRead + AsyncWrite + Unpin, R: AsyncRead + Unpin>(
    stream: &mut S,
    raw_filename: &str,
    file_size: u64,
    file_reader: R,
    cancel_rx: Option<watch::Receiver<bool>>,
) -> Result<Uuid, BesideError> {
    send_file_with_stall_timeout(
        stream,
        raw_filename,
        file_size,
        file_reader,
        cancel_rx,
        Duration::from_secs(STALLED_STREAM_TIMEOUT_SECS),
    )
    .await
}

/// Streams a file to a connected peer with configurable stall timeout.
pub async fn send_file_with_stall_timeout<
    S: AsyncRead + AsyncWrite + Unpin,
    R: AsyncRead + Unpin,
>(
    stream: &mut S,
    raw_filename: &str,
    file_size: u64,
    file_reader: R,
    cancel_rx: Option<watch::Receiver<bool>>,
    stall_timeout: Duration,
) -> Result<Uuid, BesideError> {
    send_file_with_throughput_monitor(
        stream,
        raw_filename,
        file_size,
        file_reader,
        cancel_rx,
        stall_timeout,
        None,
        None,
    )
    .await
}

/// Streams a file to a connected peer with configurable stall timeout and windowed throughput floor monitoring.
pub async fn send_file_with_throughput_monitor<
    S: AsyncRead + AsyncWrite + Unpin,
    R: AsyncRead + Unpin,
>(
    stream: &mut S,
    raw_filename: &str,
    file_size: u64,
    mut file_reader: R,
    cancel_rx: Option<watch::Receiver<bool>>,
    stall_timeout: Duration,
    floor_config: Option<ThroughputFloorConfig>,
    event_tx: Option<UnboundedSender<TransferProgressEvent>>,
) -> Result<Uuid, BesideError> {
    let sanitized_name = sanitize_filename(raw_filename)?;
    let transfer_id = Uuid::new_v4();

    // 1. Send FileTransferRequest (no hash sent upfront)
    let req = ControlMessage::FileTransferRequest {
        version: PROTOCOL_VERSION,
        transfer_id,
        file_name: sanitized_name,
        file_size,
        mime_type: None,
    };
    write_message(stream, &req).await?;

    // 2. Wait for receiver response (up to 60s)
    let resp = read_message_with_timeout(stream, RESPONSE_WAIT_TIMEOUT_SECS).await?;
    match resp {
        ControlMessage::TransferResponse {
            transfer_id: resp_id,
            decision,
            reason,
            ..
        } if resp_id == transfer_id => {
            if decision != TransferDecision::Accept {
                return Err(BesideError::Transfer(format!(
                    "Receiver declined file transfer: {:?} (reason: {:?})",
                    decision, reason
                )));
            }

            if let Some(ref tx) = event_tx {
                let _ = tx.send(TransferProgressEvent::Progress {
                    bytes_transferred: 0,
                    total_bytes: file_size,
                });
            }
        }
        other => {
            return Err(BesideError::Protocol(ProtocolError::UnexpectedMessage(
                format!("Expected TransferResponse, got {:?}", other),
            )));
        }
    }

    // 3. Stream raw file bytes in bounded chunks while computing SHA-256
    let chunk_size = std::env::var("BESIDE_CHUNK_SIZE")
        .ok()
        .and_then(|s| s.parse().ok())
        .unwrap_or(DEFAULT_CHUNK_SIZE);
    let mut hasher = Sha256::new();
    let mut buf = vec![0u8; chunk_size];
    let mut remaining = file_size;
    let mut throughput_monitor = Some(ThroughputMonitor::new(file_size, floor_config));

    while remaining > 0 {
        // Check cancellation
        if let Some(ref rx) = cancel_rx {
            if *rx.borrow() {
                let cancel_msg = ControlMessage::CancelTransfer {
                    version: PROTOCOL_VERSION,
                    transfer_id,
                    reason: "user_cancelled".to_string(),
                };
                let _ = write_message(stream, &cancel_msg).await;
                return Err(BesideError::File(FileError::Cancelled("sender".into())));
            }
        }

        let to_read = std::cmp::min(remaining, buf.len() as u64) as usize;
        let n = tokio::time::timeout(stall_timeout, file_reader.read(&mut buf[..to_read]))
            .await
            .map_err(|_| ProtocolError::StalledStream {
                timeout_secs: stall_timeout.as_secs(),
                context: "reading from local file",
            })??;

        if n == 0 {
            return Err(BesideError::File(FileError::Io(std::io::Error::new(
                std::io::ErrorKind::UnexpectedEof,
                "File ended before expected size",
            ))));
        }

        let chunk = &buf[..n];
        hasher.update(chunk);

        tokio::time::timeout(stall_timeout, stream.write_all(chunk))
            .await
            .map_err(|_| ProtocolError::StalledStream {
                timeout_secs: stall_timeout.as_secs(),
                context: "writing chunk to network",
            })??;

        if let Some(ref mut monitor) = throughput_monitor {
            if let Some(event) = monitor.on_bytes_transferred(n)? {
                if let Some(ref tx) = event_tx {
                    let _ = tx.send(event);
                }
            }
        }

        remaining -= n as u64;
    }

    stream.flush().await?;

    // 4. Compute final hash and send FileTransferComplete
    let result = hasher.finalize();
    let mut sha256_final = String::with_capacity(64);
    for b in result {
        use std::fmt::Write;
        let _ = write!(&mut sha256_final, "{:02x}", b);
    }

    let complete_msg = ControlMessage::FileTransferComplete {
        version: PROTOCOL_VERSION,
        transfer_id,
        sha256_final,
    };
    write_message(stream, &complete_msg).await?;

    // 5. Await FileTransferAck
    let ack = read_message_with_timeout(stream, CONTROL_READ_TIMEOUT_SECS).await?;
    match ack {
        ControlMessage::FileTransferAck {
            transfer_id: ack_id,
            status,
            ..
        } if ack_id == transfer_id => match status {
            FileTransferStatus::Success => Ok(transfer_id),
            FileTransferStatus::HashMismatch => Err(BesideError::File(FileError::HashMismatch {
                expected: "receiver hash verification".into(),
                actual: "hash_mismatch status received".into(),
            })),
            other => Err(BesideError::Transfer(format!(
                "Transfer finished with status: {:?}",
                other
            ))),
        },
        other => Err(BesideError::Protocol(ProtocolError::UnexpectedMessage(
            format!("Expected FileTransferAck, got {:?}", other),
        ))),
    }
}

use crate::file_io::sanitize::sanitize_relative_path;
use crate::protocol::messages::{BatchFileFailure, ManifestEntry};
use std::path::PathBuf;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct BatchSendItem {
    pub relpath: String,
    pub full_path: PathBuf,
    pub size: u64,
    pub mtime: Option<u64>,
}

/// Tolerance in seconds when comparing `mtime` snapshots to avoid false positives from
/// FAT32/exFAT 2-second timestamp rounding or background cloud-sync/indexer metadata normalization.
pub const MTIME_TOLERANCE_SECS: u64 = 2;

/// Extracts `(size_bytes, mtime_unix_secs)` from `std::fs::Metadata`.
pub fn extract_metadata_size_and_mtime(meta: &std::fs::Metadata) -> (u64, Option<u64>) {
    let size = meta.len();
    let mtime = meta
        .modified()
        .ok()
        .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
        .map(|d| d.as_secs());
    (size, mtime)
}

/// Snapshots a local file's `(size, mtime)` at transfer preparation time.
pub fn snapshot_batch_send_item(
    relpath: String,
    full_path: PathBuf,
) -> Result<BatchSendItem, BesideError> {
    let meta = std::fs::metadata(&full_path)?;
    let (size, mtime) = extract_metadata_size_and_mtime(&meta);
    Ok(BatchSendItem {
        relpath,
        full_path,
        size,
        mtime,
    })
}

/// Checks whether a `std::fs::Metadata` matches the snapshotted `BatchSendItem`.
/// `size` must match strictly; if `item.mtime` is `Some`, `mtime` is compared within
/// `MTIME_TOLERANCE_SECS` (2 seconds) to prevent false failures from filesystem timestamp
/// granularity or background scanners on Windows/Android.
pub fn metadata_matches_snapshot(meta: &std::fs::Metadata, item: &BatchSendItem) -> bool {
    let (actual_size, actual_mtime) = extract_metadata_size_and_mtime(meta);
    if actual_size != item.size {
        return false;
    }
    if let Some(expected_mtime) = item.mtime {
        match actual_mtime {
            Some(actual) => {
                if actual.abs_diff(expected_mtime) > MTIME_TOLERANCE_SECS {
                    return false;
                }
            }
            None => return false,
        }
    }
    true
}

/// Re-snapshots a list of `BatchSendItem`s (e.g., before retrying a failed transfer) and returns
/// `(resnapshotted_items, modified_relpaths)` so the caller can warn the user if any files changed
/// since the initial attempt.
pub fn resnapshot_batch_send_items(
    items: &[BatchSendItem],
) -> Result<(Vec<BatchSendItem>, Vec<String>), BesideError> {
    let mut updated = Vec::with_capacity(items.len());
    let mut modified_relpaths = Vec::new();
    for item in items {
        let meta = std::fs::metadata(&item.full_path)?;
        if !metadata_matches_snapshot(&meta, item) {
            modified_relpaths.push(item.relpath.clone());
        }
        let (size, mtime) = extract_metadata_size_and_mtime(&meta);
        updated.push(BatchSendItem {
            relpath: item.relpath.clone(),
            full_path: item.full_path.clone(),
            size,
            mtime,
        });
    }
    Ok((updated, modified_relpaths))
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct BatchTransferResult {
    pub transfer_id: Uuid,
    pub total_files: u32,
    pub total_bytes: u64,
    pub succeeded_files: u32,
    pub failed_files: Vec<BatchFileFailure>,
}

/// Sends a batch of files sequentially over a single TLS connection.
/// Governed by manifest-first negotiation, single batch-level approval,
/// unified throughput floor monitoring across the entire session,
/// and per-file failure continuation.
pub async fn send_batch<S: AsyncRead + AsyncWrite + Unpin>(
    stream: &mut S,
    items: Vec<BatchSendItem>,
    cancel_rx: Option<watch::Receiver<bool>>,
) -> Result<BatchTransferResult, BesideError> {
    send_batch_with_throughput_monitor(
        stream,
        items,
        cancel_rx,
        Duration::from_secs(STALLED_STREAM_TIMEOUT_SECS),
        None,
        None,
    )
    .await
}

/// Sends a batch of files with configurable stall timeout and windowed throughput floor monitoring.
pub async fn send_batch_with_throughput_monitor<S: AsyncRead + AsyncWrite + Unpin>(
    stream: &mut S,
    items: Vec<BatchSendItem>,
    cancel_rx: Option<watch::Receiver<bool>>,
    stall_timeout: Duration,
    floor_config: Option<ThroughputFloorConfig>,
    event_tx: Option<UnboundedSender<TransferProgressEvent>>,
) -> Result<BatchTransferResult, BesideError> {
    if items.len() > crate::MAX_MANIFEST_ENTRIES {
        return Err(BesideError::Protocol(ProtocolError::InvalidFrame(format!(
            "Batch item count {} exceeds maximum allowed {}",
            items.len(),
            crate::MAX_MANIFEST_ENTRIES
        ))));
    }

    // 1. Sanitize all relative paths upfront and reject duplicate relative paths
    let mut seen_paths = std::collections::HashSet::new();
    for item in &items {
        if !seen_paths.insert(&item.relpath) {
            return Err(BesideError::Protocol(ProtocolError::InvalidFrame(format!(
                "Batch contains duplicate relative path '{}'",
                item.relpath
            ))));
        }
        sanitize_relative_path(&item.relpath)?;
    }

    let transfer_id = Uuid::new_v4();
    let total_files = items.len() as u32;
    let total_bytes: u64 = items.iter().map(|item| item.size).sum();

    let manifest_entries: Vec<ManifestEntry> = items
        .iter()
        .enumerate()
        .map(|(idx, item)| ManifestEntry {
            file_index: idx as u32,
            relpath: item.relpath.clone(),
            size: item.size,
            mtime: item.mtime,
        })
        .collect();

    // 2. Send manifest-first BatchTransferRequest
    let req = ControlMessage::BatchTransferRequest {
        version: PROTOCOL_VERSION,
        transfer_id,
        total_files,
        total_bytes,
        files: manifest_entries,
    };
    let t_manifest_start = std::time::Instant::now();
    write_message(stream, &req).await?;

    // 3. Wait for receiver's batch-level decision (up to 60s)
    let resp = read_message_with_timeout(stream, RESPONSE_WAIT_TIMEOUT_SECS).await?;
    let manifest_exchange_ms = t_manifest_start.elapsed().as_secs_f64() * 1000.0;
    eprintln!("[TIMING] manifest_exchange_ms={:.2}", manifest_exchange_ms);
    match resp {
        ControlMessage::TransferResponse {
            transfer_id: resp_id,
            decision,
            reason,
            ..
        } if resp_id == transfer_id => {
            if decision != TransferDecision::Accept {
                return Err(BesideError::Transfer(format!(
                    "Receiver declined batch transfer: {:?} (reason: {:?})",
                    decision, reason
                )));
            }

            if let Some(ref tx) = event_tx {
                let _ = tx.send(TransferProgressEvent::Progress {
                    bytes_transferred: 0,
                    total_bytes,
                });
            }
        }
        other => {
            return Err(BesideError::Protocol(ProtocolError::UnexpectedMessage(
                format!("Expected TransferResponse, got {:?}", other),
            )));
        }
    }

    // 4. Initialize ThroughputMonitor ONCE for the entire batch session
    let mut throughput_monitor = Some(ThroughputMonitor::new(total_bytes, floor_config));
    let mut succeeded_files = 0u32;
    let mut failed_files = Vec::new();
    let mut last_file_chunk_flushed: Option<std::time::Instant> = None;
    let chunk_size = std::env::var("BESIDE_CHUNK_SIZE")
        .ok()
        .and_then(|s| s.parse().ok())
        .unwrap_or(DEFAULT_CHUNK_SIZE);
    let mut buf = vec![0u8; chunk_size];

    // 5. Stream files sequentially over the same TLS connection
    for (idx, item) in items.iter().enumerate() {
        let file_index = idx as u32;

        // Check cancellation before file
        if let Some(ref rx) = cancel_rx {
            if *rx.borrow() {
                let cancel_msg = ControlMessage::CancelTransfer {
                    version: PROTOCOL_VERSION,
                    transfer_id,
                    reason: "sender_cancelled".to_string(),
                };
                let _ = write_message(stream, &cancel_msg).await;
                return Err(BesideError::File(FileError::Cancelled("sender".into())));
            }
        }

        // Attempt to open the local file first
        let mut file = match tokio::fs::File::open(&item.full_path).await {
            Ok(f) => f,
            Err(e) => {
                let err_str = format!("Cannot open file: {}", e);
                failed_files.push(BatchFileFailure {
                    file_index,
                    relpath: item.relpath.clone(),
                    error: err_str.clone(),
                });
                let skip_msg = ControlMessage::BatchFileSkip {
                    version: PROTOCOL_VERSION,
                    transfer_id,
                    file_index,
                    relpath: item.relpath.clone(),
                    reason: err_str,
                };
                write_message(stream, &skip_msg).await?;
                continue;
            }
        };

        // Pre-header snapshot check: verify file size/mtime has not changed since manifest snapshot
        if let Ok(pre_meta) = file.metadata().await {
            if !metadata_matches_snapshot(&pre_meta, item) {
                let err_str = "Local file was modified before transfer started".to_string();
                failed_files.push(BatchFileFailure {
                    file_index,
                    relpath: item.relpath.clone(),
                    error: err_str.clone(),
                });
                let skip_msg = ControlMessage::BatchFileSkip {
                    version: PROTOCOL_VERSION,
                    transfer_id,
                    file_index,
                    relpath: item.relpath.clone(),
                    reason: err_str,
                };
                write_message(stream, &skip_msg).await?;
                continue;
            }
        }

        // File opened successfully: send BatchFileHeader
        let header = ControlMessage::BatchFileHeader {
            version: PROTOCOL_VERSION,
            transfer_id,
            file_index,
            relpath: item.relpath.clone(),
            file_size: item.size,
            mtime: item.mtime,
        };
        write_message(stream, &header).await?;
        let t_hdr_sent = std::time::Instant::now();
        if let Some(prev_chunk) = last_file_chunk_flushed {
            let sender_prep_ms = t_hdr_sent.duration_since(prev_chunk).as_secs_f64() * 1000.0;
            println!(
                "[GAP_SENDER_PREP] file_idx: {}, sender_prep_ms: {:.3}",
                file_index, sender_prep_ms
            );
        }

        let mut hasher = Sha256::new();
        let mut remaining = item.size;
        let mut file_read_err = false;

        while remaining > 0 {
            // Cancellation check during streaming
            if let Some(ref rx) = cancel_rx {
                if *rx.borrow() {
                    let cancel_msg = ControlMessage::CancelTransfer {
                        version: PROTOCOL_VERSION,
                        transfer_id,
                        reason: "sender_cancelled".to_string(),
                    };
                    let _ = write_message(stream, &cancel_msg).await;
                    return Err(BesideError::File(FileError::Cancelled("sender".into())));
                }
            }

            let to_read = std::cmp::min(remaining, buf.len() as u64) as usize;
            let n = match tokio::time::timeout(stall_timeout, file.read(&mut buf[..to_read])).await
            {
                Ok(Ok(n)) if n > 0 => n,
                _ => {
                    file_read_err = true;
                    break;
                }
            };

            let chunk = &buf[..n];
            hasher.update(chunk);

            tokio::time::timeout(stall_timeout, stream.write_all(chunk))
                .await
                .map_err(|_| ProtocolError::StalledStream {
                    timeout_secs: stall_timeout.as_secs(),
                    context: "writing batch file chunk to network",
                })??;

            if let Some(ref mut monitor) = throughput_monitor {
                if let Some(event) = monitor.on_bytes_transferred(n)? {
                    if let Some(ref tx) = event_tx {
                        let _ = tx.send(event);
                    }
                }
            }

            remaining -= n as u64;
        }

        stream.flush().await?;

        if file_read_err {
            failed_files.push(BatchFileFailure {
                file_index,
                relpath: item.relpath.clone(),
                error: "I/O error reading local file".to_string(),
            });
            // Pad remaining bytes with zeros to keep the TLS stream framed
            let zeros = vec![0u8; std::cmp::min(remaining as usize, DEFAULT_CHUNK_SIZE)];
            while remaining > 0 {
                let to_write = std::cmp::min(remaining as usize, zeros.len());
                let _ = stream.write_all(&zeros[..to_write]).await;
                remaining -= to_write as u64;
            }
            let _ = stream.flush().await;

            let complete_msg = ControlMessage::FileTransferComplete {
                version: PROTOCOL_VERSION,
                transfer_id,
                sha256_final: "ERROR_HASH_READ_FAILED".to_string(),
            };
            write_message(stream, &complete_msg).await?;
            let _ = read_message_with_timeout(stream, CONTROL_READ_TIMEOUT_SECS).await;
            continue;
        }

        // Post-read mid-send modification check: if the local file grew, shrank, or mutated
        // while being read, fail this file cleanly so the receiver discards the .part file.
        if let Ok(post_meta) = file.metadata().await {
            if !metadata_matches_snapshot(&post_meta, item) {
                failed_files.push(BatchFileFailure {
                    file_index,
                    relpath: item.relpath.clone(),
                    error: "Local file was modified during transfer".to_string(),
                });
                let complete_msg = ControlMessage::FileTransferComplete {
                    version: PROTOCOL_VERSION,
                    transfer_id,
                    sha256_final: "ERROR_FILE_MODIFIED_MID_SEND".to_string(),
                };
                write_message(stream, &complete_msg).await?;
                let _ = read_message_with_timeout(stream, CONTROL_READ_TIMEOUT_SECS).await;
                continue;
            }
        }

        // Finalize SHA-256
        let result = hasher.finalize();
        let mut sha256_final = String::with_capacity(64);
        for b in result {
            use std::fmt::Write;
            let _ = write!(&mut sha256_final, "{:02x}", b);
        }

        let complete_msg = ControlMessage::FileTransferComplete {
            version: PROTOCOL_VERSION,
            transfer_id,
            sha256_final,
        };
        let t_chunk_flushed = std::time::Instant::now();
        write_message(stream, &complete_msg).await?;
        let t_complete_sent = std::time::Instant::now();

        // Await per-file FileTransferAck
        let ack = read_message_with_timeout(stream, CONTROL_READ_TIMEOUT_SECS).await?;
        let t_ack_received = std::time::Instant::now();

        let complete_to_ack_ms =
            t_ack_received.duration_since(t_complete_sent).as_secs_f64() * 1000.0;
        let flush_to_complete_ms = t_complete_sent
            .duration_since(t_chunk_flushed)
            .as_secs_f64()
            * 1000.0;
        println!("[GAP_SENDER_ROUNDTRIP] file_idx: {}, complete_to_ack_ms: {:.3}, flush_to_complete_ms: {:.3}", 
            file_index, complete_to_ack_ms, flush_to_complete_ms);
        last_file_chunk_flushed = Some(t_ack_received);
        match ack {
            ControlMessage::FileTransferAck {
                transfer_id: ack_id,
                status,
                ..
            } if ack_id == transfer_id => match status {
                FileTransferStatus::Success => {
                    succeeded_files += 1;
                }
                other => {
                    failed_files.push(BatchFileFailure {
                        file_index,
                        relpath: item.relpath.clone(),
                        error: format!("{:?}", other),
                    });
                }
            },
            other => {
                return Err(BesideError::Protocol(ProtocolError::UnexpectedMessage(
                    format!("Expected FileTransferAck, got {:?}", other),
                )));
            }
        }
    }

    // 6. Send BatchTransferSummary
    let summary = ControlMessage::BatchTransferSummary {
        version: PROTOCOL_VERSION,
        transfer_id,
        succeeded_files,
        failed_files: failed_files.clone(),
    };
    write_message(stream, &summary).await?;

    // 7. Await BatchTransferAck
    let ack = read_message_with_timeout(stream, CONTROL_READ_TIMEOUT_SECS).await?;
    match ack {
        ControlMessage::BatchTransferAck {
            transfer_id: ack_id,
            status,
            ..
        } if ack_id == transfer_id => {
            if status == "success" {
                Ok(BatchTransferResult {
                    transfer_id,
                    total_files,
                    total_bytes,
                    succeeded_files,
                    failed_files,
                })
            } else {
                Err(BesideError::Transfer(format!(
                    "BatchTransferAck returned non-success: {}",
                    status
                )))
            }
        }
        other => Err(BesideError::Protocol(ProtocolError::UnexpectedMessage(
            format!("Expected BatchTransferAck, got {:?}", other),
        ))),
    }
}
