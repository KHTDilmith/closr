use crate::crypto::cert::DeviceCert;
use crate::error::BesideError;
use crate::identity::license::enforce_multi_send_license_policy;
use crate::identity::load_or_generate_device_identity;
use crate::protocol::messages::BatchFileFailure;
use crate::transfer::sender::{send_batch_with_throughput_monitor, send_text, BatchSendItem};
use crate::transfer::throughput::TransferProgressEvent;
use crate::transport::tls::create_client_tls_config;
use crate::MAX_CONCURRENT_PEER_TRANSFERS_HARD_CAP;
use rustls::pki_types::ServerName;
use std::path::Path;
use std::sync::Arc;
use std::time::{Duration, Instant};
use tokio::net::TcpStream;
use tokio::sync::mpsc::UnboundedSender;
use tokio::sync::{watch, Semaphore};
use tokio_rustls::TlsConnector;
use uuid::Uuid;

/// Target recipient for a multi-peer transfer session.
#[derive(Debug, Clone)]
pub struct MultiPeerTarget {
    pub transfer_id: Uuid,
    pub peer_addr: String,
    pub peer_fingerprint: String,
    pub peer_name: String,
    pub cancel_rx: Option<watch::Receiver<bool>>,
}

impl MultiPeerTarget {
    pub fn new(
        peer_addr: impl Into<String>,
        peer_fingerprint: impl Into<String>,
        peer_name: impl Into<String>,
    ) -> Self {
        Self {
            transfer_id: Uuid::new_v4(),
            peer_addr: peer_addr.into(),
            peer_fingerprint: peer_fingerprint.into(),
            peer_name: peer_name.into(),
            cancel_rx: None,
        }
    }

    pub fn with_cancel(mut self, cancel_rx: watch::Receiver<bool>) -> Self {
        self.cancel_rx = Some(cancel_rx);
        self
    }

    pub fn with_transfer_id(mut self, transfer_id: Uuid) -> Self {
        self.transfer_id = transfer_id;
        self
    }
}

/// Payload to deliver to all target peers in a multi-peer session.
#[derive(Debug, Clone)]
pub enum MultiPeerPayload {
    Text(String),
    Batch(Vec<BatchSendItem>),
}

impl MultiPeerPayload {
    pub fn total_bytes(&self) -> u64 {
        match self {
            MultiPeerPayload::Text(t) => t.len() as u64,
            MultiPeerPayload::Batch(items) => items.iter().map(|i| i.size).sum(),
        }
    }

    pub fn total_files(&self) -> u32 {
        match self {
            MultiPeerPayload::Text(_) => 1,
            MultiPeerPayload::Batch(items) => items.len() as u32,
        }
    }
}

/// Lifecycle state for a single recipient within a multi-peer transfer session.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum MultiPeerEventType {
    Queued,
    Connecting,
    WaitingForApproval,
    Transferring,
    SluggishStream,
    Success,
    Declined,
    Cancelled,
    Failed,
}

impl MultiPeerEventType {
    pub fn is_terminal(&self) -> bool {
        matches!(
            self,
            MultiPeerEventType::Success
                | MultiPeerEventType::Declined
                | MultiPeerEventType::Cancelled
                | MultiPeerEventType::Failed
        )
    }
}

/// Per-peer progress event emitted by the Rust multi-peer fan-out coordinator.
#[derive(Debug, Clone, PartialEq)]
pub struct MultiPeerProgressEvent {
    pub session_id: Uuid,
    pub transfer_id: Uuid,
    pub peer_fingerprint: String,
    pub peer_name: String,
    pub peer_addr: String,
    pub event_type: MultiPeerEventType,
    pub bytes_transferred: u64,
    pub total_bytes: u64,
    pub speed_mbps: f64,
    pub total_files: u32,
    pub failed_files: Vec<String>,
    pub message: Option<String>,
    pub error: Option<String>,
}

/// Final outcome for a single recipient in a multi-peer session.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PeerTransferOutcome {
    pub transfer_id: Uuid,
    pub peer_fingerprint: String,
    pub peer_name: String,
    pub peer_addr: String,
    pub status: MultiPeerEventType,
    pub succeeded_files: u32,
    pub failed_files: Vec<BatchFileFailure>,
    pub error: Option<String>,
}

/// Aggregated summary returned when all recipient tasks in a multi-peer session complete.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MultiPeerTransferSummary {
    pub session_id: Uuid,
    pub outcomes: Vec<PeerTransferOutcome>,
}

impl MultiPeerTransferSummary {
    pub fn succeeded_count(&self) -> usize {
        self.outcomes
            .iter()
            .filter(|o| o.status == MultiPeerEventType::Success)
            .count()
    }

    pub fn declined_count(&self) -> usize {
        self.outcomes
            .iter()
            .filter(|o| o.status == MultiPeerEventType::Declined)
            .count()
    }

    pub fn cancelled_count(&self) -> usize {
        self.outcomes
            .iter()
            .filter(|o| o.status == MultiPeerEventType::Cancelled)
            .count()
    }

    pub fn failed_count(&self) -> usize {
        self.outcomes
            .iter()
            .filter(|o| o.status == MultiPeerEventType::Failed)
            .count()
    }
}

/// Clamps the requested concurrency cap into the valid `[1, MAX_CONCURRENT_PEER_TRANSFERS_HARD_CAP]` range.
pub fn clamp_concurrency_cap(requested: usize) -> usize {
    requested.clamp(1, MAX_CONCURRENT_PEER_TRANSFERS_HARD_CAP)
}

/// Enforces Beside Pro license gating (`enforce_multi_send_license_policy`) once upfront and
/// executes the multi-peer fan-out transfer session.
#[allow(clippy::too_many_arguments)]
pub async fn send_to_multiple_peers_with_license_check(
    config_dir: &Path,
    device_name: &str,
    targets: Vec<MultiPeerTarget>,
    payload: MultiPeerPayload,
    max_concurrent: usize,
    connect_timeout: Duration,
    stall_timeout: Duration,
    event_tx: Option<UnboundedSender<MultiPeerProgressEvent>>,
) -> Result<MultiPeerTransferSummary, BesideError> {
    enforce_multi_send_license_policy(config_dir, targets.len())?;
    let sender_cert = load_or_generate_device_identity(config_dir, device_name)?;
    send_to_multiple_peers(
        &sender_cert,
        targets,
        payload,
        max_concurrent,
        connect_timeout,
        stall_timeout,
        event_tx,
    )
    .await
}

/// Single-owner Rust fan-out coordinator that delivers `payload` to `targets` with bounded
/// concurrency (`max_concurrent`), independent per-peer TLS 1.3 verification, and live
/// per-peer progress events.
pub async fn send_to_multiple_peers(
    sender_cert: &DeviceCert,
    targets: Vec<MultiPeerTarget>,
    payload: MultiPeerPayload,
    max_concurrent: usize,
    connect_timeout: Duration,
    stall_timeout: Duration,
    event_tx: Option<UnboundedSender<MultiPeerProgressEvent>>,
) -> Result<MultiPeerTransferSummary, BesideError> {
    if targets.is_empty() {
        return Err(BesideError::Transfer(
            "At least one recipient device is required for transfer".into(),
        ));
    }

    if let MultiPeerPayload::Batch(ref items) = payload {
        if items.is_empty() {
            return Err(BesideError::Transfer(
                "No files specified for batch transfer".into(),
            ));
        }
    }

    let effective_concurrency = clamp_concurrency_cap(max_concurrent);
    let semaphore = Arc::new(Semaphore::new(effective_concurrency));
    let session_id = Uuid::new_v4();
    let total_bytes = payload.total_bytes();
    let total_files = payload.total_files();

    // Emit initial Queued state for all recipients in target order
    if let Some(ref tx) = event_tx {
        for target in &targets {
            let _ = tx.send(MultiPeerProgressEvent {
                session_id,
                transfer_id: target.transfer_id,
                peer_fingerprint: target.peer_fingerprint.clone(),
                peer_name: target.peer_name.clone(),
                peer_addr: target.peer_addr.clone(),
                event_type: MultiPeerEventType::Queued,
                bytes_transferred: 0,
                total_bytes,
                speed_mbps: 0.0,
                total_files,
                failed_files: Vec::new(),
                message: Some("Queued for transfer".to_string()),
                error: None,
            });
        }
    }

    let mut join_handles = Vec::with_capacity(targets.len());

    for target in targets {
        let sem_clone = semaphore.clone();
        let cert_clone = sender_cert.clone();
        let payload_clone = payload.clone();
        let tx_clone = event_tx.clone();

        let handle = tokio::spawn(async move {
            run_single_peer_task(
                session_id,
                cert_clone,
                target,
                payload_clone,
                sem_clone,
                connect_timeout,
                stall_timeout,
                tx_clone,
            )
            .await
        });
        join_handles.push(handle);
    }

    let mut outcomes = Vec::with_capacity(join_handles.len());
    for handle in join_handles {
        match handle.await {
            Ok(outcome) => outcomes.push(outcome),
            Err(join_err) => {
                return Err(BesideError::Transfer(format!(
                    "Peer transfer task panicked: {}",
                    join_err
                )));
            }
        }
    }

    Ok(MultiPeerTransferSummary {
        session_id,
        outcomes,
    })
}

#[allow(clippy::too_many_arguments)]
async fn run_single_peer_task(
    session_id: Uuid,
    sender_cert: DeviceCert,
    mut target: MultiPeerTarget,
    payload: MultiPeerPayload,
    semaphore: Arc<Semaphore>,
    connect_timeout: Duration,
    stall_timeout: Duration,
    event_tx: Option<UnboundedSender<MultiPeerProgressEvent>>,
) -> PeerTransferOutcome {
    let total_bytes = payload.total_bytes();
    let total_files = payload.total_files();
    let tid = target.transfer_id;
    let fp = target.peer_fingerprint.clone();
    let name = target.peer_name.clone();
    let addr = target.peer_addr.clone();

    let emit = |event_type: MultiPeerEventType,
                bytes_transferred: u64,
                speed_mbps: f64,
                failed_files: Vec<String>,
                message: Option<String>,
                error: Option<String>| {
        if let Some(ref tx) = event_tx {
            let _ = tx.send(MultiPeerProgressEvent {
                session_id,
                transfer_id: tid,
                peer_fingerprint: fp.clone(),
                peer_name: name.clone(),
                peer_addr: addr.clone(),
                event_type,
                bytes_transferred,
                total_bytes,
                speed_mbps,
                total_files,
                failed_files,
                message,
                error,
            });
        }
    };

    // Wait for semaphore permit OR early cancellation while queued
    let _permit = if let Some(ref mut rx) = target.cancel_rx {
        if *rx.borrow() {
            emit(
                MultiPeerEventType::Cancelled,
                0,
                0.0,
                Vec::new(),
                Some("Transfer was cancelled".to_string()),
                None,
            );
            return PeerTransferOutcome {
                transfer_id: tid,
                peer_fingerprint: fp,
                peer_name: name,
                peer_addr: addr,
                status: MultiPeerEventType::Cancelled,
                succeeded_files: 0,
                failed_files: Vec::new(),
                error: None,
            };
        }
        tokio::select! {
            permit_res = semaphore.clone().acquire_owned() => {
                match permit_res {
                    Ok(p) => p,
                    Err(_) => {
                        let msg = "Transfer semaphore closed".to_string();
                        emit(MultiPeerEventType::Failed, 0, 0.0, Vec::new(), None, Some(msg.clone()));
                        return PeerTransferOutcome {
                            transfer_id: tid,
                            peer_fingerprint: fp,
                            peer_name: name,
                            peer_addr: addr,
                            status: MultiPeerEventType::Failed,
                            succeeded_files: 0,
                            failed_files: Vec::new(),
                            error: Some(msg),
                        };
                    }
                }
            }
            _ = rx.changed() => {
                if *rx.borrow() {
                    emit(
                        MultiPeerEventType::Cancelled,
                        0,
                        0.0,
                        Vec::new(),
                        Some("Transfer was cancelled".to_string()),
                        None,
                    );
                    return PeerTransferOutcome {
                        transfer_id: tid,
                        peer_fingerprint: fp,
                        peer_name: name,
                        peer_addr: addr,
                        status: MultiPeerEventType::Cancelled,
                        succeeded_files: 0,
                        failed_files: Vec::new(),
                        error: None,
                    };
                }
                match semaphore.acquire_owned().await {
                    Ok(p) => p,
                    Err(_) => {
                        let msg = "Transfer semaphore closed".to_string();
                        emit(MultiPeerEventType::Failed, 0, 0.0, Vec::new(), None, Some(msg.clone()));
                        return PeerTransferOutcome {
                            transfer_id: tid,
                            peer_fingerprint: fp,
                            peer_name: name,
                            peer_addr: addr,
                            status: MultiPeerEventType::Failed,
                            succeeded_files: 0,
                            failed_files: Vec::new(),
                            error: Some(msg),
                        };
                    }
                }
            }
        }
    } else {
        match semaphore.acquire_owned().await {
            Ok(p) => p,
            Err(_) => {
                let msg = "Transfer semaphore closed".to_string();
                emit(
                    MultiPeerEventType::Failed,
                    0,
                    0.0,
                    Vec::new(),
                    None,
                    Some(msg.clone()),
                );
                return PeerTransferOutcome {
                    transfer_id: tid,
                    peer_fingerprint: fp,
                    peer_name: name,
                    peer_addr: addr,
                    status: MultiPeerEventType::Failed,
                    succeeded_files: 0,
                    failed_files: Vec::new(),
                    error: Some(msg),
                };
            }
        }
    };

    emit(
        MultiPeerEventType::Connecting,
        0,
        0.0,
        Vec::new(),
        None,
        None,
    );

    let tcp_stream = match tokio::time::timeout(connect_timeout, TcpStream::connect(&addr))
        .await
        .map_err(|_| {
            std::io::Error::new(
                std::io::ErrorKind::TimedOut,
                format!("Connection timed out after {}s", connect_timeout.as_secs()),
            )
        })
        .and_then(|r| r)
    {
        Ok(s) => {
            let _ = s.set_nodelay(true);
            s
        }
        Err(e) => {
            let err_msg = format!("Failed to connect to {}: {}", addr, e);
            emit(
                MultiPeerEventType::Failed,
                0,
                0.0,
                Vec::new(),
                None,
                Some(err_msg.clone()),
            );
            return PeerTransferOutcome {
                transfer_id: tid,
                peer_fingerprint: fp,
                peer_name: name,
                peer_addr: addr,
                status: MultiPeerEventType::Failed,
                succeeded_files: 0,
                failed_files: Vec::new(),
                error: Some(err_msg),
            };
        }
    };

    let client_cfg = match create_client_tls_config(&sender_cert, &fp) {
        Ok(c) => c,
        Err(e) => {
            let err_msg = format!("Failed to build TLS client config: {}", e);
            emit(
                MultiPeerEventType::Failed,
                0,
                0.0,
                Vec::new(),
                None,
                Some(err_msg.clone()),
            );
            return PeerTransferOutcome {
                transfer_id: tid,
                peer_fingerprint: fp,
                peer_name: name,
                peer_addr: addr,
                status: MultiPeerEventType::Failed,
                succeeded_files: 0,
                failed_files: Vec::new(),
                error: Some(err_msg),
            };
        }
    };

    let connector = TlsConnector::from(Arc::new(client_cfg));
    let server_name = ServerName::try_from("localhost".to_string()).unwrap();
    let mut tls_stream = match tokio::time::timeout(
        Duration::from_secs(crate::HANDSHAKE_TIMEOUT_SECS),
        connector.connect(server_name, tcp_stream),
    )
    .await
    {
        Ok(Ok(s)) => s,
        Ok(Err(e)) => {
            let err_msg = format!("TLS handshake failed: {}", e);
            emit(
                MultiPeerEventType::Failed,
                0,
                0.0,
                Vec::new(),
                None,
                Some(err_msg.clone()),
            );
            return PeerTransferOutcome {
                transfer_id: tid,
                peer_fingerprint: fp,
                peer_name: name,
                peer_addr: addr,
                status: MultiPeerEventType::Failed,
                succeeded_files: 0,
                failed_files: Vec::new(),
                error: Some(err_msg),
            };
        }
        Err(_) => {
            let err_msg = "TLS handshake timed out".to_string();
            emit(
                MultiPeerEventType::Failed,
                0,
                0.0,
                Vec::new(),
                None,
                Some(err_msg.clone()),
            );
            return PeerTransferOutcome {
                transfer_id: tid,
                peer_fingerprint: fp,
                peer_name: name,
                peer_addr: addr,
                status: MultiPeerEventType::Failed,
                succeeded_files: 0,
                failed_files: Vec::new(),
                error: Some(err_msg),
            };
        }
    };

    emit(
        MultiPeerEventType::WaitingForApproval,
        0,
        0.0,
        Vec::new(),
        None,
        None,
    );

    match payload {
        MultiPeerPayload::Text(text) => match send_text(&mut tls_stream, &text).await {
            Ok(_) => {
                emit(
                    MultiPeerEventType::Success,
                    total_bytes,
                    0.0,
                    Vec::new(),
                    Some("Message sent successfully".to_string()),
                    None,
                );
                PeerTransferOutcome {
                    transfer_id: tid,
                    peer_fingerprint: fp,
                    peer_name: name,
                    peer_addr: addr,
                    status: MultiPeerEventType::Success,
                    succeeded_files: 1,
                    failed_files: Vec::new(),
                    error: None,
                }
            }
            Err(e) => {
                let err_str = e.to_string();
                if err_str.contains("declined") {
                    emit(
                        MultiPeerEventType::Declined,
                        0,
                        0.0,
                        Vec::new(),
                        Some("Message was declined by recipient".to_string()),
                        None,
                    );
                    PeerTransferOutcome {
                        transfer_id: tid,
                        peer_fingerprint: fp,
                        peer_name: name,
                        peer_addr: addr,
                        status: MultiPeerEventType::Declined,
                        succeeded_files: 0,
                        failed_files: Vec::new(),
                        error: Some("Message was declined by recipient".to_string()),
                    }
                } else {
                    let msg = format!("Message transfer failed: {}", err_str);
                    emit(
                        MultiPeerEventType::Failed,
                        0,
                        0.0,
                        Vec::new(),
                        None,
                        Some(msg.clone()),
                    );
                    PeerTransferOutcome {
                        transfer_id: tid,
                        peer_fingerprint: fp,
                        peer_name: name,
                        peer_addr: addr,
                        status: MultiPeerEventType::Failed,
                        succeeded_files: 0,
                        failed_files: Vec::new(),
                        error: Some(msg),
                    }
                }
            }
        },
        MultiPeerPayload::Batch(batch_items) => {
            let start_time = Instant::now();
            let (prog_tx, mut prog_rx) = tokio::sync::mpsc::unbounded_channel();
            let tx_forward = event_tx.clone();
            let fp_prog = fp.clone();
            let name_prog = name.clone();
            let addr_prog = addr.clone();

            let progress_task = tokio::spawn(async move {
                while let Some(evt) = prog_rx.recv().await {
                    if let Some(ref out_tx) = tx_forward {
                        match evt {
                            TransferProgressEvent::Progress {
                                bytes_transferred,
                                total_bytes: tot,
                            } => {
                                let elapsed = start_time.elapsed().as_secs_f64();
                                let speed_mbps = if elapsed > 0.05 {
                                    (bytes_transferred as f64 / 1_048_576.0) / elapsed
                                } else {
                                    0.0
                                };
                                let _ = out_tx.send(MultiPeerProgressEvent {
                                    session_id,
                                    transfer_id: tid,
                                    peer_fingerprint: fp_prog.clone(),
                                    peer_name: name_prog.clone(),
                                    peer_addr: addr_prog.clone(),
                                    event_type: MultiPeerEventType::Transferring,
                                    bytes_transferred,
                                    total_bytes: tot,
                                    speed_mbps,
                                    total_files,
                                    failed_files: Vec::new(),
                                    message: None,
                                    error: None,
                                });
                            }
                            TransferProgressEvent::SluggishStream {
                                current_speed_bps,
                                consecutive_breaches,
                                ..
                            } => {
                                let _ = out_tx.send(MultiPeerProgressEvent {
                                    session_id,
                                    transfer_id: tid,
                                    peer_fingerprint: fp_prog.clone(),
                                    peer_name: name_prog.clone(),
                                    peer_addr: addr_prog.clone(),
                                    event_type: MultiPeerEventType::SluggishStream,
                                    bytes_transferred: 0,
                                    total_bytes,
                                    speed_mbps: current_speed_bps as f64 / 1_048_576.0,
                                    total_files,
                                    failed_files: Vec::new(),
                                    message: Some(format!(
                                        "Sluggish throughput detected (breach #{})",
                                        consecutive_breaches
                                    )),
                                    error: None,
                                });
                            }
                        }
                    }
                }
            });

            let res = send_batch_with_throughput_monitor(
                &mut tls_stream,
                batch_items,
                target.cancel_rx,
                stall_timeout,
                None,
                Some(prog_tx),
            )
            .await;

            let _ = progress_task.await;

            match res {
                Ok(summary) => {
                    let failed_strs: Vec<String> = summary
                        .failed_files
                        .iter()
                        .map(|f| format!("{}: {}", f.relpath, f.error))
                        .collect();
                    let is_all_ok = failed_strs.is_empty();
                    let status = if is_all_ok {
                        MultiPeerEventType::Success
                    } else {
                        MultiPeerEventType::Failed
                    };
                    let msg = format!(
                        "{}/{} files sent successfully",
                        summary.succeeded_files,
                        summary.succeeded_files + summary.failed_files.len() as u32
                    );
                    let err_opt = if is_all_ok { None } else { Some(msg.clone()) };
                    emit(
                        status,
                        total_bytes,
                        0.0,
                        failed_strs,
                        Some(msg),
                        err_opt.clone(),
                    );
                    PeerTransferOutcome {
                        transfer_id: tid,
                        peer_fingerprint: fp,
                        peer_name: name,
                        peer_addr: addr,
                        status,
                        succeeded_files: summary.succeeded_files,
                        failed_files: summary.failed_files,
                        error: err_opt,
                    }
                }
                Err(e) => {
                    let err_str = e.to_string();
                    if err_str.contains("declined") {
                        let msg = "Transfer was declined by recipient".to_string();
                        emit(
                            MultiPeerEventType::Declined,
                            0,
                            0.0,
                            Vec::new(),
                            Some(msg.clone()),
                            None,
                        );
                        PeerTransferOutcome {
                            transfer_id: tid,
                            peer_fingerprint: fp,
                            peer_name: name,
                            peer_addr: addr,
                            status: MultiPeerEventType::Declined,
                            succeeded_files: 0,
                            failed_files: Vec::new(),
                            error: Some(msg),
                        }
                    } else if err_str.contains("Cancelled") || err_str.contains("cancelled") {
                        let msg = "Transfer was cancelled".to_string();
                        emit(
                            MultiPeerEventType::Cancelled,
                            0,
                            0.0,
                            Vec::new(),
                            Some(msg.clone()),
                            None,
                        );
                        PeerTransferOutcome {
                            transfer_id: tid,
                            peer_fingerprint: fp,
                            peer_name: name,
                            peer_addr: addr,
                            status: MultiPeerEventType::Cancelled,
                            succeeded_files: 0,
                            failed_files: Vec::new(),
                            error: None,
                        }
                    } else {
                        let msg = format!("Batch transfer failed: {}", err_str);
                        emit(
                            MultiPeerEventType::Failed,
                            0,
                            0.0,
                            Vec::new(),
                            None,
                            Some(msg.clone()),
                        );
                        PeerTransferOutcome {
                            transfer_id: tid,
                            peer_fingerprint: fp,
                            peer_name: name,
                            peer_addr: addr,
                            status: MultiPeerEventType::Failed,
                            succeeded_files: 0,
                            failed_files: Vec::new(),
                            error: Some(msg),
                        }
                    }
                }
            }
        }
    }
}
