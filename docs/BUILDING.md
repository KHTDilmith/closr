# Building Beside from Source

> **Quickstart Guide:** For a concise command cheat-sheet and rapid rebuild guide, see [docs/BUILD_GUIDE.md](BUILD_GUIDE.md).

Beside is engineered with a Flutter frontend (UI) and a memory-safe Rust core connected via `flutter_rust_bridge`. Production builds are automated using cross-platform Node.js runners and PowerShell wrappers in `scripts/`.

---

## 1. Prerequisites

### Windows Desktop Builds
- **Python**: Python 3.9+ (Standard library only; no pip dependencies required).
- **Rust Toolchain**: 1.80+ with target `x86_64-pc-windows-msvc`:
  ```powershell
  rustup target add x86_64-pc-windows-msvc
  ```
- **Flutter SDK**: Channel `stable` (3.24+).
- **Visual Studio**: Visual Studio Community 2022 with **Desktop development with C++** workload.
- **Inno Setup 6**: Inno Setup compiler (`ISCC.exe`) for compiling the Windows installer.
- **Windows 10 SDK**: Includes `signtool.exe` (optional, for Authenticode signing).

### Android Mobile Builds
- **Rust Toolchain**: 1.80+ with target `aarch64-linux-android`:
  ```powershell
  rustup target add aarch64-linux-android
  cargo install cargo-ndk
  ```
- **Android SDK & NDK**:
  - Android SDK Platform API 34+
  - Android NDK `28.2.13676358` (installed via Android Studio SDK Manager)
  - Android SDK Build-Tools 34+ (includes `apksigner` and `aapt2`)
- **Java**: JDK 17+ (e.g. bundled JBR from Android Studio).

---

## 2. Environment Variables & Code Signing

All secrets and credentials are read strictly from environment variables or gitignored configuration files. Never commit passwords or keystores.

| Environment Variable | Description | Platform |
| :--- | :--- | :--- |
| `INNO_SETUP_PATH` | *(Optional)* Custom directory or executable path to `ISCC.exe`. | Windows |
| `BESIDE_SIGN_PFX` | *(Optional)* Absolute path to `.pfx` Authenticode certificate for signing Windows binaries. | Windows |
| `BESIDE_SIGN_PASSWORD` | *(Optional)* Password for the `.pfx` Authenticode certificate. | Windows |
| `BESIDE_SIGN_THUMBPRINT`| *(Optional)* SHA-1 certificate thumbprint in Windows Certificate Store. | Windows |
| `ANDROID_HOME` | Absolute path to the Android SDK root (e.g., `%LOCALAPPDATA%\Android\sdk`). | Android |
| `JAVA_HOME` | Absolute path to JDK 17+ root directory. | Android |
| `BESIDE_KEYSTORE_PATH` | *(Optional)* Absolute path to the release signing keystore (`.jks` / `.keystore`). | Android |
| `BESIDE_KEYSTORE_PASSWORD`| *(Optional)* Password for the release keystore. | Android |
| `BESIDE_KEY_ALIAS` | *(Optional)* Key alias within the release keystore. | Android |
| `BESIDE_KEY_PASSWORD` | *(Optional)* Key password. | Android |

*Note: For Android, if environment variables are not set, the build script reads credentials from the gitignored file `app/android/key.properties`.*

---

## 3. Production Build Commands

Run from the repository root:

### Interactive Unified Build (Recommended)
Prompt-driven build for all platforms with automated version selection and checksum updates:
```powershell
node scripts/build.js
# Or in PowerShell:
.\scripts\build.ps1
```
*If `--version` is omitted, `build.js` prompts for the target version (keep current, bump patch, bump minor, bump major, or custom input) and target platform.*

### Windows Build Only (Beside.exe + Portable ZIP + Inno Setup Installer)
```powershell
node scripts/build-windows.js
# Or in PowerShell:
.\scripts\build-windows.ps1
```

### Android Build Only (Signed Release APK)
```powershell
node scripts/build-android.js
# Or in PowerShell:
.\scripts\build-android.ps1
```

### Common Flags
- `--dry-run`: Validate all preflight checks, versions, and toolchains without compiling or writing artifacts.
- `--unsigned-test`: Build release-optimized binaries without requiring official code-signing certificates.
- `--skip-clean`: Skip `flutter clean` for faster incremental rebuilds.
- `--skip-tests`: Skip `cargo test` and `flutter test` quality gates.
- `--version <X.Y.Z>`: Atomically bump or synchronize the version across manifests before compiling.
- `--verbose`: Show full compiler output from Cargo, Flutter, Inno Setup, and SignTool.

### Android-Specific Flags
- `--split-abi`: Build per-ABI APKs (`app-arm64-v8a-release.apk`) in addition to the release APK.
- `--aab`: Also compile an Android App Bundle (`.aab`) for Google Play.
- `--generate-keystore`: Helper that generates a fresh release keystore into `app/android/upload-keystore.jks` and writes `app/android/key.properties` if none exists.

---

## 4. Output Directories & Artifacts

All completed production outputs are placed in `release/<version>/` (which is gitignored):

```text
release/
└── <version>/
    ├── Beside-Setup-v<version>-x64.exe     # Inno Setup Windows installer
    ├── Beside-v<version>-Windows-x64.zip   # Windows portable zero-install ZIP
    ├── Beside-v<version>-Android-arm64.apk # Production signed Android release APK
    └── SHA256SUMS.txt                      # Merged SHA-256 digests for all artifacts
```

Debug symbol maps generated by Dart obfuscation (`--split-debug-info`) are saved separately in `release/symbols/<version>/` and excluded from distribution artifacts.
