# DOCS_INVENTORY.md: Comprehensive Documentation & Text Inventory

Every document, webpage, store text, and in-app string file inventoried against the codebase and `FEATURES_VERIFIED.md`.

## 1. Repository & Architectural Docs (`docs/`, root)

| Path | Primary Claims | Code Trace / Status | Verdict | Action Taken / Needed |
| :--- | :--- | :--- | :--- | :--- |
| `README.md` | P2P local file transfer between Windows PC & Android over mTLS 1.3, zero cloud, 64 KB RAM streaming. Describes 3-column Windows UI, Android tabs, Explorer context menu, WinRT toasts, Pro pricing. | Matches `core/`, `app-windows/`, `app-android/`. | CORRECT | Verified limits, updated multi-device & device groups notes. |
| `docs/product-spec.md` | Core vision: local-first file and text transfer. Windows PC + Android phone/tablet. No accounts. Privacy and latency goals. | Implemented in Rust core & Flutter apps. | CORRECT | Up to date. |
| `docs/requirements.md` | Functional & non-functional requirements (FR-1 to FR-48, NFR-1 to NFR-15), Free vs Pro limits. | Matches `core/src/identity/license.rs`. | CORRECT | Includes multi-device sharing and device groups. |
| `docs/architecture.md` | High-level system design: Flutter UI, flutter_rust_bridge, Rust core, rustls, mDNS discovery, TCP streaming. | Verified against workspace crates. | CORRECT | Up to date. |
| `docs/security.md` | Mutual TLS 1.3, pinned SPKI certs, 8-digit SAS pairing, DPAPI on Windows, Android Keystore, path traversal sanitization. | Matches `core/src/crypto/`, `core/src/file_io/sanitize.rs`. | CORRECT | No unverified claims. |
| `docs/SECURITY_AUDIT.md` | Threat model analysis: MITM attacks, rogue devices, adversarial path traversal, memory exhaustion. | Confirmed by unit tests in `core/tests/adversarial_fixture_tests.rs`. | CORRECT | Up to date. |
| `docs/protocol-spec.md` | Framing protocol, CBOR-free JSON control messages, length-prefixed streaming chunks, typed error alerts. | Verified against `core/src/framing/`. | CORRECT | Wire protocol is unchanged across v0.2.0. |
| `docs/roadmap.md` | Milestones and gates: 1a (Multi-recipient engine), 1b (Bridge fan-out), 1c (Lifecycle/cleanup), 2 (Multi-peer UI), 3 (Device Groups). | Steps 1a through 3 completed. | CORRECT | Reflects completion of Steps 1-3. |
| `docs/devices.md` | Test matrix of hardware: Windows 11 PCs, Redmi Note 11 (MIUI/HyperOS), Android tablets. | Real hardware specs recorded. | CORRECT | Up to date. |
| `docs/BUILDING.md` | Build setup for Flutter, Cargo, cargo-ndk, Windows SDK, Android NDK 28. | Tested and operational in environment. | CORRECT | Up to date. |
| `docs/RELEASING.md` | Release checklist: version bumps, build signing, artifacts, checksums. | Followed for v0.2.0. | CORRECT | Up to date. |
| `CHANGELOG.md` | Chronological release notes and changes. | Documented v0.3.0 (kernel atomic rename, TCP_NODELAY, physical benchmark suite), v0.2.0, and v0.1.1. | CORRECT | Up to date for v0.3.0. |
| `docs/manual_qa_multi_share.md` | Manual test checklist for 2+ devices, decline, mid-transfer Wi-Fi kill, cancel, modified file, Android notification. | Created specifically for physical device QA. | CORRECT | Shipped. |
| `docs/performance_baseline_v030.md` | Comprehensive 30-run physical Wi-Fi benchmark baseline & optimization report on Redmi Note 11 (Android 13) and Windows 11. | Measured via physical 2.4 GHz Wi-Fi link. | CORRECT | Added for v0.3.0 performance audit. |

## 2. Website & Cloudflare Worker Web Pages (`web/src/templates/`)

| Path | Primary Claims | Code Trace / Status | Verdict | Action Taken / Needed |
| :--- | :--- | :--- | :--- | :--- |
| `web/src/templates/home.ts` | Flagship landing page: wire-speed transfers, 64 KB RAM streaming, security highlights, feature comparison table (Free: 1 MB, 1 file, 40 chars, 1 paired peer, 1 recipient, 0 groups; Pro: unlimited). | Matches `FREE_MAX_*` constants in `core/src/identity/license.rs`. | CORRECT | Table accurately reflects Multi-Device Sharing & Device Groups. |
| `web/src/templates/support.ts` | Troubleshooting, how-to guides, Wi-Fi subnet verification, AP/client isolation, Windows Explorer context menu, multi-device fanout, device groups. | Verified against network & UI features. | CORRECT | Explains local-only nature of groups and skip logic for offline devices. |
| `web/src/templates/devices.ts` | Supported device platforms and OS requirements (Windows 10/11 x64, Android 8.0+ arm64-v8a). | Confirmed in build configs (`minSdk = 26`). | CORRECT | Up to date. |
| `web/src/templates/privacy.ts` | Privacy policy: zero telemetry, zero analytics, zero external network connections, local storage only. | Verified in `beside-core` dependencies (no analytics SDKs). | CORRECT | Accurate description of local-first operation. |
| `web/src/templates/security.ts` | Cryptographic specifications: mTLS 1.3, curve25519, SPKI SHA-256 fingerprinting, SAS numeric verification. | Verified against `core/src/crypto/`. | CORRECT | Factually grounded. |
| `web/src/templates/terms.ts` | Terms of service and software licensing conditions. | Standard software terms. | CORRECT | Untouched (NEEDS_HUMAN for legal modifications). |
| `web/src/templates/refunds.ts` | Refund policy for Beside Pro licenses. | Untouched per prompt constraints. | CORRECT | Listed under NEEDS_HUMAN. |
| `web/src/templates/releases.ts` | Release archive and download links. | Dynamically populated from GitHub releases API. | CORRECT | Functional. |

## 3. In-App User-Facing Text & Sheets (`app-windows/` & `app-android/`)

| Path | Primary Claims | Code Trace / Status | Verdict | Action Taken / Needed |
| :--- | :--- | :--- | :--- | :--- |
| `pro_upgrade_sheet.dart` | Beside Pro benefits: Unlimited file size, unlimited files per transfer, folder trees, unlimited text, unlimited paired devices, multi-device sharing, device groups. | Matches `license.rs` and `BesideState`. | CORRECT | In both Windows and Android apps. |
| `home_screen.dart` | Multi-select toggle, "N devices selected", "Send Files", "Send Folder", group pills ("Office (2/3 online)"), offline member warnings. | Verified in tests `step2_step3_multi_peer_and_groups_test.dart`. | CORRECT | Friendly error dialogs; technical errors behind "Copy error details". |
| `multi_peer_transfer_sheet.dart` | Live aggregated progress ("1 of 3 delivered · 1 transferring · 1 queued"), individual peer status chips, Cancel and Retry with file-changed warning. | Verified in `step2_step3_multi_peer_and_groups_test.dart`. | CORRECT | Completely parity across Windows & Android. |
| `splash_screen.dart` | Friendly startup failure ("Beside couldn't start", "The cryptographic engine failed to initialize..."), action buttons: "Try again", "Create new identity", technical details behind "Copy error details". | Verified in `splash_screen_error_and_recovery_test.dart`. | CORRECT | Zero raw FFI jargon exposed to user. |
| `settings_sheet.dart` | Device settings: device name, auto-accept toggle (Pro), custom download location (Pro), clear history, clear chat, blocked devices. | Verified in settings tests. | CORRECT | Up to date. |
| `history_sheet.dart` | Grouped history item ("Sent X files to N devices (Y delivered, Z failed)"), expandable per-peer cards, backward compatibility with older history.json items. | Verified in `activity_and_onboarding_test.dart`. | CORRECT | Fully backward compatible. |
| `ForegroundTransferService.kt` | Android notification: "Beside: Sharing with N devices", progress bar, cancel action. Stops when last transfer finishes. | Verified in Android lifecycle tests. | CORRECT | Parity with requirements. |
