# Changelog

## [0.4.0] - 2026-12-19

### Added
- **Local-First LAN Voice & Video Calling (Windows & Android)**: Added peer-to-peer WebRTC calling (`flutter_webrtc`, `CallController`, `CallScreen`) using Closr's existing encrypted mTLS 1.3 peer channel for signaling (`__CLOSR_CALL_V1__:`) with zero cloud servers. Includes Voice & Video call buttons in Chat headers, global incoming call auto-presentation, mute/camera/flip/speaker controls, and Android camera/microphone permissions.
- **Activity Search, Quick Filters & Privacy-Preserving Team Review (Windows & Android)**: Added multi-term activity search, quick filter presets (`Sent`, `Received`, `Today`, `100 MiB+`, `Needs attention`, `Group transfers`), async folder expansion, aggregate-only Team Review CSV export, and `scripts/team_review.py` offline gate.
- **Smart Inbox Auto-Sort (`core/src/smart_inbox.rs`)**: Collision-safe auto-organization of incoming files by peer, file type, month, or custom extension rules.
- **Managed Team Policy Engine & Tamper-Evident Audit Log (`core/src/policy.rs`, `core/src/audit.rs`)**: Ed25519-signed `managed_policy.json` with anti-rollback serials, quiet hours, and hash-chained `audit.jsonl` with anchor verification and formula-injection-safe CSV export.
- **Cloudflare Worker Fleet Admin API & Security Module (`web/src/security.ts`, `migrations/0004_teams_and_audit_indexes.sql`)**: Atomic device-slot claim, domain-separated HMAC cookies, header-only admin auth, Fleet Admin batch issue/revoke/audit endpoints, and hardened `github-releases.ts`.

### Fixed
- **Live Chat Online/Offline Status**: Added active 5-second TCP liveness probing for open chat peers, live `_currentPeer` resolution on Windows, stale peer clearing on `stopDiscovery()`, clearer `Online`/`Offline` badges, and tightened `PeerRegistry` liveness (`probe_after: 4s`, `endpoint_ttl: 25s`).
- **Chat & GroupChat Auto-Scroll**: Switched `ChatScreen` and `GroupChatScreen` (Windows & Android) to `ListView.builder(reverse: true)` so chats always open anchored at the latest message at the bottom.
- **Intermittent File Transfer Failures**: Enabled `TCP_KEEPALIVE` (`10s`/`3s`) alongside `TCP_NODELAY`, added TLS handshake & control-write timeouts, transient connect retry, raised stall timeout to `35s`, moved `set_times` off Tokio workers via `spawn_blocking`, throttled Rust→Dart progress events to 150ms, preserved real receiver error variants, and adopted `.closr-<uuid>.part` staging with RAII drop cleanup.
- **Android Wi-Fi & Background Drops**: Stopped treating `AppLifecycleState.inactive` (file picker / system dialogs) as backgrounded, guarded `BesideForegroundService` against Android 12+ background `startService` exceptions, acquired `WifiLock` during background listening, separated `lanCallback` vs `defaultCallback` network tracking in `MainActivity.kt`, and added LAN-only Wi-Fi `bindProcessToNetwork`.
- **Security Hardening**: Gated test vendor key behind `cfg(test)` + opt-in feature, checked `u64` batch manifest arithmetic, bounded incremental frame allocation, `0o600` keystore DEK creation, root-only update-feed signature canonicalization, and safe 48h `.closr-<uuid>.part` orphan cleanup.

All notable changes to **Beside** are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.3.0] - 2026-11-12

### Added
- **Kernel-Level Atomic Non-Overwriting File Finalization**: Replaced userland `.part` stream copying and secondary `sync_all` on transfer completion with native non-overwriting atomic file renames:
  - Linux/Android: uses `libc::syscall(SYS_renameat2, AT_FDCWD, from, AT_FDCWD, to, RENAME_NOREPLACE)` to finalize files directly inside Android's FUSE filesystem (`/sdcard/Download`) in under 1 millisecond.
  - Windows: uses Win32 `MoveFileExW(from, to, 0)` ensuring atomic finalization without replacing existing destination files.
  - Unix parent directory descriptor synchronization (`sync_all`) guarantees entry persistence.
  - Transparent fallback to safe streaming copy when target spans cross-filesystem mount boundaries (`EXDEV`).
  - Achieved up to **74.0% latency reduction** (3.85x speedup) on 50-file folder batch transfers to physical Android devices (down from 21.16s to 5.50s).
- **Comprehensive Nagle Stalling Elimination (`TCP_NODELAY`)**: Enabled `set_nodelay(true)` across all client and server TCP connections in CLI, Core, and Flutter Rust Bridge. Eliminates 40–200ms ACK delay stalls on framing control messages (`BatchFileStart`, `FileTransferComplete`, `BatchFileAck`), cutting Phone-to-PC 10MB transfer latency by **61.9%** (from 11.57s down to 4.40s) and 50 small files latency by **58.5%** (from 7.22s down to 2.99s).
- **Physical Device Benchmark Suite & Validation**: Added reproducible 30-run automated measurement and verification test harness (`scripts/run_clean_baseline.py`, `scripts/run_optimized_suite.py`, `scripts/compare_baseline_vs_optimized.py`) with strict SHA-256 end-to-end verification.

### Changed
- Core engine, CLI, and bridge manifests bumped to target development version `0.3.0`.
- Flutter desktop and mobile application packages updated to `0.3.0+13`.

## [0.2.0] - 2026-11-07

### Added
- **Simultaneous Multi-Device Fanout Sharing**: Select multiple paired devices simultaneously from the radar or device cards to dispatch files, folders, and clipboard text concurrently over independent TLS 1.3 streams with per-peer retry and cancel controls.
- **Local Device Groups**: Create, edit, and manage custom named groups of paired devices (e.g. "Workstations", "Family Devices") stored locally in `device_groups.json`. Group selection automatically computes online and offline members and skips offline peers with zero stalling.
- **Mid-Send File Mutation Safeguard**: Strict file integrity check comparing file size and modification timestamps against initial manifest snapshot before and during streaming. Files modified during transmission abort cleanly with `ERROR_FILE_MODIFIED_MID_SEND`, causing the receiver to safely discard partial data without disk corruption.
- **Consolidated Multi-Peer History Summary**: Transfer history automatically consolidates multi-recipient dispatches into single summary entries (`X/Y delivered`) with detailed per-peer delivery breakdowns.
- **Persistent Device UUID & Identity-Change Detection**: Persistent UUID (`device_id`) tracking in TrustStore to detect unexpected certificate regenerations or potential impersonation attacks.
- **Theme Selection & Light Mode**: Beside Pro unlocks light mode and dynamic theme switching with verified contrast ratios and custom accent tokens.
- **Android Staging Sweeper & Lifecycle Hardening**: Automated sweep of orphaned intent staging directories older than 1 hour in `cacheDir`, with `singleTask` launch mode preventing duplicate FlutterActivity or FlutterEngine instances on incoming share intents.
- **Windows Tray Idle Memory Optimization**: Tier A and Tier B working set optimizations reducing background footprint when Beside is minimized to the system tray.

### Changed
- **Licensing Policy Enforcement**: Multi-device fanout (`> 1 recipient`) and Device Groups (`> 0 groups`) gated behind Beside Pro in Rust Core (`enforce_multi_send_license_policy`, `enforce_device_group_license_policy`) and Flutter UI; Beside Free remains permanently free for 1-to-1 transfers.
- **Graceful Downgrade Protection**: Existing device group JSON files on disk are preserved untouched if a Pro license expires or is deactivated.

## [0.1.1] - 2026-10-26

### Added
- **On-Demand License Status Verification**: Added "Check Status" action in Settings and Pro Upgrade sheets to query `/api/v1/validate` on demand and instantly synchronize remote slot deactivations while preserving the 14-day offline grace period.
- **Automated Uninstaller Deactivation Hook**: Inno Setup Windows uninstaller cleanly notifies license server on uninstall to free device slot.
- **Automated SourceForge Release Mirroring**: Added `.github/workflows/sync-sourceforge.yml` workflow for automated asset mirroring and SHA-256 verification.
- **Enhanced Activation Error Guidance**: Actionable modal and inline notifications for license activation errors with direct link to the self-service Device Manager portal.

### Changed
- **Commercial Price Standardization**: Standardized Beside Pro lifetime license price to $14.99 USD across in-app purchase sheets, web templates, and storefronts.
- **Distribution Roles Harmonization**: Designated Gumroad as the sole authorized merchant for Beside Pro lifetime licenses; itch.io and SourceForge configured as $0 free community download mirrors.
- **TLS Exporter Label Parity**: Unified RFC 8446 / RFC 5705 TLS Key Exporter label across protocol documentation, web security disclosures, and client/core implementations (`EXPORTER-beside-pairing-v1`).
- **Direct SourceForge FRS Redirection**: Web worker `/download/sourceforge` now redirects directly to SourceForge File Release System latest download endpoint.

### Fixed
- Fixed Inno Setup Pascal Script type mismatch during Windows setup packaging.
- Resolved static analysis warnings in desktop UI and active device test suites.

## [0.1.0] - 2026-10-24

### Added
- **Rust Core (`beside-core`)**:
  - Ed25519 device identity generation (`rcgen`) with SHA-256 SPKI fingerprint pinning (`FR-7`, `NFR-6`).
  - Mutual TLS 1.3 transport (`tokio-rustls` + `ring`) with custom server/client certificate verifiers.
  - Constant-time memory comparison (`constant_time_eq`) for cryptographic verification (`NFR-9`).
  - HKDF-SHA256 8-digit Short Authentication String (SAS) derivation bound to TLS 1.3 exporter keying material (`BESIDE-SAS-v1`) with 1-attempt, 60-second pairing windows (`FR-8`).
  - Single-file, multi-file batch (`BatchBegin` / `BatchEnd`), recursive folder tree (`relpath`), and native in-memory text (`SendTextRequest` / `SendTextResponse`) transfers over CBOR length-prefixed framing (`FR-3`, `FR-4`, `FR-5`).
  - Bounded 64 KB streaming chunk I/O with end-to-end SHA-256 integrity verification, `.part` partial cleanup on abort/cancel, and automatic collision-safe renaming (`name (1).ext`) (`FR-6`, `NFR-2`, `NFR-5`).
  - Strict path sanitization rejecting path traversal (`..`), drive prefixes, null bytes, Windows reserved device names (`CON`, `NUL`, `COM1`, `CONIN$`, `CLOCK$`, superscript stems), and overlong UTF-8 filenames (`FR-11`).
  - mDNS/DNS-SD service advertisement and discovery (`_beside._tcp.local.`) with strict bound-address == advertised-address invariant (`FR-1`) plus manual `IP:port` / QR fallback (`FR-2`).
  - Network interface priority sorting to penalize virtual and VPN adapters (`vethernet`, `docker`, `tailscale`, `wireguard`, `tun`, `tap`).
  - Real OS available disk-space verification via Win32 `GetDiskFreeSpaceExW` (Windows) and `statvfs` (Android/Unix) prior to accepting file or batch offers (`FR-12`).
  - 10-second TCP connect and TLS handshake timeouts on all outgoing peer connections.
- **At-Rest Key Protection (`NFR-7`)**:
  - Windows DPAPI (`CryptProtectData` / `CryptUnprotectData`) encryption for `device_key.enc`.
  - Android hardware-backed `AndroidKeyStore` (`AES/GCM/NoPadding` master key wrapping a 256-bit DEK) with `ring::aead::AES_256_GCM` authenticated encryption for `device_key.enc`.
- **Windows Desktop Integration (`app`)**:
  - Native Win32 System Tray (`BesideTrayManager`) with close-to-tray, one-time balloon hint, and tray menu (`Open`, `Pause receiving`, `Auto-accept`, `Send files...`, `Settings`, `Quit`) (`FR-13`).
  - Start with Windows registry key (`HKCU\Software\Microsoft\Windows\CurrentVersion\Run\Beside --minimized`) with explicit user consent dialog.
  - Per-user Single Instance Mutex + local Named Pipe (`\\.\pipe\Beside_IPC_<UserSID>`) for passing CLI and shell paths to running instance.
  - Native WinRT interactive toast notifications (`ToastNotificationManagerCompat`) with `Accept`, `Decline`, `Copy`, `View`, `Open file`, and `Open folder` actions (`FR-14`).
  - 60-second pending transfer request queue with home screen card and action buttons.
  - Classic Windows Explorer context menu (`HKCU\Software\Classes\*\shell\Beside`, `Directory\shell\Beside`) and `SendTo\Beside.lnk` shortcut with 220ms IPC path coalescing (`FR-16`).
  - Auto-accept incoming transfers for verified paired devices (Beside Pro feature, default OFF) (`FR-15`).
- **Android Mobile Integration (`app`)**:
  - Android Share Sheet support (`ACTION_SEND` and `ACTION_SEND_MULTIPLE`) for photos, videos, files, and text (`FR-17`).
  - Bounded 64 KB `content://` URI stream staging with path exfiltration guards.
  - Android Gallery automatic media indexing via `MediaScannerConnection.scanFile`.
  - Notification copy action for received text messages.
  - Foreground Transfer Service with opt-in background receiving and battery optimization helper.
  - Android 14 `POST_NOTIFICATIONS` runtime permission request on startup.
- **Update Checker & In-App Viewer (`FR-18`)**:
  - GitHub Releases update checker against REST API with 24-hour background cadence and 10s timeout.
  - Semantic version comparison supporting 4-part versions, build metadata, and pre-release opt-in.
  - Sandboxed Markdown release notes sheet with external image and link protections.
  - SHA-256 download checksum verification against `SHA256SUMS.txt`.
- **Packaging & Hardening**:
  - Elimination of duplicate `app.exe` (strictly standardized on `Beside.exe`).
  - Inno Setup installer script with upgrade cleanup, auto-closing processes, and uninstall hooks.
  - Centralized application constants (`BesideConstants`).
  - Corrupted JSON fail-closed recovery for `settings.json`, `history.json`, and `trust_store.json` with `.corrupt.<timestamp>` backups.
- **CLI (`beside-cli`)**:
  - Headless subcommands for `show-identity`, `discover`, `pair`, `trust`, `send`, `send-batch`, `send-dir`, `send-text`, `listen`, and `self-test`.
