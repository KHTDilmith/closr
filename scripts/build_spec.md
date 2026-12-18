# Beside Build Automation Port Specification

## 1. Overview
Beside build automation was originally written in Python (`scripts/build.py`, `scripts/build_windows.py`, `scripts/build_android.py`).
Because Python is unavailable in the execution environment, all build orchestration is ported to Node.js (with PowerShell wrappers).
This document specifies every step, CLI flag, environment variable, preflight check, and output for both Windows and Android builds.

> **Status of Original Python Scripts**: Untouched and preserved. Because Python is not installed, executing the Python originals is marked as **UNVERIFIED**. The Node.js and PowerShell ports are the active and verified implementations.

---

## 2. Command-Line Flags Specification

### Master Runner (`scripts/build.js` / `scripts/build.ps1`)
| Flag | Type | Description | Default |
|------|------|-------------|---------|
| `--target=<platform>` | String (`all`, `windows`, `android`) | Target platform to build | Interactive prompt if TTY, else `all` |
| `--version=<semver>` | String (e.g. `0.2.0`) | Release version to set before building | Current platform version |
| `--unsigned-test` | Flag | Permits empty signing keys/keystore, marks build non-releasable | `false` (fails closed if keys missing) |
| `--skip-clean` | Flag | Skips `flutter clean` and cache wipes | `false` |
| `--skip-tests` | Flag | Skips cargo tests, flutter analyze, and flutter tests | `false` |
| `--split-abi` | Flag | (Android only) Builds per-ABI split APKs | `false` |
| `--aab` | Flag | (Android only) Builds Android App Bundle (.aab) | `false` |
| `--dry-run` | Flag | Prints commands without executing | `false` |
| `--verbose` | Flag | Displays full compiler and tool outputs | `false` |

### Windows Builder (`scripts/build-windows.js` / `scripts/build-windows.ps1`)
| Flag | Type | Description | Default |
|------|------|-------------|---------|
| `--version=<semver>` | String | Version to set across Windows manifests | Current `release-manifests/windows.json` version |
| `--unsigned-test` | Flag | Allows build without Authenticode certificate or feed key | `false` (fails closed) |
| `--skip-clean` | Flag | Skips `flutter clean` | `false` |
| `--skip-tests` | Flag | Skips Rust workspace tests and Flutter unit tests | `false` |
| `--dry-run` | Flag | Prints steps without execution | `false` |
| `--verbose` | Flag | Full tool output | `false` |

### Android Builder (`scripts/build-android.js` / `scripts/build-android.ps1`)
| Flag | Type | Description | Default |
|------|------|-------------|---------|
| `--version=<semver>` | String | Version to set across Android manifests | Current `release-manifests/android.json` version |
| `--unsigned-test` | Flag | Allows build without release keystore or feed key | `false` (fails closed) |
| `--skip-clean` | Flag | Skips `flutter clean` | `false` |
| `--skip-tests` | Flag | Skips Rust workspace tests and Flutter unit tests | `false` |
| `--split-abi` | Flag | Builds per-ABI split APKs | `false` |
| `--aab` | Flag | Compiles Android App Bundle (.aab) | `false` |
| `--dry-run` | Flag | Prints steps without execution | `false` |
| `--verbose` | Flag | Full tool output | `false` |

---

## 3. Environment Variables Specification

| Variable | Target Platform | Description | Fallback / Default |
|----------|-----------------|-------------|--------------------|
| `FLUTTER_ROOT` / `FLUTTER_HOME` | All | Path to Flutter SDK root | PATH lookup (`flutter.bat` / `flutter`) |
| `INNO_SETUP_PATH` | Windows | Directory containing `ISCC.exe` | `%LOCALAPPDATA%\Programs\Inno Setup 6\ISCC.exe`, `C:\Program Files (x86)\Inno Setup 6\ISCC.exe` |
| `BESIDE_SIGN_PFX` | Windows | Path to PFX certificate for Authenticode signing | Optional (unsigned if missing, requires `--unsigned-test`) |
| `BESIDE_SIGN_PASSWORD` | Windows | Password for PFX certificate | Masked in logs if present |
| `BESIDE_SIGN_THUMBPRINT` | Windows | Certificate store SHA-1 thumbprint | Optional |
| `ANDROID_HOME` / `ANDROID_SDK_ROOT` | Android | Path to Android SDK | `%LOCALAPPDATA%\Android\Sdk` |
| `JAVA_HOME` | Android | Path to JDK 17+ | Android Studio JBR (`C:\Softwares\Android\Android Studio\jbr` or standard path) |
| `BESIDE_KEYSTORE_PATH` | Android | Path to production release keystore | `app_android/android/key.properties` `storeFile` |

---

## 4. Execution Step Specification

### Windows Build Pipeline (`scripts/build-windows.js`)
1. **Preflight Directory Guard**:
   - Check that `app-windows/` exists. If missing, fail immediately:
     `ERROR: Active Windows application directory 'app-windows' not found.`
2. **Process Cleanliness**:
   - Terminate running `Beside.exe` or `app.exe` via `taskkill /F /IM Beside.exe` to unlock binaries.
3. **Fail-Closed Signing Validation**:
   - Inspect `feedSigning.primaryPublicKeyHex` in `release-manifests/windows.json` and Authenticode configuration.
   - If keys/certificates are absent and `--unsigned-test` is not passed, abort with exit code 1.
   - If `--unsigned-test` is passed, display `[NON-RELEASABLE BUILD - UNSIGNED TEST]` warning banner.
4. **Toolchain Audits**:
   - Verify Flutter (`flutter.bat`), Dart (`dart.bat`), Cargo (`cargo.exe`).
   - Verify rustup target `x86_64-pc-windows-msvc` is installed.
   - Locate Inno Setup 6 compiler `ISCC.exe`.
   - Locate SignTool `signtool.exe` (optional for unsigned test builds).
5. **Quality Gates & Clean** (unless `--skip-clean` / `--skip-tests`):
   - `flutter clean` & `flutter pub get` in `app-windows/`.
   - `cargo test --package beside-core --package rust_bridge --release` (or `cargo test --workspace`).
   - `flutter analyze` in `app-windows/`.
   - `flutter test` in `app-windows/`.
6. **Compilations**:
   - `cargo build --package beside-core --package rust_bridge --release`.
   - `flutter build windows --release --obfuscate --split-debug-info=release/symbols/<version>/windows` in `app-windows/`.
   - Assert `Beside.exe` exists in `app-windows/build/windows/x64/runner/Release/`.
   - Remove any stray `app.exe`.
7. **Staging & Packaging**:
   - Stage release files into `build/stage_windows`:
     - `Beside.exe`
     - DLLs (`*.dll`)
     - `native_assets.json` (if present)
     - `data/` directory (filtering out `.pdb`, `.ilk`, `.exp`, `.lib`, `.log`, `.dart`, `.rs`, `.cpp`, `.cc`, `.h`, `app.exe`, `log.txt`, `.env*`)
     - `public-repo/LICENSE` as `LICENSE.txt`
     - `public-repo/README.md`
   - Sign staged binaries with `signtool.exe` if certificates provided.
   - Package portable ZIP: `Beside-v<version>-Windows-x64.zip` using `tar.exe` / `ZipFile`.
   - Compile installer: `Beside-Setup-v<version>-x64.exe` using `ISCC.exe`.
   - Sign installer executable if certificates provided.
8. **Verification & Smoke Test**:
   - Audit ZIP contents (confirm `Beside.exe` present, forbidden files absent).
   - Smoke test staged `Beside.exe --minimized` (starts cleanly without crash, terminated after ~2s).
   - Compute SHA-256 for ZIP and Installer.
   - Output artifacts to `dist/windows/` (mirrored to `dist/` and `release/<version>/windows/`).
   - Write `dist/windows/SHA256SUMS.txt`.
   - Update `release-manifests/windows.json` artifacts metadata (sizeBytes, sizeDisplay, sha256).
   - Run `node scripts/check-release.js windows` (with `--unsigned-test` forwarded).

### Android Build Pipeline (`scripts/build-android.js`)
1. **Preflight Directory Guard**:
   - Check that `app-android/` exists. If missing, fail immediately:
     `ERROR: Active Android application directory 'app-android' not found.`
2. **Fail-Closed Signing Validation**:
   - Check `app-android/android/key.properties` and `feedSigning.primaryPublicKeyHex` in `release-manifests/android.json`.
   - If keystore/keys are missing and `--unsigned-test` is not passed, abort with exit code 1.
   - If `--unsigned-test` is passed, display `[NON-RELEASABLE BUILD - UNSIGNED TEST]` warning banner.
3. **Toolchain & SDK Audits**:
   - Verify Flutter (`flutter.bat`), Android SDK, Java JDK 17+ (`java.exe`), build-tools (`apksigner.bat`, `aapt2.exe`).
   - Verify rustup target `aarch64-linux-android` is installed.
4. **Quality Gates & Clean** (unless `--skip-clean` / `--skip-tests`):
   - `flutter clean` & `flutter pub get` in `app-android/`.
   - `cargo test --workspace`.
   - `flutter analyze` in `app-android/`.
   - `flutter test` in `app-android/`.
5. **Compilations**:
   - Set environment variables: `ANDROID_HOME`, `ANDROID_SDK_ROOT`, `JAVA_HOME`.
   - `flutter build apk --release --target-platform android-arm64 --obfuscate --split-debug-info=release/symbols/<version>/android` in `app-android/`.
   - If `--split-abi`: `--split-per-abi`.
   - If `--aab`: `flutter build appbundle --release ...`.
6. **Integrity & Badging Audit**:
   - Locate built APK (`app-arm64-v8a-release.apk` or `app-release.apk`).
   - Verify certificate with `apksigner verify --print-certs`. If not `--unsigned-test`, reject debug certificates.
   - Audit badging with `aapt2 dump badging`: reject `application-debuggable`, reject forbidden permissions (`REQUEST_INSTALL_PACKAGES`, `MANAGE_EXTERNAL_STORAGE`, etc.).
7. **Staging & Checksums**:
   - Copy APK to `dist/android/Beside-v<version>-Android-arm64.apk` (mirrored to `dist/` and `release/<version>/android/`).
   - Compute SHA-256 for APK.
   - Write `dist/android/SHA256SUMS.txt`.
   - Update `release-manifests/android.json` artifacts metadata (sizeBytes, sizeDisplay, sha256).
   - Run `node scripts/check-release.js android` (with `--unsigned-test` forwarded).

---

## 5. Artifacts and Output Layout

```
dist/
├── windows/
│   ├── Beside-Setup-v<version>-x64.exe
│   ├── Beside-v<version>-Windows-x64.zip
│   └── SHA256SUMS.txt
├── android/
│   ├── Beside-v<version>-Android-arm64.apk
│   └── SHA256SUMS.txt
├── Beside-Setup-v<version>-x64.exe (bridge/compat mirror)
├── Beside-v<version>-Windows-x64.zip (bridge/compat mirror)
├── Beside-v<version>-Android-arm64.apk (bridge/compat mirror)
└── SHA256SUMS.txt (unified mirror)
```
