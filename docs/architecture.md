# Architecture (v0.1)

## Direction
Flutter UI + Rust core (recommended after review; NOT yet proven by the validation spike).
Fallback if Rust-on-Android build proves painful: pure Dart networking (dart:io TLS sockets) for v1.
Alternative considered: Tauri 2 + React + Rust (Rust-native, but Android support newer; WebView varies by device).

## Principles
- UI never implements sockets or protocol. It sends commands to the core and receives events.
- Core is a plain Rust library with no UI dependency, usable from a CLI for tests and benchmarks.
- Responsibilities are modules inside core, not separate crates, until a real reason appears.
- Discovery is an input to the core ("here is a discovered peer"). On Android, discovery uses NsdManager with a multicast lock via platform code; Windows may use Rust mDNS or a plugin.

## Repository layout
beside/
  core/   Rust library: discovery, identity/pairing, connection, transport, protocol, transfer, file I/O, crypto, platform, diagnostics
  cli/    test and benchmark client using core
  app/    Flutter app + Android (Kotlin) and Windows glue
  docs/   specs, security, decisions (ADRs), benchmarks
  tests/  integration and performance

## Decisions (ADR summary)
- ADR-1 Transport: TCP + TLS 1.3 (rustls), mutual auth, pinned public-key fingerprints. QUIC and WebRTC deferred: LAN handshake cost is small, Wi-Fi is the bottleneck, and they add UDP/firewall or signalling complexity. Revisit only if benchmarks show a problem.
- ADR-2 Framing: length-prefixed control messages (hard max 64 KB) followed by a raw byte stream for file data.
- ADR-3 Discovery: mDNS/DNS-SD primary; QR or manual IP:port fallback for v1.
- ADR-4 Pairing: trust-on-first-use with a short code compared on both screens, or QR; then the pinned fingerprint makes the device Paired. Trusted auto-accept is opt-in and [OPEN].
- ADR-5 Android file access: content:// URIs via file descriptors from Kotlin, not file paths.
- ADR-6 Transfers: stream with bounded memory, backpressure, .part file then verify SHA-256 then rename.

## Known risks (ranked)
1 Android integration (multicast lock, permissions, scoped storage, share intent, foreground service).
2 mDNS reliability (router quirks, tethering, Windows).
3 Windows Firewall prompt and network client isolation (outside our control; needs clear error messages).
4 Pairing UX vs security.
5 Rust-on-Android cross-compile (cargo-ndk + flutter_rust_bridge).
6 Phone storage write speed may limit throughput before the network does.
7 Xiaomi MIUI/HyperOS aggressive background killing (Redmi Note 11 / 15).
Wi-Fi Direct on Windows is hard and deferred.

## Multiple connection methods vs automatic switching
Supporting multiple methods means the same stack works whenever any method gives IP connectivity. Automatic switching (ranking routes, migrating mid-transfer) is a much larger problem and is NOT in v1.
