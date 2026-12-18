# Roadmap and gates

## Completed Milestones
- **M1 Rust Core & Protocol**: Length-prefixed CBOR framing, TLS 1.3 with pinned SPKI fingerprints, streaming file transfers with SHA-256, cancel, atomic non-overwriting rename.
- **M2 CLI Client & Discovery**: Pure-Rust mDNS discovery (`mdns-sd`), manual IP:port fallback, 8-digit SAS pairing with commit-then-reveal.
- **M3 Flutter Integration & FFI Bridge**: `flutter_rust_bridge` integration on Windows desktop and Android (`arm64-v8a`), verified on physical devices (Redmi Note 11, Redmi Note 15).
- **M4 Desktop & Mobile Interfaces**: Concentric radar, frosted dropzone, nearby peer cards, transfer progress dock, SAS verification sheets.
- **M5 Native OS Integrations**: Android share sheet (`ACTION_SEND`/`ACTION_SEND_MULTIPLE`), foreground transfer service, MediaScanner auto-scan, Windows Explorer context menu ("Send with Beside"), Windows system tray, WinRT interactive toasts, and DPAPI/Keystore vaults.
- **M6 Offline Licensing & Commercial Engine**: Ed25519 cryptographic license verification, 14-day offline grace period, beside-license-worker portal.
- **M7 (v0.2.0) Multi-Device Fanout & Device Groups**: Concurrent multi-peer fanout streaming, local device group management, mid-send file modification detection, and idle memory optimizations.

## Future Roadmap (Planned)
- iOS and macOS companion applications
- Linux desktop native build
- Wi-Fi Direct assistance without access points
- Encrypted folder sync profiles
