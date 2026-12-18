//! Discovery reconciliation: one logical device per cryptographic identity.
//!
//! mDNS delivers *service instances* (one per advertisement, carrying a display name and
//! one or more IP addresses). A physical device is not an instance: renaming, a listener
//! restart, a legacy instance name, or advertising on several interfaces all change the
//! instance set without changing the device. This registry therefore keys everything by
//! the device's persistent SPKI fingerprint and keeps *endpoints* (`ip:port`) as separate,
//! individually expiring facts underneath it.
//!
//! Identity, display name, endpoints and trust are kept apart:
//! - identity    = SPKI fingerprint (the registry key; never name, IP, or instance name)
//! - name        = latest advertised display name (just an attribute)
//! - endpoints   = reachable `ip:port` pairs, each with its own freshness and reachability
//! - trust       = NOT stored here (TrustStore owns it; discovery never edits trust)
//!
//! All time is passed in, so every rule here is deterministic and unit-testable.
//!
//! NOTE: Discovery data is unauthenticated. Nothing here grants trust; connecting still
//! verifies the pinned fingerprint via mutual TLS.

use super::DiscoveredPeer;
use std::collections::HashMap;
use std::net::{IpAddr, SocketAddr};
use std::time::{Duration, Instant};

/// Device types a peer may advertise. Anything else is treated as `unknown`.
pub const DEVICE_TYPES: [&str; 4] = ["phone", "tablet", "laptop", "desktop"];

/// Normalizes an advertised device type; never infers it from the display name.
pub fn normalize_device_type(raw: Option<&str>) -> String {
    match raw.map(|s| s.trim().to_ascii_lowercase()) {
        Some(t) if DEVICE_TYPES.contains(&t.as_str()) => t,
        _ => "unknown".to_string(),
    }
}

/// Freshness policy. Defaults suit Wi-Fi multicast latency without hiding live devices.
#[derive(Debug, Clone, Copy)]
pub struct RegistryPolicy {
    /// An endpoint not re-confirmed (mDNS re-resolve or TCP probe) within this window is
    /// removed. Probing refreshes it, so live devices never reach this.
    pub endpoint_ttl: Duration,
    /// An endpoint not confirmed for this long should be re-probed by the caller.
    pub probe_after: Duration,
    /// After an mDNS goodbye, the endpoint stays visible for this long so that a
    /// rename / listener restart (goodbye immediately followed by a new announcement)
    /// does not flicker the device out of the list.
    pub goodbye_grace: Duration,
}

impl Default for RegistryPolicy {
    fn default() -> Self {
        Self {
            endpoint_ttl: Duration::from_secs(25),
            probe_after: Duration::from_secs(4),
            goodbye_grace: Duration::from_secs(2),
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Reach {
    /// Advertised but not yet verified by a TCP probe.
    Unverified,
    /// A TCP connect to this endpoint succeeded.
    Reachable,
    /// A TCP connect failed (e.g. stale record, client isolation, other subnet).
    Unreachable,
}

#[derive(Debug, Clone)]
struct Endpoint {
    instance_name: String,
    last_seen: Instant,
    last_probed: Option<Instant>,
    gone_since: Option<Instant>,
    reach: Reach,
}

#[derive(Debug, Clone)]
struct DeviceRecord {
    device_name: String,
    device_type: String,
    pairing_open: bool,
    protocol_version: u32,
    endpoints: HashMap<SocketAddr, Endpoint>,
}

/// What the UI needs to know about one logical device (no trust information).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DeviceView {
    pub fingerprint: String,
    pub device_name: String,
    pub device_type: String,
    pub pairing_open: bool,
    pub protocol_version: u32,
    /// Usable endpoints, best first (reachable before unverified, newest first, IPv4 first).
    pub endpoints: Vec<SocketAddr>,
    /// Instance name of the best endpoint (diagnostics only; never an identifier).
    pub instance_name: String,
}

/// Only private / link-local / loopback / CGNAT addresses are accepted. Discovery packets
/// are unauthenticated, and we TCP-probe what they advertise, so public addresses must
/// never be dialled on the strength of a multicast packet.
pub fn is_lan_addr(ip: &IpAddr) -> bool {
    match ip {
        IpAddr::V4(v4) => {
            let o = v4.octets();
            v4.is_private()
                || v4.is_loopback()
                || v4.is_link_local()
                || (o[0] == 100 && (o[1] & 0xC0) == 64) // 100.64.0.0/10 (CGNAT, some tethering)
        }
        IpAddr::V6(v6) => {
            let seg = v6.segments();
            v6.is_loopback() || (seg[0] & 0xfe00) == 0xfc00 // ULA fc00::/7
        }
    }
}

/// Link-local IPv6 needs a scope id we do not have, so it cannot be dialled reliably.
fn is_dialable(ip: &IpAddr) -> bool {
    match ip {
        IpAddr::V6(v6) => (v6.segments()[0] & 0xffc0) != 0xfe80,
        IpAddr::V4(_) => true,
    }
}

/// Result of reconciling what was last told to the UI with the current registry state.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SnapshotDiff<T> {
    /// Devices that are new or whose visible attributes changed (upsert by key).
    pub upserts: Vec<T>,
    /// Keys (fingerprints) of devices that are no longer available.
    pub lost: Vec<String>,
}

/// Reconciles `emitted` (what the UI currently holds, keyed by fingerprint) with `current`.
/// Unchanged devices produce no event, so the UI never flickers or re-renders needlessly,
/// and a device that is still present is never removed-then-re-added.
pub fn diff_snapshots<T: Clone + PartialEq>(
    emitted: &mut HashMap<String, T>,
    current: Vec<(String, T)>,
) -> SnapshotDiff<T> {
    let mut upserts = Vec::new();
    let mut seen = std::collections::HashSet::new();
    for (key, value) in current {
        seen.insert(key.clone());
        if emitted.get(&key) != Some(&value) {
            emitted.insert(key, value.clone());
            upserts.push(value);
        }
    }
    let mut lost: Vec<String> = emitted
        .keys()
        .filter(|k| !seen.contains(*k))
        .cloned()
        .collect();
    lost.sort();
    for k in &lost {
        emitted.remove(k);
    }
    SnapshotDiff { upserts, lost }
}

#[derive(Debug, Clone)]
pub struct PeerRegistry {
    policy: RegistryPolicy,
    devices: HashMap<String, DeviceRecord>,
}

impl PeerRegistry {
    pub fn new(policy: RegistryPolicy) -> Self {
        Self {
            policy,
            devices: HashMap::new(),
        }
    }

    fn key(fp: &str) -> String {
        fp.trim().to_ascii_lowercase()
    }

    /// Merges one resolved mDNS instance into the logical device it belongs to.
    /// Renames, restarts, extra interfaces and legacy instance names all land on the
    /// same record because the key is the fingerprint, not the instance name.
    pub fn apply_resolved(&mut self, peer: &DiscoveredPeer, now: Instant) {
        let key = Self::key(&peer.spki_fingerprint);
        if key.is_empty() {
            return;
        }
        let record = self.devices.entry(key).or_insert_with(|| DeviceRecord {
            device_name: String::new(),
            device_type: "unknown".to_string(),
            pairing_open: false,
            protocol_version: peer.protocol_version,
            endpoints: HashMap::new(),
        });

        // The newest announcement wins for attributes (this is what makes a rename an
        // in-place update).
        record.device_name = peer.device_name.clone();
        record.device_type = normalize_device_type(peer.device_type.as_deref());
        record.pairing_open = peer.pairing_open;
        record.protocol_version = peer.protocol_version;

        for ip in peer
            .addresses
            .iter()
            .filter(|ip| is_lan_addr(ip) && is_dialable(ip))
        {
            let addr = SocketAddr::new(*ip, peer.port);
            record
                .endpoints
                .entry(addr)
                .and_modify(|e| {
                    e.instance_name = peer.instance_name.clone();
                    e.last_seen = now;
                    e.gone_since = None; // re-announced after a goodbye (rename/restart)
                                         // If this endpoint was marked Unreachable (e.g. phone screen was off / Doze mode),
                                         // but is now actively broadcasting mDNS announcements again past the probe window,
                                         // restore it to Unverified so it immediately reappears in the snapshot.
                    let probe_aged = e
                        .last_probed
                        .map(|lp| now.saturating_duration_since(lp) >= self.policy.probe_after)
                        .unwrap_or(true);
                    if e.reach == Reach::Unreachable && probe_aged {
                        e.reach = Reach::Unverified;
                        e.last_probed = None;
                    }
                })
                .or_insert(Endpoint {
                    instance_name: peer.instance_name.clone(),
                    last_seen: now,
                    last_probed: None,
                    gone_since: None,
                    reach: Reach::Unverified,
                });
        }
        // A new announcement on a new IP or port means the listener rebound or restarted:
        // every older endpoint of this same instance on a different IP or port is now dead.
        let current_port = peer.port;
        let inst = &peer.instance_name;
        let has_valid_new_addr = peer
            .addresses
            .iter()
            .any(|ip| is_lan_addr(ip) && is_dialable(ip));
        for (addr, ep) in record.endpoints.iter_mut() {
            let ip_removed = has_valid_new_addr && !peer.addresses.contains(&addr.ip());
            if &ep.instance_name == inst
                && (addr.port() != current_port || ip_removed)
                && ep.gone_since.is_none()
            {
                ep.gone_since = Some(now);
            }
        }
    }

    /// An mDNS goodbye / removal for a service instance. Endpoints are not dropped at once;
    /// they are reaped after `goodbye_grace` unless re-announced (rename / restart).
    pub fn mark_gone(&mut self, instance_fullname: &str, now: Instant) {
        for record in self.devices.values_mut() {
            for ep in record.endpoints.values_mut() {
                if ep.instance_name == instance_fullname && ep.gone_since.is_none() {
                    ep.gone_since = Some(now);
                }
            }
        }
    }

    /// Records the outcome of a TCP liveness probe for one endpoint.
    pub fn record_probe(&mut self, addr: SocketAddr, ok: bool, now: Instant) {
        for record in self.devices.values_mut() {
            if let Some(ep) = record.endpoints.get_mut(&addr) {
                ep.last_probed = Some(now);
                if ok {
                    ep.reach = Reach::Reachable;
                    ep.last_seen = now;
                } else {
                    ep.reach = Reach::Unreachable;
                }
            }
        }
    }

    /// Drops expired endpoints and devices that have no endpoints left.
    /// Never touches trust: a device vanishing here only means "not currently available".
    pub fn reap(&mut self, now: Instant) {
        let ttl = self.policy.endpoint_ttl;
        let grace = self.policy.goodbye_grace;
        for record in self.devices.values_mut() {
            record.endpoints.retain(|_, ep| {
                if let Some(g) = ep.gone_since {
                    if now.saturating_duration_since(g) > grace {
                        return false;
                    }
                }
                now.saturating_duration_since(ep.last_seen) <= ttl
            });
        }
        self.devices.retain(|_, r| !r.endpoints.is_empty());
    }

    /// Endpoints that should be TCP-probed now. `all` forces every endpoint (explicit
    /// refresh); otherwise only stale ones and unreachable ones (to allow recovery).
    pub fn probe_candidates(&self, now: Instant, all: bool) -> Vec<SocketAddr> {
        let mut out = Vec::new();
        for record in self.devices.values() {
            for (addr, ep) in &record.endpoints {
                if ep.gone_since.is_some() {
                    continue;
                }
                let needs_probe = match ep.reach {
                    Reach::Unreachable => ep
                        .last_probed
                        .map(|lp| {
                            ep.last_seen > lp
                                || now.saturating_duration_since(lp) >= self.policy.probe_after
                        })
                        .unwrap_or(true),
                    _ => now.saturating_duration_since(ep.last_seen) >= self.policy.probe_after,
                };
                if all || needs_probe {
                    out.push(*addr);
                }
            }
        }
        out.sort();
        out.dedup();
        out
    }

    /// The set of logical devices currently available (at least one usable endpoint).
    /// Deterministically ordered by fingerprint.
    pub fn snapshot(&self, now: Instant) -> Vec<DeviceView> {
        let grace = self.policy.goodbye_grace;
        let mut views = Vec::new();
        for (fp, record) in &self.devices {
            let mut usable: Vec<(&SocketAddr, &Endpoint)> = record
                .endpoints
                .iter()
                .filter(|(_, ep)| {
                    ep.reach != Reach::Unreachable
                        && ep
                            .gone_since
                            .map(|g| now.saturating_duration_since(g) <= grace)
                            .unwrap_or(true)
                })
                .collect();
            if usable.is_empty() {
                continue;
            }
            // The goodbye grace only exists to bridge a rename/restart. If anything
            // current is available, endpoints that said goodbye are no longer offered.
            if usable.iter().any(|(_, ep)| ep.gone_since.is_none()) {
                usable.retain(|(_, ep)| ep.gone_since.is_none());
            }
            usable.sort_by(|(a_addr, a), (b_addr, b)| {
                let rank = |e: &Endpoint| (e.gone_since.is_some(), e.reach != Reach::Reachable);
                rank(a)
                    .cmp(&rank(b))
                    .then(b.last_seen.cmp(&a.last_seen))
                    .then(a_addr.is_ipv6().cmp(&b_addr.is_ipv6()))
                    .then(a_addr.cmp(b_addr))
            });
            views.push(DeviceView {
                fingerprint: fp.clone(),
                device_name: record.device_name.clone(),
                device_type: record.device_type.clone(),
                pairing_open: record.pairing_open,
                protocol_version: record.protocol_version,
                endpoints: usable.iter().map(|(a, _)| **a).collect(),
                instance_name: usable[0].1.instance_name.clone(),
            });
        }
        views.sort_by(|a, b| a.fingerprint.cmp(&b.fingerprint));
        views
    }

    pub fn device_count(&self) -> usize {
        self.devices.len()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const FP_A: &str = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
    const FP_B: &str = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb";

    fn peer(fp: &str, name: &str, inst: &str, ips: &[&str], port: u16) -> DiscoveredPeer {
        DiscoveredPeer {
            instance_name: inst.to_string(),
            device_name: name.to_string(),
            spki_fingerprint: fp.to_string(),
            port,
            addresses: ips.iter().map(|s| s.parse().unwrap()).collect(),
            protocol_version: 1,
            pairing_open: false,
            instance_id: None,
            device_type: Some("phone".to_string()),
        }
    }

    fn reg() -> PeerRegistry {
        PeerRegistry::new(RegistryPolicy::default())
    }

    #[test]
    fn rename_updates_same_device_even_with_a_new_instance_name() {
        let t0 = Instant::now();
        let mut r = reg();
        r.apply_resolved(
            &peer(
                FP_A,
                "Old Name",
                "Old Name (aaaa)._beside._tcp.local.",
                &["192.168.1.5"],
                5000,
            ),
            t0,
        );
        // Legacy-style rename: brand-new instance name, same fingerprint, same listener.
        r.apply_resolved(
            &peer(
                FP_A,
                "New Name",
                "New Name (aaaa)._beside._tcp.local.",
                &["192.168.1.5"],
                5000,
            ),
            t0 + Duration::from_secs(1),
        );
        // The old instance's goodbye arrives late (or never).
        r.mark_gone(
            "Old Name (aaaa)._beside._tcp.local.",
            t0 + Duration::from_secs(1),
        );

        let snap = r.snapshot(t0 + Duration::from_secs(2));
        assert_eq!(
            snap.len(),
            1,
            "rename must not create a second logical device"
        );
        assert_eq!(snap[0].device_name, "New Name");
        assert_eq!(snap[0].fingerprint, FP_A);
    }

    #[test]
    fn two_different_devices_with_the_same_name_stay_separate() {
        let t0 = Instant::now();
        let mut r = reg();
        r.apply_resolved(
            &peer(
                FP_A,
                "Pixel",
                "x1._beside._tcp.local.",
                &["192.168.1.5"],
                5000,
            ),
            t0,
        );
        r.apply_resolved(
            &peer(
                FP_B,
                "Pixel",
                "x2._beside._tcp.local.",
                &["192.168.1.6"],
                5000,
            ),
            t0,
        );
        let snap = r.snapshot(t0);
        assert_eq!(snap.len(), 2);
        assert!(snap.iter().all(|d| d.device_name == "Pixel"));
    }

    #[test]
    fn one_device_on_two_interfaces_is_one_logical_device_with_two_endpoints() {
        let t0 = Instant::now();
        let mut r = reg();
        // Same instance, addresses on Wi-Fi and hotspot subnets.
        r.apply_resolved(
            &peer(
                FP_A,
                "Phone",
                "p._beside._tcp.local.",
                &["192.168.1.5", "192.168.43.1"],
                5000,
            ),
            t0,
        );
        // Same fingerprint announced again under another instance (conflict-renamed).
        r.apply_resolved(
            &peer(
                FP_A,
                "Phone",
                "p (2)._beside._tcp.local.",
                &["192.168.43.1"],
                5000,
            ),
            t0,
        );
        let snap = r.snapshot(t0);
        assert_eq!(snap.len(), 1);
        assert_eq!(snap[0].endpoints.len(), 2);
    }

    #[test]
    fn a_working_endpoint_survives_when_the_other_is_unreachable() {
        let t0 = Instant::now();
        let mut r = reg();
        r.apply_resolved(
            &peer(
                FP_A,
                "Phone",
                "p._beside._tcp.local.",
                &["192.168.1.5", "192.168.43.1"],
                5000,
            ),
            t0,
        );
        r.record_probe("192.168.1.5:5000".parse().unwrap(), false, t0);
        r.record_probe("192.168.43.1:5000".parse().unwrap(), true, t0);
        let snap = r.snapshot(t0);
        assert_eq!(snap.len(), 1);
        assert_eq!(
            snap[0].endpoints,
            vec!["192.168.43.1:5000".parse().unwrap()]
        );
        // A fresh mDNS announcement must not resurrect a probe-failed endpoint.
        r.apply_resolved(
            &peer(
                FP_A,
                "Phone",
                "p._beside._tcp.local.",
                &["192.168.1.5", "192.168.43.1"],
                5000,
            ),
            t0 + Duration::from_secs(1),
        );
        assert_eq!(
            r.snapshot(t0 + Duration::from_secs(1))[0].endpoints.len(),
            1
        );
        // Only a successful probe brings it back.
        r.record_probe(
            "192.168.1.5:5000".parse().unwrap(),
            true,
            t0 + Duration::from_secs(2),
        );
        assert_eq!(
            r.snapshot(t0 + Duration::from_secs(2))[0].endpoints.len(),
            2
        );
    }

    #[test]
    fn device_with_only_unreachable_endpoints_is_not_available() {
        let t0 = Instant::now();
        let mut r = reg();
        r.apply_resolved(
            &peer(
                FP_A,
                "Phone",
                "p._beside._tcp.local.",
                &["192.168.43.1"],
                5000,
            ),
            t0,
        );
        r.record_probe("192.168.43.1:5000".parse().unwrap(), false, t0);
        assert!(r.snapshot(t0).is_empty());
    }

    #[test]
    fn stale_entries_expire_but_confirmed_ones_do_not() {
        let t0 = Instant::now();
        let mut r = reg();
        r.apply_resolved(
            &peer(
                FP_A,
                "Gone",
                "a._beside._tcp.local.",
                &["192.168.1.5"],
                5000,
            ),
            t0,
        );
        r.apply_resolved(
            &peer(
                FP_B,
                "Alive",
                "b._beside._tcp.local.",
                &["192.168.1.6"],
                5000,
            ),
            t0,
        );

        // Past the probe window both are probe candidates.
        let t1 = t0 + Duration::from_secs(15);
        assert_eq!(r.probe_candidates(t1, false).len(), 2);
        // Only B answers.
        r.record_probe("192.168.1.6:5000".parse().unwrap(), true, t1);
        r.record_probe("192.168.1.5:5000".parse().unwrap(), false, t1);

        let t2 = t0 + Duration::from_secs(35); // beyond endpoint_ttl (25s) for A, within ttl for B (confirmed at t1)
        r.reap(t2);
        // B was confirmed at t1 (within ttl of t2), A was not.
        let snap = r.snapshot(t2);
        assert_eq!(snap.len(), 1);
        assert_eq!(snap[0].fingerprint, FP_B);
        assert_eq!(r.device_count(), 1);
    }

    #[test]
    fn goodbye_followed_by_reannounce_does_not_flicker() {
        let t0 = Instant::now();
        let mut r = reg();
        r.apply_resolved(
            &peer(
                FP_A,
                "Phone",
                "p._beside._tcp.local.",
                &["192.168.1.5"],
                5000,
            ),
            t0,
        );
        // Rename restarts the listener: goodbye now, new announcement (new port) ~1s later.
        let t1 = t0 + Duration::from_secs(10);
        r.mark_gone("p._beside._tcp.local.", t1);
        assert_eq!(
            r.snapshot(t1 + Duration::from_millis(500)).len(),
            1,
            "within grace: still visible"
        );
        r.apply_resolved(
            &peer(
                FP_A,
                "Phone 2",
                "p._beside._tcp.local.",
                &["192.168.1.5"],
                5001,
            ),
            t1 + Duration::from_secs(1),
        );
        r.reap(t1 + Duration::from_secs(2));
        let snap = r.snapshot(t1 + Duration::from_secs(2));
        assert_eq!(snap.len(), 1);
        assert_eq!(snap[0].device_name, "Phone 2");
        assert_eq!(snap[0].endpoints, vec!["192.168.1.5:5001".parse().unwrap()]);
    }

    #[test]
    fn goodbye_without_reannounce_removes_device_after_grace() {
        let t0 = Instant::now();
        let mut r = reg();
        r.apply_resolved(
            &peer(
                FP_A,
                "Phone",
                "p._beside._tcp.local.",
                &["192.168.1.5"],
                5000,
            ),
            t0,
        );
        r.mark_gone("p._beside._tcp.local.", t0);
        assert!(r.snapshot(t0 + Duration::from_secs(10)).is_empty());
        r.reap(t0 + Duration::from_secs(10));
        assert_eq!(r.device_count(), 0);
    }

    #[test]
    fn public_and_link_local_v6_addresses_are_never_endpoints() {
        let t0 = Instant::now();
        let mut r = reg();
        r.apply_resolved(
            &peer(
                FP_A,
                "Odd",
                "o._beside._tcp.local.",
                &["8.8.8.8", "fe80::1", "10.0.0.7"],
                5000,
            ),
            t0,
        );
        let snap = r.snapshot(t0);
        assert_eq!(snap[0].endpoints, vec!["10.0.0.7:5000".parse().unwrap()]);
    }

    #[test]
    fn unknown_or_missing_device_type_is_unknown_not_guessed_from_name() {
        let t0 = Instant::now();
        let mut r = reg();
        let mut p = peer(
            FP_A,
            "Galaxy Tab S9",
            "t._beside._tcp.local.",
            &["10.0.0.7"],
            5000,
        );
        p.device_type = None;
        r.apply_resolved(&p, t0);
        assert_eq!(r.snapshot(t0)[0].device_type, "unknown");
        p.device_type = Some("toaster".into());
        r.apply_resolved(&p, t0);
        assert_eq!(r.snapshot(t0)[0].device_type, "unknown");
    }

    #[test]
    fn temporarily_missing_device_keeps_identity_when_it_returns() {
        let t0 = Instant::now();
        let mut r = reg();
        r.apply_resolved(
            &peer(
                FP_A,
                "Phone",
                "p._beside._tcp.local.",
                &["192.168.1.5"],
                5000,
            ),
            t0,
        );
        r.mark_gone("p._beside._tcp.local.", t0);
        r.reap(t0 + Duration::from_secs(10));
        assert!(r.snapshot(t0 + Duration::from_secs(10)).is_empty());
        // Returns later on a different network / IP.
        r.apply_resolved(
            &peer(
                FP_A,
                "Phone",
                "p._beside._tcp.local.",
                &["192.168.43.9"],
                6000,
            ),
            t0 + Duration::from_secs(20),
        );
        let snap = r.snapshot(t0 + Duration::from_secs(20));
        assert_eq!(snap.len(), 1);
        assert_eq!(snap[0].fingerprint, FP_A);
    }

    #[test]
    fn diff_emits_only_changes_and_never_flickers_present_devices() {
        let mut emitted: HashMap<String, String> = HashMap::new();
        let d = diff_snapshots(
            &mut emitted,
            vec![("a".into(), "A1".into()), ("b".into(), "B1".into())],
        );
        assert_eq!(d.upserts.len(), 2);
        assert!(d.lost.is_empty());

        // Identical snapshot: nothing to tell the UI.
        let d = diff_snapshots(
            &mut emitted,
            vec![("a".into(), "A1".into()), ("b".into(), "B1".into())],
        );
        assert!(d.upserts.is_empty() && d.lost.is_empty());

        // Rename of "a" is an upsert of the SAME key (no lost+found pair); "b" disappears.
        let d = diff_snapshots(&mut emitted, vec![("a".into(), "A2".into())]);
        assert_eq!(d.upserts, vec!["A2".to_string()]);
        assert_eq!(d.lost, vec!["b".to_string()]);
        assert_eq!(emitted.len(), 1);
    }

    #[test]
    fn fingerprint_key_is_case_insensitive() {
        let t0 = Instant::now();
        let mut r = reg();
        r.apply_resolved(
            &peer(
                FP_A,
                "Phone",
                "p._beside._tcp.local.",
                &["192.168.1.5"],
                5000,
            ),
            t0,
        );
        r.apply_resolved(
            &peer(
                &FP_A.to_uppercase(),
                "Phone",
                "p._beside._tcp.local.",
                &["192.168.1.5"],
                5000,
            ),
            t0,
        );
        assert_eq!(r.snapshot(t0).len(), 1);
    }

    #[test]
    fn test_probe_candidates_after_8_seconds_and_unreachable_throttling() {
        let t0 = Instant::now();
        let mut r = reg();
        r.apply_resolved(
            &peer(
                FP_A,
                "Phone",
                "p._beside._tcp.local.",
                &["192.168.1.5"],
                5000,
            ),
            t0,
        );

        // At 2 seconds: not yet stale (policy is 4s)
        assert!(r
            .probe_candidates(t0 + Duration::from_secs(2), false)
            .is_empty());

        // At 4 seconds: should probe candidate
        let t8 = t0 + Duration::from_secs(4);
        assert_eq!(r.probe_candidates(t8, false).len(), 1);

        // Probe fails -> endpoint is unreachable -> immediately disappears from snapshot
        r.record_probe("192.168.1.5:5000".parse().unwrap(), false, t8);
        assert!(r.snapshot(t8).is_empty());

        // At 10 seconds (2s later): unreachable endpoint should NOT be spammed yet
        assert!(r
            .probe_candidates(t8 + Duration::from_secs(2), false)
            .is_empty());

        // At 16 seconds (8s after last probe): retry probing unreachable endpoint
        let t16 = t8 + Duration::from_secs(8);
        assert_eq!(r.probe_candidates(t16, false).len(), 1);
    }

    #[test]
    fn test_screen_off_device_reappears_on_reannouncement_after_probe_window() {
        let t0 = Instant::now();
        let mut r = reg();
        r.apply_resolved(
            &peer(
                FP_A,
                "Phone",
                "p._beside._tcp.local.",
                &["192.168.1.5"],
                5000,
            ),
            t0,
        );

        // Probe fails at t8 (screen off, radio suspended)
        let t8 = t0 + Duration::from_secs(8);
        r.record_probe("192.168.1.5:5000".parse().unwrap(), false, t8);
        assert!(
            r.snapshot(t8).is_empty(),
            "Unreachable device is omitted from snapshot"
        );

        // Phone wakes up at t20 (12s later > 8s probe window) and broadcasts mDNS announcement
        let t20 = t8 + Duration::from_secs(12);
        r.apply_resolved(
            &peer(
                FP_A,
                "Phone",
                "p._beside._tcp.local.",
                &["192.168.1.5"],
                5000,
            ),
            t20,
        );

        // Must reappear immediately in snapshot without waiting for a TCP probe
        let snap = r.snapshot(t20);
        assert_eq!(
            snap.len(),
            1,
            "Awoken device must reappear on fresh mDNS announcement"
        );
        assert_eq!(snap[0].fingerprint, FP_A);
    }

    #[test]
    fn test_mixed_version_compatibility_legacy_instance_and_missing_dt() {
        let t0 = Instant::now();
        let mut r = reg();

        // 1. Old build peer: legacy instance name format "Office PC (abcd)" and NO dt TXT record
        let mut legacy_peer = peer(
            FP_A,
            "Office PC",
            "Office PC (abcd)._beside._tcp.local.",
            &["192.168.1.20"],
            51234,
        );
        legacy_peer.device_type = None;
        r.apply_resolved(&legacy_peer, t0);

        let snap1 = r.snapshot(t0);
        assert_eq!(snap1.len(), 1);
        assert_eq!(snap1[0].fingerprint, FP_A);
        assert_eq!(
            snap1[0].device_type, "unknown",
            "Missing dt TXT normalizes cleanly to unknown"
        );

        // 2. Upgraded build peer on the same device announces under new format "beside-<16fp>" with dt: "desktop"
        let mut upgraded_peer = peer(
            FP_A,
            "Office PC",
            "beside-0123456789abcdef._beside._tcp.local.",
            &["192.168.1.20"],
            51234,
        );
        upgraded_peer.device_type = Some("desktop".into());
        r.apply_resolved(&upgraded_peer, t0 + Duration::from_secs(2));

        let snap2 = r.snapshot(t0 + Duration::from_secs(2));
        assert_eq!(
            snap2.len(),
            1,
            "Must reconcile into the SAME logical device by fingerprint"
        );
        assert_eq!(snap2.len(), 1);
        assert_eq!(snap2[0].fingerprint, FP_A);
        assert_eq!(snap2[0].device_type, "desktop");
    }

    #[test]
    fn test_reconnect_with_different_ip_on_same_port_immediately_switches_endpoint() {
        let t0 = Instant::now();
        let mut r = reg();

        // 1. Device initially discovered at 192.168.1.20:61734 and confirmed reachable
        r.apply_resolved(
            &peer(
                FP_A,
                "Pixel Phone",
                "beside-aaaa._beside._tcp.local.",
                &["192.168.1.20"],
                61734,
            ),
            t0,
        );
        r.record_probe("192.168.1.20:61734".parse().unwrap(), true, t0);
        assert_eq!(
            r.snapshot(t0)[0].endpoints,
            vec!["192.168.1.20:61734".parse().unwrap()]
        );

        // 2. Device disconnects and reconnects with a new DHCP IP (192.168.1.77) on the same port 61734
        let t1 = t0 + Duration::from_secs(3);
        r.apply_resolved(
            &peer(
                FP_A,
                "Pixel Phone",
                "beside-aaaa._beside._tcp.local.",
                &["192.168.1.77"],
                61734,
            ),
            t1,
        );

        // Must immediately offer the new IP 192.168.1.77:61734 and drop the old IP 192.168.1.20:61734
        let snap = r.snapshot(t1);
        assert_eq!(snap.len(), 1);
        assert_eq!(
            snap[0].endpoints,
            vec!["192.168.1.77:61734".parse().unwrap()]
        );
    }

    #[test]
    fn test_unreachable_device_reannouncing_within_probe_window_is_immediate_probe_candidate() {
        let t0 = Instant::now();
        let mut r = reg();
        let p = peer(
            FP_A,
            "Pixel Phone",
            "beside-aaaa._beside._tcp.local.",
            &["192.168.1.20"],
            61734,
        );
        r.apply_resolved(&p, t0);

        // Probe fails at t + 8s -> device becomes Unreachable and disappears
        let t_fail = t0 + Duration::from_secs(8);
        r.record_probe("192.168.1.20:61734".parse().unwrap(), false, t_fail);
        assert!(r.snapshot(t_fail).is_empty());

        // 2s later (within the 8s probe_after window), the device reconnects to Wi-Fi with the same IP
        // and broadcasts an mDNS announcement.
        let t_reannounce = t_fail + Duration::from_secs(2);
        r.apply_resolved(&p, t_reannounce);

        // Because last_seen > last_probed, it must immediately be a probe candidate without waiting 8s!
        let candidates = r.probe_candidates(t_reannounce, false);
        assert_eq!(candidates, vec!["192.168.1.20:61734".parse().unwrap()]);

        // And once the immediate TCP probe succeeds, the device is back in the snapshot.
        r.record_probe("192.168.1.20:61734".parse().unwrap(), true, t_reannounce);
        assert_eq!(r.snapshot(t_reannounce).len(), 1);
    }
}
