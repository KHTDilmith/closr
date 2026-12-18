# Beside Configuration, Constants & Hardcoded Values Audit

This document records the comprehensive audit of hardcoded values, configuration centralization, settings validation, and corrupted file resilience across Beside (Windows and Android).

---

## 1. Audit Summary & Centralization

Beside eliminates fragmented constants by establishing two synchronized layers of authoritative configuration:

1. **`release.json` (Root Specification)**:
   - **Version & Build**: `version` ("0.1.0"), `coreVersion` ("0.1.0"), `versionCode` (7).
   - **Application ID & Names**: `com.beside.app`, "Beside".
   - **GitHub Repository**: `owner: "thisma-labs"`, `repo: "beside"`, checksums asset `SHA256SUMS.txt`.
   - **Official Endpoints & Mirrors**: Website worker, Gumroad, itch.io, SourceForge.
   - **Commercial Pricing & Constraints**: Pro lifetime license ($14.99 USD), 3 devices.

2. **`app/lib/constants.dart` (Client Centralization)**:
   - Holds centralized free-tier limits, timeouts, buffer bounds, storage limits, and re-exports configuration from `app/lib/version.dart` (which is generated directly from `release.json`).

3. **`core/src/lib.rs` (Rust Core Protocol Invariants)**:
   - Centralizes wire protocol constants, packet size limits, chunk sizes, and streaming timeouts.

---

## 2. Inventory of Centralized Constants

| Category | Constant Name | Value | Defined In | Purpose |
| :--- | :--- | :--- | :--- | :--- |
| **Free Tier** | `freeMaxFileSizeBytes` | `1,048,576` (1 MB) | `BesideConstants` | Enforced file size limit for free users |
| **Free Tier** | `freeMaxFilesPerTransfer`| `1` | `BesideConstants` | Free tier single-file constraint |
| **Free Tier** | `freeMaxTextChars` | `40` | `BesideConstants` | Quick message length limit for free users |
| **Free Tier** | `freeMaxTrustedDevices` | `1` | `BesideConstants` | Paired device limit for free tier |
| **Timeouts** | `approvalTimeout` | `60s` | `BesideConstants` / `core` | Pending transfer request expiration window |
| **Timeouts** | `pairingWindowTimeout` | `60s` | `BesideConstants` / `core` | SAS pairing confirmation window |
| **Timeouts** | `handshakeTimeout` | `10s` | `BesideConstants` / `core` | Mutual TLS 1.3 handshake deadline |
| **Timeouts** | `updateCheckTimeout` | `10s` | `BesideConstants` | GitHub Releases API request timeout |
| **Timeouts** | `updatePeriodicInterval`| `24h` | `BesideConstants` | Max frequency for background update checks |
| **Timeouts** | `quickSendCoalesceDelay`| `220ms` | `BesideConstants` | Debounce window for Windows Shell / SendTo IPC |
| **Bounds** | `maxDeviceNameLength` | `64` | `BesideConstants` / `app_api` | Sanitized length cap for device names |
| **Bounds** | `maxControlMessageSizeBytes` | `4 MB` | `BesideConstants` / `core` | Accommodates 10,000-file batch manifests |
| **Bounds** | `maxManifestEntries` | `10,000` | `BesideConstants` / `core` | Upper bound on files in a batch transfer |
| **Bounds** | `maxTextSizeBytes` | `1 MB` | `BesideConstants` / `core` | Max text payload size over wire |
| **Bounds** | `maxTextPreviewChars` | `200` | `BesideConstants` / `app_api` | Single-line notification text preview cap |
| **Bounds** | `defaultChunkSizeBytes` | `64 KB` | `BesideConstants` / `core` | Streaming chunk buffer size |
| **Bounds** | `minDiskSpaceHeadroomBytes` | `10 MB` | `BesideConstants` / `core` | Free disk space buffer required to accept |
| **Bounds** | `maxHistoryItems` | `500` | `BesideConstants` | History retention limit before pruning |

---

## 3. Corrupted File Resilience & Fail-Safe Recovery

Beside never crashes when user state files are malformed, truncated, or tampered with:

### A. `settings.json` Recovery
- **Location**: `%USERPROFILE%\Documents\beside_config\settings.json` (Windows) / app-private storage (Android).
- **Behavior on Corruption**: Caught by `BesideState._loadSettings()`. The corrupted file is copied to `settings.json.corrupt.<timestamp>` for debugging, reset with safe defaults `{}` on disk, and memory state initializes to hardened defaults:
  - `autoAcceptTrusted = false`
  - `autoCopyReceivedText = false`
  - `hideMessagePreviews = false`
  - `checkUpdatesAutomatically = true`
  - `backgroundVisibility = false`
  - Default download folder restored.

### B. `history.json` Recovery
- **Location**: `history.json` in configuration directory.
- **Behavior on Corruption**: Caught by `BesideState._loadHistory()`. If the file is malformed JSON or the root element is not a JSON array, it is backed up to `history.json.corrupt.<timestamp>` and reset to `[]`.
- **Malformed Item Tolerance**: If individual history items are missing required fields or have corrupt attributes, they are cleanly skipped without aborting the loading of remaining valid entries.
- **Retention Pruning**: Bounded at `BesideConstants.maxHistoryItems` (500 entries) to prevent unbounded disk growth.

### C. `trust_store.json` Recovery
- **Location**: `trust_store.json` in configuration directory.
- **Behavior on Corruption**: Implemented in `core/src/identity/trust_store.rs`. If deserialization fails, Beside **fails closed**: the corrupt file is renamed to `trust_store.json.corrupt.<timestamp>`, and a clean, empty trust store is generated. Unpaired state guarantees that no unauthorized device gains access due to a damaged trust file.

---

## 4. Input Sanitization & Setting Validation on Load

1. **Device Name**:
   - Strips all ASCII control characters (`\x00` through `\x1F` and `\x7F`).
   - Unicode, emoji, and accented international characters are preserved safely.
   - Clamped to a maximum of 64 characters.
   - If empty or whitespace-only, safely falls back to platform default (`Windows PC` on Windows, `Android Phone` on Android).

2. **License Server URL**:
   - Must parse to a valid URI with `https://` (or `http://` for local testing).
   - Trailing slashes are stripped.
   - Invalid URIs automatically revert to `BesideConstants.defaultLicenseServerUrl`.

3. **Save Directory**:
   - Checked to ensure it is not a dangerous root or operating system path (e.g., `/`, `C:/`, `C:/Windows`).
   - If the directory does not exist, Beside attempts creation; if creation fails, it falls back to the system `Downloads/Beside` directory.

4. **Auto-Accept Hardening**:
   - Defaults to `false`.
   - Requires an active Pro license (`isPro == true`).
   - Requires the peer's SPKI fingerprint to be currently present and paired in `trust_store.json`.
   - Unpaired or unknown peers can never be auto-accepted.

---

## 5. Network & Interface Edge Cases

1. **Virtual & VPN Adapters (`core/src/net.rs`)**:
   - Interface enumeration sorts and prioritizes physical network interfaces (Wi-Fi, Ethernet).
   - Virtual adapters and VPNs (`vethernet`, `docker`, `wsl`, `vbox`, `vmnet`, `tailscale`, `wireguard`, `tun`, `tap`, `nord`, `zerotier`) are penalized with a higher sort key so they never usurp the primary LAN IP.

2. **Port Collisions**:
   - The TCP transfer listener binds to port `0` by default, delegating port allocation to the operating system's ephemeral port pool. This prevents "address already in use" errors when multiple instances or test harnesses run simultaneously.

3. **Available Disk Space**:
   - `core/src/file_io/mod.rs` queries OS free disk space (`GetDiskFreeSpaceExW` on Windows, `statvfs` on Unix/Android).
   - Incoming transfers fail closed if available disk space is less than incoming payload size plus `BesideConstants.minDiskSpaceHeadroomBytes` (10 MB).

---

## 6. What Stays Hard-Coded On Purpose and Why

Certain constants must remain hardcoded in source code for cryptographic, protocol, and architectural safety:

1. **TLS 1.3 ALPN Protocol Identifiers (`b"beside/1"`, `b"beside-pair/1"`)**:
   - Must be fixed wire identifiers so clients and servers running different versions reliably reject incompatible connections during the TLS handshake before processing any application data.
2. **Wire Protocol Version (`PROTOCOL_VERSION = 2`)**:
   - Hardcoded in `core/src/lib.rs` and sent in the initial handshake payload. Required to prevent version downgrade attacks.
3. **Cryptographic Primitives**:
   - `TLS 1.3` cipher suites (`TLS_AES_256_GCM_SHA384`, `TLS_CHACHA20_POLY1305_SHA256`).
   - Ed25519 for identity certificates and license verification.
   - X25519 for TLS ephemeral key exchange.
   - Constant-time equality checking for pairing commitments and SAS derivation.
   - Changing these dynamically would undermine cryptographic security guarantees.
4. **Vendor Public Key (`VENDOR_PUBLIC_KEY_HEX`)**:
   - Embedded in `core/src/identity/license.rs`. Required for offline license validation so users can activate Beside Pro on completely air-gapped or offline networks without calling home.
