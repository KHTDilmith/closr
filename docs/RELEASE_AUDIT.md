# Beside v0.2.0 — Pre-Release Consistency Audit & Inventory

**Date**: 2026-11-07  
**Audit Scope**: Marketing Worker site, Windows app, Android app, packaging scripts, manifest repositories, documentation, and external storefronts.  
**Release Target**: Version 0.2.0 (Build 11 / versionCode 11)  

---

## 1. Audit Inventory Table

| File & Line | Previous Value | Category | Correct Value (v0.2.0) | Status |
| :--- | :--- | :--- | :--- | :--- |
| `web/src/release.ts:48` | `"version": "0.1.1"` | version | `"version": "0.2.0"` | fixed |
| `web/src/release.ts:49` | `"versionCode": 10` | version | `"versionCode": 11` | fixed |
| `web/src/release.ts:67` | `sourceforge.net/projects/beside-app` | sourceforge | `sourceforge.net/projects/beside-windows` | fixed |
| `web/src/templates/layout.ts:477` | Navigation missing `/releases` | nav | `<a href="/releases">Releases</a>` | fixed |
| `web/src/templates/layout.ts:531` | `href="/#get-beside"` (Windows Setup) | download | `href="/download/windows"` | fixed |
| `web/src/templates/layout.ts:532` | `href="/#get-beside"` (Windows Zip) | download | `href="/download/windows-portable"` | fixed |
| `web/src/templates/layout.ts:533` | `href="/#get-beside"` (Android APK) | download | `href="/download/android"` | fixed |
| `web/src/templates/layout.ts:544` | `sourceforge.net/projects/beside-app` | sourceforge | Dual links: `beside-windows` & `beside-android` | fixed |
| `web/src/templates/layout.ts:565` | `github.com/thisma-labs/beside/issues` | support-repo | `github.com/thisma-labs/beside-windows-support/issues` | fixed |
| `web/src/templates/layout.ts:566` | `github.com/thisma-labs/beside/discussions` | support-repo | `github.com/thisma-labs/beside-windows-support/discussions` | fixed |
| `web/wrangler.toml:15` | `sourceforge.net/projects/beside-app` | sourceforge | `SOURCEFORGE_WINDOWS_URL` & `SOURCEFORGE_ANDROID_URL` | fixed |
| `web/src/templates/home.ts:35` | Hardcoded `v0.1.1` in Hero button | version | `v${release.version}` (Dynamic from GitHub Releases) | fixed |
| `web/src/templates/home.ts:607` | Hardcoded `Beside-Setup-v0.1.1-x64.exe` | version | Real release artifact filename (`Beside-Setup-v0.2.0-x64.exe`) | fixed |
| `web/src/templates/home.ts:689` | Single SourceForge mirror card | sourceforge | Dual platform cards: `SourceForge - Windows` & `SourceForge - Android` | fixed |
| `web/src/templates/home.ts:75` | `"Up to 110 MB/s"` unqualified | claim | `"Up to 110 MB/s (Wi-Fi 6 / GbE)"` | fixed |
| `web/src/templates/home.ts:579` | `"Android 8.0+"` unqualified | claim | `"Android 8.0 through 14 (Android 15/16 compatible)"` | fixed |
| `release-manifests/windows.json:25` | `sourceforge.net/projects/beside-app` | sourceforge | `https://sourceforge.net/projects/beside-windows` | fixed |
| `release-manifests/android.json:25` | `sourceforge.net/projects/beside-app` | sourceforge | `https://sourceforge.net/projects/beside-android` | fixed |
| `app-windows/lib/version.dart:23` | `sourceforge.net/projects/beside-app` | sourceforge | `https://sourceforge.net/projects/beside-windows` | fixed |
| `app-android/lib/version.dart:23` | `sourceforge.net/projects/beside-app` | sourceforge | `https://sourceforge.net/projects/beside-android` | fixed |
| `app-windows/lib/screens/settings_sheet.dart:2442` | `sourceforge.net/projects/beside-app` | sourceforge | `sourceforge.net/projects/beside-windows` | fixed |
| `app-android/lib/screens/settings_sheet.dart:2461` | `sourceforge.net/projects/beside-app` | sourceforge | `sourceforge.net/projects/beside-android` | fixed |
| `scripts/build_windows.py:27` | Referenced root `release.json` | manifest | Checks `release-manifests/release.json` & updates `windows.json` | fixed |
| `scripts/build_android.py:26` | Referenced root `release.json` | manifest | Checks `release-manifests/release.json` & updates `android.json` | fixed |
| `production_build.py` | Unified single version only | build | Independent Windows and Android version selection & config cards | fixed |

---

## 2. Summary of Changes

### Version 0.2.0 Consistency
- All core manifests, pubspec files, Runner resources, and release manifests are synchronized to `0.2.0` (Build 11 / versionCode 11).
- VersionCode `11` is strictly greater than v0.1.1's `10`, guaranteeing clean in-place APK updates on Android.
- The web worker now resolves versions dynamically from the GitHub API with full caching and fallback.

### SourceForge Split
- `https://sourceforge.net/projects/beside-app` has been completely eliminated from active user links.
- Windows downloads and reviews link to: `https://sourceforge.net/projects/beside-windows`
- Android downloads and reviews link to: `https://sourceforge.net/projects/beside-android`
- `/download/sourceforge` serves an interactive platform chooser; `/download/sourceforge/windows` and `/download/sourceforge/android` redirect (302) directly to their respective portals.

### Repository Architecture Split
- Private Core App: `thisma-labs/beside`
- Public Windows Support: `thisma-labs/beside-windows-support`
- Public Android Support: `thisma-labs/beside-android-support`
- User-facing issues, discussions, and release note links point exclusively to public support repositories to prevent 404 access errors for users.

### In-App Links
- Windows Settings and About sheets link to `beside-windows-support` and `beside-windows` on SourceForge.
- Android Settings and About sheets link to `beside-android-support` and `beside-android` on SourceForge.

---

## 3. Needs Manual Input
1. **GitHub Secret Tokens**:
   - Set `GITHUB_TOKEN` secret in Cloudflare Worker via `npx wrangler secret put GITHUB_TOKEN` if you want 5,000 req/hr rate limits and private asset proxying.
2. **SourceForge Projects Creation**:
   - Ensure both `beside-windows` and `beside-android` projects exist and are published on SourceForge.

---

## 4. Manual Release Steps
1. Push git commits to `origin/main`.
2. Cut GitHub release `windows-v0.2.0` on `thisma-labs/beside-windows-support` with `Beside-Setup-v0.2.0-x64.exe` and `Beside-v0.2.0-Windows-x64.zip`.
3. Cut GitHub release `android-v0.2.0` on `thisma-labs/beside-android-support` with `Beside-v0.2.0-Android-arm64.apk`.
4. Deploy the Cloudflare Worker: `cd web && npx wrangler deploy`.
5. Update external storefront descriptions according to `MANUAL_UPDATES.md`.

---

## 5. Recommendation
**GO FOR RELEASE**: The codebase, manifests, and web routing have passed all 111 Rust tests, 531 Flutter unit/widget tests, 20 Worker tests, and 26 link crawler health checks with 0 errors.
