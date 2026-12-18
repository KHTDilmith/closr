# Beside — Engineering & Documentation Progress

## Milestone M3 Docs Review Follow-Up: Firewall Rules, 100-File Context Menu Coalescing, Policy Audit & Partner Center Runbook (2026-11-17)

### Status: COMPLETE & VERIFIED (Awaiting Review)

### Scope & Structure:
- **Firewall Rules Extension**: Added `xmlns:desktop2` + `desktop2:Extension Category="windows.firewallRules"` (`desktop2:FirewallRules Executable="Beside.exe"`) in [AppxManifest.xml.template](packaging/windows-store/AppxManifest.xml.template) with inbound UDP `5353` (mDNS) and unrestricted inbound TCP (`61734` + ephemeral fallback), defaulting `Profile="__STORE_FIREWALL_PROFILE__"` to `"domainAndPrivate"` via `DEFAULT_FIREWALL_PROFILE` / `ALLOWED_FIREWALL_PROFILES` in [build_windows_store.py](scripts/build_windows_store.py).
- **Context Menu & 100-File Coalescing**: Added explicit `Extended="false"` on `<uap3:Verb Id="SendWithBeside">` (`MultiSelectModel="Player"`, `<uap10:FileType>*</uap10:FileType>`), updated `SendArgsToRunningInstance` in [utils.cpp](app-windows/windows/runner/utils.cpp) to a 15-second wall-clock retry loop, updated `StartIpcServer` in [flutter_window.cpp](app-windows/windows/runner/flutter_window.cpp) so `FILE_FLAG_FIRST_PIPE_INSTANCE` is only passed on initial pipe creation, and added a 100-file batch test in [pro_license_ui_test.dart](app-windows/test/pro_license_ui_test.dart).
- **Docs & Policy Audit**: Updated [STORE_PLAN.md](STORE_PLAN.md) (Sections `(c) 3`, `(c) 6`, `(f)` Microsoft Store Policies v7.20 updated Sept 15, 2026 / effective Oct 22, 2026), [STORE_TESTING.md](STORE_TESTING.md) (`VCLibs` `14.0.30704.0`, 100-item `Player` vs 15-item `Document` limits, Firewall clean-VM/Private/Public tests, $5.00 USD + promo/paid IAP), and rewrote [STORE_RELEASE.md](STORE_RELEASE.md) to match Partner Center pages and ready-to-paste certification notes.
- **Verification Summary**:
  - `cargo test --workspace` (default direct) & `--features beside-core/store,rust_bridge/store`: both `232 passed, 0 failed, 1 ignored` (`memory_benchmark_1gb::test_1gb_loopback_flat_memory`).
  - `app-windows`: `flutter analyze` `No issues found!`; `flutter test` `325 passed, 0 failed`.
  - `app-android`: `flutter analyze` `No issues found!`; `flutter test` `288 passed, 0 failed`.
  - Store MSIX smoke build (`scripts/build_windows_store.py --skip-clean --skip-tests --simulate pro`): `Beside-Store-Test-SimPro-v0.3.13.0-x64.msix` (`14.70 MB`, SHA-256 `f038c2205fd81a4cb17bcf74917bc333f047f13611551d8a1111595b35f13ba9`) & `.cer` (`786 B`), smoke test passed, `DO NOT UPLOAD` warning printed, `last_store_version.json` unchanged at `0.3.12.0`.
  - Direct-build parity (`scripts/build_windows.py --skip-clean --skip-tests`): `Beside-Setup-v0.3.0-x64.exe` (`13,029,710 B`, SHA-256 `11094b3a1fa1d669f48fe9deb0edbead927b06a5e721f06c2ef45c940a4fe5bf`), `Beside-v0.3.0-Windows-x64.zip` (`15,565,549 B`, SHA-256 `b8e1c11527f99a0c7a639ab8591f14332fb374087050b8e3c69ef7e044c01aae`; `25` entries, `0` added vs baseline, `23/25` identical sizes; `dartjni.dll` absent because JDK/`JNI` was not present during CMake configure).

## Milestone M3: Context Menu Docs, StartupTask Minimized Launch, Cold-Start Toast Queueing & Parity Audit (2026-11-16)

### Status: COMPLETE & VERIFIED (Awaiting Final Review)

### Scope & Structure:
- **Packaged StartupTask Minimized Sign-In & Cold-Start Toast Queueing**:
  - Added `IsPackagedStartupTaskActivation()` in [utils.h](app-windows/windows/runner/utils.h) / [utils.cpp](app-windows/windows/runner/utils.cpp) querying `Windows.ApplicationModel.AppInstance::GetActivatedEventArgs()` (`ActivationKind_StartupTask`), and updated [main.cpp](app-windows/windows/runner/main.cpp) to set `start_minimized = true` and append `--minimized` when activated via Windows StartupTask.
  - Updated [flutter_window.cpp](app-windows/windows/runner/flutter_window.cpp) so `InitStartupTaskQueue` and `store_license_manager_.Initialize(...)` run only when `IsPackaged()`, and cold-start toast queueing (`if (!dart_ready_for_ipc_ || !window_channel_)`) + the post-`getInitialCommandLineArgs` `HandlePendingToastActivations()` drain run strictly inside `if (IsPackaged())` so Direct unpackaged behavior stays identical to baseline.
- **Simulate Hardening & Zero Worker/Updater Traffic Defense-in-Depth**:
  - Updated [constants.dart](app-windows/lib/constants.dart) (`isStoreSimulateEnabled` compile-time bool) and [store_license_service.dart](app-windows/lib/platform/store_license_service.dart) (`resolveEffectiveSimulateMode`) so `debugSimulateOverride`, `BESIDE_STORE_SIMULATE` env vars, and simulation code branches (`simulated-pro`, `BESIDE_STORE_SIMULATE=*`) are ignored in release builds and tree-shaken out of `data/app.so` when built with `--simulate none`.
  - Updated [build_windows_store.py](scripts/build_windows_store.py) to refuse running if `BESIDE_STORE_SIMULATE` env var is set (`ensure_no_simulate_env_var` + stripping in `run_cmd`), scan upload staging output (`verify_no_simulate_in_upload_stage`) for simulation markers before packing `Beside-Store-Upload-*.msix`, and print `"DO NOT UPLOAD"` warnings on `Sim*` MSIX outputs.
  - Added `isStoreDistribution` guards in [beside_state.dart](app-windows/lib/state/beside_state.dart) (`activateProLicense`, `deactivateProLicense`, `_performUpdateCheck`, `downloadAndVerifyUpdateAsset`, plus `submitFeedback` using `$_licenseServerUrl`), hid `Refresh from GitHub` in [release_notes_sheet.dart](app-windows/lib/screens/release_notes_sheet.dart), and added release-mode simulate + loopback zero-HTTP tests in [pro_license_ui_test.dart](app-windows/test/pro_license_ui_test.dart).
- **Store Documentation Suite**:
  - Updated [AppxManifest.xml.template](packaging/windows-store/AppxManifest.xml.template), [STORE_PLAN.md](STORE_PLAN.md), and [STORE_RELEASE.md](STORE_RELEASE.md) with verified `MultiSelectModel` semantics (`Single` = 1, `Document` = 15, `Player` = 100 static / unlimited COM; Windows 11 `"Show more options"` placement), `IsPackagedStartupTaskActivation()`, Store device-name storage (`LocalState\settings.json` `"deviceName"` + `device_name.txt`), `submitFeedback()` payload, Microsoft Learn URLs, and code-verified `runFullTrust`/`internetClient` certification wording.
  - Created [STORE_TESTING.md](STORE_TESTING.md) covering clean-machine `Microsoft.VCLibs.140.00.UWPDesktop` prerequisite setup, `--simulate free|pro` sideload checks, `LocalState` storage & clean uninstall, `StartupTask` Windows Settings toggle + `DisabledByUser` + minimized sign-in launch, warm & cold-start toast activation, Explorer file context menu + Direct coexistence, and hidden direct-link-only real Store IAP verification.
- **Verification Summary**:
  - `BESIDE_STORE_SIMULATE=pro` env-var refusal: `scripts/build_windows_store.py --dry-run` exited `1` with `RuntimeError`.
  - Loopback zero-HTTP guard proof & upload staging marker scan: `flutter test test/pro_license_ui_test.dart` passed (23/23) and failed (`Expected: <0>, Actual: <1>`) when `submitFeedback`'s `isStoreDistribution` guard was temporarily removed; `verify_no_simulate_in_upload_stage` rejected `--simulate pro` staging (`RuntimeError`) and passed with zero markers in `--simulate none` staging (`data/app.so`).
  - Direct-build parity (`scripts/build_windows.py --skip-clean --skip-tests`): `Beside-Setup-v0.3.0-x64.exe` (`13,029,668 B`), `Beside-v0.3.0-Windows-x64.zip` (`15,565,497 B`; 25 entries, 0 added vs baseline, `23/25` identical sizes; `Beside.exe` `+44,032 B`, `rust_bridge.dll` `+3,584 B`); audited `git diff 7a5adeb..HEAD` confirming zero Store-only code runs when `BESIDE_DISTRIBUTION != store` / `!IsPackaged()`.
  - `cargo test --workspace` (default direct & `--features beside-core/store,rust_bridge/store`): both `232 passed, 0 failed, 1 ignored` (`memory_benchmark_1gb::test_1gb_loopback_flat_memory`).
  - `app-windows`: `flutter analyze` `No issues found!`; `flutter test` `324 passed, 0 failed`.
  - `app-android`: `flutter analyze` `No issues found!`; `flutter test` `288 passed, 0 failed`.
  - Store MSIX smoke build (`scripts/build_windows_store.py --skip-clean --skip-tests --simulate pro`): produced `Beside-Store-Test-SimPro-v0.3.13.0-x64.msix` (`14.70 MB`) with `"DO NOT UPLOAD"` warning; `last_store_version.json` left unchanged at `0.3.12.0`.

---

## Milestone M2: Packaged Runtime, Link/Updater Hiding & Direct Parity Check (2026-11-16)

### Status: COMPLETE & VERIFIED (Awaiting M3 Go-Ahead)

### Scope & Structure:
- **Packaged Windows Runner Runtime (`ToastManager` & `StartupTask`)**:
  - Updated [toast_manager.cpp](app-windows/windows/runner/toast_manager.cpp) so `IsPackaged()` calls `CreateToastNotifier(&notifier_)` without calling `SetCurrentProcessExplicitAppUserModelID`, writing `HKCU\Software\Classes\CLSID\...\LocalServer32`, or creating a Start Menu `.lnk`. Unpackaged Direct paths stay unchanged.
  - Updated [flutter_window.cpp](app-windows/windows/runner/flutter_window.cpp) to route `getStartWithWindows` / `setStartWithWindows` through WinRT `Windows.ApplicationModel.StartupTask` (`TaskId="BesideStartupTask"`) when `IsPackaged()` is true, and bypass `HKCU` Explorer context menu / `SendTo` shortcut writes when packaged.
- **Dart Store Runtime Isolation & UI Hiding**:
  - Added `BesideConstants.storeReviewUrl` (`ms-windows-store://review/?ProductId=<BESIDE_STORE_APP_ID>`) in [constants.dart](app-windows/lib/constants.dart).
  - Updated [beside_state.dart](app-windows/lib/state/beside_state.dart) so `isStoreDistribution`: disables in-app update checks and tray/dialog update prompts completely, disables `submitFeedback()` Worker posts, skips reading/writing `.beside_pro_key` / `.beside_device_name` dotfiles in `Downloads\Beside`, uses `LOCALAPPDATA\BesideStore` instead of `Documents\beside_config` in catch fallback, and skips runtime Explorer registry sync.
  - Updated [home_screen.dart](app-windows/lib/screens/home_screen.dart) and [settings_sheet.dart](app-windows/lib/screens/settings_sheet.dart) so Store flavor hides the Software Updates section, Explorer context menu toggle, Worker feedback forms, Gumroad/itch.io/SourceForge/Worker links, and routes the review CTA to `ms-windows-store://review/?ProductId=...`.
  - Added Store SettingsSheet, HomeScreen feedback card, updater-disabled, and Downloads-dotfile isolation tests in [pro_license_ui_test.dart](app-windows/test/pro_license_ui_test.dart).
- **Packaging Hardening & Plan Additions**:
  - Updated [store_config.example.json](packaging/windows-store/store_config.example.json) to explicit placeholder markers and updated [build_windows_store.py](scripts/build_windows_store.py) to: fail `--simulate none` builds if any of the 5 required keys are missing/placeholders, record `last_store_version.json` strictly on `--record-version` only, and exclude `dartjni.dll`, private VC++ CRT DLLs (handled by `Microsoft.VCLibs.140.00.UWPDesktop`), and `gumroad.png`/`itchio.png`/`sourceforge.png` from Store staging.
  - Updated [STORE_PLAN.md](STORE_PLAN.md) Section (b) with the corrected hidden direct-link-only and promo/minimum-price-refund IAP testing guidance.

### Verification Summary:
- Placeholder rejection: `scripts/build_windows_store.py --skip-clean --skip-tests` exited `1` reporting all 5 placeholder keys; real env var `--dry-run` exited `0`.
- `scripts/build_windows_store.py --skip-clean --simulate pro`: exited `0` (ran `cargo test --workspace` direct + `--features beside-core/store,rust_bridge/store`, `flutter analyze`, full `app-windows` `flutter test`, verified zero forbidden files staged, passed smoke test, packed `Beside-Store-Test-SimPro-v0.3.13.0-x64.msix`, left `last_store_version.json` at `0.3.12.0`).
- Direct-build parity check: `scripts/build_windows.py --skip-clean --skip-tests` produced `Beside-v0.3.0-Windows-x64.zip` (25 entries: 0 added, 0 removed vs baseline; `23/25` identical sizes) and `Beside-Setup-v0.3.0-x64.exe` (`13029153 B`).

---

## Milestone M1: Microsoft Store (MSIX) Foundation & IAP Bridge (2026-11-16)

### Status: COMPLETE & VERIFIED (Awaiting M2 Go-Ahead)

### Scope & Structure:
- **Rust `store` Feature & FRB Bridge**:
  - Added `store = []` feature in `core/Cargo.toml` and `store = ["beside-core/store"]` in `rust_bridge/Cargo.toml`.
  - Added atomic `STORE_PRO_UNLOCKED` state + `set_store_pro_unlocked` FRB API in `core/src/identity/license.rs` and `rust_bridge/src/api/app_api.rs`; gated `is_pro_unlocked()` / `get_license_status()` under `#[cfg(feature = "store")]`.
  - Regenerated FRB bindings for both `app-windows` and `app-android`, keeping `app-android` green and default (`direct`) feature behavior identical.
- **Windows C++ Runner (`StoreLicenseManager` & Packaging Helpers)**:
  - Added `IsPackaged()`, `GetPackagedLocalStatePath()`, and distinct `Beside_Store_` mutex/pipe names and Toast Activator CLSID (`{7A4E9C32-6B1D-4E8A-9F25-3C8D1A7E6B40}`) in `app-windows/windows/runner/utils.{h,cpp}` and `toast_manager.cpp`.
  - Added `StoreLicenseManager` (`com.beside.app/store`) using WRL `<windows.services.store.h>` (`StoreContext`, `IInitializeWithWindow`, `GetAppLicenseAsync`, `RequestPurchaseAsync`, `OfflineLicensesChanged`) in `app-windows/windows/runner/store_license_manager.{h,cpp}` and wired it into `flutter_window.{h,cpp}`.
  - Added `isPackaged` / `getPackagedLocalDataDir` window channel methods and `ms-windows-store://` allowlist in `openUrl` (packaged mode only).
- **Dart Store Flavor Licensing & UI**:
  - Added compile-time distribution flags (`BESIDE_DISTRIBUTION`, `BESIDE_STORE_APP_ID`, `BESIDE_STORE_PRO_ID`, `BESIDE_STORE_SIMULATE`) in `app-windows/lib/constants.dart` and channel helpers in `platform_service.dart`.
  - Added `StoreLicenseService` (`app-windows/lib/platform/store_license_service.dart`) supporting native Store IAP, `BESIDE_STORE_SIMULATE=free|pro` debug/test simulation, and `debugMockHandler`.
  - Integrated Store licensing + packaged `LocalState` config dir resolution into `BesideState` (`beside_state.dart`) and added Store Pro upgrade UI (`Buy Beside Pro (Windows)`, `Restore purchase`, Windows-only notice; zero license key fields or Gumroad/external links) in `pro_upgrade_sheet.dart`.
  - Added 3 Store licensing & UI widget tests in `app-windows/test/pro_license_ui_test.dart`.
- **MSIX Packaging & Build Script**:
  - Added `packaging/windows-store/AppxManifest.xml.template`, `store_config.example.json`, `last_store_version.json` (`0.3.12.0`), minimal RGBA PNG icons in `packaging/windows-store/Assets/`, and `scripts/build_windows_store.py`.
  - Verified `scripts/build_windows_store.py --skip-clean` (0.3.0+13 -> `0.3.13.0`) running direct + store Rust workspace tests, `app-windows` `flutter analyze` + `flutter test` (+319 passed), release smoke test, and generating signed `Beside-Store-Test-v0.3.13.0-x64.msix` (+ `.cer`) and unsigned `Beside-Store-Upload-v0.3.13.0-x64.msix`.

### Verification Summary:
- `cargo test --workspace` (direct) and `cargo test --workspace --features beside-core/store,rust_bridge/store`: passed (via `build_windows_store.py`).
- `app-windows`: `flutter analyze` (0 issues), `flutter test` (+319 passed).
- `app-android`: `flutter analyze` and `flutter test` verified green.

---

## Step 6b: Visual & Theme Refinements (2026-11-12)

### Status: 100% COMPLETE & VERIFIED

### Scope & Structure:
- **Part A (Bug Fix Only)**:
  - Eliminated "0 of 0 delivered" and "0/0 delivered" across multi-peer transfer sheets and docks.
  - Subtitle now displays:
    - In progress: live devices count, progress byte counts, and speed (`Sharing with N devices • X MB / Y MB • Z MB/s`).
    - Done: exact count delivered (`$completedCount of ${jobs.length} delivered`), fallback to history record if archived, or clean `"All transfers completed"`.
    - Partly failed: exact count delivered and failed (`$completedCount of ${jobs.length} delivered • $failedCount failed`).
    - All failed: `"All transfers failed • N of N failed"`.
  - Added unit/widget tests in `test/step6b_multi_transfer_text_test.dart` for both Windows and Android verifying all states.
- **Part B (Style Only — Ash Design System Tokens)**:
  - Replaced saturated green fills, bright green borders, and saturated badges across dialogs and sheets with existing ash design tokens:
    - **Edit Group & New Device Group dialogs**: Header icons now use `BesideColors.textPrimary` in `BesideColors.surfaceRaised`. Member selection cards use clean ash hover fill with 25% subtle border (`BesideColors.textPrimary.withValues(alpha: 0.25)`). Checkmark circle uses `BesideColors.textPrimary` with dark check icon. Action buttons ("Save Changes", "Create Group") use primary off-white button fill (`BesideColors.buttonPrimary`) with dark text (`BesideColors.buttonPrimaryForeground`).
    - **Multi-Device Transfer popup (`MultiPeerTransferSheet`)**: Overall progress bar and peer progress bars now use sleek ash (`BesideColors.buttonPrimary`), Done / Hide / Send Updated Files buttons use `BesideColors.buttonPrimary` and `BesideColors.buttonPrimaryForeground`. Header icon container uses `BesideColors.surfaceRaised` and `BesideColors.borderSubtle`.
    - **Quick Broadcast Floating Bar**: "Send Files" button restyled with `BesideColors.buttonPrimary` and `BesideColors.buttonPrimaryForeground`. Selection check icon uses `BesideColors.textPrimary`.
    - **Conversations Screen**: Group avatar container restyled with `BesideColors.surfaceRaised` and `BesideColors.textPrimary`. Online indicator badge uses `BesideColors.surfaceRaised` and subtle text. Create group modal aligned with ash dialog styling.
    - **Group Chat Screen**: Rename group and Add devices confirm buttons restyled with `BesideColors.buttonPrimary` and `BesideColors.buttonPrimaryForeground`.
  - Zero new colors introduced; all use established `BesideColors` tokens. Zero logic changes.

### Files Modified:
- `app-windows/lib/screens/multi_peer_transfer_sheet.dart`
- `app-windows/lib/screens/home_screen.dart`
- `app-windows/lib/screens/conversations_screen.dart`
- `app-windows/lib/screens/group_chat_screen.dart`
- `app-android/lib/screens/multi_peer_transfer_sheet.dart`
- `app-android/lib/screens/home_screen.dart`
- `app-android/lib/screens/conversations_screen.dart`
- `app-android/lib/screens/group_chat_screen.dart`
- `app-windows/test/step6b_multi_transfer_text_test.dart` (new)
- `app-android/test/step6b_multi_transfer_text_test.dart` (new)

### Verification Results:
- `flutter analyze app-windows app-android`: **No issues found!**
- `flutter test` on Windows: **314/314 tests passed!**
- `flutter test` on Android: **286/286 tests passed!**



### Status: 100% COMPLETE & VERIFIED

### Scope & Requirements:
- Slices 1:1 and group chat initial render to the newest 50 messages (`_pagedLimit = 50`).
- Loads 50 more messages when the user scrolls near the top (`minScrollExtent + 60`).
- Prevents visual scroll jumps when older messages prepend by adjusting scroll offset by the height delta (`oldPixels + (newMaxScrollExtent - oldMaxScrollExtent)`).
- Automatically scrolls to the bottom on incoming messages if the user is already near the bottom (within 80px), while preserving reading position if scrolled up.
- Search covers ALL conversation messages in RAM (not just paged messages), and retains view position if an older match is selected.
- In-memory messages and disk serialization are unchanged.

### Changes Summary:
1. **Windows 1:1 Chat (`app-windows/lib/screens/chat_screen.dart`)**:
   - Initial `_pagedLimit = 50`.
   - `_onScroll` triggers at `pixels <= minScrollExtent + 60`, increments `_pagedLimit` by 50, and restores scroll position using post-frame delta calculation.
   - `_onStateUpdated` increments `_pagedLimit` on new messages and conditionally auto-scrolls if user was within 80px of bottom.
   - `_closeSearch` expands `_pagedLimit` to keep previously viewed old search matches loaded in view.
2. **Android 1:1 Chat (`app-android/lib/screens/chat_screen.dart`)**:
   - Mirrors Windows implementation with identical pagination, jump-free scroll anchoring, incoming message auto-scroll gating, and full search coverage.
3. **Windows & Android Group Chat (`app-windows/lib/screens/group_chat_screen.dart` & `app-android/lib/screens/group_chat_screen.dart`)**:
   - Slices message list to newest 50 items.
   - Adds `_onScroll` pagination (+50 on scroll up) with scroll anchor retention.
   - Updates `_onStateUpdated` to handle incoming group messages without jump or clipping.
4. **Automated Tests**:
   - Added [`app-windows/test/step6_chat_pagination_and_search_test.dart`](file:///C:/Users/KHThi/documents/new-app-idea/app-windows/test/step6_chat_pagination_and_search_test.dart) and [`app-android/test/step6_chat_pagination_and_search_test.dart`](file:///C:/Users/KHThi/documents/new-app-idea/app-android/test/step6_chat_pagination_and_search_test.dart).
   - Validates that conversations with 500 messages show 50 initially, load 50 more on scroll up without jump, find old messages (e.g. #15) across all 500 messages, and append new incoming messages at the bottom.
   - Validates GroupChatScreen with 500 messages behaves identically.
   - Updated existing `test/step5_chat_pagination_and_cap_test.dart` to verify +50 pagination.

### Verification Results:
- `flutter analyze` on Windows: **No issues found!**
- `flutter analyze` on Android: **No issues found!**
- `flutter test` on Windows: **311/311 tests passed!**
- `flutter test` on Android: **283/283 tests passed!**

## Step 5: Windows App RAM Reduction in System Tray (2026-11-11)

### Status: 100% COMPLETE & VERIFIED

### Problem & Diagnostic Measurements:
- **Baseline Open**: Working Set = **221.14 MB** (Release) / **493.91 MB** (Debug). Private Working Set = **215.43 MB** (Release) / **437.04 MB** (Debug).
- **Baseline 30s Hidden (before fix)**: Working Set = **497.27 MB**, Private Working Set = **437.54 MB**. Memory did not decrease on `SW_HIDE` because Windows NT Memory Manager does not automatically trim process working sets when windows are hidden, and Flutter keeps its image cache, live decoded textures, and widget rebuild cycles active.
- **Where the memory goes**:
  1. Direct3D 11 / ANGLE swapchain backbuffers, GPU command buffers, and driver-mapped commit pages (~150 – 200 MB).
  2. Dart VM heap pages & compiled code (~150 – 170 MB).
  3. Flutter engine subsystems, DirectWrite font caches, and channels (~40 – 60 MB).
  4. Rust core Tokio runtime, listener, and mDNS discovery (~15 – 25 MB).
  5. Decoded image textures and widget caches (~20 – 40 MB).

### Verified Caps & Configuration:
- History cap confirmed: **500 items** (`BesideConstants.maxHistoryItems = 500` in `app-windows/lib/constants.dart:51`).
- In-memory chat messages are preserved in RAM and NOT unloaded to prevent file rewrite overwriting history.

### Summary of Fixes:
1. **Flutter Image Cache Release & UI Rebuild Suspension (B.1)**:
   - In [`app-windows/lib/screens/home_screen.dart`](file:///C:/Users/KHThi/documents/new-app-idea/app-windows/lib/screens/home_screen.dart):
     - On `windowHiddenToTray`: calls `PaintingBinding.instance.imageCache.clear()` and `clearLiveImages()` to immediately drop decoded bitmap rasters.
     - In `_onStateChanged()`: guards with `if (_isWindowHiddenInTray) return;` before `setState()`, preventing full-tree widget rebuilds during background peer discovery pings and heartbeats while hidden in the tray.
2. **C++ Runner One-Shot Working Set Trimming after 5 Seconds (B.3)**:
   - In [`app-windows/windows/runner/flutter_window.h`](file:///C:/Users/KHThi/documents/new-app-idea/app-windows/windows/runner/flutter_window.h) & [`flutter_window.cpp`](file:///C:/Users/KHThi/documents/new-app-idea/app-windows/windows/runner/flutter_window.cpp):
     - When `HideToTray()` is called (either via window close `X` or programmatic `hideWindow`), schedules a one-shot 5-second Windows timer (`SetTimer(hwnd, kTrimWorkingSetTimerId, 5000, nullptr)`).
     - On timer trigger, calls `::SetProcessWorkingSetSize(::GetCurrentProcess(), (SIZE_T)-1, (SIZE_T)-1)` exactly once.
     - In `ShowAndActivateWindow()` (B.4): cancels any pending trim timer (`CancelTrimWorkingSetTimer()`) and forces a Flutter redraw (`ForceRedraw()`).
3. **Hide/Show Cycle Preservation & Verification (B.4)**:
   - Added automated regression test [`app-windows/test/tray_memory_cycle_test.dart`](file:///C:/Users/KHThi/documents/new-app-idea/app-windows/test/tray_memory_cycle_test.dart) verifying that 100% of chat messages, history items, active peers, and UI state remain unaltered through a hide/show cycle.

### Measured Memory Results (Release Build):
- **Window Open**:
  - Total Working Set (Physical RAM): **205.17 MB**
  - Task Manager Private Working Set: **137.10 MB**
  - Commit Size (Private Bytes): **200.57 MB**
- **Hidden in Tray (T+2s, before 5s trim)**:
  - Total Working Set: 186.20 MB | Private Working Set: 137.10 MB | Commit Size: 181.46 MB
- **Hidden in Tray (T+6s, immediately after 5s trim)**:
  - Total Working Set: 0.37 MB | Private Working Set: 0.14 MB | Commit Size: 181.46 MB
- **Hidden in Tray (T+30s)**:
  - Total Working Set: 0.98 MB | Private Working Set: 0.57 MB | Commit Size: 181.46 MB
- **Hidden in Tray (T+1m)**:
  - Total Working Set: 3.98 MB | Private Working Set: 1.70 MB | Commit Size: 181.32 MB
- **Hidden in Tray (T+5m)**:
  - Total Working Set: 8.88 MB | Private Working Set: 3.27 MB | Commit Size: 181.33 MB
- **Hidden in Tray (T+10m steady state)**:
  - Total Working Set (Physical RAM): **9.63 MB** (**95.3% reduction**)
  - Task Manager Private Working Set: **3.52 MB** (**97.4% reduction**)
  - Commit Size (Private Bytes): **181.30 MB**
- Zero changes to Android. All background services (TCP listener, mDNS discovery, notifications) remain fully functional.

---

## UI Redesign: Dark Ash Theme for Group Modals & Dialogs (2026-11-11)

### Status: 100% COMPLETE & VERIFIED

### Problem:
- In "Edit Group", "New Device Group", and "Add Devices to Group" dialogs, selected peer items were rendered with large, saturated solid-green rectangular backgrounds (`BesideColors.tealSoft.withValues(alpha: 0.45)` with `BesideColors.teal` 1.4px borders), and modal header icon containers had solid teal fills, clashing with the dark ash / silver app theme.

### Summary of Fixes:
1. **Replaced Solid Green Device Rows with Dark Ash Hover Surface**:
   - Updated selected device card background from `tealSoft` to `BesideColors.hoverFill` (`BesideColors.surfaceRaised` when unselected).
   - Replaced heavy teal border with subtle ash accent border: `BesideColors.accent.withValues(alpha: 0.45)` with 1.0px width.
   - Kept clear teal checkmark icons on the right for distinct selection state without overwhelming green cards.
2. **Standardized Modal Header Icon Containers & Action Buttons**:
   - Replaced solid teal header icon boxes with `BesideColors.surfaceRaised`, `borderSubtle`, and teal icon.
   - Replaced "Add Devices" button background from `tealSoft` to `BesideColors.surfaceRaised` with `borderSubtle`.
3. **Multi-Platform Consistency**:
   - Applied updates to all modal instances across both Windows and Android:
     - [`app-windows/lib/screens/home_screen.dart`](file:///C:/Users/KHThi/documents/new-app-idea/app-windows/lib/screens/home_screen.dart) (`_showCreateGroupModal`, `_showEditGroupModal`)
     - [`app-android/lib/screens/home_screen.dart`](file:///C:/Users/KHThi/documents/new-app-idea/app-android/lib/screens/home_screen.dart) (`_showCreateGroupModal`, `_showEditGroupModal`)
     - [`app-windows/lib/screens/conversations_screen.dart`](file:///C:/Users/KHThi/documents/new-app-idea/app-windows/lib/screens/conversations_screen.dart) (`_showCreateGroupModal`)
     - [`app-android/lib/screens/conversations_screen.dart`](file:///C:/Users/KHThi/documents/new-app-idea/app-android/lib/screens/conversations_screen.dart) (`_showCreateGroupModal`)
     - [`app-windows/lib/screens/group_chat_screen.dart`](file:///C:/Users/KHThi/documents/new-app-idea/app-windows/lib/screens/group_chat_screen.dart) (`_showAddDevicesModal`, `_GroupInfoSheet`)
     - [`app-android/lib/screens/group_chat_screen.dart`](file:///C:/Users/KHThi/documents/new-app-idea/app-android/lib/screens/group_chat_screen.dart) (`_showAddDevicesModal`, `_GroupInfoSheet`)
4. **Verification**:
   - `flutter analyze`: 0 errors, 0 warnings across all modified files on Windows and Android.
   - `flutter test`: 17 of 17 tests passed on both `app-windows` and `app-android`.

---

## Bug Fix: Multi-Device Transfer Retention & "0 of 0 delivered" Resolution (2026-11-11)

### Status: 100% COMPLETE & VERIFIED

### Root Cause & Diagnosis:
- In `BesideState`, individual transfer jobs completed in a multi-peer session (`AppMultiPeerEventType.completed`) triggered `_scheduleActiveJobAutoDismiss(null, job.id)` with a 2.5-second timer.
- As each device finished transfer, its job was individually purged from `_activeJobs`. Once the last device finished and 2.5s elapsed, `_activeJobs` became completely empty.
- When opening or viewing `MultiPeerTransferSheet`, `_getJobs()` resolved to an empty list `[]`, causing:
  1. The header subtitle to render `$completedCount of ${jobs.length} delivered` -> `0 of 0 delivered`.
  2. The peer list to be completely blank between the progress bar and the "Done" button.
  3. `sessionCompleted` to compute `deliveredCount: 0` because `_activeJobs` had already purged the jobs.

### Summary of Fixes:
1. **Protected Multi-Peer Jobs from Premature Auto-Dismissal**:
   - Updated `_scheduleActiveJobAutoDismiss` in [`beside_state.dart`](file:///C:/Users/KHThi/documents/new-app-idea/app-windows/lib/state/beside_state.dart#L540-L565) to immediately ignore individual multi-peer jobs (`job.sessionId != null`). Multi-peer sessions now remain intact until the entire session finishes and dismisses.
2. **Session Retention & Timed Dismissal**:
   - Added `_recentSessionJobs` and `lastCompletedSessionJobs` in `BesideState` to archive completed multi-peer sessions.
   - Upon `AppMultiPeerEventType.sessionCompleted`, snapshots all session jobs, accurately records `title: '$summaryTitle ($delivered/${sessionJobs.length} delivered)'`, and schedules session-level auto-dismissal (15 seconds) so the user has ample time to inspect the dock and sheet.
   - Updated `dismissSession` and `dismissActiveJob` to cleanly purge session jobs only when explicitly dismissed or after the session-level timer.
3. **MultiPeerTransferSheet Resiliency**:
   - Updated `_getJobs()` in [`multi_peer_transfer_sheet.dart`](file:///C:/Users/KHThi/documents/new-app-idea/app-windows/lib/screens/multi_peer_transfer_sheet.dart#L40-L55) to check `sessionJobs`, `_recentSessionJobs`, and `lastCompletedSessionJobs`.
   - Prevented `0 of 0 delivered` display by showing `All transfers completed` or the accurate `$completedCount of ${jobs.length} delivered` count.
   - Rendered an empty state placeholder if jobs are somehow empty, eliminating blank holes.
   - Applied identical fixes to [`app-android/lib/state/beside_state.dart`](file:///C:/Users/KHThi/documents/new-app-idea/app-android/lib/state/beside_state.dart) and [`app-android/lib/screens/multi_peer_transfer_sheet.dart`](file:///C:/Users/KHThi/documents/new-app-idea/app-android/lib/screens/multi_peer_transfer_sheet.dart).
4. **Verification**:
   - Added regression widget tests in `test/step2_step3_multi_peer_and_groups_test.dart` on Windows and Android verifying that 2-device transfers correctly render "2 of 2 delivered" with both peer tiles even after session dismissal.
   - `flutter analyze` on Windows & Android: 0 errors, 0 warnings.
   - `flutter test` on Windows: 308 tests passed.
   - `flutter test` on Android: 17 tests passed.

---

## UI Redesign: Sidebar Dark Ash Theme & Parity Across Device/Group Chat (2026-11-11)

### Status: 100% COMPLETE & VERIFIED

### Summary of Changes:
1. **Eliminated Solid Green Selection Card in Sidebar**:
   - Replaced solid neon-green fill (`BesideColors.tealSoft.withValues(alpha: 0.7)`) on active group tiles in `GroupChatScreen._buildConversationsSidebar()` with dark ash hover surface (`BesideColors.hoverFill`) and subtle 1px border (`BesideColors.accent.withValues(alpha: 0.45)`).
   - Replaced solid green avatar background with `BesideColors.surfaceRaised`, 1px subtle border, and teal group icon.
   - Applied identical ash surface treatment to group top bar, empty state group icon, file bubbles, and group info sheet across both `app-windows` and `app-android`.
2. **Standardized Conversations Sidebar Across Device Chat & Group Chat**:
   - `GroupChatScreen._buildConversationsSidebar()` now shares the exact layout, styling, and functionality of `ChatScreen._buildConversationsSidebar()`:
     - Search bar inside rounded ash container with borderless field and clear button.
     - `DEVICE GROUPS` list with group avatars, message previews, timestamps (`_formatSidebarTime`), and unread badges.
     - `ACTIVE CONVERSATIONS` section with sweep clear-all button (`_confirmAndClearAllChats`), individual chat delete buttons (`_confirmAndClearChat`), message previews, timestamps, and unread badges.
     - `NEARBY ON WI-FI` section with emerald dot indicators for uncontacted discovered peers.
     - Bottom local device identity footer showing current device name and "Ready on Wi-Fi".
   - Aligned `ChatScreen`'s `DEVICE GROUPS` list tile styling with timestamps, message previews, and unread badges.
3. **Verification**:
   - `flutter analyze` on `app-windows` and `app-android`: 0 errors, 0 warnings.
   - `flutter test` on `app-windows`: All 307 tests passed.
   - `flutter test` on `app-android`: All 16 group chat and multi-peer tests passed.

---

## Web Application Fixes: Authentic Duo Design & Pure Dark/Light Assets (2026-11-11)

### Status: 100% COMPLETE & DEPLOYED LIVE

### Summary of Changes:
1. **8-Digit SAS Verification Light Mode Photo Fix (No Washed-Out Artifacts)**:
   - Previously, the light mode mockup for Tab 4 (SAS Verification) had a semi-inverted bottom sheet on the phone that caused washed-out, faint, white-on-white text and blurry translucent buttons.
   - Re-rendered a pristine light mode screenshot (`mockups/android-screenshots/10-device-popup-light.jpg`) matching Beside's exact light design tokens:
     - Pure `#FFFFFF` solid card background with subtle `#E2E8F0` border and soft elevation drop shadow.
     - Dark slate `#172033` high-contrast bold titles and `#64748B` subtitles.
     - Soft light slate `#F8FAFC` action tiles with green, cyan, and teal icon glyphs.
     - Warm amber `#FEF3C7` container with crisp amber border `#F59E0B` (3px) and deep amber text `#92400E` for "Pair Device (Trust Permanently) · Verify SAS digits to enable auto-accept".
   - Ran `mockup_phone.py` to regenerate `mockups/android/10-device-popup-light.png` at native 1176x2533 resolution.
   - Recomposited `beside-security-duo-light.png` and updated `SECURITY_LIGHT_BASE64` in `web/src/templates/assets.ts`.
1. **Redesigned Combined Duo Mockups (Original Layout Restored)**:
   - Eliminated the artificial multi-pass black pen shadow loop that caused severe fuzzy black halo artifacts around the mobile phones.
   - Restored the authentic layout geometry of the original showcase assets:
     - Laptop: Width 1165px, Height 771px at coordinates (X=60, Y=131).
     - Phone: Width 398px, Height 858px at coordinates (X=1142, Y=81).
     - Relies on the smartphone's native metallic edge and anti-aliasing without synthetic halos.
2. **Pure Theme Consistency Across All Duos**:
   - **Light Mode**: 100% light-themed assets on both devices (Light Laptop + Light Phone).
     - Generated and rendered light-themed Android popup mockup (`mockups/android/10-device-popup-light.png`) for Tab 4 (SAS Verification), eliminating the dark phone contrast artifact.
     - Tab 2 (Streaming): `11-file-sharing-light` (laptop + phone).
     - Tab 3 (Chat): `13-conversation-light` (laptop) + `12-chat-and-message-light` (phone).
     - Tab 4 (SAS Verification): `10-device-popup-light` (laptop + phone).
     - Tab 5 (TrustStore): `04-settings-and-preferences-trusted-light` (laptop + phone).
     - Hero Section: High-res light duo (`beside-duo-hero-light.png`).
   - **Dark Mode**: 100% dark-themed assets on both devices (Dark Laptop + Dark Phone).
3. **Optimized Base64 Bundles & Cloudflare Workers Deployment**:
   - Re-encoded all 10 assets (`web/src/templates/assets.ts`) using LANCZOS filtering with PNG optimization.
   - Validated unit and proxy test suite: 13 proxy tests passed, 7 release service unit tests passed.
   - Deployed worker `beside-license-worker` (version `e451c94c-9b0f-45c6-b412-c26a9fcaf6c6`) to Cloudflare Workers: `https://beside-license-worker.khthisald.workers.dev`.
   - Verified HTTP 200 responses across all asset endpoints.

---

## Web Application Fixes: Showcase Assets, Theme Swapping & Hardware TrustStore (2026-11-11)

### Status: 100% COMPLETE

### Summary of Fixes:
1. **Hardware TrustStore Image Overhaul (No More Giant Phone Photo)**:
   - Previously, Tab 5 ("Hardware TrustStore") rendered an isolated vertical phone screenshot (`phone-hero.png`) at 100% width, causing it to display abnormally huge compared to other tabs.
   - Built matching 1600x960 duo mockups (`beside-trust-duo.png` for dark theme and `beside-trust-duo-light.png` for light theme) pairing the Windows laptop showing `04-settings-and-preferences-trusted` and the Android phone showing `04-settings-and-preferences-trusted`.
   - Updated `web/src/templates/assets.ts`, `web/src/index.ts`, and `web/src/templates/home.ts` to route and serve the new trust duos.

2. **Direct LAN Messaging Image Alignment (13-Conversation on Laptop)**:
   - Previously, the laptop in `beside-chat-duo.png` showed `12-chat-and-message` (chat/messages history list) rather than the active conversation screen.
   - Recomposited `beside-chat-duo.png` (dark) and `beside-chat-duo-light.png` (light) with the laptop displaying `13-conversation` ("send direct messages / conversation menu") while keeping the phone displaying the chat interface as intended.

3. **Light Laptop Image Recursion Fix (No More "Laptop inside Laptop")**:
   - The original `assets/laptop-hero-light.png` and `LAPTOP_HERO_LIGHT_BASE64` contained a nested screenshot that rendered an inner laptop mockup inside the outer laptop display.
   - Replaced both the raw asset and the base64 bundle with a pristine mockup generated from `mockups/windows/01-home-light.png`. The center screen now displays the clean Beside light theme interface with zero nesting.

4. **Dynamic Theme-Aware Image Swapping**:
   - The home showcase and hero section previously used static `<picture><source media="(prefers-color-scheme: light)">` tags, which only respected OS system settings and failed to respond to the website's theme toggle button (`data-theme="light"` / `data-theme="dark"`).
   - Replaced all showcase and hero images in `web/src/templates/home.ts` with CSS-driven `.theme-img-dark` and `.theme-img-light` elements.
   - Supported across all 5 showcase tabs (Radar, Streaming, Chat, SAS Verification, TrustStore) and the Hero section, providing instantaneous, flicker-free swapping upon theme toggle and honoring system `prefers-color-scheme`.
   - Cleaned inline display styles in `web/src/templates/support.ts` to avoid style conflicts.

---

## Overnight Autonomous Mode: Steps 2 & 3 and Documentation Audit (2026-11-11)

### Status: 100% COMPLETE

### 1. Step 2: Multi-Peer Selection & Transfer UI
- **2a. Multi-Select Mode in Nearby Devices**:
  - Implemented header "Select" toggle button on `HomeScreen` (Windows & Android).
  - Checkboxes added to device cards (`_buildPeerCard` / `_buildDeviceRowCard`). Unpaired devices cannot be multi-selected; displays "Pair first" notification.
  - Sticky/compact action bar displays selection count ("N selected") with actions: "Send Files", "Send Folder", and "Clear".
- **2b. Peer Picker Modal**:
  - Updated Dropzone, Explorer Quick Send, and Android Share Sheet peer picker (`_showPeerPickerModal`).
  - Supports multi-selection checkboxes, Pro license check, and "Send to N Devices" action button while preserving single-tap 1:1 dispatch.
- **2c. MultiPeerTransferSheet & Per-Device Controls**:
  - Displays overall session progress, live aggregate throughput, and per-peer transfer cards.
  - Individual peer statuses: Queued, Connecting, Transferring, Completed, Failed, Declined, Cancelled.
  - Individual peer Cancel button (aborts single transfer while leaving other peers active).
  - Individual peer Retry button with modified file detection warning dialog.
  - Final summary explicitly accounts for all outcomes ("X of Y delivered · Z failed").
- **2d. Active Transfer Dock**:
  - Aggregates multi-device transfers ("Sharing with N devices", "X/N delivered").
  - Tapping dock opens `MultiPeerTransferSheet`.
- **2e. Grouped History**:
  - Multi-send sessions log a single consolidated `BesideHistoryItem` entry ("Sent X files to N devices (Y delivered, Z failed)").
  - Fully backward compatible with legacy 1:1 `history.json` entries.
- **2f. Retry with Changed File Warning**:
  - Integrated `resnapshot_app_batch_items` verification in retry flow. Displays modal warning if any source file timestamp/size changed since original attempt.
- **2g. Pro Licensing Gate**:
  - Selecting >1 recipient on Free tier triggers `BESIDE_PRO_REQUIRED` error and opens the existing Pro upgrade sheet. Core enforcement in `core/src/identity/license.rs`.

### 2. Step 3: Local Device Groups
- **3a. DeviceGroup Model & Persistence**:
  - `lib/models/device_group.dart` implemented with `id`, `name`, `iconName`, `peerFingerprints` (`memberFingerprints`), `createdAt`, `updatedAt`, `toJson`, `fromJson`, `copyWith`, and value equality (`==`, `hashCode`).
  - Persisted in `<config_dir>/device_groups.json` using atomic write (`_safeAtomicWriteString`) and `.corrupt.<timestamp>` backup on parse failure.
- **3b. Local-First Privacy**:
  - Groups are strictly local. Group names, IDs, and membership are never transmitted over the wire. Receivers always see standard 1:1 incoming transfers.
- **3c. Membership & Revocation Cleanup**:
  - Only paired devices can be group members. Revoking a device (`revokeDevice`), revoking all trusted devices (`revokeAllTrustedDevices`), or blocking a peer (`blockPeer`) automatically prunes the fingerprint from all groups and persists changes to disk.
- **3d. Snapshot at Send Time**:
  - Target fingerprints are snapshotted when starting a transfer; subsequent group edits never mutate active transfers.
- **3e. Offline Member Handling**:
  - Selecting a group automatically scans online paired peers.
  - If any members are offline, displays banner: `"<Group>: K devices selected (M offline)"`.
  - Offline members are accounted for in session status and final summary.
- **3f. Group UI**:
  - Horizontal group pills on `HomeScreen` with 1-tap select ("Office (2/3 online)").
  - Group creation and editing dialogs (`_showCreateGroupDialog`, `_showEditGroupDialog`).
- **3g. Pro Gating for Groups**:
  - Creating or selecting groups requires Beside Pro. On downgrade or license expiration, existing group data remains on disk but sending is gated.

---

## Verification & Test Results

### 1. Rust Workspace Suites (`cargo test --workspace`)
```
     Running unittests src\main.rs (beside_cli) -> ok. 0 passed
     Running unittests src\lib.rs (beside_core) -> ok. 115 passed
     Running tests\adversarial_fixture_tests.rs -> ok. 5 passed
     Running tests\batch_transfer_tests.rs -> ok. 15 passed
     Running tests\discovery_tests.rs -> ok. 11 passed
     Running tests\loopback_tests.rs -> ok. 8 passed
     Running tests\pairing_tests.rs -> ok. 11 passed
     Running tests\proptest_decoder.rs -> ok. 8 passed
     Running tests\proptest_framing.rs -> ok. 7 passed
     Running tests\proptest_sanitizer.rs -> ok. 3 passed
     Running tests\release_panic_smoke_test.rs -> ok. 2 passed
     Running tests\spike_key_exporter.rs -> ok. 2 passed
     Running tests\transfer_tests.rs -> ok. 13 passed
     Running tests\trust_store_tests.rs -> ok. 5 passed
     Running unittests src\lib.rs (rust_bridge) -> ok. 18 passed
     Doc-tests beside_core -> ok. 0 passed
     Doc-tests rust_bridge -> ok. 0 passed
Total: 223 passed; 0 failed; 0 ignored; finished in 2.21s
```

### 2. Rust Clippy (`cargo clippy --workspace --all-targets -- -D warnings`)
- **Result**: Checked `beside-core`, `beside-cli`, `rust_bridge` -> **0 warnings, 0 errors**.

### 3. Windows Flutter Application (`app-windows`)
- `flutter analyze`: **No issues found!**
- `flutter test`: **298 passed; 0 failed** across all 35 test files.

### 4. Android Flutter Application (`app-android`)
- `flutter analyze`: **No issues found!**
- `flutter test`: **270 passed; 0 failed** across all 31 test files.

### 5. Release Builds
- **Android Release APK**: `app-android/build/app/outputs/flutter-apk/app-release.apk` (66.2 MB) compiled with ProGuard and release signing keystore.
- **Windows Release Binary**: `app-windows/build/windows/x64/runner/Release/Beside.exe` compiled in 50.9s.

### 6. Documentation Audit Deliverables
- `FEATURES_VERIFIED.md`: Complete matrix of all features, tiers, limits, and evidence.
- `DOCS_INVENTORY.md`: All documents, web pages, and string sources audited with verdicts.
- `DOCS_PROGRESS.md`: Audit progression and architectural decisions log.
- `docs/DOCS_REVIEW_FOR_HUMAN.md`: Storefront pricing, legal policies, and manual QA guidance.
- `docs/manual_qa_multi_share.md`: Step-by-step test procedure for multi-device hardware verification.

---

## Bug Fixes & Recipient Picker / Multi-Select UI Polish (2026-11-11)

### 1. Android Chat Text Message Copy Button
- Added a 1-tap `Copy` button (`Key('copy_chat_message_${message.id}')`) directly in `_buildTextBubble` in `app-android/lib/screens/chat_screen.dart` alongside long-press copy support, copying the message text to the clipboard with haptic feedback and a confirmation SnackBar.

### 2. Sender Progress & Chat Recording After Receiver Approves Transfer
- Fixed `startSendJob` in `app-android/lib/state/beside_state.dart` and `app-windows/lib/state/beside_state.dart` where re-keying `_activeJobs` from the initial `tx_...` ID to the Rust UUID on `BatchProgressEventType.connecting` caused subsequent events (`waitingForApproval`, `transferring`, `success`, `declined`, `failed`) to look up the stale `job.id` and return early (`if (currentJob == null) return;`).
- Fixed `startSendJob` and `startMultiPeerSendJob` chat logging so completed/failed transfers initiated outside `ChatScreen` (e.g., `SendSheet`, Explorer context menu, Dropzone, Share Sheet) always record the sent file in the sender's chat history even when a file with the same name and byte size was previously sent.
- Updated `SendSheet._syncWithActiveJob` on both platforms to match active and completed jobs by normalized peer fingerprint when the transfer ID transitions to the Rust UUID.

### 3. Multi-Select Device Card Spacing & Recipient Picker Modal (`Devices` / `Groups` Tabs)
- Fixed `_buildPeerCard` (`app-windows/lib/screens/home_screen.dart`) and `_buildDeviceRowCard` (`app-android/lib/screens/home_screen.dart`) so `_SignalBars` sits cleanly in the secondary/Verified badge row instead of colliding with the top-right `(i)` info icon, added explicit spacing before trailing icons, and enabled full-row tap-to-toggle when multi-select mode is active.
- Redesigned `_showPeerPickerModal` on Windows and Android with segmented **`Devices`** and **`Groups`** tabs:
  - **`Devices` tab**: Built-in multi-select checkboxes on every paired device, a `Select All` / `Clear` toggle, and a bottom `Send to N Devices` button—allowing multi-device sends directly from the Explorer context menu ("Send with Beside"), Dropzone, or Android Share Sheet without enabling multi-select mode in the main app first.
  - **`Groups` tab**: Lists all pre-created `DeviceGroup`s with live online member counts (`X/Y online`) and 1-click direct sending to the entire group (plus a `+ New Group` shortcut).
- Redesigned `_buildDiscoverySearchAndFilters`, `_buildDeviceGroupPills`, `_buildMultiSelectActionBar`, and `_buildPeerCard` action buttons on Windows and Android:
  - Moved the filter `Reset` action into the search row so the `Nearby | Paired | Unpaired` status segmented control always spans 100% of the card width without truncating labels (`Nea...`, `Pair...`, `Un...`).
  - Replaced horizontal `SingleChildScrollView` strips in `_buildDiscoverySearchAndFilters` (`All`, `Phones`, `Laptops`, `Desktops`, `Tablets`) and `_buildDeviceGroupPills` with `Wrap` layouts (`Key('device_type_filter_wrap')`), making all device category filters and group pills 100% visible and clickable with a mouse without horizontal scrolling.
  - Redesigned `_buildMultiSelectActionBar` (`Key('multi_select_action_bar')`) and peer card action buttons with `VisualDensity.standard` and explicit `40px–42px` heights (`SizedBox(height: 42)` / `minimumSize: const Size(0, 40)`) so buttons never appear vertically squashed on Windows desktop.
- Verified with `flutter analyze` (`No issues found!`), `app-windows` tests (`41 passed`), and `app-android` tests (`41 passed`).

---

## WhatsApp-Style Group Chat & Group Management in Chat Menu (2026-11-11)

### Status: 100% COMPLETE & VERIFIED

### 1. Group Chats in ConversationsScreen (`Chats & Messages`)
- Integrated a dedicated "DEVICE GROUPS" section directly into `ConversationsScreen` across both `app-windows` and `app-android`.
- Added a "New Group" AppBar action button (`Key('conversations_new_group_button')`) that opens the group creation modal bottom sheet with Pro tier gating (`showProUpgradeSheet`).
- Group tiles display the group avatar, online indicator badge, live online member count (`X/Y online`), latest message timestamp and preview (`"You: ..."` or `"<Sender>: ..."`), unread message badge count, and 1-tap navigation to `GroupChatScreen`.
- Direct 1:1 conversation list filters out group IDs to maintain clean, separated conversation threads.

### 2. WhatsApp-Style Group Chat Screen (`GroupChatScreen`)
- Built `GroupChatScreen` (`app-windows/lib/screens/group_chat_screen.dart` and `app-android/lib/screens/group_chat_screen.dart`) featuring:
  - Header with group avatar, title, and live online/total device count subtitle (e.g. `"3 devices · 2 online"`).
  - Offline banner notification when one or more group members are unreachable on the local network (`"1 of 3 devices offline • Messages & files will be delivered to online devices only"`).
  - WhatsApp-style chat bubble feed:
    - Outgoing messages positioned on the right in Beside teal.
    - Incoming messages positioned on the left with the sender's device name displayed in bold accent header.
  - Full-featured message composer:
    - Attachment menu supporting "Send Files" and "Send Folder" via `PlatformService`.
    - Text message input field (`Key('group_chat_input')`) and send button (`Key('group_chat_send_button')`).
    - Dispatches outgoing text and files to all online members of the group simultaneously using Beside's multi-peer transmission engine (`startMultiPeerSendJob`), recording messages under the group's conversation ID.

### 3. Group Device Management & Info Sheet (`_GroupInfoSheet`)
- Header info action button (`Key('group_info_button')`) opens the group management sheet:
  - Live member list with online (`Online`) / offline (`Offline`) status chips and device avatars.
  - Group rename action (`Key('group_rename_button')`) with rename dialog and input (`Key('group_rename_input')`).
  - Add Devices action (`Key('group_add_device_button')`) with paired-device selection modal.
  - Remove Device action (`Key('group_remove_member_<fp>')`) with confirmation dialog.
  - Delete Group action (`Key('group_delete_button')`) with confirmation dialog.
- Fallback name resolution in `BesideState.resolvePeerCard` preserves paired device names from `trustedPeers` even when an individual member is currently offline.

### 4. Verification & Parity
- **Test Suite**: Created `test/group_chat_test.dart` for both platforms. All 4 tests passed:
  - `BesideState: group online count, membership edit, rename and message helpers`
  - `ConversationsScreen renders Device Groups and navigates to GroupChatScreen`
  - `ConversationsScreen New Group modal creates group and opens chat`
  - `GroupChatScreen shows offline banner, group info, rename and remove device`
- **Regression Suite**:
  - `test/chat_and_messaging_test.dart` and `test/chat_delete_and_clear_test.dart`: 34 passed on Windows, 31 passed on Android.
  - `cargo test --workspace`: 223 passed, 0 failed across all 15 crates/suites.
  - `flutter analyze`: 0 issues found on both Windows and Android.

---

## Group UI Redesign & Automatic Cross-Device Group Synchronization (2026-11-11)

### Status: 100% COMPLETE & VERIFIED

### 1. Redesigned "New Device Group" & "Edit Group" Floating Modals
- Replaced the unstyled bottom sheets (`_showCreateGroupModal` in `ConversationsScreen` and `_showCreateGroupDialog` / `_showEditGroupDialog` in `HomeScreen` on Windows and Android) with centered floating modal cards (`maxWidth: 480`, `BesideColors.surface`, `borderRadius: BorderRadius.circular(24)`) matching the `_showPeerPickerModal` aesthetic:
  - Header icon badge (`Icons.workspaces_rounded` in `BesideColors.tealSoft`) + title/subtitle + circular close button.
  - Clean single-border input field (`InputBorder.none` inside a `BorderRadius.circular(14)` container) eliminating the double-border clash.
  - Device selection cards featuring `BesideDeviceAvatar`, device category & IP subtitle, `Online` / `Offline` status pill badge, `Select All` / `Clear` toggle, and custom teal circular checkmarks.
  - High-contrast `46px`-tall `FilledButton.icon` submit button (`Create Group & Open Chat`) with clear disabled styling (`BesideColors.bgPrimary` text when enabled, `BesideColors.textSecondary` on `BesideColors.surfaceElevated` when disabled—fixing the black-on-dark-grey unreadable button).

### 2. Redesigned `GroupChatScreen` & `_GroupInfoSheet` (Desktop 2-Pane + Modern Composer)
- Redesigned `GroupChatScreen` (`app-windows/lib/screens/group_chat_screen.dart` and `app-android/lib/screens/group_chat_screen.dart`) to match the `ChatScreen` visual language:
  - **Responsive 2-Pane Split Layout (`maxWidth >= 860`)**: Displays the left `Conversations` sidebar (`280px` wide) listing both **`DEVICE GROUPS`** and **`DIRECT MESSAGES`**, so desktop users can switch between groups and 1:1 chats without leaving the chat view. Also added **`DEVICE GROUPS`** to `ChatScreen`'s desktop sidebar (`app-windows/lib/screens/chat_screen.dart`).
  - **Centered Chat Feed & Composer**: Constrains the message feed (`maxWidth: 900`) and composer bar (`maxWidth: 880`) instead of stretching edge-to-edge across wide desktop windows; supports desktop drag-and-drop (`DropTarget`) with a translucent teal drop overlay on Windows.
  - **Quick Attachment Chips + Rounded Composer**: Added `Photos`, `Files`, and `Folder` quick action pills alongside the `group_chat_attach_button` popup menu and a rounded input pill (`BesideColors.bgPrimary` with `1px` border).
  - **Centered Floating `_GroupInfoSheet` & `_showAddDevicesModal`**: Replaced bottom-anchored sheets with centered floating modal cards (`maxWidth: 460`) featuring `BesideDeviceAvatar`, `Online`/`Offline` badges, inline group rename dialog, `+ Add Devices` modal, member removal confirmation, and a `44px`-tall `Delete Group` danger button.

### 3. Automatic Cross-Device Group Synchronization & Group Message/File Routing
- Implemented automatic local-LAN group synchronization in `BesideState` (`app-windows/lib/state/beside_state.dart` and `app-android/lib/state/beside_state.dart`):
  - **Automatic Group Sync (`__beside_group_ctrl__:`)**: Creating, renaming, adding/removing members, or deleting a group automatically broadcasts a signed/encrypted control payload over the TLS 1.3 channel to all online paired member devices. Every member's `memberFingerprints` list is automatically perspective-adjusted on arrival so each member sees the creator and all other members in the shared group without manually recreating it.
  - **Deferred Sync on Peer Discovery**: When a paired member device comes online (`PeerDiscoveryEventType.peerFound`), `BesideState` automatically syncs any shared groups it belongs to.
  - **Shared Group Chat & File Routing (`__beside_group_msg__:`)**: Group text messages and group file transfers include group routing metadata so receiving member devices automatically upsert the group (if needed) and route incoming messages and files directly into the shared `GroupChatScreen` (`group.id`) with sender attribution (`senderFingerprint` / `senderName`) rather than fragmenting them across separate 1:1 chats.
- **Verification**:
  - `flutter analyze`: **No issues found!** on both `app-windows` and `app-android`.
  - `flutter test test/group_chat_test.dart test/step2_step3_multi_peer_and_groups_test.dart`: **16 passed, 0 failed** on both `app-windows` and `app-android`.

---

## UI Ash-Theme Polish, Header Unification, License Masking & Mobile Chat Refinements (2026-11-11)

### Status: 100% COMPLETE & VERIFIED

### 1. Ash-Themed Multi-Select Action Bar (Removed Radiant Gradient)
- Redesigned `_buildMultiSelectActionBar` on both `app-windows` and `app-android` (`home_screen.dart`):
  - Removed the loud teal gradient background (`LinearGradient`) and high-contrast green border.
  - Replaced with Beside's silver/ash card theme: `color: BesideColors.surface` (`#16181D`), subtle border (`Border.all(color: BesideColors.border, width: 1.0)`), and clean surface container for the checkmark badge.

### 2. Header Unification & Direct Message / Group Picker Integration
- **Removed Duplicate Header Button on Windows Desktop**: Eliminated the redundant second chat button from the Windows AppBar header.
- **Unified "Chats & Groups" Entrypoint**: Updated `appbar_chat_button` on Windows and Android to use `Icons.forum_rounded` with tooltip `'Chats & Groups'` and unread badge count, opening `ConversationsScreen` where both Groups and Direct Messages live.
- **Group Support in "Send Direct Message / Text Note"**:
  - Updated `_onDropzoneSendMessage` and `_showPeerPickerModal` on Windows and Android to show both `Devices` and `Groups` tabs.
  - Tapping a group card or clicking `"Chat >"` in the Groups tab directly opens `GroupChatScreen.show(context, widget.state, group)`, enabling users to chat with groups without having to manually navigate away.

### 3. Beside Pro License Card Redesign & Security Masking
- **Addressed License ID Visibility**: The raw Gumroad license key is a private credential that should never be shown in plain text, as screenshots or screen shares could expose it and allow unauthorized device activations.
- **Masked License Display**: In `settings_sheet.dart` on Android and Windows, the license ID is securely masked (`GUM-••••-soxg`) and displayed alongside `'Unlimited transfers'`.
- **Reduced Card Height by ~50%**: Restructured the banner to use Beside's ash card surface (`BesideColors.surface`, `BesideColors.cardShadow`, `BesideColors.emerald.withValues(alpha: 0.35)` border), a single-line ellipsis subtitle, and compact action buttons (`Check Status` + `License`), eliminating the vertical stretch on mobile screens.

### 4. Mobile & Desktop Group Chat Message Bubble Polish
- Redesigned `_buildChatBubble` in `group_chat_screen.dart` (`app-android` and `app-windows`):
  - Eliminated the awkward nested box-inside-a-box styling and loud dark-green backgrounds for file messages.
  - Rendered file messages as sleek, single-container ash cards (`BesideColors.surface` / `BesideColors.surfaceRaised`, `border: Border.all(color: isOutgoing ? BesideColors.teal.withValues(alpha: 0.35) : BesideColors.borderSubtle)`), featuring clean file icons, bold filenames, size details, timestamp, double checkmarks, and tap-to-open/reveal.
  - Polished text message bubbles with copy action button and haptic feedback.

### 5. Verification
- `flutter analyze`: **No issues found!** on `app-windows` (4 items) and `app-android` (3 items).
- `flutter test test/group_chat_test.dart test/step2_step3_multi_peer_and_groups_test.dart test/pro_license_ui_test.dart`:
  - `app-windows`: **31 passed, 0 failed**.
  - `app-android`: **31 passed, 0 failed**.




