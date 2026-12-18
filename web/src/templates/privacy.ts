/**
 * Tyranox — Privacy Policy Template
 * Route: /privacy
 */

export function renderPrivacyPage(): string {
  return `
  <div class="container">
    <article class="legal-article">
      <h1>Privacy Policy</h1>
      <div class="last-updated">Effective Date: October 23, 2026 &bull; Tyranox</div>

      <div class="claims-box">
        <strong>Factual Claims Verified by Code Audit:</strong>
        <ol style="margin-left: 1.25rem; line-height: 1.5; color: var(--silver-light);">
          <li>Closr never transmits file contents, folder structures, or clipboard text over the internet or through Tyranox servers.</li>
          <li>Closr contains zero third-party analytics SDKs, advertising frameworks, crash reporting beacons, or user tracking cookies.</li>
          <li>All file and text transfers occur strictly peer-to-peer over your local area network (LAN) encrypted via Mutual TLS 1.3.</li>
          <li>The only internet connections Closr makes are: (a) optional Pro license activation via <code>/api/v1/activate</code>, and (b) checking for software updates via the GitHub Releases API (<code>api.github.com/repos/thisma-labs/beside/releases/latest</code>, which sends no personal data, uses a 10s timeout, and can be disabled completely in Settings).</li>
          <li>During Pro license activation, the app transmits only the user-provided <code>license_key</code> and a 64-character SHA-256 Subject Public Key Info (SPKI) hardware fingerprint to enforce the 3-device activation limit in Cloudflare D1.</li>
          <li>Device keys are encrypted at rest locally using Windows DPAPI and Android Keystore AES-256-GCM.</li>
        </ol>
      </div>

      <h2>1. Overview & Core Philosophy</h2>
      <p>
        Tyranox ("we", "our", "us") builds local-first software. Our core belief is simple: data that belongs to you should stay on your devices. Closr was engineered so that you can share files, folders, and text between your Windows PC and Android devices without creating an account, without connecting to a cloud server, and without giving up your privacy.
      </p>

      <h2>2. What We Collect and What We Do Not Collect</h2>
      <p><strong>We do NOT collect:</strong></p>
      <ul>
        <li>Your file names, file sizes, or transferred contents.</li>
        <li>Your device IP addresses or network configurations.</li>
        <li>Your location data, device identifiers (IMEI, MAC address), or browsing history.</li>
        <li>Usage statistics, session durations, or behavioral telemetry.</li>
      </ul>

      <p><strong>What is processed during Pro License Activation:</strong></p>
      <p>
        If you purchase Closr Pro on Gumroad and activate your key in the app:
      </p>
      <ul>
        <li><strong>License Key:</strong> The alphanumeric code provided upon purchase.</li>
        <li><strong>Device Hardware Fingerprint:</strong> A cryptographic SHA-256 hash of your device's self-generated public key (SPKI). This fingerprint cannot be reversed to discover your personal identity or device serial number.</li>
        <li><strong>Device Label:</strong> An optional label recorded at the moment of activation (e.g., "Windows PC") to help you manage your 3 authorized devices. Because Closr is local-first, later renames on your device stay local and are never tracked or uploaded to our servers.</li>
      </ul>

      <h2>3. Network Communications & Data Flow</h2>
      <p>
        Closr uses multicast DNS (mDNS) over UDP port 5353 strictly on your local Wi-Fi subnet to discover nearby devices. When you initiate a transfer, a direct Mutual TLS 1.3 TCP connection is established between your two devices. Data travels directly through your local router switch and does not exit your local area network.
      </p>

      <h2>4. Data Storage at Rest</h2>
      <p>
        All received files are saved directly to your local file system (e.g., your designated Downloads folder). Cryptographic pairing certificates and private keys are encrypted locally using operating-system-level key protection (Windows Data Protection API and Android Keystore).
      </p>

      <h2>5. Support & Inquiries</h2>
      <p>
        Because we do not operate user accounts or a centralized customer database, support requests and privacy inquiries are handled publicly via our official GitHub repository:
      </p>
      <p>
        <a href="https://github.com/thisma-labs/beside/issues" target="_blank" rel="noopener noreferrer" style="color: var(--cyan); text-decoration: underline;">
          https://github.com/thisma-labs/beside/issues
        </a>
      </p>
    </article>
  </div>
  `;
}
