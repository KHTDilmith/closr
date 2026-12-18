# Beside Release & Worker Architecture — Implementation Notes

**Date**: 2026-11-07  
**Version**: Beside v0.2.0  
**Domain**: https://beside-license-worker.khthisald.workers.dev  

---

## 1. Discovered Architecture

### 1.1 Cloudflare Worker (`web/`)
- **Runtime**: Cloudflare Workers (TypeScript / ES modules)
- **Database**: Cloudflare D1 (`beside-licenses-db`, binding `DB`, id `adc97858-3bdd-46e9-ad9d-d1bec87b5dce`)
- **Existing Routes**:
  - `/` — Homepage SSR with dynamic release attributes, hero mockups, feature cards, pricing table, download cards, storefront mirrors.
  - `/releases` — Complete release version history with markdown changelog, asset downloads, filters, and older-version guidance.
  - `/api/releases` — Paginated JSON API for GitHub releases.
  - `/api/releases/latest` & `/latest.json` — Latest release metadata.
  - `/releases.atom` — Atom XML syndication feed for release updates.
  - `/download/:platform` & `/download/:platform/:version` — Direct asset resolvers (with `/download/windows`, `/download/windows-portable`, `/download/android` compatibility).
  - `/download/sourceforge` — Interactive platform chooser pointing to the dedicated Windows and Android SourceForge project pages.
  - `/buy/gumroad`, `/buy/itch`, `/buy/lemonsqueezy` — External checkout redirects.
  - `/devices`, `/manage` — Self-service device activation portal.
  - `/support`, `/support/desktop`, `/support/mobile` — Platform troubleshooting and network diagnostic documentation.
  - `/security`, `/privacy`, `/terms`, `/refunds` — Cryptographic doctrine, privacy guarantees, legal terms.
  - `/api/v1/activate`, `/api/v1/validate`, `/api/v1/deactivate`, `/api/v1/portal/*` — Ed25519 license activation protocol.
- **Environment Bindings & Secrets**:
  - `DB`: D1Database
  - `VENDOR_PRIVATE_KEY_SEED_HEX`: 64-char hex Ed25519 private seed
  - `ADMIN_API_TOKEN`: Secret token for administrative operations
  - `GITHUB_REPO`: Target GitHub repository (default: `thisma-labs/beside-windows-support` or `thisma-labs/beside`)
  - `GITHUB_TOKEN`: (Optional) GitHub personal access token for 5,000 req/hr rate limits and private release proxying
  - `SOURCEFORGE_WINDOWS_URL`: `https://sourceforge.net/projects/beside-windows`
  - `SOURCEFORGE_ANDROID_URL`: `https://sourceforge.net/projects/beside-android`

### 1.2 GitHub Repository Layout & Visibility
- **App Core Repository**: `thisma-labs/beside` (Private source code repository)
- **Windows Support & Releases**: `thisma-labs/beside-windows-support` (Public issues, discussions, Windows releases)
- **Android Support & Releases**: `thisma-labs/beside-android-support` (Public issues, discussions, Android releases)
- **Release Strategy**:
  - Worker fetches releases from GitHub API server-side using caching (Cache API + in-memory stale-while-revalidate) with a fallback to `CURRENT_RELEASE` from `web/src/release.ts` if GitHub is unreachable or rate-limited.
  - Visitors never make client-side calls to GitHub, maintaining our Zero Telemetry and No Cookies privacy guarantees.

---

## 2. Release Asset Naming & Classification
Official binary naming patterns for Beside v0.2.0:
1. **Windows Setup (x64)**: `Beside-Setup-v{version}-x64.exe` (Inno Setup Installer) -> `windows-setup`
2. **Windows Portable (x64)**: `Beside-v{version}-Windows-x64.zip` (Portable ZIP archive) -> `windows-portable`
3. **Android Release APK (arm64-v8a)**: `Beside-v{version}-Android-arm64.apk` (Release Signed APK) -> `android-apk`

### SHA-256 Digest Extraction Priority
1. Asset `digest` property if provided by GitHub API (`sha256:...`).
2. Accompanying `SHA256SUMS.txt` / `SHA256SUMS` file asset in the release.
3. Cryptographic hash embedded in release body markdown (`SHA-256: [0-9a-fA-F]{64}`).
4. Fallback: "Checksum not published" (never fabricate or guess digests).

---

## 3. Plan & Key Decisions
1. **Centralized Configuration**: Create `web/src/config.ts` holding all external URLs, repos, mirror links, and fallback constants.
2. **GitHub API Client & Release Service**: Create `web/src/services/github-releases.ts` handling:
   - Server-side GitHub API requests with `User-Agent: Beside-Worker/0.2.0`.
   - Caching with Cache API (TTL 10 min, stale-while-revalidate).
   - Semver sorting and normalization (`v0.2.0` vs `0.2.0`).
   - Markdown parsing and HTML sanitization for changelogs.
   - Atom XML feed generation.
3. **Template Modernization**:
   - Update `web/src/templates/home.ts` to render dynamic release data server-side.
   - Implement `<picture>` tags with media queries (`prefers-color-scheme`) and CSS rules for zero-redundancy image loading.
   - Add Version History Page (`web/src/templates/releases.ts`).
   - Add installation guide accordion (Windows SmartScreen, Android unknown apps, signing certificate fingerprint).
   - Add FAQ and system requirements with factual comparison to LocalSend, Quick Share, KDE Connect.
   - Update `layout.ts` with strict CSP, security headers, corrected footer links (`/download/...`), and dual SourceForge links.
