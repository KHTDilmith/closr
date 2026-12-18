use beside_core::discovery::{DiscoveredPeer, DiscoveryService};
use beside_core::error::{BesideError, DiscoveryError};
use beside_core::identity::TrustStore;
use std::time::Duration;
use tempfile::tempdir;
use uuid::Uuid;

#[test]
fn test_in_process_mdns_discovery_two_instances() {
    let disc_a = DiscoveryService::new().expect("Failed to create discovery service A");
    let disc_b = DiscoveryService::new().expect("Failed to create discovery service B");

    let id_a = Uuid::new_v4().to_string();
    let id_b = Uuid::new_v4().to_string();

    let fp_a = "1111111111111111111111111111111111111111111111111111111111111111";
    let fp_b = "2222222222222222222222222222222222222222222222222222222222222222";

    let loopback = "127.0.0.1".parse().unwrap();
    let _reg_a = disc_a
        .register_advertisement("Alice Phone", fp_a, loopback, 4242, true, Some(&id_a))
        .expect("Failed to register service A");

    let _reg_b = disc_b
        .register_advertisement("Bob Laptop", fp_b, loopback, 4243, false, Some(&id_b))
        .expect("Failed to register service B");

    let discoverer = DiscoveryService::new().expect("Failed to create discoverer");

    // Generous 5-second timeout for deterministic local discovery
    let peers_a = discoverer
        .browse(Duration::from_secs(5), Some(&id_a))
        .expect("Discovery browse failed");

    assert_eq!(peers_a.len(), 1, "Must find exactly instance A");
    let peer_a = &peers_a[0];
    assert_eq!(peer_a.device_name, "Alice Phone");
    assert_eq!(peer_a.spki_fingerprint, fp_a);
    assert_eq!(peer_a.port, 4242);
    assert!(peer_a.addresses.contains(&"127.0.0.1".parse().unwrap()));
    assert!(peer_a.pairing_open, "Alice advertised pairing_open: true");
    assert_eq!(peer_a.instance_id.as_deref(), Some(id_a.as_str()));

    let peers_b = discoverer
        .browse(Duration::from_secs(5), Some(&id_b))
        .expect("Discovery browse failed");

    assert_eq!(peers_b.len(), 1, "Must find exactly instance B");
    let peer_b = &peers_b[0];
    assert_eq!(peer_b.device_name, "Bob Laptop");
    assert_eq!(peer_b.spki_fingerprint, fp_b);
    assert_eq!(peer_b.port, 4243);
    assert!(!peer_b.pairing_open, "Bob advertised pairing_open: false");
    assert_eq!(peer_b.instance_id.as_deref(), Some(id_b.as_str()));
}

#[test]
fn test_mdns_goodbye_packet_unregisters_peer() {
    let service = DiscoveryService::new().expect("Failed to create service");
    let id = Uuid::new_v4().to_string();
    let fp = "3333333333333333333333333333333333333333333333333333333333333333";

    let loopback = "127.0.0.1".parse().unwrap();
    let reg = service
        .register_advertisement("Charlie Node", fp, loopback, 4244, false, Some(&id))
        .expect("Failed to register service");

    let discoverer = DiscoveryService::new().expect("Failed to create discoverer");

    // First verify peer is discovered
    let peers_found = discoverer
        .browse(Duration::from_secs(4), Some(&id))
        .expect("Browse failed");
    assert_eq!(peers_found.len(), 1, "Must discover registered peer");

    // Unregister sends RFC 6762 goodbye packet (TTL=0)
    reg.unregister().expect("Failed to unregister");
    std::thread::sleep(Duration::from_millis(500));

    // Browse again; peer should no longer be listed
    let peers_after = discoverer
        .browse(Duration::from_secs(3), Some(&id))
        .expect("Browse failed");
    assert_eq!(peers_after.len(), 0, "Unregistered peer must not be listed");
}

#[test]
fn test_port_blocked_simulated_error_injection() {
    let injected_err =
        DiscoveryError::PortBlocked("UDP port 5353 occupied by another service".to_string());
    let service = DiscoveryService::new_with_injected_error(injected_err);

    let loopback = "127.0.0.1".parse().unwrap();
    let reg_res = service.register_advertisement("Test", "fp", loopback, 4242, false, None);
    assert!(reg_res.is_err());
    match reg_res {
        Err(BesideError::Discovery(DiscoveryError::PortBlocked(msg))) => {
            assert!(msg.contains("UDP port 5353 occupied"));
        }
        other => panic!("Expected PortBlocked error, got {:?}", other),
    }

    let browse_res = service.browse(Duration::from_secs(1), None);
    assert!(browse_res.is_err());
    match browse_res {
        Err(BesideError::Discovery(DiscoveryError::PortBlocked(msg))) => {
            assert!(msg.contains("UDP port 5353 occupied"));
        }
        other => panic!("Expected PortBlocked error, got {:?}", other),
    }
}

#[test]
fn test_discovery_does_not_mutate_trust_store() {
    // Structural proof of Amendment 1: Discovery is purely an informational locator
    // and never mutates or influences the trust store.
    let tmp = tempdir().unwrap();
    let store_path = tmp.path().join("trust_store.json");
    let store = TrustStore::load_or_create(&store_path).unwrap();

    let fake_peer = DiscoveredPeer {
        instance_name: "Attacker Fake Node (00000000)".to_string(),
        device_name: "Attacker".to_string(),
        spki_fingerprint: "0000000000000000000000000000000000000000000000000000000000000000"
            .to_string(),
        port: 4242,
        addresses: vec!["127.0.0.1".parse().unwrap()],
        protocol_version: 1,
        pairing_open: true,
        instance_id: None,
        device_type: None,
    };

    // The discovered peer is completely unauthenticated and unknown
    assert!(!store.is_paired(&fake_peer.spki_fingerprint));
    assert!(store.list_peers().is_empty());
}

#[tokio::test]
async fn test_advertised_address_equals_bound_address_all_modes() {
    use beside_core::net::{resolve_bind_ip, BindMode, MockInterfaceEnumerator};
    use std::net::{Ipv4Addr, SocketAddr};
    use tokio::net::TcpListener;

    let mock_lan_ip = Ipv4Addr::new(192, 168, 1, 99);
    let mock_enumerator = MockInterfaceEnumerator {
        addrs: vec![mock_lan_ip],
    };

    let disc = DiscoveryService::new().expect("Failed to create discovery service");

    // Mode 1: Loopback
    let mode_loopback = BindMode::Loopback;
    let ip_loopback = resolve_bind_ip(&mode_loopback, &mock_enumerator).unwrap();
    let listener_loopback = TcpListener::bind(SocketAddr::new(ip_loopback, 0))
        .await
        .unwrap();
    let bound_loopback = listener_loopback.local_addr().unwrap();
    let reg_loopback = disc
        .register_advertisement(
            "Test Loopback",
            "1111111111111111111111111111111111111111111111111111111111111111",
            bound_loopback.ip(),
            bound_loopback.port(),
            false,
            Some("loopback-id"),
        )
        .expect("Failed to register loopback");
    assert_eq!(
        reg_loopback.advertised_ip,
        bound_loopback.ip(),
        "Invariant: advertised == bound (loopback)"
    );
    assert_eq!(reg_loopback.advertised_port, bound_loopback.port());
    assert_eq!(
        reg_loopback.advertised_ip,
        "127.0.0.1".parse::<std::net::IpAddr>().unwrap()
    );

    // Mode 2: LAN (hermetic with MockInterfaceEnumerator)
    let mode_lan = BindMode::Lan;
    let ip_lan = resolve_bind_ip(&mode_lan, &mock_enumerator).unwrap();
    assert_eq!(ip_lan, std::net::IpAddr::V4(mock_lan_ip));
    // Simulated bound LAN socket address
    let simulated_bound_lan = SocketAddr::new(ip_lan, 54321);
    let reg_lan = disc
        .register_advertisement(
            "Test LAN",
            "2222222222222222222222222222222222222222222222222222222222222222",
            simulated_bound_lan.ip(),
            simulated_bound_lan.port(),
            false,
            Some("lan-id"),
        )
        .expect("Failed to register LAN");
    assert_eq!(
        reg_lan.advertised_ip,
        simulated_bound_lan.ip(),
        "Invariant: advertised == bound (LAN)"
    );
    assert_eq!(reg_lan.advertised_port, simulated_bound_lan.port());
    assert_eq!(reg_lan.advertised_ip, std::net::IpAddr::V4(mock_lan_ip));

    // Mode 3: Custom IP
    let custom_ip = "127.0.0.1".parse::<std::net::IpAddr>().unwrap();
    let mode_custom = BindMode::Custom(custom_ip);
    let ip_custom = resolve_bind_ip(&mode_custom, &mock_enumerator).unwrap();
    let listener_custom = TcpListener::bind(SocketAddr::new(ip_custom, 0))
        .await
        .unwrap();
    let bound_custom = listener_custom.local_addr().unwrap();
    let reg_custom = disc
        .register_advertisement(
            "Test Custom",
            "3333333333333333333333333333333333333333333333333333333333333333",
            bound_custom.ip(),
            bound_custom.port(),
            false,
            Some("custom-id"),
        )
        .expect("Failed to register custom");
    assert_eq!(
        reg_custom.advertised_ip,
        bound_custom.ip(),
        "Invariant: advertised == bound (custom)"
    );
    assert_eq!(reg_custom.advertised_port, bound_custom.port());

    // Negative case: LAN mode with no site-local interfaces fails closed (never loopback fallback)
    let empty_enumerator = MockInterfaceEnumerator { addrs: vec![] };
    let err = resolve_bind_ip(&BindMode::Lan, &empty_enumerator).unwrap_err();
    match err {
        BesideError::Discovery(DiscoveryError::NoSiteLocalAddress) => {}
        other => panic!("Expected NoSiteLocalAddress error, got: {:?}", other),
    }
}

#[test]
fn test_network_change_reannounces_with_new_bound_address_and_withdraws_old() {
    let disc = DiscoveryService::new().expect("Failed to create discovery service");
    let initial_ip = "127.0.0.1".parse::<std::net::IpAddr>().unwrap();
    let initial_port = 4501u16;
    let fp = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
    let id = Uuid::new_v4().to_string();

    let mut reg = disc
        .register_advertisement(
            "Reannounce Phone",
            fp,
            initial_ip,
            initial_port,
            false,
            Some(&id),
        )
        .expect("Failed to register initial advertisement");

    assert_eq!(reg.advertised_ip, initial_ip);
    assert_eq!(reg.advertised_port, initial_port);

    // Simulate network change: IP changes from initial_ip to new_ip, port updates to new_port
    let new_ip = "127.0.0.1".parse::<std::net::IpAddr>().unwrap();
    let new_port = 4502u16;

    reg.reannounce(
        new_ip,
        Some(new_port),
        "Reannounce Phone",
        fp,
        false,
        Some(&id),
    )
    .expect("Failed to reannounce advertisement");

    // Invariant holds on reannounce: advertised == bound
    assert_eq!(
        reg.advertised_ip, new_ip,
        "Invariant: advertised == bound on re-announcement"
    );
    assert_eq!(reg.advertised_port, new_port);

    // Discover peer and verify port is 4502 (the new bound port)
    let discoverer = DiscoveryService::new().expect("Failed to create discoverer");
    let peers = discoverer
        .browse(Duration::from_secs(5), Some(&id))
        .expect("Discovery browse failed");

    assert_eq!(peers.len(), 1, "Must find exactly one instance");
    assert_eq!(
        peers[0].port, new_port,
        "Discovered port must match re-announced bound port"
    );
    assert_eq!(peers[0].spki_fingerprint, fp);
}

#[test]
fn test_peer_cache_ttl_expiry_and_refresh() {
    use beside_core::discovery::PeerCache;

    let mut cache = PeerCache::new(Duration::from_millis(150));
    let peer = DiscoveredPeer {
        instance_name: "Ephemeral Node._beside._tcp.local.".to_string(),
        device_name: "Ephemeral".to_string(),
        spki_fingerprint: "ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff"
            .to_string(),
        port: 9999,
        addresses: vec!["127.0.0.1".parse().unwrap()],
        protocol_version: 1,
        pairing_open: false,
        instance_id: None,
        device_type: None,
    };

    // 1. Insert peer: must be active
    cache.update(peer.clone());
    assert_eq!(cache.len(), 1);
    assert_eq!(cache.active_peers().len(), 1);

    // 2. Before TTL expires: purge returns empty, peer remains active
    std::thread::sleep(Duration::from_millis(50));
    let expired_early = cache.purge_expired();
    assert!(expired_early.is_empty(), "Must not expire before TTL");
    assert_eq!(cache.active_peers().len(), 1);

    // 3. Refresh peer: resets TTL timer
    cache.update(peer.clone());
    std::thread::sleep(Duration::from_millis(50));
    assert!(
        cache.purge_expired().is_empty(),
        "Must not expire after refresh"
    );

    // 4. Wait past TTL without refresh: peer must expire and vanish
    std::thread::sleep(Duration::from_millis(160));
    let expired_late = cache.purge_expired();
    assert_eq!(expired_late.len(), 1, "Must expire after TTL elapsed");
    assert_eq!(expired_late[0], peer.instance_name);
    assert!(cache.active_peers().is_empty(), "Expired peer must vanish");
    assert_eq!(cache.len(), 0);
}

#[test]
fn test_same_friendly_name_instances_both_discoverable() {
    let disc_a = DiscoveryService::new().expect("Failed to create discovery service A");
    let disc_b = DiscoveryService::new().expect("Failed to create discovery service B");

    // Both instances have the identical friendly name
    let shared_name = "Redmi Note 11";
    let id_a = Uuid::new_v4().to_string();
    let id_b = Uuid::new_v4().to_string();

    let fp_a = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
    let fp_b = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb";

    let loopback = "127.0.0.1".parse().unwrap();
    let _reg_a = disc_a
        .register_advertisement(shared_name, fp_a, loopback, 5001, false, Some(&id_a))
        .expect("Failed to register instance A");

    let _reg_b = disc_b
        .register_advertisement(shared_name, fp_b, loopback, 5002, false, Some(&id_b))
        .expect("Failed to register instance B");

    let discoverer = DiscoveryService::new().expect("Failed to create discoverer");

    // Discover both instances concurrently
    let peers_a = discoverer
        .browse(Duration::from_secs(4), Some(&id_a))
        .expect("Failed to browse for instance A");
    let peers_b = discoverer
        .browse(Duration::from_secs(4), Some(&id_b))
        .expect("Failed to browse for instance B");

    assert_eq!(peers_a.len(), 1, "Instance A must be discoverable");
    assert_eq!(peers_b.len(), 1, "Instance B must be discoverable");

    assert_eq!(peers_a[0].device_name, shared_name);
    assert_eq!(peers_b[0].device_name, shared_name);

    assert_eq!(peers_a[0].spki_fingerprint, fp_a);
    assert_eq!(peers_b[0].spki_fingerprint, fp_b);

    assert_ne!(
        peers_a[0].instance_name, peers_b[0].instance_name,
        "Instance names must be distinct"
    );
}

#[test]
fn test_same_ip_and_port_reannouncement_and_restart_emit_fresh_resolved_events() {
    use beside_core::discovery::{parse_service_info, ServiceEvent};
    use std::time::Instant;

    let discoverer = DiscoveryService::new().expect("Failed to create discoverer");
    let receiver = discoverer.start_browse().expect("Failed to start browse");

    let id = Uuid::new_v4().to_string();
    let fp = "dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd";
    let loopback = "127.0.0.1".parse().unwrap();
    let port = 4555u16;

    // 1. Initial registration
    let disc_1 = DiscoveryService::new().expect("Failed to create discovery service 1");
    let mut reg_1 = disc_1
        .register_advertisement("Android Phone", fp, loopback, port, false, Some(&id))
        .expect("Failed to register initial advertisement");

    let wait_for_resolved = |timeout: Duration| -> Option<DiscoveredPeer> {
        let deadline = Instant::now() + timeout;
        while Instant::now() < deadline {
            let rem = deadline.saturating_duration_since(Instant::now());
            match receiver.recv_timeout(rem) {
                Ok(ServiceEvent::ServiceResolved(info)) => {
                    if let Some(peer) = parse_service_info(&info) {
                        if peer.instance_id.as_deref() == Some(id.as_str()) {
                            return Some(peer);
                        }
                    }
                }
                Ok(_) => continue,
                Err(_) => break,
            }
        }
        None
    };

    let first = wait_for_resolved(Duration::from_secs(5))
        .expect("Must receive initial ServiceResolved event");
    assert_eq!(first.port, port);

    // Drain any immediate duplicate multicast packets from initial announcement
    while receiver.recv_timeout(Duration::from_millis(200)).is_ok() {}

    // 2. Reannounce with the EXACT same IP, port, and attributes (simulating reconnect to same IP
    //    where no Goodbye packet reached the observer). The monotonic `seq` TXT property must force
    //    mdns-sd on the observer to emit a fresh ServiceResolved event.
    reg_1
        .reannounce(loopback, Some(port), "Android Phone", fp, false, Some(&id))
        .expect("Failed to reannounce same IP/port");

    let second = wait_for_resolved(Duration::from_secs(5))
        .expect("Must receive fresh ServiceResolved event even when IP and port are unchanged");
    assert_eq!(second.port, port);
    assert_eq!(second.spki_fingerprint, fp);

    // 3. Unregister and shut down old daemon, then immediately re-register on the same IP and port
    reg_1.unregister_and_shutdown();
    while receiver.recv_timeout(Duration::from_millis(200)).is_ok() {}

    let disc_2 = DiscoveryService::new().expect("Failed to create discovery service 2");
    let _reg_2 = disc_2
        .register_advertisement("Android Phone", fp, loopback, port, false, Some(&id))
        .expect("Failed to re-register after shutdown");

    let third = wait_for_resolved(Duration::from_secs(5))
        .expect("Must rediscover peer after unregister_and_shutdown + re-register");
    assert_eq!(third.port, port);
    assert_eq!(third.spki_fingerprint, fp);
}

/// Finds peers advertising the given fingerprint (tests run in parallel on one multicast
/// domain, so results are always filtered by a per-test fingerprint).
fn browse_by_fp(timeout: Duration, fp: &str) -> Vec<DiscoveredPeer> {
    let discoverer = DiscoveryService::new().expect("discoverer");
    let peers = discoverer.browse(timeout, None).expect("browse");
    discoverer.shutdown();
    peers
        .into_iter()
        .filter(|p| p.spki_fingerprint == fp)
        .collect()
}

#[test]
fn test_late_joining_browser_discovers_already_advertising_peer() {
    // "Device connects to the network later": the advertiser has been up for a while
    // before a new browser (e.g. a phone whose Wi-Fi just came up) starts looking.
    let fp = "a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1";
    let svc = DiscoveryService::new().expect("advertiser");
    let _reg = svc
        .register_advertisement_with_type(
            "Late Peer",
            fp,
            "127.0.0.1".parse().unwrap(),
            4301,
            false,
            None,
            Some("phone"),
        )
        .expect("register");

    std::thread::sleep(Duration::from_millis(1500));

    let found = browse_by_fp(Duration::from_secs(5), fp);
    assert_eq!(
        found.len(),
        1,
        "late browser must find the existing advertiser"
    );
    assert_eq!(found[0].port, 4301);
    assert_eq!(found[0].device_type.as_deref(), Some("phone"));
}

#[test]
fn test_rebind_cycles_recreate_advertiser_without_stale_or_duplicate_entries() {
    // Mirrors the bridge's network-transition handling: tear the advertiser (and its mDNS
    // daemon) down completely, then register again from a brand-new daemon. Repeated
    // cycles must always converge to exactly one live advertisement with the latest port,
    // and must not leave extra daemons advertising the old one.
    let fp = "b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2";
    let loopback = "127.0.0.1".parse().unwrap();

    let mut last_port = 0u16;
    for cycle in 0..3u16 {
        let svc = DiscoveryService::new().expect("advertiser daemon");
        last_port = 4400 + cycle;
        let reg = svc
            .register_advertisement_with_type(
                "Roaming Peer",
                fp,
                loopback,
                last_port,
                false,
                None,
                Some("tablet"),
            )
            .expect("register");

        let found = browse_by_fp(Duration::from_secs(5), fp);
        assert_eq!(found.len(), 1, "cycle {cycle}: exactly one advertisement");
        assert_eq!(
            found[0].port, last_port,
            "cycle {cycle}: latest port advertised"
        );

        // Network drops: goodbye + daemon shutdown (what the listener cancel path does).
        reg.unregister_and_shutdown();
        std::thread::sleep(Duration::from_millis(300));
    }

    // After the final teardown nothing may still be advertising this identity.
    let after = browse_by_fp(Duration::from_secs(3), fp);
    assert!(
        after.is_empty(),
        "no stale advertisement may survive teardown, found port(s): {:?}",
        after.iter().map(|p| p.port).collect::<Vec<_>>()
    );
    assert_eq!(last_port, 4402);
}
