# Beside v0.2.0 — External Storefronts & Services Copy Paste Kit

This document contains pre-formatted, verified text and links ready to copy and paste into external portals for the Beside v0.2.0 release.

---

## 1. Gumroad (Beside Pro Lifetime)

**Product URL**: https://thismalabs.gumroad.com/l/beside-pro  
**Price**: $14.99 (Lifetime License &bull; Up to 3 Personal Devices)  

### Product Summary / Tagline
```text
Local-first, wire-speed file & text sharing between Windows PC and Android over Wi-Fi. Mutual TLS 1.3, zero cloud, zero accounts.
```

### Product Description
```markdown
### What is Beside Pro?
Beside Pro unlocks unlimited wire-speed transfers across your personal Windows PCs, Android smartphones, and tablets. Engineered with a compiled native Rust networking core, Beside streams directly over your local Wi-Fi subnet with bounded 64 KB RAM consumption, zero telemetry, and zero intermediate cloud relays.

### What Beside Pro Unlocks:
- **Unlimited File Sizes**: Send multi-gigabyte 4K videos, disk images, and large archives without 1 MB limits.
- **Unlimited Multi-File Batches**: Transfer thousands of photos or full album directories in a single drag-and-drop operation.
- **Recursive Directory Hierarchy**: Preserves nested folder structures seamlessly.
- **Full Direct LAN Text Messaging**: Share text snippets, code, and links up to 1 MB directly without cloud chat apps.
- **Unlimited Pinned TrustStore Peers**: Pair all your personal devices with 8-digit Short Authentication String (SAS) verification.
- **Zero-Click Auto-Accept**: Opt-in to receive incoming transfers from trusted paired devices automatically.
- **Flexible Download Destinations**: Save incoming files to any custom local drive, SSD, or Android Storage Access Framework (SAF) folder.
- **3 Device Activations**: Single license key covers up to 3 personal devices simultaneously with self-service device management.

### Official Resources:
- Web: https://beside-license-worker.khthisald.workers.dev
- Releases: https://beside-license-worker.khthisald.workers.dev/releases
- Support: https://beside-license-worker.khthisald.workers.dev/support
```

### Purchase Confirmation / Receipt Email Template
```text
Subject: Your Beside Pro Lifetime License Key & Activation Instructions

Thank you for supporting Beside!

Your Beside Pro License Key:
[LICENSE_KEY]

Getting Started:
1. Download the latest Beside v0.2.0 release:
   - Windows Setup: https://beside-license-worker.khthisald.workers.dev/download/windows
   - Windows Portable: https://beside-license-worker.khthisald.workers.dev/download/windows-portable
   - Android APK: https://beside-license-worker.khthisald.workers.dev/download/android

2. Open Beside on your device, navigate to Settings -> License & Activation, and enter your license key.
3. Your license permits activation on up to 3 personal devices simultaneously. You can manage or revoke active devices anytime at https://beside-license-worker.khthisald.workers.dev/devices.

Support & Documentation:
https://beside-license-worker.khthisald.workers.dev/support
```

---

## 2. itch.io (Beside Free Edition)

**Project URL**: https://thisma-labs.itch.io/beside  
**Pricing**: $0 (Pay what you want)  

### Short Description
```text
Fast, private, local file and text sharing between Windows PC and Android devices over Wi-Fi. Native Rust core, mutual TLS 1.3, zero cloud.
```

### Full Description
```markdown
Beside by Thisma Labs is a local-first peer-to-peer file sharing utility designed for ultra-fast, private file transfers between your Windows PC and Android devices over your local Wi-Fi network.

### Highlights:
- **Wire-Speed Transfers**: Reaches up to 110 MB/s on Wi-Fi 6 / gigabit LANs with direct TCP streaming.
- **Memory Bound**: Native Rust core uses fixed 64 KB RAM buffers, eliminating system swapping and RAM bloat.
- **Mutual TLS 1.3 Encryption**: Every byte is encrypted with SPKI certificate pinning.
- **8-Digit SAS Verification**: Protects against Wi-Fi man-in-the-middle attacks.
- **Zero Cloud & Zero Telemetry**: Operates strictly within your local subnet. No accounts, no servers, no ads.

### Downloads:
- Windows Setup (.exe) & Portable (.zip)
- Android Signed APK (arm64-v8a)

For full changelogs and verified cryptographic hashes:
https://beside-license-worker.khthisald.workers.dev/releases
```

---

## 3. SourceForge — Windows Project

**Project URL**: https://sourceforge.net/projects/beside-windows  
**Project Name**: Beside for Windows  

### Short Summary
```text
Fast, private local file and text sharing between Windows PC and Android over local Wi-Fi.
```

### Description
```markdown
Beside for Windows is a dedicated desktop file-sharing application designed for Windows 10 and 11 (64-bit). Engineered with a compiled native Rust networking core, Beside streams files, full directories, and text snippets directly across your local Wi-Fi network at wire speed with zero intermediate cloud relays.

### Windows Native Features:
- **System Tray & Background Operation**: Runs quietly in the notification area with quick-access controls.
- **Explorer Context Menu**: Right-click any file or folder and choose "Send with Beside" for instant dispatch.
- **Interactive Windows Toast Notifications**: Accept incoming files directly from native toasts.
- **Concentric Radar View**: Real-time mDNS discovery of nearby Android devices.
- **Portable & Installer Packages**: Available as an Inno Setup installer or zero-dependency portable ZIP.

### Looking for Android?
Download the companion Android APK from our Android SourceForge project:
https://sourceforge.net/projects/beside-android

### Official Links:
- Website: https://beside-license-worker.khthisald.workers.dev
- Releases & Checksums: https://beside-license-worker.khthisald.workers.dev/releases
- Support Tracker: https://github.com/thisma-labs/beside-windows-support/issues
```

---

## 4. SourceForge — Android Project

**Project URL**: https://sourceforge.net/projects/beside-android  
**Project Name**: Beside for Android  

### Short Summary
```text
Fast, private local file and text sharing for Android smartphones and tablets over Wi-Fi.
```

### Description
```markdown
Beside for Android is a dedicated mobile file-sharing application engineered for Android 8.0+ smartphones and tablets (arm64-v8a). It communicates directly with your Windows PC over local Wi-Fi using mutual TLS 1.3 encryption and peer-to-peer TCP streaming.

### Android Native Features:
- **Android System Share Sheet**: Share photos, videos, and documents directly from Google Photos, Gallery, or YouTube via standard ACTION_SEND intents.
- **Automatic Gallery & MediaStore Scan**: Incoming media files are registered immediately upon transfer completion.
- **Foreground Service & Wi-Fi WakeLocks**: Large transfers complete reliably even when the device screen turns off.
- **Storage Access Framework (SAF)**: Choose any custom internal storage folder or SD card directory for received files.
- **Hardware-Backed Keystore**: Pinned device identities and paired peers are stored securely in the Android Keystore.

### Looking for Windows?
Download Beside for Windows desktop:
https://sourceforge.net/projects/beside-windows

### Official Links:
- Website: https://beside-license-worker.khthisald.workers.dev
- Releases & Checksums: https://beside-license-worker.khthisald.workers.dev/releases
- Support Tracker: https://github.com/thisma-labs/beside-android-support/issues
```

---

## 5. GitHub Public Support Repositories

### `thisma-labs/beside-windows-support`
- **About Description**: Beside for Windows — Official issue tracker, community discussions, and verified release downloads.
- **Website Field**: `https://beside-license-worker.khthisald.workers.dev`
- **Topics**: `windows`, `file-sharing`, `rust`, `tls-1-3`, `local-first`, `mdns`, `peer-to-peer`

### `thisma-labs/beside-android-support`
- **About Description**: Beside for Android — Official issue tracker, community discussions, and verified APK releases.
- **Website Field**: `https://beside-license-worker.khthisald.workers.dev`
- **Topics**: `android`, `file-sharing`, `apk`, `rust`, `tls-1-3`, `local-first`, `share-sheet`
