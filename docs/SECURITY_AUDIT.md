# Beside — Comprehensive Security Audit Report (`docs/SECURITY_AUDIT.md`)

**Audit Date:** 2026-10-24  
**Scope:** Flutter UI (`app/`), Rust Core (`core/`), FFI Bridge (`rust_bridge/`), CLI (`cli/`), Windows Native Runner (`app/windows/runner/`), Android Native Host (`app/android/`), In-App Update Checker (`app/lib/update/`), Installer & Packaging (`packaging/windows/beside.iss`, `scripts/`), Web & License Server (`web/`), and Git commit history.

---

## 1. Executive Summary & Audit Findings Table

All **Critical**, **High**, and **Medium** findings identified during the audit have been remediated in code and covered by automated unit/integration tests and post-build release checks (`scripts/check-release.js`).

| ID | Category | Severity | Location (`file:line`) | Finding Description | Status | Remediation / Verification |
|---|---|---|---|---|---|---|
| **SEC-01** | Windows Shell / Command Execution | **Medium** | `app/lib/platform/platform_service.dart:648-695`, `app/windows/runner/flutter_window.cpp:378-416` | `revealFileInFolder` and `openUrl` previously spawned `explorer.exe` with `/select,<path>` or URL arguments from Dart. | **Fixed** | Replaced with native Win32 `ILCreateFromPathW` + `SHOpenFolderAndSelectItems` (zero command-line string concatenation) and `ShellExecuteW` after strict `https://` & control-character validation in both Dart and C++. |
| **SEC-02** | Windows DLL Search Order (CWE-427) | **Medium** | `app/windows/runner/main.cpp:13-17` | `wWinMain` did not call `SetDllDirectoryW(L"")` or `SetDefaultDllDirectories` prior to initialization, leaving process startup potentially exposed to CWD DLL preloading if launched from an untrusted directory. | **Fixed** | Added `::SetDllDirectoryW(L"")` and `::SetDefaultDllDirectories(LOAD_LIBRARY_SEARCH_APPLICATION_DIR \| LOAD_LIBRARY_SEARCH_SYSTEM32 \| LOAD_LIBRARY_SEARCH_USER_DIRS)` at the entry of `wWinMain`. |
| **SEC-03** | Crypto / Constant-Time Verification | **Medium** | `core/src/transfer/pairing.rs:78-87`, `core/src/file_io/writer.rs:69-82`, `core/src/transport/verifier.rs:39-47,120-128`, `core/src/identity/license.rs:82-92` | Pairing nonce commitments, file SHA-256 digests, pinned SPKI fingerprints, and license fingerprint bindings were compared using standard string equality (`==` / `eq_ignore_ascii_case`) rather than constant-time slice comparison. | **Fixed** | Replaced all four comparisons with `ring::constant_time::verify_slices_are_equal`. |
| **SEC-04** | Android Network Security & Release Build | **Medium** | `app/android/app/src/main/AndroidManifest.xml:12-20`, `app/android/app/src/main/res/xml/network_security_config.xml`, `app/android/app/build.gradle.kts:60-68` | Android manifest did not explicitly declare `android:usesCleartextTraffic="false"` or `android:networkSecurityConfig="@xml/network_security_config"`, and `MainActivity.kt` `openUrl` handler did not re-validate `https://` scheme on the native side. | **Fixed** | Added `network_security_config.xml` (`cleartextTrafficPermitted="false"`), set `android:usesCleartextTraffic="false"` in `AndroidManifest.xml`, enforced `https://` check in `MainActivity.kt`, and explicitly set `isDebuggable = false` in `buildTypes.release`. |
| **SEC-05** | License Worker Auth & Error Sanitization | **Medium** | `web/src/index.ts:70-106,549-585` | `/api/v1/admin/issue` compared `Authorization: Bearer <ADMIN_API_TOKEN>` with `!==`, 500 responses returned raw `err.message` strings, and HTML pages lacked `Content-Security-Policy` / `X-Frame-Options` / `X-Content-Type-Options`. | **Fixed** | Implemented `constantTimeEqual` for Bearer token verification, sanitized 500 error responses to return `{ error: 'Internal server error' }`, and added `htmlResponse` with strict security headers (`CSP`, `X-Frame-Options: DENY`, `X-Content-Type-Options: nosniff`, `Referrer-Policy`). |
| **SEC-06** | Update Checker & Release Notes Security | **Medium** | `app/lib/update/update_service.dart:194-352`, `app/lib/screens/release_notes_sheet.dart:118-245` | In-app update checker and Markdown release notes renderer must defend against untrusted redirect hosts, path traversal in asset filenames, tampered binaries, raw HTML/script injection, and tracking pixels. | **Fixed** | Enforced strict HTTPS host allow-list (`api.github.com`, `github.com`, `objects.githubusercontent.com`, `release-assets.githubusercontent.com`), manual redirect validation per hop, filename sanitization, mandatory `SHA256SUMS.txt` verification before renaming `.part`, HTML/script/image stripping in Markdown, and confirmation dialog for non-allowlisted links. |
| **SEC-07** | Packaging & Personal Path Hygiene | **Low** | `app/windows/CMakeLists.txt:104-125`, `packaging/windows/beside.iss:62-95`, `docs/distribution/**`, `scripts/check-release.js:385-395` | Legacy `app.exe` and `log.txt` lingered in `Release/` from an earlier binary rename, and several documentation files contained local developer paths. | **Fixed** | Removed stale `app.exe`/`log.txt` automatically in CMake, `release.js`, and Inno Setup `[InstallDelete]`; stripped developer paths from tracked docs; added automated post-build checks in `scripts/check-release.js`. |
| **SEC-08** | Local Untracked Batch Key File | **Info** | `dist/BESIDE_PRO_BATCH_KEYS_25.txt` (gitignored) | A local file containing pre-generated storefront batch keys exists inside the gitignored `dist/` folder on the developer machine. | **Accepted risk / Needs user action** | `dist/` is gitignored and never committed; `scripts/release.js` only packages and uploads the 3 explicit binary artifacts + `SHA256SUMS.txt`. User may move `BESIDE_PRO_BATCH_KEYS_25.txt` to a password manager when convenient. |

---

## 2. Detailed Layer-by-Layer Verification

### 2.1 Secrets, Keys & Git History Scan
- **Working Tree & Tracked Files:** Scanned all tracked files via `scripts/check-release.js` and `git grep` for private keys (`PRIVATE KEY`, `VENDOR_PRIVATE_KEY_SEED_HEX`, `ADMIN_API_TOKEN`, `.pem`, `.key`, `.pfx`, `.jks`, `key.properties`). Zero secrets or private keys are present in tracked files.
- **Git Commit History (`git log -p -S`):** Verified all commits from initial commit `f767c91` through `HEAD`. Only the 32-byte Ed25519 **public** key (`VENDOR_PUBLIC_KEY_BYTES`) and RFC 8032 test vector (`#[cfg(any(test, debug_assertions))]`) were ever committed (`core/src/identity/license.rs:12-22`). The production Ed25519 private seed is stored only in Cloudflare Worker Secrets and untracked `.env.production.local`.

### 2.2 Cryptography & Key Storage
- **CSPRNG Only:** All nonces and seeds use `ring::rand::SystemRandom` (`core/src/transfer/pairing.rs:38-44`, `core/src/identity/license.rs:173-179`).
- **Mutual TLS 1.3 & SPKI Pinning:** `rustls` is configured strictly with `rustls::version::TLS13` only (`core/src/transport/tls.rs`, `core/src/transport/pairing_tls.rs`). TLS 1.2 signature verification callbacks explicitly return `Err` (`core/src/transport/verifier.rs:50-59,125-135,221-230`).
- **Commit-Then-Reveal SAS Pairing:** Both peers exchange SHA-256 commitments (`SHA-256(nonce || fingerprint)`) before revealing 32-byte nonces (`core/src/transfer/pairing.rs:144-230`). The 8-digit SAS code is derived from TLS 1.3 Exported Keying Material (`EKM`) + sorted nonces using 64-bit reduction (`core/src/transfer/pairing.rs:90-109`) and is never sent over the network.
- **At-Rest Key Protection:** Device private keys are encrypted via Windows DPAPI (`CryptProtectData` / `CryptUnprotectData` in `core/src/identity/dpapi.rs`, saved as `device_key.enc`) on Windows and Android Keystore AES-256-GCM on Android (`core/src/identity/keystore.rs`). The local trust store (`trust_store.json`) is plain JSON protected by OS user file permissions (DACLs).
- **Zero Secret Logging:** Verified that private keys, SAS codes, license keys, and file/text contents are never written to logs.

### 2.3 Input Validation, Path Traversal & Bounded File I/O
- **Filename & Relative Path Sanitization (`core/src/file_io/sanitize.rs:18-223`):**
  - Rejects `..`, `.`, `/`, `\`, drive letters (`C:`), UNC paths, NUL/control characters (`0x00..0x1F`, `0x7F`), Unicode BiDi control characters (`U+202A..U+202E`, `U+2066..U+2069`), Windows forbidden characters (`< > : " | ? *`), trailing dots/spaces, components `> 255` UTF-8 bytes, and nesting depth `> 64`.
  - Rejects all Windows reserved device names (`CON`, `PRN`, `AUX`, `NUL`, `CONIN$`, `CONOUT$`, `CLOCK$`, `COM1..9`, `LPT1..9`, superscript `COM¹..³`, `LPT¹..³`), including space-padded or extension-suffixed stems (`CON .txt`).
  - Re-verifies containment under destination root via `joined.starts_with(root)` (`core/src/file_io/sanitize.rs:214-223`).
- **Storage Headroom & Bounded Streaming (`core/src/transfer/receiver.rs:178-260`, `core/src/file_io/writer.rs:17-109`):**
  - Verifies `available_storage_bytes >= file_size + 10 MB` before accepting a transfer.
  - Streams in bounded `64 KB` (`DEFAULT_CHUNK_SIZE`) chunks into `<filename>.<transfer_id>.part`.
  - Verifies full-file SHA-256 in constant time before flushing, syncing, and atomically renaming with collision-safe auto-renaming (`file (1).ext` in `core/src/file_io/rename.rs`). Deletes `.part` immediately on hash mismatch, cancellation, stall timeout, or drop.

### 2.4 Network Security & DoS Protection
- **LAN-Only Binding (`core/src/net.rs:60-145`):** Binds only to `127.0.0.1` (`BindMode::Loopback`) or RFC 1918 site-local IPv4 (`10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16` in `BindMode::Lan`). Never binds `0.0.0.0` or public WAN interfaces.
- **Pre-Allocation Frame Size Limit (`core/src/protocol/frame.rs:18-29`):** Control frames check `length == 0 || length > MAX_CONTROL_MESSAGE_SIZE (64 KB)` before allocating memory.
- **Timeouts & Rate Limiting:** Control reads time out after `10 s` (`CONTROL_READ_TIMEOUT_SECS`); stalled data streams time out after `15 s` (`STALLED_STREAM_TIMEOUT_SECS`). `PairingWindow` (`core/src/transfer/rate_limit.rs:11-72`) enforces a 60-second window and atomically allows only 1 connection attempt (`compare_exchange`).
- **mDNS TXT Privacy (`core/src/discovery/mod.rs:105-115`):** TXT records advertise only `name`, `fp` (public SPKI SHA-256), `v` (protocol version `1`), and `pair` (`true`/`false`).

### 2.5 Windows Native Security
- **Single-Instance Mutex & Named Pipe ACLs (`app/windows/runner/main.cpp:27-44`, `app/windows/runner/flutter_window.cpp:645-705`):**
  - Mutex (`Local\Beside_SingleInstance_Mutex_<UserSID>`) and Named Pipe (`\\.\pipe\Beside_IPC_<UserSID>`) apply an explicit SDDL DACL `D:P(A;;GA;;;<UserSID>)` granting access strictly to the current Windows user SID.
  - Named pipe is created with `PIPE_TYPE_MESSAGE | PIPE_READMODE_MESSAGE | PIPE_WAIT | PIPE_REJECT_REMOTE_CLIENTS` and caps incoming IPC payload reads at `64 KB`.
- **Registry Quoting (`app/windows/runner/flutter_window.cpp:855-920`, `packaging/windows/beside.iss:45-60`):**
  - Startup registry value quotes executable path: `"<exe_path>" --minimized`.
  - Explorer context menu command quotes both executable and `%1`: `"<exe_path>" "%1"`.

### 2.6 Android Native Security
- **Component Exposure (`app/android/app/src/main/AndroidManifest.xml:18-66`):**
  - `FileProvider` and `BesideForegroundService` are `android:exported="false"`.
  - `MainActivity` is `android:exported="true"` for `MAIN`/`LAUNCHER` and `ACTION_SEND`/`ACTION_SEND_MULTIPLE`.
- **Share Sheet Content URI Validation (`app/android/app/src/main/kotlin/com/beside/app/MainActivity.kt:430-560`):**
  - Rejects `file://` URIs and any URI resolving inside the app's private directories (`dataDir`, `filesDir`, `cacheDir`, `codeCacheDir`, `noBackupFilesDir`) so external intents cannot exfiltrate `device_key.enc`, `trust_store.json`, or `pro_license.json`.
  - Enforces `FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY` check to prevent re-triggering shared intents from Recents.
- **Cleartext & Release Hardening:**
  - `network_security_config.xml` sets `cleartextTrafficPermitted="false"`.
  - `build.gradle.kts` enables R8 code shrinking (`isMinifyEnabled = true`), resource shrinking (`isShrinkResources = true`), and `isDebuggable = false` in release builds.

### 2.7 Dependency Audit
- **Flutter / Dart (`app/pubspec.yaml`):** Direct dependencies are minimal and actively maintained (`flutter_rust_bridge: 2.11.1`, `file_selector: ^1.0.3`, `path_provider: ^2.1.5`, `http: ^1.6.0`, `crypto: ^3.0.7`, `flutter_markdown_plus: ^1.0.3`, `markdown: ^7.3.0`). Note: `flutter_markdown` (discontinued) was avoided in favor of `flutter_markdown_plus`.
- **Rust (`Cargo.toml`):** Uses established cryptography and networking crates (`rustls 0.23`, `ring 0.17`, `rcgen 0.13`, `sha2 0.10`, `tokio 1`, `mdns-sd 0.11`, `serde_json 1`).
- **Web & License Server (`web/package.json`):** Zero runtime npm dependencies (uses native Cloudflare Worker WebCrypto `crypto.subtle` Ed25519 and D1 bindings; `wrangler` and `typescript` are devDependencies only).
