# Beside Protocol Specification (v1.1)

## 1. Overview
The Beside protocol provides secure, authenticated, local-network transfer of text and files between nearby devices.
It runs directly over TCP wrapped in TLS 1.3 with mutual certificate SubjectPublicKeyInfo (SPKI) fingerprint pinning and out-of-band 8-digit SAS pairing.

### 1.1 Scope for M2a
Milestone M2a introduces interactive pairing between previously `Unknown` devices using an 8-digit Short Authentication String (SAS) with commit-then-reveal.
Connections are manual IP:port (mDNS discovery is M2b).

### 1.2 Protocol Constants
- **Transfer ALPN**: `beside/1`
- **Pairing ALPN**: `beside-pair/1`
- **Protocol Version**: `1`
- **Maximum Control Message Size**: `4,194,304` bytes (4 MB, accommodating batch manifests up to 10,000 entries)
- **Maximum Text Size**: `1,048,576` bytes (1 MB)
- **Maximum Text Preview Length**: `200` characters (Unicode scalar values)
- **Maximum Filename Length**: `255` bytes (UTF-8, after sanitization)
- **Default Stream Chunk Size**: `65,536` bytes (64 KB)
- **Handshake Timeout**: `10` seconds
- **Control Message Read Timeout**: `30` seconds
- **Stalled Stream Timeout**: `30` seconds
- **Response Wait Timeout**: `60` seconds
- **Pairing Window Timeout**: `60` seconds

---

## 2. Cryptographic Identity & Transport Security

### 2.1 Identity Definition
Each device generates a self-signed X.509 certificate on first initialization.
A device's cryptographic identity is defined as:
$$\text{Identity} = \text{SHA-256}(\text{SubjectPublicKeyInfo}_{\text{DER}})$$
encoded as 64 lowercase hexadecimal characters.

The SubjectPublicKeyInfo (SPKI) contains only the public key algorithm identifier and the public key bits, decoupling identity from transient certificate metadata.

### 2.2 TLS 1.3 Requirements & ALPN Routing
- **TLS Version**: TLS 1.3 is strictly required. TLS 1.2 and earlier versions are rejected during handshake negotiation.
- **Mutual Authentication**: Both client and server MUST present certificates during the handshake.
- **ALPN Routing via ClientHello**:
  - The listener inspects the proposed ALPN in ClientHello using `LazyConfigAcceptor`.
  - If ALPN is `beside-pair/1`:
    - Accepted only if a pairing window is currently open (60-second limit, exactly one connection attempt).
    - If no pairing window is open, the handshake is rejected immediately.
    - Verified using pairing verifiers: certificates are validated for cryptographic signature validity via the crypto provider (`ring`), but are not yet required to be in the trust store.
  - If ALPN is `beside/1`:
    - Accepted only if the client's SPKI fingerprint is in the trust store as `Paired`.
    - If unpinned or unknown, the handshake aborts immediately.

### 2.3 8-Digit SAS Derivation (Commit-then-Reveal)
1. **Keying Material Exporter (RFC 8446 §7.5 / RFC 5705)**:
   - Call `export_keying_material`:
     - Label: `b"EXPORTER-beside-pairing-v1"`
     - Context: Lexicographically sorted concatenated SPKI fingerprints:
       $$\text{Context} = \min(FP_A, FP_B) \mathbin{\Vert} \text{":"} \mathbin{\Vert} \max(FP_A, FP_B)$$
     - Output: 32 bytes ($EKM$).
2. **Nonces & Commitments**:
   - Each side generates a 32-byte cryptographically secure random nonce ($N_A, N_B$).
   - Commitment: $C = \text{SHA-256}(N \mathbin{\Vert} FP_{\text{local}})$.
   - Both sides exchange commitments first (`PairingCommitment`).
   - Only after receiving the peer's commitment do they reveal nonces (`PairingReveal`).
   - Each side verifies that $\text{SHA-256}(N_{\text{peer}} \mathbin{\Vert} FP_{\text{peer}}) == C_{\text{peer}}$. If mismatch, abort immediately.
3. **8-Digit SAS Code Computation**:
   $$\text{Combined} = \text{SHA-256}(EKM \mathbin{\Vert} \min(N_A, N_B) \mathbin{\Vert} \max(N_A, N_B))$$
   $$\text{SAS\_Int} = \text{u32::from\_be\_bytes}(\text{Combined}[0..4]) \pmod{100{,}000{,}000}$$
   Formatted as 8 digits with leading zeros: `format!("{:08}", SAS_Int)`.
   The code is strictly displayed on terminal/screens for human comparison. It is NEVER transmitted in wire messages.

---

## 3. Wire Framing & Protocol Isolation

### 3.1 Control Framing
All control messages are length-prefixed JSON frames:
```text
+------------------------------+---------------------------------------+
|  Payload Length (4 bytes, BE)|          JSON Payload (UTF-8)         |
+------------------------------+---------------------------------------+
```
- $0 < L \le 65,536$.
- If $L > 65,536$, connection is closed immediately.

### 3.2 Raw Stream Data
During file and text transfers (post-approval), raw bytes stream directly over the TLS connection.

### 3.3 Strict Mode Isolation
- A connection negotiated with ALPN `beside-pair/1` is exclusively a pairing session. It MAY ONLY exchange pairing messages (`PairingCommitment`, `PairingReveal`, `PairingConfirm`, `PairingAck`, `CancelTransfer`, `ProtocolError`). Receiving any transfer message (`SendTextRequest`, `FileTransferRequest`, etc.) immediately terminates the connection.
- A connection negotiated with ALPN `beside/1` MAY ONLY exchange transfer and session messages. Receiving any pairing message terminates the connection.

---

## 4. Protocol State Machine

```mermaid
stateDiagram-v2
    [*] --> ClientHello : TCP Connect
    ClientHello --> PairingHandshake : ALPN = beside-pair/1 (Window Open)
    ClientHello --> TransferHandshake : ALPN = beside/1 (Paired Peer)
    ClientHello --> [*] : Window Closed or Unknown Peer

    state PairingHandshake {
        [*] --> CommitExchange
        CommitExchange --> RevealExchange : Both Commitments Exchanged
        RevealExchange --> VerifyNonces : Both Nonces Revealed
        VerifyNonces --> HumanCompare : Nonces Match Commitments
        VerifyNonces --> [*] : Commitment Mismatch (Abort)
        HumanCompare --> ConfirmExchange : Code Displayed Locally (8 digits)
        ConfirmExchange --> PairedSaved : Both Sides Confirmed
        ConfirmExchange --> [*] : Either Declined / Timeout (60s)
        PairedSaved --> [*] : PairingAck (Informational)
    }

    state TransferHandshake {
        [*] --> SessionReady : Mutual TLS 1.3 Verified
        SessionReady --> TextTransfer
        SessionReady --> FileTransfer
    }
```

---

## 5. Message Schemas

### 5.1 Pairing Messages (ALPN `beside-pair/1` only)

#### `PairingCommitment`
```json
{
  "type": "pairing_commitment",
  "version": 1,
  "transfer_id": "a8098c1a-f86e-11da-bd1a-00112444be1e",
  "commitment": "b4c102...", 
  "device_name": "Alice's Laptop",
  "instance_id": "d3b07384-d113-4638-a006-2591b65e7146"
}
```
- `commitment`: Hex-encoded SHA-256 hash of `nonce || local_spki_fingerprint`.

#### `PairingReveal`
```json
{
  "type": "pairing_reveal",
  "version": 1,
  "transfer_id": "a8098c1a-f86e-11da-bd1a-00112444be1e",
  "nonce": "e3b0c442..."
}
```
- `nonce`: Hex-encoded 32 random bytes.

#### `PairingConfirm`
```json
{
  "type": "pairing_confirm",
  "version": 1,
  "transfer_id": "a8098c1a-f86e-11da-bd1a-00112444be1e",
  "user_confirmed": true
}
```
- Notice: The 8-digit SAS code is **NOT** included in the message. Humans compare screens.

#### `PairingAck`
```json
{
  "type": "pairing_ack",
  "version": 1,
  "transfer_id": "a8098c1a-f86e-11da-bd1a-00112444be1e",
  "status": "paired"
}
```
- Informational acknowledgement. Saving the peer occurs when user confirmed AND peer confirmed.

### 5.2 Dropped Connection Asymmetry
If the connection abruptly drops after Alice receives Bob's `PairingConfirm` and saves Bob, but before Alice's `PairingConfirm` or `PairingAck` reaches Bob, Alice may be `Paired` with Bob while Bob remains `Unknown` with Alice.
Under this state, any subsequent transfer connection initiated by Alice to Bob will be rejected by Bob at the TLS handshake because Alice is not in Bob's trust store. Re-running the pairing flow resolves this asymmetry.

### 5.3 Transfer Messages (ALPN `beside/1` only)
`SessionInit`, `SessionAck`, `SendTextRequest`, `TransferResponse`, `TransferAck`, `FileTransferRequest`, `FileTransferComplete`, `FileTransferAck`, `CancelTransfer`, `ProtocolError` remain as specified in v1.0.

### 5.4 Batch Transfers & Mid-Send Modification Handling
In batch and folder transfers, files are transmitted sequentially over a single TLS 1.3 session:
1. `BatchManifest`: Manifest containing `relpath`, `size`, and `mtime` for all entries (up to 10,000 files).
2. `BatchFileHeader`: Transmitted before streaming each individual file.
3. `BatchFileSkip`: Sent if an item cannot be opened or was modified before transmission started.
4. `ERROR_FILE_MODIFIED_MID_SEND`: If the sender detects that a file's size or modification timestamp changed while streaming chunks, it immediately sends `FileTransferComplete { sha256_final: "ERROR_FILE_MODIFIED_MID_SEND" }`. The receiver treats this as an invalid digest, safely deletes the `.part` file, and sends back `FileTransferAck { status: HashMismatch }`.
5. `BatchTransferSummary`: Concludes the batch with total succeeded and failed counts.

---

## 6. Collision Resolution & Atomic Finalization Rules
1. Never overwrite existing files under any circumstance (FR-18).
2. Use atomic `create_new = true` semantics on destination paths, retrying with `(1)`, `(2)`, sequentially.
3. Clean up `.part` files immediately on failure and startup.
