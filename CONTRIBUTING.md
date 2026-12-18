# Contributing to Beside

Thank you for your interest in Beside! We welcome bug reports, security disclosures, and documentation enhancements.

---

## 1. Code of Conduct

All contributors and community participants are expected to adhere to the [Code of Conduct](CODE_OF_CONDUCT.md).

---

## 2. Bug Reports & Issues

- Please search existing [GitHub Issues](https://github.com/thisma-labs/beside/issues) before opening a new issue.
- Use the appropriate issue template (Bug Report or Feature Request).
- When reporting bugs, please provide:
  - Operating system and version (e.g., Windows 11 Build 22631, Android 14)
  - Beside version (`v0.1.0`)
  - Steps to reproduce
  - Expected vs actual behavior
  - Diagnostic logs (never include file contents or personal cryptographic keys)

---

## 3. Security Vulnerabilities

Please **do not** open public issues for sensitive security vulnerabilities. Follow our responsible disclosure process in [SECURITY.md](SECURITY.md).

---

## 4. Development Workflow

### Prerequisites
- **Rust**: 1.75+ (`rustup default stable`)
- **Flutter SDK**: 3.13+ (`flutter --version`)
- **Node.js**: 18+ (for release and verification scripts)
- **Windows**: Visual Studio 2022 C++ Build Tools
- **Android**: Android SDK (API 26+, target API 34+), NDK r27b+, `cargo-ndk`

### Building from Source

1. **Build the Rust Core & FFI Bridge**:
   ```powershell
   cargo build -p rust_bridge --release
   ```

2. **Run Tests**:
   ```powershell
   cargo test --workspace
   cd app
   flutter test
   dart analyze
   cd ..
   ```

3. **Build the Windows Executable**:
   ```powershell
   cd app
   flutter build windows --release
   cd ..
   # Copy rust_bridge.dll to runner directory
   Copy-Item target\release\rust_bridge.dll app\build\windows\x64\runner\Release\ -Force
   # Run Beside.exe
   .\app\build\windows\x64\runner\Release\Beside.exe
   ```

4. **Verify Release Standards**:
   ```powershell
   node scripts/check-release.js
   ```

---

## 5. Architectural Invariants

Pull requests modifying code must respect the following core invariants:
- **No Custom Cryptography**: All TLS, AEAD, and hashing must use standard libraries (`rustls`, `ring`, `sha2`).
- **Bounded Memory**: File and batch streaming must use flat, bounded memory (`64 KB` chunks); whole files must never be loaded into RAM.
- **Mutual TLS 1.3 Pinning**: All peer transfers require mutual TLS 1.3 with pinned SHA-256 SPKI fingerprints.
- **Fail-Closed Security**: Corrupted files or untrusted network packets must fail closed safely without compromising user data.
