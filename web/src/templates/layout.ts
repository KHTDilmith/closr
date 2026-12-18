/**
 * Closr by Tyranox — Master Product-First Layout
 * WCAG AA accessible, Mobile-first, Dark Theme
 */

export interface PageMeta {
  title: string;
  description: string;
  canonicalPath?: string;
}

export function renderLayout(meta: PageMeta, contentHtml: string): string {
  const canonicalUrl = meta.canonicalPath
    ? `https://beside-license-worker.khthisald.workers.dev${meta.canonicalPath}`
    : 'https://beside-license-worker.khthisald.workers.dev';

  return `<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>${meta.title}</title>
  <meta name="description" content="${meta.description}">
  <link rel="canonical" href="${canonicalUrl}">
  
  <!-- Open Graph -->
  <meta property="og:type" content="website">
  <meta property="og:url" content="${canonicalUrl}">
  <meta property="og:title" content="${meta.title}">
  <meta property="og:description" content="${meta.description}">
  <meta property="og:site_name" content="Closr by Tyranox">
  <meta property="og:image" content="https://beside-license-worker.khthisald.workers.dev/assets/beside-hero.png">
  <meta name="twitter:card" content="summary_large_image">
  <meta name="twitter:title" content="${meta.title}">
  <meta name="twitter:description" content="${meta.description}">
  <meta name="twitter:image" content="https://beside-license-worker.khthisald.workers.dev/assets/beside-hero.png">

  <!-- Favicon SVG -->
  <link rel="icon" type="image/svg+xml" href="/assets/logo.svg">
  <link rel="alternate icon" href="/favicon.ico">

  <script>
    (function() {
      var saved = localStorage.getItem('beside_theme');
      if (saved === 'light' || (!saved && window.matchMedia && window.matchMedia('(prefers-color-scheme: light)').matches)) {
        document.documentElement.setAttribute('data-theme', 'light');
      }
    })();
    function toggleTheme() {
      var cur = document.documentElement.getAttribute('data-theme') === 'light' ? 'light' : 'dark';
      var next = cur === 'light' ? 'dark' : 'light';
      document.documentElement.setAttribute('data-theme', next);
      try { localStorage.setItem('beside_theme', next); } catch(e) {}
    }
  </script>

  <style>
    :root {
      --bg: #0C0D10;
      --card: #16181D;
      --card-elevated: #20232B;
      --card-hover: #262A34;
      --border: #272A34;
      --border-focus: #3A4050;
      --header-bg: rgba(12, 13, 16, 0.90);
      --footer-bg: #08090C;
      --code-bg: rgba(0, 0, 0, 0.45);
      --code-text: #E2E8F0;
      --table-header-bg: rgba(255, 255, 255, 0.03);
      --icon-box-bg: #161b22;
      --emerald: #22C55E;
      --emerald-subtle: rgba(34, 197, 94, 0.12);
      --emerald-glow: rgba(34, 197, 94, 0.25);
      --cyan: #00E6D7;
      --cyan-subtle: rgba(0, 230, 215, 0.12);
      --white: #FFFFFF;
      --silver: #A3A8B7;
      --silver-light: #D1D5E0;
      --amber: #F59E0B;
      --shadow-card: 0 20px 50px rgba(0, 0, 0, 0.5);
      --shadow-hero: 0 30px 70px -15px rgba(0, 0, 0, 0.7), 0 0 40px rgba(34, 197, 94, 0.12);
      --font-sans: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, Inter, Helvetica, Arial, sans-serif;
      --font-mono: ui-monospace, "Cascadia Code", "JetBrains Mono", Consolas, monospace;
      --max-w: 1100px;
    }

    [data-theme="light"] {
      --bg: #F8FAFC;
      --card: #FFFFFF;
      --card-elevated: #F1F5F9;
      --card-hover: #E2E8F0;
      --border: #E2E8F0;
      --border-focus: #CBD5E1;
      --header-bg: rgba(255, 255, 255, 0.92);
      --footer-bg: #F1F5F9;
      --code-bg: #F1F5F9;
      --code-text: #0F172A;
      --table-header-bg: #F1F5F9;
      --icon-box-bg: #FFFFFF;
      --emerald: #16A34A;
      --emerald-subtle: rgba(22, 163, 74, 0.08);
      --emerald-glow: rgba(22, 163, 74, 0.20);
      --cyan: #0891B2;
      --cyan-subtle: rgba(8, 145, 178, 0.08);
      --white: #0F172A;
      --silver: #64748B;
      --silver-light: #334155;
      --amber: #D97706;
      --shadow-card: 0 10px 30px -5px rgba(15, 23, 42, 0.06), 0 0 1px rgba(15, 23, 42, 0.1);
      --shadow-hero: 0 25px 60px -15px rgba(15, 23, 42, 0.08), 0 0 30px rgba(22, 163, 74, 0.08);
    }

    /* Light / Dark image switcher */
    [data-theme="light"] .theme-img-dark { display: none !important; }
    [data-theme="light"] .theme-img-light { display: block !important; }

    :root:not([data-theme="light"]) .theme-img-light { display: none !important; }
    :root:not([data-theme="light"]) .theme-img-dark { display: block !important; }

    @media (prefers-color-scheme: light) {
      :root:not([data-theme="dark"]) {
        --bg: #F8FAFC;
        --card: #FFFFFF;
        --card-elevated: #F1F5F9;
        --card-hover: #E2E8F0;
        --border: #E2E8F0;
        --border-focus: #CBD5E1;
        --header-bg: rgba(255, 255, 255, 0.92);
        --footer-bg: #F1F5F9;
        --code-bg: #F1F5F9;
        --code-text: #0F172A;
        --table-header-bg: #F1F5F9;
        --icon-box-bg: #FFFFFF;
        --white: #0F172A;
        --silver: #64748B;
        --silver-light: #334155;
        --shadow-card: 0 10px 30px -5px rgba(15, 23, 42, 0.06), 0 0 1px rgba(15, 23, 42, 0.1);
        --shadow-hero: 0 25px 60px -15px rgba(15, 23, 42, 0.08), 0 0 30px rgba(22, 163, 74, 0.08);
      }
      :root:not([data-theme="dark"]) .theme-img-dark { display: none !important; }
      :root:not([data-theme="dark"]) .theme-img-light { display: block !important; }
    }

    * { box-sizing: border-box; margin: 0; padding: 0; }
    html { scroll-behavior: smooth; }
    section[id], [id] {
      scroll-margin-top: 85px;
    }
    body {
      background-color: var(--bg);
      color: var(--white);
      font-family: var(--font-sans);
      line-height: 1.6;
      display: flex;
      flex-direction: column;
      min-height: 100vh;
      -webkit-font-smoothing: antialiased;
    }

    /* Accessibility Focus Rings (WCAG AA) */
    a:focus-visible, button:focus-visible {
      outline: 2px solid var(--emerald);
      outline-offset: 3px;
    }

    .container {
      width: 100%;
      max-width: var(--max-w);
      margin: 0 auto;
      padding: 0 1.25rem;
    }

    /* Header & Navigation */
    header.site-header {
      position: sticky;
      top: 0;
      z-index: 100;
      background: var(--header-bg);
      backdrop-filter: blur(14px);
      -webkit-backdrop-filter: blur(14px);
      border-bottom: 1px solid var(--border);
    }
    .header-inner {
      display: flex;
      align-items: center;
      justify-content: space-between;
      height: 70px;
      gap: 1rem;
    }
    .brand-link {
      display: flex;
      align-items: center;
      gap: 0.75rem;
      text-decoration: none;
      color: var(--white);
    }
    .product-logo-svg {
      width: 36px;
      height: 36px;
      border-radius: 9px;
      display: block;
    }
    .brand-title-wrap {
      display: flex;
      align-items: baseline;
      gap: 0.5rem;
      flex-wrap: wrap;
    }
    .product-name {
      font-size: 1.35rem;
      font-weight: 800;
      letter-spacing: -0.02em;
      color: var(--white);
    }
    .maker-tag {
      font-size: 0.75rem;
      color: var(--silver);
      font-weight: 500;
      display: inline-flex;
      align-items: center;
      gap: 0.25rem;
    }
    .maker-tag strong {
      color: var(--cyan);
      font-weight: 600;
    }

    nav.site-nav {
      display: flex;
      align-items: center;
      gap: 1.25rem;
    }
    nav.site-nav a {
      color: var(--silver);
      text-decoration: none;
      font-size: 0.9rem;
      font-weight: 500;
      transition: color 0.15s ease;
      white-space: nowrap;
    }
    nav.site-nav a:hover {
      color: var(--white);
    }

    /* Nav Dropdown */
    .nav-dropdown {
      position: relative;
      display: inline-flex;
      align-items: center;
    }
    .nav-dropdown-btn {
      background: none;
      border: none;
      color: var(--silver);
      font-size: 0.9rem;
      font-weight: 500;
      font-family: inherit;
      cursor: pointer;
      display: inline-flex;
      align-items: center;
      gap: 0.35rem;
      padding: 0.25rem 0.4rem;
      border-radius: 6px;
      transition: color 0.15s ease;
      white-space: nowrap;
    }
    .nav-dropdown-btn:hover,
    .nav-dropdown.active .nav-dropdown-btn {
      color: var(--white);
    }
    .nav-dropdown-menu {
      display: none;
      position: absolute;
      top: calc(100% + 12px);
      right: 0;
      background: var(--card);
      border: 1px solid var(--border);
      border-radius: 12px;
      padding: 0.5rem;
      min-width: 200px;
      box-shadow: 0 12px 30px rgba(0, 0, 0, 0.45);
      flex-direction: column;
      gap: 0.2rem;
      z-index: 110;
    }
    .nav-dropdown:hover .nav-dropdown-menu,
    .nav-dropdown.active .nav-dropdown-menu {
      display: flex;
    }
    .nav-dropdown-menu a {
      color: var(--silver-light);
      text-decoration: none;
      font-size: 0.86rem;
      font-weight: 500;
      padding: 0.5rem 0.75rem;
      border-radius: 8px;
      transition: all 0.15s ease;
      white-space: nowrap;
    }
    .nav-dropdown-menu a:hover {
      background: var(--card-elevated);
      color: var(--white);
    }

    .header-actions {
      display: flex;
      align-items: center;
      gap: 0.75rem;
    }

    /* Buttons */
    .btn {
      display: inline-flex;
      align-items: center;
      justify-content: center;
      gap: 0.5rem;
      padding: 0.65rem 1.25rem;
      font-size: 0.9rem;
      font-weight: 600;
      border-radius: 10px;
      text-decoration: none;
      transition: all 0.15s ease;
      cursor: pointer;
      border: none;
      white-space: nowrap;
    }
    .btn:hover { opacity: 0.92; transform: translateY(-1px); }
    .btn-primary {
      background: var(--emerald);
      color: #0C0D10;
      box-shadow: 0 2px 10px var(--emerald-glow);
    }
    .btn-secondary {
      background: var(--card-elevated);
      color: var(--white);
      border: 1px solid var(--border);
    }
    .btn-secondary:hover {
      background: var(--card-hover);
      border-color: var(--border-focus);
    }
    .btn-sm {
      padding: 0.45rem 0.9rem;
      font-size: 0.82rem;
    }

    /* Mobile Toggle */
    .mobile-menu-btn {
      display: none;
      background: none;
      border: 1px solid var(--border);
      border-radius: 8px;
      color: var(--white);
      padding: 0.5rem 0.65rem;
      font-size: 1.1rem;
      cursor: pointer;
    }

    /* Content Area */
    main {
      flex: 1;
      padding: 2.5rem 0 4rem;
    }

    /* Legal Draft Notice */
    .draft-banner {
      background: rgba(245, 158, 11, 0.1);
      border: 1px solid rgba(245, 158, 11, 0.35);
      border-radius: 10px;
      padding: 0.85rem 1.25rem;
      color: #FCD34D;
      font-size: 0.88rem;
      margin-bottom: 2rem;
      display: flex;
      align-items: center;
      gap: 0.65rem;
    }

    /* Legal Article Styling */
    .legal-article {
      max-width: 820px;
      margin: 0 auto;
      background: var(--card);
      border: 1px solid var(--border);
      border-radius: 16px;
      padding: 2.5rem 2rem;
    }
    .legal-article h1 {
      font-size: 2rem;
      letter-spacing: -0.02em;
      margin-bottom: 0.5rem;
    }
    .legal-article .last-updated {
      color: var(--silver);
      font-size: 0.85rem;
      margin-bottom: 2rem;
      border-bottom: 1px solid var(--border);
      padding-bottom: 1rem;
    }
    .legal-article h2 {
      font-size: 1.25rem;
      margin: 1.75rem 0 0.65rem;
      color: var(--white);
    }
    .legal-article p, .legal-article ul {
      color: var(--silver-light);
      font-size: 0.95rem;
      margin-bottom: 1rem;
    }
    .legal-article ul {
      padding-left: 1.5rem;
    }
    .legal-article li {
      margin-bottom: 0.4rem;
    }
    .claims-box {
      background: rgba(0, 230, 215, 0.05);
      border: 1px solid rgba(0, 230, 215, 0.3);
      border-radius: 10px;
      padding: 1.25rem;
      margin: 1.5rem 0;
      font-size: 0.88rem;
    }
    .claims-box strong {
      color: var(--cyan);
      display: block;
      margin-bottom: 0.35rem;
    }

    /* Footer */
    footer.site-footer {
      background: var(--footer-bg);
      border-top: 1px solid var(--border);
      padding: 3.5rem 0 2rem;
      color: var(--silver);
      font-size: 0.88rem;
    }
    .footer-grid {
      display: grid;
      grid-template-columns: 1.6fr 1.1fr 1.1fr 1.1fr;
      gap: 2.5rem;
      margin-bottom: 2.5rem;
    }
    .footer-col h4 {
      color: var(--white);
      font-size: 0.92rem;
      font-weight: 700;
      margin-bottom: 1rem;
      letter-spacing: 0.02em;
    }
    .footer-col ul {
      list-style: none;
    }
    .footer-col li {
      margin-bottom: 0.65rem;
    }
    .footer-col a {
      color: var(--silver);
      text-decoration: none;
      transition: color 0.15s ease;
    }
    .footer-col a:hover {
      color: var(--emerald);
    }
    .footer-brand p {
      margin-top: 0.75rem;
      line-height: 1.5;
      max-width: 290px;
      font-size: 0.85rem;
      color: var(--silver);
    }
    .footer-rss-link {
      display: inline-flex;
      align-items: center;
      gap: 0.45rem;
      color: var(--silver);
      font-size: 0.82rem;
      font-weight: 500;
      text-decoration: none;
      padding: 0.4rem 0.75rem;
      border: 1px solid var(--border);
      border-radius: 8px;
      background: var(--card);
      transition: all 0.15s ease;
      margin-top: 1.1rem;
    }
    .footer-rss-link:hover {
      color: var(--emerald);
      border-color: var(--emerald);
      background: var(--card-elevated);
    }
    .footer-bottom {
      border-top: 1px solid var(--border);
      padding-top: 1.5rem;
      display: flex;
      align-items: center;
      justify-content: space-between;
      flex-wrap: wrap;
      gap: 1rem;
      font-size: 0.82rem;
      color: var(--silver);
    }

    /* Mobile Drawer */
    .mobile-menu {
      display: none;
    }
    .mobile-menu.active {
      display: flex;
      flex-direction: column;
      position: absolute;
      top: 70px;
      left: 0;
      right: 0;
      background: var(--bg);
      border-bottom: 1px solid var(--border);
      padding: 1.5rem 1.5rem 2rem;
      gap: 1.25rem;
      max-height: calc(100vh - 70px);
      overflow-y: auto;
      box-shadow: 0 16px 36px rgba(0, 0, 0, 0.5);
      z-index: 105;
    }
    .mobile-menu-section {
      display: flex;
      flex-direction: column;
      gap: 0.35rem;
    }
    .mobile-section-title {
      font-size: 0.72rem;
      font-weight: 700;
      text-transform: uppercase;
      letter-spacing: 0.08em;
      color: var(--silver);
      margin-bottom: 0.25rem;
    }
    .mobile-links {
      display: flex;
      flex-direction: column;
      gap: 0.2rem;
    }
    .mobile-links a {
      color: var(--silver-light);
      text-decoration: none;
      font-size: 0.98rem;
      font-weight: 500;
      padding: 0.5rem 0.65rem;
      border-radius: 8px;
      transition: all 0.15s ease;
    }
    .mobile-links a:hover, .mobile-links a:active {
      background: var(--card-elevated);
      color: var(--white);
    }
    .mobile-menu-cta {
      margin-top: 0.5rem;
      padding-top: 1rem;
      border-top: 1px solid var(--border);
    }
    .mobile-download-btn {
      width: 100%;
      padding: 0.85rem 1.25rem;
      font-size: 1rem;
      font-weight: 700;
      border-radius: 12px;
      display: inline-flex;
      justify-content: center;
      align-items: center;
      gap: 0.5rem;
      background: var(--emerald);
      color: #0C0D10 !important;
      box-shadow: 0 2px 14px var(--emerald-glow);
      text-decoration: none;
    }
    .mobile-legal-row {
      display: flex;
      align-items: center;
      justify-content: center;
      gap: 0.75rem;
      font-size: 0.78rem;
      color: var(--silver);
      padding-top: 0.25rem;
    }
    .mobile-legal-row a {
      color: var(--silver);
      text-decoration: none;
    }
    .mobile-legal-row a:hover {
      color: var(--white);
    }

    /* Responsive Breakpoints */
    @media (max-width: 900px) {
      nav.site-nav {
        display: none;
      }
      .mobile-menu-btn {
        display: inline-flex;
      }
    }
    @media (max-width: 880px) {
      .footer-grid {
        grid-template-columns: 1fr 1fr;
        gap: 2rem 1.5rem;
      }
      .footer-brand {
        grid-column: 1 / -1;
      }
    }
    @media (max-width: 580px) {
      .header-cta {
        display: none;
      }
      .footer-grid {
        grid-template-columns: 1fr;
      }
      .legal-article {
        padding: 1.75rem 1.25rem;
      }
    }
  </style>
</head>
<body>
  <!-- Header (Product First) -->
  <header class="site-header">
    <div class="container header-inner">
      <a href="/" class="brand-link" aria-label="Closr Homepage">
        <img src="/assets/logo.svg" alt="Closr App Emblem" class="product-logo-svg" width="36" height="36">
        <div class="brand-title-wrap">
          <span class="product-name">Closr</span>
          <span class="maker-tag">by <strong>Tyranox</strong></span>
        </div>
      </a>

      <nav class="site-nav" id="main-nav" aria-label="Product Navigation">
        <a href="/#features">Features</a>
        <a href="/#how-it-works">How It Works</a>
        <a href="/#comparison">Free vs Pro</a>
        <a href="/releases">Releases</a>
        <a href="/support">Support</a>
        <div class="nav-dropdown" id="nav-more-dropdown">
          <button class="nav-dropdown-btn" aria-haspopup="true" aria-expanded="false" onclick="toggleDropdown(event)">
            <span>More</span>
            <svg width="12" height="12" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.5"><polyline points="6 9 12 15 18 9"/></svg>
          </button>
          <div class="nav-dropdown-menu" role="menu">
            <a href="/#os-integrations" role="menuitem">OS Integrations</a>
            <a href="/#showcase" role="menuitem">Showcase</a>
            <a href="/security" role="menuitem">Security Architecture</a>
            <a href="/devices" role="menuitem">Manage Devices</a>
          </div>
        </div>
      </nav>

      <div class="header-actions">
        <button class="btn btn-secondary btn-sm" onclick="toggleTheme()" aria-label="Toggle theme" title="Toggle Light / Dark Theme" style="padding: 0.4rem 0.65rem; border-color: var(--border);">
          <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><circle cx="12" cy="12" r="5"/><line x1="12" y1="1" x2="12" y2="3"/><line x1="12" y1="21" x2="12" y2="23"/><line x1="4.22" y1="4.22" x2="5.64" y2="5.64"/><line x1="18.36" y1="18.36" x2="19.78" y2="19.78"/><line x1="1" y1="12" x2="3" y2="12"/><line x1="21" y1="12" x2="23" y2="12"/><line x1="4.22" y1="19.78" x2="5.64" y2="18.36"/><line x1="18.36" y1="5.64" x2="19.78" y2="4.22"/></svg>
        </button>
        <a href="/#get-beside" class="btn btn-primary btn-sm header-cta">Download Free</a>
        <button class="mobile-menu-btn" aria-label="Toggle navigation menu" aria-expanded="false" onclick="toggleMenu()"><svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><line x1="3" y1="12" x2="21" y2="12"/><line x1="3" y1="6" x2="21" y2="6"/><line x1="3" y1="18" x2="21" y2="18"/></svg></button>
      </div>
    </div>
    <!-- Mobile Drawer -->
    <div id="mobile-menu" class="mobile-menu" role="dialog" aria-modal="true" aria-label="Mobile Navigation Menu">
      <div class="mobile-menu-section">
        <div class="mobile-section-title">Product</div>
        <div class="mobile-links">
          <a href="/#features" onclick="toggleMenu()">Features</a>
          <a href="/#how-it-works" onclick="toggleMenu()">How It Works</a>
          <a href="/#comparison" onclick="toggleMenu()">Free vs Pro</a>
          <a href="/releases" onclick="toggleMenu()">Releases &amp; Changelogs</a>
        </div>
      </div>

      <div class="mobile-menu-section">
        <div class="mobile-section-title">Platform &amp; Details</div>
        <div class="mobile-links">
          <a href="/#os-integrations" onclick="toggleMenu()">OS Integrations</a>
          <a href="/#showcase" onclick="toggleMenu()">Showcase</a>
          <a href="/security" onclick="toggleMenu()">Security Architecture</a>
        </div>
      </div>

      <div class="mobile-menu-section">
        <div class="mobile-section-title">Support &amp; Account</div>
        <div class="mobile-links">
          <a href="/support" onclick="toggleMenu()">Support Center</a>
          <a href="/devices" onclick="toggleMenu()">Manage Devices</a>
        </div>
      </div>

      <div class="mobile-menu-cta">
        <a href="/#get-beside" class="btn btn-primary mobile-download-btn" onclick="toggleMenu()">
          <span>Download Free</span>
          <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.5"><line x1="12" y1="5" x2="12" y2="19"/><polyline points="19 12 12 19 5 12"/></svg>
        </a>
      </div>

      <div class="mobile-legal-row">
        <a href="/privacy" onclick="toggleMenu()">Privacy</a>
        <span>&bull;</span>
        <a href="/terms" onclick="toggleMenu()">Terms</a>
        <span>&bull;</span>
        <a href="/refunds" onclick="toggleMenu()">Refunds</a>
      </div>
    </div>
  </header>

  <!-- Main Body Content -->
  <main>
    ${contentHtml}
  </main>

  <!-- Footer -->
  <footer class="site-footer">
    <div class="container">
      <div class="footer-grid">
        <div class="footer-col footer-brand">
          <div style="display: flex; align-items: center; gap: 0.6rem;">
            <img src="/assets/logo.svg" alt="Closr Logo" width="28" height="28" style="border-radius: 6px;">
            <span style="font-weight: 800; color: var(--white); font-size: 1.05rem;">Closr</span>
            <span style="font-size: 0.75rem; color: var(--silver);">by Tyranox</span>
          </div>
          <p>Local-first, ultra-fast peer sharing between Windows PC and Android. Zero cloud, zero accounts, mutual TLS 1.3 encryption.</p>
          <a href="/releases.atom" class="footer-rss-link">
            <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><path d="M4 11a9 9 0 0 1 9 9"/><path d="M4 4a16 16 0 0 1 16 16"/><circle cx="5" cy="19" r="1"/></svg>
            <span>Release feed (RSS/Atom)</span>
          </a>
        </div>

        <div class="footer-col">
          <h4>Downloads &amp; Mirrors</h4>
          <ul>
            <li><a href="/download/windows">Windows Installer (.exe)</a></li>
            <li><a href="/download/windows-portable">Windows Portable (.zip)</a></li>
            <li><a href="/download/android">Android Signed APK</a></li>
            <li><a href="/releases">Version History &amp; Changelogs</a></li>
            <li><a href="/download/sourceforge">SourceForge Mirrors</a></li>
          </ul>
        </div>

        <div class="footer-col">
          <h4>Support &amp; Community</h4>
          <ul>
            <li><a href="/support">Support Center (All Platforms)</a></li>
            <li><a href="/support/desktop">Desktop Support (Windows)</a></li>
            <li><a href="/support/mobile">Mobile Support (Android)</a></li>
            <li><a href="https://github.com/thisma-labs/beside-windows-support/discussions" target="_blank" rel="noopener noreferrer">Community Discussions</a></li>
            <li><a href="https://github.com/thisma-labs/beside-windows-support/issues" target="_blank" rel="noopener noreferrer">Report an Issue</a></li>
          </ul>
        </div>

        <div class="footer-col">
          <h4>Trust &amp; Legal</h4>
          <ul>
            <li><a href="/security">Security Architecture</a></li>
            <li><a href="/devices">Manage Devices</a></li>
            <li><a href="/privacy">Privacy Policy</a></li>
            <li><a href="/terms">Terms of Service</a></li>
            <li><a href="/refunds">Refund Policy</a></li>
          </ul>
        </div>
      </div>

      <div class="footer-bottom">
        <div>&copy; 2026 Tyranox. All rights reserved. Closr&trade; is an independent software release.</div>
        <div style="color: var(--silver); font-size: 0.8rem;">
          Local-first &bull; Zero Telemetry &bull; No Cookies
        </div>
      </div>
    </div>
  </footer>

  <script>
    function toggleDropdown(e) {
      if (e) { e.preventDefault(); e.stopPropagation(); }
      var dd = document.getElementById('nav-more-dropdown');
      if (dd) {
        var isOpen = dd.classList.toggle('active');
        var btn = dd.querySelector('.nav-dropdown-btn');
        if (btn) btn.setAttribute('aria-expanded', isOpen ? 'true' : 'false');
      }
    }
    function toggleMenu() {
      const menu = document.getElementById('mobile-menu');
      const btn = document.querySelector('.mobile-menu-btn');
      if (!menu) return;
      const isOpen = menu.classList.toggle('active');
      if (btn) btn.setAttribute('aria-expanded', isOpen ? 'true' : 'false');
    }
    document.addEventListener('click', function(e) {
      var dd = document.getElementById('nav-more-dropdown');
      if (dd && !dd.contains(e.target)) {
        dd.classList.remove('active');
        var btn = dd.querySelector('.nav-dropdown-btn');
        if (btn) btn.setAttribute('aria-expanded', 'false');
      }
      var menu = document.getElementById('mobile-menu');
      var menuBtn = document.querySelector('.mobile-menu-btn');
      if (menu && menu.classList.contains('active')) {
        if (!menu.contains(e.target) && (!menuBtn || !menuBtn.contains(e.target))) {
          menu.classList.remove('active');
          if (menuBtn) menuBtn.setAttribute('aria-expanded', 'false');
        }
      }
    });
    document.addEventListener('keydown', function(e) {
      if (e.key === 'Escape') {
        var dd = document.getElementById('nav-more-dropdown');
        if (dd) {
          dd.classList.remove('active');
          var btn = dd.querySelector('.nav-dropdown-btn');
          if (btn) btn.setAttribute('aria-expanded', 'false');
        }
        var menu = document.getElementById('mobile-menu');
        if (menu && menu.classList.contains('active')) {
          menu.classList.remove('active');
          var menuBtn = document.querySelector('.mobile-menu-btn');
          if (menuBtn) menuBtn.setAttribute('aria-expanded', 'false');
        }
      }
    });

    // Handle smooth in-page navigation for hash links on the homepage
    document.addEventListener('click', function(e) {
      var a = e.target.closest('a');
      if (!a) return;
      var href = a.getAttribute('href');
      if (href && (href.startsWith('/#') || href.startsWith('#'))) {
        var hash = href.startsWith('/#') ? href.substring(2) : href.substring(1);
        if (window.location.pathname === '/' || window.location.pathname === '') {
          var target = document.getElementById(hash);
          if (target) {
            e.preventDefault();
            target.scrollIntoView({ behavior: 'smooth' });
            if (window.history && window.history.pushState) {
              window.history.pushState(null, '', '#' + hash);
            } else {
              window.location.hash = hash;
            }
          }
        }
      }
    });

    // Auto-scroll to hash target cleanly on initial load if URL contains hash
    window.addEventListener('DOMContentLoaded', function() {
      if (window.location.hash) {
        var target = document.getElementById(window.location.hash.substring(1));
        if (target) {
          setTimeout(function() {
            target.scrollIntoView({ behavior: 'smooth' });
          }, 80);
        }
      }
    });
  </script>
</body>
</html>`;
}
