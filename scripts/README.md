# Beside — Scripts and Automation Directory

This directory contains automated tooling for building, testing, auditing, and releasing Beside across Windows and Android.

---

## 1. Production Build Pipeline

> [!TIP]
> To run a build, execute `production_build.bat` (or `python production_build.py`) from the repository root. It provides an interactive version and target picker and automatically coordinates the build scripts below.

| Script | Purpose | Output |
| :--- | :--- | :--- |
| **`build_windows.py`** | Compiles Rust core (`beside-core`, `rust_bridge`), compiles Flutter Windows desktop (`flutter build windows --release`), generates portable ZIP (`Beside-v<ver>-Windows-x64.zip`), and compiles Inno Setup installer (`Beside-Setup-v<ver>-x64.exe`). | `dist/` & `release/<ver>/` |
| **`build_android.py`** | Packages Rust JNI libraries (`librust_bridge.so`), compiles Flutter Android app (`flutter build apk --release --target-platform android-arm64`), signs with release keystore (`apksigner`), and audits Android permissions. | `dist/` & `release/<ver>/` |
| **`build.py`** | Coordinates sequential Windows and Android compilation, preflight tool audits, and summary generation. | Console digest table |
| **`build_spec.md`** | Canonical specification defining allowed binaries, forbidden files (`*.pdb`, `*.ilk`, `*.log`), compression levels, and security guardrails. | Documentation |

---

## 2. Release Management & Distribution

| Script | Purpose | Usage |
| :--- | :--- | :--- |
| **`release.js`** | Canonical manifest and version manager. Updates versions in manifests, syncs platform JSON files, and registers official SHA-256 digests. | `node scripts/release.js sync`<br>`node scripts/release.js bump patch` |
| **`check-release.js`** | Release integrity and credential auditor. Verifies binary headers, file sizes, SHA-256 hashes, and scans all files for API keys, personal paths, or secrets. | `node scripts/check-release.js` |
| **`prepare-release.js`** | Prepares distribution packages and customer support documentation for the public GitHub support repositories. | `node scripts/prepare-release.js all` |
| **`push-support-repos.js`** | Pushes documentation and support site updates to independent public GitHub repos (`beside-windows-support` and `beside-android-support`) without leaking private commit history or source code. | `node scripts/push-support-repos.js all` |

---

## 3. Auditing & Quality Verification

| Script | Purpose | Usage |
| :--- | :--- | :--- |
| **`check-links.js`** | Validates internal markdown cross-references and external HTTP documentation links. | `node scripts/check-links.js` |
| **`verify_live.js`** | Tests live HTTP 200 responses and SSL certificates for the Cloudflare Worker web deployment. | `node scripts/verify_live.js` |

---

## 4. Specialized Subdirectories

| Directory | Purpose |
| :--- | :--- |
| **`perf/`** | End-to-end LAN throughput, transfer latency, and memory allocation benchmark harnesses. |
| **`security/`** | Security audit tools, memory safety scanners, and Cargo vulnerability checks. |
| **`tests/`** | Negative test suites and malformed fixture exercises ensuring release gates catch defects (`test-check-release-negative.js`). |
