# Security Policy

Beside is a local-first, peer-to-peer file and text sharing application for Windows and Android engineered by **Thisma Labs**. Security and privacy are foundational to every layer of the protocol and implementation.

---

## Supported Versions

Security updates are provided for the latest release branch on Windows (x64) and Android (ARM64, Android 8.0+ / API 26+).

| Version | Supported |
| ------- | --------- |
| `0.1.x` | Yes       |
| `< 0.1` | Upgrade to latest release |

---

## Cryptographic & Security Architecture

1. **Mutual TLS 1.3 Only (`rustls` + `ring`)**
   - Every peer-to-peer connection negotiates **TLS 1.3** (`rustls::version::TLS13`) with mutual certificate authentication. TLS 1.2 and cleartext connections are strictly rejected.
   - Peers are identified and pinned by the **SHA-256 fingerprint of their X.509 `SubjectPublicKeyInfo` (SPKI)** rather than ephemeral IP addresses or hostnames.

2. **Commit-Then-Reveal SAS Pairing**
   - During initial pairing, both devices exchange SHA-256 commitments of their 256-bit CSPRNG nonces before revealing them (`SHA-256(nonce || spki_fingerprint)`).
   - An **8-digit Short Authentication String (SAS)** is derived from the **TLS 1.3 Exported Keying Material (EKM)** and sorted nonces. The SAS code is never transmitted over the network and must be confirmed by both users within a single-attempt 60-second pairing window.

3. **Hardware-Backed Key Storage**
   - **Windows:** The local ECDSA P-256 private key (`device_key.enc`) is encrypted at rest using **Windows DPAPI** (`CryptProtectData` scoped to the current Windows user).
   - **Android:** The local private key is encrypted using **AES-256-GCM** backed by the **Android Keystore** hardware security module.

4. **Strict Path Sanitization & Bounded Streaming**
   - Incoming filenames and relative paths are validated in Rust before touching the filesystem: directory traversal (`..`), absolute paths, drive letters, UNC paths, NUL/control characters, Unicode BiDi overrides, and Windows reserved device names (`CON`, `NUL`, `COM1..9`, `LPT1..9`, `CONIN$`, `CONOUT$`, `CLOCK$`, etc.) are rejected.
   - Files stream in bounded **64 KB chunks** to a temporary `.part` file with a **10 MB free disk space headroom check**, verify full-file **SHA-256** in constant time, and atomically rename without ever overwriting existing files (`file (1).ext`).

5. **Privacy & Network Boundaries**
   - Beside binds exclusively to `127.0.0.1` or private RFC 1918 LAN IPv4 interfaces (`10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16`).
   - Beside includes zero analytics, telemetry, or cloud relays. The optional in-app update checker queries the GitHub Releases REST API over HTTPS (`api.github.com/repos/thisma-labs/beside/releases`) and verifies downloaded Windows release assets against `SHA256SUMS.txt`.

For the full line-by-line security audit report, see [`docs/SECURITY_AUDIT.md`](docs/SECURITY_AUDIT.md).

---

## Reporting a Vulnerability

Please **do not** open a public GitHub issue for suspected security vulnerabilities.

Instead, report vulnerabilities privately through one of the following channels:
1. **GitHub Private Vulnerability Reporting:** Use the [**Report a vulnerability**](https://github.com/thisma-labs/beside/security/advisories/new) tab on the official GitHub repository.
2. **Direct Security Contact:** Email **khthisald@gmail.com** with the subject line `[SECURITY] Beside Vulnerability Report`.

Please include:
- The affected version and platform (Windows x64 or Android ARM64).
- A clear description of the issue and its potential impact.
- Step-by-step reproduction instructions or a minimal proof-of-concept.

We acknowledge security reports within **48 hours** and aim to publish a verified fix and advisory within **14 days** for confirmed issues.
