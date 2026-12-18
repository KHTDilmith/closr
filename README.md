<p align="center">
  <img src="assets/logo.png" alt="Closr Logo" width="88" height="88">
</p>

<h1 align="center">Closr</h1>

<p align="center">
  <strong>Fast Private Together</strong><br>
  <em>Send it. It's there. — Direct local-first peer-to-peer file, folder, and text sharing between Windows PC and Android over local Wi-Fi.<br>Mutual TLS 1.3, zero cloud servers, zero accounts, flat 64 KB RAM bounded streaming.</em>
</p>

<p align="center">
  <a href="https://beside-license-worker.khthisald.workers.dev"><img src="https://img.shields.io/badge/Official%20Website-beside.app-22C55E?style=flat-square" alt="Website"></a>
  <a href="https://github.com/TyranoxHQ/closr/releases/latest"><img src="https://img.shields.io/badge/Release-v0.3.1-22C55E?style=flat-square" alt="Latest Release"></a>
  <img src="https://img.shields.io/badge/Dev-v0.3.0-blue?style=flat-square" alt="Development Version">
  <img src="https://img.shields.io/badge/Windows-10%20%2F%2011%20(x64)-00A4EF?style=flat-square" alt="Windows x64">
  <img src="https://img.shields.io/badge/Android-8.0%2B%20(arm64--v8a)-3DDC84?style=flat-square" alt="Android arm64">
  <img src="https://img.shields.io/badge/Security-mTLS%201.3%20%2B%20SPKI%20Pinning-22C55E?style=flat-square" alt="Security">
  <img src="https://img.shields.io/badge/Core-Rust%20(rustls%20%2B%20ring)-orange?style=flat-square" alt="Rust Core">
  <img src="https://img.shields.io/badge/UI-Flutter%20Desktop%20%26%20Mobile-02569B?style=flat-square" alt="Flutter">
  <a href="https://thismalabs.gumroad.com/l/beside-pro"><img src="https://img.shields.io/badge/Closr%20Pro-%2414.99%20Lifetime-pink?style=flat-square" alt="Gumroad Pro"></a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/beside-duo-hero.png">
    <source media="(prefers-color-scheme: light)" srcset="assets/beside-duo-hero-light.png">
    <img src="assets/beside-duo-hero.png" alt="Closr Wire-Speed Local Peer Sharing on Windows Laptop and Android Smartphone mockups" width="900">
  </picture>
</p>

---

## Overview

**Closr** is a local-first peer-to-peer sharing application engineered for **Windows PC** and **Android** mobile devices. Built with a responsive Flutter user interface and a memory-safe, ultra-low-latency Rust native core (`rustls` + `ring` + `mdns-sd`), Closr streams data directly machine-to-machine across your local Wi-Fi network at native wire speed without intermediate buffering.

No cloud relays. No file size throttling. No tracking SDKs. No accounts to create.

---

## Visual Feature Showcase

### 1. Windows Desktop Application (3-Column Architecture)

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="mockups/windows/01-home-dark.png">
    <source media="(prefers-color-scheme: light)" srcset="mockups/windows/01-home-light.png">
    <img src="mockups/windows/01-home-dark.png" alt="Closr Windows 11 Desktop Application" width="820">
  </picture>
</p>

The Windows desktop application is custom-built for large widescreen desktop form factors (1280x720 default window) with zero mobile compromise:
- **Left Column — Identity & System Shortcuts**: Local device identity ("My-PC"), pinned SPKI fingerprint with one-click copy, quick system shortcuts (Downloads, Desktop, Pictures), and active Mutual TLS 1.3 status.
- **Center Column — Concentric Radar & Dropzone**: Live zero-configuration mDNS radar displaying orbiting nearby peers, a frosted drag-and-drop target zone, and rapid category shortcuts (Files, Folders, Clipboard Text).
- **Right Column — Discovered Peers & Transfer Queue**: Comprehensive list of detected local machines, active transfer progress docks, and a 60-second pending request queue for incoming transfers.

#### Deep Windows Native Integrations
- **Windows System Tray**: Minimizes cleanly to the taskbar notification area. The right-click tray menu allows you to pause receiving, toggle auto-accept, send files, or open settings. Optional first-run consent to start minimized with Windows.
- **File Explorer Context Menu**: Right-click any file or directory in Windows File Explorer and click **"Send with Closr"**. Dispatches immediately if 1 peer is online or presents a rapid target picker if multiple peers are active.
- **SendTo Shortcut**: Seamless integration into the classic Windows `shell:sendto` menu for quick keyboard navigation.
- **Interactive WinRT Toasts**: Native Windows desktop notifications with direct inline action buttons: **Accept**, **Decline**, **Copy text**, and **Open folder**. Includes an optional privacy toggle to hide message previews when screen sharing.
- **Win32 Shell File Reveal**: Automatically highlights received files inside File Explorer upon transfer completion (`SHOpenFolderAndSelectItems`).
- **Hardware DPAPI Encryption**: Device private identity keys are encrypted at rest using the Windows Data Protection API (DPAPI) tied to user logon credentials.

---

### 2. Android Mobile Application (4-Tab Navigation)

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="mockups/android/01-1-home-dark.png">
    <source media="(prefers-color-scheme: light)" srcset="mockups/android/01-1-home-light.png">
    <img src="mockups/android/01-1-home-dark.png" alt="Closr Android Mobile Application" width="380">
  </picture>
</p>

The Android application is designed specifically for smartphones and tablets (Android 8.0 Oreo through Android 14) with fluid touch ergonomics:
- **Home Tab**: Local device identity card, live network status indicator, nearby device cards with one-tap pair/send actions, and quick action buttons (Files, Folders, Direct Message).
- **Activity Tab**: Chronological transfer history with folder nesting, file size badges, and message log.
- **Trusted Devices Tab**: Pinned cryptographic identities with instant trust revocation and pairing shortcuts.
- **Settings Tab**: Device identity configuration, Storage Access Framework (SAF) download directory picker, theme preferences, and Pro license status.

#### Deep Android Native Integrations
- **Android System Share Sheet**: Share photos, videos, archives, or URLs directly from Google Photos, Files, or browsers into Closr's outgoing queue via standard `ACTION_SEND` and `ACTION_SEND_MULTIPLE` intents.
- **Gallery MediaScanner Auto-Scan**: Received photos and videos are automatically indexed via `MediaScannerConnection` on completion, appearing instantly in camera rolls and photo galleries without a device restart.
- **Foreground Transfer Service**: `BesideTransferService` maintains an ongoing notification during active transfers, ensuring Android does not kill the process when you switch apps or turn off the screen.
- **Wi-Fi & Wake Locks**: Automatically acquires `WifiManager.MulticastLock` for mDNS discovery, and high-performance Wi-Fi & CPU WakeLocks during streaming to maintain wire speeds on battery-saving OEM roms.
- **Storage Access Framework (SAF)**: Full document tree URI persistence for custom download folders on Android 10+.
- **Hardware Keystore Vault**: Device identity private keys are encrypted at rest inside the Android Keystore (AES-256-GCM) backed by hardware-isolated security modules (TEE / StrongBox).

---

### 3. Wire-Speed Streaming & Recursive Folder Trees

<p align="center">
  <img src="assets/beside-transfer-duo.png" alt="Closr live file transfer with progress on laptop and phone mockups" width="850">
</p>

- **Bounded 64 KB Memory Chunks**: Whether sharing a 2 KB configuration snippet or a 50 GB 4K video project, Closr streams data in strict 64 KB buffers directly to disk with live streaming SHA-256 validation. RAM consumption remains completely flat.
- **Recursive Directory Hierarchy**: Send entire folder trees with subfolder structures and original file modification timestamps preserved.
- **Collision Auto-Rename**: Never overwrites existing files. Incoming files with duplicate names are automatically suffixed (e.g. `document (1).pdf`).

---

### 4. Direct Machine-to-Machine Text & Clipboard Messaging

<p align="center">
  <img src="assets/beside-chat-duo.png" alt="Direct LAN text messaging and conversation view on Closr devices" width="850">
</p>

- **Zero-Cloud Snippets**: Send terminal commands, API keys, URLs, and clipboard notes directly machine-to-machine.
- **One-Tap Clipboard Copy**: Received messages display an instant copy button on Windows toasts and Android notifications.
- **Chronological Peer Activity**: Complete conversation history of sent and received snippets grouped by peer in the Activity tab.

---

### 5. Cryptographic Security & 8-Digit SAS Verification

<p align="center">
  <img src="assets/beside-security-duo.png" alt="Cryptographic 8-digit SAS pairing verification dialog on Closr devices" width="850">
</p>

- **Mutual TLS 1.3 Only**: Enforced via the memory-safe Rust library `rustls` with pinned X.509 Subject Public Key Info (SPKI) certificate fingerprints. Unpaired peers are rejected during the TLS handshake before reading metadata.
- **8-Digit SAS Verification**: Out-of-band Short Authentication String (SAS) numeric verification derived from TLS 1.3 Exported Keying Material (RFC 8446 / RFC 5705) using rejection sampling (zero modulo bias) to stop active Wi-Fi MITM attacks.
- **Hardware Key Storage**: Windows DPAPI and Android Keystore AES-256-GCM hardware key storage.

---

### 6. Simultaneous Multi-Device Sharing & Device Groups (Closr Pro)

- **Simultaneous Peer Fan-Out**: Select multiple paired devices simultaneously and dispatch files, folders, or clipboard notes concurrently over independent TLS 1.3 streams.
- **Local Device Groups**: Organize frequently paired devices into custom named groups (e.g., "Design Team", "Home Workstations"). Group configurations are stored locally in `device_groups.json` with zero cloud sync.
- **Offline Fault Tolerance**: When dispatching to a group, offline members are gracefully skipped with an informative summary (`X/Y delivered`) without stalling or blocking active peer transfers.
- **Independent Peer Controls**: Live multi-peer transfer sheet provides individual cancel and retry controls per target device.

---

## Free vs. Pro Feature Comparison

| Feature | Closr Free | Closr Pro ($14.99 USD Lifetime &bull; 3 Devices) |
| :--- | :---: | :---: |
| **Pricing** | Free Forever ($0) | $14.99 One-Time Lifetime Purchase |
| **Personal Devices Covered** | 1 Device | Up to 3 Personal Devices |
| **Max Outgoing File Size** | 1 MB per transfer | **Unlimited** (Bounded 64 KB RAM streaming) |
| **Batch Transfers & Folders** | 1 File per transfer | **Unlimited** files & full directory trees |
| **Direct LAN Text Messaging** | Up to 40 characters | **Full-length** messages up to 1 MB |
| **Paired Peers in TrustStore** | 1 Paired Peer | **Unlimited** Pinned Peers |
| **Simultaneous Multi-Device Sharing** | 1 Device at a time | **Simultaneous multi-device fanout** |
| **Device Groups** | 0 Groups | **Unlimited** custom device groups |
| **Zero-Click Auto-Accept** | Disabled | **Enabled** (Opt-in toggle for trusted peers) |
| **App Themes & Visual Accents** | Dark Theme default | **Dark & Light Themes + dynamic switching** |
| **Custom Download Directory** | Default Downloads/Closr | **Any Local Drive or SAF Folder** |
| **Receiving from Pro Senders** | **Unlimited & Free Forever** | **Unlimited & Free Forever** |
| **OS Integrations (Tray, Toasts, Share Sheet)** | **Full Access Included** | **Full Access Included** |

---

## System Requirements

- **Windows**: Windows 10 (version 1809+, build 17763+) or Windows 11 (64-bit x64 architecture).
- **Android**: Android 8.0 Oreo (API 26) through Android 14 (API 34), `arm64-v8a` architecture.
- **Local Network**: Both devices must be connected to the same local Wi-Fi subnet or mobile hotspot.

---

## Downloads & Verification (v0.2.0)

Download official signed release packages from [GitHub Releases](https://github.com/TyranoxHQ/closr/releases/latest), [SourceForge](https://sourceforge.net/projects/beside-app/files/latest/download), or the [Closr Website](https://beside-license-worker.khthisald.workers.dev):

| Platform / Package | Format | Size | Checksum (SHA-256) |
| :--- | :---: | :---: | :---: |
| **Windows Setup Installer** | `.exe` | 12.25 MB | `1f2f28b7e404519de9e5b836940315be26306a8b6f3c222762a6d67dc753ff8e` |
| **Windows Portable Archive** | `.zip` | 14.57 MB | `bca3db28d780790797a4123f157bca3587243c6f581a1388b24975ab6cb467d9` |
| **Android Signed Release APK** | `.apk` | 33.30 MB | `8867cc2d82309f42cfdad3b1779114dd64b1be5bac59e8549a0d163199858c06` |

### Verifying SHA-256 Checksums

#### On Windows (PowerShell):
```powershell
Get-FileHash -Algorithm SHA256 Closr-Setup-v0.2.0-x64.exe
# Expected: 1f2f28b7e404519de9e5b836940315be26306a8b6f3c222762a6d67dc753ff8e
```

#### On Android / Linux / macOS (Terminal):
```bash
sha256sum Closr-v0.2.0-Android-arm64.apk
# Expected: 8867cc2d82309f42cfdad3b1779114dd64b1be5bac59e8549a0d163199858c06
```

### Uninstallation

- **Windows**: Open **Windows Settings &rarr; Apps &rarr; Installed apps**, select **Closr**, and click **Uninstall**. The Inno Setup uninstaller cleanly unregisters the Explorer context menu, tray icons, and shortcut files.
- **Android**: Long-press the Closr app icon on your home screen or app drawer and tap **Uninstall**.

---

## Distribution Channels & Storefronts

- **Gumroad**: **Available Now** — Sole authorized storefront for [Closr Pro Lifetime Licenses ($14.99 USD)](https://thismalabs.gumroad.com/l/beside-pro).
- **itch.io**: **Available Now** — [Free Community Download ($0 / Optional Donation)](https://thisma-labs.itch.io/beside).
- **SourceForge**: **Available Now** — [Open Download Mirror](https://sourceforge.net/projects/beside-app/).
- **GitHub Releases & Direct Website**: **Available Now** — [Official GitHub Releases](https://github.com/TyranoxHQ/closr/releases/latest) and [Closr Website Direct Downloads](https://beside-license-worker.khthisald.workers.dev).
- **Microsoft Store**: *Coming Soon* (Packaging and developer verification in progress).
- **Google Play Store**: *Coming Soon* (Billing library integration in progress).

---

## Building from Source

### Prerequisites
- **Rust**: 1.75+ (`rustup default stable`)
- **Flutter SDK**: 3.13+ (`flutter --version`)
- **Windows Build**: Visual Studio 2022 with *Desktop development with C++*
- **Android Build**: Android SDK (API 26+, target API 34+), NDK r27b+ (`27.1.12297006`), and `cargo-ndk`

### 1. Build Rust FFI Bridge & Windows App
```powershell
# 1. Build the Rust FFI bridge
cargo build -p rust_bridge --release

# 2. Build the Flutter Windows Release bundle
cd app-windows
flutter pub get
flutter build windows --release
cd ..

# 3. Copy the Rust bridge DLL next to Closr.exe
Copy-Item target\release\rust_bridge.dll app-windows\build\windows\x64\runner\Release\ -Force

# 4. Launch Closr
.\app-windows\build\windows\x64\runner\Release\Closr.exe
```

### 2. Build Android APK
```powershell
# 1. Cross-compile native Rust libraries into jniLibs
cargo ndk -t arm64-v8a -o app-android/android/app/src/main/jniLibs build --release -p rust_bridge

# 2. Build Flutter release APK
cd app-android
flutter pub get
flutter build apk --release --target-platform android-arm64 --split-per-abi
cd ..
```

---

## Testing & Quality Assurance

```powershell
# Run all Rust core & bridge unit tests
cargo test --workspace

# Run Flutter Windows unit and widget tests
cd app-windows
flutter test
flutter analyze
cd ..

# Run Flutter Android unit and widget tests
cd app-android
flutter test
flutter analyze
cd ..

# Run automated release package and security integrity verification
node scripts/check-release.js
```

---

## Security & Privacy Policy

Closr enforces a strict zero-telemetry and fail-closed security architecture. Please see our [Security Policy (SECURITY.md)](SECURITY.md) and [Security Audit Summary (docs/SECURITY_AUDIT.md)](docs/SECURITY_AUDIT.md) for detailed threat models, cryptographic algorithms, and vulnerability disclosure policies.

---

## License

Closr is commercial software engineered by Tyranox. Source code is provided for auditability, verification, and personal compilation. Unauthorized redistribution, repackaging, or reselling is strictly prohibited. See [LICENSE](LICENSE) for terms.
