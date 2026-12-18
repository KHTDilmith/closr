# Beside Release QA & Manual Verification Checklist

*Authoritative release verification procedures for Beside v0.1.0 on physical hardware (Windows 10/11 and Android).*

---

## 1. Automated Build & Integrity Gate Results

| Automated Test Suite | Tool / Command | Result | Details |
| :--- | :--- | :---: | :--- |
| **Rust Workspace Tests** | `cargo test --workspace` | **PASS** | 132 tests passed (63 core + 5 bridge + 64 integration & proptests). |
| **Rust Compiler Lints** | `cargo clippy --workspace -- -D warnings` | **PASS** | 0 warnings, 0 errors. |
| **Rust Security Audit** | `cargo audit` | **PASS** | 204 dependencies scanned; 0 vulnerabilities found. |
| **Flutter Static Analysis** | `dart analyze app` | **PASS** | 0 issues found across entire Flutter codebase. |
| **Flutter Unit & Widget Tests** | `flutter test` | **PASS** | 90 tests passed across all test suites. |
| **Release Specification & Checksums** | `node scripts/check-release.js` | **PASS** | All versions, PE headers, packages, and SHA-256 hashes verified. |
| **Credential & Secret Scan** | `node scripts/check-release.js` | **PASS** | 351 tracked files scanned; 0 secrets or personal paths detected. |
| **Cloudflare Worker Dry-Run** | `npx wrangler deploy --dry-run` | **PASS** | Clean bundle (992 KiB / 673 KiB gzip). |

---

## 2. Windows 10 & 11 Manual Hardware Verification

Execute these test scenarios on a physical Windows machine:

### A. Fresh Installation & Setup
- [ ] **Windows 10 (Build 17763+)**: Run `Beside-Setup-v0.1.0-x64.exe`.
  - Confirm SmartScreen unknown-publisher prompt appears (normal for unsigned binaries; user clicks "More info" → "Run anyway").
  - Confirm Inno Setup default destination is `%LOCALAPPDATA%\Programs\Beside`.
  - Confirm desktop shortcut and Start Menu shortcuts are created.
  - Launch Beside; confirm Windows Defender Firewall prompt appears for Private network access.
- [ ] **Windows 11 (22H2 / 23H2 / 24H2)**: Run `Beside-Setup-v0.1.0-x64.exe`.
  - Confirm dark/light system theme integration matches OS mode.
  - Confirm DPI scaling is crisp across per-monitor scaling changes (100%, 125%, 150%).

### B. Upgrade Over Old Installation
- [ ] Install previous build (or mock old folder containing legacy `app.exe`).
- [ ] Run `Beside-Setup-v0.1.0-x64.exe` over existing directory.
- [ ] Confirm installer stops running Beside instances automatically (`CloseApplications=yes`).
- [ ] Confirm legacy `app.exe` is cleanly deleted and only `Beside.exe` remains.
- [ ] Confirm existing pairing store (`trust_store.json`) and settings are retained intact.

### C. System Tray & Close-to-Tray
- [ ] Click window close button `[X]`. Confirm Beside does not terminate; window hides to system tray.
- [ ] Confirm one-time Windows balloon notification informs user Beside is minimized to tray.
- [ ] Right-click tray icon; confirm tray menu options:
  - `Open Beside` (restores and brings window to foreground)
  - `Pause receiving` (stops TCP listener; incoming requests rejected)
  - `Auto-accept` (toggles auto-accept; requires Pro)
  - `Send files...` (opens system file picker)
  - `Settings` (opens Settings sheet directly)
  - `Quit Beside` (cleanly stops listener and exits)

### D. Start with Windows & Reboot
- [ ] In **Settings → General**, toggle ON **"Start with Windows"**.
- [ ] Confirm consent dialog appears and explains registry entry (`HKCU\Software\Microsoft\Windows\CurrentVersion\Run\Beside --minimized`).
- [ ] Reboot Windows PC. Confirm Beside launches silently in the background in system tray without opening main window.

### E. Interactive WinRT Toast Notifications
- [ ] Initiate incoming file transfer from Android device while Beside is in foreground:
  - Confirm toast notification appears with sender name, file count, and size.
  - Click **Accept** in toast → confirm file downloads and opens completion dialog.
- [ ] Initiate incoming transfer and click **Decline** in toast → confirm transfer cancels cleanly with zero partial files left.
- [ ] Initiate incoming text transfer → click **Copy** button in toast → confirm text is copied to Windows clipboard.
- [ ] Wait 60 seconds without responding → confirm toast expires and transfer moves to **Pending / Missed Requests** queue on Home screen.

### F. Explorer Context Menu ("Send with Beside") & SendTo
- [ ] Select 1 file in Windows Explorer → right-click → select **Send with Beside**:
  - With 0 paired devices online: confirm "No paired devices online" dialog.
  - With 1 paired device online: confirm Beside skips picker and sends immediately.
  - With 2+ paired devices online: confirm compact paired device picker appears.
- [ ] Select 5 files simultaneously → right-click → select **Send with Beside**:
  - Confirm 220ms coalescing aggregates all 5 files into a single batch transfer.
- [ ] Select a folder → right-click → select **Send with Beside**:
  - Confirm folder is staged and sent with recursive relative paths preserved.
- [ ] Select file → right-click → **Send to → Beside**:
  - Confirm identical behavior to context menu.

### G. Clean Uninstallation
- [ ] Open **Windows Settings → Apps → Installed apps → Beside → Uninstall**.
- [ ] Confirm Inno Setup uninstaller removes:
  - `%LOCALAPPDATA%\Programs\Beside`
  - Explorer context menu registry keys (`HKCU\Software\Classes\*\shell\Beside`, `Directory\shell\Beside`)
  - `SendTo\Beside.lnk` shortcut
  - Startup run key (`HKCU\Software\Microsoft\Windows\CurrentVersion\Run\Beside`)
- [ ] User data in `%USERPROFILE%\Documents\beside_config` is safely preserved or prompted.

---

## 3. Android Manual Hardware Verification

Execute these test scenarios on a physical Android phone or tablet:

### A. Standalone APK Installation & Permissions
- [ ] Transfer `Beside-v0.1.0-Android-arm64.apk` to Android device.
- [ ] Tap APK to install (confirm "Install unknown apps" permission prompt).
- [ ] Open Beside:
  - Confirm Android 13+ `POST_NOTIFICATIONS` permission prompt is displayed on first launch.
  - Confirm notification permission granted allows persistent transfer progress notifications.

### B. Android Share Sheet (`ACTION_SEND` / `ACTION_SEND_MULTIPLE`)
- [ ] Open Google Photos / Gallery → select 1 photo → tap **Share** → select **Beside**:
  - Confirm Beside opens and loads shared file cleanly.
  - Confirm recipient device picker appears (or sends directly if 1 paired peer is online).
- [ ] Open Gallery → select 3 photos → tap **Share** → select **Beside**:
  - On Free tier: confirm `ProUpgradeSheet` opens stating multi-file batch requires Pro.
  - With Pro unlocked: confirm all 3 photos stream to Windows PC.
- [ ] Open browser / Notes app → select text snippet → tap **Share** → select **Beside**:
  - Confirm text payload loads into Beside text sharing flow.
  - On Free tier: confirm text > 40 characters triggers Pro upgrade prompt.

### C. Android Gallery Media Scanner
- [ ] Send JPEG photo and MP4 video from Windows PC to Android phone.
- [ ] When transfer completes, open Android Google Photos / default Gallery.
- [ ] Confirm received photo and video appear at the top of the Gallery immediately without needing device reboot or manual file manager refresh.

### D. Android Background Receiving & Battery Optimization
- [ ] In Beside Android **Settings → Transfers**, toggle ON **"Keep listening when minimized"**.
- [ ] Confirm persistent foreground notification appears: *"Beside is active — Listening for transfers"*.
- [ ] Tap battery optimization helper link → confirm system prompt opens requesting to exempt Beside from aggressive OS battery restrictions.
- [ ] Put Beside in background and lock phone screen. Send file from PC → confirm incoming transfer alert sounds and wakes receiving flow.

---

## 4. Pairing & Cryptographic Trust Verification

- [ ] **First-time Pairing**:
  - Device A taps **Pair New Device**; Device B discovers Device A.
  - Confirm 8-digit SAS code displays identically on both screens within 60-second window.
  - Confirm both devices tap "Confirm Match" → devices save to TrustStore.
- [ ] **Unpaired Peer Protection**:
  - Attempt to send file from an unpaired device with Auto-Accept enabled on recipient.
  - Confirm transfer is NEVER auto-accepted and requires explicit interactive user confirmation.
- [ ] **Revocation**:
  - In Settings, tap "Revoke" on paired peer.
  - Immediately send file from revoked peer → confirm it is treated as untrusted and requires fresh pairing/approval.

---

## 5. Free vs Pro Gating Verification

- [ ] **Free Tier Limits**:
  - Send file > 1 MB on Free tier → confirm blocked with `ProUpgradeSheet`.
  - Send batch of 2+ files on Free tier → confirm blocked with `ProUpgradeSheet`.
  - Send folder on Free tier → confirm blocked with `ProUpgradeSheet`.
  - Send text message > 40 chars on Free tier → confirm blocked with `ProUpgradeSheet`.
  - Attempt to toggle Auto-Accept on Free tier → confirm switch stays OFF.
- [ ] **Pro License Activation (Online)**:
  - Enter valid license key → tap "Activate".
  - Confirm instant unlock of Pro features.
- [ ] **Pro License Activation (Offline Certificate)**:
  - Disconnect Wi-Fi/Internet completely.
  - Paste pre-signed Ed25519 JSON certificate into license dialog.
  - Confirm Pro features unlock 100% offline without network call.

---

## 6. Update Checker QA Verification

- [ ] **Check Now (Up to Date)**:
  - In Settings, tap **Check now**.
  - When running `v0.1.0` against `v0.1.0` release: confirm *"You're up to date (Version 0.1.0)"* message appears.
- [ ] **Update Available Flow**:
  - When newer release exists on GitHub: confirm "Update Available" dialog appears with release notes.
  - Confirm "View on GitHub" opens release in external browser.
  - Confirm "Remind me later" dismisses dialog for current session.
  - Confirm "Skip this version" remembers skipped version tag.
- [ ] **Secure Download Flow**:
  - Click "Download update" → confirm download progress bar.
  - Confirm SHA-256 hash is verified against `SHA256SUMS.txt`.
  - Confirm corrupted or mismatched download deletes `.part` immediately and alerts user.
- [ ] **Privacy Opt-Out**:
  - Toggle OFF **"Check for updates automatically"**.
  - Confirm zero network requests are made to `api.github.com` on app startup or periodic timer.
