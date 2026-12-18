# Security design (v0.2)

## 1. Model
Three separate steps: (1) discovery, (2) cryptographic identity verification, (3) transfer authorisation.
Being on the same local network or Wi-Fi is not authorisation. Discovered devices are never trusted automatically.

## 2. Identity & Storage
- Each device generates an Ed25519 keypair and self-signed X.509 certificate on first launch. Identity = SHA-256 fingerprint of the SubjectPublicKeyInfo (SPKI).
- Peers pin fingerprints in a local trust store; no certificate authorities.
- Revocation = deleting the stored fingerprint from the trust store. Revocation takes effect immediately on the next connection without restarting the listener.
- **Windows Private Key Storage**: On Windows, the device private key is encrypted via the Windows Data Protection API (DPAPI, saved as `device_key.enc`). On Android, the private key is encrypted via Android Keystore AES-256-GCM (`device_key.enc`). DPAPI ties the encryption key strictly to the local Windows user account, preventing other user accounts on the machine from accessing the key.
- **Trust Store Storage & OS Permissions**: Paired peer fingerprints are stored in plain JSON (`trust_store.json`). Beside relies on standard operating-system-level user account isolation and file system DACLs to protect the trust store from unauthorized modification. Note that DPAPI and Keystore protect the private key at rest against other OS user accounts on the machine and offline physical disk theft; any process executing within the same OS user context has access to the user's DPAPI key, and file-write access allows modifying the plain-JSON trust store. Beside relies on standard OS user boundaries.
- **Trust Store Corruption**: If the trust store is corrupted, it fails closed, backs up the corrupt file to `trust_store.json.corrupt.<timestamp>`, prints a prominent warning that paired devices were reset, and starts empty.

## 3. Pairing Security
- **First Contact**: Two unknown devices become `Paired` using an 8-digit Short Authentication String (SAS) compared on both device screens.
- **Commit-then-Reveal Protocol**:
  1. Both sides exchange SHA-256 commitments of `(random nonce || local SPKI fingerprint)`.
  2. Both sides reveal their 32-byte random nonces and verify the commitments.
  3. The displayed 8-digit code is derived from TLS 1.3 Exported Keying Material (RFC 8446) combined with both nonces.
  4. Humans compare the 8 digits on both screens.
  5. The SAS code is NEVER transmitted in any wire message.
  6. The peer is saved to the trust store only after:
     (a) the local user confirms the code matches; AND
     (b) the peer's `PairingConfirm` arrives with `user_confirmed = true`.
- **Reason for Commit-then-Reveal and 8 Digits**:
  A shorter code or a code derived solely from TLS session parameters could be ground by an active in-path attacker who manipulates TLS handshake parameters. By committing to random nonces before revealing them, neither party can adapt their nonce to influence the resulting SAS code. Using 8 digits ($10^8$ combinations) makes random collision guessing or online brute force negligible ($10^{-8}$).
- **Threat Model: What it Stops**:
  - **Active Man-in-the-Middle (MITM)**: An attacker proxying TLS sessions terminates separate TLS handshakes with different master secrets. Exported keying material differs, causing mismatched 8-digit codes with probability $1 - 10^{-8}$.
  - **Nonce Grinding / Adaptation**: Commitments bind nonces to fingerprints prior to revelation.
  - **Replay Attacks**: Fresh ephemeral TLS keys and fresh random nonces per session prevent reuse of past confirmations.
- **Assumptions and Limits (What it does NOT stop)**:
  - **User Error**: If a user clicks confirm without reading and comparing the 8 digits, a MITM attack succeeds.
  - **Visual Observation / Shoulder Surfing**: An adversary physically observing the screen can confirm on a rogue endpoint within the 60-second window.
  - **Compromised Endpoints**: Malware running on either endpoint with access to memory or the filesystem can extract decrypted keys or bypass prompts.
  - **Post-Pairing Device Theft**: Pairing establishes persistent authorization until revoked. A stolen paired device must be manually revoked.
- **Asymmetric Dropped Connections**: If a network drop occurs after one party confirms and saves the peer, but before the second party's confirmation completes, one device may be paired while the other is not. The unpaired side will reject subsequent transfer attempts until pairing is re-run.

## 4. Session & Transport
- TLS 1.3 strictly required (TLS 1.2 rejected). Mutual authentication mandatory on all connections.
- ALPN routing:
  - `beside-pair/1`: Pairing connections. Handshake verifier validates cryptographic signatures via the crypto provider (`ring`), requires client certificate, but allows unpinned peers. Only permitted when an explicit 60-second pairing window is opened (max one connection attempt).
  - `beside/1`: Transfer connections. Handshake verifier enforces pinned SPKI fingerprints from the trust store.
- No custom cryptography. Uses `rustls` (with `ring` provider).

## 5. Receiving & Privacy
- Explicit approval by default for every transfer, displaying sender identity and preview.
- Trusted auto-accept is NOT built in v1 (per docs/open-decisions.md).
- Control messages capped at 64 KB; malformed input closes the connection safely.
- Filenames sanitized (no traversal, no Windows reserved names, $\le 255$ bytes); write to `.part`, verify SHA-256, atomic rename with `create_new` collision avoidance; delete partials on failure and startup.
- **Zero-Logging Rule**: Never log file contents, secrets, private keys, exported keying material, nonces, commitments, or the 8-digit SAS code. The SAS code is displayed only to the user's interactive terminal.
