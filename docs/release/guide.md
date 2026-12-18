# Beside — Release & Distribution Guide

This document defines the standardized release process for Beside across all platforms, storefronts, and mirrors.

All versioning, filenames, SHA-256 checksums, and artifact sizes are driven from a **Single Source of Truth**: [`release.json`](../../release.json).

---

## 🛠️ Prerequisites & Tooling

Ensure the following tools are installed and available in your environment:

| Tool | Purpose | Default / Expected Path |
| :--- | :--- | :--- |
| **Node.js** (v18+) | Automation scripts (`release.js`, `check-release.js`) | Available in PATH (`node`) |
| **Flutter SDK** (v3.24+) | App compilation (Windows Runner + Android APK) | Available in PATH (`flutter`) |
| **Rust Toolchain** | Core protocol engine and `rust_bridge` | Available in PATH (`cargo`) |
| **Inno Setup 6** | Windows Setup Installer compiler | `%LOCALAPPDATA%\Programs\Inno Setup 6\ISCC.exe` |
| **Cloudflare Wrangler** | License server & website worker deployments | `web/node_modules/.bin/wrangler` |
| **Git** | Tagging and branch management | System Git / VS Git |

---

## 🚀 Release Workflow (4-Step Process)

### Step 1: Pre-Build Version Bump (Phase A)

Run the release automation script to bump the version. This updates [`release.json`](../../release.json) and programmatically synchronizes all downstream project manifests:
- `core/Cargo.toml`, `rust_bridge/Cargo.toml`, `cli/Cargo.toml`
- `app/pubspec.yaml` (increments `versionCode` by 1)
- `packaging/windows/beside.iss`
- `app/lib/version.dart`
- `web/src/release.ts`
- `public-repo/README.md` & `SECURITY.md`

```powershell
# Options: 'patch' (0.1.0 -> 0.1.1), 'minor' (0.1.0 -> 0.2.0), 'major' (0.1.0 -> 1.0.0), or explicit '0.2.1'
node scripts/release.js bump patch
```

> [!NOTE]
> To synchronize manifests to the current `release.json` without bumping version numbers, run:
> ```powershell
> node scripts/release.js sync
> ```

---

### Step 2: Build & Package Binaries into `dist/`

Compile production-optimized release binaries for Windows and Android, then run the repeatable packaging pipeline (`node scripts/release.js package`) which cleans any stale artifacts (`app.exe`, `*.pdb`, `*.log`), builds the portable ZIP from an allow-listed staging folder, compiles the Inno Setup installer, copies the Android APK, updates `release.json` and `dist/SHA256SUMS.txt`, and runs `scripts/check-release.js`:

```powershell
cd app
flutter build windows --release
flutter build apk --release --target-platform android-arm64 --split-per-abi
cd ..

node scripts/release.js package
```

---

### Step 3: Post-Build Finalize & CI Verification (Phase B)

#### 3.1 Finalize Release Artifacts
Once binaries are placed in `dist/`, calculate cryptographic SHA-256 digests and exact byte sizes:
```powershell
node scripts/release.js finalize
```
This updates:
1. `release.json` with exact sizes and hashes.
2. `dist/SHA256SUMS.txt` with formatted hashes.
3. `web/src/release.ts`.
4. `public-repo/README.md` and `public-repo/SECURITY.md` verification blocks.

#### 3.2 Run Release & Security Verification
Verify that zero hardcoded legacy versions exist, hashes match, `appId` matches `build.gradle.kts`, and no private secrets are tracked:
```powershell
node scripts/check-release.js
```
*Must output:* `All release checks PASSED successfully!`

---

### Step 4: Publish & Upload

#### 4.1 GitHub Public Repository (`thisma-labs/beside`)
1. Sync updated templates from `public-repo/` to your public repository clone:
   - `README.md`
   - `SECURITY.md`
   - `CHANGELOG.md`
2. Commit, push to `main`, and create a release tag:
   ```powershell
   git tag -a vX.Y.Z -m "Release vX.Y.Z"
   git push origin main --tags
   ```
3. Create a **GitHub Release** for `vX.Y.Z` and upload the 4 artifacts from `dist/`:
   - `Beside-Setup-vX.Y.Z-x64.exe`
   - `Beside-vX.Y.Z-Windows-x64.zip`
   - `Beside-vX.Y.Z-Android-arm64.apk`
   - `SHA256SUMS.txt`

#### 4.2 Cloudflare Worker & Official Website
Deploy the updated release metadata, `/api/v1/latest` endpoint, and stable `/download/*` redirects:
```powershell
cd web
npx wrangler deploy
cd ..
```
*Verify deployment:*
```powershell
curl -s https://beside-license-worker.khthisald.workers.dev/api/v1/latest
```

#### 4.3 Storefronts & Mirrors (Manual Uploads)

##### SourceForge (`beside-app`)
1. Navigate to **SourceForge > Beside > Files**.
2. Click **Add Folder** and name it `vX.Y.Z`.
3. Upload:
   - `Beside-Setup-vX.Y.Z-x64.exe`
   - `Beside-vX.Y.Z-Windows-x64.zip`
   - `Beside-vX.Y.Z-Android-arm64.apk`
   - `SHA256SUMS.txt`
4. Click the gear icon next to `Beside-Setup-vX.Y.Z-x64.exe` > select **Default download for: Windows**.
5. Click the gear icon next to `Beside-vX.Y.Z-Android-arm64.apk` > select **Default download for: Android**.

##### itch.io (`thisma-labs/beside`)
1. Go to your itch.io dashboard > **Edit Game**.
2. Under **Uploads**:
   - Upload `dist/Beside-Setup-vX.Y.Z-x64.exe` and check **Executable** + **Windows**.
   - Upload `dist/Beside-vX.Y.Z-Android-arm64.apk` and check **Android**.
3. Deactivate or delete older build files.
4. Save and publish changes.

##### Gumroad (`thismalabs/beside-pro`)
1. Go to **Gumroad > Products > Beside Pro > Content**.
2. Under downloadable files, replace the previous installer/zip with `Beside-Setup-vX.Y.Z-x64.exe` (or full package bundle).
3. Save changes.

---

## 🔒 Security & Safe Release Checklist

- [ ] **No private credentials in git**: Confirmed by `node scripts/check-release.js`.
- [ ] **Vendor Ed25519 seed untouched**: Private seed remains strictly in Cloudflare Worker secrets (`VENDOR_PRIVATE_KEY_SEED_HEX`), never in code.
- [ ] **Generated files marked**: All auto-generated files start with `GENERATED FROM release.json, DO NOT EDIT.`
- [ ] **Binary signatures / Checksums match**: Values in `dist/SHA256SUMS.txt` match `Get-FileHash -Algorithm SHA256 <file>` exactly.
- [ ] **Android `applicationId` preserved**: Matches `com.beside.app` in `build.gradle.kts`.
