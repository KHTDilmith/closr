<p align="center">
  <img src="../assets/logo.png" alt="Beside Logo" width="88" height="88">
</p>

<h1 align="center">Beside for Windows</h1>

<p align="center">
  <strong>Fast Private Together</strong><br>
  <em>Send it. It's there. — Direct local-first peer-to-peer file, folder, and text sharing between Windows and Android over Wi-Fi.<br>Mutual TLS 1.3, zero cloud, zero accounts, flat 64 KB RAM bounded streaming.</em>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Platform-Windows%2010%20%2F%2011%20x64-00A4EF?style=flat-square" alt="Windows x64">
  <img src="https://img.shields.io/badge/UI-Flutter%20Desktop-02569B?style=flat-square" alt="Flutter Desktop">
  <img src="https://img.shields.io/badge/Core-Rust%20(rustls%20%2B%20ring)-orange?style=flat-square" alt="Rust Core">
  <img src="https://img.shields.io/badge/Security-mTLS%201.3%20%2B%20DPAPI-22C55E?style=flat-square" alt="Security">
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="../assets/laptop-hero-opt.png">
    <source media="(prefers-color-scheme: light)" srcset="../assets/laptop-hero-light-opt.png">
    <img src="../assets/laptop-hero-opt.png" alt="Beside Windows Desktop Application running on Modern Laptop" width="850">
  </picture>
</p>

---

## Overview

This is the dedicated Windows-only Flutter application for Beside, designed strictly for desktop form factors (1280x720 default window). It features a 3-column architecture, deep operating system integration, and direct FFI binding to the pre-compiled Rust native core dynamic library (`rust_bridge.dll`).

---

## Desktop 3-Column UI Architecture

The Windows application avoids mobile compromises by utilizing a spacious, highly functional 3-column desktop layout:

### 1. Left Column — Device Identity & Quick Shortcuts
- **Local Identity**: Displays local device name ("Thisma-PC"), IP address, and connection state.
- **SPKI Fingerprint Copy Snippet**: Displays the device's Subject Public Key Info (SPKI) SHA-256 fingerprint with one-click clipboard copying.
- **Quick System Folder Shortcuts**: One-click filters for Windows system directories: Downloads (`Downloads/Beside`), Desktop, and Pictures.
- **Mutual TLS Reassurance**: Continuous visual indicator confirming strict TLS 1.3 session encryption.

### 2. Center Column — Concentric Orbit Radar & Frosted Dropzone
- **Concentric Radar & Multi-Select**: Visual radar canvas displaying live orbiting nearby peers detected via mDNS/DNS-SD. Beside Pro enables selecting multiple peers simultaneously for concurrent fanout transfers.
- **Frosted Drag-and-Drop Zone**: Direct drag-and-drop target zone accepting individual files, multi-file selections, or complete directory hierarchies directly from Windows Explorer.
- **Rapid Action Buttons**: Quick-access modal triggers for **Files**, **Folders**, and **Direct LAN Text Message**.

### 3. Right Column — Discovered Peers, Groups & Transfer Dock
- **Nearby Devices List & Device Groups**: Filter by device type (All, Windows PC, Android Phone, Android Tablet) and pairing status. Beside Pro adds a Device Groups tab for organizing and batch-dispatching to custom device groups.
- **Active Transfer Dock**: Real-time progress bars, transferred bytes, transfer speed in MB/s, and individual cancel controls per target peer.
- **60-Second Pending Queue**: Queue storing incoming transfer requests so requests are not lost when working in other desktop applications.

---

## Native Windows Operating System Integrations

| Feature | Win32 / WinRT Integration Details |
| :--- | :--- |
| **System Tray & Memory Tiers** | Minimizes to the taskbar notification area. Features Tier A (timer throttling) and Tier B (garbage collection and background working set trim) idle memory optimizations. The tray context menu allows pausing incoming transfers, toggling auto-accept, initiating transfers, or restoring the window. |
| **Windows Explorer Shell Menu** | Registers the classic Windows Explorer right-click context menu (***"Send with Beside"***). Selecting files or folders immediately opens Beside's target peer picker. |
| **SendTo Menu Shortcut** | Automatically registers in `shell:sendto` for fast keyboard navigation and shell dispatches. |
| **Interactive WinRT Toasts** | Desktop notifications with inline interactive buttons: **Accept**, **Decline**, **Copy text**, and **Open folder**. |
| **Single-Instance Mutex & Named Pipe IPC** | Prevents multiple application instances from opening. When files are dispatched via Explorer or command line, arguments are passed over a local named pipe to the running instance. |
| **Win32 File Reveal API** | On transfer completion, clicking "Open folder" invokes `SHOpenFolderAndSelectItems` to open File Explorer and highlight the transferred items. |
| **Windows DPAPI Vault** | Device identity private keys are encrypted at rest using the Windows Data Protection API (`CryptProtectData`) tied to current user logon credentials. |

---

## Architecture & Separation Guarantees

- **Zero Mobile Breakpoints**: Free of bottom navigation bars, mobile drawer sheets, or touch-first compromise layouts.
- **Standalone Runtime**: Runs completely independently via `flutter run -d windows` without dependencies on any mobile code.
- **Direct Rust Core Linkage**: Links directly with `../../target/release/rust_bridge.dll` or `../../target/debug/rust_bridge.dll`.

---

## Running & Building

### Prerequisites
- Windows 10 (version 1809+) or Windows 11 (64-bit x64)
- Flutter SDK (3.13.5+ with Dart 3)
- Visual Studio 2022 with *Desktop development with C++*

### Commands

```powershell
# 1. Install Flutter dependencies
flutter pub get

# 2. Run static analysis
flutter analyze

# 3. Run all Windows unit and widget tests
flutter test

# 4. Build debug Windows binary
flutter build windows --debug

# 5. Build release Windows binary
flutter build windows --release
```

Output binary: `build/windows/x64/runner/Release/Beside.exe` (or `Debug/Beside.exe`).
