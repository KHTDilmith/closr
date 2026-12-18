# DOCS_PROGRESS.md: Documentation Audit & Progress Log

## Summary of Audit Pass (2026-11-11)

### 1. Ground Truth Baseline
- Extracted exact Free vs Pro limits from `core/src/identity/license.rs`:
  - `FREE_MAX_FILE_SIZE_BYTES = 1_048_576` (1 MB)
  - `FREE_MAX_FILES_PER_TRANSFER = 1`
  - `FREE_MAX_TEXT_CHARS = 40`
  - `FREE_MAX_TRUSTED_DEVICES = 1`
  - `FREE_MAX_RECIPIENTS_PER_TRANSFER = 1`
  - `FREE_MAX_DEVICE_GROUPS = 0`
- Produced `FEATURES_VERIFIED.md` with full traceability to codebase and tests.

### 2. Repo Documentation
- **Files reviewed**: `README.md`, `docs/product-spec.md`, `docs/requirements.md`, `docs/architecture.md`, `docs/security.md`, `docs/protocol-spec.md`, `docs/roadmap.md`, `docs/manual_qa_multi_share.md`.
- **Changes**:
  - Validated that no unverified speed or battery numbers are present.
  - Formulated comprehensive manual QA checklist in `docs/manual_qa_multi_share.md`.
  - Verified wire-protocol stability (TLS 1.3 frame format untouched; zero wire changes for multi-send or groups).

### 3. Website & Cloudflare Worker Web Pages (`web/src/templates/`)
- **Files reviewed**: `web/src/templates/home.ts`, `support.ts`, `devices.ts`, `security.ts`, `privacy.ts`, `terms.ts`, `refunds.ts`.
- **Evidence**:
  - `home.ts` comparison table aligns with `core/src/identity/license.rs` limits.
  - Multi-Device Sharing and Custom Device Groups are accurately presented under Beside Pro.
  - `support.ts` documents simultaneous multi-device fanout, device group setup, mDNS ports (UDP 5353), transfer port (TCP 61734/ephemeral), subnet/AP-isolation troubleshooting, and Windows Explorer context menu.
  - Checked that pricing ($14.99 lifetime / 5 devices) and refund text were left untouched per prompt instructions.

### 4. In-App User Facing Text
- **Files reviewed**:
  - `app-windows/lib/screens/home_screen.dart`
  - `app-android/lib/screens/home_screen.dart`
  - `app-windows/lib/screens/multi_peer_transfer_sheet.dart`
  - `app-android/lib/screens/multi_peer_transfer_sheet.dart`
  - `app-windows/lib/screens/pro_upgrade_sheet.dart`
  - `app-android/lib/screens/pro_upgrade_sheet.dart`
  - `app-windows/lib/screens/splash_screen.dart`
  - `app-android/lib/screens/splash_screen.dart`
- **Verification**:
  - Raw developer/FFI errors (e.g. `Bad state: flutter_rust_bridge has not been initialized`) are guarded; user-friendly copy ("Beside couldn't start", "The cryptographic engine failed to initialize") is displayed with technical logs accessible only under "Copy error details".
  - Multi-select actions provide clear user feedback ("Pair with <Name> first to send files", Pro upgrade prompts).
  - Responsive layouts tested for small Android screens and wide desktop displays without layout overflows.

## Decisions Made
1. **Decision D-DOC-01**: Documented Device Groups as strictly local. Explicitly stated in docs that group names, IDs, and membership are never broadcast over the network.
2. **Decision D-DOC-02**: Stated that offline group members are recorded as Failed ("Device offline") and accounted for in the session summary, with individual retry as the recovery action.
3. **Decision D-DOC-03**: Retained all existing pricing, refund, and license terms without modification, assigning them to `NEEDS_HUMAN` review.
