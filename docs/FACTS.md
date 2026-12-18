# Beside — Single Source of Truth (docs/FACTS.md)

*Derived strictly from code, repository configuration (`release.json`), and release artifacts. No marketing hype. No unverified claims.*

---

## 1. Product Identity & Platform Support

- **Product Name**: Beside
- **Tagline**: "Fast. Private. Together. — Send it. It's there."
- **Current Version**: `0.1.0` (Core Engine: `0.1.0`, Android Version Code: `7`, Channel: `stable`, Release Date: `2026-10-23`)
- **Package / Application ID**: `com.beside.app`
- **Supported Operating Systems**:
  - **Windows**: Windows 10 (version 1809+, build 17763+) and Windows 11 (x64 architecture). Proved by `app/windows/runner/Runner.rc` (`<longPathAware>`, DPI awareness per monitor v2), Win32 API compatibility, Inno Setup `MinVersion=10.0.17763`.
  - **Android**: Android 8.0 (API 26, `minSdkVersion 26`) through Android 14 (API 34, `targetSdkVersion 34`). Proved by `app/android/app/build.gradle`.

---

## 2. Feature Status & Verification Matrix

| Feature | Status | Proving Implementation & Code Reference | Notes |
| :--- | :--- | :--- | :--- |
| **LAN File & Folder Transfer** | **SHIPPED** | `core/src/transfer/`, `core/src/file_io/`, `rust_bridge/src/api/app_api.rs` | Preserves folder relative paths and mtime. Bounded 64 KB chunk streaming. |
| **Direct LAN Text Messaging** | **SHIPPED** | `core/src/protocol/messages.rs`, `app/lib/screens/text_message_dialog.dart` | Single-line previews sanitized (control chars stripped). Text bodies never saved unencrypted to disk. |
| **Mutual TLS 1.3 & SPKI Pinning** | **SHIPPED** | `core/src/transport/tls.rs`, `core/src/crypto/fingerprint.rs` | Self-signed certificates verified by pinned SHA-256 SPKI fingerprint. Zero third-party CAs. |
| **Pairing (SAS Numeric Verification)**| **SHIPPED** | `core/src/transfer/pairing.rs`, `core/src/transfer/mod.rs` | 8-digit Short Authentication String derived via SHA-256 EKM (`tls-exporter`). Commitment scheme prevents MITM. |
| **Windows System Tray & Close-to-Tray**| **SHIPPED** | `app/windows/runner/system_tray.cpp` (`BesideTrayManager`), `platform_service.dart` | Menu: Open, Pause receiving, Auto-accept, Send files..., Settings, Quit. One-time balloon hint. |
| **Start with Windows** | **SHIPPED** | `app/windows/runner/system_tray.cpp` (`HKCU\...\Run\Beside --minimized`) | Requires explicit user consent before registry key is written. |
| **Native Windows Toast Notifications** | **SHIPPED** | `app/windows/runner/toast_notifications.cpp`, `ToastNotificationManagerCompat` | Actions: Accept, Decline, Copy (text), View (text), Open (file), Open folder. |
| **Pending Requests Queue (60s)** | **SHIPPED** | `app/lib/state/beside_state.dart:1218-1240` (`enqueueIncomingTransferRequest`) | Requests expire after 60s. Card shown on home screen with one-click actions. |
| **Auto-Accept (Paired Devices Only)** | **SHIPPED** | `rust_bridge/src/api/app_api.rs:2220-2260`, `core/src/identity/trust_store.rs` | Defaults to OFF. Requires Pro license. Never auto-accepts unpaired devices. |
| **Windows Explorer Classic Menu & SendTo** | **SHIPPED** | `app/windows/runner/shell_context_menu.cpp`, `app/lib/platform/platform_service.dart` | `HKCU\Software\Classes\*\shell\Beside`, `Directory\shell\Beside`, `SendTo\Beside.lnk`. |
| **Windows 11 Top-Level Sparse Menu** | **NOT BUILT** | Reverted cleanly in commit `de35041` | Win11 modern menu requires signed sparse MSIX package; classic menu and SendTo are used. |
| **Android Share Sheet (`ACTION_SEND`)** | **SHIPPED** | `app/android/app/src/main/AndroidManifest.xml`, `MainActivity.kt` | Handles text and `content://` streams. Staged in bounded 64 KB chunks; private files blocked. |
| **Android Background Receiving** | **SHIPPED** | `BesideForegroundService.kt`, `ForegroundTransferService.dart` | Opt-in `backgroundVisibility` toggle with battery optimization intent helper. |
| **Android Gallery Media Scanner** | **SHIPPED** | `MainActivity.kt:scanMediaFile` (`MediaScannerConnection.scanFile`) | Received photos and videos appear immediately in Android Gallery. |
| **Update Checker (GitHub Releases)** | **SHIPPED** | `app/lib/update/update_service.dart`, `app/lib/screens/update_dialog.dart` | REST API `api.github.com`. Periodic 24h background check. 10s timeout. SHA-256 download verification. |
| **Release Notes Viewer** | **SHIPPED** | `app/lib/screens/release_notes_sheet.dart` (`SafeReleaseNotesMarkdown`) | Sandboxed markdown renderer: scripts/HTML stripped, untrusted external images stripped. |

---

## 3. Free vs Pro Tiers & Licensing Architecture

### Free Tier (Built-in, Lifetime, Zero Cost)
- **File Transfer**: 1 file per transfer.
- **Maximum File Size**: 1 MB (`1,048,576` bytes).
- **Text Messaging**: Quick messages up to 40 characters.
- **Paired Devices**: Maximum 1 paired device in TrustStore.
- **Auto-Accept**: Disabled (unavailable on Free tier).
- **Windows Integration**: Full access to System Tray, Start with Windows, Explorer context menu, SendTo, and native toasts.
- **Android Integration**: Full access to Share Sheet, Gallery scanner, and background receiving.

### Pro Tier ($14.99 USD One-Time Lifetime Purchase)
- **File Transfer**: Unlimited files per transfer, full folder hierarchies with preserved mtime.
- **File Size**: Unlimited file size (streamed in bounded 64 KB memory chunks).
- **Text Messaging**: Full-length messages up to 1 MB.
- **Paired Devices**: Unlimited paired devices in TrustStore.
- **Auto-Accept**: Available (opt-in toggle, default OFF; paired peers only).
- **Device Cap**: Valid for use on up to 3 personal devices owned by the license holder.

### Licensing Flow & Validation
- **Cryptographic Engine**: Ed25519 digital signature verification.
- **Public Key**: Vendor public key embedded in `core/src/identity/license.rs`.
- **Online Activation**: `POST https://beside-license-worker.khthisald.workers.dev/api/v1/activate` sends `{ license_key, device_fingerprint, device_name }` and receives a signed offline certificate.
- **Offline Activation**: Paste pre-signed JSON certificate directly into Beside. Zero internet access required.
- **Device Fingerprint Binding**: Certificates are bound to the local machine's SPKI fingerprint and cannot be transferred to unauthorized machines.

---

## 4. Outbound Network Endpoints & Privacy Invariants

Beside strictly confines its network communications to the following documented endpoints:

1. **Local Area Network (LAN) — Direct Peer-to-Peer**:
   - **Discovery**: Multicast UDP to `224.0.0.251:5353` (mDNS/DNS-SD `_beside._tcp.local.`). Advertises device name and truncated fingerprint.
   - **Data Transfer**: Direct TCP peer-to-peer on an ephemeral port over mutual TLS 1.3.
   - **Cloud Routing**: **Zero**. No relay servers, no TURN/STUN, no third-party servers. Data flows directly machine-to-machine.

2. **License Activation Server (Internet — User Triggered Only)**:
   - **Endpoint**: `https://beside-license-worker.khthisald.workers.dev/api/v1/activate`
   - **Trigger**: Only contacted when the user explicitly enters a Pro license key and taps "Activate".
   - **Payload**: JSON containing `{ license_key, device_fingerprint, device_name }`.
   - **Telemetry**: Zero telemetry, zero usage tracking, zero file metadata.

3. **Update Checker (Internet — GitHub REST API)**:
   - **Endpoint**: `https://api.github.com/repos/thisma-labs/beside/releases/latest`
   - **Trigger**: Automatic background check (at most once every 24 hours) or when the user taps "Check now" in Settings. Can be completely disabled via "Check for updates automatically" toggle.
   - **Headers**: Standard HTTP `GET` with `User-Agent: Beside-Update-Client/<version>` and `If-None-Match: <etag>`.
   - **Payload**: Zero personal data, zero device IDs, zero analytics.
   - **Asset Downloads**: `https://github.com/thisma-labs/beside/releases/download/<tag>/<asset>`. Downloads to temporary `.part` file, verifies SHA-256 hash against `SHA256SUMS.txt`, and notifies the user before opening installer or APK.

---

## 5. Performance Invariants & Benchmark Honesty

- **Memory Safety**: Streaming uses a bounded buffer (`DEFAULT_CHUNK_SIZE = 64 KB`). Whole files are **never** buffered in RAM.
- **Transfer Throughput**:
  - Controlled by local Wi-Fi router capability and device NIC bandwidth.
  - **No invented benchmark numbers**: Specific throughput numbers (such as "80 MB/s" or "10x faster than AirDrop") are **unverified** on physical test benches in this repository and must **NOT** be claimed in marketing or documentation.
  - Verifiable claim: *"Direct peer-to-peer over local Wi-Fi at local network speed without cloud hops or server throttling."*

---

## 6. Official Distribution Assets

Artifacts generated by `node scripts/release.js package` for release `0.1.0`:

- **Windows Setup Installer**: `Beside-Setup-v0.1.0-x64.exe` (SHA-256 in `SHA256SUMS.txt`)
- **Windows Portable ZIP**: `Beside-v0.1.0-Windows-x64.zip` (SHA-256 in `SHA256SUMS.txt`)
- **Android Standalone APK**: `Beside-v0.1.0-Android-arm64.apk` (SHA-256 in `SHA256SUMS.txt`)
- **Checksums**: `SHA256SUMS.txt`

### App Store Status
- **Microsoft Store**: NOT RELEASED (coming soon).
- **Google Play Store**: NOT RELEASED (coming soon).
- **F-Droid / Flatpak**: NOT RELEASED.

---

## 7. "Do Not Claim" List (Marketing & Documentation Prohibitions)

The following claims are contradicted by code and must never appear in Beside website, marketing, or public docs:

1. ❌ **Do NOT claim**: *"Zero internet access under all circumstances."*
   - *Truth*: Core file transfer and offline certificate activation are 100% offline; however, the GitHub update checker and online license activation worker require internet access when used.
2. ❌ **Do NOT claim**: *"No network calls except LAN and license server."*
   - *Truth*: The update checker queries `api.github.com` and downloads from `github.com` unless disabled in Settings.
3. ❌ **Do NOT claim**: *"Windows 11 modern top-level context menu."*
   - *Truth*: Beside provides the classic Windows Explorer context menu and `SendTo` shortcut. Windows 11 sparse package integration was evaluated and reverted.
4. ❌ **Do NOT claim**: *"Available on Google Play and Microsoft Store."*
   - *Truth*: Beside is distributed via GitHub Releases, Gumroad, itch.io, and direct APK/Setup downloads. App stores are planned for future milestones.
5. ❌ **Do NOT claim**: Specific unverified speed numbers (e.g. "90 MB/s", "100 MB/s", "faster than Nearby Share").
   - *Truth*: Only claim wire-speed local LAN transfer with zero cloud throttling.
6. ❌ **Do NOT claim**: *"End-to-end encrypted across the cloud."*
   - *Truth*: Beside does not touch the cloud; it is direct peer-to-peer local TLS 1.3.
