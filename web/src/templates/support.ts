/**
 * Closr — Customer Support Help Center Templates
 * Separated into:
 *   1. Support Landing Hub (/support)
 *   2. Desktop Support — Windows 10/11 (/support/desktop)
 *   3. Mobile Support — Android 8.0+ (/support/mobile)
 */

import { ReleaseSpec } from '../release';

function renderSupportStyles(): string {
  return `
  <style>
    .support-hero {
      text-align: center;
      padding: 1.5rem 0 2.5rem;
      border-bottom: 1px solid var(--border);
      margin-bottom: 2rem;
    }
    .support-badge {
      display: inline-flex;
      align-items: center;
      gap: 0.5rem;
      background: var(--emerald-subtle);
      border: 1px solid rgba(34, 197, 94, 0.4);
      color: var(--emerald);
      font-size: 0.76rem;
      font-weight: 700;
      letter-spacing: 0.05em;
      padding: 0.35rem 0.9rem;
      border-radius: 9999px;
      margin-bottom: 1rem;
      text-transform: uppercase;
    }
    .support-badge.cyan {
      background: var(--cyan-subtle);
      border-color: rgba(0, 230, 215, 0.4);
      color: var(--cyan);
    }
    .support-title {
      font-size: clamp(2rem, 4.5vw, 3rem);
      font-weight: 800;
      letter-spacing: -0.03em;
      line-height: 1.15;
      margin-bottom: 0.85rem;
    }
    .support-subtitle {
      font-size: 1.05rem;
      color: var(--silver);
      max-width: 680px;
      margin: 0 auto 1.5rem;
      line-height: 1.6;
    }

    /* Platform Switcher Bar */
    .platform-switcher-bar {
      display: flex;
      align-items: center;
      justify-content: space-between;
      flex-wrap: wrap;
      gap: 1rem;
      background: var(--card);
      border: 1px solid var(--border);
      border-radius: 14px;
      padding: 0.85rem 1.25rem;
      margin-bottom: 2rem;
    }
    .breadcrumb-nav {
      display: flex;
      align-items: center;
      gap: 0.5rem;
      font-size: 0.88rem;
      color: var(--silver);
      flex-wrap: wrap;
    }
    .breadcrumb-nav a {
      color: var(--silver-light);
      text-decoration: none;
      font-weight: 500;
      display: inline-flex;
      align-items: center;
      gap: 0.35rem;
      transition: color 0.15s ease;
    }
    .breadcrumb-nav a:hover {
      color: var(--emerald);
    }
    .platform-tabs {
      display: inline-flex;
      align-items: center;
      background: var(--bg);
      border: 1px solid var(--border);
      border-radius: 10px;
      padding: 0.25rem;
      gap: 0.25rem;
      flex-wrap: wrap;
    }
    .platform-tab {
      display: inline-flex;
      align-items: center;
      gap: 0.45rem;
      padding: 0.45rem 0.9rem;
      border-radius: 8px;
      font-size: 0.84rem;
      font-weight: 600;
      text-decoration: none;
      color: var(--silver);
      transition: all 0.15s ease;
    }
    .platform-tab:hover {
      color: var(--white);
      background: var(--card-elevated);
    }
    .platform-tab.active-desktop {
      background: var(--emerald);
      color: #0C0D10;
      box-shadow: 0 2px 8px var(--emerald-glow);
    }
    .platform-tab.active-mobile {
      background: var(--cyan);
      color: #0C0D10;
      box-shadow: 0 2px 8px rgba(0, 230, 215, 0.25);
    }
    .platform-tab.active-hub {
      background: var(--card-elevated);
      color: var(--white);
      border: 1px solid var(--border-focus);
    }

    /* Search Input */
    .support-search-wrap {
      max-width: 580px;
      margin: 0 auto;
    }
    .support-search-box {
      position: relative;
      width: 100%;
      display: flex;
      align-items: center;
    }
    .support-search-input {
      width: 100%;
      background: var(--card);
      border: 1px solid var(--border);
      border-radius: 12px;
      padding: 0.85rem 1rem 0.85rem 2.85rem;
      color: var(--white);
      font-size: 0.95rem;
      font-family: var(--font-sans);
      transition: border-color 0.15s ease, box-shadow 0.15s ease;
      line-height: 1.4;
    }
    .support-search-input:focus {
      outline: none;
      border-color: var(--emerald);
      box-shadow: 0 0 0 3px var(--emerald-subtle);
    }
    .support-search-icon {
      position: absolute;
      left: 1rem;
      top: 50%;
      transform: translateY(-50%);
      color: var(--silver);
      pointer-events: none;
      display: block;
      width: 18px;
      height: 18px;
    }
    .search-status {
      font-size: 0.82rem;
      color: var(--silver);
      margin-top: 0.5rem;
      min-height: 1.2rem;
    }

    /* Platform Selector Grid (Landing Page) */
    .platform-selector-grid {
      display: grid;
      grid-template-columns: repeat(auto-fit, minmax(320px, 1fr));
      gap: 1.5rem;
      margin-bottom: 3rem;
    }
    .platform-card {
      background: var(--card);
      border: 1px solid var(--border);
      border-radius: 16px;
      padding: 2rem;
      display: flex;
      flex-direction: column;
      transition: border-color 0.2s ease, transform 0.2s ease;
    }
    .platform-card:hover {
      border-color: var(--border-focus);
      transform: translateY(-2px);
    }
    .platform-card.desktop-card:hover {
      border-color: rgba(34, 197, 94, 0.5);
    }
    .platform-card.mobile-card:hover {
      border-color: rgba(0, 230, 215, 0.5);
    }
    .platform-card-header {
      display: flex;
      align-items: center;
      gap: 1rem;
      margin-bottom: 1rem;
    }
    .platform-icon-box {
      width: 52px;
      height: 52px;
      border-radius: 12px;
      display: flex;
      align-items: center;
      justify-content: center;
      flex-shrink: 0;
    }
    .platform-icon-box.desktop {
      background: var(--emerald-subtle);
      border: 1px solid rgba(34, 197, 94, 0.35);
      color: var(--emerald);
    }
    .platform-icon-box.mobile {
      background: var(--cyan-subtle);
      border: 1px solid rgba(0, 230, 215, 0.35);
      color: var(--cyan);
    }
    .platform-topic-list {
      list-style: none;
      margin: 1rem 0 1.75rem;
      display: grid;
      grid-template-columns: 1fr 1fr;
      gap: 0.55rem 0.75rem;
    }
    .platform-topic-list li a {
      color: var(--silver-light);
      text-decoration: none;
      font-size: 0.86rem;
      display: inline-flex;
      align-items: center;
      gap: 0.4rem;
      transition: color 0.15s ease;
    }
    .platform-topic-list li a:hover {
      color: var(--emerald);
    }
    .mobile-card .platform-topic-list li a:hover {
      color: var(--cyan);
    }

    /* Two-Column Help Layout */
    .support-layout {
      display: grid;
      grid-template-columns: 260px 1fr;
      gap: 2rem;
      align-items: start;
    }
    .support-sidebar {
      position: sticky;
      top: 90px;
      background: var(--card);
      border: 1px solid var(--border);
      border-radius: 14px;
      padding: 1.25rem;
    }
    .support-sidebar h3 {
      font-size: 0.78rem;
      font-weight: 700;
      text-transform: uppercase;
      letter-spacing: 0.06em;
      color: var(--silver);
      margin-bottom: 0.75rem;
    }
    .support-toc {
      list-style: none;
      display: flex;
      flex-direction: column;
      gap: 0.25rem;
    }
    .support-toc a {
      display: block;
      padding: 0.45rem 0.65rem;
      border-radius: 8px;
      color: var(--silver-light);
      text-decoration: none;
      font-size: 0.86rem;
      font-weight: 500;
      transition: all 0.15s ease;
    }
    .support-toc a:hover {
      background: var(--card-elevated);
      color: var(--white);
    }
    .support-sidebar-switch {
      margin-top: 1.25rem;
      padding-top: 1rem;
      border-top: 1px solid var(--border);
    }

    /* Support Sections & Cards */
    .support-content {
      display: flex;
      flex-direction: column;
      gap: 2rem;
      min-width: 0;
    }
    .support-section {
      background: var(--card);
      border: 1px solid var(--border);
      border-radius: 16px;
      padding: 2rem;
      scroll-margin-top: 90px;
    }
    .support-section-header {
      display: flex;
      align-items: center;
      gap: 0.75rem;
      margin-bottom: 1.25rem;
      padding-bottom: 0.85rem;
      border-bottom: 1px solid var(--border);
    }
    .support-section-num {
      width: 32px;
      height: 32px;
      border-radius: 8px;
      background: var(--emerald-subtle);
      border: 1px solid rgba(34, 197, 94, 0.35);
      color: var(--emerald);
      font-weight: 800;
      font-size: 0.88rem;
      display: inline-flex;
      align-items: center;
      justify-content: center;
      flex-shrink: 0;
    }
    .support-section-num.cyan {
      background: var(--cyan-subtle);
      border-color: rgba(0, 230, 215, 0.35);
      color: var(--cyan);
    }
    .support-section h2 {
      font-size: 1.35rem;
      letter-spacing: -0.02em;
      color: var(--white);
    }
    .support-section h3 {
      font-size: 1.05rem;
      color: var(--white);
      margin: 1.35rem 0 0.5rem;
    }
    .support-section h3:first-of-type {
      margin-top: 0.25rem;
    }
    .support-section p {
      color: var(--silver-light);
      font-size: 0.93rem;
      line-height: 1.65;
      margin-bottom: 0.85rem;
    }
    .support-section ul, .support-section ol {
      color: var(--silver-light);
      font-size: 0.93rem;
      line-height: 1.65;
      padding-left: 1.4rem;
      margin-bottom: 1rem;
    }
    .support-section li {
      margin-bottom: 0.45rem;
    }
    .support-code {
      background: #08090C;
      border: 1px solid var(--border);
      border-radius: 10px;
      padding: 0.9rem 1.1rem;
      font-family: var(--font-mono);
      font-size: 0.82rem;
      color: var(--silver-light);
      overflow-x: auto;
      margin: 0.75rem 0 1rem;
      line-height: 1.55;
    }
    .support-callout {
      background: var(--card-elevated);
      border-left: 4px solid var(--emerald);
      border-radius: 8px;
      padding: 0.95rem 1.15rem;
      margin: 1rem 0;
      font-size: 0.88rem;
      color: var(--silver-light);
    }
    .support-callout.cyan {
      border-left-color: var(--cyan);
    }
    .support-callout.amber {
      border-left-color: var(--amber);
    }
    .support-callout strong {
      color: var(--white);
      display: block;
      margin-bottom: 0.25rem;
    }
    .support-grid-2 {
      display: grid;
      grid-template-columns: repeat(auto-fit, minmax(250px, 1fr));
      gap: 1rem;
      margin: 1rem 0;
    }
    .support-mini-card {
      background: var(--card-elevated);
      border: 1px solid var(--border);
      border-radius: 12px;
      padding: 1.15rem;
    }
    .support-mini-card h4 {
      color: var(--white);
      font-size: 0.95rem;
      margin-bottom: 0.4rem;
    }
    .support-mini-card p {
      font-size: 0.85rem;
      color: var(--silver);
      margin-bottom: 0;
    }
    .faq-item {
      border-bottom: 1px solid var(--border);
      padding: 1rem 0;
    }
    .faq-item:last-child {
      border-bottom: none;
      padding-bottom: 0;
    }
    .faq-item h3 {
      margin: 0 0 0.4rem;
      font-size: 1rem;
      color: var(--white);
    }
    .faq-item p {
      margin-bottom: 0;
      font-size: 0.9rem;
    }

    @media (max-width: 900px) {
      .support-layout {
        grid-template-columns: 1fr;
      }
      .support-sidebar {
        position: static;
      }
      .support-toc {
        flex-direction: row;
        flex-wrap: wrap;
        gap: 0.4rem;
      }
      .support-toc a {
        background: var(--card-elevated);
        border: 1px solid var(--border);
        font-size: 0.8rem;
        padding: 0.35rem 0.65rem;
      }
    }
    @media (max-width: 600px) {
      .platform-topic-list {
        grid-template-columns: 1fr;
      }
      .support-section {
        padding: 1.35rem 1.15rem;
      }
      .platform-switcher-bar {
        flex-direction: column;
        align-items: stretch;
      }
      .platform-tabs {
        justify-content: center;
      }
    }
  </style>
  <script>
    function filterSupportSections(inputId, statusId) {
      var input = document.getElementById(inputId);
      var status = document.getElementById(statusId);
      if (!input) return;
      var q = (input.value || '').trim().toLowerCase();
      var sections = document.querySelectorAll('.searchable-support-block');
      var visible = 0;
      for (var i = 0; i < sections.length; i++) {
        var el = sections[i];
        var text = (el.textContent || '').toLowerCase();
        if (!q || text.indexOf(q) !== -1) {
          el.style.display = '';
          visible++;
        } else {
          el.style.display = 'none';
        }
      }
      if (status) {
        if (!q) {
          status.textContent = '';
        } else if (visible === 0) {
          status.textContent = 'No matching support topics found for "' + input.value + '". Try searching for "firewall", "battery", "pairing", or "install".';
        } else {
          status.textContent = 'Showing ' + visible + ' matching section' + (visible === 1 ? '' : 's') + '.';
        }
      }
    }
  </script>
  `;
}

export function renderSupportLandingPage(release: ReleaseSpec): string {
  const proPrice = release.pricing?.proUsd ?? '$14.99';
  const proDevices = release.pricing?.maxDevices ?? 3;

  return `
  ${renderSupportStyles()}
  <div class="container">
    <!-- Top Platform Switcher Bar -->
    <div class="platform-switcher-bar" aria-label="Support Platform Switcher">
      <div class="breadcrumb-nav">
        <a href="/">Closr Home</a>
        <span>/</span>
        <span style="color: var(--white); font-weight: 600;">Support Center</span>
      </div>
      <div class="platform-tabs" role="navigation" aria-label="Choose Support Platform">
        <a href="/support" class="platform-tab active-hub" aria-current="page">All Support</a>
        <a href="/support/desktop" class="platform-tab">
          <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><rect x="2" y="3" width="20" height="14" rx="2"/><line x1="8" y1="21" x2="16" y2="21"/><line x1="12" y1="17" x2="12" y2="21"/></svg>
          Desktop (Windows)
        </a>
        <a href="/support/mobile" class="platform-tab">
          <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><rect x="5" y="2" width="14" height="20" rx="2"/><line x1="12" y1="18" x2="12.01" y2="18"/></svg>
          Mobile (Android)
        </a>
      </div>
    </div>

    <!-- Hero -->
    <section class="support-hero">
      <div class="support-badge">OFFICIAL BESIDE HELP CENTER &bull; v${release.version}</div>
      <h1 class="support-title">How can we help you today?</h1>
      <p class="support-subtitle">
        Select your platform for dedicated setup guides, network &amp; firewall troubleshooting, security verification, and platform-specific answers.
      </p>
      <div class="support-search-wrap">
        <div class="support-search-box">
          <svg class="support-search-icon" width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><circle cx="11" cy="11" r="8"/><line x1="21" y1="21" x2="16.65" y2="16.65"/></svg>
          <input
            id="hub-search"
            type="search"
            class="support-search-input"
            placeholder="Search support topics (e.g., firewall, battery, pairing, license, APK)..."
            aria-label="Search support topics"
            oninput="filterSupportSections('hub-search', 'hub-search-status')"
          >
        </div>
        <div id="hub-search-status" class="search-status" aria-live="polite"></div>
      </div>
    </section>

    <!-- Platform Selection Cards -->
    <section aria-label="Select Platform Help Center">
      <div class="platform-selector-grid">
        <!-- Desktop Support Card -->
        <div class="platform-card desktop-card searchable-support-block">
          <div class="platform-card-header">
            <div class="platform-icon-box desktop">
              <svg width="26" height="26" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><rect x="2" y="3" width="20" height="14" rx="2" ry="2"/><line x1="8" y1="21" x2="16" y2="21"/><line x1="12" y1="17" x2="12" y2="21"/></svg>
            </div>
            <div>
              <span style="font-size: 0.75rem; font-weight: 700; color: var(--emerald); text-transform: uppercase; letter-spacing: 0.05em;">Windows 10 &amp; Windows 11 (x64)</span>
              <h2 style="font-size: 1.45rem; color: var(--white); letter-spacing: -0.02em;">Desktop Support</h2>
            </div>
          </div>
          <div style="margin: 1rem 0 1.25rem; border-radius: 12px; overflow: hidden; background: var(--card-elevated); border: 1px solid var(--border); box-shadow: var(--shadow-card);">
            <img src="/assets/laptop-hero.png" class="theme-img-dark" alt="Closr Windows Desktop Application on Laptop" style="width: 100%; height: auto;" loading="lazy">
            <img src="/assets/laptop-hero-light.png" class="theme-img-light" alt="Closr Windows Desktop Application on Laptop (Light Theme)" style="width: 100%; height: auto;" loading="lazy">
          </div>
          <p style="color: var(--silver); font-size: 0.92rem; line-height: 1.55;">
            Complete documentation for the Windows desktop application: installer &amp; portable setup, Windows Defender Firewall rules, Explorer context menus, system tray mode, and LAN discovery.
          </p>
          <ul class="platform-topic-list">
            <li><a href="/support/desktop#installation">&rarr; Installation &amp; Setup</a></li>
            <li><a href="/support/desktop#requirements">&rarr; System Requirements</a></li>
            <li><a href="/support/desktop#discovery">&rarr; Discovery &amp; Connection</a></li>
            <li><a href="/support/desktop#transfers">&rarr; Sending &amp; Receiving</a></li>
            <li><a href="/support/desktop#pairing-security">&rarr; Pairing &amp; Security</a></li>
            <li><a href="/support/desktop#firewall-network">&rarr; Firewall &amp; Network</a></li>
            <li><a href="/support/desktop#faq">&rarr; Desktop FAQ</a></li>
            <li><a href="/support/desktop#known-issues">&rarr; Known Issues</a></li>
          </ul>
          <div style="margin-top: auto;">
            <a href="/support/desktop" class="btn btn-primary" style="width: 100%;">
              Open Windows Desktop Support &rarr;
            </a>
          </div>
        </div>

        <!-- Mobile Support Card -->
        <div class="platform-card mobile-card searchable-support-block">
          <div class="platform-card-header">
            <div class="platform-icon-box mobile">
              <svg width="26" height="26" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><rect x="5" y="2" width="14" height="20" rx="2" ry="2"/><line x1="12" y1="18" x2="12.01" y2="18"/></svg>
            </div>
            <div>
              <span style="font-size: 0.75rem; font-weight: 700; color: var(--cyan); text-transform: uppercase; letter-spacing: 0.05em;">Android 8.0+ Phones &amp; Tablets (arm64)</span>
              <h2 style="font-size: 1.45rem; color: var(--white); letter-spacing: -0.02em;">Mobile Support</h2>
            </div>
          </div>
          <div style="margin: 1rem 0 1.25rem; border-radius: 12px; overflow: hidden; background: var(--card-elevated); border: 1px solid var(--border); box-shadow: var(--shadow-card); text-align: center; padding: 0.5rem 0;">
            <img src="/assets/phone-hero.png" class="theme-img-dark" alt="Closr Android Mobile Application on Smartphone" style="max-height: 220px; width: auto; margin: 0 auto;" loading="lazy">
            <img src="/assets/phone-hero-light.png" class="theme-img-light" alt="Closr Android Mobile Application on Smartphone (Light Theme)" style="max-height: 220px; width: auto; margin: 0 auto;" loading="lazy">
          </div>
          <p style="color: var(--silver); font-size: 0.92rem; line-height: 1.55;">
            Complete documentation for the Android application: APK installation, local Wi-Fi multicast permissions, Share Sheet integration, Gallery auto-scan, and MIUI / HyperOS / One UI battery settings.
          </p>
          <ul class="platform-topic-list">
            <li><a href="/support/mobile#installation">&rarr; Android Installation</a></li>
            <li><a href="/support/mobile#requirements">&rarr; System Requirements</a></li>
            <li><a href="/support/mobile#permissions">&rarr; Network Permissions</a></li>
            <li><a href="/support/mobile#discovery">&rarr; Discovery &amp; Hotspot</a></li>
            <li><a href="/support/mobile#transfers">&rarr; Share Sheet &amp; Files</a></li>
            <li><a href="/support/mobile#pairing-security">&rarr; Pairing &amp; Keystore</a></li>
            <li><a href="/support/mobile#battery-background">&rarr; Battery &amp; Background</a></li>
            <li><a href="/support/mobile#known-issues">&rarr; Known Issues &amp; FAQ</a></li>
          </ul>
          <div style="margin-top: auto;">
            <a href="/support/mobile" class="btn btn-secondary" style="width: 100%; border-color: rgba(0, 230, 215, 0.45); color: var(--cyan);">
              Open Android Mobile Support &rarr;
            </a>
          </div>
        </div>
      </div>
    </section>

    <!-- Shared / Cross-Platform Support Sections -->
    <div class="support-content">
      <!-- Shared Section 1: Cross-Platform Quick Start -->
      <section id="shared-quickstart" class="support-section searchable-support-block">
        <div class="support-section-header">
          <span class="support-section-num">1</span>
          <h2>Cross-Platform Quick Start &amp; How Closr Works</h2>
        </div>
        <p>
          <strong>Closr</strong> connects your Windows PC and Android phone or tablet directly over your local Wi-Fi network or mobile hotspot. Your files, folders, and text messages stream peer-to-peer at local network speed without ever being uploaded to a cloud server.
        </p>
        <div class="support-grid-2">
          <div class="support-mini-card">
            <h4>Step 1: Join the Same Network</h4>
            <p>Connect both devices to the same home/office Wi-Fi router, or turn on your Android phone's Mobile Hotspot and connect your Windows PC directly to it.</p>
          </div>
          <div class="support-mini-card">
            <h4>Step 2: Automatic Peer Discovery</h4>
            <p>Open Closr on both devices. They automatically discover each other via local mDNS (<code>_beside._tcp.local.</code>) and appear on the radar within seconds.</p>
          </div>
          <div class="support-mini-card">
            <h4>Step 3: 8-Digit SAS Pairing</h4>
            <p>When pairing for the first time, confirm that the 8-digit verification code matches on both screens to pin each device's TLS 1.3 certificate fingerprint.</p>
          </div>
          <div class="support-mini-card">
            <h4>Step 4: Send Files, Folders &amp; Text</h4>
            <p>Drag and drop files on Windows or share from the Android Share Sheet. Every chunk is verified on-the-fly with SHA-256 and saved without overwriting existing files.</p>
          </div>
        </div>
      </section>

      <!-- Shared Section 2: Closr Free vs. Pro & License Activation -->
      <section id="shared-licensing" class="support-section searchable-support-block">
        <div class="support-section-header">
          <span class="support-section-num">2</span>
          <h2>Closr Free vs. Closr Pro &amp; License Management</h2>
        </div>
        <p>
          Closr Free is free forever with zero ads and zero tracking. Upgrading to <strong>Closr Pro</strong> (${proPrice} one-time lifetime purchase) unlocks unlimited file sizes, multi-file batches, recursive folder transfers, unlimited paired devices, and zero-click Auto-Accept on up to <strong>${proDevices} personal devices</strong> (any mix of Windows and Android).
        </p>
        <h3>How to Activate Closr Pro</h3>
        <ol>
          <li>Open Closr and go to <strong>Settings &rarr; Closr Pro</strong>.</li>
          <li>Paste your license key (from your Gumroad receipt or <code>BESIDE-PRO-...</code> key) and click <strong>Activate</strong>.</li>
          <li>Closr exchanges your license key and local hardware SPKI fingerprint with the activation server to receive an Ed25519-signed offline license certificate.</li>
          <li><strong>Offline Activation:</strong> For air-gapped machines, you can paste a pre-signed JSON certificate directly into the offline activation box with zero internet access.</li>
        </ol>
        <h3>Managing or Moving Your 3 Device Slots</h3>
        <ul>
          <li><strong>In-App Deactivation:</strong> Open <strong>Settings &rarr; Closr Pro &rarr; Deactivate This Device</strong> (or uninstall Closr on Windows while online) to immediately free up your activation slot.</li>
          <li><strong>Reinstalling on the Same Device:</strong> If you reinstall Closr on a device with the same device name, Closr automatically reclaims its existing slot (up to 3 automatic reclaims per 30-day window).</li>
          <li><strong>Self-Service Web Portal:</strong> Lost or formatted a device? Visit the <a href="/devices" style="color: var(--emerald);">Closr Pro Device Manager (/devices)</a> to view active devices, rename them, or remotely revoke an old slot.</li>
        </ul>
      </section>

      <!-- Shared Section 3: Security & Privacy Guarantees -->
      <section id="shared-security" class="support-section searchable-support-block">
        <div class="support-section-header">
          <span class="support-section-num">3</span>
          <h2>Shared Security &amp; Privacy Architecture</h2>
        </div>
        <p>
          Both the Windows and Android editions share the exact same Rust core engine (<code>v${release.coreVersion ?? release.version}</code>) and enforce identical security invariants:
        </p>
        <ul>
          <li><strong>Mutual TLS 1.3 Only:</strong> All transfers use <code>rustls</code> with TLS 1.3 and pinned X.509 SPKI SHA-256 fingerprints. Legacy TLS 1.0/1.1/1.2 connections are rejected at the socket layer.</li>
          <li><strong>MITM-Resistant Pairing:</strong> The 8-digit Short Authentication String (SAS) is derived from the TLS 1.3 session via RFC 8446 / RFC 5705 Keying Material Exporter (<code>EXPORTER-beside-pairing-v1</code>) with cryptographic commitment exchanges.</li>
          <li><strong>Bounded 64 KB Streaming:</strong> Files stream in 64 KB chunks to a temporary <code>.part</code> file and are atomically promoted only after the full SHA-256 digest matches the manifest.</li>
          <li><strong>Zero Telemetry:</strong> Closr never logs or transmits your file contents, file names, or clipboard text to any server. Read our full <a href="/security" style="color: var(--emerald);">Security Architecture</a> and <a href="/privacy" style="color: var(--emerald);">Privacy Policy</a>.</li>
        </ul>
      </section>

      <!-- Shared Section 4: Contact & Issue Reporting -->
      <section id="shared-contact" class="support-section searchable-support-block">
        <div class="support-section-header">
          <span class="support-section-num">4</span>
          <h2>Need More Help or Found a Bug?</h2>
        </div>
        <p>
          If your question isn't answered in the <a href="/support/desktop" style="color: var(--emerald);">Windows Desktop Support</a> or <a href="/support/mobile" style="color: var(--cyan);">Android Mobile Support</a> guides, reach out through our official channels:
        </p>
        <div style="display: flex; gap: 0.85rem; flex-wrap: wrap; margin-top: 1rem;">
          <a href="https://github.com/thisma-labs/beside/issues" target="_blank" rel="noopener noreferrer" class="btn btn-secondary btn-sm">
            Open a Bug Report on GitHub &rarr;
          </a>
          <a href="https://github.com/thisma-labs/beside/discussions" target="_blank" rel="noopener noreferrer" class="btn btn-secondary btn-sm">
            Community Discussions &rarr;
          </a>
          <a href="/devices" class="btn btn-secondary btn-sm">
            Manage Pro Devices &rarr;
          </a>
          <a href="/refunds" class="btn btn-secondary btn-sm">
            Billing &amp; Refund Policy &rarr;
          </a>
        </div>
      </section>
    </div>
  </div>
  `;
}

export function renderDesktopSupportPage(release: ReleaseSpec): string {
  const proPrice = release.pricing?.proUsd ?? '$14.99';
  const proDevices = release.pricing?.maxDevices ?? 3;
  const winInstaller = release.artifacts.windowsInstaller;
  const winZip = release.artifacts.windowsZip;

  return `
  ${renderSupportStyles()}
  <div class="container">
    <!-- Top Navigation & Platform Switcher Bar -->
    <div class="platform-switcher-bar" aria-label="Support Platform Switcher">
      <div class="breadcrumb-nav">
        <a href="/support">
          <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><line x1="19" y1="12" x2="5" y2="12"/><polyline points="12 19 5 12 12 5"/></svg>
          Support Center
        </a>
        <span>/</span>
        <span style="color: var(--emerald); font-weight: 700;">Windows Desktop Support</span>
      </div>
      <div class="platform-tabs" role="navigation" aria-label="Switch Support Platform">
        <a href="/support" class="platform-tab">All Support</a>
        <a href="/support/desktop" class="platform-tab active-desktop" aria-current="page">
          <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2"><rect x="2" y="3" width="20" height="14" rx="2"/><line x1="8" y1="21" x2="16" y2="21"/><line x1="12" y1="17" x2="12" y2="21"/></svg>
          Desktop (Windows)
        </a>
        <a href="/support/mobile" class="platform-tab">
          <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><rect x="5" y="2" width="14" height="20" rx="2"/><line x1="12" y1="18" x2="12.01" y2="18"/></svg>
          Switch to Mobile (Android) &rarr;
        </a>
      </div>
    </div>

    <!-- Desktop Support Hero -->
    <section class="support-hero">
      <div class="support-badge">WINDOWS 10 &amp; WINDOWS 11 (x64) &bull; v${release.version}</div>
      <h1 class="support-title">Closr for Windows — Desktop Support</h1>
      <p class="support-subtitle">
        Official setup, Windows Defender Firewall configuration, Explorer context menu integration, pairing security, and network troubleshooting for Windows PCs.
      </p>
      <div class="support-search-wrap">
        <div class="support-search-box">
          <svg class="support-search-icon" width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><circle cx="11" cy="11" r="8"/><line x1="21" y1="21" x2="16.65" y2="16.65"/></svg>
          <input
            id="desktop-search"
            type="search"
            class="support-search-input"
            placeholder="Search Windows support (e.g., firewall, installer, SendTo, system tray, WSL)..."
            aria-label="Search Windows desktop support"
            oninput="filterSupportSections('desktop-search', 'desktop-search-status')"
          >
        </div>
        <div id="desktop-search-status" class="search-status" aria-live="polite"></div>
      </div>
    </section>

    <div class="support-layout">
      <!-- Sticky Sidebar Navigation -->
      <aside class="support-sidebar" aria-label="Desktop Support Sections">
        <h3>Desktop Topics</h3>
        <ul class="support-toc">
          <li><a href="#installation">1. Installation &amp; Setup</a></li>
          <li><a href="#requirements">2. System Requirements</a></li>
          <li><a href="#discovery">3. Discovery &amp; Connection</a></li>
          <li><a href="#transfers">4. Sending &amp; Receiving Files</a></li>
          <li><a href="#pairing-security">5. Pairing &amp; Security</a></li>
          <li><a href="#firewall-network">6. Firewall &amp; Network Issues</a></li>
          <li><a href="#faq">7. Frequently Asked Questions</a></li>
          <li><a href="#known-issues">8. Known Issues &amp; Solutions</a></li>
        </ul>
        <div class="support-sidebar-switch">
          <div style="font-size: 0.78rem; color: var(--silver); margin-bottom: 0.5rem;">Looking for Android help?</div>
          <a href="/support/mobile" class="btn btn-secondary btn-sm" style="width: 100%; border-color: rgba(0, 230, 215, 0.4); color: var(--cyan);">
            Android Mobile Support &rarr;
          </a>
          <a href="/support" style="display: block; text-align: center; margin-top: 0.65rem; font-size: 0.8rem; color: var(--silver); text-decoration: none;">
            &larr; Return to Support Landing Page
          </a>
        </div>
      </aside>

      <!-- Main Desktop Support Content -->
      <div class="support-content">
        <!-- Windows Visual Device Interface Showcase -->
        <div style="margin-bottom: 2rem; background: var(--card); border: 1px solid var(--border); border-radius: 18px; padding: 1.5rem; box-shadow: var(--shadow-card);">
          <div style="text-align: center; margin-bottom: 1rem;">
            <div style="font-size: 0.75rem; font-weight: 700; color: var(--emerald); text-transform: uppercase; letter-spacing: 0.05em;">Windows Desktop Interface</div>
            <h3 style="font-size: 1.25rem; font-weight: 800; color: var(--white); margin-top: 0.2rem;">Closr 3-Column Desktop Architecture</h3>
          </div>
          <img src="/assets/laptop-hero.png" class="theme-img-dark" alt="Closr Windows Application Interface on Laptop" style="width: 100%; max-width: 720px; height: auto; margin: 0 auto; border-radius: 10px;" loading="lazy">
          <img src="/assets/laptop-hero-light.png" class="theme-img-light" alt="Closr Windows Application Interface on Laptop (Light Theme)" style="width: 100%; max-width: 720px; height: auto; margin: 0 auto; border-radius: 10px;" loading="lazy">
          <div style="display: grid; grid-template-columns: repeat(auto-fit, minmax(200px, 1fr)); gap: 0.85rem; margin-top: 1.25rem; padding-top: 1.25rem; border-top: 1px solid var(--border); font-size: 0.82rem; color: var(--silver);">
            <div><strong style="color: var(--white); display: block; margin-bottom: 0.2rem;">Left Column: Identity</strong>Device name, SPKI fingerprint copy snippet, system shortcuts.</div>
            <div><strong style="color: var(--white); display: block; margin-bottom: 0.2rem;">Center Column: Radar</strong>Live concentric mDNS radar with drag-and-drop frosted dropzone.</div>
            <div><strong style="color: var(--white); display: block; margin-bottom: 0.2rem;">Right Column: Peers</strong>Discovered devices list, active transfers, and action panel.</div>
          </div>
        </div>

        <!-- 1. Windows Installation and Setup -->
        <section id="installation" class="support-section searchable-support-block">
          <div class="support-section-header">
            <span class="support-section-num">1</span>
            <h2>Windows Installation &amp; Setup</h2>
          </div>
          <p>
            Closr for Windows is available in two official 64-bit distributions so you can choose between full OS shell integration or a zero-install portable folder:
          </p>
          <div class="support-grid-2">
            <div class="support-mini-card">
              <h4>Option A: Setup Installer (Recommended)</h4>
              <p>
                <strong><code>${winInstaller.filename}</code> (${winInstaller.sizeDisplay})</strong><br>
                Standard Inno Setup installer. Creates Start Menu and optional Desktop shortcuts, registers clean uninstallation, and enables one-click Windows Explorer context menus.
              </p>
              <div style="margin-top: 0.75rem;">
                <a href="/download/windows" class="btn btn-primary btn-sm">Download Installer (.exe)</a>
              </div>
            </div>
            <div class="support-mini-card">
              <h4>Option B: Portable ZIP Archive</h4>
              <p>
                <strong><code>${winZip.filename}</code> (${winZip.sizeDisplay})</strong><br>
                Extract anywhere and run <code>Closr.exe</code> directly without administrator privileges. Ideal for restricted workstations or running from an external drive.
              </p>
              <div style="margin-top: 0.75rem;">
                <a href="/download/windows-portable" class="btn btn-secondary btn-sm">Download Portable (.zip)</a>
              </div>
            </div>
          </div>

          <h3>Verifying Binary Integrity (SHA-256)</h3>
          <p>
            Before running any downloaded executable, you can verify its cryptographic SHA-256 hash in Windows PowerShell:
          </p>
          <pre class="support-code">Get-FileHash -Algorithm SHA256 .\\${winInstaller.filename}
# Expected: ${winInstaller.sha256}

Get-FileHash -Algorithm SHA256 .\\${winZip.filename}
# Expected: ${winZip.sha256}</pre>

          <h3>Upgrading &amp; Uninstalling on Windows</h3>
          <ul>
            <li><strong>In-Place Upgrades:</strong> Running a newer Setup Installer automatically closes any running <code>Closr.exe</code> instance and upgrades in place while preserving your paired devices and Closr Pro license.</li>
            <li><strong>Clean Uninstallation:</strong> Uninstall via <strong>Windows Settings &rarr; Apps &rarr; Installed apps &rarr; Closr</strong>. If your PC is online during uninstallation, the uninstaller runs <code>Closr.exe --deactivate-on-uninstall</code> to automatically release your Closr Pro device slot and remove shell registry entries.</li>
          </ul>
        </section>

        <!-- 2. System Requirements (Windows 10/11) -->
        <section id="requirements" class="support-section searchable-support-block">
          <div class="support-section-header">
            <span class="support-section-num">2</span>
            <h2>System Requirements (Windows 10 / 11)</h2>
          </div>
          <ul>
            <li><strong>Operating System:</strong> Windows 10 (version 1809 / build 17763 or newer) or Windows 11.</li>
            <li><strong>Processor Architecture:</strong> 64-bit (<code>x64</code> / AMD64).</li>
            <li><strong>Memory (RAM):</strong> Approximately 185 MB RAM when open. Closr's Rust transfer engine uses a flat <strong>64 KB streaming buffer</strong> regardless of whether you transfer a 1 MB photo or a 100 GB archive.</li>
            <li><strong>Network Interface:</strong> Wi-Fi adapter or Ethernet connection connected to the same local router/subnet as your peer device (or connected directly to an Android phone's Mobile Hotspot).</li>
            <li><strong>Display &amp; File System:</strong> Supports Per-Monitor v2 High-DPI scaling and Win32 long file paths (<code>&lt;longPathAware&gt;</code> enabled for deeply nested directory transfers).</li>
          </ul>
        </section>

        <!-- 3. Device Discovery and Connection Troubleshooting -->
        <section id="discovery" class="support-section searchable-support-block">
          <div class="support-section-header">
            <span class="support-section-num">3</span>
            <h2>Device Discovery &amp; Connection Troubleshooting</h2>
          </div>
          <p>
            Closr discovers nearby Windows and Android devices automatically using zero-configuration mDNS/DNS-SD (<code>_beside._tcp.local.</code>) over UDP multicast (<code>224.0.0.251:5353</code>). If your Android device or second PC does not appear on the radar, check the following:
          </p>
          <h3>1. Verify Both Devices Share the Same Local Subnet</h3>
          <p>
            Both devices must be on the same local network segment (for example, both having <code>192.168.1.x</code> IP addresses). If your PC is plugged into a wired router and your phone is connected to a separate mesh guest network or double-NAT extender, multicast packets may not cross between subnets.
          </p>
          <h3>2. Wi-Fi Client / AP Isolation (Guest &amp; Public Networks)</h3>
          <p>
            Many hotel, university, corporate, and coffee shop Wi-Fi networks enable <strong>Client Isolation (AP Isolation)</strong>, which blocks devices on the same Wi-Fi from communicating peer-to-peer.
          </p>
          <div class="support-callout">
            <strong>Workaround for Public Wi-Fi:</strong>
            Turn on the <strong>Mobile Hotspot</strong> on your Android phone and connect your Windows PC directly to the phone's hotspot. Closr works at full Wi-Fi speed over a local hotspot without consuming any mobile data.
          </div>
          <h3>3. VPNs &amp; Virtual Network Switches (WSL2, Hyper-V, Docker)</h3>
          <p>
            Active VPN clients with "Kill Switch" or "Block LAN Traffic" enabled will route all local traffic into the VPN tunnel. In VPN settings, enable <strong>"Allow LAN Traffic"</strong> or <strong>Split Tunneling</strong>. Closr automatically filters out virtual adapters (such as WSL, Hyper-V, Docker, and VMware vEthernet switches) and binds mDNS to your physical Wi-Fi/Ethernet adapter.
          </p>
          <h3>4. Windows Firewall &amp; Inbound Port Permissions</h3>
          <p>
            Closr listens for incoming TLS 1.3 transfer connections on TCP port <strong>61734</strong> and receives mDNS announcements on UDP port <strong>5353</strong>. If Windows Firewall prompts you on first launch, allow Closr on <em>Private Networks</em>. You can verify the rule in Windows Security &rarr; Firewall &amp; Network Protection &rarr; Allow an app through firewall &rarr; <strong>Closr</strong>.
          </p>
          <h3>5. Manual IP:Port &amp; QR Code Fallback</h3>
          <p>
            If your router blocks UDP multicast (mDNS), you can still connect directly over TCP:
          </p>
          <ol>
            <li>Click <strong>Connect by IP / QR</strong> in Closr.</li>
            <li>Enter the peer device's local IP address and port (displayed in the peer's Closr app header or network info sheet) or scan its QR code from your Android phone.</li>
          </ol>
        </section>

        <!-- 4. Sending and Receiving Files -->
        <section id="transfers" class="support-section searchable-support-block">
          <div class="support-section-header">
            <span class="support-section-num">4</span>
            <h2>Sending &amp; Receiving Files on Windows</h2>
          </div>
          <h3>Ways to Send Files, Folders &amp; Text</h3>
          <ul>
            <li><strong>Drag-and-Drop Dropzone:</strong> Drag any file or folder from Windows Explorer directly onto the Closr window or onto a specific peer card on the radar.</li>
            <li><strong>Windows Explorer Context Menu ("Send with Closr"):</strong> Right-click any file or folder in Windows Explorer and select <strong>Send with Closr</strong>. If one paired device is online, the transfer starts immediately; if multiple devices are online, a compact peer selector appears.</li>
            <li><strong>Windows SendTo Menu:</strong> Right-click any selection in Explorer &rarr; <strong>Send to &rarr; Closr</strong>.</li>
            <li><strong>Clipboard &amp; Text Snippets:</strong> Click a peer or use the text action button to send terminal commands, URLs, or notes directly to the peer device without saving temporary files on disk.</li>
            <li><strong>Simultaneous Multi-Device Fanout (Closr Pro):</strong> Select multiple paired devices on the concentric radar or device list to transfer files, folders, or clipboard notes to all chosen devices concurrently over independent TLS 1.3 streams.</li>
            <li><strong>Custom Device Groups (Closr Pro):</strong> In the Device Groups tab, create named groups of frequently paired devices (e.g., "Design Team", "Workstations"). Selecting a group automatically detects which members are online and initiates simultaneous transfer, skipping offline devices with zero delay.</li>
          </ul>

          <h3>Receiving Files, Interactive Toasts &amp; Auto-Rename</h3>
          <ul>
            <li><strong>Default Save Location:</strong> Incoming files are saved to <code>Downloads\Closr</code> by default. Closr Pro users can configure any custom folder or drive in <strong>Settings &rarr; Save Location</strong>.</li>
            <li><strong>Collision-Safe Auto-Renaming:</strong> Closr <strong>never overwrites</strong> existing files. If <code>report.pdf</code> already exists, the new file is automatically saved as <code>report (1).pdf</code>.</li>
            <li><strong>Atomic <code>.part</code> Streaming:</strong> Files stream to a temporary <code>.part</code> file in 64 KB chunks and are renamed to their final filename only after the end-to-end SHA-256 hash is verified.</li>
            <li><strong>Native WinRT Toast Notifications:</strong> Incoming requests trigger actionable Windows notifications with <strong>Accept</strong> / <strong>Decline</strong> buttons (requests expire after 60 seconds), plus <strong>Copy</strong> for text messages and <strong>Open</strong> / <strong>Open folder</strong> when a file transfer finishes.</li>
            <li><strong>System Tray &amp; Start with Windows:</strong> Closing the main window minimizes Closr to the Windows System Tray so you can continue receiving files in the background. Right-click the tray icon to pause receiving, toggle Auto-Accept, or quit completely.</li>
          </ul>
        </section>

        <!-- 5. Device Pairing and Security -->
        <section id="pairing-security" class="support-section searchable-support-block">
          <div class="support-section-header">
            <span class="support-section-num">5</span>
            <h2>Device Pairing &amp; Security</h2>
          </div>
          <p>
            Every connection in Closr is protected by <strong>Mutual TLS 1.3</strong> using self-signed X.509 device certificates verified by pinned SHA-256 Subject Public Key Info (SPKI) fingerprints.
          </p>
          <ul>
            <li><strong>8-Digit SAS Verification:</strong> When pairing a Windows PC with another device, both screens display an 8-digit Short Authentication String (derived via RFC 8446 TLS Exporter <code>EXPORTER-beside-pairing-v1</code>). Visually confirm the numbers match before clicking <strong>Confirm Pairing</strong>.</li>
            <li><strong>Windows DPAPI Key Protection:</strong> Your PC's private identity key is encrypted at rest using the native <strong>Windows Data Protection API (DPAPI)</strong> tied to your Windows user account.</li>
            <li><strong>Managing Trusted Devices:</strong> View or unpair devices anytime in <strong>Settings &rarr; Paired Devices</strong>. Removing a peer immediately revokes its pinned certificate from your local <code>TrustStore</code>.</li>
            <li><strong>Zero-Click Auto-Accept (Closr Pro):</strong> Once a device is paired, Closr Pro users can enable <strong>Auto-Accept from Paired Devices</strong> in Settings or the System Tray menu. Unpaired devices can <em>never</em> auto-accept.</li>
          </ul>
        </section>

        <!-- 6. Firewall and Network-Related Issues -->
        <section id="firewall-network" class="support-section searchable-support-block">
          <div class="support-section-header">
            <span class="support-section-num">6</span>
            <h2>Firewall &amp; Network-Related Issues</h2>
          </div>
          <p>
            The most common reason a Windows PC cannot discover or accept connections from an Android phone is the <strong>Windows Network Profile</strong> or <strong>Windows Defender Firewall</strong> blocking inbound LAN packets.
          </p>
          <h3>Step 1: Set Your Wi-Fi / Ethernet Network Profile to "Private"</h3>
          <p>
            Windows blocks local device discovery by default when a Wi-Fi network is marked as <em>Public</em>:
          </p>
          <ol>
            <li>Open <strong>Windows Settings &rarr; Network &amp; internet &rarr; Wi-Fi</strong> (or <strong>Ethernet</strong>).</li>
            <li>Click your active network connection properties.</li>
            <li>Under <strong>Network profile type</strong>, switch from <em>Public network</em> to <strong>Private network</strong>.</li>
          </ol>

          <h3>Step 2: Allow <code>Closr.exe</code> in Windows Defender Firewall</h3>
          <ol>
            <li>Open the Start Menu, type <strong>Allow an app through Windows Firewall</strong>, and press Enter.</li>
            <li>Click <strong>Change settings</strong>, then locate <strong>Closr</strong> (<code>Closr.exe</code>) in the list.</li>
            <li>Ensure the checkbox for <strong>Private</strong> is checked (and <strong>Public</strong> if you use Mobile Hotspots that Windows categorizes as public).</li>
            <li>If Closr is not listed, click <strong>Allow another app... &rarr; Browse</strong>, select <code>Closr.exe</code>, and add it.</li>
          </ol>

          <h3>Required Local Ports &amp; Protocols</h3>
          <ul>
            <li><strong>Discovery (mDNS):</strong> Outbound and inbound UDP port <code>5353</code> (multicast address <code>224.0.0.251</code>).</li>
            <li><strong>Peer-to-Peer Transfer &amp; Pairing:</strong> Inbound and outbound TCP on port <code>61734</code> (or the ephemeral local listener port advertised in the mDNS record) over TLS 1.3.</li>
          </ul>
        </section>

        <!-- 7. Frequently Asked Questions -->
        <section id="faq" class="support-section searchable-support-block">
          <div class="support-section-header">
            <span class="support-section-num">7</span>
            <h2>Frequently Asked Questions (Windows Desktop)</h2>
          </div>
          <div class="faq-item">
            <h3>Should I download the Setup Installer (.exe) or the Portable Archive (.zip)?</h3>
            <p>We recommend the <strong>Setup Installer (<code>.exe</code>)</strong> for most users because it configures Start Menu shortcuts, Explorer right-click integration, and automatic update installation. Use the <strong>Portable Archive (<code>.zip</code>)</strong> if you do not have Administrator privileges or want to run Closr from a USB drive.</p>
          </div>
          <div class="faq-item">
            <h3>Why don't I see "Send with Closr" on the top-level Windows 11 right-click menu?</h3>
            <p>Windows 11 restricts the top-level modern context menu to MSIX-packaged Store apps. In Windows 11, you can access <strong>Send with Closr</strong> by pressing <kbd>Shift</kbd> + Right-Click (or clicking <strong>Show more options</strong>), or by using <strong>Send to &rarr; Closr</strong>.</p>
          </div>
          <div class="faq-item">
            <h3>Can a Free Windows user receive large files from a Closr Pro Android user?</h3>
            <p><strong>Yes.</strong> Receiving files and folders from a Closr Pro sender is 100% free and unrestricted on all devices. Tier limits (1 file up to 1 MB, 40-character text, 1 paired peer) apply only when initiating outgoing transfers from a Free device.</p>
          </div>
          <div class="faq-item">
            <h3>How do I hide sensitive text message contents in Windows notifications?</h3>
            <p>Open <strong>Settings &rarr; Notifications</strong> in Closr and enable <strong>Hide message previews</strong>. Desktop toast notifications will alert you that a message arrived without displaying its text on screen.</p>
          </div>
          <div class="faq-item">
            <h3>How does the automatic Update Checker work on Windows?</h3>
            <p>Closr checks GitHub Releases (<code>api.github.com/repos/thisma-labs/beside/releases/latest</code>) at most once every 24 hours with zero personal data or telemetry. When an update is downloaded, Closr verifies its SHA-256 checksum against <code>SHA256SUMS.txt</code> before launching the installer. You can disable automatic update checks anytime in <strong>Settings</strong>.</p>
          </div>
        </section>

        <!-- 8. Known Issues and Solutions -->
        <section id="known-issues" class="support-section searchable-support-block">
          <div class="support-section-header">
            <span class="support-section-num">8</span>
            <h2>Known Issues &amp; Solutions (Windows Desktop)</h2>
          </div>
          <div class="faq-item">
            <h3>Issue: Windows SmartScreen shows "Windows protected your PC" when launching the installer</h3>
            <p><strong>Solution:</strong> New software releases may trigger a SmartScreen reputation prompt until sufficient download volume is reached. Verify the SHA-256 hash using <code>Get-FileHash</code> as shown in Section 1, then click <strong>More info &rarr; Run anyway</strong>.</p>
          </div>
          <div class="faq-item">
            <h3>Issue: Desktop toast notifications do not appear for incoming transfers</h3>
            <p><strong>Solution:</strong> Check if Windows <strong>Focus Assist / Do Not Disturb</strong> is enabled in the Windows system tray (especially when a full-screen app or game is open). Even if a Windows toast is suppressed by Focus Assist, incoming requests always appear in the <strong>Pending Requests</strong> card at the top of the Closr home window for 60 seconds.</p>
          </div>
          <div class="faq-item">
            <h3>Issue: Peers disappear after Windows wakes from Sleep or Hibernation</h3>
            <p><strong>Solution:</strong> Windows network adapters may take 3–5 seconds to re-establish an IPv4 lease after waking from sleep. Closr automatically detects network interface changes and reinitializes its mDNS listener once Wi-Fi connectivity is restored.</p>
          </div>
          <div class="faq-item">
            <h3>Issue: Reinstalling Windows left an old device slot active on my Pro license</h3>
            <p><strong>Solution:</strong> If you formatted your PC without uninstalling Closr first, open the <a href="/devices" style="color: var(--emerald);">Closr Pro Device Manager (/devices)</a>, sign in with your license key, and click <strong>Deactivate</strong> next to the old PC entry to free the slot immediately.</p>
          </div>
        </section>
      </div>
    </div>
  </div>
  `;
}

export function renderMobileSupportPage(release: ReleaseSpec): string {
  const androidApk = release.artifacts.androidApk;

  return `
  ${renderSupportStyles()}
  <div class="container">
    <!-- Top Navigation & Platform Switcher Bar -->
    <div class="platform-switcher-bar" aria-label="Support Platform Switcher">
      <div class="breadcrumb-nav">
        <a href="/support">
          <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><line x1="19" y1="12" x2="5" y2="12"/><polyline points="12 19 5 12 12 5"/></svg>
          Support Center
        </a>
        <span>/</span>
        <span style="color: var(--cyan); font-weight: 700;">Android Mobile Support</span>
      </div>
      <div class="platform-tabs" role="navigation" aria-label="Switch Support Platform">
        <a href="/support" class="platform-tab">All Support</a>
        <a href="/support/desktop" class="platform-tab">
          <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><rect x="2" y="3" width="20" height="14" rx="2"/><line x1="8" y1="21" x2="16" y2="21"/><line x1="12" y1="17" x2="12" y2="21"/></svg>
          &larr; Switch to Desktop (Windows)
        </a>
        <a href="/support/mobile" class="platform-tab active-mobile" aria-current="page">
          <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2"><rect x="5" y="2" width="14" height="20" rx="2"/><line x1="12" y1="18" x2="12.01" y2="18"/></svg>
          Mobile (Android)
        </a>
      </div>
    </div>

    <!-- Mobile Support Hero -->
    <section class="support-hero">
      <div class="support-badge cyan">ANDROID 8.0+ PHONES &amp; TABLETS (arm64-v8a) &bull; v${release.version}</div>
      <h1 class="support-title">Closr for Android — Mobile Support</h1>
      <p class="support-subtitle">
        Official APK installation guide, local Wi-Fi permissions, Share Sheet &amp; Gallery integration, and battery optimization settings for Xiaomi MIUI/HyperOS, Samsung One UI, and Pixel devices.
      </p>
      <div class="support-search-wrap">
        <div class="support-search-box">
          <svg class="support-search-icon" width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><circle cx="11" cy="11" r="8"/><line x1="21" y1="21" x2="16.65" y2="16.65"/></svg>
          <input
            id="mobile-search"
            type="search"
            class="support-search-input"
            placeholder="Search Android support (e.g., APK, permissions, MIUI, battery, hotspot, gallery)..."
            aria-label="Search Android mobile support"
            oninput="filterSupportSections('mobile-search', 'mobile-search-status')"
          >
        </div>
        <div id="mobile-search-status" class="search-status" aria-live="polite"></div>
      </div>
    </section>

    <div class="support-layout">
      <!-- Sticky Sidebar Navigation -->
      <aside class="support-sidebar" aria-label="Mobile Support Sections">
        <h3>Mobile Topics</h3>
        <ul class="support-toc">
          <li><a href="#installation">1. Android Installation &amp; Setup</a></li>
          <li><a href="#requirements">2. System Requirements</a></li>
          <li><a href="#permissions">3. Local Network Permissions</a></li>
          <li><a href="#discovery">4. Discovery &amp; Troubleshooting</a></li>
          <li><a href="#transfers">5. Sending &amp; Receiving Files</a></li>
          <li><a href="#pairing-security">6. Pairing &amp; Security</a></li>
          <li><a href="#battery-background">7. Background &amp; Battery</a></li>
          <li><a href="#faq">8. Frequently Asked Questions</a></li>
          <li><a href="#known-issues">9. Known Issues &amp; Solutions</a></li>
        </ul>
        <div class="support-sidebar-switch">
          <div style="font-size: 0.78rem; color: var(--silver); margin-bottom: 0.5rem;">Looking for Windows PC help?</div>
          <a href="/support/desktop" class="btn btn-secondary btn-sm" style="width: 100%; border-color: rgba(34, 197, 94, 0.4); color: var(--emerald);">
            Windows Desktop Support &rarr;
          </a>
          <a href="/support" style="display: block; text-align: center; margin-top: 0.65rem; font-size: 0.8rem; color: var(--silver); text-decoration: none;">
            &larr; Return to Support Landing Page
          </a>
        </div>
      </aside>

      <!-- Main Mobile Support Content -->
      <div class="support-content">
        <!-- Android Visual Device Interface Showcase -->
        <div style="margin-bottom: 2rem; background: var(--card); border: 1px solid var(--border); border-radius: 18px; padding: 1.5rem; box-shadow: var(--shadow-card);">
          <div style="text-align: center; margin-bottom: 1rem;">
            <div style="font-size: 0.75rem; font-weight: 700; color: var(--cyan); text-transform: uppercase; letter-spacing: 0.05em;">Android Mobile Interface</div>
            <h3 style="font-size: 1.25rem; font-weight: 800; color: var(--white); margin-top: 0.2rem;">Closr 4-Tab Mobile Navigation</h3>
          </div>
          <div style="text-align: center;">
            <img src="/assets/phone-hero.png" class="theme-img-dark" alt="Closr Android Application Interface on Smartphone" style="width: 100%; max-width: 320px; height: auto; margin: 0 auto; border-radius: 10px;" loading="lazy">
            <img src="/assets/phone-hero-light.png" class="theme-img-light" alt="Closr Android Application Interface on Smartphone (Light Theme)" style="width: 100%; max-width: 320px; height: auto; margin: 0 auto; border-radius: 10px;" loading="lazy">
          </div>
          <div style="display: grid; grid-template-columns: repeat(auto-fit, minmax(180px, 1fr)); gap: 0.85rem; margin-top: 1.25rem; padding-top: 1.25rem; border-top: 1px solid var(--border); font-size: 0.82rem; color: var(--silver);">
            <div><strong style="color: var(--white); display: block; margin-bottom: 0.2rem;">1. Home Tab</strong>Local identity status, nearby device cards with one-tap pair/send.</div>
            <div><strong style="color: var(--white); display: block; margin-bottom: 0.2rem;">2. Activity Tab</strong>Categorized transfer logs (Files, Folders, Messages).</div>
            <div><strong style="color: var(--white); display: block; margin-bottom: 0.2rem;">3. Trusted Tab</strong>Pinned cryptographic certificates with instant trust revocation.</div>
            <div><strong style="color: var(--white); display: block; margin-bottom: 0.2rem;">4. Settings Tab</strong>Storage Access Framework (SAF) folder picker and background locks.</div>
          </div>
        </div>

        <!-- 1. Android Installation and Setup -->
        <section id="installation" class="support-section searchable-support-block">
          <div class="support-section-header">
            <span class="support-section-num cyan">1</span>
            <h2>Android Installation &amp; Setup</h2>
          </div>
          <p>
            Closr for Android is distributed as an official, cryptographically signed release APK (<code>${androidApk.filename}</code>, ${androidApk.sizeDisplay}) while Google Play Store publication is in progress.
          </p>
          <div style="margin: 1rem 0 1.25rem;">
            <a href="/download/android" class="btn btn-primary btn-sm">Download Signed Android APK (v${release.version})</a>
          </div>
          <h3>Step-by-Step Installation</h3>
          <ol>
            <li>Download <code>${androidApk.filename}</code> on your Android phone or tablet (or transfer it from your PC).</li>
            <li>Tap the downloaded APK file in your browser or <strong>Files</strong> app.</li>
            <li>If prompted, enable <strong>Allow from this source</strong> (<em>Install unknown apps</em>) for your browser or file manager, then tap <strong>Install</strong>.</li>
            <li>Once installed, you can turn <em>Install unknown apps</em> back off if desired.</li>
          </ol>
          <div class="support-callout cyan">
            <strong>About Android Sideloading Notices:</strong>
            When downloading an APK directly outside the Google Play Store, Android browsers display a standard message such as <em>"File might be harmful"</em>. Every official Closr APK is signed with the Tyranox release key and can be verified against our published SHA-256 checksum below.
          </div>
          <h3>Verifying APK Integrity (SHA-256)</h3>
          <pre class="support-code">sha256sum ${androidApk.filename}
# Expected: ${androidApk.sha256}</pre>
          <p>
            <strong>Updating Closr on Android:</strong> Installing a newer official release APK updates Closr in place. Your paired devices, custom settings, and Closr Pro license remain intact.
          </p>
        </section>

        <!-- 2. Android System Requirements -->
        <section id="requirements" class="support-section searchable-support-block">
          <div class="support-section-header">
            <span class="support-section-num cyan">2</span>
            <h2>Android System Requirements</h2>
          </div>
          <ul>
            <li><strong>Operating System:</strong> Android 8.0 Oreo (API level 26) through Android 16.</li>
            <li><strong>Processor Architecture:</strong> 64-bit ARM (<code>arm64-v8a</code>). Virtually all Android phones and tablets manufactured since 2018 use <code>arm64-v8a</code>.</li>
            <li><strong>Memory (RAM):</strong> Flat <strong>64 KB streaming buffer</strong> — designed for bounded memory usage during multi-gigabyte transfers to prevent excessive memory pressure.</li>
            <li><strong>Network:</strong> Local Wi-Fi connection on the same router as your peer device, or Android <strong>Mobile Hotspot</strong> mode. No cellular data plan or internet connection is required for transfers.</li>
          </ul>
        </section>

        <!-- 3. Local Network Permissions -->
        <section id="permissions" class="support-section searchable-support-block">
          <div class="support-section-header">
            <span class="support-section-num cyan">3</span>
            <h2>Local Network &amp; System Permissions</h2>
          </div>
          <p>
            Closr follows a strict least-privilege permission model. It <strong>never</strong> requests access to your Contacts, Microphone, Phone State/IMEI, or Fine GPS Location. Here is why each Android permission is used:
          </p>
          <div class="support-grid-2">
            <div class="support-mini-card">
              <h4>Wi-Fi &amp; Multicast State</h4>
              <p><code>ACCESS_WIFI_STATE</code> &amp; <code>CHANGE_WIFI_MULTICAST_STATE</code> allow Closr to acquire an Android <code>MulticastLock</code> so your phone's Wi-Fi chip can receive mDNS peer discovery packets (<code>_beside._tcp.local.</code>).</p>
            </div>
            <div class="support-mini-card">
              <h4>Notifications (Android 13+)</h4>
              <p><code>POST_NOTIFICATIONS</code> is required on Android 13 and newer to display incoming transfer approval prompts and the foreground transfer progress notification.</p>
            </div>
            <div class="support-mini-card">
              <h4>Foreground Data Sync Service</h4>
              <p><code>FOREGROUND_SERVICE</code> &amp; <code>FOREGROUND_SERVICE_DATA_SYNC</code> keep active file transfers running at full speed if you switch apps or lock your screen mid-transfer.</p>
            </div>
            <div class="support-mini-card">
              <h4>Storage &amp; Custom Folders (SAF)</h4>
              <p>Received files save to <code>Downloads/Closr</code> without requiring broad all-files access. Closr Pro users can grant folder-specific permission via the Android Storage Access Framework (SAF).</p>
            </div>
          </div>
        </section>

        <!-- 4. Device Discovery and Connection Troubleshooting -->
        <section id="discovery" class="support-section searchable-support-block">
          <div class="support-section-header">
            <span class="support-section-num cyan">4</span>
            <h2>Device Discovery &amp; Connection Troubleshooting</h2>
          </div>
          <h3>1. Same Wi-Fi Network or Android Mobile Hotspot</h3>
          <p>
            Ensure your Android device and Windows PC are connected to the same Wi-Fi router. If you are away from home or on a restricted guest Wi-Fi with Client Isolation, turn on your Android phone's <strong>Wi-Fi Hotspot</strong> and connect your Windows PC directly to your phone.
          </p>
          <h3>2. Cellular Data Interface Filtering (Automatic)</h3>
          <p>
            You do <strong>not</strong> need to turn off mobile data (4G/5G) to use Closr. Closr automatically filters out cellular network interfaces (such as <code>rmnet</code>, <code>ccmni</code>, and <code>pdp</code>) so local discovery and TLS connections always bind strictly to your Wi-Fi or Hotspot LAN interface.
          </p>
          <h3>3. Automatic Reconnection Recovery</h3>
          <p>
            If your phone briefly loses Wi-Fi signal or you toggle Wi-Fi off and back on while Closr is open, Closr's Android connectivity observer automatically re-acquires the Wi-Fi <code>MulticastLock</code> and restarts mDNS discovery so your phone reappears on your PC without restarting the app.
          </p>
          <h3>4. Connect by IP or QR Code</h3>
          <p>
            If a router blocks multicast discovery, tap <strong>Connect by IP / QR</strong> on your phone to scan the QR code displayed on your Windows PC (or type the PC's <code>IP:port</code> directly).
          </p>
        </section>

        <!-- 5. Sending and Receiving Files -->
        <section id="transfers" class="support-section searchable-support-block">
          <div class="support-section-header">
            <span class="support-section-num cyan">5</span>
            <h2>Sending &amp; Receiving Files on Android</h2>
          </div>
          <h3>Sharing Directly from Any App (Android Share Sheet)</h3>
          <p>
            You don't need to open Closr first to send photos, videos, PDFs, or links:
          </p>
          <ol>
            <li>In <strong>Google Photos</strong>, <strong>Gallery</strong>, <strong>Files by Google</strong>, or your browser, tap the standard Android <strong>Share</strong> icon.</li>
            <li>Select <strong>Closr</strong> from the share sheet (supports both single <code>ACTION_SEND</code> and multi-file <code>ACTION_SEND_MULTIPLE</code>).</li>
            <li>Tap your Windows PC or second Android device to start streaming immediately in bounded 64 KB chunks.</li>
          </ol>

          <h3>Where Received Files Are Saved &amp; Gallery Auto-Scan</h3>
          <ul>
            <li><strong>Default Save Folder:</strong> Incoming files are saved to <code>Internal Storage/Download/Closr</code> (visible in any file manager under <strong>Downloads &rarr; Closr</strong>).</li>
            <li><strong>Instant Gallery Appearance:</strong> When Closr receives photos or videos (JPEG, PNG, WebP, HEIC, MP4, MOV, MKV, etc.), it automatically invokes Android's <code>MediaScannerConnection.scanFile</code> so your media appears immediately in Google Photos and your system Gallery without rebooting.</li>
            <li><strong>Collision Protection:</strong> Existing files are never overwritten; duplicate filenames are automatically renamed (e.g., <code>IMG_2048 (1).jpg</code>).</li>
            <li><strong>Custom Save Directory (Closr Pro):</strong> Pro users can choose any custom folder on internal storage or an SD card via <strong>Settings &rarr; Save Location</strong> using Android's Storage Access Framework.</li>
            <li><strong>Simultaneous Multi-Device Fanout (Closr Pro):</strong> Select multiple paired devices chips on the Home screen to send files, photos, or text to several devices at once over independent concurrent streams.</li>
            <li><strong>Device Groups (Closr Pro):</strong> Organize family or office devices into custom groups. Selecting a group displays online and offline members and transfers to all online devices in parallel.</li>
          </ul>
        </section>

        <!-- 6. Device Pairing and Security -->
        <section id="pairing-security" class="support-section searchable-support-block">
          <div class="support-section-header">
            <span class="support-section-num cyan">6</span>
            <h2>Device Pairing &amp; Security</h2>
          </div>
          <ul>
            <li><strong>Mutual TLS 1.3 &amp; SPKI Pinning:</strong> Both your Android device and Windows PC authenticate each other using self-signed X.509 certificates with pinned SHA-256 public-key fingerprints.</li>
            <li><strong>8-Digit SAS Verification Code:</strong> During initial pairing, verify that the 8-digit numeric code on your Android screen matches the code on your PC before tapping <strong>Confirm</strong>.</li>
            <li><strong>Hardware-Backed Android Keystore:</strong> Your Android device's private identity key is encrypted at rest using <strong>Android Keystore AES-256-GCM</strong> hardware-backed key storage and cannot be extracted by other apps.</li>
            <li><strong>Auto-Accept (Closr Pro):</strong> In <strong>Settings</strong>, Closr Pro users can enable <strong>Auto-Accept</strong> so transfers from already-paired devices begin automatically without tapping Accept each time.</li>
          </ul>
        </section>

        <!-- 7. Background Activity and Battery Optimization -->
        <section id="battery-background" class="support-section searchable-support-block">
          <div class="support-section-header">
            <span class="support-section-num cyan">7</span>
            <h2>Background Activity &amp; Battery Optimization</h2>
          </div>
          <p>
            During an active file transfer, Closr runs a foreground service (<code>BesideForegroundService</code>) so Android does not interrupt large transfers when you switch apps. If you also want your phone to remain discoverable while Closr is minimized in the background, enable <strong>Background Visibility</strong> in Closr Settings and configure your phone manufacturer's battery settings below:
          </p>
          <div class="support-callout amber">
            <strong>Why OEM Battery Settings Matter:</strong>
            Several Android skins (especially Xiaomi MIUI/HyperOS, Samsung One UI, and OPPO/Realme ColorOS) aggressively suspend background network sockets and Wi-Fi multicast locks 1–3 minutes after the screen turns off unless the app is set to <em>Unrestricted</em>.
          </div>

          <div class="support-grid-2">
            <div class="support-mini-card">
              <h4>Xiaomi / Redmi / POCO (MIUI &amp; HyperOS)</h4>
              <p>
                1. Long-press the <strong>Closr</strong> icon &rarr; <strong>App info</strong>.<br>
                2. Enable <strong>Autostart</strong> (or <em>Background autostart</em>).<br>
                3. Tap <strong>Battery saver</strong> (or <strong>Battery</strong>) &rarr; select <strong>No restrictions</strong>.
              </p>
            </div>
            <div class="support-mini-card">
              <h4>Samsung Galaxy (One UI)</h4>
              <p>
                1. Long-press <strong>Closr</strong> &rarr; <strong>App info (i)</strong>.<br>
                2. Tap <strong>Battery</strong> &rarr; select <strong>Unrestricted</strong>.<br>
                3. Ensure Closr is not added to <em>Sleeping apps</em> or <em>Deep sleeping apps</em> in Device Care.
              </p>
            </div>
            <div class="support-mini-card">
              <h4>OPPO / OnePlus / Realme (ColorOS &amp; OxygenOS)</h4>
              <p>
                1. Open <strong>App info &rarr; Battery usage</strong>.<br>
                2. Enable <strong>Allow background activity</strong> and <strong>Allow auto-launch</strong>.
              </p>
            </div>
            <div class="support-mini-card">
              <h4>Google Pixel &amp; Stock Android</h4>
              <p>
                1. Long-press <strong>Closr</strong> &rarr; <strong>App info &rarr; App battery usage</strong>.<br>
                2. Enable <strong>Allow background usage</strong> &rarr; select <strong>Unrestricted</strong>.
              </p>
            </div>
          </div>
        </section>

        <!-- 8. Frequently Asked Questions -->
        <section id="faq" class="support-section searchable-support-block">
          <div class="support-section-header">
            <span class="support-section-num cyan">8</span>
            <h2>Frequently Asked Questions (Android Mobile)</h2>
          </div>
          <div class="faq-item">
            <h3>Does Closr use my mobile data plan when transferring large files?</h3>
            <p><strong>No.</strong> All file, folder, and text transfers travel strictly over your local Wi-Fi network or local hotspot connection. Closr explicitly ignores cellular data interfaces (4G/5G) for peer discovery and file transfers.</p>
          </div>
          <div class="faq-item">
            <h3>Can my Free Android app receive unlimited files from my Closr Pro Windows PC?</h3>
            <p><strong>Yes, and vice versa.</strong> Also, a single Closr Pro license covers up to <strong>3 personal devices</strong>, so you can activate the same license key on both your Windows PC and your Android phone at no extra cost.</p>
          </div>
          <div class="faq-item">
            <h3>Where do text messages sent to my Android phone go?</h3>
            <p>Incoming text snippets appear in an in-app card and notification with a one-tap <strong>Copy</strong> button to copy the text to your Android clipboard. Text message bodies are never written unencrypted to disk.</p>
          </div>
          <div class="faq-item">
            <h3>What happens to my Closr Pro activation if I uninstall and reinstall the Android app?</h3>
            <p>Before uninstalling, you can tap <strong>Settings &rarr; Closr Pro &rarr; Deactivate This Device</strong> to release your slot immediately. If you already uninstalled the app, simply re-enter your license key after reinstalling (Closr automatically reclaims slots matching the same device name) or manage your slots at <a href="/devices" style="color: var(--cyan);">/devices</a>.</p>
          </div>
        </section>

        <!-- 9. Known Issues and Solutions -->
        <section id="known-issues" class="support-section searchable-support-block">
          <div class="support-section-header">
            <span class="support-section-num cyan">9</span>
            <h2>Known Issues &amp; Solutions (Android Mobile)</h2>
          </div>
          <div class="faq-item">
            <h3>Issue: Android device disappears from Windows radar when the phone screen is locked</h3>
            <p><strong>Solution:</strong> By default on Android, Wi-Fi multicast is paused when the app leaves the foreground unless background receiving is enabled. Enable <strong>Background Visibility</strong> in Closr's Settings and set Battery Usage to <strong>Unrestricted</strong> (see Section 7 above, especially on Xiaomi MIUI/HyperOS and Samsung One UI).</p>
          </div>
          <div class="faq-item">
            <h3>Issue: Android displays "App not installed as package conflicts with an existing package"</h3>
            <p><strong>Solution:</strong> This occurs if you previously installed a local debug/development build signed with a different certificate. Uninstall the existing build first, then install the official signed release APK from <a href="/download/android" style="color: var(--cyan);">/download/android</a>.</p>
          </div>
          <div class="faq-item">
            <h3>Issue: Custom Save Folder fails to write after a major Android OS upgrade</h3>
            <p><strong>Solution:</strong> Major Android OS upgrades occasionally reset persisted Storage Access Framework (SAF) URI grants. Open <strong>Settings &rarr; Save Location</strong> in Closr and re-select your preferred destination folder.</p>
          </div>
          <div class="faq-item">
            <h3>Issue: Windows PC is connected to Android Wi-Fi Hotspot, but devices still cannot see each other</h3>
            <p><strong>Solution:</strong> Make sure Windows has not classified your phone's hotspot as a blocked <em>Public</em> network in Windows Defender Firewall. Allow <code>Closr.exe</code> on both <strong>Private</strong> and <strong>Public</strong> networks in Windows Firewall, or use <strong>Connect by IP / QR</strong> inside Closr.</p>
          </div>
        </section>
      </div>
    </div>
  </div>
  `;
}
