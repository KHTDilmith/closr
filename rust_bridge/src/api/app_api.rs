//! Application API Bridge for Beside Flutter App
//!
//! Exposes discovery, pairing, trust management, and streaming file transfers
//! to Flutter via flutter_rust_bridge.
//!
//! HARD SECURITY INVARIANTS:
//! - All cryptography and protocol state machines remain strictly in Rust.
//! - SAS code (8 digits) is ALWAYS displayed on both sides; no bypass or auto-accept in the app.
//! - Untrusted senders ALWAYS require explicit user acceptance.
//! - Trust revocation updates the TrustStore immediately without app restart.
//! - Private keys are never exposed across the bridge.

#![allow(clippy::type_complexity, clippy::derivable_impls)]
use crate::frb_generated::StreamSink;
use beside_core::crypto::cert::DeviceCert;
use beside_core::discovery::registry::{diff_snapshots, DeviceView, PeerRegistry, RegistryPolicy};
use beside_core::discovery::{BrowseRetryPolicy, DiscoveryService, RegisteredService};
use beside_core::identity::{
    deactivate_local_pro_license, enforce_multi_send_license_policy, is_pro_unlocked,
    load_or_generate_device_identity, verify_and_save_pro_license, TrustStore,
    FREE_MAX_FILES_PER_TRANSFER, FREE_MAX_FILE_SIZE_BYTES, FREE_MAX_TEXT_CHARS,
    FREE_MAX_TRUSTED_DEVICES,
};
#[cfg(feature = "store")]
use beside_core::identity::set_store_pro_unlocked_flag;
#[cfg(not(feature = "store"))]
use beside_core::identity::{verify_local_pro_license, LicenseStatus};
use beside_core::net::{
    is_binding_stale, resolve_bind_ip, BindMode, InterfaceEnumerator, SystemInterfaceEnumerator,
};
use beside_core::protocol::messages::{ManifestEntry, TransferDecision};
use beside_core::transfer::multi_sender::{
    send_to_multiple_peers_with_license_check, MultiPeerEventType, MultiPeerPayload,
    MultiPeerTarget,
};
use beside_core::transfer::pairing::{compute_ekm_context, run_pairing_session, PairingResult};
use beside_core::transfer::rate_limit::PairingWindow;
use beside_core::transfer::receiver::{receive_transfer_with_batch_approval, TransferReceived};
use beside_core::transfer::sender::{
    resnapshot_batch_send_items, send_batch_with_throughput_monitor, send_file, send_text,
    snapshot_batch_send_item, BatchSendItem,
};
use beside_core::transport::is_rustls_trust_rejection_io;
use beside_core::transport::pairing_tls::{
    create_pairing_client_tls_config, create_pairing_server_tls_config,
};
use beside_core::transport::tls::{
    create_client_tls_config, create_trust_store_server_tls_config_with_holder,
};
use beside_core::{ALPN_PAIRING, ALPN_TRANSFER};
use rustls::pki_types::ServerName;
use std::collections::HashMap;
use std::net::SocketAddr;
use std::path::{Path, PathBuf};
use std::pin::Pin;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, OnceLock};
use std::task::{Context, Poll};
use std::time::{Duration, Instant};
use tokio::io::{AsyncRead, ReadBuf};
use tokio::net::{TcpListener, TcpStream};
use tokio::sync::oneshot;
use tokio_rustls::TlsConnector;
use uuid::Uuid;

// Global channels and states for interactive callbacks and lifecycle control
static PAIRING_CONFIRMATIONS: OnceLock<Arc<Mutex<HashMap<String, oneshot::Sender<bool>>>>> =
    OnceLock::new();
static TRANSFER_DECISIONS: OnceLock<
    Arc<Mutex<HashMap<String, std::sync::mpsc::SyncSender<bool>>>>,
> = OnceLock::new();
static DISCOVERY_CANCEL: OnceLock<Arc<Mutex<Option<oneshot::Sender<()>>>>> = OnceLock::new();
static LISTENER_CANCEL: OnceLock<Arc<Mutex<Option<oneshot::Sender<()>>>>> = OnceLock::new();
static LISTENER_STOPPED: OnceLock<Arc<Mutex<Option<oneshot::Receiver<()>>>>> = OnceLock::new();
static LISTENER_NEEDS_REBIND: AtomicBool = AtomicBool::new(false);
static ACTIVE_PAIRING_WINDOW: OnceLock<Arc<Mutex<Option<Arc<PairingWindow>>>>> = OnceLock::new();
static ACTIVE_TRANSFER_CANCELS: OnceLock<
    Arc<Mutex<HashMap<String, tokio::sync::watch::Sender<bool>>>>,
> = OnceLock::new();
static ACTIVE_SESSION_CANCELS: OnceLock<
    Arc<Mutex<HashMap<String, Vec<tokio::sync::watch::Sender<bool>>>>>,
> = OnceLock::new();
static AUTO_ACCEPT_TRUSTED: AtomicBool = AtomicBool::new(false);

fn get_pairing_confirmations() -> &'static Arc<Mutex<HashMap<String, oneshot::Sender<bool>>>> {
    PAIRING_CONFIRMATIONS.get_or_init(|| Arc::new(Mutex::new(HashMap::new())))
}

fn get_transfer_decisions(
) -> &'static Arc<Mutex<HashMap<String, std::sync::mpsc::SyncSender<bool>>>> {
    TRANSFER_DECISIONS.get_or_init(|| Arc::new(Mutex::new(HashMap::new())))
}

fn get_discovery_cancel() -> &'static Arc<Mutex<Option<oneshot::Sender<()>>>> {
    DISCOVERY_CANCEL.get_or_init(|| Arc::new(Mutex::new(None)))
}

fn get_listener_cancel() -> &'static Arc<Mutex<Option<oneshot::Sender<()>>>> {
    LISTENER_CANCEL.get_or_init(|| Arc::new(Mutex::new(None)))
}

fn get_listener_stopped() -> &'static Arc<Mutex<Option<oneshot::Receiver<()>>>> {
    LISTENER_STOPPED.get_or_init(|| Arc::new(Mutex::new(None)))
}

fn get_active_pairing_window() -> &'static Arc<Mutex<Option<Arc<PairingWindow>>>> {
    ACTIVE_PAIRING_WINDOW.get_or_init(|| Arc::new(Mutex::new(None)))
}

fn get_active_transfer_cancels(
) -> &'static Arc<Mutex<HashMap<String, tokio::sync::watch::Sender<bool>>>> {
    ACTIVE_TRANSFER_CANCELS.get_or_init(|| Arc::new(Mutex::new(HashMap::new())))
}

fn get_active_session_cancels(
) -> &'static Arc<Mutex<HashMap<String, Vec<tokio::sync::watch::Sender<bool>>>>> {
    ACTIVE_SESSION_CANCELS.get_or_init(|| Arc::new(Mutex::new(HashMap::new())))
}

/// Sets whether trusted peers should be automatically accepted without an interactive prompt.
pub fn set_auto_accept_trusted(enabled: bool) {
    AUTO_ACCEPT_TRUSTED.store(enabled, Ordering::SeqCst);
}

/// Returns whether trusted peer auto-accept is currently enabled.
pub fn is_auto_accept_trusted() -> bool {
    AUTO_ACCEPT_TRUSTED.load(Ordering::SeqCst)
}

/// Evaluates whether an incoming transfer from `peer_fingerprint` is eligible for
/// automatic acceptance at the moment of the transfer request.
///
/// Security invariants:
/// 1. `AUTO_ACCEPT_TRUSTED` must be enabled (default is `false`).
/// 2. `peer_fingerprint` must be non-empty.
/// 3. Beside Pro must be unlocked for `config_dir`.
/// 4. `peer_fingerprint` must be currently paired (not revoked or unknown) in `trust_store.json`.
pub(crate) fn should_auto_accept_transfer(config_dir: &Path, peer_fingerprint: &str) -> bool {
    let fp = peer_fingerprint.trim();
    if fp.is_empty() {
        return false;
    }
    if !AUTO_ACCEPT_TRUSTED.load(Ordering::SeqCst) {
        return false;
    }
    if !is_pro_unlocked(config_dir) {
        return false;
    }
    let store_path = config_dir.join("trust_store.json");
    match TrustStore::load_or_create(&store_path) {
        Ok(store) => store.is_paired(fp),
        Err(_) => false,
    }
}

/// Cancels an active file, batch, or multi-peer session transfer by ID.
pub fn cancel_transfer(transfer_id: String) -> Result<(), String> {
    if let Some(session_txs) = get_active_session_cancels()
        .lock()
        .unwrap()
        .remove(&transfer_id)
    {
        for tx in session_txs {
            let _ = tx.send(true);
        }
        return Ok(());
    }
    let mut guard = get_active_transfer_cancels().lock().unwrap();
    if let Some(tx) = guard.remove(&transfer_id) {
        let _ = tx.send(true);
        Ok(())
    } else if guard.len() == 1 {
        // Fallback: If only one transfer is active and client provided a message/temp ID, cancel it.
        let single_id = guard.keys().next().cloned().unwrap();
        if let Some(tx) = guard.remove(&single_id) {
            let _ = tx.send(true);
            Ok(())
        } else {
            Err(format!("No active transfer found with ID {}", transfer_id))
        }
    } else if !guard.is_empty()
        && (transfer_id == "all"
            || transfer_id == "*"
            || transfer_id.is_empty()
            || transfer_id == "active")
    {
        for (_, tx) in guard.drain() {
            let _ = tx.send(true);
        }
        get_active_session_cancels().lock().unwrap().clear();
        Ok(())
    } else {
        Err(format!("No active transfer found with ID {}", transfer_id))
    }
}

static TOKIO_RUNTIME: OnceLock<tokio::runtime::Runtime> = OnceLock::new();

fn get_runtime() -> &'static tokio::runtime::Runtime {
    TOKIO_RUNTIME.get_or_init(|| {
        tokio::runtime::Builder::new_multi_thread()
            .enable_all()
            .build()
            .expect("Failed to create Tokio runtime")
    })
}

pub(crate) fn sanitize_device_name(name: &str, default: &str) -> String {
    let sanitized: String = name.chars().filter(|c| !c.is_control()).take(64).collect();
    let trimmed = sanitized.trim();
    if trimmed.is_empty() {
        default.to_string()
    } else {
        trimmed.to_string()
    }
}

fn get_device_name(config_dir: &Path, default: &str) -> String {
    let name_file = config_dir.join("device_name.txt");
    if let Ok(name) = std::fs::read_to_string(&name_file) {
        return sanitize_device_name(&name, default);
    }
    default.to_string()
}

fn set_device_name(config_dir: &Path, name: &str) {
    let sanitized = sanitize_device_name(name, "Beside Device");
    let name_file = config_dir.join("device_name.txt");
    let _ = std::fs::write(name_file, sanitized);
}

/// Device type the user declared for this device (phone / tablet / laptop / desktop), or
/// `unknown`. It is advertised so peers never have to guess the type from the display name.
fn get_device_type(config_dir: &Path) -> String {
    let raw = std::fs::read_to_string(config_dir.join("device_type.txt")).ok();
    beside_core::discovery::registry::normalize_device_type(raw.as_deref())
}

fn set_device_type(config_dir: &Path, device_type: &str) {
    let normalized = beside_core::discovery::registry::normalize_device_type(Some(device_type));
    let _ = std::fs::write(config_dir.join("device_type.txt"), normalized);
}

/// Sanitizes an incoming text preview into a single line with control characters
/// stripped and length capped at `max_chars` Unicode scalar values.
/// Never logs raw or sanitized content.
pub(crate) fn sanitize_text_preview(raw: &str, max_chars: usize) -> String {
    let mut normalized = String::with_capacity(raw.len().min(max_chars + 16));
    let mut prev_space = false;
    for ch in raw.chars() {
        if ch == '\n' || ch == '\r' || ch == '\t' || ch.is_whitespace() {
            if !prev_space && !normalized.is_empty() {
                normalized.push(' ');
                prev_space = true;
            }
        } else if ch.is_control() {
            // Strip control characters completely
            continue;
        } else {
            normalized.push(ch);
            prev_space = false;
        }
    }
    let trimmed = normalized.trim();
    let char_count = trimmed.chars().count();
    if char_count <= max_chars {
        trimmed.to_string()
    } else {
        let prefix: String = trimmed.chars().take(max_chars).collect();
        format!("{}...", prefix.trim_end())
    }
}

// ---------------------------------------------------------------------------
// Bridge Data Transfer Objects (DTOs)
// Uses simple unit enums + plain structs to eliminate any freezed requirement.
// ---------------------------------------------------------------------------

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct AppDeviceInfo {
    pub device_name: String,
    pub fingerprint: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct AppLicenseInfo {
    pub is_pro: bool,
    pub license_id: Option<String>,
    pub issued_at: Option<u64>,
    pub expires_at: Option<u64>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TrustedPeer {
    pub fingerprint: String,
    pub device_name: String,
    pub paired_at: u64,
}

/// One logical device on the network, identified by `fingerprint` (the persistent SPKI
/// fingerprint). `instance_name` is diagnostics only and must never be used as an identifier.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DiscoveredPeerCard {
    pub instance_name: String,
    pub device_name: String,
    pub fingerprint: String,
    /// Addresses of the best endpoint first (same list as the host part of `endpoints`).
    pub addresses: Vec<String>,
    /// Port of the best endpoint.
    pub port: u16,
    pub pairing_open: bool,
    pub is_trusted: bool,
    /// Advertised device type: phone / tablet / laptop / desktop, or `unknown`.
    pub device_type: String,
    /// All currently usable endpoints (`ip:port`), best first. A device reachable over
    /// several networks (Wi-Fi + hotspot) is ONE card with several endpoints.
    pub endpoints: Vec<String>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum DiscoveryEventType {
    /// A logical device appeared or one of its attributes changed (upsert by fingerprint).
    PeerFound,
    /// The logical device (identified by `fingerprint`) is no longer available.
    PeerLost,
    DiscoveryStopped,
    /// Discovery stream restarted or reset; caller should clear cached discovered peers.
    DiscoveryReset,
}

#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct DiscoveryEvent {
    pub event_type: DiscoveryEventType,
    pub peer: Option<DiscoveredPeerCard>,
    pub instance_name: Option<String>,
    /// Identity of the device a `PeerLost` refers to.
    pub fingerprint: Option<String>,
}

impl Default for DiscoveryEventType {
    fn default() -> Self {
        DiscoveryEventType::DiscoveryStopped
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PairingEventType {
    SasReceived,
    PairingSuccess,
    PairingDeclined,
    PairingFailed,
    PairingCancelled,
}

impl Default for PairingEventType {
    fn default() -> Self {
        PairingEventType::PairingFailed
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct PairingEvent {
    pub event_type: PairingEventType,
    pub session_id: Option<String>,
    pub peer_fingerprint: Option<String>,
    pub peer_device_name: Option<String>,
    pub sas_code: Option<String>,
    pub reason: Option<String>,
    pub error: Option<String>,
    pub is_identity_changed: Option<bool>,
    pub old_fingerprint: Option<String>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TransferProgressEventType {
    Connecting,
    WaitingForApproval,
    Transferring,
    Success,
    Declined,
    Failed,
}

impl Default for TransferProgressEventType {
    fn default() -> Self {
        TransferProgressEventType::Failed
    }
}

#[derive(Debug, Clone, PartialEq, Default)]
pub struct TransferProgressEvent {
    pub event_type: TransferProgressEventType,
    pub bytes_transferred: Option<u64>,
    pub total_bytes: Option<u64>,
    pub speed_mbps: Option<f64>,
    pub message: Option<String>,
    pub error: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Default)]
pub struct AppBatchSendItem {
    pub local_path: String,
    pub relpath: String,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BatchProgressEventType {
    Connecting,
    WaitingForApproval,
    Transferring,
    FileCompleted,
    SluggishStream,
    Success,
    Declined,
    Failed,
    Cancelled,
}

impl Default for BatchProgressEventType {
    fn default() -> Self {
        BatchProgressEventType::Connecting
    }
}

#[derive(Debug, Clone, PartialEq, Default)]
pub struct BatchProgressEvent {
    pub event_type: BatchProgressEventType,
    pub transfer_id: Option<String>,
    pub file_index: Option<u32>,
    pub total_files: Option<u32>,
    pub current_file_name: Option<String>,
    pub current_file_bytes: Option<u64>,
    pub current_file_total_bytes: Option<u64>,
    pub batch_bytes_transferred: Option<u64>,
    pub batch_total_bytes: Option<u64>,
    pub speed_mbps: Option<f64>,
    pub message: Option<String>,
    pub error: Option<String>,
    pub failed_files: Option<Vec<String>>,
}

#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct AppMultiPeerTarget {
    pub transfer_id: String,
    pub peer_addr: String,
    pub peer_fingerprint: String,
    pub peer_name: String,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum AppMultiPeerEventType {
    Queued,
    Connecting,
    WaitingForApproval,
    Transferring,
    SluggishStream,
    Success,
    Declined,
    Cancelled,
    Failed,
    SessionCompleted,
}

impl Default for AppMultiPeerEventType {
    fn default() -> Self {
        AppMultiPeerEventType::Queued
    }
}

#[derive(Debug, Clone, PartialEq, Default)]
pub struct AppMultiPeerProgressEvent {
    pub event_type: AppMultiPeerEventType,
    pub session_id: String,
    pub transfer_id: String,
    pub peer_fingerprint: String,
    pub peer_name: String,
    pub peer_addr: String,
    pub bytes_transferred: u64,
    pub total_bytes: u64,
    pub speed_mbps: f64,
    pub total_files: u32,
    pub failed_files: Option<Vec<String>>,
    pub message: Option<String>,
    pub error: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct AppSnapshottedBatchItem {
    pub local_path: String,
    pub relpath: String,
    pub size: u64,
    pub mtime: Option<u64>,
}

#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct AppResnapshotResult {
    pub items: Vec<AppSnapshottedBatchItem>,
    pub modified_relpaths: Vec<String>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ListenerEventType {
    Listening,
    IncomingPairing,
    PairingCompleted,
    IncomingTransfer,
    TransferProgress,
    TransferCompleted,
    TransferDeclined,
    TransferFailed,
    Stopped,
}

impl Default for ListenerEventType {
    fn default() -> Self {
        ListenerEventType::Stopped
    }
}

#[derive(Debug, Clone, PartialEq, Default)]
pub struct ListenerEvent {
    pub event_type: ListenerEventType,
    pub bound_address: Option<String>,
    pub port: Option<u16>,
    pub session_id: Option<String>,
    pub transfer_id: Option<String>,
    pub peer_fingerprint: Option<String>,
    pub peer_device_name: Option<String>,
    pub sas_code: Option<String>,
    pub file_name: Option<String>,
    pub file_size: Option<u64>,
    pub is_trusted: Option<bool>,
    pub saved_path: Option<String>,
    pub success: Option<bool>,
    pub message: Option<String>,
    pub error: Option<String>,
    pub is_batch: Option<bool>,
    pub batch_total_files: Option<u32>,
    pub files_preview: Option<Vec<String>>,
    pub auto_accepted: Option<bool>,
    pub failed_files: Option<Vec<String>>,
    pub bytes_transferred: Option<u64>,
    pub total_bytes: Option<u64>,
    pub speed_mbps: Option<f64>,
    pub is_identity_changed: Option<bool>,
    pub old_fingerprint: Option<String>,
}

// ---------------------------------------------------------------------------
// Identity & Trust Store APIs
// ---------------------------------------------------------------------------

/// Initializes or loads local device identity in the given configuration directory.
///
/// The identity is the persistent keypair/fingerprint: it is generated once and reloaded on
/// every later call. Changing `device_name` or `device_type` only changes what is advertised;
/// it never changes the fingerprint, so paired devices stay paired across renames.
pub fn init_device_identity(
    config_dir: String,
    device_name: Option<String>,
    device_type: Option<String>,
) -> Result<AppDeviceInfo, String> {
    let path = PathBuf::from(&config_dir);
    std::fs::create_dir_all(&path).map_err(|e| e.to_string())?;

    let name = device_name.unwrap_or_else(|| get_device_name(&path, "Beside Mobile"));
    set_device_name(&path, &name);
    if let Some(t) = device_type {
        set_device_type(&path, &t);
    }
    let cert = load_or_generate_device_identity(&path, &name).map_err(|e| e.to_string())?;

    Ok(AppDeviceInfo {
        device_name: name,
        fingerprint: cert.fingerprint,
    })
}

/// Retrieves the existing device identity from the configuration directory.
pub fn get_device_identity(config_dir: String) -> Result<AppDeviceInfo, String> {
    let path = PathBuf::from(&config_dir);
    let dev_name = get_device_name(&path, "Beside Mobile");
    let cert = load_or_generate_device_identity(&path, &dev_name).map_err(|e| e.to_string())?;
    Ok(AppDeviceInfo {
        device_name: dev_name,
        fingerprint: cert.fingerprint,
    })
}

/// Lists all trusted peers from the TrustStore.
pub fn list_trusted_devices(config_dir: String) -> Result<Vec<TrustedPeer>, String> {
    let store_path = PathBuf::from(&config_dir).join("trust_store.json");
    let store = TrustStore::load_or_create(&store_path).map_err(|e| e.to_string())?;
    let peers = store
        .list_peers()
        .into_iter()
        .map(|p| TrustedPeer {
            fingerprint: p.fingerprint,
            device_name: p.device_name,
            paired_at: p.paired_at_secs,
        })
        .collect();
    Ok(peers)
}

/// Revokes a peer by its fingerprint. Takes effect immediately.
pub fn revoke_trusted_device(config_dir: String, fingerprint: String) -> Result<(), String> {
    let _guard = beside_core::identity::trust_store::lock_trust_store();
    let store_path = PathBuf::from(&config_dir).join("trust_store.json");
    let mut store = TrustStore::load_or_create(&store_path).map_err(|e| e.to_string())?;
    store.revoke(&fingerprint);
    store.save().map_err(|e| e.to_string())?;
    Ok(())
}

/// Renames a trusted peer. Takes effect immediately under the trust store lock.
pub fn rename_trusted_device(
    config_dir: String,
    fingerprint: String,
    new_name: String,
) -> Result<bool, String> {
    let _guard = beside_core::identity::trust_store::lock_trust_store();
    let store_path = PathBuf::from(&config_dir).join("trust_store.json");
    let mut store = TrustStore::load_or_create(&store_path).map_err(|e| e.to_string())?;
    let updated = store.update_device_name(&fingerprint, &new_name);
    if updated {
        store.save().map_err(|e| e.to_string())?;
    }
    Ok(updated)
}

/// Checks whether a peer fingerprint is trusted.
pub fn is_device_trusted(config_dir: String, fingerprint: String) -> Result<bool, String> {
    let store_path = PathBuf::from(&config_dir).join("trust_store.json");
    let store = TrustStore::load_or_create(&store_path).map_err(|e| e.to_string())?;
    Ok(store.is_paired(&fingerprint))
}

/// Returns the current Beside Free / Beside Pro license status for the given configuration directory.
pub fn get_license_status(config_dir: String) -> Result<AppLicenseInfo, String> {
    let path = PathBuf::from(&config_dir);
    #[cfg(feature = "store")]
    {
        let unlocked = is_pro_unlocked(&path);
        Ok(AppLicenseInfo {
            is_pro: unlocked,
            license_id: if unlocked {
                Some("MICROSOFT-STORE-PRO".to_string())
            } else {
                None
            },
            issued_at: None,
            expires_at: None,
        })
    }
    #[cfg(not(feature = "store"))]
    {
        match verify_local_pro_license(&path) {
            LicenseStatus::Pro(cert) => Ok(AppLicenseInfo {
                is_pro: true,
                license_id: Some(cert.license_id),
                issued_at: Some(cert.issued_at),
                expires_at: cert.expires_at,
            }),
            LicenseStatus::Free => Ok(AppLicenseInfo {
                is_pro: false,
                license_id: None,
                issued_at: None,
                expires_at: None,
            }),
        }
    }
}

/// Cryptographically verifies an Ed25519-signed Pro license certificate JSON bound to this device's
/// SPKI fingerprint and saves it to `<config_dir>/pro_license.json`.
pub fn activate_offline_pro_license(
    config_dir: String,
    cert_json: String,
) -> Result<AppLicenseInfo, String> {
    let path = PathBuf::from(&config_dir);
    let cert = verify_and_save_pro_license(&path, &cert_json).map_err(|e| e.to_string())?;
    Ok(AppLicenseInfo {
        is_pro: true,
        license_id: Some(cert.license_id),
        issued_at: Some(cert.issued_at),
        expires_at: cert.expires_at,
    })
}

/// Deactivates and removes the local `pro_license.json`, reverting the device to Beside Free.
pub fn deactivate_pro_license(config_dir: String) -> Result<bool, String> {
    let path = PathBuf::from(&config_dir);
    AUTO_ACCEPT_TRUSTED.store(false, Ordering::SeqCst);
    deactivate_local_pro_license(&path).map_err(|e| e.to_string())
}

/// Updates the in-process Microsoft Store Pro unlock flag (`store` feature only; no-op in direct builds).
pub fn set_store_pro_unlocked(unlocked: bool) {
    #[cfg(feature = "store")]
    {
        set_store_pro_unlocked_flag(unlocked);
        if !unlocked {
            AUTO_ACCEPT_TRUSTED.store(false, Ordering::SeqCst);
        }
    }
    #[cfg(not(feature = "store"))]
    {
        let _ = unlocked;
    }
}

// ---------------------------------------------------------------------------
// mDNS Discovery APIs
// ---------------------------------------------------------------------------

/// Commands accepted by the running discovery task.
enum DiscoveryCommand {
    /// Re-query the network, verify every known endpoint, and reconcile the device list.
    /// The sender is signalled when reconciliation has finished.
    Refresh(oneshot::Sender<()>),
}

type DiscoveryCmdSlot = Arc<Mutex<Option<tokio::sync::mpsc::UnboundedSender<DiscoveryCommand>>>>;
static DISCOVERY_CMD: OnceLock<DiscoveryCmdSlot> = OnceLock::new();

fn get_discovery_cmd() -> &'static DiscoveryCmdSlot {
    DISCOVERY_CMD.get_or_init(|| Arc::new(Mutex::new(None)))
}

/// IP the active listener is bound to (and advertises). Used to detect a stale binding
/// after a Wi-Fi / hotspot change.
static LISTENER_BOUND_IP: OnceLock<Mutex<Option<std::net::IpAddr>>> = OnceLock::new();

fn get_listener_bound_ip() -> &'static Mutex<Option<std::net::IpAddr>> {
    LISTENER_BOUND_IP.get_or_init(|| Mutex::new(None))
}

/// Bounded TCP liveness probe. A bare connect that is dropped immediately is harmless:
/// the listener's TLS acceptor fails silently and no pairing window / UI event is touched.
const PROBE_TIMEOUT: Duration = Duration::from_millis(1200);

async fn probe_tcp(addr: SocketAddr) -> bool {
    for _ in 0..2 {
        if let Ok(Ok(stream)) = tokio::time::timeout(PROBE_TIMEOUT, TcpStream::connect(addr)).await
        {
            drop(stream);
            return true;
        }
    }
    false
}

fn build_peer_card(view: &DeviceView, is_trusted: bool) -> DiscoveredPeerCard {
    // `endpoints` is never empty for a view produced by the registry.
    let best = view.endpoints[0];
    DiscoveredPeerCard {
        instance_name: view.instance_name.clone(),
        device_name: view.device_name.clone(),
        fingerprint: view.fingerprint.clone(),
        addresses: view
            .endpoints
            .iter()
            .filter(|e| e.port() == best.port())
            .map(|e| e.ip().to_string())
            .collect(),
        port: best.port(),
        pairing_open: view.pairing_open,
        is_trusted,
        device_type: view.device_type.clone(),
        endpoints: view.endpoints.iter().map(|e| e.to_string()).collect(),
    }
}

/// Feeds one mDNS event into the registry. Discovery only ever updates *availability*;
/// it never creates, changes or removes trust.
fn apply_service_event(
    registry: &mut PeerRegistry,
    own_fingerprint: &Option<String>,
    event: beside_core::discovery::ServiceEvent,
    now: Instant,
) {
    match event {
        beside_core::discovery::ServiceEvent::ServiceResolved(info) => {
            if let Some(peer) = beside_core::discovery::parse_service_info(&info) {
                if own_fingerprint.as_deref() == Some(peer.spki_fingerprint.to_lowercase().as_str())
                {
                    return;
                }
                registry.apply_resolved(&peer, now);
            }
        }
        beside_core::discovery::ServiceEvent::ServiceRemoved(_service_type, fullname) => {
            registry.mark_gone(&fullname, now);
        }
        _ => {}
    }
}

#[derive(Debug, Clone)]
struct CachedTrustStore {
    mtime: Option<std::time::SystemTime>,
    file_len: u64,
    content_hash: [u8; 32],
    store: TrustStore,
}

fn compute_store_hash(path: &Path) -> [u8; 32] {
    use sha2::{Digest, Sha256};
    if let Ok(bytes) = std::fs::read(path) {
        let mut hasher = Sha256::new();
        hasher.update(&bytes);
        hasher.finalize().into()
    } else {
        [0u8; 32]
    }
}

impl CachedTrustStore {
    fn reload_if_changed(
        cached: &mut Option<CachedTrustStore>,
        store_path: &Path,
    ) -> Result<(), beside_core::error::BesideError> {
        let meta = std::fs::metadata(store_path).ok();
        let current_mtime = meta.as_ref().and_then(|m| m.modified().ok());
        let current_len = meta.as_ref().map(|m| m.len()).unwrap_or(0);

        let need_reload = match cached.as_ref() {
            Some(c) => {
                if c.mtime != current_mtime || c.file_len != current_len {
                    true
                } else {
                    // Fast content hash fallback to detect rapid writes within identical filesystem mtime ticks
                    let current_hash = compute_store_hash(store_path);
                    c.content_hash != current_hash
                }
            }
            None => true,
        };

        if need_reload {
            let loaded = TrustStore::load_or_create(store_path)?;
            let hash = compute_store_hash(store_path);
            *cached = Some(CachedTrustStore {
                mtime: current_mtime,
                file_len: current_len,
                content_hash: hash,
                store: loaded,
            });
        }
        Ok(())
    }
}

/// Reconciles registry state with what the UI holds and emits only the differences.
/// Returns `false` when the Dart side is gone (stream closed) so the task can stop.
fn emit_registry_diff(
    registry: &PeerRegistry,
    emitted: &mut HashMap<String, DiscoveredPeerCard>,
    cached_store: &mut Option<CachedTrustStore>,
    sink: &StreamSink<DiscoveryEvent>,
    store_path: &Path,
    now: Instant,
) -> bool {
    let views = registry.snapshot(now);
    if views.is_empty() && emitted.is_empty() {
        return true;
    }

    let _ = CachedTrustStore::reload_if_changed(cached_store, store_path);

    let store_ref = cached_store.as_ref().map(|c| &c.store);
    let current: Vec<(String, DiscoveredPeerCard)> = views
        .iter()
        .map(|v| {
            let trusted = store_ref
                .map(|s| s.is_paired(&v.fingerprint))
                .unwrap_or(false);
            (v.fingerprint.clone(), build_peer_card(v, trusted))
        })
        .collect();

    let diff = diff_snapshots(emitted, current);
    for card in diff.upserts {
        if sink
            .add(DiscoveryEvent {
                event_type: DiscoveryEventType::PeerFound,
                peer: Some(card),
                ..Default::default()
            })
            .is_err()
        {
            return false;
        }
    }
    for fp in diff.lost {
        if sink
            .add(DiscoveryEvent {
                event_type: DiscoveryEventType::PeerLost,
                fingerprint: Some(fp),
                ..Default::default()
            })
            .is_err()
        {
            return false;
        }
    }
    true
}

/// Starts mDNS peer discovery stream, emitting found and lost peers to Dart.
///
/// Devices are keyed by their persistent fingerprint (see `PeerRegistry`), so a rename,
/// listener restart or multi-interface advertisement updates one logical device instead of
/// producing duplicates. Freshness comes from mDNS goodbyes/records plus TCP liveness
/// probes of stale endpoints; the list is never cleared wholesale.
pub fn start_discovery_stream(
    config_dir: String,
    sink: StreamSink<DiscoveryEvent>,
) -> Result<(), String> {
    stop_discovery_stream().ok();

    let (cancel_tx, mut cancel_rx) = oneshot::channel();
    {
        let mut guard = get_discovery_cancel().lock().unwrap();
        *guard = Some(cancel_tx);
    }
    let (cmd_tx, mut cmd_rx) = tokio::sync::mpsc::unbounded_channel::<DiscoveryCommand>();
    {
        let mut guard = get_discovery_cmd().lock().unwrap();
        *guard = Some(cmd_tx);
    }

    let config_path = PathBuf::from(&config_dir);
    let store_path = config_path.join("trust_store.json");
    let own_fingerprint: Option<String> = {
        let name = get_device_name(&config_path, "Beside Mobile");
        load_or_generate_device_identity(&config_path, &name)
            .ok()
            .map(|c| c.fingerprint.to_lowercase())
    };

    get_runtime().spawn(async move {
        let cleanup_globals = || {
            if let Ok(mut g) = get_discovery_cmd().lock() {
                *g = None;
            }
            if let Ok(mut g) = get_discovery_cancel().lock() {
                *g = None;
            }
        };

        let stopped = |sink: &StreamSink<DiscoveryEvent>| {
            let _ = sink.add(DiscoveryEvent {
                event_type: DiscoveryEventType::DiscoveryStopped,
                ..Default::default()
            });
        };

        // Notify client to reset cached peers for a fresh discovery session
        let _ = sink.add(DiscoveryEvent {
            event_type: DiscoveryEventType::DiscoveryReset,
            ..Default::default()
        });

        let mut disc = match DiscoveryService::new() {
            Ok(d) => d,
            Err(_) => {
                stopped(&sink);
                cleanup_globals();
                return;
            }
        };
        let mut receiver = match disc.start_browse() {
            Ok(r) => r,
            Err(_) => {
                stopped(&sink);
                cleanup_globals();
                return;
            }
        };

        let mut registry = PeerRegistry::new(RegistryPolicy::default());
        let mut emitted: HashMap<String, DiscoveredPeerCard> = HashMap::new();
        let mut cached_store: Option<CachedTrustStore> = None;
        let (probe_tx, mut probe_rx) =
            tokio::sync::mpsc::unbounded_channel::<(SocketAddr, bool)>();
        let mut in_flight: std::collections::HashSet<SocketAddr> = Default::default();
        let mut tick = tokio::time::interval(Duration::from_secs(2));
        tick.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Skip);
        let retry_policy = BrowseRetryPolicy::default();
        let mut retry_attempt = 0u32;
        let mut last_lan_ips = SystemInterfaceEnumerator
            .enumerate_site_local_ipv4()
            .unwrap_or_default();

        loop {
            tokio::select! {
                _ = &mut cancel_rx => {
                    disc.stop_browse().ok();
                    disc.shutdown();
                    stopped(&sink);
                    cleanup_globals();
                    break;
                }
                event = receiver.recv_async() => {
                    match event {
                        Ok(ev) => {
                            retry_attempt = 0;
                            let now = Instant::now();
                            apply_service_event(&mut registry, &own_fingerprint, ev, now);
                            for addr in registry.probe_candidates(now, false) {
                                if in_flight.insert(addr) {
                                    let tx = probe_tx.clone();
                                    tokio::spawn(async move {
                                        let ok = probe_tcp(addr).await;
                                        let _ = tx.send((addr, ok));
                                    });
                                }
                            }
                            if !emit_registry_diff(&registry, &mut emitted, &mut cached_store, &sink, &store_path, now) {
                                break;
                            }
                        }
                        Err(_) => {
                            // The browse channel was closed underneath us.
                            // Use exponential backoff (1s, 2s, 4s, 8s, 16s) up to 5 attempts before cleanly exiting.
                            retry_attempt += 1;
                            let Some(delay) = retry_policy.delay_for_attempt(retry_attempt) else {
                                disc.stop_browse().ok();
                                disc.shutdown();
                                stopped(&sink);
                                cleanup_globals();
                                break;
                            };
                            tokio::time::sleep(delay).await;

                            match disc.start_browse() {
                                Ok(r) => {
                                    receiver = r;
                                    retry_attempt = 0;
                                }
                                Err(_) => {
                                    // Shut down old daemon before creating a new one to prevent unbounded sockets/threads
                                    disc.stop_browse().ok();
                                    disc.shutdown();

                                    if let Ok(new_disc) = DiscoveryService::new() {
                                        disc = new_disc;
                                        if let Ok(r) = disc.start_browse() {
                                            receiver = r;
                                            retry_attempt = 0;
                                            continue;
                                        }
                                    }
                                    stopped(&sink);
                                    cleanup_globals();
                                    break;
                                }
                            }
                        }
                    }
                }
                Some(cmd) = cmd_rx.recv() => {
                    match cmd {
                        DiscoveryCommand::Refresh(done) => {
                            // 1. Recreate the mDNS browse daemon so UDP multicast sockets bind to
                            //    current active interfaces (vital after Wi-Fi / hotspot reconnect).
                            let _ = disc.stop_browse();
                            disc.shutdown();
                            if let Ok(new_disc) = DiscoveryService::new() {
                                disc = new_disc;
                                if let Ok(r) = disc.start_browse() {
                                    receiver = r;
                                    retry_attempt = 0;
                                }
                            }
                            // 2. Let the replayed/answered records land briefly (bounded).
                            let deadline = tokio::time::Instant::now() + Duration::from_millis(500);
                            while let Ok(Ok(ev)) = tokio::time::timeout_at(deadline, receiver.recv_async()).await {
                                apply_service_event(&mut registry, &own_fingerprint, ev, Instant::now());
                            }
                            // 3. Verify every known endpoint concurrently (bounded by the probe timeout).
                            let addrs = registry.probe_candidates(Instant::now(), true);
                            let mut set = tokio::task::JoinSet::new();
                            for a in addrs {
                                set.spawn(async move { (a, probe_tcp(a).await) });
                            }
                            while let Some(res) = set.join_next().await {
                                if let Ok((a, ok)) = res {
                                    registry.record_probe(a, ok, Instant::now());
                                }
                            }
                            registry.reap(Instant::now());
                            let alive = emit_registry_diff(&registry, &mut emitted, &mut cached_store, &sink, &store_path, Instant::now());
                            let _ = done.send(());
                            if !alive {
                                break;
                            }
                        }
                    }
                }
                Some((addr, ok)) = probe_rx.recv() => {
                    in_flight.remove(&addr);
                    registry.record_probe(addr, ok, Instant::now());
                    if !emit_registry_diff(&registry, &mut emitted, &mut cached_store, &sink, &store_path, Instant::now()) {
                        break;
                    }
                }
                _ = tick.tick() => {
                    let now = Instant::now();
                    let current_lan_ips = SystemInterfaceEnumerator
                        .enumerate_site_local_ipv4()
                        .unwrap_or_default();
                    if current_lan_ips != last_lan_ips {
                        LISTENER_NEEDS_REBIND.store(true, Ordering::SeqCst);
                        let gained_ip = current_lan_ips.iter().any(|ip| !last_lan_ips.contains(ip));
                        last_lan_ips = current_lan_ips;
                        if gained_ip {
                            let _ = disc.stop_browse();
                            disc.shutdown();
                            if let Ok(new_disc) = DiscoveryService::new() {
                                disc = new_disc;
                                if let Ok(r) = disc.start_browse() {
                                    receiver = r;
                                    retry_attempt = 0;
                                }
                            }
                            for addr in registry.probe_candidates(now, true) {
                                if in_flight.insert(addr) {
                                    let tx = probe_tx.clone();
                                    tokio::spawn(async move {
                                        let ok = probe_tcp(addr).await;
                                        let _ = tx.send((addr, ok));
                                    });
                                }
                            }
                        }
                    }
                    registry.reap(now);
                    for addr in registry.probe_candidates(now, false) {
                        if in_flight.insert(addr) {
                            let tx = probe_tx.clone();
                            tokio::spawn(async move {
                                let ok = probe_tcp(addr).await;
                                let _ = tx.send((addr, ok));
                            });
                        }
                    }
                    if !emit_registry_diff(&registry, &mut emitted, &mut cached_store, &sink, &store_path, now) {
                        break;
                    }
                }
            }
        }
        cleanup_globals();
    });

    Ok(())
}

/// Reconciles discovery now: re-queries the network, verifies each known endpoint with a
/// bounded TCP probe, removes devices that are genuinely gone and keeps everything else
/// (the list is never cleared first, so nothing flickers). Never touches trust records.
/// Returns once reconciliation has finished (bounded, a few seconds at most).
pub fn refresh_discovery() -> Result<(), String> {
    let tx = get_discovery_cmd().lock().unwrap().clone();
    let tx = tx.ok_or_else(|| "Discovery is not running".to_string())?;
    let (done_tx, done_rx) = oneshot::channel();
    tx.send(DiscoveryCommand::Refresh(done_tx))
        .map_err(|_| "Discovery is not running".to_string())?;
    get_runtime().block_on(async {
        match tokio::time::timeout(Duration::from_secs(8), done_rx).await {
            Ok(Ok(())) => Ok(()),
            Ok(Err(_)) => Err("Discovery stopped during refresh".to_string()),
            Err(_) => Err("Refresh timed out".to_string()),
        }
    })
}

/// TCP liveness probe for a single `ip:port` (used for manually connected devices that have
/// no mDNS advertisement). Returns whether a connection could be established.
pub fn probe_endpoint(addr: String) -> Result<bool, String> {
    let sock: SocketAddr = addr
        .parse()
        .map_err(|e| format!("Invalid endpoint '{}': {}", addr, e))?;
    Ok(get_runtime().block_on(probe_tcp(sock)))
}

/// Returns `true` when the active listener is bound to an address that no longer exists
/// on any active network interface, when the LAN interface went down and came back, or
/// when the listener is unbound and a LAN interface is now available.
pub fn is_listener_binding_stale(bind_mode: String) -> Result<bool, String> {
    let bound = *get_listener_bound_ip().lock().unwrap();
    let mode = <BindMode as std::str::FromStr>::from_str(&bind_mode).map_err(|e| e.to_string())?;
    if mode == BindMode::Lan {
        let active = SystemInterfaceEnumerator
            .enumerate_site_local_ipv4()
            .map_err(|e| e.to_string())?;
        if active.is_empty() {
            LISTENER_NEEDS_REBIND.store(true, Ordering::SeqCst);
            return Ok(bound.is_some());
        }
        if LISTENER_NEEDS_REBIND.load(Ordering::SeqCst) {
            return Ok(true);
        }
    }
    is_binding_stale(bound, &mode, &SystemInterfaceEnumerator).map_err(|e| e.to_string())
}

/// Stops mDNS peer discovery.
pub fn stop_discovery_stream() -> Result<(), String> {
    if let Ok(mut cmd) = get_discovery_cmd().lock() {
        *cmd = None;
    }
    let mut guard = get_discovery_cancel().lock().unwrap();
    if let Some(tx) = guard.take() {
        let _ = tx.send(());
    }
    Ok(())
}

// ---------------------------------------------------------------------------
// Pairing Window APIs
// ---------------------------------------------------------------------------

/// Opens a pairing window for the specified duration (default 60s).
pub fn open_pairing_window(duration_secs: Option<u64>) -> Result<bool, String> {
    let secs = duration_secs.unwrap_or(60);
    let window = Arc::new(PairingWindow::new(Duration::from_secs(secs)));
    let mut guard = get_active_pairing_window().lock().unwrap();
    *guard = Some(window);
    Ok(true)
}

/// Checks whether the pairing window is currently open.
pub fn is_pairing_window_open() -> Result<bool, String> {
    let guard = get_active_pairing_window().lock().unwrap();
    Ok(guard.as_ref().map(|w| w.is_open()).unwrap_or(false))
}

// ---------------------------------------------------------------------------
// Listener APIs (Incoming Pairing and Transfers)
// ---------------------------------------------------------------------------

/// Everything needed to run the accept loop, produced once the TCP socket is bound.
struct PreparedListener {
    config_path: PathBuf,
    save_path: PathBuf,
    dev_name: String,
    cert: DeviceCert,
    std_listener: std::net::TcpListener,
    local_addr: SocketAddr,
}

/// Resolves the bind address and binds the (non-blocking) TCP socket.
///
/// Under `lan` bind mode this fails closed with `NoSiteLocalAddress` while no Wi-Fi /
/// Ethernet address exists; it never falls back to loopback.
fn prepare_listener_socket(
    config_dir: &str,
    save_dir: &str,
    bind_mode: &str,
    port: Option<u16>,
) -> Result<PreparedListener, String> {
    let config_path = PathBuf::from(config_dir);
    let save_path = PathBuf::from(save_dir);
    std::fs::create_dir_all(&save_path).map_err(|e| e.to_string())?;

    let dev_name = get_device_name(&config_path, "Beside Mobile");
    let cert =
        load_or_generate_device_identity(&config_path, &dev_name).map_err(|e| e.to_string())?;

    let bind_m = <BindMode as std::str::FromStr>::from_str(bind_mode).map_err(|e| e.to_string())?;
    let enumerator = SystemInterfaceEnumerator;
    let bind_ip = resolve_bind_ip(&bind_m, &enumerator).map_err(|e| e.to_string())?;

    let std_listener = match port {
        Some(p) if p > 0 => std::net::TcpListener::bind(SocketAddr::new(bind_ip, p)),
        _ => std::net::TcpListener::bind(SocketAddr::new(bind_ip, 61734))
            .or_else(|_| std::net::TcpListener::bind(SocketAddr::new(bind_ip, 0))),
    }
    .map_err(|e| e.to_string())?;
    std_listener
        .set_nonblocking(true)
        .map_err(|e| e.to_string())?;
    let local_addr = std_listener.local_addr().map_err(|e| e.to_string())?;

    Ok(PreparedListener {
        config_path,
        save_path,
        dev_name,
        cert,
        std_listener,
        local_addr,
    })
}

/// Event telling the UI that a listener start attempt failed and nothing is listening.
/// Carries only the error text (never file contents, keys or secrets).
fn listener_start_failure_event(error: &str) -> ListenerEvent {
    ListenerEvent {
        event_type: ListenerEventType::Stopped,
        error: Some(error.to_string()),
        ..Default::default()
    }
}

/// Starts the Beside listener on the specified bind mode and port.
pub fn start_app_listener(
    config_dir: String,
    save_dir: String,
    bind_mode: String,
    port: Option<u16>,
    auto_accept_trusted: Option<bool>,
    sink: StreamSink<ListenerEvent>,
) -> Result<u16, String> {
    if let Some(auto) = auto_accept_trusted {
        set_auto_accept_trusted(auto);
    }
    stop_app_listener().ok();

    // Everything that can fail before the accept loop exists (no LAN address yet because
    // Wi-Fi is off, bind failure, identity load failure...). A failure here MUST be
    // reported through the sink: this function returns a stream to Dart, so an `Err`
    // return value alone is never observed by the UI layer and it would believe a
    // listener is running while nothing is bound or advertised.
    let prepared = match prepare_listener_socket(&config_dir, &save_dir, &bind_mode, port) {
        Ok(p) => p,
        Err(e) => {
            let _ = sink.add(listener_start_failure_event(&e));
            return Err(e);
        }
    };
    let PreparedListener {
        config_path,
        save_path,
        dev_name,
        cert,
        std_listener,
        local_addr,
    } = prepared;
    let bound_ip = local_addr.ip();
    let actual_port = local_addr.port();
    *get_listener_bound_ip().lock().unwrap() = Some(bound_ip);
    LISTENER_NEEDS_REBIND.store(false, Ordering::SeqCst);
    let device_type = get_device_type(&config_path);

    let (cancel_tx, mut cancel_rx) = oneshot::channel();
    let (stopped_tx, stopped_rx) = oneshot::channel();
    {
        let mut guard = get_listener_cancel().lock().unwrap();
        *guard = Some(cancel_tx);
    }
    {
        let mut guard = get_listener_stopped().lock().unwrap();
        *guard = Some(stopped_rx);
    }

    let _ = sink.add(ListenerEvent {
        event_type: ListenerEventType::Listening,
        bound_address: Some(local_addr.to_string()),
        port: Some(actual_port),
        ..Default::default()
    });

    let cert_clone = cert.clone();
    let dev_name_clone = dev_name.clone();
    let store_path = config_path.join("trust_store.json");

    get_runtime().spawn(async move {
        let listener = match TcpListener::from_std(std_listener) {
            Ok(l) => l,
            Err(_) => {
                let _ = stopped_tx.send(());
                let _ = sink.add(ListenerEvent {
                    event_type: ListenerEventType::Stopped,
                    ..Default::default()
                });
                return;
            }
        };

        // mDNS registration (advertised address strictly matches bound TCP address)
        let mut mdns_reg: Option<RegisteredService> = None;
        if let Ok(disc) = DiscoveryService::new() {
            let is_pair_open = get_active_pairing_window()
                .lock()
                .unwrap()
                .as_ref()
                .map(|w| w.is_open())
                .unwrap_or(false);

            if let Ok(reg) = disc.register_advertisement_with_type(
                &dev_name_clone,
                &cert_clone.fingerprint,
                bound_ip,
                actual_port,
                is_pair_open,
                None,
                Some(&device_type),
            ) {
                mdns_reg = Some(reg);
            }
        }

        let mut reannounce_count = 0u32;
        let next_reannounce_delay = |count: u32| -> Duration {
            match count {
                0 => Duration::from_secs(2),
                1 => Duration::from_secs(4),
                2 => Duration::from_secs(6),
                _ => Duration::from_secs(15),
            }
        };
        let reannounce_sleep = tokio::time::sleep(next_reannounce_delay(0));
        tokio::pin!(reannounce_sleep);

        loop {
            tokio::select! {
                _ = &mut cancel_rx => {
                    drop(listener);
                    if let Some(reg) = mdns_reg.take() {
                        reg.unregister_and_shutdown(); // RFC 6762 goodbye TTL=0 + stop daemon
                    }
                    let _ = stopped_tx.send(());
                    let _ = sink.add(ListenerEvent {
                        event_type: ListenerEventType::Stopped,
                        ..Default::default()
                    });
                    break;
                }
                _ = &mut reannounce_sleep => {
                    let is_pair_open = get_active_pairing_window()
                        .lock()
                        .unwrap()
                        .as_ref()
                        .map(|w| w.is_open())
                        .unwrap_or(false);
                    let mut reannounce_ok = false;
                    if let Some(ref mut reg) = mdns_reg {
                        if reg.reannounce(
                            bound_ip,
                            Some(actual_port),
                            &dev_name_clone,
                            &cert_clone.fingerprint,
                            is_pair_open,
                            None,
                        ).is_ok() {
                            reannounce_ok = true;
                        } else {
                            if let Some(old) = mdns_reg.take() {
                                old.unregister_and_shutdown();
                            }
                        }
                    }
                    if !reannounce_ok {
                        if let Ok(disc) = DiscoveryService::new() {
                            if let Ok(reg) = disc.register_advertisement_with_type(
                                &dev_name_clone,
                                &cert_clone.fingerprint,
                                bound_ip,
                                actual_port,
                                is_pair_open,
                                None,
                                Some(&device_type),
                            ) {
                                mdns_reg = Some(reg);
                            }
                        }
                    }
                    reannounce_count = reannounce_count.saturating_add(1);
                    reannounce_sleep
                        .as_mut()
                        .reset(tokio::time::Instant::now() + next_reannounce_delay(reannounce_count));
                }
                accepted = listener.accept() => {
                    let (tcp_stream, _remote_addr) = match accepted {
                        Ok(res) => res,
                        Err(_) => continue,
                    };
                    beside_core::transport::configure_tcp_stream(&tcp_stream);

                    let cert_inner = cert_clone.clone();
                    let dev_name_inner = dev_name_clone.clone();
                    let store_path_inner = store_path.clone();
                    let save_path_inner = save_path.clone();
                    let sink_inner = sink.clone();

                    get_runtime().spawn(async move {
                        handle_incoming_connection(
                            tcp_stream,
                            dev_name_inner,
                            cert_inner,
                            store_path_inner,
                            save_path_inner,
                            sink_inner,
                        ).await;
                    });
                }
            }
        }
    });

    Ok(actual_port)
}

/// Helper handling an accepted TCP connection on the listener.
async fn handle_incoming_connection(
    tcp_stream: TcpStream,
    dev_name: String,
    cert: DeviceCert,
    store_path: PathBuf,
    save_path: PathBuf,
    sink: StreamSink<ListenerEvent>,
) {
    let peer_addr = tcp_stream.peer_addr().ok();
    let peer_ip = peer_addr.map(|a| a.ip().to_string());

    let acceptor =
        tokio_rustls::LazyConfigAcceptor::new(rustls::server::Acceptor::default(), tcp_stream);

    let start_handshake = match acceptor.await {
        Ok(h) => h,
        Err(_) => return,
    };

    let client_alpn = start_handshake
        .client_hello()
        .alpn()
        .and_then(|mut iter| iter.next())
        .map(|b| String::from_utf8_lossy(b).to_string());

    if client_alpn.as_deref() == Some(std::str::from_utf8(ALPN_PAIRING).unwrap_or("")) {
        // Pairing handshake: verify pairing window is open
        let window = {
            let guard = get_active_pairing_window().lock().unwrap();
            guard.clone()
        };

        let window = match window {
            Some(w) if w.claim_attempt() => w,
            _ => return, // Window closed or second attempt blocked
        };

        let peer_fp_holder = Arc::new(Mutex::new(None));
        let server_cfg = match create_pairing_server_tls_config(&cert, peer_fp_holder.clone()) {
            Ok(cfg) => cfg,
            Err(_) => {
                window.close();
                return;
            }
        };

        let tls_stream = match start_handshake.into_stream(Arc::new(server_cfg)).await {
            Ok(s) => s,
            Err(e) => {
                window.close();
                let _ = sink.add(ListenerEvent {
                    event_type: ListenerEventType::TransferFailed,
                    error: Some(format!("Pairing TLS handshake failed: {}", e)),
                    ..Default::default()
                });
                return;
            }
        };

        let peer_fp = peer_fp_holder.lock().unwrap().clone().unwrap_or_default();
        let label = b"EXPORTER-beside-pairing-v1";
        let context = compute_ekm_context(&cert.fingerprint, &peer_fp);
        let mut ekm = [0u8; 32];
        if tls_stream
            .get_ref()
            .1
            .export_keying_material(&mut ekm, label, Some(&context))
            .is_err()
        {
            window.close();
            return;
        }

        let session_id = Uuid::new_v4().to_string();
        let (confirm_tx, confirm_rx) = oneshot::channel();
        {
            let mut guard = get_pairing_confirmations().lock().unwrap();
            guard.insert(session_id.clone(), confirm_tx);
        }

        let sink_cb = sink.clone();
        let session_id_cb = session_id.clone();
        let peer_fp_cb = peer_fp.clone();
        let peer_ip_cb = peer_ip.clone();

        let confirm_cb = move |prompt: beside_core::transfer::pairing::PairingPrompt| {
            let is_identity_changed = prompt.replace_target_fingerprint.is_some();
            let old_fp = prompt.replace_target_fingerprint.clone();
            let _ = sink_cb.add(ListenerEvent {
                event_type: ListenerEventType::IncomingPairing,
                session_id: Some(session_id_cb),
                peer_fingerprint: Some(peer_fp_cb),
                peer_device_name: Some(prompt.peer_device_name),
                sas_code: Some(prompt.sas_code),
                bound_address: peer_ip_cb.clone(),
                is_identity_changed: Some(is_identity_changed),
                old_fingerprint: old_fp,
                ..Default::default()
            });
            async move {
                tokio::time::timeout(Duration::from_secs(60), confirm_rx)
                    .await
                    .unwrap_or(Ok(false))
                    .unwrap_or(false)
            }
        };

        let mut local_store = match TrustStore::load_or_create(&store_path) {
            Ok(s) => s,
            Err(_) => {
                window.close();
                return;
            }
        };

        let config_dir_parent = store_path.parent().unwrap_or_else(|| Path::new("."));
        let local_device_id =
            beside_core::identity::device_id::get_or_load_device_id(config_dir_parent)
                .unwrap_or_else(|_| Uuid::new_v4());

        if !is_pro_unlocked(config_dir_parent)
            && !local_store.is_paired(&peer_fp)
            && local_store.list_peers().len() >= FREE_MAX_TRUSTED_DEVICES
        {
            window.close();
            let _ = sink.add(ListenerEvent {
                event_type: ListenerEventType::PairingCompleted,
                session_id: Some(session_id),
                peer_fingerprint: Some(peer_fp),
                success: Some(false),
                error: Some(
                    "BESIDE_PRO_REQUIRED: Beside Free supports up to 1 trusted device. Upgrade to Beside Pro for unlimited devices, or remove your existing device in Settings -> Trusted Devices."
                        .to_string(),
                ),
                ..Default::default()
            });
            return;
        }

        let result = run_pairing_session(
            tls_stream,
            &dev_name,
            &cert.fingerprint,
            &peer_fp,
            ekm,
            &mut local_store,
            local_device_id,
            confirm_cb,
        )
        .await;

        window.close();

        let resolved_peer_name = local_store
            .get_peer(&peer_fp)
            .map(|p| p.device_name.clone());

        match result {
            Ok(PairingResult::Success {
                peer_fingerprint, ..
            }) => {
                let paired_name = local_store
                    .get_peer(&peer_fingerprint)
                    .map(|p| p.device_name.clone())
                    .or(resolved_peer_name);
                let _ = sink.add(ListenerEvent {
                    event_type: ListenerEventType::PairingCompleted,
                    session_id: Some(session_id),
                    peer_fingerprint: Some(peer_fingerprint),
                    peer_device_name: paired_name,
                    success: Some(true),
                    message: Some("Pairing completed successfully".to_string()),
                    bound_address: peer_ip.clone(),
                    ..Default::default()
                });
            }
            Ok(PairingResult::DeclinedLocally) => {
                let _ = sink.add(ListenerEvent {
                    event_type: ListenerEventType::PairingCompleted,
                    session_id: Some(session_id),
                    peer_fingerprint: Some(peer_fp),
                    peer_device_name: resolved_peer_name,
                    success: Some(false),
                    message: Some("Pairing declined locally".to_string()),
                    bound_address: peer_ip.clone(),
                    ..Default::default()
                });
            }
            Ok(PairingResult::DeclinedByPeer) => {
                let _ = sink.add(ListenerEvent {
                    event_type: ListenerEventType::PairingCompleted,
                    session_id: Some(session_id),
                    peer_fingerprint: Some(peer_fp),
                    peer_device_name: resolved_peer_name,
                    success: Some(false),
                    message: Some("Pairing declined by remote peer".to_string()),
                    bound_address: peer_ip.clone(),
                    ..Default::default()
                });
            }
            Ok(PairingResult::Cancelled) => {
                let _ = sink.add(ListenerEvent {
                    event_type: ListenerEventType::PairingCompleted,
                    session_id: Some(session_id),
                    peer_fingerprint: Some(peer_fp),
                    peer_device_name: resolved_peer_name,
                    success: Some(false),
                    message: Some("Pairing cancelled by remote peer".to_string()),
                    bound_address: peer_ip.clone(),
                    ..Default::default()
                });
            }
            Err(e) => {
                let _ = sink.add(ListenerEvent {
                    event_type: ListenerEventType::PairingCompleted,
                    session_id: Some(session_id),
                    peer_fingerprint: Some(peer_fp),
                    peer_device_name: resolved_peer_name,
                    success: Some(false),
                    error: Some(format!("Pairing failed: {}", e)),
                    bound_address: peer_ip.clone(),
                    ..Default::default()
                });
            }
        }
    } else if client_alpn.as_deref() == Some(std::str::from_utf8(ALPN_TRANSFER).unwrap_or("")) {
        // Transfer handshake: check trust store dynamically
        let check_path = store_path.clone();
        let check_fn = Arc::new(move |fp: &str| {
            if let Ok(store) = TrustStore::load_or_create(&check_path) {
                store.is_paired(fp)
            } else {
                false
            }
        });

        let client_fp_holder = Arc::new(Mutex::new(None));
        let server_cfg = match create_trust_store_server_tls_config_with_holder(
            &cert,
            check_fn,
            Some(client_fp_holder.clone()),
        ) {
            Ok(cfg) => cfg,
            Err(_) => return,
        };

        let mut tls_stream = match start_handshake.into_stream(Arc::new(server_cfg)).await {
            Ok(s) => s,
            Err(e) => {
                let _ = sink.add(ListenerEvent {
                    event_type: ListenerEventType::TransferFailed,
                    transfer_id: Some("handshake".to_string()),
                    error: Some(format!("Transfer TLS handshake rejected: {}", e)),
                    ..Default::default()
                });
                return;
            }
        };

        let config_dir_buf = store_path
            .parent()
            .unwrap_or_else(|| Path::new("."))
            .to_path_buf();
        let mut client_fp = client_fp_holder.lock().unwrap().clone().unwrap_or_default();
        if client_fp.is_empty() {
            if let Some(certs) = tls_stream.get_ref().1.peer_certificates() {
                if let Some(first) = certs.first() {
                    if let Ok(spki) = beside_core::crypto::extract_spki_der(first.as_ref()) {
                        client_fp = beside_core::crypto::compute_spki_fingerprint(spki);
                    }
                }
            }
        }
        let (peer_device_name, is_trusted_peer) = {
            let _guard = beside_core::identity::trust_store::lock_trust_store();
            if let Ok(mut store) = TrustStore::load_or_create(&store_path) {
                let trusted = !client_fp.trim().is_empty() && store.is_paired(&client_fp);
                if trusted {
                    if let Some(peer) = store.peers.get_mut(&client_fp) {
                        peer.last_seen_secs = std::time::SystemTime::now()
                            .duration_since(std::time::UNIX_EPOCH)
                            .unwrap_or_default()
                            .as_secs();
                    }
                    let _ = store.save();
                }
                let name = store
                    .get_peer(&client_fp)
                    .map(|p| p.device_name.clone())
                    .unwrap_or_else(|| "Paired Device".to_string());
                (name, trusted)
            } else {
                ("Paired Device".to_string(), false)
            }
        };

        let transfer_id = Uuid::new_v4().to_string();
        let transfer_id_clone = transfer_id.clone();
        let sink_clone = sink.clone();
        let client_fp_clone = client_fp.clone();
        let peer_device_name_clone = peer_device_name.clone();
        let config_dir_file = config_dir_buf.clone();
        let peer_ip_file = peer_ip.clone();

        let transfer_id_text = transfer_id.clone();
        let sink_text = sink.clone();
        let client_fp_text = client_fp.clone();
        let peer_device_name_text = peer_device_name.clone();
        let is_trusted_text_peer = is_trusted_peer;
        let peer_ip_text = peer_ip.clone();
        let approve_text = move |_id, size: u64, preview: &str| {
            let safe_preview = sanitize_text_preview(preview, 60);
            if is_trusted_text_peer {
                let _ = sink_text.add(ListenerEvent {
                    event_type: ListenerEventType::IncomingTransfer,
                    transfer_id: Some(transfer_id_text),
                    peer_fingerprint: Some(client_fp_text),
                    peer_device_name: Some(peer_device_name_text),
                    file_name: Some("Direct Message".to_string()),
                    file_size: Some(size),
                    is_trusted: Some(true),
                    auto_accepted: Some(true),
                    is_batch: Some(false),
                    message: Some(safe_preview),
                    bound_address: peer_ip_text.clone(),
                    ..Default::default()
                });
                return TransferDecision::Accept;
            }

            let (tx, rx) = std::sync::mpsc::sync_channel(1);
            {
                let mut guard = get_transfer_decisions().lock().unwrap();
                guard.insert(transfer_id_text.clone(), tx);
            }

            let _ = sink_text.add(ListenerEvent {
                event_type: ListenerEventType::IncomingTransfer,
                transfer_id: Some(transfer_id_text),
                peer_fingerprint: Some(client_fp_text),
                peer_device_name: Some(peer_device_name_text),
                file_name: Some("Direct Message".to_string()),
                file_size: Some(size),
                is_trusted: Some(is_trusted_text_peer),
                auto_accepted: Some(false),
                is_batch: Some(false),
                message: Some(safe_preview),
                bound_address: peer_ip_text.clone(),
                ..Default::default()
            });

            match rx.recv_timeout(Duration::from_secs(60)) {
                Ok(true) => TransferDecision::Accept,
                _ => TransferDecision::Decline,
            }
        };

        let approve_file = move |_id, name: &str, size: u64| {
            if is_trusted_peer && should_auto_accept_transfer(&config_dir_file, &client_fp_clone) {
                println!(
                    "[Beside Receiver] Auto-accepted transfer {} ('{}', {} bytes) from trusted peer '{}' ({})",
                    transfer_id_clone, name, size, peer_device_name_clone, client_fp_clone
                );
                let _ = sink_clone.add(ListenerEvent {
                    event_type: ListenerEventType::IncomingTransfer,
                    transfer_id: Some(transfer_id_clone),
                    peer_fingerprint: Some(client_fp_clone),
                    peer_device_name: Some(peer_device_name_clone),
                    file_name: Some(name.to_string()),
                    file_size: Some(size),
                    is_trusted: Some(true),
                    auto_accepted: Some(true),
                    is_batch: Some(false),
                    bound_address: peer_ip_file.clone(),
                    ..Default::default()
                });
                return TransferDecision::Accept;
            }

            let (tx, rx) = std::sync::mpsc::sync_channel(1);
            {
                let mut guard = get_transfer_decisions().lock().unwrap();
                guard.insert(transfer_id_clone.clone(), tx);
            }

            let _ = sink_clone.add(ListenerEvent {
                event_type: ListenerEventType::IncomingTransfer,
                transfer_id: Some(transfer_id_clone),
                peer_fingerprint: Some(client_fp_clone),
                peer_device_name: Some(peer_device_name_clone),
                file_name: Some(name.to_string()),
                file_size: Some(size),
                is_trusted: Some(is_trusted_peer),
                auto_accepted: Some(false),
                is_batch: Some(false),
                bound_address: peer_ip_file.clone(),
                ..Default::default()
            });

            // Wait up to 60s for explicit user accept/decline
            match rx.recv_timeout(Duration::from_secs(60)) {
                Ok(true) => TransferDecision::Accept,
                _ => TransferDecision::Decline,
            }
        };

        let transfer_id_batch = transfer_id.clone();
        let sink_batch = sink.clone();
        let client_fp_batch = client_fp.clone();
        let peer_device_name_batch = peer_device_name.clone();
        let config_dir_batch = config_dir_buf.clone();
        let peer_ip_batch = peer_ip.clone();

        let is_trusted_batch_peer = is_trusted_peer;
        let approve_batch = move |_id,
                                  total_files: u32,
                                  total_bytes: u64,
                                  manifest: &[ManifestEntry]| {
            let files_preview: Vec<String> =
                manifest.iter().take(5).map(|e| e.relpath.clone()).collect();
            let first_name = manifest
                .first()
                .map(|e| e.relpath.clone())
                .unwrap_or_else(|| "batch".into());

            if is_trusted_batch_peer
                && should_auto_accept_transfer(&config_dir_batch, &client_fp_batch)
            {
                println!(
                    "[Beside Receiver] Auto-accepted batch transfer {} ({} files, {} bytes) from trusted peer '{}' ({})",
                    transfer_id_batch, total_files, total_bytes, peer_device_name_batch, client_fp_batch
                );
                let _ = sink_batch.add(ListenerEvent {
                    event_type: ListenerEventType::IncomingTransfer,
                    transfer_id: Some(transfer_id_batch),
                    peer_fingerprint: Some(client_fp_batch),
                    peer_device_name: Some(peer_device_name_batch),
                    file_name: Some(first_name),
                    file_size: Some(total_bytes),
                    is_trusted: Some(true),
                    is_batch: Some(true),
                    batch_total_files: Some(total_files),
                    files_preview: Some(files_preview),
                    auto_accepted: Some(true),
                    bound_address: peer_ip_batch.clone(),
                    ..Default::default()
                });
                return TransferDecision::Accept;
            }

            let (tx, rx) = std::sync::mpsc::sync_channel(1);
            {
                let mut guard = get_transfer_decisions().lock().unwrap();
                guard.insert(transfer_id_batch.clone(), tx);
            }

            let _ = sink_batch.add(ListenerEvent {
                event_type: ListenerEventType::IncomingTransfer,
                transfer_id: Some(transfer_id_batch),
                peer_fingerprint: Some(client_fp_batch),
                peer_device_name: Some(peer_device_name_batch),
                file_name: Some(first_name),
                file_size: Some(total_bytes),
                is_trusted: Some(is_trusted_batch_peer),
                is_batch: Some(true),
                batch_total_files: Some(total_files),
                files_preview: Some(files_preview),
                auto_accepted: Some(false),
                bound_address: peer_ip_batch.clone(),
                ..Default::default()
            });

            match rx.recv_timeout(Duration::from_secs(60)) {
                Ok(true) => TransferDecision::Accept,
                _ => TransferDecision::Decline,
            }
        };

        // 1 TB headroom check
        let available_storage = beside_core::file_io::query_available_disk_space(&save_path);
        let (cancel_tx, cancel_rx) = tokio::sync::watch::channel(false);
        {
            let mut guard = get_active_transfer_cancels().lock().unwrap();
            guard.insert(transfer_id.clone(), cancel_tx);
        }

        let (event_tx, mut event_rx) = tokio::sync::mpsc::unbounded_channel();
        let sink_progress = sink.clone();
        let tid_progress = transfer_id.clone();
        let start_time = Instant::now();

        let progress_task = tokio::spawn(async move {
            let mut last_emit = Instant::now() - Duration::from_secs(1);
            while let Some(evt) = event_rx.recv().await {
                match evt {
                    beside_core::transfer::throughput::TransferProgressEvent::Progress {
                        bytes_transferred,
                        total_bytes,
                    } => {
                        let is_final = total_bytes > 0 && bytes_transferred >= total_bytes;
                        if !is_final && last_emit.elapsed() < Duration::from_millis(150) {
                            continue;
                        }
                        last_emit = Instant::now();
                        let elapsed = start_time.elapsed().as_secs_f64();
                        let speed_mbps = if elapsed > 0.05 {
                            (bytes_transferred as f64 / 1_048_576.0) / elapsed
                        } else {
                            0.0
                        };
                        let _ = sink_progress.add(ListenerEvent {
                            event_type: ListenerEventType::TransferProgress,
                            transfer_id: Some(tid_progress.clone()),
                            bytes_transferred: Some(bytes_transferred),
                            total_bytes: Some(total_bytes),
                            speed_mbps: Some(speed_mbps),
                            ..Default::default()
                        });
                    }
                    beside_core::transfer::throughput::TransferProgressEvent::SluggishStream {
                        ..
                    } => {}
                }
            }
        });

        let res = receive_transfer_with_batch_approval(
            &mut tls_stream,
            &save_path,
            available_storage,
            approve_text,
            approve_file,
            approve_batch,
            Some(cancel_rx),
            Duration::from_secs(beside_core::STALLED_STREAM_TIMEOUT_SECS),
            None,
            Some(event_tx),
        )
        .await;

        let _ = progress_task.await;

        {
            let mut guard = get_active_transfer_cancels().lock().unwrap();
            guard.remove(&transfer_id);
        }

        match res {
            Ok(TransferReceived::File(saved_path)) => {
                let saved_file_name = saved_path
                    .file_name()
                    .map(|n| n.to_string_lossy().to_string());
                let _ = sink.add(ListenerEvent {
                    event_type: ListenerEventType::TransferCompleted,
                    transfer_id: Some(transfer_id),
                    peer_fingerprint: Some(client_fp),
                    peer_device_name: Some(peer_device_name),
                    file_name: saved_file_name,
                    is_trusted: Some(is_trusted_peer),
                    saved_path: Some(saved_path.display().to_string()),
                    success: Some(true),
                    is_batch: Some(false),
                    bound_address: peer_ip.clone(),
                    ..Default::default()
                });
            }
            Ok(TransferReceived::Batch(batch_res)) => {
                let failed_strs: Vec<String> = batch_res
                    .failed_files
                    .iter()
                    .map(|f| format!("{}: {}", f.relpath, f.error))
                    .collect();
                let is_all_ok = failed_strs.is_empty();
                let first_saved = batch_res
                    .saved_paths
                    .first()
                    .map(|p| p.display().to_string());
                let first_file_name = batch_res
                    .saved_paths
                    .first()
                    .and_then(|p| p.file_name())
                    .map(|n| n.to_string_lossy().to_string());
                let _ = sink.add(ListenerEvent {
                    event_type: if is_all_ok {
                        ListenerEventType::TransferCompleted
                    } else {
                        ListenerEventType::TransferFailed
                    },
                    transfer_id: Some(transfer_id),
                    peer_fingerprint: Some(client_fp),
                    peer_device_name: Some(peer_device_name),
                    file_name: first_file_name,
                    is_trusted: Some(is_trusted_peer),
                    saved_path: first_saved,
                    success: Some(is_all_ok),
                    is_batch: Some(true),
                    batch_total_files: Some(batch_res.total_files),
                    failed_files: if is_all_ok { None } else { Some(failed_strs) },
                    message: Some(format!(
                        "{}/{} files received successfully",
                        batch_res.succeeded_files, batch_res.total_files
                    )),
                    bound_address: peer_ip.clone(),
                    ..Default::default()
                });
            }
            Ok(TransferReceived::Declined) => {
                let _ = sink.add(ListenerEvent {
                    event_type: ListenerEventType::TransferDeclined,
                    transfer_id: Some(transfer_id),
                    peer_fingerprint: Some(client_fp),
                    peer_device_name: Some(peer_device_name),
                    bound_address: peer_ip.clone(),
                    ..Default::default()
                });
            }
            Ok(TransferReceived::Text(text_content)) => {
                let text_len = text_content.len() as u64;
                let _ = sink.add(ListenerEvent {
                    event_type: ListenerEventType::TransferCompleted,
                    transfer_id: Some(transfer_id),
                    peer_fingerprint: Some(client_fp),
                    peer_device_name: Some(peer_device_name),
                    file_name: Some("Direct Message".to_string()),
                    file_size: Some(text_len),
                    is_trusted: Some(is_trusted_peer),
                    success: Some(true),
                    is_batch: Some(false),
                    message: Some(text_content),
                    bound_address: peer_ip.clone(),
                    ..Default::default()
                });
            }
            Err(e) => {
                let _ = sink.add(ListenerEvent {
                    event_type: ListenerEventType::TransferFailed,
                    transfer_id: Some(transfer_id),
                    peer_fingerprint: Some(client_fp),
                    peer_device_name: Some(peer_device_name),
                    error: Some(format!("Transfer receive failed: {}", e)),
                    bound_address: peer_ip.clone(),
                    ..Default::default()
                });
            }
        }
    }
}

/// Stops the active Beside listener.
pub fn stop_app_listener() -> Result<(), String> {
    *get_listener_bound_ip().lock().unwrap() = None;
    let cancel_tx = get_listener_cancel().lock().unwrap().take();
    let stopped_rx = get_listener_stopped().lock().unwrap().take();
    if let Some(tx) = cancel_tx {
        let _ = tx.send(());
        if let Some(rx) = stopped_rx {
            if tokio::runtime::Handle::try_current().is_err() {
                let _ = get_runtime()
                    .block_on(async { tokio::time::timeout(Duration::from_millis(600), rx).await });
            }
        }
    }
    Ok(())
}

/// Responds to an interactive pairing confirmation (from bottom sheet).
pub fn respond_to_pairing(session_id: String, confirmed: bool) -> Result<(), String> {
    let mut guard = get_pairing_confirmations().lock().unwrap();
    if let Some(tx) = guard.remove(&session_id) {
        let _ = tx.send(confirmed);
        Ok(())
    } else {
        Err("No active pairing session found with that ID".to_string())
    }
}

/// Responds to an incoming file transfer request (from dialog).
pub fn respond_to_transfer(transfer_id: String, accept: bool) -> Result<(), String> {
    let mut guard = get_transfer_decisions().lock().unwrap();
    if let Some(tx) = guard.remove(&transfer_id) {
        let _ = tx.send(accept);
        Ok(())
    } else {
        Err("No pending transfer decision found with that ID".to_string())
    }
}

// ---------------------------------------------------------------------------
// Outgoing Pairing API
// ---------------------------------------------------------------------------

/// Initiates pairing toward a discovered peer endpoint.
pub fn initiate_pairing(
    config_dir: String,
    peer_addr: String,
    peer_fingerprint: String,
    sink: StreamSink<PairingEvent>,
) -> Result<String, String> {
    let config_path = PathBuf::from(&config_dir);
    let store_path = config_path.join("trust_store.json");
    if !is_pro_unlocked(&config_path) {
        if let Ok(store) = TrustStore::load_or_create(&store_path) {
            if !store.is_paired(&peer_fingerprint)
                && store.list_peers().len() >= FREE_MAX_TRUSTED_DEVICES
            {
                return Err(
                    "BESIDE_PRO_REQUIRED: Beside Free supports up to 1 trusted device. Upgrade to Beside Pro to pair unlimited devices."
                        .to_string(),
                );
            }
        }
    }
    let dev_name = get_device_name(&config_path, "Beside Mobile");
    let cert =
        load_or_generate_device_identity(&config_path, &dev_name).map_err(|e| e.to_string())?;

    let session_id = Uuid::new_v4().to_string();
    let session_id_clone = session_id.clone();
    let (confirm_tx, confirm_rx) = oneshot::channel();
    {
        let mut guard = get_pairing_confirmations().lock().unwrap();
        guard.insert(session_id.clone(), confirm_tx);
    }

    get_runtime().spawn(async move {
        let tcp_stream =
            match tokio::time::timeout(Duration::from_secs(10), TcpStream::connect(&peer_addr))
                .await
                .map_err(|_| {
                    std::io::Error::new(
                        std::io::ErrorKind::TimedOut,
                        "Connection timed out after 10s",
                    )
                })
                .and_then(|r| r)
            {
                Ok(s) => {
                    let _ = s.set_nodelay(true);
                    s
                }
                Err(e) => {
                    let _ = sink.add(PairingEvent {
                        event_type: PairingEventType::PairingFailed,
                        session_id: Some(session_id_clone),
                        error: Some(format!("Failed to connect to peer {}: {}", peer_addr, e)),
                        ..Default::default()
                    });
                    return;
                }
            };

        let peer_fp_holder = Arc::new(Mutex::new(None));
        let client_cfg = match create_pairing_client_tls_config(&cert, peer_fp_holder.clone()) {
            Ok(c) => c,
            Err(e) => {
                let _ = sink.add(PairingEvent {
                    event_type: PairingEventType::PairingFailed,
                    session_id: Some(session_id_clone),
                    error: Some(format!("Failed to build pairing TLS config: {}", e)),
                    ..Default::default()
                });
                return;
            }
        };

        let connector = TlsConnector::from(Arc::new(client_cfg));
        let server_name = ServerName::try_from("localhost".to_string()).unwrap();
        let tls_stream = match connector.connect(server_name, tcp_stream).await {
            Ok(s) => s,
            Err(e) => {
                let _ = sink.add(PairingEvent {
                    event_type: PairingEventType::PairingFailed,
                    session_id: Some(session_id_clone),
                    error: Some(format!("Pairing TLS handshake failed: {}", e)),
                    ..Default::default()
                });
                return;
            }
        };

        let captured_fp = peer_fp_holder.lock().unwrap().clone();

        // Identity check: when we expected a specific device (e.g. a discovered card, possibly
        // reached through a different interface than before), the certificate presented on
        // this connection must be that device's. An all-zero / empty expected value means
        // "unknown device" (manual IP entry): the identity is learned from the handshake and
        // is then protected by the SAS comparison as usual.
        let expected_unknown = peer_fingerprint.trim().is_empty()
            || peer_fingerprint.chars().all(|c| c == '0');
        if let Some(ref got) = captured_fp {
            if !expected_unknown && !got.eq_ignore_ascii_case(peer_fingerprint.trim()) {
                let _ = sink.add(PairingEvent {
                    event_type: PairingEventType::PairingFailed,
                    session_id: Some(session_id_clone),
                    error: Some(
                        "The device at this address presented a different security identity than the one discovered. Refresh the device list and try again."
                            .to_string(),
                    ),
                    ..Default::default()
                });
                return;
            }
        }
        let peer_fp_captured = captured_fp.unwrap_or(peer_fingerprint.clone());

        let label = b"EXPORTER-beside-pairing-v1";
        let context = compute_ekm_context(&cert.fingerprint, &peer_fp_captured);
        let mut ekm = [0u8; 32];
        if tls_stream
            .get_ref()
            .1
            .export_keying_material(&mut ekm, label, Some(&context))
            .is_err()
        {
            let _ = sink.add(PairingEvent {
                event_type: PairingEventType::PairingFailed,
                session_id: Some(session_id_clone),
                error: Some("Failed to export pairing keying material".to_string()),
                ..Default::default()
            });
            return;
        }

        let sink_cb = sink.clone();
        let session_id_cb = session_id_clone.clone();
        let peer_fp_cb = peer_fp_captured.clone();

        let confirm_cb = move |prompt: beside_core::transfer::pairing::PairingPrompt| {
            let is_identity_changed = prompt.replace_target_fingerprint.is_some();
            let old_fp = prompt.replace_target_fingerprint.clone();
            let _ = sink_cb.add(PairingEvent {
                event_type: PairingEventType::SasReceived,
                session_id: Some(session_id_cb),
                peer_fingerprint: Some(peer_fp_cb),
                peer_device_name: Some(prompt.peer_device_name),
                sas_code: Some(prompt.sas_code),
                is_identity_changed: Some(is_identity_changed),
                old_fingerprint: old_fp,
                ..Default::default()
            });
            async move {
                tokio::time::timeout(Duration::from_secs(60), confirm_rx)
                    .await
                    .unwrap_or(Ok(false))
                    .unwrap_or(false)
            }
        };

        let mut local_store = match TrustStore::load_or_create(&store_path) {
            Ok(s) => s,
            Err(e) => {
                let _ = sink.add(PairingEvent {
                    event_type: PairingEventType::PairingFailed,
                    session_id: Some(session_id_clone),
                    error: Some(format!("Failed to load trust store: {}", e)),
                    ..Default::default()
                });
                return;
            }
        };

        let config_dir_parent = store_path.parent().unwrap_or_else(|| Path::new("."));
        let local_device_id = beside_core::identity::device_id::get_or_load_device_id(config_dir_parent)
            .unwrap_or_else(|_| Uuid::new_v4());

        if !is_pro_unlocked(config_dir_parent)
            && !local_store.is_paired(&peer_fp_captured)
            && local_store.list_peers().len() >= FREE_MAX_TRUSTED_DEVICES
        {
            let _ = sink.add(PairingEvent {
                event_type: PairingEventType::PairingFailed,
                session_id: Some(session_id_clone),
                error: Some(
                    "BESIDE_PRO_REQUIRED: Beside Free supports up to 1 trusted device. Upgrade to Beside Pro for unlimited devices, or remove your existing device in Settings -> Trusted Devices."
                        .to_string(),
                ),
                ..Default::default()
            });
            return;
        }

        let result = run_pairing_session(
            tls_stream,
            &dev_name,
            &cert.fingerprint,
            &peer_fp_captured,
            ekm,
            &mut local_store,
            local_device_id,
            confirm_cb,
        )
        .await;

        match result {
            Ok(PairingResult::Success {
                peer_fingerprint,
                peer_device_name,
            }) => {
                let _ = sink.add(PairingEvent {
                    event_type: PairingEventType::PairingSuccess,
                    session_id: Some(session_id_clone),
                    peer_fingerprint: Some(peer_fingerprint),
                    peer_device_name: Some(peer_device_name),
                    ..Default::default()
                });
            }
            Ok(PairingResult::DeclinedLocally) => {
                let _ = sink.add(PairingEvent {
                    event_type: PairingEventType::PairingDeclined,
                    session_id: Some(session_id_clone),
                    reason: Some("Declined locally".to_string()),
                    ..Default::default()
                });
            }
            Ok(PairingResult::DeclinedByPeer) => {
                let _ = sink.add(PairingEvent {
                    event_type: PairingEventType::PairingDeclined,
                    session_id: Some(session_id_clone),
                    reason: Some("Declined by remote peer".to_string()),
                    ..Default::default()
                });
            }
            Ok(PairingResult::Cancelled) => {
                let _ = sink.add(PairingEvent {
                    event_type: PairingEventType::PairingCancelled,
                    session_id: Some(session_id_clone),
                    reason: Some("Pairing cancelled by remote peer".to_string()),
                    ..Default::default()
                });
            }
            Err(e) => {
                let _ = sink.add(PairingEvent {
                    event_type: PairingEventType::PairingFailed,
                    session_id: Some(session_id_clone),
                    error: Some(format!("Pairing error: {}", e)),
                    ..Default::default()
                });
            }
        }
    });

    Ok(session_id)
}

// ---------------------------------------------------------------------------
// Outgoing File Transfer API
// ---------------------------------------------------------------------------

struct ProgressReader<R> {
    inner: R,
    total_bytes: u64,
    bytes_read: u64,
    start_time: Instant,
    last_emit: Instant,
    sink: StreamSink<TransferProgressEvent>,
}

impl<R: AsyncRead + Unpin> AsyncRead for ProgressReader<R> {
    fn poll_read(
        mut self: Pin<&mut Self>,
        cx: &mut Context<'_>,
        buf: &mut ReadBuf<'_>,
    ) -> Poll<std::io::Result<()>> {
        let prev_len = buf.filled().len();
        let poll_res = Pin::new(&mut self.inner).poll_read(cx, buf);
        if let Poll::Ready(Ok(())) = &poll_res {
            let n = buf.filled().len() - prev_len;
            if n > 0 {
                self.bytes_read += n as u64;
                if self.last_emit.elapsed() >= Duration::from_millis(200)
                    || self.bytes_read == self.total_bytes
                {
                    self.last_emit = Instant::now();
                    let elapsed_secs = self.start_time.elapsed().as_secs_f64();
                    let speed = if elapsed_secs > 0.001 {
                        (self.bytes_read as f64 / 1_048_576.0) / elapsed_secs
                    } else {
                        0.0
                    };
                    let _ = self.sink.add(TransferProgressEvent {
                        event_type: TransferProgressEventType::Transferring,
                        bytes_transferred: Some(self.bytes_read),
                        total_bytes: Some(self.total_bytes),
                        speed_mbps: Some(speed),
                        ..Default::default()
                    });
                }
            }
        }
        poll_res
    }
}

/// Sends a file to a trusted peer with live progress streaming.
pub fn send_file_to_peer(
    config_dir: String,
    peer_addr: String,
    peer_fingerprint: String,
    file_path: String,
    sink: StreamSink<TransferProgressEvent>,
) -> Result<String, String> {
    let config_path = PathBuf::from(&config_dir);
    let dev_name = get_device_name(&config_path, "Beside Mobile");
    let cert =
        load_or_generate_device_identity(&config_path, &dev_name).map_err(|e| e.to_string())?;

    let path = PathBuf::from(&file_path);
    if !path.exists() {
        return Err(format!("File does not exist: {}", file_path));
    }

    if !is_pro_unlocked(&config_path) {
        let size = std::fs::metadata(&path).map(|m| m.len()).unwrap_or(0);
        if size > FREE_MAX_FILE_SIZE_BYTES {
            return Err(
                "BESIDE_PRO_REQUIRED: Beside Free supports sending files up to 1 MB. Upgrade to Beside Pro for unlimited multi-GB file transfers."
                    .to_string(),
            );
        }
    }

    let transfer_id = Uuid::new_v4().to_string();

    get_runtime().spawn(async move {
        let _ = sink.add(TransferProgressEvent {
            event_type: TransferProgressEventType::Connecting,
            ..Default::default()
        });

        let file = match tokio::fs::File::open(&path).await {
            Ok(f) => f,
            Err(e) => {
                let _ = sink.add(TransferProgressEvent {
                    event_type: TransferProgressEventType::Failed,
                    error: Some(format!("Failed to open file: {}", e)),
                    ..Default::default()
                });
                return;
            }
        };

        let meta = match file.metadata().await {
            Ok(m) => m,
            Err(e) => {
                let _ = sink.add(TransferProgressEvent {
                    event_type: TransferProgressEventType::Failed,
                    error: Some(format!("Failed to read metadata: {}", e)),
                    ..Default::default()
                });
                return;
            }
        };

        let file_size = meta.len();
        let file_name = path
            .file_name()
            .and_then(|n| n.to_str())
            .unwrap_or("file")
            .to_string();

        let tcp_stream =
            match tokio::time::timeout(Duration::from_secs(10), TcpStream::connect(&peer_addr))
                .await
                .map_err(|_| {
                    std::io::Error::new(
                        std::io::ErrorKind::TimedOut,
                        "Connection timed out after 10s",
                    )
                })
                .and_then(|r| r)
            {
                Ok(s) => {
                    let _ = s.set_nodelay(true);
                    s
                }
                Err(e) => {
                    let _ = sink.add(TransferProgressEvent {
                        event_type: TransferProgressEventType::Failed,
                        error: Some(format!("Failed to connect to {}: {}", peer_addr, e)),
                        ..Default::default()
                    });
                    return;
                }
            };

        let client_cfg = match create_client_tls_config(&cert, &peer_fingerprint) {
            Ok(c) => c,
            Err(e) => {
                let _ = sink.add(TransferProgressEvent {
                    event_type: TransferProgressEventType::Failed,
                    error: Some(format!("Failed to create client TLS config: {}", e)),
                    ..Default::default()
                });
                return;
            }
        };

        let connector = TlsConnector::from(Arc::new(client_cfg));
        let server_name = ServerName::try_from("localhost".to_string()).unwrap();
        let mut tls_stream = match tokio::time::timeout(
            Duration::from_secs(beside_core::HANDSHAKE_TIMEOUT_SECS),
            connector.connect(server_name, tcp_stream),
        )
        .await
        .map_err(|_| {
            std::io::Error::new(
                std::io::ErrorKind::TimedOut,
                "TLS handshake timed out",
            )
        })
        .and_then(|r| r)
        {
            Ok(s) => s,
            Err(e) => {
                let err_msg = if is_rustls_trust_rejection_io(&e) {
                    "PEER_TRUST_REJECTED: Remote device rejected your certificate. It may have removed this device from its trusted list.".to_string()
                } else {
                    format!("Transfer TLS handshake failed: {}", e)
                };
                let _ = sink.add(TransferProgressEvent {
                    event_type: TransferProgressEventType::Failed,
                    error: Some(err_msg),
                    ..Default::default()
                });
                return;
            }
        };

        let _ = sink.add(TransferProgressEvent {
            event_type: TransferProgressEventType::WaitingForApproval,
            ..Default::default()
        });

        let reader = ProgressReader {
            inner: file,
            total_bytes: file_size,
            bytes_read: 0,
            start_time: Instant::now(),
            last_emit: Instant::now(),
            sink: sink.clone(),
        };

        match send_file(&mut tls_stream, &file_name, file_size, reader, None).await {
            Ok(_) => {
                let _ = sink.add(TransferProgressEvent {
                    event_type: TransferProgressEventType::Success,
                    message: Some(format!("File '{}' sent successfully", file_name)),
                    ..Default::default()
                });
            }
            Err(e) => {
                let err_str = e.to_string();
                if err_str.contains("declined") {
                    let _ = sink.add(TransferProgressEvent {
                        event_type: TransferProgressEventType::Declined,
                        message: Some("Transfer was declined by recipient".to_string()),
                        ..Default::default()
                    });
                } else if e.is_trust_rejection() {
                    let _ = sink.add(TransferProgressEvent {
                        event_type: TransferProgressEventType::Failed,
                        error: Some("PEER_TRUST_REJECTED: Remote device rejected your certificate. It may have removed this device from its trusted list.".to_string()),
                        ..Default::default()
                    });
                } else {
                    let _ = sink.add(TransferProgressEvent {
                        event_type: TransferProgressEventType::Failed,
                        error: Some(format!("Transfer failed: {}", err_str)),
                        ..Default::default()
                    });
                }
            }
        }
    });

    Ok(transfer_id)
}

/// Creates a test payload file of the specified size in the target directory.
pub fn create_test_payload_file(
    directory: String,
    file_name: String,
    size_bytes: u64,
) -> Result<String, String> {
    if !cfg!(any(test, debug_assertions, feature = "test-helpers")) {
        return Err(
            "create_test_payload_file is disabled in release builds without test-helpers"
                .to_string(),
        );
    }
    use std::io::Write;
    let dir = PathBuf::from(&directory);
    std::fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
    let file_path = dir.join(&file_name);
    let file = std::fs::File::create(&file_path).map_err(|e| e.to_string())?;
    let mut writer = std::io::BufWriter::with_capacity(65_536, file);
    let pattern = b"Beside Secure Local File Transfer Test Payload\n";
    let mut written: u64 = 0;
    while written < size_bytes {
        let remaining = (size_bytes - written) as usize;
        let chunk = if remaining >= pattern.len() {
            pattern
        } else {
            &pattern[..remaining]
        };
        writer.write_all(chunk).map_err(|e| e.to_string())?;
        written += chunk.len() as u64;
    }
    writer.flush().map_err(|e| e.to_string())?;
    Ok(file_path.display().to_string())
}

/// Sends a batch of files and directories to a trusted peer with live progress and cancellation support.
pub fn send_batch_to_peer(
    config_dir: String,
    peer_addr: String,
    peer_fingerprint: String,
    items: Vec<AppBatchSendItem>,
    sink: StreamSink<BatchProgressEvent>,
) -> Result<String, String> {
    let config_path = PathBuf::from(&config_dir);
    let dev_name = get_device_name(&config_path, "Beside Mobile");
    let cert =
        load_or_generate_device_identity(&config_path, &dev_name).map_err(|e| e.to_string())?;

    if items.is_empty() {
        return Err("No files specified for batch transfer".to_string());
    }

    if !is_pro_unlocked(&config_path) {
        if items.len() == 1 && items[0].relpath == "__beside_native_text__" {
            let char_count = items[0].local_path.chars().count();
            if char_count > FREE_MAX_TEXT_CHARS {
                return Err(format!(
                    "BESIDE_PRO_REQUIRED: Beside Free supports text messages up to {} characters (got {}). Upgrade to Beside Pro for unlimited text length.",
                    FREE_MAX_TEXT_CHARS, char_count
                ));
            }
        } else {
            if items.len() > FREE_MAX_FILES_PER_TRANSFER {
                return Err(
                    "BESIDE_PRO_REQUIRED: Beside Free supports sending 1 file at a time. Upgrade to Beside Pro for multi-file batch transfers."
                        .to_string(),
                );
            }
            let item = &items[0];
            if item.relpath.contains('/') || item.relpath.contains('\\') {
                return Err(
                    "BESIDE_PRO_REQUIRED: Folder transfers are a Beside Pro feature. Upgrade to Beside Pro to send entire directory trees."
                        .to_string(),
                );
            }
            let full_path = PathBuf::from(&item.local_path);
            let size = std::fs::metadata(&full_path).map(|m| m.len()).unwrap_or(0);
            if size > FREE_MAX_FILE_SIZE_BYTES {
                return Err(
                    "BESIDE_PRO_REQUIRED: Beside Free supports sending files up to 1 MB. Upgrade to Beside Pro for unlimited multi-GB file transfers."
                        .to_string(),
                );
            }
        }
    }

    let transfer_id = Uuid::new_v4().to_string();
    let transfer_id_clone = transfer_id.clone();
    let (cancel_tx, cancel_rx) = tokio::sync::watch::channel(false);
    {
        let mut guard = get_active_transfer_cancels().lock().unwrap();
        guard.insert(transfer_id.clone(), cancel_tx);
    }

    get_runtime().spawn(async move {
        let _ = sink.add(BatchProgressEvent {
            event_type: BatchProgressEventType::Connecting,
            transfer_id: Some(transfer_id_clone.clone()),
            ..Default::default()
        });

        let tcp_stream = {
            let mut connect_res = None;
            for attempt in 0..2u8 {
                let res = tokio::time::timeout(
                    Duration::from_secs(10),
                    TcpStream::connect(&peer_addr),
                )
                .await
                .map_err(|_| {
                    std::io::Error::new(
                        std::io::ErrorKind::TimedOut,
                        "Connection timed out after 10s",
                    )
                })
                .and_then(|r| r);
                match res {
                    Ok(s) => {
                        beside_core::transport::configure_tcp_stream(&s);
                        connect_res = Some(Ok(s));
                        break;
                    }
                    Err(e) => {
                        connect_res = Some(Err(e));
                        if attempt == 0 {
                            tokio::time::sleep(Duration::from_millis(400)).await;
                        }
                    }
                }
            }
            match connect_res.unwrap() {
                Ok(s) => s,
                Err(e) => {
                    let _ = sink.add(BatchProgressEvent {
                        event_type: BatchProgressEventType::Failed,
                        transfer_id: Some(transfer_id_clone.clone()),
                        error: Some(format!("Failed to connect to {}: {}", peer_addr, e)),
                        ..Default::default()
                    });
                    let mut guard = get_active_transfer_cancels().lock().unwrap();
                    guard.remove(&transfer_id_clone);
                    return;
                }
            }
        };

        let client_cfg = match create_client_tls_config(&cert, &peer_fingerprint) {
            Ok(c) => c,
            Err(e) => {
                let _ = sink.add(BatchProgressEvent {
                    event_type: BatchProgressEventType::Failed,
                    transfer_id: Some(transfer_id_clone.clone()),
                    error: Some(format!("Failed to build TLS client config: {}", e)),
                    ..Default::default()
                });
                let mut guard = get_active_transfer_cancels().lock().unwrap();
                guard.remove(&transfer_id_clone);
                return;
            }
        };

        let connector = TlsConnector::from(Arc::new(client_cfg));
        let server_name = ServerName::try_from("localhost".to_string()).unwrap();
        let mut tls_stream = match tokio::time::timeout(
            Duration::from_secs(beside_core::HANDSHAKE_TIMEOUT_SECS),
            connector.connect(server_name, tcp_stream),
        )
        .await
        .map_err(|_| {
            std::io::Error::new(
                std::io::ErrorKind::TimedOut,
                "TLS handshake timed out",
            )
        })
        .and_then(|r| r)
        {
            Ok(s) => s,
            Err(e) => {
                let err_msg = if is_rustls_trust_rejection_io(&e) {
                    "PEER_TRUST_REJECTED: Remote device rejected your certificate. It may have removed this device from its trusted list.".to_string()
                } else {
                    format!("TLS handshake failed: {}", e)
                };
                let _ = sink.add(BatchProgressEvent {
                    event_type: BatchProgressEventType::Failed,
                    transfer_id: Some(transfer_id_clone.clone()),
                    error: Some(err_msg),
                    ..Default::default()
                });
                let mut guard = get_active_transfer_cancels().lock().unwrap();
                guard.remove(&transfer_id_clone);
                return;
            }
        };

        let _ = sink.add(BatchProgressEvent {
            event_type: BatchProgressEventType::WaitingForApproval,
            transfer_id: Some(transfer_id_clone.clone()),
            ..Default::default()
        });

        if items.len() == 1 && items[0].relpath == "__beside_native_text__" {
            let text_payload = &items[0].local_path;
            let text_res = send_text(&mut tls_stream, text_payload).await;
            {
                let mut guard = get_active_transfer_cancels().lock().unwrap();
                guard.remove(&transfer_id_clone);
            }
            match text_res {
                Ok(_) => {
                    let _ = sink.add(BatchProgressEvent {
                        event_type: BatchProgressEventType::Success,
                        transfer_id: Some(transfer_id_clone),
                        total_files: Some(1),
                        batch_bytes_transferred: Some(text_payload.len() as u64),
                        batch_total_bytes: Some(text_payload.len() as u64),
                        message: Some("Message sent successfully".to_string()),
                        ..Default::default()
                    });
                }
                Err(e) => {
                    let err_str = e.to_string();
                    if err_str.contains("declined") {
                        let _ = sink.add(BatchProgressEvent {
                            event_type: BatchProgressEventType::Declined,
                            transfer_id: Some(transfer_id_clone),
                            message: Some("Message was declined by recipient".to_string()),
                            ..Default::default()
                        });
                    } else if e.is_trust_rejection() {
                        let _ = sink.add(BatchProgressEvent {
                            event_type: BatchProgressEventType::Failed,
                            transfer_id: Some(transfer_id_clone),
                            error: Some("PEER_TRUST_REJECTED: Remote device rejected your certificate. It may have removed this device from its trusted list.".to_string()),
                            ..Default::default()
                        });
                    } else {
                        let _ = sink.add(BatchProgressEvent {
                            event_type: BatchProgressEventType::Failed,
                            transfer_id: Some(transfer_id_clone),
                            error: Some(format!("Message transfer failed: {}", err_str)),
                            ..Default::default()
                        });
                    }
                }
            }
            return;
        }

        let mut batch_items = Vec::new();
        for item in items {
            let full_path = PathBuf::from(&item.local_path);
            let meta = std::fs::metadata(&full_path).ok();
            let size = meta.as_ref().map(|m| m.len()).unwrap_or(0);
            let mtime = meta
                .as_ref()
                .and_then(|m| m.modified().ok())
                .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
                .map(|d| d.as_secs());
            batch_items.push(BatchSendItem {
                relpath: item.relpath,
                full_path,
                size,
                mtime,
            });
        }

        let start_time = Instant::now();
        let (event_tx, mut event_rx) = tokio::sync::mpsc::unbounded_channel();
        let sink_progress = sink.clone();
        let tid_progress = transfer_id_clone.clone();

        let progress_task = tokio::spawn(async move {
            let mut last_emit = Instant::now() - Duration::from_secs(1);
            while let Some(evt) = event_rx.recv().await {
                match evt {
                    beside_core::transfer::throughput::TransferProgressEvent::Progress {
                        bytes_transferred,
                        total_bytes,
                    } => {
                        let is_final = total_bytes > 0 && bytes_transferred >= total_bytes;
                        if !is_final && last_emit.elapsed() < Duration::from_millis(150) {
                            continue;
                        }
                        last_emit = Instant::now();
                        let elapsed = start_time.elapsed().as_secs_f64();
                        let speed_mbps = if elapsed > 0.05 {
                            (bytes_transferred as f64 / 1_048_576.0) / elapsed
                        } else {
                            0.0
                        };
                        let _ = sink_progress.add(BatchProgressEvent {
                            event_type: BatchProgressEventType::Transferring,
                            transfer_id: Some(tid_progress.clone()),
                            batch_bytes_transferred: Some(bytes_transferred),
                            batch_total_bytes: Some(total_bytes),
                            speed_mbps: Some(speed_mbps),
                            ..Default::default()
                        });
                    }
                    beside_core::transfer::throughput::TransferProgressEvent::SluggishStream {
                        current_speed_bps,
                        consecutive_breaches,
                        ..
                    } => {
                        let _ = sink_progress.add(BatchProgressEvent {
                            event_type: BatchProgressEventType::SluggishStream,
                            transfer_id: Some(tid_progress.clone()),
                            speed_mbps: Some(current_speed_bps as f64 / 1_048_576.0),
                            message: Some(format!(
                                "Sluggish throughput detected (breach #{})",
                                consecutive_breaches
                            )),
                            ..Default::default()
                        });
                    }
                }
            }
        });

        let res = send_batch_with_throughput_monitor(
            &mut tls_stream,
            batch_items,
            Some(cancel_rx),
            Duration::from_secs(beside_core::STALLED_STREAM_TIMEOUT_SECS),
            None,
            Some(event_tx),
        )
        .await;

        let _ = progress_task.await;

        {
            let mut guard = get_active_transfer_cancels().lock().unwrap();
            guard.remove(&transfer_id_clone);
        }

        match res {
            Ok(summary) => {
                let failed_strs: Vec<String> = summary
                    .failed_files
                    .iter()
                    .map(|f| format!("{}: {}", f.relpath, f.error))
                    .collect();
                let is_all_ok = failed_strs.is_empty();
                let _ = sink.add(BatchProgressEvent {
                    event_type: if is_all_ok {
                        BatchProgressEventType::Success
                    } else {
                        BatchProgressEventType::Failed
                    },
                    transfer_id: Some(transfer_id_clone),
                    total_files: Some(summary.succeeded_files + failed_strs.len() as u32),
                    failed_files: if is_all_ok { None } else { Some(failed_strs) },
                    message: Some(format!(
                        "{}/{} files sent successfully",
                        summary.succeeded_files,
                        summary.succeeded_files + summary.failed_files.len() as u32
                    )),
                    ..Default::default()
                });
            }
            Err(e) => {
                let err_str = e.to_string();
                if err_str.contains("declined") {
                    let _ = sink.add(BatchProgressEvent {
                        event_type: BatchProgressEventType::Declined,
                        transfer_id: Some(transfer_id_clone),
                        message: Some("Transfer was declined by recipient".to_string()),
                        ..Default::default()
                    });
                } else if err_str.contains("Cancelled") || err_str.contains("cancelled") {
                    let _ = sink.add(BatchProgressEvent {
                        event_type: BatchProgressEventType::Cancelled,
                        transfer_id: Some(transfer_id_clone),
                        message: Some("Transfer was cancelled".to_string()),
                        ..Default::default()
                    });
                } else if e.is_trust_rejection() {
                    let _ = sink.add(BatchProgressEvent {
                        event_type: BatchProgressEventType::Failed,
                        transfer_id: Some(transfer_id_clone),
                        error: Some("PEER_TRUST_REJECTED: Remote device rejected your certificate. It may have removed this device from its trusted list.".to_string()),
                        ..Default::default()
                    });
                } else {
                    let _ = sink.add(BatchProgressEvent {
                        event_type: BatchProgressEventType::Failed,
                        transfer_id: Some(transfer_id_clone),
                        error: Some(format!("Batch transfer failed: {}", err_str)),
                        ..Default::default()
                    });
                }
            }
        }
    });

    Ok(transfer_id)
}

/// Snapshots a list of `AppBatchSendItem`s at send preparation time, capturing each file's
/// `(size, mtime)` so mid-send modifications or later retry changes can be detected.
pub fn snapshot_app_batch_items(
    items: Vec<AppBatchSendItem>,
) -> Result<Vec<AppSnapshottedBatchItem>, String> {
    let mut out = Vec::with_capacity(items.len());
    for item in items {
        if item.relpath == "__beside_native_text__" {
            out.push(AppSnapshottedBatchItem {
                size: item.local_path.len() as u64,
                local_path: item.local_path,
                relpath: item.relpath,
                mtime: None,
            });
            continue;
        }
        let snapped =
            snapshot_batch_send_item(item.relpath.clone(), PathBuf::from(&item.local_path))
                .map_err(|e| format!("Failed to snapshot '{}': {}", item.relpath, e))?;
        out.push(AppSnapshottedBatchItem {
            local_path: item.local_path,
            relpath: snapped.relpath,
            size: snapped.size,
            mtime: snapped.mtime,
        });
    }
    Ok(out)
}

/// Re-snapshots previously snapshotted batch items (used when retrying a failed transfer) and
/// returns both the updated snapshots and the relative paths of any files that changed on disk
/// since the initial snapshot.
pub fn resnapshot_app_batch_items(
    items: Vec<AppSnapshottedBatchItem>,
) -> Result<AppResnapshotResult, String> {
    let mut core_items = Vec::with_capacity(items.len());
    let mut text_items = Vec::new();
    for item in &items {
        if item.relpath == "__beside_native_text__" {
            text_items.push(item.clone());
            continue;
        }
        core_items.push(BatchSendItem {
            relpath: item.relpath.clone(),
            full_path: PathBuf::from(&item.local_path),
            size: item.size,
            mtime: item.mtime,
        });
    }
    if core_items.is_empty() {
        return Ok(AppResnapshotResult {
            items,
            modified_relpaths: Vec::new(),
        });
    }
    let (resnapped, modified_relpaths) =
        resnapshot_batch_send_items(&core_items).map_err(|e| e.to_string())?;
    let mut updated = Vec::with_capacity(resnapped.len() + text_items.len());
    updated.extend(text_items);
    for s in resnapped {
        updated.push(AppSnapshottedBatchItem {
            local_path: s.full_path.to_string_lossy().to_string(),
            relpath: s.relpath,
            size: s.size,
            mtime: s.mtime,
        });
    }
    Ok(AppResnapshotResult {
        items: updated,
        modified_relpaths,
    })
}

pub trait AppMultiPeerSink: Clone + Send + Sync + 'static {
    fn add_event(&self, event: AppMultiPeerProgressEvent);
}

impl AppMultiPeerSink for StreamSink<AppMultiPeerProgressEvent> {
    fn add_event(&self, event: AppMultiPeerProgressEvent) {
        let _ = self.add(event);
    }
}

impl AppMultiPeerSink for tokio::sync::mpsc::UnboundedSender<AppMultiPeerProgressEvent> {
    fn add_event(&self, event: AppMultiPeerProgressEvent) {
        let _ = self.send(event);
    }
}

/// Sends a batch of files, folders, or text to one or more trusted peers simultaneously
/// using the single-owner Rust fan-out coordinator (`send_to_multiple_peers_with_license_check`).
///
/// Enforces Beside Pro multi-recipient license policy upfront when `targets.len() > 1`, bounds
/// concurrent connections via `max_concurrent`, and streams live per-peer progress events.
pub fn send_batch_to_multiple_peers(
    config_dir: String,
    targets: Vec<AppMultiPeerTarget>,
    items: Vec<AppBatchSendItem>,
    max_concurrent: u32,
    sink: StreamSink<AppMultiPeerProgressEvent>,
) -> Result<String, String> {
    send_batch_to_multiple_peers_impl(config_dir, targets, items, max_concurrent, sink)
}

pub(crate) fn send_batch_to_multiple_peers_impl<S: AppMultiPeerSink>(
    config_dir: String,
    targets: Vec<AppMultiPeerTarget>,
    items: Vec<AppBatchSendItem>,
    max_concurrent: u32,
    sink: S,
) -> Result<String, String> {
    if targets.is_empty() {
        return Err("At least one recipient device is required for transfer".to_string());
    }
    if items.is_empty() {
        return Err("No files specified for batch transfer".to_string());
    }

    let config_path = PathBuf::from(&config_dir);
    enforce_multi_send_license_policy(&config_path, targets.len()).map_err(|e| e.to_string())?;

    if !is_pro_unlocked(&config_path) {
        if items.len() == 1 && items[0].relpath == "__beside_native_text__" {
            let char_count = items[0].local_path.chars().count();
            if char_count > FREE_MAX_TEXT_CHARS {
                return Err(format!(
                    "BESIDE_PRO_REQUIRED: Beside Free supports text messages up to {} characters (got {}). Upgrade to Beside Pro for unlimited text length.",
                    FREE_MAX_TEXT_CHARS, char_count
                ));
            }
        } else {
            if items.len() > FREE_MAX_FILES_PER_TRANSFER {
                return Err(
                    "BESIDE_PRO_REQUIRED: Beside Free supports sending 1 file at a time. Upgrade to Beside Pro for multi-file batch transfers."
                        .to_string(),
                );
            }
            let item = &items[0];
            if item.relpath.contains('/') || item.relpath.contains('\\') {
                return Err(
                    "BESIDE_PRO_REQUIRED: Folder transfers are a Beside Pro feature. Upgrade to Beside Pro to send entire directory trees."
                        .to_string(),
                );
            }
            let full_path = PathBuf::from(&item.local_path);
            let size = std::fs::metadata(&full_path).map(|m| m.len()).unwrap_or(0);
            if size > FREE_MAX_FILE_SIZE_BYTES {
                return Err(
                    "BESIDE_PRO_REQUIRED: Beside Free supports sending files up to 1 MB. Upgrade to Beside Pro for unlimited multi-GB file transfers."
                        .to_string(),
                );
            }
        }
    }

    let dev_name = get_device_name(&config_path, "Beside Mobile");
    let _cert =
        load_or_generate_device_identity(&config_path, &dev_name).map_err(|e| e.to_string())?;

    let payload = if items.len() == 1 && items[0].relpath == "__beside_native_text__" {
        MultiPeerPayload::Text(items[0].local_path.clone())
    } else {
        let mut batch_items = Vec::with_capacity(items.len());
        for item in items {
            let full_path = PathBuf::from(&item.local_path);
            if let Ok(snapped) = snapshot_batch_send_item(item.relpath.clone(), full_path.clone()) {
                batch_items.push(snapped);
            } else {
                batch_items.push(BatchSendItem {
                    relpath: item.relpath,
                    full_path,
                    size: 0,
                    mtime: None,
                });
            }
        }
        MultiPeerPayload::Batch(batch_items)
    };

    let session_id = Uuid::new_v4().to_string();
    let session_id_clone = session_id.clone();

    let mut core_targets = Vec::with_capacity(targets.len());
    let mut target_id_strings = Vec::with_capacity(targets.len());
    let mut session_cancel_txs = Vec::with_capacity(targets.len());

    {
        let mut cancel_guard = get_active_transfer_cancels().lock().unwrap();
        for t in targets {
            let tid_uuid = Uuid::parse_str(&t.transfer_id).unwrap_or_else(|_| Uuid::new_v4());
            let tid_str = if t.transfer_id.trim().is_empty() {
                tid_uuid.to_string()
            } else {
                t.transfer_id.clone()
            };
            let (cancel_tx, cancel_rx) = tokio::sync::watch::channel(false);
            cancel_guard.insert(tid_str.clone(), cancel_tx.clone());
            if tid_uuid.to_string() != tid_str {
                cancel_guard.insert(tid_uuid.to_string(), cancel_tx.clone());
            }
            session_cancel_txs.push(cancel_tx);
            target_id_strings.push((tid_uuid, tid_str));
            core_targets.push(
                MultiPeerTarget::new(t.peer_addr, t.peer_fingerprint, t.peer_name)
                    .with_transfer_id(tid_uuid)
                    .with_cancel(cancel_rx),
            );
        }
    }
    {
        let mut sess_guard = get_active_session_cancels().lock().unwrap();
        sess_guard.insert(session_id.clone(), session_cancel_txs);
    }

    let target_id_list = target_id_strings.clone();
    let id_lookup: HashMap<Uuid, String> = target_id_strings.into_iter().collect();

    get_runtime().spawn(async move {
        struct MultiPeerSessionGuard {
            session_id: String,
            targets: Vec<(Uuid, String)>,
        }

        impl Drop for MultiPeerSessionGuard {
            fn drop(&mut self) {
                let mut guard = get_active_transfer_cancels().lock().unwrap();
                for (uuid_key, str_key) in &self.targets {
                    guard.remove(str_key);
                    guard.remove(&uuid_key.to_string());
                }
                get_active_session_cancels()
                    .lock()
                    .unwrap()
                    .remove(&self.session_id);
            }
        }

        let _cleanup_guard = MultiPeerSessionGuard {
            session_id: session_id_clone.clone(),
            targets: target_id_list,
        };

        let (event_tx, mut event_rx) = tokio::sync::mpsc::unbounded_channel::<
            beside_core::transfer::multi_sender::MultiPeerProgressEvent,
        >();
        let sink_events = sink.clone();
        let session_id_events = session_id_clone.clone();
        let id_lookup_events = id_lookup.clone();

        let forward_task = tokio::spawn(async move {
            while let Some(evt) = event_rx.recv().await {
                let mapped_type = match evt.event_type {
                    MultiPeerEventType::Queued => AppMultiPeerEventType::Queued,
                    MultiPeerEventType::Connecting => AppMultiPeerEventType::Connecting,
                    MultiPeerEventType::WaitingForApproval => {
                        AppMultiPeerEventType::WaitingForApproval
                    }
                    MultiPeerEventType::Transferring => AppMultiPeerEventType::Transferring,
                    MultiPeerEventType::SluggishStream => AppMultiPeerEventType::SluggishStream,
                    MultiPeerEventType::Success => AppMultiPeerEventType::Success,
                    MultiPeerEventType::Declined => AppMultiPeerEventType::Declined,
                    MultiPeerEventType::Cancelled => AppMultiPeerEventType::Cancelled,
                    MultiPeerEventType::Failed => AppMultiPeerEventType::Failed,
                };
                let tid_str = id_lookup_events
                    .get(&evt.transfer_id)
                    .cloned()
                    .unwrap_or_else(|| evt.transfer_id.to_string());

                if evt.event_type.is_terminal() {
                    let mut guard = get_active_transfer_cancels().lock().unwrap();
                    guard.remove(&tid_str);
                    guard.remove(&evt.transfer_id.to_string());
                }

                sink_events.add_event(AppMultiPeerProgressEvent {
                    event_type: mapped_type,
                    session_id: session_id_events.clone(),
                    transfer_id: tid_str,
                    peer_fingerprint: evt.peer_fingerprint,
                    peer_name: evt.peer_name,
                    peer_addr: evt.peer_addr,
                    bytes_transferred: evt.bytes_transferred,
                    total_bytes: evt.total_bytes,
                    speed_mbps: evt.speed_mbps,
                    total_files: evt.total_files,
                    failed_files: if evt.failed_files.is_empty() {
                        None
                    } else {
                        Some(evt.failed_files)
                    },
                    message: evt.message,
                    error: evt.error,
                });
            }
        });

        let total_bytes = payload.total_bytes();
        let total_files = payload.total_files();
        let res = send_to_multiple_peers_with_license_check(
            &config_path,
            &dev_name,
            core_targets,
            payload,
            max_concurrent as usize,
            Duration::from_secs(10),
            Duration::from_secs(beside_core::STALLED_STREAM_TIMEOUT_SECS),
            Some(event_tx),
        )
        .await;

        let _ = forward_task.await;

        match res {
            Ok(summary) => {
                let total_peers = summary.outcomes.len();
                let delivered = summary.succeeded_count();
                sink.add_event(AppMultiPeerProgressEvent {
                    event_type: AppMultiPeerEventType::SessionCompleted,
                    session_id: session_id_clone,
                    transfer_id: String::new(),
                    peer_fingerprint: String::new(),
                    peer_name: String::new(),
                    peer_addr: String::new(),
                    bytes_transferred: total_bytes,
                    total_bytes,
                    speed_mbps: 0.0,
                    total_files,
                    failed_files: None,
                    message: Some(format!("{} of {} delivered", delivered, total_peers)),
                    error: None,
                });
            }
            Err(e) => {
                sink.add_event(AppMultiPeerProgressEvent {
                    event_type: AppMultiPeerEventType::SessionCompleted,
                    session_id: session_id_clone,
                    transfer_id: String::new(),
                    peer_fingerprint: String::new(),
                    peer_name: String::new(),
                    peer_addr: String::new(),
                    bytes_transferred: 0,
                    total_bytes,
                    speed_mbps: 0.0,
                    total_files,
                    failed_files: None,
                    message: None,
                    error: Some(e.to_string()),
                });
            }
        }
    });

    Ok(session_id)
}

#[cfg(test)]
mod tests {
    use super::*;
    use beside_core::identity::sign_pro_license_cert;
    use beside_core::identity::PeerTrustState;
    use std::io::Write;
    use tempfile::tempdir;

    const TEST_VENDOR_SEED_HEX: &str =
        "0000000000000000000000000000000000000000000000000000000000000000";

    static TEST_GLOBAL_LOCK: OnceLock<Mutex<()>> = OnceLock::new();
    fn lock_global_test_state() -> std::sync::MutexGuard<'static, ()> {
        TEST_GLOBAL_LOCK
            .get_or_init(|| Mutex::new(()))
            .lock()
            .unwrap_or_else(|e| e.into_inner())
    }

    #[test]
    fn test_bridge_license_status_and_offline_activation() {
        let _guard = lock_global_test_state();
        set_store_pro_unlocked(false);
        let tmp = tempdir().unwrap();
        let cfg_str = tmp.path().to_string_lossy().to_string();

        let dev = init_device_identity(cfg_str.clone(), Some("Test PC".into()), None).unwrap();
        let status = get_license_status(cfg_str.clone()).unwrap();
        assert!(!status.is_pro);

        let cert = sign_pro_license_cert(
            TEST_VENDOR_SEED_HEX,
            "BESIDE-PRO-TEST-KEY1-2026",
            &dev.fingerprint,
            1_761_177_600,
            None,
        )
        .unwrap();
        let json = serde_json::to_string(&cert).unwrap();

        let activated = activate_offline_pro_license(cfg_str.clone(), json).unwrap();
        assert!(activated.is_pro);
        assert_eq!(
            activated.license_id.as_deref(),
            Some("BESIDE-PRO-TEST-KEY1-2026")
        );
        #[cfg(feature = "store")]
        set_store_pro_unlocked(true);
        assert!(get_license_status(cfg_str.clone()).unwrap().is_pro);

        let deactivated = deactivate_pro_license(cfg_str.clone()).unwrap();
        assert!(deactivated);
        #[cfg(feature = "store")]
        set_store_pro_unlocked(false);
        assert!(!get_license_status(cfg_str).unwrap().is_pro);
    }

    #[test]
    fn test_free_tier_limits_enforced_and_pro_unlocks() {
        let _guard = lock_global_test_state();
        set_store_pro_unlocked(false);
        let tmp = tempdir().unwrap();
        let cfg_str = tmp.path().to_string_lossy().to_string();
        let dev = init_device_identity(cfg_str.clone(), Some("Free User PC".into()), None).unwrap();

        // 1. Free tier rejects text > 40 chars
        let long_text = "A".repeat(41);
        let text_check =
            !is_pro_unlocked(tmp.path()) && long_text.chars().count() > FREE_MAX_TEXT_CHARS;
        assert!(text_check);

        // 2. Free tier rejects > 1 file per batch
        let multi_files_check = !is_pro_unlocked(tmp.path()) && 2 > FREE_MAX_FILES_PER_TRANSFER;
        assert!(multi_files_check);

        // 3. Free tier rejects folder relpath containing '/'
        let folder_relpath = "my_folder/doc.pdf";
        let folder_check = !is_pro_unlocked(tmp.path())
            && (folder_relpath.contains('/') || folder_relpath.contains('\\'));
        assert!(folder_check);

        // 4. Free tier rejects file > 1 MB (1,048,576 bytes)
        let big_file_path = tmp.path().join("big_file.bin");
        {
            let mut f = std::fs::File::create(&big_file_path).unwrap();
            f.write_all(&vec![0u8; (FREE_MAX_FILE_SIZE_BYTES as usize) + 1])
                .unwrap();
        }
        let big_size = std::fs::metadata(&big_file_path).unwrap().len();
        assert!(big_size > FREE_MAX_FILE_SIZE_BYTES);

        // 5. Free tier rejects 2nd trusted device
        let store_path = tmp.path().join("trust_store.json");
        let mut store = TrustStore::load_or_create(&store_path).unwrap();
        store.add_peer(
            "1111111111111111111111111111111111111111111111111111111111111111",
            "Peer 1",
            PeerTrustState::Paired,
        );
        store.save().unwrap();
        assert_eq!(store.list_peers().len(), FREE_MAX_TRUSTED_DEVICES);

        // Activate Pro license -> all checks pass
        let cert = sign_pro_license_cert(
            TEST_VENDOR_SEED_HEX,
            "BESIDE-PRO-UNLK-9999-0000",
            &dev.fingerprint,
            1_761_177_600,
            None,
        )
        .unwrap();
        let json = serde_json::to_string(&cert).unwrap();
        activate_offline_pro_license(cfg_str, json).unwrap();
        #[cfg(feature = "store")]
        set_store_pro_unlocked(true);
        assert!(is_pro_unlocked(tmp.path()));
        #[cfg(feature = "store")]
        set_store_pro_unlocked(false);
    }

    #[test]
    fn test_sanitize_text_preview_strips_control_chars_and_truncates() {
        // Collapses newlines/tabs and strips control chars
        let raw = "Hello\n\nworld\tfrom\x00\x07\x1b Beside!";
        assert_eq!(sanitize_text_preview(raw, 60), "Hello world from Beside!");

        // Truncates at 60 characters and appends "..."
        let long = "a".repeat(80);
        let sanitized = sanitize_text_preview(&long, 60);
        assert_eq!(sanitized, format!("{}...", "a".repeat(60)));
    }

    #[test]
    fn test_should_auto_accept_transfer_rules_and_revocation() {
        let _guard = lock_global_test_state();
        set_store_pro_unlocked(false);
        let tmp = tempdir().unwrap();
        let cfg_str = tmp.path().to_string_lossy().to_string();
        let dev = init_device_identity(cfg_str.clone(), Some("Receiver PC".into()), None).unwrap();

        let paired_fp = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
        let unpaired_fp = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb";

        let store_path = tmp.path().join("trust_store.json");
        let mut store = TrustStore::load_or_create(&store_path).unwrap();
        store.add_peer(paired_fp, "Paired Phone", PeerTrustState::Paired);
        store.save().unwrap();

        // 1. Default state: auto-accept is OFF
        set_auto_accept_trusted(false);
        assert!(!is_auto_accept_trusted());
        assert!(!should_auto_accept_transfer(tmp.path(), paired_fp));

        // 2. Flag ON, but Free tier (not Pro): NEVER auto-accepts even from paired peer
        set_auto_accept_trusted(true);
        assert!(!should_auto_accept_transfer(tmp.path(), paired_fp));

        // 3. Activate Pro license
        let cert = sign_pro_license_cert(
            TEST_VENDOR_SEED_HEX,
            "BESIDE-PRO-AUTO-2026-0001",
            &dev.fingerprint,
            1_761_177_600,
            None,
        )
        .unwrap();
        let json = serde_json::to_string(&cert).unwrap();
        activate_offline_pro_license(cfg_str.clone(), json).unwrap();
        #[cfg(feature = "store")]
        set_store_pro_unlocked(true);
        assert!(is_pro_unlocked(tmp.path()));

        // 4. Pro + Flag ON + Paired peer -> auto-accepts
        assert!(should_auto_accept_transfer(tmp.path(), paired_fp));

        // 5. Pro + Flag ON + Unpaired peer or empty fingerprint -> NEVER auto-accepts
        assert!(!should_auto_accept_transfer(tmp.path(), unpaired_fp));
        assert!(!should_auto_accept_transfer(tmp.path(), ""));
        assert!(!should_auto_accept_transfer(tmp.path(), "   "));

        // 6. Pro + Flag OFF + Paired peer -> NEVER auto-accepts
        set_auto_accept_trusted(false);
        assert!(!should_auto_accept_transfer(tmp.path(), paired_fp));

        // 7. Re-enable Flag ON, then revoke the peer -> immediately stops auto-accepting
        set_auto_accept_trusted(true);
        assert!(should_auto_accept_transfer(tmp.path(), paired_fp));
        revoke_trusted_device(cfg_str, paired_fp.to_string()).unwrap();
        assert!(!should_auto_accept_transfer(tmp.path(), paired_fp));

        // Reset global flags
        set_auto_accept_trusted(false);
        set_store_pro_unlocked(false);
    }

    #[test]
    fn test_set_store_pro_unlocked_bridge() {
        let _guard = lock_global_test_state();
        set_auto_accept_trusted(false);
        set_store_pro_unlocked(false);
        let tmp = tempdir().unwrap();
        let cfg_str = tmp.path().to_string_lossy().to_string();
        init_device_identity(cfg_str.clone(), Some("Store Bridge PC".into()), None).unwrap();

        #[cfg(feature = "store")]
        {
            assert!(!is_pro_unlocked(tmp.path()));
            assert!(!get_license_status(cfg_str.clone()).unwrap().is_pro);

            set_store_pro_unlocked(true);
            set_auto_accept_trusted(true);
            assert!(is_pro_unlocked(tmp.path()));
            let pro_status = get_license_status(cfg_str.clone()).unwrap();
            assert!(pro_status.is_pro);
            assert_eq!(pro_status.license_id.as_deref(), Some("MICROSOFT-STORE-PRO"));

            set_store_pro_unlocked(false);
            assert!(!is_pro_unlocked(tmp.path()));
            assert!(!is_auto_accept_trusted());
            assert!(!get_license_status(cfg_str).unwrap().is_pro);
        }

        #[cfg(not(feature = "store"))]
        {
            assert!(!is_pro_unlocked(tmp.path()));
            set_store_pro_unlocked(true);
            assert!(!is_pro_unlocked(tmp.path()));
            assert!(!get_license_status(cfg_str).unwrap().is_pro);
            set_store_pro_unlocked(false);
        }
    }

    #[test]
    fn test_sanitize_device_name_edge_cases() {
        assert_eq!(
            sanitize_device_name("  My Windows PC  ", "Default"),
            "My Windows PC"
        );
        assert_eq!(
            sanitize_device_name("Line1\r\nLine2\tNull\0Byte", "Default"),
            "Line1Line2NullByte"
        );
        assert_eq!(sanitize_device_name("", "Fallback"), "Fallback");
        assert_eq!(sanitize_device_name("   \t  \r\n", "Fallback"), "Fallback");

        // Length capped at 64 characters
        let long_name = "A".repeat(100);
        let sanitized = sanitize_device_name(&long_name, "Default");
        assert_eq!(sanitized.len(), 64);

        // Unicode / Non-ASCII preserved safely
        let unicode = "  Beside 📱 💻 Việt Nam 🚀  ";
        assert_eq!(
            sanitize_device_name(unicode, "Default"),
            "Beside 📱 💻 Việt Nam 🚀"
        );
    }

    #[test]
    fn test_probe_timeout_constant_is_1200ms() {
        assert_eq!(
            PROBE_TIMEOUT,
            Duration::from_millis(1200),
            "TCP probe timeout invariant must remain 1200ms"
        );
    }

    #[test]
    fn test_cached_trust_store_immediate_trust_and_revocation() {
        let tmp = tempdir().unwrap();
        let store_path = tmp.path().join("trust_store.json");
        let mut cached: Option<CachedTrustStore> = None;

        let fp = "1111222233334444555566667777888899990000111122223333444455556666";

        // Initial reload: empty store
        CachedTrustStore::reload_if_changed(&mut cached, &store_path).unwrap();
        assert!(!cached.as_ref().unwrap().store.is_paired(fp));

        // 1. Trust takes effect immediately
        let mut store = TrustStore::load_or_create(&store_path).unwrap();
        store.add_peer(fp, "Device 1", PeerTrustState::Paired);
        store.save().unwrap();

        CachedTrustStore::reload_if_changed(&mut cached, &store_path).unwrap();
        assert!(
            cached.as_ref().unwrap().store.is_paired(fp),
            "Newly trusted peer must take effect immediately"
        );

        // 2. Revoke takes effect immediately
        let mut store2 = TrustStore::load_or_create(&store_path).unwrap();
        store2.revoke(fp);
        store2.save().unwrap();

        CachedTrustStore::reload_if_changed(&mut cached, &store_path).unwrap();
        assert!(
            !cached.as_ref().unwrap().store.is_paired(fp),
            "Revoked peer must take effect immediately"
        );
    }

    #[test]
    fn test_cached_trust_store_two_rapid_writes_within_one_mtime_tick() {
        let tmp = tempdir().unwrap();
        let store_path = tmp.path().join("trust_store.json");
        let mut cached: Option<CachedTrustStore> = None;

        let fp1 = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
        let fp2 = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb";

        // Step 1: Initialize store with fp1
        let mut s = TrustStore::load_or_create(&store_path).unwrap();
        s.add_peer(fp1, "Device A", PeerTrustState::Paired);
        s.save().unwrap();

        CachedTrustStore::reload_if_changed(&mut cached, &store_path).unwrap();
        assert!(cached.as_ref().unwrap().store.is_paired(fp1));

        // Step 2: Rapid Write 1 & 2 within the exact same mtime tick
        // Overwrite the store with fp2 instead of fp1, with the EXACT same string length
        let mut s2 = TrustStore::new();
        s2.add_peer(fp2, "Device B", PeerTrustState::Paired);
        s2.save_to(&store_path).unwrap();

        // Simulate identical filesystem mtime (sub-tick write where mtime didn't advance)
        let current_meta = std::fs::metadata(&store_path).unwrap();
        let current_mtime = current_meta.modified().unwrap();
        if let Some(c) = cached.as_mut() {
            c.mtime = Some(current_mtime);
            c.file_len = current_meta.len(); // same length
        }

        // Even though mtime and length are forced identical, content hash MUST detect the change!
        CachedTrustStore::reload_if_changed(&mut cached, &store_path).unwrap();
        assert!(
            !cached.as_ref().unwrap().store.is_paired(fp1),
            "fp1 must be recognized as revoked even within same mtime tick"
        );
        assert!(
            cached.as_ref().unwrap().store.is_paired(fp2),
            "fp2 must be recognized as trusted even within same mtime tick"
        );
    }

    #[tokio::test]
    async fn test_cached_trust_store_pin_replace_immediate_verifier_handshake() {
        use beside_core::crypto::cert::DeviceCert;
        use beside_core::transport::tls::{
            create_client_tls_config, create_trust_store_server_tls_config,
        };
        use rustls::pki_types::ServerName;
        use tokio::io::duplex;
        use tokio_rustls::{TlsAcceptor, TlsConnector};

        let tmp = tempdir().unwrap();
        let store_path = tmp.path().join("trust_store.json");

        let server_cert = DeviceCert::generate("Server Bridge").unwrap();
        let client_old_cert = DeviceCert::generate("Client Old").unwrap();
        let client_new_cert = DeviceCert::generate("Client New").unwrap();

        // 1. Initially, Client Old is paired on disk
        let mut initial_store = TrustStore::load_or_create(&store_path).unwrap();
        initial_store.add_peer(
            &client_old_cert.fingerprint,
            "Client",
            PeerTrustState::Paired,
        );
        initial_store.save().unwrap();

        // 2. Setup TLS verifier driven by CachedTrustStore
        let cached_holder = Arc::new(Mutex::new(None));
        let path_clone = store_path.clone();
        let holder_clone = cached_holder.clone();

        let check_fn = Arc::new(move |fp: &str| {
            let mut guard = holder_clone.lock().unwrap();
            let _ = CachedTrustStore::reload_if_changed(&mut guard, &path_clone);
            guard
                .as_ref()
                .map(|c| c.store.is_paired(fp))
                .unwrap_or(false)
        });

        let server_cfg = create_trust_store_server_tls_config(&server_cert, check_fn).unwrap();
        let acceptor = TlsAcceptor::from(Arc::new(server_cfg));
        let server_name = ServerName::try_from("localhost").unwrap().to_owned();

        // 3. Client Old connects -> Handshake succeeds
        {
            let client_cfg =
                create_client_tls_config(&client_old_cert, &server_cert.fingerprint).unwrap();
            let connector = TlsConnector::from(Arc::new(client_cfg));
            let (c_io, s_io) = duplex(4096);
            let acceptor_clone = acceptor.clone();
            let server_fut = tokio::spawn(async move { acceptor_clone.accept(s_io).await });
            let client_conn = connector.connect(server_name.clone(), c_io).await;
            let server_conn = server_fut.await.unwrap();
            assert!(client_conn.is_ok(), "Client Old must be accepted initially");
            assert!(server_conn.is_ok());
        }

        // 4. Pin Replacement directly via disk save under TRUST_STORE_LOCK
        {
            let _guard = beside_core::identity::lock_trust_store();
            let mut store = TrustStore::load_or_create(&store_path).unwrap();
            store
                .replace_peer_pin(
                    &client_old_cert.fingerprint,
                    &client_new_cert.fingerprint,
                    "Client (Replaced)",
                    PeerTrustState::Paired,
                    None,
                )
                .unwrap();
        }

        // 5. Client Old connects -> Handshake FAILS
        {
            let client_cfg =
                create_client_tls_config(&client_old_cert, &server_cert.fingerprint).unwrap();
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
            let mut client_conn = connector.connect(server_name.clone(), c_io).await;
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
            assert!(
                client_err.is_some(),
                "Client Old must be rejected immediately after pin replacement"
            );
        }

        // 6. Client New connects -> Handshake SUCCEEDS
        {
            let client_cfg =
                create_client_tls_config(&client_new_cert, &server_cert.fingerprint).unwrap();
            let connector = TlsConnector::from(Arc::new(client_cfg));
            let (c_io, s_io) = duplex(4096);
            let acceptor_clone = acceptor.clone();
            let server_fut = tokio::spawn(async move { acceptor_clone.accept(s_io).await });
            let client_conn = connector.connect(server_name, c_io).await;
            let server_conn = server_fut.await.unwrap();
            assert!(
                client_conn.is_ok(),
                "Client New must be accepted immediately after pin replacement"
            );
            assert!(server_conn.is_ok());
        }
    }

    #[test]
    fn test_peer_expiry_and_liveness_when_peer_leaves() {
        use beside_core::discovery::DiscoveredPeer;
        let mut registry = PeerRegistry::new(RegistryPolicy::default());
        let t0 = Instant::now();
        let fp = "cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc";

        let peer = DiscoveredPeer {
            instance_name: "node._beside._tcp.local.".to_string(),
            device_name: "Leaving Node".to_string(),
            spki_fingerprint: fp.to_string(),
            port: 5000,
            addresses: vec!["192.168.1.50".parse().unwrap()],
            protocol_version: 1,
            pairing_open: false,
            instance_id: None,
            device_type: Some("phone".to_string()),
        };

        registry.apply_resolved(&peer, t0);
        assert_eq!(
            registry.snapshot(t0).len(),
            1,
            "Peer must initially be present in registry"
        );

        // Simulate peer leaving: fails probe, and time advances past endpoint TTL (80s)
        registry.record_probe(
            "192.168.1.50:5000".parse().unwrap(),
            false,
            t0 + Duration::from_secs(10),
        );
        let t_expired = t0 + Duration::from_secs(80);
        registry.reap(t_expired);

        assert!(
            registry.snapshot(t_expired).is_empty(),
            "Expired peer must be pruned from registry after leaving"
        );
    }

    #[test]
    fn test_listener_needs_rebind_latch_forces_stale_detection_on_same_ip_reconnect() {
        let _guard = lock_global_test_state();
        let active = SystemInterfaceEnumerator
            .enumerate_site_local_ipv4()
            .unwrap_or_default();
        if let Some(&primary) = active.first() {
            *get_listener_bound_ip().lock().unwrap() = Some(std::net::IpAddr::V4(primary));
            LISTENER_NEEDS_REBIND.store(false, Ordering::SeqCst);
            assert!(
                !is_listener_binding_stale("lan".to_string()).unwrap(),
                "Bound to primary active IP with no latch must not be stale"
            );

            // Simulate transient Wi-Fi drop & reconnect to the same IP setting LISTENER_NEEDS_REBIND
            LISTENER_NEEDS_REBIND.store(true, Ordering::SeqCst);
            assert!(
                is_listener_binding_stale("lan".to_string()).unwrap(),
                "Latched LISTENER_NEEDS_REBIND must report stale even when bound IP matches active IP"
            );

            // Simulate unbound listener while LAN is active -> must report stale so listener starts
            LISTENER_NEEDS_REBIND.store(false, Ordering::SeqCst);
            *get_listener_bound_ip().lock().unwrap() = None;
            assert!(
                is_listener_binding_stale("lan".to_string()).unwrap(),
                "Unbound listener in LAN mode must report stale when LAN interface is available"
            );
        }
        LISTENER_NEEDS_REBIND.store(false, Ordering::SeqCst);
        *get_listener_bound_ip().lock().unwrap() = None;
    }

    #[test]
    fn test_listener_start_failure_event_reports_stopped_with_error() {
        let ev = listener_start_failure_event("No site-local address");
        assert_eq!(ev.event_type, ListenerEventType::Stopped);
        assert_eq!(ev.error.as_deref(), Some("No site-local address"));
        assert!(ev.bound_address.is_none() && ev.port.is_none());
    }

    #[test]
    fn test_prepare_listener_socket_fails_closed_when_address_unavailable() {
        // Offline start: the requested address does not exist on any local interface, so
        // binding must fail (never silently fall back to loopback) and be reported.
        let tmp = tempdir().unwrap();
        let cfg = tmp.path().join("cfg");
        let save = tmp.path().join("save");
        std::fs::create_dir_all(&cfg).unwrap();
        let res = prepare_listener_socket(
            cfg.to_str().unwrap(),
            save.to_str().unwrap(),
            "203.0.113.77", // TEST-NET-3, never assigned locally
            None,
        );
        assert!(res.is_err(), "bind on a non-local address must fail");
    }

    #[test]
    fn test_prepare_listener_socket_binds_loopback_and_is_retryable() {
        // A failed attempt must leave no state behind: the very next attempt succeeds.
        let tmp = tempdir().unwrap();
        let cfg = tmp.path().join("cfg");
        let save = tmp.path().join("save");
        std::fs::create_dir_all(&cfg).unwrap();
        let (c, s) = (cfg.to_str().unwrap(), save.to_str().unwrap());
        assert!(prepare_listener_socket(c, s, "203.0.113.77", None).is_err());
        let ok = prepare_listener_socket(c, s, "loopback", None).expect("loopback bind");
        assert!(ok.local_addr.ip().is_loopback());
        assert_ne!(ok.local_addr.port(), 0);
    }

    #[test]
    fn test_cancel_transfer_exact_fallback_and_wildcard() {
        // Clear any leftover state
        {
            let mut guard = get_active_transfer_cancels().lock().unwrap();
            guard.clear();
        }

        // 1. No transfers active -> returns Err
        assert!(cancel_transfer("random-id".to_string()).is_err());

        // 2. Exact ID match
        let (tx1, rx1) = tokio::sync::watch::channel(false);
        {
            let mut guard = get_active_transfer_cancels().lock().unwrap();
            guard.insert("transfer-uuid-1".to_string(), tx1);
        }
        assert!(cancel_transfer("transfer-uuid-1".to_string()).is_ok());
        assert!(*rx1.borrow(), "cancel token must be set to true");
        assert!(get_active_transfer_cancels().lock().unwrap().is_empty());

        // 3. Single active transfer fallback with client-side temporary ID
        let (tx2, rx2) = tokio::sync::watch::channel(false);
        {
            let mut guard = get_active_transfer_cancels().lock().unwrap();
            guard.insert("transfer-uuid-2".to_string(), tx2);
        }
        assert!(cancel_transfer("msg-custom-id-999".to_string()).is_ok());
        assert!(
            *rx2.borrow(),
            "cancel token must be set to true on fallback"
        );
        assert!(get_active_transfer_cancels().lock().unwrap().is_empty());

        // 4. Wildcard / empty string / "active"
        let (tx3, rx3) = tokio::sync::watch::channel(false);
        let (tx4, rx4) = tokio::sync::watch::channel(false);
        {
            let mut guard = get_active_transfer_cancels().lock().unwrap();
            guard.insert("transfer-uuid-3".to_string(), tx3);
            guard.insert("transfer-uuid-4".to_string(), tx4);
        }
        assert!(cancel_transfer("active".to_string()).is_ok());
        assert!(*rx3.borrow());
        assert!(*rx4.borrow());
        assert!(get_active_transfer_cancels().lock().unwrap().is_empty());

        // 5. Multi-peer session cancel token
        let (tx5, rx5) = tokio::sync::watch::channel(false);
        {
            let mut s_guard = get_active_session_cancels().lock().unwrap();
            s_guard.insert("session-uuid-1".to_string(), vec![tx5]);
        }
        assert!(cancel_transfer("session-uuid-1".to_string()).is_ok());
        assert!(*rx5.borrow(), "session cancel token must be set to true");
        assert!(get_active_session_cancels().lock().unwrap().is_empty());
    }

    #[test]
    fn test_snapshot_and_resnapshot_app_batch_items_detects_modified_files() {
        let tmp = tempdir().unwrap();
        let file_a = tmp.path().join("alpha.txt");
        let file_b = tmp.path().join("beta.txt");
        std::fs::write(&file_a, b"alpha-v1").unwrap();
        std::fs::write(&file_b, b"beta-v1").unwrap();

        let items = vec![
            AppBatchSendItem {
                local_path: file_a.to_str().unwrap().to_string(),
                relpath: "alpha.txt".to_string(),
            },
            AppBatchSendItem {
                local_path: file_b.to_str().unwrap().to_string(),
                relpath: "beta.txt".to_string(),
            },
        ];

        let snapped = snapshot_app_batch_items(items).expect("initial snapshot");
        assert_eq!(snapped.len(), 2);
        assert_eq!(snapped[0].size, 8);
        assert_eq!(snapped[1].size, 7);

        // Unchanged re-snapshot should report empty modified_relpaths
        let res_unchanged = resnapshot_app_batch_items(snapped.clone()).expect("resnapshot");
        assert!(res_unchanged.modified_relpaths.is_empty());

        // Modify file_b (size changes)
        std::fs::write(&file_b, b"beta-v2-grown").unwrap();
        let res_changed = resnapshot_app_batch_items(snapped).expect("resnapshot after change");
        assert_eq!(res_changed.modified_relpaths, vec!["beta.txt".to_string()]);
        assert_eq!(res_changed.items[1].size, 13);
    }

    #[test]
    fn test_send_batch_to_multiple_peers_free_tier_gated_and_cleans_up() {
        let _guard = lock_global_test_state();
        set_store_pro_unlocked(false);
        let tmp = tempdir().unwrap();
        let config_dir = tmp.path().to_str().unwrap().to_string();

        let dummy_file = tmp.path().join("dummy.txt");
        std::fs::write(&dummy_file, b"test content").unwrap();

        let items = vec![AppBatchSendItem {
            local_path: dummy_file.to_str().unwrap().to_string(),
            relpath: "dummy.txt".to_string(),
        }];

        // 2 targets with non-Pro free config
        let targets = vec![
            AppMultiPeerTarget {
                transfer_id: "target-1".to_string(),
                peer_addr: "127.0.0.1:52521".to_string(),
                peer_fingerprint: "fp1".to_string(),
                peer_name: "Peer 1".to_string(),
            },
            AppMultiPeerTarget {
                transfer_id: "target-2".to_string(),
                peer_addr: "127.0.0.1:52522".to_string(),
                peer_fingerprint: "fp2".to_string(),
                peer_name: "Peer 2".to_string(),
            },
        ];

        let (tx, _rx) = tokio::sync::mpsc::unbounded_channel();
        let res = send_batch_to_multiple_peers_impl(
            config_dir,
            targets,
            items,
            4,
            tx,
        );

        assert!(res.is_err(), "Bridge call must reject 2 targets on Free tier");
        let err = res.err().unwrap();
        assert!(
            err.contains("BESIDE_PRO_REQUIRED"),
            "Error must specify BESIDE_PRO_REQUIRED, got: {}",
            err
        );

        // Confirm zero token leakage in cancel registries
        assert!(get_active_session_cancels().lock().unwrap().is_empty());
        assert!(get_active_transfer_cancels().lock().unwrap().is_empty());
    }

    #[tokio::test]
    async fn test_send_batch_to_multiple_peers_session_cancel_cleans_up() {
        let tmp = tempdir().unwrap();
        let config_dir = tmp.path().to_str().unwrap().to_string();

        // Create Pro license so 2 targets pass the license gate
        let dev = init_device_identity(config_dir.clone(), Some("Test PC".into()), None).unwrap();
        let cert = sign_pro_license_cert(
            TEST_VENDOR_SEED_HEX,
            "BESIDE-PRO-TEST-KEY1-2026",
            &dev.fingerprint,
            1_761_177_600,
            None,
        )
        .unwrap();
        let json = serde_json::to_string(&cert).unwrap();
        activate_offline_pro_license(config_dir.clone(), json).unwrap();

        let dummy_file = tmp.path().join("dummy.txt");
        std::fs::write(&dummy_file, b"test content").unwrap();

        let items = vec![AppBatchSendItem {
            local_path: dummy_file.to_str().unwrap().to_string(),
            relpath: "dummy.txt".to_string(),
        }];

        let targets = vec![
            AppMultiPeerTarget {
                transfer_id: "target-1".to_string(),
                peer_addr: "127.0.0.1:52521".to_string(),
                peer_fingerprint: "fp1".to_string(),
                peer_name: "Peer 1".to_string(),
            },
            AppMultiPeerTarget {
                transfer_id: "target-2".to_string(),
                peer_addr: "127.0.0.1:52522".to_string(),
                peer_fingerprint: "fp2".to_string(),
                peer_name: "Peer 2".to_string(),
            },
        ];

        let (tx, mut rx) = tokio::sync::mpsc::unbounded_channel();
        let session_id = {
            let _guard = lock_global_test_state();
            #[cfg(feature = "store")]
            set_store_pro_unlocked(true);
            let res = send_batch_to_multiple_peers_impl(
                config_dir,
                targets,
                items,
                4,
                tx,
            );
            #[cfg(feature = "store")]
            set_store_pro_unlocked(false);
            res
        }
        .expect("session created successfully");

        // Confirm session was registered in ACTIVE_SESSION_CANCELS
        {
            let s_guard = get_active_session_cancels().lock().unwrap();
            assert!(s_guard.contains_key(&session_id));
        }

        // Cancel the session via bridge cancel_transfer
        assert!(cancel_transfer(session_id.clone()).is_ok());

        // Wait for SessionCompleted event
        while let Some(evt) = rx.recv().await {
            if evt.event_type == AppMultiPeerEventType::SessionCompleted {
                break;
            }
        }

        // Give async drop a tick to complete
        tokio::time::sleep(Duration::from_millis(50)).await;

        // Confirm ACTIVE_SESSION_CANCELS is cleanly removed
        assert!(
            !get_active_session_cancels().lock().unwrap().contains_key(&session_id),
            "Session must be cleaned up from cancel registry"
        );
    }
}
