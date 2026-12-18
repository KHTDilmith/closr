//! Network utilities for Beside
//!
//! Provides bind mode resolution, site-local IPv4 interface enumeration,
//! and address resolution for LAN and loopback listeners.
//!
//! HARD INVARIANT (M4): The advertised mDNS address must always equal the bound TCP address.

use crate::error::{BesideError, DiscoveryError};
use std::fmt;
use std::net::{IpAddr, Ipv4Addr};
use std::str::FromStr;

/// Listener bind mode for the Beside listener.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub enum BindMode {
    /// Binds loopback (127.0.0.1). Default and safe for same-host testing.
    #[default]
    Loopback,
    /// Binds the primary site-local IPv4 address on the local network (RFC 1918).
    Lan,
    /// Binds an explicit, specific IP address.
    Custom(IpAddr),
}

impl fmt::Display for BindMode {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            BindMode::Loopback => write!(f, "loopback"),
            BindMode::Lan => write!(f, "lan"),
            BindMode::Custom(ip) => write!(f, "{}", ip),
        }
    }
}

impl FromStr for BindMode {
    type Err = BesideError;

    fn from_str(s: &str) -> Result<Self, Self::Err> {
        let trimmed = s.trim();
        if trimmed.eq_ignore_ascii_case("loopback") {
            Ok(BindMode::Loopback)
        } else if trimmed.eq_ignore_ascii_case("lan") {
            Ok(BindMode::Lan)
        } else if let Ok(ip) = trimmed.parse::<IpAddr>() {
            Ok(BindMode::Custom(ip))
        } else {
            Err(DiscoveryError::InvalidBindAddress(s.to_string()).into())
        }
    }
}

/// Checks whether an IPv4 address is a site-local (private RFC 1918) address.
///
/// Returns true for:
/// - 10.0.0.0/8
/// - 172.16.0.0/12
/// - 192.168.0.0/16
///
/// Returns false for loopback (127.0.0.0/8), link-local (169.254.0.0/16), broadcast, and multicast.
pub fn is_site_local_ipv4(ip: &Ipv4Addr) -> bool {
    let octets = ip.octets();
    if ip.is_loopback() || ip.is_link_local() || ip.is_broadcast() || ip.is_multicast() {
        return false;
    }
    (octets[0] == 10)
        || (octets[0] == 172 && (16..=31).contains(&octets[1]))
        || (octets[0] == 192 && octets[1] == 168)
}

/// Abstraction for enumerating local network interfaces.
/// Allows deterministic, hermetic unit testing without relying on the physical host's network state.
pub trait InterfaceEnumerator: Send + Sync {
    /// Enumerates site-local IPv4 addresses on the host.
    fn enumerate_site_local_ipv4(&self) -> Result<Vec<Ipv4Addr>, BesideError>;

    /// Returns the priority tier (0 = Wi-Fi/AP, 1 = Wired LAN, 2 = Generic physical, 3 = Virtual/VPN)
    /// of the best active interface owning `ip`. Defaults to 0 for flat mock enumerators.
    fn best_tier_for_ip(&self, _ip: &Ipv4Addr) -> u8 {
        0
    }
}

/// Returns true if the interface is an operator cellular WAN interface (mobile data).
/// Carrier mobile data interfaces MUST NEVER be used for local peer-to-peer file sharing
/// or mDNS discovery because carriers block inbound connections and drop UDP multicast.
pub fn is_cellular_interface(name: &str) -> bool {
    let lower = name.to_lowercase();
    lower.contains("rmnet")
        || lower.contains("ccmni")
        || lower.contains("cc2mni")
        || lower.contains("pdp")
        || lower.contains("radio")
        || lower.contains("wwan")
        || lower.contains("cellular")
        || lower.contains("mobile")
        || lower.contains("lte")
        || lower.contains("gprs")
        || lower.contains("seth_lte")
}

/// Evaluates interface priority for Beside local P2P networking.
/// Lower value indicates higher priority:
/// - 0: Wi-Fi Station & SoftAP / Hotspot (wlan, ap, softap, swlan, wifi, wireless)
/// - 1: Physical wired Ethernet & USB tethering (eth, en, lan, rndis, ncm, usb)
/// - 2: Generic / unrecognized physical interfaces
/// - 3: Virtual adapters, container bridges, VPN tunnels (vethernet, docker, wsl, vbox, vmnet, tun, tap, tailscale, wireguard)
pub fn interface_priority(name: &str) -> u8 {
    let lower = name.to_lowercase();

    // 1. Virtual adapters, VM switches, and VPN tunnels (lowest priority: 3)
    if lower.contains("vethernet")
        || lower.contains("docker")
        || lower.contains("wsl")
        || lower.contains("vbox")
        || lower.contains("vmnet")
        || lower.contains("virbr")
        || lower.contains("tailscale")
        || lower.contains("wireguard")
        || lower.starts_with("tun")
        || lower.starts_with("tap")
        || lower.contains("_tun")
        || lower.contains("-tun")
        || lower.contains("_tap")
        || lower.contains("-tap")
        || lower.contains("nord")
        || lower.contains("zerotier")
        || lower.contains("utun")
        || lower.contains("ppp")
    {
        return 3;
    }

    // 2. Local Wi-Fi station and Access Point / Hotspot interfaces (highest priority: 0)
    if lower.starts_with("wlan")
        || lower.starts_with("ap")
        || lower.contains("softap")
        || lower.contains("swlan")
        || lower.contains("hotspot")
        || lower.contains("wi-fi")
        || lower.contains("wifi")
        || lower.contains("wireless")
        || (lower.starts_with("wl") && !lower.contains("wsl"))
    {
        return 0;
    }

    // 3. Physical wired LAN and USB tethering interfaces (priority 1)
    if lower.starts_with("eth")
        || lower.starts_with("en")
        || lower.contains("lan")
        || lower.contains("ethernet")
        || lower.contains("rndis")
        || lower.contains("ncm")
        || lower.contains("usbnet")
        || lower.starts_with("usb")
    {
        return 1;
    }

    // 4. Other unrecognized physical interfaces (priority 2)
    2
}

/// Filters and prioritizes network interfaces for Beside.
///
/// 1. Filters out cellular WAN data interfaces (e.g. `rmnet_data0`, `ccmni0`), which can never
///    host peer-to-peer transfers or mDNS broadcasts.
/// 2. Sorts the remaining site-local interfaces by priority (Wi-Fi/AP > Wired LAN > Virtual/VPN).
/// 3. Preserves deterministic order and eliminates duplicate IP bindings.
pub fn filter_and_prioritize_interfaces<I>(ifaces: I) -> Vec<Ipv4Addr>
where
    I: IntoIterator<Item = (String, Ipv4Addr)>,
{
    let mut valid: Vec<(String, Ipv4Addr)> = ifaces
        .into_iter()
        .filter(|(name, _)| !is_cellular_interface(name))
        .collect();

    valid.sort_by_key(|(name, _)| interface_priority(name));

    let mut result = Vec::new();
    for (_, ip) in valid {
        if !result.contains(&ip) {
            result.push(ip);
        }
    }
    result
}

/// System network interface enumerator using `if-addrs`.
pub struct SystemInterfaceEnumerator;

impl InterfaceEnumerator for SystemInterfaceEnumerator {
    fn enumerate_site_local_ipv4(&self) -> Result<Vec<Ipv4Addr>, BesideError> {
        let ifaces = if_addrs::get_if_addrs().map_err(|e| {
            DiscoveryError::Mdns(format!("Failed to enumerate network interfaces: {}", e))
        })?;

        let mut site_locals: Vec<(String, Ipv4Addr)> = Vec::new();
        for iface in ifaces {
            if let IpAddr::V4(ipv4) = iface.addr.ip() {
                if is_site_local_ipv4(&ipv4) {
                    site_locals.push((iface.name, ipv4));
                }
            }
        }

        Ok(filter_and_prioritize_interfaces(site_locals))
    }

    fn best_tier_for_ip(&self, ip: &Ipv4Addr) -> u8 {
        let Ok(ifaces) = if_addrs::get_if_addrs() else {
            return 3;
        };
        ifaces
            .into_iter()
            .filter(|iface| !is_cellular_interface(&iface.name))
            .filter_map(|iface| match iface.addr.ip() {
                IpAddr::V4(v4) if &v4 == ip => Some(interface_priority(&iface.name)),
                _ => None,
            })
            .min()
            .unwrap_or(3)
    }
}

/// Mock network interface enumerator for hermetic testing.
pub struct MockInterfaceEnumerator {
    pub addrs: Vec<Ipv4Addr>,
}

impl InterfaceEnumerator for MockInterfaceEnumerator {
    fn enumerate_site_local_ipv4(&self) -> Result<Vec<Ipv4Addr>, BesideError> {
        Ok(self.addrs.clone())
    }
}

/// Resolves a `BindMode` to a concrete IP address using the provided `InterfaceEnumerator`.
///
/// Invariants:
/// - `BindMode::Loopback` always resolves to `127.0.0.1`.
/// - `BindMode::Custom(ip)` always resolves to `ip`.
/// - `BindMode::Lan` enumerates local interfaces and picks the primary site-local IPv4 address.
///   If none found, returns `DiscoveryError::NoSiteLocalAddress` — NEVER falls back to 127.0.0.1.
pub fn resolve_bind_ip(
    bind_mode: &BindMode,
    enumerator: &impl InterfaceEnumerator,
) -> Result<IpAddr, BesideError> {
    match bind_mode {
        BindMode::Loopback => Ok(IpAddr::V4(Ipv4Addr::LOCALHOST)),
        BindMode::Custom(ip) => Ok(*ip),
        BindMode::Lan => {
            let addrs = enumerator.enumerate_site_local_ipv4()?;
            let primary = addrs.first().ok_or(DiscoveryError::NoSiteLocalAddress)?;
            Ok(IpAddr::V4(*primary))
        }
    }
}

/// Determines whether a currently bound IP address is stale under the given bind mode.
///
/// Under `BindMode::Lan`:
/// 1. If `bound` is `None` (listener is not bound, e.g. because Wi-Fi was disconnected when
///    startup or rebind ran), returns `true` as soon as at least one site-local IPv4 interface
///    is available (`!active.is_empty()`), and `false` while still offline.
/// 2. If `bound` is `Some(v4)`, the binding is stale when `v4` no longer exists on any active
///    site-local interface, OR when a strictly higher-priority physical interface tier (e.g.
///    Wi-Fi Tier 0 reconnecting after the listener fell back to a Tier 3 virtual switch like
///    WSL/Hyper-V) becomes available. Same-tier or lower-tier adapters appearing (e.g. VPN/WSL
///    metrics shifting while bound to Wi-Fi) do NOT make the existing binding stale.
pub fn is_binding_stale(
    bound: Option<IpAddr>,
    bind_mode: &BindMode,
    enumerator: &impl InterfaceEnumerator,
) -> Result<bool, BesideError> {
    let Some(bound) = bound else {
        return match bind_mode {
            BindMode::Lan => {
                let active = enumerator.enumerate_site_local_ipv4()?;
                Ok(!active.is_empty())
            }
            _ => Ok(false),
        };
    };
    match bind_mode {
        BindMode::Loopback => Ok(false),
        BindMode::Custom(ip) => Ok(bound != *ip),
        BindMode::Lan => match bound {
            IpAddr::V4(v4) => {
                let active = enumerator.enumerate_site_local_ipv4()?;
                if !active.contains(&v4) {
                    return Ok(true);
                }
                if let Some(primary) = active.first() {
                    if enumerator.best_tier_for_ip(primary) < enumerator.best_tier_for_ip(&v4) {
                        return Ok(true);
                    }
                }
                Ok(false)
            }
            IpAddr::V6(_) => Ok(true), // Beside LAN mode binds site-local IPv4
        },
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_bind_mode_parsing() {
        assert_eq!(BindMode::from_str("loopback").unwrap(), BindMode::Loopback);
        assert_eq!(BindMode::from_str("LOOPBACK").unwrap(), BindMode::Loopback);
        assert_eq!(BindMode::from_str("lan").unwrap(), BindMode::Lan);
        assert_eq!(BindMode::from_str("LAN").unwrap(), BindMode::Lan);
        assert_eq!(
            BindMode::from_str("192.168.1.50").unwrap(),
            BindMode::Custom(IpAddr::V4(Ipv4Addr::new(192, 168, 1, 50)))
        );
        assert_eq!(
            BindMode::from_str("127.0.0.1").unwrap(),
            BindMode::Custom(IpAddr::V4(Ipv4Addr::new(127, 0, 0, 1)))
        );
        assert!(BindMode::from_str("invalid-ip").is_err());
    }

    #[test]
    fn test_site_local_ipv4_classification() {
        assert!(is_site_local_ipv4(&Ipv4Addr::new(10, 0, 0, 1)));
        assert!(is_site_local_ipv4(&Ipv4Addr::new(172, 16, 0, 1)));
        assert!(is_site_local_ipv4(&Ipv4Addr::new(172, 31, 255, 255)));
        assert!(is_site_local_ipv4(&Ipv4Addr::new(192, 168, 1, 1)));

        // Not site-local
        assert!(!is_site_local_ipv4(&Ipv4Addr::new(127, 0, 0, 1)));
        assert!(!is_site_local_ipv4(&Ipv4Addr::new(169, 254, 1, 1)));
        assert!(!is_site_local_ipv4(&Ipv4Addr::new(8, 8, 8, 8)));
        assert!(!is_site_local_ipv4(&Ipv4Addr::new(172, 32, 0, 1)));
        assert!(!is_site_local_ipv4(&Ipv4Addr::new(224, 0, 0, 1)));
    }

    #[test]
    fn test_resolve_bind_ip_loopback() {
        let mock = MockInterfaceEnumerator { addrs: vec![] };
        let ip = resolve_bind_ip(&BindMode::Loopback, &mock).unwrap();
        assert_eq!(ip, IpAddr::V4(Ipv4Addr::LOCALHOST));
    }

    #[test]
    fn test_resolve_bind_ip_custom() {
        let custom = IpAddr::V4(Ipv4Addr::new(10, 20, 30, 40));
        let mock = MockInterfaceEnumerator { addrs: vec![] };
        let ip = resolve_bind_ip(&BindMode::Custom(custom), &mock).unwrap();
        assert_eq!(ip, custom);
    }

    #[test]
    fn test_resolve_bind_ip_lan_success() {
        let expected = Ipv4Addr::new(192, 168, 1, 123);
        let mock = MockInterfaceEnumerator {
            addrs: vec![expected, Ipv4Addr::new(10, 0, 0, 5)],
        };
        let ip = resolve_bind_ip(&BindMode::Lan, &mock).unwrap();
        assert_eq!(ip, IpAddr::V4(expected));
    }

    #[test]
    fn test_resolve_bind_ip_lan_none_found_fails_closed() {
        let mock = MockInterfaceEnumerator { addrs: vec![] };
        let err = resolve_bind_ip(&BindMode::Lan, &mock).unwrap_err();
        match err {
            BesideError::Discovery(DiscoveryError::NoSiteLocalAddress) => {}
            _ => panic!("Expected NoSiteLocalAddress error, got: {:?}", err),
        }
    }

    #[test]
    fn test_is_binding_stale_when_still_present_on_active_interfaces() {
        let bound = IpAddr::V4(Ipv4Addr::new(192, 168, 1, 50));
        // bound is second in the list (not preferred), but still active
        let mock = MockInterfaceEnumerator {
            addrs: vec![Ipv4Addr::new(10, 0, 0, 1), Ipv4Addr::new(192, 168, 1, 50)],
        };
        let stale = is_binding_stale(Some(bound), &BindMode::Lan, &mock).unwrap();
        assert!(
            !stale,
            "Bound IP still exists on an active interface; not stale even if not preferred"
        );
    }

    #[test]
    fn test_is_binding_stale_when_bound_ip_disappeared() {
        let bound = IpAddr::V4(Ipv4Addr::new(192, 168, 1, 50));
        let mock = MockInterfaceEnumerator {
            addrs: vec![Ipv4Addr::new(10, 0, 0, 1)],
        };
        let stale = is_binding_stale(Some(bound), &BindMode::Lan, &mock).unwrap();
        assert!(
            stale,
            "Bound IP no longer exists on any active interface; must be stale"
        );
    }

    #[test]
    fn test_is_binding_stale_loopback_and_none() {
        let mock = MockInterfaceEnumerator { addrs: vec![] };
        assert!(!is_binding_stale(None, &BindMode::Lan, &mock).unwrap());
        let loopback = IpAddr::V4(Ipv4Addr::LOCALHOST);
        assert!(!is_binding_stale(Some(loopback), &BindMode::Loopback, &mock).unwrap());
    }

    #[test]
    fn test_cellular_interfaces_detection() {
        // Cellular WAN interfaces that must be filtered out
        assert!(is_cellular_interface("rmnet0"));
        assert!(is_cellular_interface("rmnet_data0"));
        assert!(is_cellular_interface("rmnet_data1"));
        assert!(is_cellular_interface("ccmni0"));
        assert!(is_cellular_interface("ccmni1"));
        assert!(is_cellular_interface("pdp0"));
        assert!(is_cellular_interface("radio0"));
        assert!(is_cellular_interface("Cellular"));
        assert!(is_cellular_interface("cellular 2"));
        assert!(is_cellular_interface("wwan0"));
        assert!(is_cellular_interface("mobile_broadband"));
        assert!(is_cellular_interface("seth_lte0"));

        // Physical LAN and Wi-Fi interfaces that must NOT be flagged as cellular
        assert!(!is_cellular_interface("wlan0"));
        assert!(!is_cellular_interface("wlan1"));
        assert!(!is_cellular_interface("ap0"));
        assert!(!is_cellular_interface("softap0"));
        assert!(!is_cellular_interface("swlan0"));
        assert!(!is_cellular_interface("eth0"));
        assert!(!is_cellular_interface("en0"));
        assert!(!is_cellular_interface("Wi-Fi"));
        assert!(!is_cellular_interface("Wireless Network Connection"));
        assert!(!is_cellular_interface("rndis0"));
    }

    #[test]
    fn test_interface_priority_classification() {
        // Tier 0: Wi-Fi Station and Hotspot / SoftAP
        assert_eq!(interface_priority("wlan0"), 0);
        assert_eq!(interface_priority("ap0"), 0);
        assert_eq!(interface_priority("ap_br_wlan0"), 0);
        assert_eq!(interface_priority("softap0"), 0);
        assert_eq!(interface_priority("swlan0"), 0);
        assert_eq!(interface_priority("Wi-Fi"), 0);
        assert_eq!(interface_priority("Wireless Network Connection"), 0);
        assert_eq!(interface_priority("wlp3s0"), 0);

        // Tier 1: Wired LAN & USB tethering
        assert_eq!(interface_priority("eth0"), 1);
        assert_eq!(interface_priority("Ethernet"), 1);
        assert_eq!(interface_priority("en0"), 1);
        assert_eq!(interface_priority("rndis0"), 1);
        assert_eq!(interface_priority("ncm0"), 1);
        assert_eq!(interface_priority("usbnet0"), 1);

        // Tier 2: Generic unrecognized physical
        assert_eq!(interface_priority("custom_hardware_nic"), 2);

        // Tier 3: Virtual / VPN / Container bridges
        assert_eq!(interface_priority("vEthernet (Default Switch)"), 3);
        assert_eq!(interface_priority("docker0"), 3);
        assert_eq!(interface_priority("wsl"), 3);
        assert_eq!(interface_priority("vboxnet0"), 3);
        assert_eq!(interface_priority("tailscale0"), 3);
        assert_eq!(interface_priority("wireguard0"), 3);
        assert_eq!(interface_priority("tun0"), 3);
        assert_eq!(interface_priority("tap0"), 3);
    }

    #[test]
    fn test_filter_and_prioritize_interfaces_removes_cellular_and_prioritizes_wlan() {
        // Simulates Redmi Note 15: cellular rmnet_data0 active while connected to Wi-Fi wlan0
        let ifaces = vec![
            ("rmnet_data0".to_string(), Ipv4Addr::new(10, 154, 23, 45)),
            ("wlan0".to_string(), Ipv4Addr::new(192, 168, 43, 15)),
            ("vethernet".to_string(), Ipv4Addr::new(172, 28, 1, 1)),
        ];

        let result = filter_and_prioritize_interfaces(ifaces);

        // Cellular rmnet_data0 must be dropped; wlan0 must be first; virtual adapter last
        assert_eq!(
            result,
            vec![
                Ipv4Addr::new(192, 168, 43, 15),
                Ipv4Addr::new(172, 28, 1, 1),
            ]
        );
    }

    #[test]
    fn test_filter_and_prioritize_interfaces_hotspot_ap_over_cellular() {
        // Simulates Redmi Note 11: mobile data enabled while running Wi-Fi hotspot ap0
        let ifaces = vec![
            ("rmnet_data0".to_string(), Ipv4Addr::new(10, 12, 34, 56)),
            ("ap0".to_string(), Ipv4Addr::new(192, 168, 43, 1)),
        ];

        let result = filter_and_prioritize_interfaces(ifaces);

        // Cellular is filtered out; hotspot AP IP is chosen
        assert_eq!(result, vec![Ipv4Addr::new(192, 168, 43, 1)]);
    }

    #[test]
    fn test_is_binding_stale_when_unbound_and_lan_reconnects() {
        // When listener is unbound (None) because Wi-Fi was disconnected, and Wi-Fi reconnects:
        // must report stale = true so the listener binds to the newly available LAN interface.
        let mock_reconnected = MockInterfaceEnumerator {
            addrs: vec![Ipv4Addr::new(192, 168, 1, 20)],
        };
        assert!(
            is_binding_stale(None, &BindMode::Lan, &mock_reconnected).unwrap(),
            "Unbound listener must be flagged stale when a site-local LAN IP becomes available"
        );
    }

    #[test]
    fn test_is_binding_stale_when_wifi_reconnects_over_virtual_fallback() {
        struct TieredMockEnumerator {
            ifaces: Vec<(String, Ipv4Addr)>,
        }
        impl InterfaceEnumerator for TieredMockEnumerator {
            fn enumerate_site_local_ipv4(&self) -> Result<Vec<Ipv4Addr>, BesideError> {
                Ok(filter_and_prioritize_interfaces(self.ifaces.clone()))
            }
            fn best_tier_for_ip(&self, ip: &Ipv4Addr) -> u8 {
                self.ifaces
                    .iter()
                    .filter(|(n, _)| !is_cellular_interface(n))
                    .filter(|(_, a)| a == ip)
                    .map(|(n, _)| interface_priority(n))
                    .min()
                    .unwrap_or(3)
            }
        }

        let wsl_ip = Ipv4Addr::new(172, 28, 112, 1);
        let wifi_ip = Ipv4Addr::new(192, 168, 1, 10);
        let enumerator = TieredMockEnumerator {
            ifaces: vec![
                ("vEthernet (WSL)".to_string(), wsl_ip),
                ("Wi-Fi".to_string(), wifi_ip),
            ],
        };

        // Listener fell back to WSL virtual switch while Wi-Fi was off; now Wi-Fi is back:
        assert!(
            is_binding_stale(Some(IpAddr::V4(wsl_ip)), &BindMode::Lan, &enumerator).unwrap(),
            "Binding on Tier 3 virtual switch must become stale when Tier 0 Wi-Fi reconnects"
        );

        // Once bound to Wi-Fi, presence of WSL virtual switch does NOT make it stale:
        assert!(
            !is_binding_stale(Some(IpAddr::V4(wifi_ip)), &BindMode::Lan, &enumerator).unwrap(),
            "Binding on Tier 0 Wi-Fi must remain valid when Tier 3 virtual switch is present"
        );
    }
}
