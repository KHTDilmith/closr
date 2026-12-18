/**
 * Tyranox — Refund Policy Template
 * Route: /refunds
 */

export function renderRefundsPage(): string {
  return `
  <div class="container">
    <article class="legal-article">
      <h1>Refund Policy</h1>
      <div class="last-updated">Effective Date: October 23, 2026 &bull; Tyranox</div>

      <div class="claims-box">
        <strong>Factual Claims Verified by Code Audit:</strong>
        <ol style="margin-left: 1.25rem; line-height: 1.5; color: var(--silver-light);">
          <li>All commercial transactions for Closr Pro are processed through our authorized merchant platform (Gumroad).</li>
          <li>Tyranox does not collect, process, or store credit card details or payment billing information directly.</li>
          <li>Closr Free Edition is permanently free to download and use with no payment information required.</li>
          <li>When a refund or chargeback is issued by Gumroad, the corresponding license key is automatically flagged as revoked in the Cloudflare D1 database and will no longer activate new devices.</li>
        </ol>
      </div>

      <h2>1. Overview</h2>
      <p>
        At Tyranox, we want you to be completely satisfied with Closr Pro. Because Closr Free Edition allows you to thoroughly test device discovery, Wi-Fi pairing, and local transfer performance on your specific network before purchasing, we encourage all customers to try the Free Edition first.
      </p>

      <h2>2. Storefront Refund Processing</h2>
      <p>
        Closr Pro licenses are sold exclusively through Gumroad. Gumroad manages payment processing, billing, email receipts, and refund requests:
      </p>

      <p><strong>Gumroad Purchases:</strong></p>
      <ul>
        <li>Refunds for purchases made on Gumroad are processed in accordance with Gumroad's buyer terms.</li>
        <li>To request a refund for a Gumroad purchase, click "View Receipt" in your Gumroad confirmation email and select "Contact Seller", or reach out to us with your order details on our GitHub issue tracker.</li>
      </ul>

      <h2>3. License Key Invalidation Upon Refund</h2>
      <p>
        When a refund is approved and processed, the associated Closr Pro license key is marked as revoked in our Cloudflare D1 license database. The refunded key will no longer authorize new device activations, and the software will revert to Free Edition capabilities upon next license verification.
      </p>

      <h2>4. Support & Inquiries</h2>
      <p>
        If you experience technical issues or need assistance with your purchase, please open a support inquiry on our GitHub repository:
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
