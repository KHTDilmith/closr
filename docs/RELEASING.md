# Beside — Two-Repository Platform Release Playbook & Operations Manual

This document is the authoritative engineering playbook for creating, signing, validating, distributing, and rolling back Beside releases across **Windows** and **Android**.

---

## 1. Architecture: Two Dedicated Public Support Repositories

Beside separates customer-facing documentation, release feeds, and binary distribution into **two independent public support repositories** (containing documentation, release feeds, and assets only; zero private source code):

1. **Windows Support & Distribution Repository**:
   - **Repository**: [`thisma-labs/beside-windows-support`](https://github.com/thisma-labs/beside-windows-support)
   - **Tag Format**: `windows-vX.Y.Z` (e.g. `windows-v0.2.0`)
   - **Release Feed**: `releases/windows/latest.json` and `history.json`
   - **GitHub Pages Origin**: `https://thisma-labs.github.io/beside-windows-support`
   - **Contents**: Inno Setup installer, portable ZIP archive, Windows support hub, Defender Firewall guide, SmartScreen verification.

2. **Android Support & Distribution Repository**:
   - **Repository**: [`thisma-labs/beside-android-support`](https://github.com/thisma-labs/beside-android-support)
   - **Tag Format**: `android-vX.Y.Z` (e.g. `android-v0.2.0`)
   - **Release Feed**: `releases/android/latest.json` and `history.json`
   - **GitHub Pages Origin**: `https://thisma-labs.github.io/beside-android-support`
   - **Contents**: Signed release APK (`arm64-v8a`), Android support hub, manual sideloading guide, MIUI/HyperOS/One UI battery optimization guide.

3. **Single Source of Truth Per Platform**:
   - Windows manifests, feeds, and installer scripts are generated from `release-manifests/windows.json`.
   - Android manifests, feeds, and Gradle versions are generated from `release-manifests/android.json`.
   - Local/CI configuration overrides are driven by `release.config.example.json` (or `release.config.json`).

4. **Strict Client Isolation**:
   - The Windows client update service queries **ONLY** the Windows endpoints:
     - Primary: `/api/v1/releases/windows/latest` (Worker proxy)
     - Secondary: `https://thisma-labs.github.io/beside-windows-support/releases/windows/latest.json`
   - The Android client update service queries **ONLY** the Android endpoints:
     - Primary: `/api/v1/releases/android/latest` (Worker proxy)
     - Secondary: `https://thisma-labs.github.io/beside-android-support/releases/android/latest.json`
   - No client ever queries the other platform's repository, the legacy repository, or `api.github.com`.

5. **Cloudflare Worker Edge Proxy Mapping**:
   The Cloudflare Worker proxy maps incoming requests dynamically to their respective repository origins:
   - `platform === 'windows'` -> `https://thisma-labs.github.io/beside-windows-support`
   - `platform === 'android'` -> `https://thisma-labs.github.io/beside-android-support`
   - Edge Cache TTL: 300 seconds (`Cache-Control: public, max-age=300`).

---

## 2. Canonical Shared Legal Pages (Why & Where)

### Location
Shared legal policies are hosted canonically on the **Beside Product Website & Cloudflare Worker**:
- **Privacy Policy**: `https://beside-license-worker.khthisald.workers.dev/privacy` (alias: `/legal/privacy`)
- **Terms of Service**: `https://beside-license-worker.khthisald.workers.dev/terms` (alias: `/legal/terms`)
- **Refund Policy**: `https://beside-license-worker.khthisald.workers.dev/refunds` (alias: `/legal/refunds`)

### Rationale
1. **Single Source of Legal Truth**: Privacy policies, terms of service, and storefront refund rules govern Thisma Labs as an organization and the Beside product as a whole. They are not platform-specific technical documentation.
2. **Zero Inconsistency & Drift**: Hosting legal agreements centrally prevents contractual drift between two separate repositories. When a refund window or privacy clause is updated, it updates in ONE place for all customers.
3. **Clean Separation of Concerns**: The two GitHub repositories remain focused strictly on platform customer support and release binaries. Both support websites link directly to the authoritative legal URLs in their headers, footers, and documentation.

---

## 3. Cryptographic Feed Signing & Key Management

Feed signing guarantees that update notifications cannot be tampered with or replayed.

### Canonical JSON Specification (RFC 8785 / JCS)
Both the Node.js signer (`scripts/sign-feed.js`) and Dart verifiers adhere strictly to RFC 8785:
- Object keys sorted lexicographically by UTF-16 code units.
- Whitespace stripped outside string literals.
- Numbers rendered canonically.

### Key Generation & Storage Rules
> [!IMPORTANT]
> **Zero Key Material in Repositories**: Private key seeds must **NEVER** be committed to Git, stored in `.env` files inside repositories, printed in terminal logs, or shared in support channels.

Generate a new signing keypair:
```bash
node scripts/sign-feed.js keygen
```
Configure the resulting 32-byte public key hex in:
- `release.config.json` (or `release.config.example.json`)
- `release-manifests/windows.json` (under `signing.publicKeyHex`)
- `release-manifests/android.json` (under `signing.publicKeyHex`)
- `app_windows_redesign/lib/update/update_service.dart` (`_pinnedPublicKeyHex`)
- `app_android/lib/update/update_service.dart` (`_pinnedPublicKeyHex`)

### Fail-Closed Validation
- In production release mode, builds and check-release **refuse to proceed** if public key slots are empty or contain placeholder strings (`*_PLACEHOLDER`).
- Only `--unsigned-test` permits empty keys, automatically generating `dist/NON-RELEASABLE.txt` to prevent publishing test artifacts.

---

## 4. The Bridge Release Playbook (`v0.2.0`)

Existing shipped clients (`v0.1.0` and `v0.1.1`) poll `https://api.github.com/repos/thisma-labs/beside/releases/latest` in the legacy repository (`thisma-labs/beside`).

### Publishing Steps (In the OLD Repo `thisma-labs/beside`)
1. The bridge release is published by the **FOUNDER** in the **OLD repository** (`thisma-labs/beside`).
2. Tag: `v0.2.0` (Title: `Beside v0.2.0 — Platform Independence & Architecture Upgrade`).
3. Required Legacy Asset Filenames:
   - `Beside-Setup-v0.2.0-x64.exe`
   - `Beside-v0.2.0-Windows-x64.zip`
   - `Beside-v0.2.0-Android-arm64.apk`
   - `SHA256SUMS.txt`
4. The binaries and SHA-256 checksums are **100% bit-for-bit identical** to those published in the new support repositories.
5. Once users install `v0.2.0`, their applications permanently switch to the independent split feeds, decoupling them from the old repo.

---

## 5. Independent Platform Release Playbooks

### Step 1: Build & Finalize Binaries
```bash
# Windows Build & Finalize
node scripts/release.js bump windows minor
node scripts/build-windows.js
node scripts/release.js finalize windows
node scripts/sign-feed.js sign windows --key-env BESIDE_FEED_KEY_WINDOWS

# Android Build & Finalize
node scripts/release.js bump android minor
node scripts/build-android.js
node scripts/release.js finalize android
node scripts/sign-feed.js sign android --key-env BESIDE_FEED_KEY_ANDROID
```

### Step 2: Stage Support Repositories
```bash
# Packages feeds, assets, and support pages into dist/beside-windows-support and dist/beside-android-support
node scripts/prepare-release.js all
```

### Step 3: Run the Verification Gate
```bash
# Enforces zero old-repo references, zero cross-repo contamination, and SHA-256 match
node scripts/check-release.js --platform windows
node scripts/check-release.js --platform android

# Verifies all internal links across documentation and staged support sites
node scripts/check-links.js
```

### Step 4: Publish to Dedicated Support Repositories
1. **Windows Support Repo (`thisma-labs/beside-windows-support`)**:
   - Push staged contents of `dist/beside-windows-support/` to `main`.
   - Create release `windows-v0.2.0` attaching:
     - `Beside-Setup-v0.2.0-x64.exe`
     - `Beside-v0.2.0-Windows-x64.zip`
     - `SHA256SUMS.txt`
2. **Android Support Repo (`thisma-labs/beside-android-support`)**:
   - Push staged contents of `dist/beside-android-support/` to `main`.
   - Create release `android-v0.2.0` attaching:
     - `Beside-v0.2.0-Android-arm64.apk`
     - `SHA256SUMS.txt`

---

## 6. Android Sideloading & Data Continuity

All official Beside APKs are signed with Beside's persistent production keystore (SHA-256 digest `8475D93B2FC46C14247A77A466BCC86D495D9BD395684758E46DAF581BAEA29E`).
- **Sideloading Permission**: On Android 12 through Android 16, users must toggle "Allow from this source" when downloading the APK.
- **In-Place Upgrades**: Installing a newer release APK over an existing Beside install keeps all Keystore data, TrustStore paired devices (protected by app sandbox permissions), transfer history, and Beside Pro activations intact without uninstalling.
- **Battery & Multicast**: Guide users to set Battery Saver to "No restrictions" and enable Autostart on MIUI / HyperOS and One UI.

---

## 7. Rollback Playbook with 5-Minute Cache Delay

If a released build has critical defects:
```bash
node scripts/release.js rollback windows
# Or: node scripts/release.js rollback android
node scripts/sign-feed.js sign <platform> --key-env <KEY_ENV>
node scripts/prepare-release.js <platform>
```
> [!WARNING]
> **5-Minute Cloudflare Edge TTL**: The Cloudflare Worker caches release responses for 300 seconds (`max-age=300`). Edge nodes serve the previous version for up to 5 minutes after rollback unless purged via the Cloudflare Cache API.

---

## 8. Windows Defender SmartScreen Guidance

- Independent indie binaries initially lack Microsoft cloud reputation and trigger SmartScreen: *"Windows protected your PC"*.
- Users should verify the SHA-256 checksum in PowerShell via `Get-FileHash -Algorithm SHA256 Beside-Setup-v*.exe`.
- Click **"More info"** -> **"Run anyway"** to proceed. Inno Setup `AppId` is invariant: `{9B78B45B-25F1-4F29-B101-C992E364372D}`.

---

## 9. Old Repository Sunset Schedule

- **Cutover**: Publish bridge release `v0.2.0` in `thisma-labs/beside` and split releases in the two new support repositories.
- **Transition**: Old repository remains in read-only maintenance mode. Legacy clients discovering `v0.2.0` update seamlessly to the split feeds.
- **Archive**: Once the transition is complete, archive the old repository (`Settings → Archive`). Update README with a banner pointing to the new support repositories. Do not delete legacy releases or tags.
