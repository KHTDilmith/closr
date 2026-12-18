#![allow(clippy::too_many_arguments)]
use crate::error::{BesideError, FileError, ProtocolError};
use crate::file_io::sanitize::sanitize_filename;
use crate::file_io::writer::PartFileWriter;
use crate::protocol::messages::{ControlMessage, FileTransferStatus, TransferDecision};
use crate::transfer::session::{read_message_with_timeout, write_message};
use crate::{
    CONTROL_READ_TIMEOUT_SECS, DEFAULT_CHUNK_SIZE, MAX_TEXT_SIZE, PROTOCOL_VERSION,
    STALLED_STREAM_TIMEOUT_SECS,
};
use std::path::{Path, PathBuf};
use std::time::Duration;
use tokio::io::{AsyncRead, AsyncReadExt, AsyncWrite};
use tokio::sync::watch;
use uuid::Uuid;

/// Receives text from a sender.
/// Evaluates approval before reading any content.
pub async fn receive_text<S: AsyncRead + AsyncWrite + Unpin, F>(
    stream: &mut S,
    approve: F,
) -> Result<Option<String>, BesideError>
where
    F: FnOnce(Uuid, u64, &str) -> TransferDecision,
{
    // 1. Read SendTextRequest
    let req = read_message_with_timeout(stream, CONTROL_READ_TIMEOUT_SECS).await?;
    let (transfer_id, text_size, preview) = match req {
        ControlMessage::SendTextRequest {
            transfer_id,
            text_size,
            preview,
            ..
        } => (transfer_id, text_size, preview),
        other => {
            return Err(BesideError::Protocol(ProtocolError::UnexpectedMessage(
                format!("Expected SendTextRequest, got {:?}", other),
            )));
        }
    };

    if text_size > MAX_TEXT_SIZE as u64 {
        let resp = ControlMessage::TransferResponse {
            version: PROTOCOL_VERSION,
            transfer_id,
            decision: TransferDecision::Decline,
            reason: Some("Text exceeds 1 MB limit".to_string()),
        };
        write_message(stream, &resp).await?;
        return Err(BesideError::Transfer("Text exceeds 1 MB limit".to_string()));
    }

    // 2. Evaluate approval
    let decision = approve(transfer_id, text_size, &preview);
    let resp = ControlMessage::TransferResponse {
        version: PROTOCOL_VERSION,
        transfer_id,
        decision: decision.clone(),
        reason: None,
    };
    write_message(stream, &resp).await?;

    if decision != TransferDecision::Accept {
        return Ok(None);
    }

    // 3. Read raw text stream
    let mut buf = vec![0u8; text_size as usize];
    tokio::time::timeout(
        Duration::from_secs(STALLED_STREAM_TIMEOUT_SECS),
        stream.read_exact(&mut buf),
    )
    .await
    .map_err(|_| ProtocolError::StalledStream {
        timeout_secs: STALLED_STREAM_TIMEOUT_SECS,
        context: "reading streamed text",
    })??;

    let text = String::from_utf8(buf).map_err(|_| ProtocolError::InvalidUtf8)?;

    // 4. Send TransferAck
    let ack = ControlMessage::TransferAck {
        version: PROTOCOL_VERSION,
        transfer_id,
        status: "success".to_string(),
    };
    write_message(stream, &ack).await?;

    Ok(Some(text))
}

use crate::transfer::throughput::{
    ThroughputFloorConfig, ThroughputMonitor, TransferProgressEvent,
};
use tokio::sync::mpsc::UnboundedSender;

/// Receives a file from a sender with default stall timeout of 15 seconds.
pub async fn receive_file<S: AsyncRead + AsyncWrite + Unpin, F>(
    stream: &mut S,
    dest_dir: &Path,
    available_storage_bytes: u64,
    approve: F,
    cancel_rx: Option<watch::Receiver<bool>>,
) -> Result<Option<PathBuf>, BesideError>
where
    F: FnOnce(Uuid, &str, u64) -> TransferDecision,
{
    receive_file_with_stall_timeout(
        stream,
        dest_dir,
        available_storage_bytes,
        approve,
        cancel_rx,
        Duration::from_secs(STALLED_STREAM_TIMEOUT_SECS),
    )
    .await
}

/// Receives a file from a sender with configurable stall timeout.
/// Sanitizes filename, checks available storage, streams into .part, verifies SHA-256,
/// and atomically renames using create_new collision handling.
pub async fn receive_file_with_stall_timeout<S: AsyncRead + AsyncWrite + Unpin, F>(
    stream: &mut S,
    dest_dir: &Path,
    available_storage_bytes: u64,
    approve: F,
    cancel_rx: Option<watch::Receiver<bool>>,
    stall_timeout: Duration,
) -> Result<Option<PathBuf>, BesideError>
where
    F: FnOnce(Uuid, &str, u64) -> TransferDecision,
{
    receive_file_with_throughput_monitor(
        stream,
        dest_dir,
        available_storage_bytes,
        approve,
        cancel_rx,
        stall_timeout,
        None,
        None,
    )
    .await
}

/// Receives a file with configurable stall timeout and windowed throughput floor monitoring.
pub async fn receive_file_with_throughput_monitor<S: AsyncRead + AsyncWrite + Unpin, F>(
    stream: &mut S,
    dest_dir: &Path,
    available_storage_bytes: u64,
    approve: F,
    cancel_rx: Option<watch::Receiver<bool>>,
    stall_timeout: Duration,
    floor_config: Option<ThroughputFloorConfig>,
    event_tx: Option<UnboundedSender<TransferProgressEvent>>,
) -> Result<Option<PathBuf>, BesideError>
where
    F: FnOnce(Uuid, &str, u64) -> TransferDecision,
{
    // 1. Read FileTransferRequest
    let req = read_message_with_timeout(stream, CONTROL_READ_TIMEOUT_SECS).await?;
    let (transfer_id, raw_name, file_size) = match req {
        ControlMessage::FileTransferRequest {
            transfer_id,
            file_name,
            file_size,
            ..
        } => (transfer_id, file_name, file_size),
        other => {
            return Err(BesideError::Protocol(ProtocolError::UnexpectedMessage(
                format!("Expected FileTransferRequest, got {:?}", other),
            )));
        }
    };

    let sanitized_name = sanitize_filename(&raw_name)?;

    // 2. Check storage space (FR-19: 10 MB safety headroom)
    let required_space = file_size.saturating_add(10 * 1024 * 1024);
    if available_storage_bytes < required_space {
        let resp = ControlMessage::TransferResponse {
            version: PROTOCOL_VERSION,
            transfer_id,
            decision: TransferDecision::InsufficientStorage,
            reason: Some(format!(
                "Required {} bytes, available {} bytes",
                required_space, available_storage_bytes
            )),
        };
        write_message(stream, &resp).await?;
        return Err(BesideError::File(FileError::InsufficientStorage {
            requested: required_space,
            available: available_storage_bytes,
        }));
    }

    // 3. User approval
    let decision = approve(transfer_id, &sanitized_name, file_size);
    if decision != TransferDecision::Accept {
        let resp = ControlMessage::TransferResponse {
            version: PROTOCOL_VERSION,
            transfer_id,
            decision: decision.clone(),
            reason: None,
        };
        write_message(stream, &resp).await?;
        return Ok(None);
    }

    // 4. Open .part file writer BEFORE sending Accept, so IO/permission failure declines cleanly
    let mut part_writer = match PartFileWriter::create(dest_dir, &sanitized_name, transfer_id).await {
        Ok(w) => w,
        Err(e) => {
            let resp = ControlMessage::TransferResponse {
                version: PROTOCOL_VERSION,
                transfer_id,
                decision: TransferDecision::Decline,
                reason: Some(format!("Cannot create part file: {}", e)),
            };
            write_message(stream, &resp).await?;
            return Err(BesideError::File(e));
        }
    };

    let resp = ControlMessage::TransferResponse {
        version: PROTOCOL_VERSION,
        transfer_id,
        decision: TransferDecision::Accept,
        reason: None,
    };
    write_message(stream, &resp).await?;

    if let Some(ref tx) = event_tx {
        let _ = tx.send(TransferProgressEvent::Progress {
            bytes_transferred: 0,
            total_bytes: file_size,
        });
    }

    // 5. Stream raw bytes in bounded 64 KB chunks
    let mut remaining = file_size;
    let mut chunk_buf = vec![0u8; DEFAULT_CHUNK_SIZE];
    let mut throughput_monitor = Some(ThroughputMonitor::new(file_size, floor_config));

    while remaining > 0 {
        // Cancellation check
        if let Some(ref rx) = cancel_rx {
            if *rx.borrow() {
                part_writer.abort().await?;
                let cancel_msg = ControlMessage::CancelTransfer {
                    version: PROTOCOL_VERSION,
                    transfer_id,
                    reason: "receiver_cancelled".to_string(),
                };
                let _ = write_message(stream, &cancel_msg).await;
                return Err(BesideError::File(FileError::Cancelled("receiver".into())));
            }
        }

        let to_read = std::cmp::min(remaining, chunk_buf.len() as u64) as usize;
        let n = tokio::time::timeout(stall_timeout, stream.read(&mut chunk_buf[..to_read]))
            .await
            .map_err(|_| ProtocolError::StalledStream {
                timeout_secs: stall_timeout.as_secs(),
                context: "reading streamed chunk from network",
            })??;

        if n == 0 {
            part_writer.abort().await?;
            return Err(BesideError::File(FileError::Io(std::io::Error::new(
                std::io::ErrorKind::UnexpectedEof,
                "Stream disconnected prematurely while receiving file",
            ))));
        }

        part_writer.write_chunk(&chunk_buf[..n]).await?;

        if let Some(ref mut monitor) = throughput_monitor {
            if let Some(event) = monitor.on_bytes_transferred(n)? {
                if let Some(ref tx) = event_tx {
                    let _ = tx.send(event);
                }
            }
        }

        remaining -= n as u64;
    }

    // 6. Read FileTransferComplete
    let complete_msg = read_message_with_timeout(stream, CONTROL_READ_TIMEOUT_SECS).await?;
    let sha256_final = match complete_msg {
        ControlMessage::FileTransferComplete {
            transfer_id: comp_id,
            sha256_final,
            ..
        } if comp_id == transfer_id => sha256_final,
        other => {
            part_writer.abort().await?;
            return Err(BesideError::Protocol(ProtocolError::UnexpectedMessage(
                format!("Expected FileTransferComplete, got {:?}", other),
            )));
        }
    };

    // 7. Verify SHA-256 and finalize with atomic create_new collision handling
    match part_writer.finalize(&sha256_final).await {
        Ok(final_path) => {
            let ack = ControlMessage::FileTransferAck {
                version: PROTOCOL_VERSION,
                transfer_id,
                status: FileTransferStatus::Success,
            };
            write_message(stream, &ack).await?;
            Ok(Some(final_path))
        }
        Err(e) => {
            let status = match e {
                FileError::HashMismatch { .. } => FileTransferStatus::HashMismatch,
                _ => FileTransferStatus::IoError,
            };
            let ack = ControlMessage::FileTransferAck {
                version: PROTOCOL_VERSION,
                transfer_id,
                status,
            };
            let _ = write_message(stream, &ack).await;
            Err(BesideError::File(e))
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct BatchReceiveResult {
    pub transfer_id: Uuid,
    pub total_files: u32,
    pub total_bytes: u64,
    pub succeeded_files: u32,
    pub failed_files: Vec<crate::protocol::messages::BatchFileFailure>,
    pub saved_paths: Vec<PathBuf>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum TransferReceived {
    Text(String),
    File(PathBuf),
    Batch(BatchReceiveResult),
    Declined,
}

/// Receives either a text or file transfer with default stall timeout of 15 seconds.
pub async fn receive_transfer<S, FText, FFile>(
    stream: &mut S,
    dest_dir: &Path,
    available_storage_bytes: u64,
    approve_text: FText,
    approve_file: FFile,
) -> Result<TransferReceived, BesideError>
where
    S: AsyncRead + AsyncWrite + Unpin,
    FText: FnOnce(Uuid, u64, &str) -> TransferDecision,
    FFile: FnOnce(Uuid, &str, u64) -> TransferDecision,
{
    receive_transfer_with_stall_timeout(
        stream,
        dest_dir,
        available_storage_bytes,
        approve_text,
        approve_file,
        Duration::from_secs(STALLED_STREAM_TIMEOUT_SECS),
    )
    .await
}

/// Receives either a text or file transfer with configurable stall timeout.
pub async fn receive_transfer_with_stall_timeout<S, FText, FFile>(
    stream: &mut S,
    dest_dir: &Path,
    available_storage_bytes: u64,
    approve_text: FText,
    approve_file: FFile,
    stall_timeout: Duration,
) -> Result<TransferReceived, BesideError>
where
    S: AsyncRead + AsyncWrite + Unpin,
    FText: FnOnce(Uuid, u64, &str) -> TransferDecision,
    FFile: FnOnce(Uuid, &str, u64) -> TransferDecision,
{
    receive_transfer_with_throughput_monitor(
        stream,
        dest_dir,
        available_storage_bytes,
        approve_text,
        approve_file,
        stall_timeout,
        None,
        None,
    )
    .await
}

/// Receives either a text, file, or batch transfer with configurable stall timeout and windowed throughput floor monitoring.
pub async fn receive_transfer_with_throughput_monitor<S, FText, FFile>(
    stream: &mut S,
    dest_dir: &Path,
    available_storage_bytes: u64,
    approve_text: FText,
    approve_file: FFile,
    stall_timeout: Duration,
    floor_config: Option<ThroughputFloorConfig>,
    event_tx: Option<UnboundedSender<TransferProgressEvent>>,
) -> Result<TransferReceived, BesideError>
where
    S: AsyncRead + AsyncWrite + Unpin,
    FText: FnOnce(Uuid, u64, &str) -> TransferDecision,
    FFile: FnOnce(Uuid, &str, u64) -> TransferDecision,
{
    let req = read_message_with_timeout(stream, CONTROL_READ_TIMEOUT_SECS).await?;
    match req {
        ControlMessage::SendTextRequest {
            transfer_id,
            text_size,
            preview,
            ..
        } => {
            handle_incoming_text(
                stream,
                transfer_id,
                text_size,
                preview,
                approve_text,
                stall_timeout,
            )
            .await
        }
        ControlMessage::FileTransferRequest {
            transfer_id,
            file_name,
            file_size,
            ..
        } => {
            handle_incoming_file(
                stream,
                dest_dir,
                available_storage_bytes,
                transfer_id,
                file_name,
                file_size,
                approve_file,
                stall_timeout,
                floor_config,
                event_tx,
            )
            .await
        }
        ControlMessage::BatchTransferRequest {
            transfer_id,
            total_files,
            total_bytes,
            files,
            ..
        } => {
            let res = receive_batch_from_request(
                stream,
                dest_dir,
                available_storage_bytes,
                transfer_id,
                total_files,
                total_bytes,
                files,
                |id, _count, _bytes, manifest| {
                    let first_name = manifest
                        .first()
                        .map(|f| f.relpath.as_str())
                        .unwrap_or("batch");
                    approve_file(id, first_name, total_bytes)
                },
                None,
                stall_timeout,
                floor_config,
                event_tx,
            )
            .await?;

            match res {
                Some(batch_res) => Ok(TransferReceived::Batch(batch_res)),
                None => Ok(TransferReceived::Declined),
            }
        }
        other => Err(BesideError::Protocol(ProtocolError::UnexpectedMessage(
            format!(
                "Expected SendTextRequest, FileTransferRequest, or BatchTransferRequest, got {:?}",
                other
            ),
        ))),
    }
}

/// Receives either a text, file, or batch transfer with dedicated batch approval and optional cancellation.
pub async fn receive_transfer_with_batch_approval<S, FText, FFile, FBatch>(
    stream: &mut S,
    dest_dir: &Path,
    available_storage_bytes: u64,
    approve_text: FText,
    approve_file: FFile,
    approve_batch: FBatch,
    cancel_rx: Option<watch::Receiver<bool>>,
    stall_timeout: Duration,
    floor_config: Option<ThroughputFloorConfig>,
    event_tx: Option<UnboundedSender<TransferProgressEvent>>,
) -> Result<TransferReceived, BesideError>
where
    S: AsyncRead + AsyncWrite + Unpin,
    FText: FnOnce(Uuid, u64, &str) -> TransferDecision,
    FFile: FnOnce(Uuid, &str, u64) -> TransferDecision,
    FBatch: FnOnce(Uuid, u32, u64, &[ManifestEntry]) -> TransferDecision,
{
    let req = read_message_with_timeout(stream, CONTROL_READ_TIMEOUT_SECS).await?;

    match req {
        ControlMessage::SendTextRequest {
            transfer_id,
            text_size,
            preview,
            ..
        } => {
            handle_incoming_text(
                stream,
                transfer_id,
                text_size,
                preview,
                approve_text,
                stall_timeout,
            )
            .await
        }

        ControlMessage::FileTransferRequest {
            transfer_id,
            file_name,
            file_size,
            ..
        } => {
            handle_incoming_file(
                stream,
                dest_dir,
                available_storage_bytes,
                transfer_id,
                file_name,
                file_size,
                approve_file,
                stall_timeout,
                floor_config,
                event_tx,
            )
            .await
        }

        ControlMessage::BatchTransferRequest {
            transfer_id,
            total_files,
            total_bytes,
            files,
            ..
        } => {
            let res = receive_batch_from_request(
                stream,
                dest_dir,
                available_storage_bytes,
                transfer_id,
                total_files,
                total_bytes,
                files,
                approve_batch,
                cancel_rx,
                stall_timeout,
                floor_config,
                event_tx,
            )
            .await?;

            match res {
                Some(batch_res) => Ok(TransferReceived::Batch(batch_res)),
                None => Ok(TransferReceived::Declined),
            }
        }

        other => Err(BesideError::Protocol(ProtocolError::UnexpectedMessage(
            format!(
                "Expected SendTextRequest, FileTransferRequest, or BatchTransferRequest, got {:?}",
                other
            ),
        ))),
    }
}

async fn handle_incoming_text<
    S: AsyncRead + AsyncWrite + Unpin,
    F: FnOnce(Uuid, u64, &str) -> TransferDecision,
>(
    stream: &mut S,
    transfer_id: Uuid,
    text_size: u64,
    preview: String,
    approve_text: F,
    stall_timeout: Duration,
) -> Result<TransferReceived, BesideError> {
    if text_size > MAX_TEXT_SIZE as u64 {
        let resp = ControlMessage::TransferResponse {
            version: PROTOCOL_VERSION,
            transfer_id,
            decision: TransferDecision::Decline,
            reason: Some("Text exceeds 1 MB limit".to_string()),
        };
        write_message(stream, &resp).await?;
        return Err(BesideError::Transfer("Text exceeds 1 MB limit".to_string()));
    }

    let decision = approve_text(transfer_id, text_size, &preview);
    let resp = ControlMessage::TransferResponse {
        version: PROTOCOL_VERSION,
        transfer_id,
        decision: decision.clone(),
        reason: None,
    };
    write_message(stream, &resp).await?;

    if decision != TransferDecision::Accept {
        return Ok(TransferReceived::Declined);
    }

    let mut buf = vec![0u8; text_size as usize];
    tokio::time::timeout(stall_timeout, stream.read_exact(&mut buf))
        .await
        .map_err(|_| ProtocolError::StalledStream {
            timeout_secs: stall_timeout.as_secs(),
            context: "reading streamed text",
        })??;

    let text = String::from_utf8(buf).map_err(|_| ProtocolError::InvalidUtf8)?;

    let ack = ControlMessage::TransferAck {
        version: PROTOCOL_VERSION,
        transfer_id,
        status: "success".to_string(),
    };
    write_message(stream, &ack).await?;
    Ok(TransferReceived::Text(text))
}

async fn handle_incoming_file<
    S: AsyncRead + AsyncWrite + Unpin,
    F: FnOnce(Uuid, &str, u64) -> TransferDecision,
>(
    stream: &mut S,
    dest_dir: &Path,
    available_storage_bytes: u64,
    transfer_id: Uuid,
    file_name: String,
    file_size: u64,
    approve_file: F,
    stall_timeout: Duration,
    floor_config: Option<ThroughputFloorConfig>,
    event_tx: Option<UnboundedSender<TransferProgressEvent>>,
) -> Result<TransferReceived, BesideError> {
    let sanitized_name = sanitize_filename(&file_name)?;
    let required_space = file_size.saturating_add(10 * 1024 * 1024);
    if available_storage_bytes < required_space {
        let resp = ControlMessage::TransferResponse {
            version: PROTOCOL_VERSION,
            transfer_id,
            decision: TransferDecision::InsufficientStorage,
            reason: Some(format!(
                "Required {} bytes, available {} bytes",
                required_space, available_storage_bytes
            )),
        };
        write_message(stream, &resp).await?;
        return Err(BesideError::File(FileError::InsufficientStorage {
            requested: required_space,
            available: available_storage_bytes,
        }));
    }

    let decision = approve_file(transfer_id, &sanitized_name, file_size);
    let resp = ControlMessage::TransferResponse {
        version: PROTOCOL_VERSION,
        transfer_id,
        decision: decision.clone(),
        reason: None,
    };
    write_message(stream, &resp).await?;

    if decision != TransferDecision::Accept {
        return Ok(TransferReceived::Declined);
    }

    let mut part_writer = PartFileWriter::create(dest_dir, &sanitized_name, transfer_id).await?;

    let mut remaining = file_size;
    let mut chunk_buf = vec![0u8; DEFAULT_CHUNK_SIZE];
    let mut throughput_monitor = Some(ThroughputMonitor::new(file_size, floor_config));

    while remaining > 0 {
        let to_read = std::cmp::min(remaining as usize, chunk_buf.len());
        let n = tokio::time::timeout(stall_timeout, stream.read(&mut chunk_buf[..to_read]))
            .await
            .map_err(|_| ProtocolError::StalledStream {
                timeout_secs: stall_timeout.as_secs(),
                context: "reading file chunk stream",
            })??;

        if n == 0 {
            part_writer.abort().await?;
            return Err(BesideError::Protocol(ProtocolError::ConnectionClosed));
        }

        part_writer.write_chunk(&chunk_buf[..n]).await?;

        if let Some(ref mut monitor) = throughput_monitor {
            if let Some(event) = monitor.on_bytes_transferred(n)? {
                if let Some(ref tx) = event_tx {
                    let _ = tx.send(event);
                }
            }
        }

        remaining -= n as u64;
    }

    let complete_msg = read_message_with_timeout(stream, CONTROL_READ_TIMEOUT_SECS).await?;
    let sha256_final = match complete_msg {
        ControlMessage::FileTransferComplete {
            transfer_id: comp_id,
            sha256_final,
            ..
        } if comp_id == transfer_id => sha256_final,
        other => {
            part_writer.abort().await?;
            return Err(BesideError::Protocol(ProtocolError::UnexpectedMessage(
                format!("Expected FileTransferComplete, got {:?}", other),
            )));
        }
    };

    match part_writer.finalize(&sha256_final).await {
        Ok(final_path) => {
            let ack = ControlMessage::FileTransferAck {
                version: PROTOCOL_VERSION,
                transfer_id,
                status: FileTransferStatus::Success,
            };
            write_message(stream, &ack).await?;
            Ok(TransferReceived::File(final_path))
        }
        Err(e) => {
            let status = match e {
                FileError::HashMismatch { .. } => FileTransferStatus::HashMismatch,
                _ => FileTransferStatus::IoError,
            };
            let ack = ControlMessage::FileTransferAck {
                version: PROTOCOL_VERSION,
                transfer_id,
                status,
            };
            let _ = write_message(stream, &ack).await;
            Err(BesideError::File(e))
        }
    }
}

use crate::file_io::sanitize::{safe_join_under_root, sanitize_relative_path};
use crate::protocol::messages::{BatchFileFailure, ManifestEntry};

/// Receives a batch of files with default stall timeout of 15 seconds.
pub async fn receive_batch<S: AsyncRead + AsyncWrite + Unpin, F>(
    stream: &mut S,
    dest_dir: &Path,
    available_storage_bytes: u64,
    approve: F,
    cancel_rx: Option<watch::Receiver<bool>>,
) -> Result<Option<BatchReceiveResult>, BesideError>
where
    F: FnOnce(Uuid, u32, u64, &[ManifestEntry]) -> TransferDecision,
{
    receive_batch_with_throughput_monitor(
        stream,
        dest_dir,
        available_storage_bytes,
        approve,
        cancel_rx,
        Duration::from_secs(STALLED_STREAM_TIMEOUT_SECS),
        None,
        None,
    )
    .await
}

/// Receives a batch of files with configurable stall timeout and windowed throughput floor monitoring.
pub async fn receive_batch_with_throughput_monitor<S: AsyncRead + AsyncWrite + Unpin, F>(
    stream: &mut S,
    dest_dir: &Path,
    available_storage_bytes: u64,
    approve: F,
    cancel_rx: Option<watch::Receiver<bool>>,
    stall_timeout: Duration,
    floor_config: Option<ThroughputFloorConfig>,
    event_tx: Option<UnboundedSender<TransferProgressEvent>>,
) -> Result<Option<BatchReceiveResult>, BesideError>
where
    F: FnOnce(Uuid, u32, u64, &[ManifestEntry]) -> TransferDecision,
{
    // 1. Read BatchTransferRequest
    let req = read_message_with_timeout(stream, CONTROL_READ_TIMEOUT_SECS).await?;
    let (transfer_id, total_files, total_bytes, files) = match req {
        ControlMessage::BatchTransferRequest {
            transfer_id,
            total_files,
            total_bytes,
            files,
            ..
        } => (transfer_id, total_files, total_bytes, files),
        other => {
            return Err(BesideError::Protocol(ProtocolError::UnexpectedMessage(
                format!("Expected BatchTransferRequest, got {:?}", other),
            )));
        }
    };

    receive_batch_from_request(
        stream,
        dest_dir,
        available_storage_bytes,
        transfer_id,
        total_files,
        total_bytes,
        files,
        approve,
        cancel_rx,
        stall_timeout,
        floor_config,
        event_tx,
    )
    .await
}

async fn drain_file_and_ack_error<S: AsyncRead + AsyncWrite + Unpin>(
    stream: &mut S,
    transfer_id: Uuid,
    remaining_bytes: u64,
    stall_timeout: Duration,
) -> Result<(), BesideError> {
    let mut drain_remaining = remaining_bytes;
    let mut drain_buf = vec![0u8; DEFAULT_CHUNK_SIZE.min(drain_remaining.max(1) as usize)];
    while drain_remaining > 0 {
        let to_read = (drain_buf.len() as u64).min(drain_remaining) as usize;
        match tokio::time::timeout(stall_timeout, stream.read_exact(&mut drain_buf[..to_read])).await {
            Ok(Ok(_)) => {
                drain_remaining -= to_read as u64;
            }
            Ok(Err(io_err)) => {
                return Err(BesideError::Protocol(ProtocolError::Io(io_err)));
            }
            Err(_) => {
                return Err(BesideError::Protocol(ProtocolError::StalledStream {
                    timeout_secs: stall_timeout.as_secs(),
                    context: "draining skipped file bytes from network",
                }));
            }
        }
    }

    let complete_msg = read_message_with_timeout(stream, CONTROL_READ_TIMEOUT_SECS).await?;
    match complete_msg {
        ControlMessage::FileTransferComplete { .. } => {}
        other => {
            return Err(BesideError::Protocol(ProtocolError::UnexpectedMessage(
                format!("Expected FileTransferComplete after file drain, got {:?}", other),
            )));
        }
    }

    let ack = ControlMessage::FileTransferAck {
        version: PROTOCOL_VERSION,
        transfer_id,
        status: FileTransferStatus::IoError,
    };
    write_message(stream, &ack).await?;
    Ok(())
}

async fn receive_batch_from_request<S: AsyncRead + AsyncWrite + Unpin, F>(
    stream: &mut S,
    dest_dir: &Path,
    available_storage_bytes: u64,
    transfer_id: Uuid,
    total_files: u32,
    total_bytes: u64,
    files: Vec<ManifestEntry>,
    approve: F,
    cancel_rx: Option<watch::Receiver<bool>>,
    stall_timeout: Duration,
    floor_config: Option<ThroughputFloorConfig>,
    event_tx: Option<UnboundedSender<TransferProgressEvent>>,
) -> Result<Option<BatchReceiveResult>, BesideError>
where
    F: FnOnce(Uuid, u32, u64, &[ManifestEntry]) -> TransferDecision,
{
    // 2. Bounds check
    if files.len() > crate::MAX_MANIFEST_ENTRIES {
        let resp = ControlMessage::TransferResponse {
            version: PROTOCOL_VERSION,
            transfer_id,
            decision: TransferDecision::Decline,
            reason: Some("Manifest entries count exceeds 10,000".into()),
        };
        write_message(stream, &resp).await?;
        return Err(BesideError::Protocol(ProtocolError::InvalidFrame(
            "Manifest entries count exceeds 10,000".into(),
        )));
    }
    if total_files != files.len() as u32 {
        let resp = ControlMessage::TransferResponse {
            version: PROTOCOL_VERSION,
            transfer_id,
            decision: TransferDecision::Decline,
            reason: Some("Manifest total_files mismatch".into()),
        };
        write_message(stream, &resp).await?;
        return Err(BesideError::Protocol(ProtocolError::InvalidFrame(
            "Manifest total_files mismatch".into(),
        )));
    }
    let calc_bytes: u64 = match files
        .iter()
        .try_fold(0u64, |acc, f| acc.checked_add(f.size))
    {
        Some(total) => total,
        None => {
            let resp = ControlMessage::TransferResponse {
                version: PROTOCOL_VERSION,
                transfer_id,
                decision: TransferDecision::Decline,
                reason: Some("Manifest total_bytes overflow".into()),
            };
            write_message(stream, &resp).await?;
            return Err(BesideError::Protocol(ProtocolError::InvalidFrame(
                "Manifest total_bytes overflow".into(),
            )));
        }
    };
    if total_bytes != calc_bytes {
        let resp = ControlMessage::TransferResponse {
            version: PROTOCOL_VERSION,
            transfer_id,
            decision: TransferDecision::Decline,
            reason: Some("Manifest total_bytes mismatch".into()),
        };
        write_message(stream, &resp).await?;
        return Err(BesideError::Protocol(ProtocolError::InvalidFrame(
            "Manifest total_bytes mismatch".into(),
        )));
    }

    // 3. Security Check: Sanitize EVERY relative path and reject duplicate paths in manifest
    let mut seen_paths = std::collections::HashSet::new();
    for entry in &files {
        if !seen_paths.insert(&entry.relpath) {
            let resp = ControlMessage::TransferResponse {
                version: PROTOCOL_VERSION,
                transfer_id,
                decision: TransferDecision::Decline,
                reason: Some(format!(
                    "Manifest contains duplicate path: {}",
                    entry.relpath
                )),
            };
            let _ = write_message(stream, &resp).await;
            return Err(BesideError::Protocol(ProtocolError::InvalidFrame(format!(
                "Manifest contains duplicate relative path: {}",
                entry.relpath
            ))));
        }

        if let Err(e) = sanitize_relative_path(&entry.relpath) {
            let resp = ControlMessage::TransferResponse {
                version: PROTOCOL_VERSION,
                transfer_id,
                decision: TransferDecision::Decline,
                reason: Some(format!("Invalid path in manifest: {}", e)),
            };
            let _ = write_message(stream, &resp).await;
            return Err(BesideError::File(FileError::Path(e)));
        }
    }

    // 4. Storage headroom check (total_bytes + 10 MB)
    let required_space = total_bytes.saturating_add(10 * 1024 * 1024);
    if available_storage_bytes < required_space {
        let resp = ControlMessage::TransferResponse {
            version: PROTOCOL_VERSION,
            transfer_id,
            decision: TransferDecision::InsufficientStorage,
            reason: Some(format!(
                "Required {} bytes, available {} bytes",
                required_space, available_storage_bytes
            )),
        };
        write_message(stream, &resp).await?;
        return Err(BesideError::File(FileError::InsufficientStorage {
            requested: required_space,
            available: available_storage_bytes,
        }));
    }

    // 5. User approval prompt
    let decision = approve(transfer_id, total_files, total_bytes, &files);
    let resp = ControlMessage::TransferResponse {
        version: PROTOCOL_VERSION,
        transfer_id,
        decision: decision.clone(),
        reason: None,
    };
    write_message(stream, &resp).await?;

    if decision != TransferDecision::Accept {
        return Ok(None);
    }

    if let Some(ref tx) = event_tx {
        let _ = tx.send(TransferProgressEvent::Progress {
            bytes_transferred: 0,
            total_bytes,
        });
    }

    // 6. Initialize ThroughputMonitor ONCE for the entire batch session
    let mut throughput_monitor = Some(ThroughputMonitor::new(total_bytes, floor_config));
    let mut succeeded_files = 0u32;
    let mut failed_files = Vec::new();
    let mut saved_paths = Vec::new();
    let mut chunk_buf = vec![0u8; DEFAULT_CHUNK_SIZE];

    // 7. Receive each file sequentially over the same TLS connection
    'file_loop: for expected_entry in &files {
        let header_msg = read_message_with_timeout(stream, CONTROL_READ_TIMEOUT_SECS).await?;
        let (file_index, relpath, file_size, mtime) = match header_msg {
            ControlMessage::BatchFileSkip {
                transfer_id: s_id,
                file_index,
                relpath,
                reason,
                ..
            } if s_id == transfer_id => {
                if file_index != expected_entry.file_index {
                    return Err(BesideError::Protocol(ProtocolError::UnexpectedMessage(
                        format!(
                            "File index mismatch: expected {}, got {}",
                            expected_entry.file_index, file_index
                        ),
                    )));
                }
                failed_files.push(BatchFileFailure {
                    file_index,
                    relpath,
                    error: reason,
                });
                continue 'file_loop;
            }
            ControlMessage::BatchFileHeader {
                transfer_id: h_id,
                file_index,
                relpath,
                file_size,
                mtime,
                ..
            } if h_id == transfer_id => (file_index, relpath, file_size, mtime),
            ControlMessage::CancelTransfer { reason, .. } => {
                return Err(BesideError::File(FileError::Cancelled(format!(
                    "sender: {}",
                    reason
                ))));
            }
            other => {
                return Err(BesideError::Protocol(ProtocolError::UnexpectedMessage(
                    format!("Expected BatchFileHeader or BatchFileSkip, got {:?}", other),
                )));
            }
        };

        if file_index != expected_entry.file_index {
            return Err(BesideError::Protocol(ProtocolError::UnexpectedMessage(
                format!(
                    "File index mismatch: expected {}, got {}",
                    expected_entry.file_index, file_index
                ),
            )));
        }

        if relpath != expected_entry.relpath {
            return Err(BesideError::Protocol(ProtocolError::InvalidFrame(format!(
                "BatchFileHeader relpath mismatch: expected '{}', got '{}'",
                expected_entry.relpath, relpath
            ))));
        }

        if file_size != expected_entry.size {
            return Err(BesideError::Protocol(ProtocolError::InvalidFrame(format!(
                "BatchFileHeader size mismatch for '{}': manifest claimed {} bytes, header specified {} bytes",
                relpath, expected_entry.size, file_size
            ))));
        }

        let full_dest = match safe_join_under_root(dest_dir, &relpath) {
            Ok(p) => p,
            Err(e) => {
                failed_files.push(BatchFileFailure {
                    file_index,
                    relpath: relpath.clone(),
                    error: format!("Unsafe relative path: {}", e),
                });
                drain_file_and_ack_error(stream, transfer_id, file_size, stall_timeout).await?;
                continue 'file_loop;
            }
        };

        let parent_dir = full_dest.parent().unwrap_or(dest_dir);
        let leaf_name = full_dest
            .file_name()
            .and_then(|n| n.to_str())
            .unwrap_or("file");

        let part_writer_res = match tokio::fs::create_dir_all(parent_dir).await {
            Ok(_) => PartFileWriter::create(parent_dir, leaf_name, transfer_id).await,
            Err(e) => Err(FileError::Io(e)),
        };

        let mut part_writer = match part_writer_res {
            Ok(w) => w,
            Err(e) => {
                failed_files.push(BatchFileFailure {
                    file_index,
                    relpath: relpath.clone(),
                    error: format!("Cannot create part file: {}", e),
                });
                drain_file_and_ack_error(stream, transfer_id, file_size, stall_timeout).await?;
                continue 'file_loop;
            }
        };

        let mut remaining = file_size;
        let mut stream_err: Option<BesideError> = None;

        while remaining > 0 {
            // Cancellation check
            if let Some(ref rx) = cancel_rx {
                if *rx.borrow() {
                    part_writer.abort().await?;
                    let cancel_msg = ControlMessage::CancelTransfer {
                        version: PROTOCOL_VERSION,
                        transfer_id,
                        reason: "receiver_cancelled".to_string(),
                    };
                    let _ = write_message(stream, &cancel_msg).await;
                    return Err(BesideError::File(FileError::Cancelled("receiver".into())));
                }
            }

            let to_read = std::cmp::min(remaining as usize, chunk_buf.len());
            let n =
                match tokio::time::timeout(stall_timeout, stream.read(&mut chunk_buf[..to_read]))
                    .await
                {
                    Ok(Ok(n)) if n > 0 => n,
                    Ok(Ok(_)) => {
                        stream_err = Some(BesideError::Protocol(ProtocolError::ConnectionClosed));
                        break;
                    }
                    Ok(Err(e)) => {
                        stream_err = Some(BesideError::Io(e));
                        break;
                    }
                    Err(_) => {
                        stream_err = Some(BesideError::Protocol(ProtocolError::Timeout(
                            "stalled file stream",
                        )));
                        break;
                    }
                };

            if let Err(e) = part_writer.write_chunk(&chunk_buf[..n]).await {
                part_writer.abort().await?;
                failed_files.push(BatchFileFailure {
                    file_index,
                    relpath: relpath.clone(),
                    error: format!("Disk write error: {}", e),
                });
                let unconsumed = remaining.saturating_sub(n as u64);
                drain_file_and_ack_error(stream, transfer_id, unconsumed, stall_timeout).await?;
                continue 'file_loop;
            }

            if let Some(ref mut monitor) = throughput_monitor {
                if let Some(event) = monitor.on_bytes_transferred(n)? {
                    if let Some(ref tx) = event_tx {
                        let _ = tx.send(event);
                    }
                }
            }

            remaining -= n as u64;
        }

        if let Some(err) = stream_err {
            part_writer.abort().await?;
            return Err(err);
        }

        let complete_msg = read_message_with_timeout(stream, CONTROL_READ_TIMEOUT_SECS).await?;
        let sha256_final = match complete_msg {
            ControlMessage::FileTransferComplete {
                transfer_id: comp_id,
                sha256_final,
                ..
            } if comp_id == transfer_id => sha256_final,
            other => {
                part_writer.abort().await?;
                return Err(BesideError::Protocol(ProtocolError::UnexpectedMessage(
                    format!("Expected FileTransferComplete, got {:?}", other),
                )));
            }
        };

        match part_writer.finalize(&sha256_final).await {
            Ok(final_path) => {
                // Best-effort mtime preservation off the Tokio async worker thread
                if let Some(mtime_secs) = mtime {
                    let path_for_mtime = final_path.clone();
                    let _ = tokio::task::spawn_blocking(move || {
                        let system_time = std::time::UNIX_EPOCH + Duration::from_secs(mtime_secs);
                        let times = std::fs::FileTimes::new().set_modified(system_time);
                        let _ = std::fs::OpenOptions::new()
                            .write(true)
                            .open(&path_for_mtime)
                            .and_then(|f| f.set_times(times));
                    })
                    .await;
                }

                let ack = ControlMessage::FileTransferAck {
                    version: PROTOCOL_VERSION,
                    transfer_id,
                    status: FileTransferStatus::Success,
                };
                write_message(stream, &ack).await?;
                succeeded_files += 1;
                saved_paths.push(final_path);
            }
            Err(e) => {
                let status = match e {
                    FileError::HashMismatch { .. } => FileTransferStatus::HashMismatch,
                    _ => FileTransferStatus::IoError,
                };
                let ack = ControlMessage::FileTransferAck {
                    version: PROTOCOL_VERSION,
                    transfer_id,
                    status,
                };
                let _ = write_message(stream, &ack).await;
                failed_files.push(BatchFileFailure {
                    file_index,
                    relpath: relpath.clone(),
                    error: format!("{}", e),
                });
            }
        }
    }

    // 8. Read BatchTransferSummary from sender
    let summary = read_message_with_timeout(stream, CONTROL_READ_TIMEOUT_SECS).await?;
    let (sum_succeeded, sum_failed) = match summary {
        ControlMessage::BatchTransferSummary {
            transfer_id: sum_id,
            succeeded_files,
            failed_files: s_failed,
            ..
        } if sum_id == transfer_id => (succeeded_files, s_failed),
        other => {
            return Err(BesideError::Protocol(ProtocolError::UnexpectedMessage(
                format!("Expected BatchTransferSummary, got {:?}", other),
            )));
        }
    };

    let count_matches = failed_files.len() == sum_failed.len() && succeeded_files == sum_succeeded;
    if !count_matches {
        let ack = ControlMessage::BatchTransferAck {
            version: PROTOCOL_VERSION,
            transfer_id,
            status: "summary_mismatch".to_string(),
        };
        let _ = write_message(stream, &ack).await;
        return Err(BesideError::Protocol(ProtocolError::InvalidFrame(format!(
            "Batch summary mismatch: sender claimed {} succeeded, {} failed; receiver validated {} succeeded, {} failed",
            sum_succeeded,
            sum_failed.len(),
            succeeded_files,
            failed_files.len()
        ))));
    }

    let ack = ControlMessage::BatchTransferAck {
        version: PROTOCOL_VERSION,
        transfer_id,
        status: "success".to_string(),
    };
    write_message(stream, &ack).await?;

    Ok(Some(BatchReceiveResult {
        transfer_id,
        total_files,
        total_bytes,
        succeeded_files,
        failed_files,
        saved_paths,
    }))
}
