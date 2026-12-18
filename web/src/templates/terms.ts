/**
 * Tyranox — Terms of Service Template
 * Route: /terms
 */

export function renderTermsPage(): string {
  return `
  <div class="container">
    <article class="legal-article">
      <h1>Terms of Service</h1>
      <div class="last-updated">Effective Date: October 23, 2026 &bull; Tyranox</div>

      <div class="claims-box">
        <strong>Factual Claims Verified by Code Audit:</strong>
        <ol style="margin-left: 1.25rem; line-height: 1.5; color: var(--silver-light);">
          <li>Closr Free Edition is provided free of charge for personal and non-commercial evaluation use with single-file and text size boundaries.</li>
          <li>Closr Pro is a perpetual license granting activation on up to 3 personal devices owned and operated by the license purchaser.</li>
          <li>Tyranox does not store customer payment credentials; all purchases are processed securely by Gumroad.</li>
          <li>Software discovery is reliant on local network router multicast configuration; networks with client isolation (such as public airport Wi-Fi) will block LAN discovery by design.</li>
        </ol>
      </div>

      <h2>1. Acceptance of Terms</h2>
      <p>
        By downloading, installing, or using Closr or any software provided by Tyranox ("we", "our", "us"), you agree to be bound by these Terms of Service. If you do not agree to these terms, do not install or use the software.
      </p>

      <h2>2. Software License Grants</h2>
      <p><strong>Closr Free Edition:</strong></p>
      <p>
        Tyranox grants you a revocable, non-exclusive, non-transferable, limited license to download, install, and use Closr Free Edition strictly in accordance with its documentation.
      </p>

      <p><strong>Closr Pro Edition:</strong></p>
      <p>
        Upon purchase of a Closr Pro license via our authorized storefront (Gumroad), Tyranox grants you a perpetual, non-exclusive license to activate Closr Pro features on up to three (3) personal devices owned and operated by you. License keys may not be redistributed, leased, or publicly shared.
      </p>

      <h2>3. Permitted Use & Local Network Environment</h2>
      <p>
        Closr is designed to operate on local area networks (LANs). You acknowledge that network hardware configurations, client isolation settings (common on public guest Wi-Fi networks), and third-party firewall rules may prevent devices from discovering or connecting to each other. Such network-level restrictions do not constitute a defect in the software.
      </p>

      <h2>4. Intellectual Property</h2>
      <p>
        Closr, its core protocol specifications, brand marks, and visual design assets are the exclusive intellectual property of Tyranox. You may not reverse engineer, decompile, or disassemble the binary distributions except to the extent permitted by applicable law.
      </p>

      <h2>5. Disclaimer of Warranties</h2>
      <p>
        The software is provided on an "AS IS" and "AS AVAILABLE" basis without warranties of any kind, whether express or implied. Tyranox does not warrant that the operation of the software will be uninterrupted or error-free.
      </p>

      <h2>6. Limitation of Liability</h2>
      <p>
        To the maximum extent permitted by applicable law, in no event shall Tyranox be liable for any indirect, incidental, special, consequential, or punitive damages, including loss of data or files, arising out of the use or inability to use the software.
      </p>

      <h2>7. Contact & Support</h2>
      <p>
        For questions regarding these Terms, please open an issue or inquiry on our official GitHub repository:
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
