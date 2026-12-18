<p align="center">
  <img src="../assets/logo.png" alt="Beside Logo" width="88" height="88">
</p>

<h1 align="center">Beside for Android</h1>

<p align="center">
  <strong>Fast Private Together</strong><br>
  <em>Send it. It's there. — Direct local-first peer-to-peer file, folder, and text sharing between Android and Windows over Wi-Fi.<br>Mutual TLS 1.3, zero cloud, zero accounts, flat 64 KB RAM bounded streaming.</em>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Platform-Android%208.0%2B%20(arm64--v8a)-3DDC84?style=flat-square" alt="Android arm64">
  <img src="https://img.shields.io/badge/UI-Flutter%20Mobile-02569B?style=flat-square" alt="Flutter Mobile">
  <img src="https://img.shields.io/badge/Core-Rust%20JNI%20(librust__bridge.so)-orange?style=flat-square" alt="Rust JNI">
  <img src="https://img.shields.io/badge/Security-mTLS%201.3%20%2B%20Keystore-22C55E?style=flat-square" alt="Security">
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="../assets/phone-hero-opt.png">
    <source media="(prefers-color-scheme: light)" srcset="../assets/phone-hero-light-opt.png">
    <img src="../assets/phone-hero-opt.png" alt="Beside Android Mobile Application running on Modern Smartphone" width="360">
  </picture>
</p>

---

## Overview

This is the dedicated Android-only Flutter application for Beside, designed strictly for mobile form factors (smartphones and tablets). It features fluid 4-tab mobile navigation, deep integration into Android system intents, and compiled native Rust core libraries (`librust_bridge.so`) packaged directly into `android/app/src/main/jniLibs/`.

---

## Mobile 4-Tab Navigation Architecture

The Android application is tailored for one-handed thumb reach and intuitive mobile flows:

### 1. Home Tab — Local Identity & Nearby Peers
- **Device Identity Card**: Displays local device name ("Pixel 8 Pro"), local IP address, and live mDNS multicast network status.
- **Nearby Device Cards & Multi-Select**: Visual peer cards showing device type (PC, Phone, Tablet), verified trust status, and one-tap **Send** or **Pair** actions. Beside Pro enables multi-peer selection chips and one-tap Device Group dispatch.
- **Quick Action Dock**: Bottom floating action bar allowing immediate selection of **Files**, **Folders**, or **Direct LAN Text Message**.

### 2. Activity Tab — Categorized Transfer History
- **Categorized Tabs**: Quick-filter transfer logs by **All**, **Files**, **Folders**, and **Messages**.
- **Folder Nesting & File Badges**: Detailed transfer entries showing file counts, total transferred bytes, transfer speeds, and timestamps.
- **Consolidated Multi-Device Entries**: Multi-recipient transfers consolidate into clean summary cards (`X/Y delivered`) with individual per-device status.
- **Direct Actions**: Tap any completed file to open with Android's default viewer or reveal in Android Files.

### 3. Trusted Devices Tab — Pinned Cryptographic Peers
- **Pinned Identity List**: Displays all peers with verified X.509 SPKI certificate fingerprints.
- **Device Groups Management**: Beside Pro allows creating, editing, and managing custom device groups for rapid multi-recipient dispatches.
- **Instant Revocation**: One-tap trust revocation to permanently remove peers from the local TrustStore.
- **Pairing Shortcuts**: Re-verify SAS codes or manage auto-accept permissions per device.

### 4. Settings Tab — System & Storage Preferences
- **Device Customization**: Customize broadcast device name and inspect local SPKI public key fingerprints.
- **Storage Access Framework (SAF)**: Native document tree URI selector to designate custom download folders (SD Card, Internal Storage, custom directories).
- **Theme Selection**: Dark theme default on Free; Beside Pro unlocks light mode and theme preferences.
- **Beside Pro Status**: License key input, device activation status, and auto-accept toggles.

---

## Android Native Operating System Integrations

| Feature | Android System Integration Details |
| :--- | :--- |
| **Android Share Sheet** | Fully implements `ACTION_SEND` and `ACTION_SEND_MULTIPLE`. Share pictures, videos, archives, or text directly from Google Photos, YouTube, or Files into Beside's outgoing queue. |
| **Gallery MediaScanner Auto-Scan** | When photo or video transfers complete, Beside invokes `MediaScannerConnection` to index files in Android's `MediaStore`, making them appear instantly in camera roll albums and Google Photos without a device restart. |
| **Foreground Transfer Service** | `BesideTransferService` maintains an ongoing notification during active transfers, ensuring Android does not kill the process when you switch apps or turn off the screen. |
| **Wi-Fi & Wake Locks** | Automatically acquires `WifiManager.MulticastLock` for mDNS discovery, and high-performance Wi-Fi & CPU WakeLocks during streaming to maintain wire speeds on battery-saving OEM roms. |
| **Storage Access Framework (SAF)** | Full support for scoped storage and persisted document tree URIs on Android 10, 11, 12, 13, and 14, allowing you to save received files directly to custom folders or SD cards. |
| **Android Keystore Encryption** | Device private identity keys are encrypted at rest inside the Android Keystore (`AES-256-GCM`) backed by hardware-isolated security modules (TEE / StrongBox). |
| **Intent Staging Sweeper** | Automatically purges orphaned share-intent staging directories older than 1 hour in `cacheDir` on app launch and transfer completion. |
| **SingleTask Launch Protection** | Hardened `singleTask` launch mode and affinity configuration prevents duplicate FlutterActivity or FlutterEngine instances when processing system share intents. |

---

## Architecture & Separation Guarantees

- **Zero Desktop Breakpoints**: Free of desktop 3-column layouts, Windows Explorer context menus, Win32 API calls, and system tray logic.
- **Independent Runtime**: Builds and runs independently via `flutter run -d android` without dependencies on any other project.
- **Pre-Compiled Native Rust Core**: Built for `arm64-v8a` and `x86_64` inside `android/app/src/main/jniLibs/`.

---

## Running & Building

### Prerequisites
- Android SDK (API 26+ through API 34/35) and JDK 17
- Flutter SDK (3.13.5+ with Dart 3)
- Android NDK r27b+ (`27.1.12297006`) and `cargo-ndk`
- Android physical device or emulator (`arm64-v8a`)

### Commands

```bash
# 1. Cross-compile native Rust libraries into jniLibs
cargo ndk -t arm64-v8a -o android/app/src/main/jniLibs build --release -p rust_bridge

# 2. Install Flutter dependencies
flutter pub get

# 3. Run static analysis
flutter analyze

# 4. Run all unit and widget tests
flutter test

# 5. Build debug APK
flutter build apk --debug

# 6. Build release APK for ARM64
flutter build apk --release --target-platform android-arm64 --split-per-abi
```

Output APK: `build/app/outputs/flutter-apk/app-arm64-v8a-release.apk` (or `app-debug.apk`).
