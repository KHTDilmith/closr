/**
 * Tyranox — Closr (Microsoft Store) Privacy Policy Template
 * Route: /privacy-store
 */
import { LINKS } from '../links';

export function renderStorePrivacyPage(): string {
  return `
  <div class="container">
    <article class="legal-article">
      <h1>Privacy Policy (Microsoft Store Edition)</h1>
      <div class="last-updated">Last Updated: November 17, 2026 &bull; Tyranox</div>

      <div class="claims-box">
        <strong>Factual Claims Verified by Code Audit:</strong>
        <ol style="margin-left: 1.25rem; line-height: 1.5; color: var(--silver-light);">
          <li>Closr (Microsoft Store edition) never transmits file contents, folder structures, chat/text messages, or device names to Tyranox or any cloud server.</li>
          <li>Closr contains zero third-party analytics SDKs, advertising frameworks, crash-reporting beacons, or tracking cookies.</li>
          <li>In the Microsoft Store build (<code>CLOSR_DISTRIBUTION=store</code>), license-server activation/feedback calls and GitHub update checks are disabled; the app makes no background HTTP requests to Tyranox or GitHub.</li>
          <li>All peer discovery (mDNS over UDP port 5353) and transfers (Mutual TLS 1.3 over TCP) stay strictly on your local Wi-Fi/LAN subnet.</li>
          <li>Closr Pro (Windows) is sold exclusively through Microsoft Store in-app purchase (<code>Windows.Services.Store.StoreContext</code>). Payment processing is handled by Microsoft; Tyranox never receives your payment details.</li>
        </ol>
      </div>

      <h2>1. Overview</h2>
      <p>
        Tyranox ("we", "our", "us") builds local-first software. Closr lets you share files, folders, and text between your Windows PC and nearby Android devices over your local Wi-Fi network without creating an account and without uploading your files to a cloud server.
      </p>

      <h2>2. Data Handled Locally on Your Device</h2>
      <p>
        The Microsoft Store edition stores all app configuration and cryptographic pairing state locally inside Windows packaged app storage (<code>LocalState</code>):
      </p>
      <ul>
        <li><strong>Device Name &amp; Type:</strong> The display name and device icon you choose are broadcast only on your local Wi-Fi subnet via mDNS (<code>_beside._tcp.local.</code>) so nearby devices can identify your PC.</li>
        <li><strong>Local LAN IP Addresses:</strong> Your local subnet IP address and port (TCP <code>61734</code> or ephemeral fallback) are advertised on your LAN via mDNS and cached locally for paired peers in <code>peer_endpoints.json</code> so devices can connect directly without a cloud relay.</li>
        <li><strong>Cryptographic Identity &amp; Trust Keys:</strong> Your device certificate (<code>device_cert.der</code>), DPAPI-encrypted private key (<code>device_key.enc</code>), and paired peer public-key fingerprints (<code>trust_store.json</code>) remain strictly on your device.</li>
        <li><strong>Files, File Names &amp; Text Transfers:</strong> File names, folder structures, file contents, and text messages are transferred peer-to-peer over Mutual TLS 1.3 directly to your chosen recipient device and recorded only in local transfer history. Received files are saved locally (for example, to your Downloads folder) and never pass through Tyranox servers.</li>
      </ul>

      <h2>3. User Controls &amp; Deleting Your Data</h2>
      <ul>
        <li><strong>Remove Paired Devices:</strong> You can unpair or revoke any trusted device in Closr's Trusted Devices settings, which removes its trust key from <code>trust_store.json</code> and blocks future auto-connections.</li>
        <li><strong>Disable Startup or Context Menu:</strong> Launching at sign-in is off by default and only enabled if you opt in; you can turn it off anytime in Closr Settings or Windows Settings (&rarr; Apps &rarr; Startup).</li>
        <li><strong>Delete App Data on Uninstall:</strong> Uninstalling Closr from Windows deletes the packaged app and all packaged <code>LocalState</code> data (settings, device certificate/key, trust store, peer endpoints, and local history). Any files you already received and saved to your Downloads folder remain on your PC.</li>
      </ul>

      <h2>4. Microsoft Store In-App Purchases</h2>
      <p>
        If you purchase <strong>Closr Pro (Windows)</strong> inside the app, the transaction is processed by Microsoft via the Microsoft Store (<code>Windows.Services.Store.StoreContext</code>). Microsoft handles billing, payment methods, receipts, and refunds under Microsoft's Privacy Statement. Closr queries only your local/Store entitlement status and does not receive or store your credit card, billing address, or Microsoft account password.
      </p>

      <h2>5. Analytics, Crash Reporting &amp; External Links</h2>
      <p>
        Closr includes no crash-reporting SDKs, telemetry pipelines, or usage analytics. The app only opens an external web browser or Microsoft Store page if you explicitly click a link (such as Support, Privacy Policy, or Leave a Review).
      </p>

      <h2>6. Contact</h2>
      <p>
        For privacy questions or support requests, contact us at <a href="mailto:${LINKS.privacyEmail}" style="color: var(--cyan); text-decoration: underline;">${LINKS.privacyEmail}</a> or via our public issue tracker:
      </p>
      <p>
        <a href="${LINKS.appRepoUrl}/issues" target="_blank" rel="noopener noreferrer" style="color: var(--cyan); text-decoration: underline;">
          ${LINKS.appRepoUrl}/issues
        </a>
      </p>
    </article>
  </div>
  `;
}
