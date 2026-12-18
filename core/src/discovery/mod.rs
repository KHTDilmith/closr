//! Discovery Module
//! Pure-Rust mDNS / DNS-SD peer discovery for Beside.

use crate::error::{BesideError, DiscoveryError};
pub use mdns_sd::{Receiver, ServiceDaemon, ServiceEvent, ServiceInfo};
use std::collections::HashMap;
use std::net::IpAddr;
use std::time::Duration;
use tracing::{debug, info};

pub mod registry;

// Legacy-compatible wire name — must not be renamed so Closr discovers Beside-Setup-v0.3.0 and existing Android builds.
pub const SERVICE_TYPE: &str = "_beside._tcp.local.";

static ANNOUNCEMENT_SEQ: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(1);

/// Stable mDNS instance name for a device: derived from the persistent identity, NOT from
/// the display name. A rename therefore re-announces the same service instance with an
/// updated TXT record instead of creating a "new" device on the network.
/// (`instance_id`, used by tests to run several devices in one process, keeps its old form.)
fn stable_instance_name(
    device_name: &str,
    spki_fingerprint: &str,
    instance_id: Option<&str>,
) -> String {
    match instance_id {
        Some(id) => format!("{}-{}", device_name, id),
        None => {
            let short: String = spki_fingerprint.chars().take(16).collect();
            // Legacy-compatible wire name — must not be renamed (Closr <-> Beside v0.3.0 interoperability).
            format!("beside-{}", short)
        }
    }
}

fn build_service_info(
    device_name: &str,
    spki_fingerprint: &str,
    ip: IpAddr,
    port: u16,
    pairing_open: bool,
    instance_id: Option<&str>,
    device_type: Option<&str>,
) -> Result<ServiceInfo, BesideError> {
    let instance_name = stable_instance_name(device_name, spki_fingerprint, instance_id);
    let host_name = format!(
        "{}.local.",
        instance_name.replace(' ', "-").replace(['(', ')'], "")
    );

    let mut properties = HashMap::new();
    properties.insert("name".to_string(), device_name.to_string());
    properties.insert("fp".to_string(), spki_fingerprint.to_string());
    properties.insert("v".to_string(), crate::PROTOCOL_VERSION.to_string());
    properties.insert(
        "pair".to_string(),
        if pairing_open { "true" } else { "false" }.to_string(),
    );
    if let Some(id) = instance_id {
        properties.insert("id".to_string(), id.to_string());
    }
    if let Some(dt) = device_type {
        let dt = registry::normalize_device_type(Some(dt));
        if dt != "unknown" {
            properties.insert("dt".to_string(), dt);
        }
    }
    let seq = ANNOUNCEMENT_SEQ.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
    let epoch_ms = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0);
    properties.insert("seq".to_string(), format!("{}-{}", epoch_ms, seq));

    let ip_str = ip.to_string();
    let mut service = ServiceInfo::new(
        SERVICE_TYPE,
        &instance_name,
        &host_name,
        &ip_str,
        port,
        Some(properties),
    )
    .map_err(|e| DiscoveryError::InvalidServiceInfo(e.to_string()))?;

    // Cryptographic instance names ("beside-<16-hex-spki>") are globally collision-free.
    // Probing is disabled to avoid dropped multicast probe packets on mobile SoftAP / Wi-Fi
    // interfaces from stalling the announcement, and avoids loopback storms in tests.
    service.set_requires_probe(false);
    Ok(service)
}

/// A discovered Beside peer on the local network.
///
/// NOTE: Discovery is strictly UNAUTHENTICATED. All fields represent advertised
/// information from unverified local UDP multicast packets.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DiscoveredPeer {
    /// Service instance name (e.g. "Alice's Laptop (647a38d7)").
    pub instance_name: String,
    /// Advertised display name from TXT record.
    pub device_name: String,
    /// Advertised SubjectPublicKeyInfo SHA-256 fingerprint (64 lowercase hex chars).
    pub spki_fingerprint: String,
    /// TCP port where the peer's listener is running.
    pub port: u16,
    /// IP addresses resolved for the peer.
    pub addresses: Vec<IpAddr>,
    /// Protocol version advertised in TXT record.
    pub protocol_version: u32,
    /// Whether the peer advertises an open pairing window.
    pub pairing_open: bool,
    /// Optional instance ID used for deterministic test filtering.
    pub instance_id: Option<String>,
    /// Advertised device type (`dt` TXT key): phone / tablet / laptop / desktop.
    /// `None` for peers that do not advertise it (older versions). Never guessed from the name.
    pub device_type: Option<String>,
}

/// Handle to a registered mDNS advertisement.
/// Unregisters and sends an RFC 6762 goodbye packet upon drop.
pub struct RegisteredService {
    daemon: ServiceDaemon,
    fullname: String,
    pub advertised_ip: IpAddr,
    pub advertised_port: u16,
    device_type: Option<String>,
    unregistered: bool,
}

impl std::fmt::Debug for RegisteredService {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("RegisteredService")
            .field("fullname", &self.fullname)
            .field("advertised_ip", &self.advertised_ip)
            .field("advertised_port", &self.advertised_port)
            .finish()
    }
}

impl RegisteredService {
    /// Explicitly unregisters the service, broadcasting a goodbye packet (TTL=0).
    pub fn unregister(mut self) -> Result<(), BesideError> {
        self.unregistered = true;
        self.daemon
            .unregister(&self.fullname)
            .map_err(|e| DiscoveryError::Mdns(e.to_string()))?;
        Ok(())
    }

    /// Explicitly unregisters the service and shuts down its dedicated mDNS daemon thread and sockets.
    pub fn unregister_and_shutdown(mut self) {
        self.unregistered = true;
        if let Ok(rx) = self.daemon.unregister(&self.fullname) {
            let _ = rx.recv_timeout(Duration::from_millis(150));
        }
        let _ = self.daemon.shutdown();
    }

    /// Returns the registered full service instance name.
    pub fn fullname(&self) -> &str {
        &self.fullname
    }

    /// Re-announces the service with a new bound IP address (e.g. after Wi-Fi reconnect or DHCP renew).
    ///
    /// This method:
    /// 1. Unregisters the old service fullname, broadcasting an RFC 6762 goodbye packet (TTL=0)
    ///    so stale self-entries do not linger on the network.
    /// 2. Registers the new advertisement with the new bound address.
    /// 3. Preserves the hard invariant: advertised mDNS address == new bound TCP address.
    pub fn reannounce(
        &mut self,
        new_ip: IpAddr,
        new_port: Option<u16>,
        device_name: &str,
        spki_fingerprint: &str,
        pairing_open: bool,
        instance_id: Option<&str>,
    ) -> Result<(), BesideError> {
        let actual_port = new_port.unwrap_or(self.advertised_port);

        let my_service = build_service_info(
            device_name,
            spki_fingerprint,
            new_ip,
            actual_port,
            pairing_open,
            instance_id,
            self.device_type.as_deref(),
        )?;

        let new_fullname = my_service.get_fullname().to_string();

        // If the service fullname changed, unregister the old name with goodbye (TTL=0).
        // If the fullname is unchanged, mdns-sd's register updates and re-announces in-place.
        if new_fullname != self.fullname {
            let _ = self.daemon.unregister(&self.fullname);
        }

        self.daemon
            .register(my_service)
            .map_err(|e| DiscoveryError::Mdns(e.to_string()))?;

        info!(
            "Re-announced mDNS advertisement on network change: {} at {}:{} (old: {}:{})",
            new_fullname, new_ip, actual_port, self.advertised_ip, self.advertised_port
        );

        self.fullname = new_fullname;
        self.advertised_ip = new_ip;
        self.advertised_port = actual_port;

        Ok(())
    }
}

impl Drop for RegisteredService {
    fn drop(&mut self) {
        if !self.unregistered {
            let _ = self.daemon.unregister(&self.fullname);
        }
    }
}

/// Service locator for local Beside peers using mDNS/DNS-SD.
#[derive(Clone)]
pub struct DiscoveryService {
    daemon: Option<ServiceDaemon>,
    injected_error: Option<DiscoveryError>,
}

impl std::fmt::Debug for DiscoveryService {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("DiscoveryService")
            .field("has_daemon", &self.daemon.is_some())
            .field("injected_error", &self.injected_error)
            .finish()
    }
}

impl DiscoveryService {
    /// Creates a new discovery service instance.
    pub fn new() -> Result<Self, BesideError> {
        let daemon = ServiceDaemon::new().map_err(|e| DiscoveryError::Mdns(e.to_string()))?;
        Ok(Self {
            daemon: Some(daemon),
            injected_error: None,
        })
    }

    /// Creates a simulated DiscoveryService with an injected error (e.g. port blocked/occupied).
    /// Used for deterministic error testing without altering OS network state.
    pub fn new_with_injected_error(err: DiscoveryError) -> Self {
        Self {
            daemon: None,
            injected_error: Some(err),
        }
    }

    /// Registers and advertises a Beside listener on the network.
    ///
    /// HARD INVARIANT (M4): The advertised address MUST always equal the bound TCP address.
    /// Explicit IP address is required; automatic address discovery (`enable_addr_auto`) is banned.
    pub fn register_advertisement(
        &self,
        device_name: &str,
        spki_fingerprint: &str,
        ip: IpAddr,
        port: u16,
        pairing_open: bool,
        instance_id: Option<&str>,
    ) -> Result<RegisteredService, BesideError> {
        self.register_advertisement_with_type(
            device_name,
            spki_fingerprint,
            ip,
            port,
            pairing_open,
            instance_id,
            None,
        )
    }

    /// Same as [`Self::register_advertisement`], additionally advertising the device type
    /// (`dt` TXT key: phone / tablet / laptop / desktop) so peers never have to guess it
    /// from the display name.
    #[allow(clippy::too_many_arguments)]
    pub fn register_advertisement_with_type(
        &self,
        device_name: &str,
        spki_fingerprint: &str,
        ip: IpAddr,
        port: u16,
        pairing_open: bool,
        instance_id: Option<&str>,
        device_type: Option<&str>,
    ) -> Result<RegisteredService, BesideError> {
        if let Some(ref err) = self.injected_error {
            return Err(err.clone().into());
        }

        let daemon = self
            .daemon
            .as_ref()
            .ok_or_else(|| DiscoveryError::Mdns("Daemon not initialized".to_string()))?;

        let my_service = build_service_info(
            device_name,
            spki_fingerprint,
            ip,
            port,
            pairing_open,
            instance_id,
            device_type,
        )?;

        let fullname = my_service.get_fullname().to_string();

        daemon
            .register(my_service)
            .map_err(|e| DiscoveryError::Mdns(e.to_string()))?;

        info!(
            "Registered mDNS advertisement: {} at {}:{}",
            fullname, ip, port
        );

        Ok(RegisteredService {
            daemon: daemon.clone(),
            fullname,
            advertised_ip: ip,
            advertised_port: port,
            device_type: device_type.map(|s| s.to_string()),
            unregistered: false,
        })
    }

    /// Browses for Beside peers on the local network for `timeout` duration.
    pub fn browse(
        &self,
        timeout: Duration,
        filter_instance_id: Option<&str>,
    ) -> Result<Vec<DiscoveredPeer>, BesideError> {
        if let Some(ref err) = self.injected_error {
            return Err(err.clone().into());
        }

        let daemon = self
            .daemon
            .as_ref()
            .ok_or_else(|| DiscoveryError::Mdns("Daemon not initialized".to_string()))?;

        let receiver = daemon
            .browse(SERVICE_TYPE)
            .map_err(|e| DiscoveryError::Mdns(e.to_string()))?;

        let mut peers = HashMap::new();
        let start = std::time::Instant::now();

        while start.elapsed() < timeout {
            let remaining = timeout.saturating_sub(start.elapsed());
            if let Ok(event) = receiver.recv_timeout(remaining.min(Duration::from_millis(100))) {
                match event {
                    ServiceEvent::ServiceResolved(info) => {
                        debug!("Resolved mDNS service: {}", info.get_fullname());
                        if let Some(peer) = parse_service_info(&info) {
                            if let Some(filter_id) = filter_instance_id {
                                if peer.instance_id.as_deref() != Some(filter_id) {
                                    continue;
                                }
                            }
                            peers.insert(peer.instance_name.clone(), peer);
                        }
                    }
                    ServiceEvent::ServiceRemoved(_service_type, fullname) => {
                        debug!("Removed mDNS service: {}", fullname);
                        peers.retain(|_, p| !fullname.contains(&p.instance_name));
                    }
                    _ => {}
                }
            }
        }

        if let Some(ref daemon) = self.daemon {
            let _ = daemon.stop_browse(SERVICE_TYPE);
        }

        Ok(peers.into_values().collect())
    }

    /// Starts a continuous browse channel on the mDNS daemon.
    pub fn start_browse(&self) -> Result<mdns_sd::Receiver<ServiceEvent>, BesideError> {
        if let Some(ref err) = self.injected_error {
            return Err(err.clone().into());
        }
        let daemon = self
            .daemon
            .as_ref()
            .ok_or_else(|| DiscoveryError::Mdns("Daemon not initialized".to_string()))?;
        daemon
            .browse(SERVICE_TYPE)
            .map_err(|e| BesideError::from(DiscoveryError::Mdns(e.to_string())))
    }

    /// Stops browsing for the Beside service type.
    pub fn stop_browse(&self) -> Result<(), BesideError> {
        if let Some(ref daemon) = self.daemon {
            let _ = daemon.stop_browse(SERVICE_TYPE);
        }
        Ok(())
    }

    /// Cleanly shuts down the underlying mDNS daemon thread and closes sockets.
    pub fn shutdown(&self) {
        if let Some(ref daemon) = self.daemon {
            let _ = daemon.stop_browse(SERVICE_TYPE);
            let _ = daemon.shutdown();
        }
    }
}

/// Backoff and retry policy for browse daemon failures.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct BrowseRetryPolicy {
    pub max_retries: u32,
    pub initial_delay: Duration,
    pub max_delay: Duration,
    pub multiplier: u32,
}

impl Default for BrowseRetryPolicy {
    fn default() -> Self {
        Self {
            max_retries: 5,
            initial_delay: Duration::from_secs(1),
            max_delay: Duration::from_secs(30),
            multiplier: 2,
        }
    }
}

impl BrowseRetryPolicy {
    /// Returns the backoff duration for the given 1-based attempt index,
    /// or `None` if `attempt` exceeds `max_retries`.
    pub fn delay_for_attempt(&self, attempt: u32) -> Option<Duration> {
        if attempt == 0 || attempt > self.max_retries {
            return None;
        }
        let factor = self.multiplier.saturating_pow(attempt.saturating_sub(1));
        let delay_ms = (self.initial_delay.as_millis() as u64).saturating_mul(factor as u64);
        let capped = Duration::from_millis(delay_ms).min(self.max_delay);
        Some(capped)
    }
}

pub fn parse_service_info(info: &mdns_sd::ResolvedService) -> Option<DiscoveredPeer> {
    let properties = info.get_properties();
    let device_name = properties.get_property_val_str("name")?.to_string();
    let spki_fingerprint = properties.get_property_val_str("fp")?.to_string();
    let protocol_version = properties
        .get_property_val_str("v")
        .and_then(|v| v.parse().ok())
        .unwrap_or(1);
    let pairing_open = properties
        .get_property_val_str("pair")
        .map(|p| p == "true")
        .unwrap_or(false);
    let instance_id = properties.get_property_val_str("id").map(|s| s.to_string());
    let device_type = properties
        .get_property_val_str("dt")
        .map(|s| s.to_string())
        .filter(|s| registry::DEVICE_TYPES.contains(&s.trim().to_ascii_lowercase().as_str()));

    let addresses: Vec<IpAddr> = info
        .get_addresses()
        .iter()
        .filter_map(|s| s.to_string().parse().ok())
        .collect();

    Some(DiscoveredPeer {
        instance_name: info.get_fullname().to_string(),
        device_name,
        spki_fingerprint,
        port: info.get_port(),
        addresses,
        protocol_version,
        pairing_open,
        instance_id,
        device_type,
    })
}

/// A cache of discovered peers that expires entries if they are not refreshed within a TTL.
#[derive(Debug, Clone)]
pub struct PeerCache {
    entries: HashMap<String, (DiscoveredPeer, std::time::Instant)>,
    ttl: Duration,
}

impl PeerCache {
    /// Creates a new PeerCache with the specified time-to-live.
    pub fn new(ttl: Duration) -> Self {
        Self {
            entries: HashMap::new(),
            ttl,
        }
    }

    /// Inserts or refreshes a peer entry, resetting its expiry timer.
    pub fn update(&mut self, peer: DiscoveredPeer) {
        self.entries.insert(
            peer.instance_name.clone(),
            (peer, std::time::Instant::now()),
        );
    }

    /// Removes a peer explicitly (e.g. upon receiving a goodbye packet / ServiceRemoved).
    pub fn remove(&mut self, instance_name: &str) -> Option<DiscoveredPeer> {
        self.entries.remove(instance_name).map(|(p, _)| p)
    }

    /// Purges entries that have not been refreshed within the TTL.
    /// Returns the list of expired peer instance names.
    pub fn purge_expired(&mut self) -> Vec<String> {
        let now = std::time::Instant::now();
        let ttl = self.ttl;
        let mut expired = Vec::new();
        self.entries.retain(|name, (_, last_seen)| {
            if now.duration_since(*last_seen) > ttl {
                expired.push(name.clone());
                false
            } else {
                true
            }
        });
        expired
    }

    /// Returns all active, unexpired peers.
    pub fn active_peers(&self) -> Vec<DiscoveredPeer> {
        let now = std::time::Instant::now();
        self.entries
            .values()
            .filter(|(_, last_seen)| now.duration_since(*last_seen) <= self.ttl)
            .map(|(p, _)| p.clone())
            .collect()
    }

    /// Returns the count of active cached peers.
    pub fn len(&self) -> usize {
        self.entries.len()
    }

    /// Returns true if no peers are cached.
    pub fn is_empty(&self) -> bool {
        self.entries.is_empty()
    }
}

#[cfg(test)]
mod advertisement_tests {
    use super::*;

    const FP: &str = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";

    #[test]
    fn instance_name_does_not_depend_on_display_name() {
        let before = stable_instance_name("Old Name", FP, None);
        let after = stable_instance_name("Totally New Name", FP, None);
        assert_eq!(
            before, after,
            "rename must not change the mDNS service instance"
        );
        assert!(!before.contains("Old"));
    }

    #[test]
    fn instance_name_differs_per_identity_even_with_same_display_name() {
        let other = "fedcba9876543210fedcba9876543210fedcba9876543210fedcba9876543210";
        assert_ne!(
            stable_instance_name("Pixel", FP, None),
            stable_instance_name("Pixel", other, None)
        );
    }

    #[test]
    fn rename_only_changes_txt_name_not_service_fullname() {
        let ip: IpAddr = "127.0.0.1".parse().unwrap();
        let a = build_service_info("Old", FP, ip, 4000, false, None, Some("phone")).unwrap();
        let b = build_service_info("New", FP, ip, 4001, false, None, Some("phone")).unwrap();
        assert_eq!(a.get_fullname(), b.get_fullname());
        assert_eq!(a.get_property_val_str("name"), Some("Old"));
        assert_eq!(b.get_property_val_str("name"), Some("New"));
        assert_eq!(b.get_property_val_str("fp"), Some(FP));
        assert_eq!(b.get_property_val_str("dt"), Some("phone"));
    }

    #[test]
    fn invalid_or_unknown_device_type_is_not_advertised() {
        let ip: IpAddr = "127.0.0.1".parse().unwrap();
        let s = build_service_info("X", FP, ip, 4000, false, None, Some("fridge")).unwrap();
        assert_eq!(s.get_property_val_str("dt"), None);
        let s = build_service_info("X", FP, ip, 4000, false, None, None).unwrap();
        assert_eq!(s.get_property_val_str("dt"), None);
    }

    #[test]
    fn test_browse_retry_policy_exponential_backoff_and_cap() {
        let policy = BrowseRetryPolicy::default();
        assert_eq!(policy.delay_for_attempt(0), None);
        assert_eq!(policy.delay_for_attempt(1), Some(Duration::from_secs(1)));
        assert_eq!(policy.delay_for_attempt(2), Some(Duration::from_secs(2)));
        assert_eq!(policy.delay_for_attempt(3), Some(Duration::from_secs(4)));
        assert_eq!(policy.delay_for_attempt(4), Some(Duration::from_secs(8)));
        assert_eq!(policy.delay_for_attempt(5), Some(Duration::from_secs(16)));
        assert_eq!(
            policy.delay_for_attempt(6),
            None,
            "Attempt 6 exceeds max_retries of 5"
        );
    }
}
