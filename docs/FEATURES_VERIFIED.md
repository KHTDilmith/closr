# FEATURES_VERIFIED.md: Ground Truth Product Matrix

This document is derived directly from the code (`core/src/identity/license.rs`, `core/src/transfer/`, `app-windows/`, `app-android/`) and test suites. It serves as the single source of truth for all documentation, marketing materials, and UI copy.

## Feature Matrix

| Feature | Status | Evidence (Code / Test) | Platforms | Tier | Verified Limits & Rules |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **P2P File Transfer** | SHIPPED | `core/src/transfer/sender.rs`, `receiver.rs` | Windows, Android | Free & Pro | Free: max 1 file, max 1 MB (`FREE_MAX_FILE_SIZE_BYTES = 1_048_576`). Pro: Unlimited file size & count. |
| **Folder / Directory Transfer** | SHIPPED | `core/src/transfer/batch_transfer_tests.rs` | Windows, Android | Pro Only | Free tier blocks directory selection (`FREE_MAX_FILES_PER_TRANSFER = 1`). Pro: preserves relative paths & timestamps. |
| **Direct Text Messaging & Chat** | SHIPPED | `core/src/transfer/transfer_tests.rs:test_send_and_receive_text_after_approval` | Windows, Android | Free & Pro | Free: max 40 characters (`FREE_MAX_TEXT_CHARS = 40`). Pro: Unlimited text messages. Max 500 stored messages per peer. |
| **Device Pairing & Mutual Trust** | SHIPPED | `core/src/identity/pairing.rs`, `trust_store.rs` | Windows, Android | Free & Pro | Free: max 1 trusted/paired device (`FREE_MAX_TRUSTED_DEVICES = 1`). Pro: Unlimited paired devices. Pinned SPKI TLS 1.3 fingerprints + 8-digit SAS verification. |
| **Local Device Discovery** | SHIPPED | `core/src/discovery/mdns.rs`, `registry.rs` | Windows, Android | Free & Pro | mDNS / DNS-SD on local network. Screen-off / background re-probe with hysteresis; zero-flicker discovery reset. |
| **Multi-Device Sharing** | SHIPPED | `core/src/transfer/multi_sender.rs`, `rust_bridge/src/api/app_api.rs:send_batch_to_multiple_peers` | Windows, Android | Pro Only | Free: max 1 recipient per transfer (`FREE_MAX_RECIPIENTS_PER_TRANSFER = 1`). Selecting >1 recipient triggers `BESIDE_PRO_REQUIRED`. |
| **Device Groups** | SHIPPED | `app-windows/lib/models/device_group.dart`, `app-android/lib/models/device_group.dart` | Windows, Android | Pro Only | Free: 0 device groups allowed (`FREE_MAX_DEVICE_GROUPS = 0`). Groups are strictly local (never sent over wire). Offline members recorded as Failed with summary accounting. |
| **Auto-Accept for Trusted Devices** | SHIPPED | `core/src/identity/license.rs`, `beside_state.dart` | Windows, Android | Pro Only | Disabled by default. Unpaired devices are NEVER auto-accepted under any circumstances. |
| **Custom Save Directory** | SHIPPED | `beside_state.dart:setSaveDirectory` | Windows, Android | Pro Only | Free tier uses system default downloads directory. Pro allows custom destination folder. |
| **Grouped History & Expandable Details** | SHIPPED | `lib/models/history_item.dart:BesideHistoryItem` | Windows, Android | Free & Pro | Consolidated entry for multi-peer transfers ("Sent X files to N devices") with expandable per-peer status. Fully backward compatible with legacy history.json. |
| **Modified File Detection on Retry** | SHIPPED | `core/src/transfer/mod.rs:resnapshot_app_batch_items` | Windows, Android | Free & Pro | Re-checks file mtime & size before retrying failed peer; displays user warning if file changed. |
| **Android Background Notification** | SHIPPED | `app-android/android/.../ForegroundTransferService.kt` | Android | Free & Pro | Aggregated progress notification while transfer active; releases wakelock and cleans up staging directory on finish. |

## Not Built / Deferred Features (Do Not Document as Available)
- Cloud relay / Turn servers (Strictly local-first; no cloud servers exist).
- User accounts, logins, phone numbers, email addresses.
- Internet-wide file routing or NAT hole punching.
