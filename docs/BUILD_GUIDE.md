# Beside Release & Build Quick Guide

This guide explains how to compile, package, and verify production and test releases for **Beside** on Windows and Android using the modern Node.js and PowerShell build toolchain.

---

## 1. Overview & Toolchain

The build automation previously managed by legacy Python scripts (`build.py`, `build_windows.py`, `build_android.py`) has been migrated to a cross-platform **Node.js** engine with native **PowerShell (`.ps1`)** wrappers.

### Available Build Runners
- **Interactive Unified Runner**: `node scripts/build.js` (or `.\scripts\build.ps1`)
- **Windows Desktop Runner**: `node scripts/build-windows.js` (or `.\scripts\build-windows.ps1`)
- **Android Mobile Runner**: `node scripts/build-android.js` (or `.\scripts\build-android.ps1`)

---

## 2. Quickstart Build Commands

Run all commands from the repository root:

### A. Interactive Unified Build (Windows + Android)
Prompts for target selection and automated version bumping:
```powershell
node scripts/build.js
# Or in PowerShell:
.\scripts\build.ps1
```

### B. Windows Desktop Release
Generates the Inno Setup installer (`.exe`) and zero-install portable archive (`.zip`):
```powershell
node scripts/build-windows.js
# Or in PowerShell:
.\scripts\build-windows.ps1
```

### C. Android Mobile Release
Generates the production-optimized `arm64-v8a` APK:
```powershell
node scripts/build-android.js
# Or in PowerShell:
.\scripts\build-android.ps1
```

---

## 3. Version Bumping & Synchronization

Beside uses a single-source-of-truth versioning system driven by `release-manifests/windows.json`, `release-manifests/android.json`, and root `release.json`.

To bump the version across all manifests, Dart source files, `pubspec.yaml`, `build.gradle.kts`, and Inno Setup scripts in one step:

```powershell
# Bump and compile for both platforms
node scripts/build.js --version=0.2.1

# Bump Windows only
node scripts/build-windows.js --version=0.2.1

# Bump Android only
node scripts/build-android.js --version=0.2.1
```

---

## 4. Production Release vs Unsigned Test Mode

Beside enforces a strict **fail-closed signing policy**. If production signing keys or certificates are missing, the build stops immediately.

### Mode Comparison

| Mode | Command Flag | Keys Required | Use Case |
| :--- | :--- | :--- | :--- |
| **Real Production Release** | *(no special flag)* | **YES** (Authenticode + Android Keystore + Ed25519) | Official releases published to website, GitHub, or storefronts. |
| **Release-Optimized Test Build** | `--unsigned-test` | **NO** (Builds full release without keys) | Local testing, emulator runs, QA, or device sideloading. |

### Building Without Production Keys (`--unsigned-test`)
```powershell
# Build Windows without Authenticode
node scripts/build-windows.js --unsigned-test

# Build Android without release keystore
node scripts/build-android.js --unsigned-test

# Unified build without signing keys
node scripts/build.js --unsigned-test
```

---

## 5. Setting Up Production Signing Keys

For real production releases, configure your credentials:

### Windows Authenticode Signing
Set environment variables:
```powershell
$env:BESIDE_SIGN_PFX = "C:\path\to\certificate.pfx"
$env:BESIDE_SIGN_PASSWORD = "YourCertificatePassword"
# Or use Certificate Store thumbprint:
$env:BESIDE_SIGN_THUMBPRINT = "A1B2C3D4..."
```

### Android APK Keystore
Store credentials in `app-android/android/key.properties` (ignored by Git):
```properties
storePassword=YourKeystorePassword
keyPassword=YourKeyPassword
keyAlias=YourKeyAlias
storeFile=C:\\path\\to\\upload-keystore.jks
```

### Ed25519 Update Feed Signing
To generate new feed signing keys:
```powershell
node scripts/security/keygen-feed.js
```

---

## 6. Fast Development & Build Speed Flags

| Flag | Purpose |
| :--- | :--- |
| `--skip-tests` | Skips `cargo test` and `flutter test` suites for faster turnaround. |
| `--skip-clean` | Skips `flutter clean` to preserve incremental build caches. |
| `--dry-run` | Audits toolchains, prerequisites, and manifests without compiling. |
| `--split-abi` | *(Android)* Also generates split APKs for specific ABIs. |
| `--aab` | *(Android)* Compiles an Android App Bundle (`.aab`) for Google Play. |
| `--verbose` | Shows raw output from Cargo, Flutter, and Inno Setup. |

### Recommended Fast Rebuild Command
```powershell
# Rapid incremental Windows build:
node scripts/build-windows.js --unsigned-test --skip-tests --skip-clean

# Rapid incremental Android build:
node scripts/build-android.js --unsigned-test --skip-tests --skip-clean
```

---

## 7. Output Artifacts

All compiled deliverables and checksums are placed in `dist/`:

```
dist/
├── windows/
│   ├── Beside-Setup-v<version>-x64.exe     # Inno Setup Windows Installer
│   ├── Beside-v<version>-Windows-x64.zip   # Portable zero-install ZIP
│   └── SHA256SUMS.txt                      # Checksum manifest
│
└── android/
    ├── Beside-v<version>-Android-arm64.apk # Signed ARM64 APK
    └── SHA256SUMS.txt                      # Checksum manifest
```

---

## 8. Post-Build Integrity Audits

To audit your release packages, verify SHA-256 hashes, and scan for secret leaks or placeholder URLs:

```powershell
# Validate release readiness:
node scripts/check-release.js --unsigned-test

# Verify all documentation and support site links:
node scripts/check-links.js
```
