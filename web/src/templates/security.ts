/**
 * Tyranox — Security & Cryptographic Architecture Template
 * Route: /security
 */

export function renderSecurityPage(): string {
  return `
  <div class="container">
    <article class="legal-article">
      <h1>Security & Cryptography Policy</h1>
      <div class="last-updated">Architecture Specification &bull; Protocol BESIDE-LICENSE-v1 &bull; Tyranox</div>

      <div class="claims-box">
        <strong>Factual Cryptographic Specifications:</strong>
        <ol style="margin-left: 1.25rem; line-height: 1.5; color: var(--silver-light);">
          <li>Closr enforces Mutual TLS 1.3 exclusively via the memory-safe Rust library <code>rustls</code> with the audited <code>ring</code> cryptographic provider.</li>
          <li>Insecure legacy ciphers, SSL 3.0, and TLS 1.0, 1.1, and 1.2 handshakes are explicitly rejected.</li>
          <li>Pairing generates an 8-digit Short Authentication String (SAS) using the RFC 8446 / RFC 5705 TLS Keying Material Exporter (<code>EXPORTER-beside-pairing-v1</code>) to eliminate modulo bias and defend against Wi-Fi MITM.</li>
          <li>Device keys are protected at rest via Windows Data Protection API (DPAPI) and Android Keystore AES-256-GCM.</li>
          <li>Pro license verification uses offline 32-byte Ed25519 digital signatures. The private signing seed is kept strictly in Cloudflare Worker secret storage.</li>
        </ol>
      </div>

      <h2>1. Transport Layer Security (Mutual TLS 1.3 Only)</h2>
      <p>
        Every data transmission in Closr—whether a text snippet or a multi-gigabyte file batch—is encapsulated inside an encrypted TLS 1.3 tunnel. Unlike common LAN sharing utilities that transmit metadata in plaintext, Closr establishes Mutual TLS (mTLS) before any application data or file names are exchanged.
      </p>
      <ul>
        <li><strong>Dual-Certificate Validation:</strong> Both sending and receiving devices generate self-signed X.509 device certificates bound to hardware-protected keypairs.</li>
        <li><strong>SPKI Pinning:</strong> Each peer validates the certificate against the pinned SHA-256 Subject Public Key Info (SPKI) fingerprint stored in the local <code>TrustStore</code>.</li>
        <li><strong>Handshake Rejection:</strong> Unpaired or unrecognized devices are rejected during the TLS handshake, before any file headers can be read.</li>
      </ul>

      <h2>2. 8-Digit SAS Pairing & MITM Defense</h2>
      <p>
        To pair two devices securely on an untrusted public or shared Wi-Fi network:
      </p>
      <ul>
        <li>Closr derives an 8-digit visual code using the <strong>RFC 8446 TLS Keying Material Exporter</strong> with context label <code>EXPORTER-beside-pairing-v1</code>.</li>
        <li>The SAS code is derived from a 64-bit integer sampled directly from the TLS master secret, mathematically eliminating modulo bias.</li>
        <li>Both users visually confirm the 8-digit number on their screens within a strict 60-second window. A network attacker attempting to intercept the connection will produce mismatched codes and be immediately flagged.</li>
      </ul>

      <h2>3. Bounded Memory Streaming & Integrity Verification</h2>
      <p>
        Closr enforces strict bounded memory consumption:
      </p>
      <ul>
        <li><strong>64 KB Chunk Streaming:</strong> Files are read, encrypted, transmitted, and decrypted in bounded 64 KB buffers. Entire files are never loaded into RAM.</li>
        <li><strong>Streamed SHA-256:</strong> The receiving peer computes a streaming SHA-256 hash while writing data to a temporary <code>.part</code> file.</li>
        <li><strong>Atomic Promotion:</strong> Only after the entire stream matches the sender's cryptographic hash is the file atomically promoted to its final destination name. Corrupted or interrupted transfers are never executed.</li>
        <li><strong>Collision Auto-Rename:</strong> Existing local files are never overwritten; Closr automatically appends a collision counter (e.g., <code>filename (1).ext</code>).</li>
      </ul>

      <h2>4. Pro License Anti-Copy Architecture</h2>
      <p>
        Closr Pro license enforcement is engineered for privacy and offline reliability:
      </p>
      <ul>
        <li><strong>Zero Private Keys in Binaries:</strong> The client app embeds only the vendor's 32-byte Ed25519 public key. The private signing seed is stored strictly in Cloudflare Worker Secrets (<code>VENDOR_PRIVATE_KEY_SEED_HEX</code>).</li>
        <li><strong>Hardware-Bound Licenses:</strong> When a license is activated, the worker signs a <code>ProLicenseCert</code> containing the requesting device's hardware SPKI fingerprint. A copied certificate will fail verification on any other computer or phone.</li>
        <li><strong>Offline Verification:</strong> Once activated, Closr validates the Ed25519 signature locally in Rust without requiring constant internet access.</li>
      </ul>

      <h2>5. Vulnerability Disclosure Policy</h2>
      <p>
        We welcome security audits and responsible vulnerability disclosures from the community. If you discover a security issue or cryptographic flaw in Closr, please report it via GitHub Security Advisories or open an issue on our tracker:
      </p>
      <p>
        <a href="https://github.com/thisma-labs/beside/security" target="_blank" rel="noopener noreferrer" style="color: var(--cyan); text-decoration: underline;">
          https://github.com/thisma-labs/beside/security
        </a>
      </p>
    </article>
  </div>
  `;
}
