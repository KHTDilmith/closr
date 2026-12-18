/**
 * Closr — Flagship Product Showcase & Homepage Template
 * Dynamic values injected from GitHub Releases API / NormalizedRelease
 * Features 3D device presentations, dual-platform Windows & Android showcases,
 * authentic UI mockups, verified checksums, and interactive feature tours.
 */

import { NormalizedRelease } from '../services/github-releases';
import { CONFIG } from '../config';

export function renderHomePage(release: NormalizedRelease, recentReleases: NormalizedRelease[] = []): string {
  const version = release.version;
  const proPrice = CONFIG.pricing.proPriceUsd;
  const proDevices = CONFIG.pricing.proMaxDevices;

  // Extract assets
  const winSetup = release.assets.find(a => a.platform === 'windows-setup') ?? {
    name: `Closr-Setup-v${version}-x64.exe`,
    sizeHuman: '12.12 MB',
    sha256: 'Checksum not published',
    downloadPath: `/download/windows/${version}`,
  };

  const winZip = release.assets.find(a => a.platform === 'windows-portable') ?? {
    name: `Closr-v${version}-Windows-x64.zip`,
    sizeHuman: '14.02 MB',
    sha256: 'Checksum not published',
    downloadPath: `/download/windows-portable/${version}`,
  };

  const androidApk = release.assets.find(a => a.platform === 'android-apk') ?? {
    name: `Closr-v${version}-Android-arm64.apk`,
    sizeHuman: '33.11 MB',
    sha256: 'Checksum not published',
    downloadPath: `/download/android/${version}`,
  };

  const pubDate = new Date(release.publishedAt);
  const releaseDateStr = pubDate.toLocaleDateString('en-US', {
    year: 'numeric',
    month: 'short',
    day: 'numeric',
  });

  // Recent releases teaser (up to 3 non-latest)
  const previousReleases = recentReleases.filter(r => r.version !== version).slice(0, 3);
  const previousReleasesHtml = previousReleases.length > 0 ? `
    <div style="margin-top: 2rem; padding-top: 1.5rem; border-top: 1px solid var(--border);">
      <div style="font-size: 0.88rem; font-weight: 700; color: var(--silver); margin-bottom: 0.75rem; text-transform: uppercase; letter-spacing: 0.04em;">
        Recent Version Archives
      </div>
      <div style="display: flex; gap: 0.75rem; flex-wrap: wrap;">
        ${previousReleases.map(pr => `
          <a href="/releases#${pr.tag}" style="background: var(--card-elevated); border: 1px solid var(--border); border-radius: 8px; padding: 0.45rem 0.85rem; font-size: 0.82rem; color: var(--silver-light); text-decoration: none; display: inline-flex; align-items: center; gap: 0.4rem;">
            <span style="font-weight: 700; color: var(--white);">v${pr.version}</span>
            <span style="color: var(--silver); font-size: 0.75rem;">(${new Date(pr.publishedAt).toLocaleDateString('en-US', { month: 'short', year: 'numeric' })})</span>
          </a>
        `).join('')}
        <a href="/releases" style="padding: 0.45rem 0.85rem; font-size: 0.82rem; color: var(--emerald); text-decoration: underline; display: inline-flex; align-items: center;">
          View all versions &rarr;
        </a>
      </div>
    </div>
  ` : '';

  return `
  <div class="container">
    <!-- Hero Section -->
    <section class="hero-section" style="text-align: center; padding: 2.5rem 0 3.5rem;">
      <div style="display: inline-flex; align-items: center; gap: 0.5rem; background: var(--emerald-subtle); border: 1px solid rgba(34, 197, 94, 0.35); color: var(--emerald); font-size: 0.8rem; font-weight: 700; letter-spacing: 0.06em; padding: 0.4rem 1.1rem; border-radius: 9999px; margin-bottom: 1.5rem; text-transform: uppercase;">
        <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round"><path d="M12 22s8-4 8-10V5l-8-3-8 3v7c0 6 8 10 8 10z"/></svg>
        Mutual TLS 1.3 &bull; Zero Cloud &bull; Bounded 64 KB RAM &bull; No Accounts
      </div>

      <h1 style="font-size: clamp(2.4rem, 6vw, 4.2rem); font-weight: 800; letter-spacing: -0.035em; line-height: 1.12; margin-bottom: 1.25rem; color: var(--white);">
        Send it. It's there.<br>
        <span style="background: linear-gradient(135deg, #22C55E 0%, #00E6D7 100%); -webkit-background-clip: text; -webkit-text-fill-color: transparent;">Direct local sharing at wire speed.</span>
      </h1>

      <p style="font-size: clamp(1.05rem, 2vw, 1.25rem); color: var(--silver-light); max-width: 720px; margin: 0 auto 2.25rem; line-height: 1.6;">
        Ultra-fast file, folder, and clipboard sharing between your Windows PC and Android devices over local Wi-Fi. Native Rust core with SPKI certificate pinning, bounded memory, and zero telemetry.
      </p>

      <div style="display: flex; gap: 1rem; justify-content: center; flex-wrap: wrap; margin-bottom: 3.5rem;">
        <a href="#get-beside" class="btn btn-primary" style="font-size: 1.02rem; padding: 0.85rem 1.8rem;">
          <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><path d="M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4"/><polyline points="7 10 12 15 17 10"/><line x1="12" y1="15" x2="12" y2="3"/></svg>
          Download Free (v${version})
        </a>
        <a href="#showcase" class="btn btn-secondary" style="font-size: 1.02rem; padding: 0.85rem 1.8rem;">
          <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="10"/><polygon points="10 8 16 12 10 16 10 8"/></svg>
          Explore Live UI Showcase
        </a>
        <a href="#comparison" class="btn btn-secondary" style="font-size: 1.02rem; padding: 0.85rem 1.8rem; border-color: rgba(34, 197, 94, 0.4);">
          Closr Pro (${proPrice}) &rarr;
        </a>
      </div>

      <!-- 3D Duo Device Presentation Stage (Theme-Aware Picture) -->
      <div style="position: relative; max-width: 1080px; margin: 0 auto;">
        <div style="position: absolute; top: 15%; left: 10%; width: 80%; height: 70%; background: radial-gradient(circle, rgba(34, 197, 94, 0.16) 0%, rgba(0, 230, 215, 0.08) 45%, transparent 70%); filter: blur(50px); pointer-events: none; z-index: 0;"></div>

        <div style="position: relative; z-index: 1; background: var(--card); border: 1px solid var(--border); border-radius: 22px; padding: 1.25rem; box-shadow: var(--shadow-hero);">
          <img
            src="/assets/beside-hero.png"
            class="hero-mockup-img theme-img-dark"
            alt="Closr running synchronously on Windows Laptop and Android Smartphone mockups"
            style="width: 100%; height: auto; border-radius: 14px;"
            fetchpriority="high"
            width="1040"
            height="585"
          />
          <img
            src="/assets/beside-duo-hero-light.png"
            class="hero-mockup-img theme-img-light"
            alt="Closr running synchronously on Windows Laptop and Android Smartphone mockups (Light Theme)"
            style="width: 100%; height: auto; border-radius: 14px;"
            fetchpriority="high"
            width="1040"
            height="585"
          />

          <!-- Floating Stat Overlay Chips -->
          <div style="display: grid; grid-template-columns: repeat(auto-fit, minmax(220px, 1fr)); gap: 1rem; margin-top: 1.25rem; padding-top: 1.25rem; border-top: 1px solid var(--border);">
            <div style="display: flex; align-items: center; gap: 0.75rem; text-align: left; padding: 0.65rem 0.85rem; background: var(--card-elevated); border: 1px solid var(--border); border-radius: 12px;">
              <div style="width: 36px; height: 36px; border-radius: 8px; background: var(--emerald-subtle); display: flex; align-items: center; justify-content: center; color: var(--emerald); flex-shrink: 0;">
                <svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><polygon points="13 2 3 14 12 14 11 22 21 10 12 10 13 2"/></svg>
              </div>
              <div>
                <div style="font-weight: 700; font-size: 0.95rem; color: var(--white);">Wire-Speed LAN</div>
                <div style="font-size: 0.78rem; color: var(--silver);">Direct TCP &bull; Up to 110 MB/s (Wi-Fi 6 / GbE)</div>
              </div>
            </div>

            <div style="display: flex; align-items: center; gap: 0.75rem; text-align: left; padding: 0.65rem 0.85rem; background: var(--card-elevated); border: 1px solid var(--border); border-radius: 12px;">
              <div style="width: 36px; height: 36px; border-radius: 8px; background: var(--cyan-subtle); display: flex; align-items: center; justify-content: center; color: var(--cyan); flex-shrink: 0;">
                <svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><rect x="3" y="11" width="18" height="11" rx="2" ry="2"/><path d="M7 11V7a5 5 0 0 1 10 0v4"/></svg>
              </div>
              <div>
                <div style="font-weight: 700; font-size: 0.95rem; color: var(--white);">Mutual TLS 1.3</div>
                <div style="font-size: 0.78rem; color: var(--silver);">SPKI Fingerprint Pinning</div>
              </div>
            </div>

            <div style="display: flex; align-items: center; gap: 0.75rem; text-align: left; padding: 0.65rem 0.85rem; background: var(--card-elevated); border: 1px solid var(--border); border-radius: 12px;">
              <div style="width: 36px; height: 36px; border-radius: 8px; background: rgba(245, 158, 11, 0.12); display: flex; align-items: center; justify-content: center; color: var(--amber); flex-shrink: 0;">
                <svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><circle cx="7.5" cy="15.5" r="4.5"/><path d="M21 2l-9.6 9.6M15.5 7.5l3 3M18.5 4.5l3 3"/></svg>
              </div>
              <div>
                <div style="font-weight: 700; font-size: 0.95rem; color: var(--white);">8-Digit SAS Verification</div>
                <div style="font-size: 0.78rem; color: var(--silver);">Anti-MITM Numeric Codes</div>
              </div>
            </div>

            <div style="display: flex; align-items: center; gap: 0.75rem; text-align: left; padding: 0.65rem 0.85rem; background: var(--card-elevated); border: 1px solid var(--border); border-radius: 12px;">
              <div style="width: 36px; height: 36px; border-radius: 8px; background: var(--emerald-subtle); display: flex; align-items: center; justify-content: center; color: var(--emerald); flex-shrink: 0;">
                <svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><path d="M22 12h-4l-3 9L9 3l-3 9H2"/></svg>
              </div>
              <div>
                <div style="font-weight: 700; font-size: 0.95rem; color: var(--white);">64 KB RAM Bound</div>
                <div style="font-size: 0.78rem; color: var(--silver);">Zero Swapping &bull; Rust Core</div>
              </div>
            </div>
          </div>
        </div>
      </div>
    </section>

    <!-- How It Works (4 Simple Steps) -->
    <section id="how-it-works" style="padding: 3rem 0 4rem; border-top: 1px solid var(--border);">
      <div style="text-align: center; margin-bottom: 2.75rem;">
        <div style="color: var(--emerald); font-weight: 700; font-size: 0.85rem; letter-spacing: 0.06em; margin-bottom: 0.4rem; text-transform: uppercase;">
          Simple Peer Workflow
        </div>
        <h2 style="font-size: clamp(2rem, 4vw, 2.8rem); font-weight: 800; letter-spacing: -0.03em; color: var(--white);">
          How Closr Works
        </h2>
        <p style="color: var(--silver); font-size: 1.05rem; max-width: 660px; margin: 0.5rem auto 0; line-height: 1.5;">
          Zero cloud servers, zero account sign-ups. Share files, folders, and notes directly between your devices in four effortless steps.
        </p>
      </div>

      <div style="display: grid; grid-template-columns: repeat(auto-fit, minmax(230px, 1fr)); gap: 1.5rem;">
        <div style="background: var(--card); border: 1px solid var(--border); border-radius: 16px; padding: 1.75rem; text-align: center; display: flex; flex-direction: column; align-items: center; box-shadow: var(--shadow-card);">
          <div style="width: 44px; height: 44px; background: var(--emerald-subtle); border: 1px solid rgba(34, 197, 94, 0.3); border-radius: 50%; display: flex; align-items: center; justify-content: center; font-weight: 800; font-size: 1.1rem; color: var(--emerald); margin-bottom: 1.25rem;">1</div>
          <h3 style="font-size: 1.15rem; font-weight: 700; color: var(--white); margin-bottom: 0.5rem;">Connect to Same Wi-Fi</h3>
          <p style="color: var(--silver); font-size: 0.88rem; line-height: 1.5;">
            Launch Closr on your Windows PC and Android phone on the same Wi-Fi network or mobile hotspot. Devices appear automatically on radar via zero-config mDNS.
          </p>
        </div>

        <div style="background: var(--card); border: 1px solid var(--border); border-radius: 16px; padding: 1.75rem; text-align: center; display: flex; flex-direction: column; align-items: center; box-shadow: var(--shadow-card);">
          <div style="width: 44px; height: 44px; background: var(--cyan-subtle); border: 1px solid rgba(0, 230, 215, 0.3); border-radius: 50%; display: flex; align-items: center; justify-content: center; font-weight: 800; font-size: 1.1rem; color: var(--cyan); margin-bottom: 1.25rem;">2</div>
          <h3 style="font-size: 1.15rem; font-weight: 700; color: var(--white); margin-bottom: 0.5rem;">Select &amp; Send</h3>
          <p style="color: var(--silver); font-size: 0.88rem; line-height: 1.5;">
            Drag and drop files onto the peer node, right-click in Windows Explorer ("Send with Closr"), or share from Android photos and files via the system share sheet.
          </p>
        </div>

        <div style="background: var(--card); border: 1px solid var(--border); border-radius: 16px; padding: 1.75rem; text-align: center; display: flex; flex-direction: column; align-items: center; box-shadow: var(--shadow-card);">
          <div style="width: 44px; height: 44px; background: rgba(245, 158, 11, 0.12); border: 1px solid rgba(245, 158, 11, 0.3); border-radius: 50%; display: flex; align-items: center; justify-content: center; font-weight: 800; font-size: 1.1rem; color: var(--amber); margin-bottom: 1.25rem;">3</div>
          <h3 style="font-size: 1.15rem; font-weight: 700; color: var(--white); margin-bottom: 0.5rem;">Verify SAS Security</h3>
          <p style="color: var(--silver); font-size: 0.88rem; line-height: 1.5;">
            First-time pairing displays an 8-digit Short Authentication String (SAS) numeric code to verify cryptographic authenticity without MITM eavesdropping.
          </p>
        </div>

        <div style="background: var(--card); border: 1px solid var(--border); border-radius: 16px; padding: 1.75rem; text-align: center; display: flex; flex-direction: column; align-items: center; box-shadow: var(--shadow-card);">
          <div style="width: 44px; height: 44px; background: var(--emerald-subtle); border: 1px solid rgba(34, 197, 94, 0.3); border-radius: 50%; display: flex; align-items: center; justify-content: center; font-weight: 800; font-size: 1.1rem; color: var(--emerald); margin-bottom: 1.25rem;">4</div>
          <h3 style="font-size: 1.15rem; font-weight: 700; color: var(--white); margin-bottom: 0.5rem;">Wire-Speed Direct Transfer</h3>
          <p style="color: var(--silver); font-size: 0.88rem; line-height: 1.5;">
            Data streams directly over encrypted mutual TLS 1.3 at full Wi-Fi capacity with bounded 64 KB RAM buffers. Received media is automatically indexed into your gallery.
          </p>
        </div>
      </div>
    </section>

    <!-- Interactive Feature Showcase Stage -->
    <section id="features" style="position: relative; padding: 3rem 0 4rem; border-top: 1px solid var(--border);">
      <span id="showcase" style="position: absolute; top: 0;"></span>
      <div style="text-align: center; margin-bottom: 2.75rem;">
        <div style="color: var(--cyan); font-weight: 700; font-size: 0.85rem; letter-spacing: 0.06em; margin-bottom: 0.4rem; text-transform: uppercase;">
          Interactive Experience
        </div>
        <h2 style="font-size: clamp(2rem, 4vw, 2.8rem); font-weight: 800; letter-spacing: -0.03em; color: var(--white);">
          Real Interfaces. Real Devices.
        </h2>
        <p style="color: var(--silver); font-size: 1rem; max-width: 650px; margin: 0.5rem auto 0; line-height: 1.6;">
          Explore how Closr operates seamlessly across Windows PC and Android smartphones with authentic UI workflows captured directly from the live applications.
        </p>

        <!-- Showcase Tab Selectors -->
        <div style="display: flex; justify-content: center; gap: 0.5rem; flex-wrap: wrap; margin-top: 1.75rem;">
          <button id="tab-btn-radar" class="btn btn-sm btn-primary" onclick="switchShowcaseTab('radar')">Concentric Peer Radar</button>
          <button id="tab-btn-transfer" class="btn btn-sm btn-secondary" onclick="switchShowcaseTab('transfer')">Wire-Speed Streaming</button>
          <button id="tab-btn-chat" class="btn btn-sm btn-secondary" onclick="switchShowcaseTab('chat')">Direct LAN Messaging</button>
          <button id="tab-btn-pairing" class="btn btn-sm btn-secondary" onclick="switchShowcaseTab('pairing')">8-Digit SAS Verification</button>
          <button id="tab-btn-trust" class="btn btn-sm btn-secondary" onclick="switchShowcaseTab('trust')">Hardware TrustStore</button>
        </div>
      </div>

      <!-- Tab 1: Concentric Peer Radar -->
      <div id="showcase-tab-radar" class="showcase-panel" style="display: block;">
        <div style="background: var(--card); border: 1px solid var(--border); border-radius: 20px; padding: 2rem; box-shadow: var(--shadow-card);">
          <div style="margin-bottom: 1.5rem;">
            <span style="color: var(--emerald); font-weight: 700; font-size: 0.8rem; text-transform: uppercase; letter-spacing: 0.05em;">Zero-Config mDNS Discovery</span>
            <h3 style="font-size: 1.5rem; font-weight: 800; color: var(--white); margin: 0.25rem 0 0.5rem;">Concentric Peer Radar with Instant Drag-and-Drop</h3>
            <p style="color: var(--silver); font-size: 0.95rem; line-height: 1.5;">
              Closr continuously sweeps your local Wi-Fi subnet using zero-configuration mDNS/DNS-SD. Online devices appear as orbiting nodes on your concentric radar with device icons, operating system tags, and verified cryptographic trust indicators.
            </p>
          </div>
          <div style="border-radius: 14px; overflow: hidden; border: 1px solid var(--border);">
            <img src="/assets/laptop-hero.png" class="theme-img-dark" alt="Closr Windows Concentric Radar Interface" style="width: 100%; height: auto;" loading="lazy">
            <img src="/assets/laptop-hero-light.png" class="theme-img-light" alt="Closr Windows Concentric Radar Interface (Light Theme)" style="width: 100%; height: auto;" loading="lazy">
          </div>
        </div>
      </div>

      <!-- Tab 2: Wire-Speed Streaming -->
      <div id="showcase-tab-transfer" class="showcase-panel" style="display: none;">
        <div style="background: var(--card); border: 1px solid var(--border); border-radius: 20px; padding: 2rem; box-shadow: var(--shadow-card);">
          <div style="margin-bottom: 1.5rem;">
            <span style="color: var(--cyan); font-weight: 700; font-size: 0.8rem; text-transform: uppercase; letter-spacing: 0.05em;">Throughput &amp; Memory Safety</span>
            <h3 style="font-size: 1.5rem; font-weight: 800; color: var(--white); margin: 0.25rem 0 0.5rem;">Direct TCP Streaming at Full Gigabit Wi-Fi Capacity</h3>
            <p style="color: var(--silver); font-size: 0.95rem; line-height: 1.5;">
              Built on a native Rust networking core, Closr streams directly over peer-to-peer TCP sockets with 64 KB bounded RAM buffers. Experience wire-speed transfers reaching up to 110 MB/s on modern Wi-Fi 6 networks without memory exhaustion or intermediate cloud relays.
            </p>
          </div>
          <div style="border-radius: 14px; overflow: hidden; border: 1px solid var(--border);">
            <img src="/assets/beside-transfer-duo.png" class="theme-img-dark" alt="Closr High-Speed Transfer Interface" style="width: 100%; height: auto;" loading="lazy">
            <img src="/assets/beside-transfer-duo-light.png" class="theme-img-light" alt="Closr High-Speed Transfer Interface (Light Theme)" style="width: 100%; height: auto;" loading="lazy">
          </div>
        </div>
      </div>

      <!-- Tab 3: Direct LAN Messaging -->
      <div id="showcase-tab-chat" class="showcase-panel" style="display: none;">
        <div style="background: var(--card); border: 1px solid var(--border); border-radius: 20px; padding: 2rem; box-shadow: var(--shadow-card);">
          <div style="margin-bottom: 1.5rem;">
            <span style="color: var(--emerald); font-weight: 700; font-size: 0.8rem; text-transform: uppercase; letter-spacing: 0.05em;">Ephemeral Peer Chat</span>
            <h3 style="font-size: 1.5rem; font-weight: 800; color: var(--white); margin: 0.25rem 0 0.5rem;">Instant Text &amp; Clipboard Notes Without Cloud Messengers</h3>
            <p style="color: var(--silver); font-size: 0.95rem; line-height: 1.5;">
              Quickly share URLs, two-factor authentication codes, code snippets, or quick notes between your PC and phone. All messages travel strictly inside your local subnet with mutual TLS encryption and never touch third-party servers.
            </p>
          </div>
          <div style="border-radius: 14px; overflow: hidden; border: 1px solid var(--border);">
            <img src="/assets/beside-chat-duo.png" class="theme-img-dark" alt="Closr Peer Chat Interface" style="width: 100%; height: auto;" loading="lazy">
            <img src="/assets/beside-chat-duo-light.png" class="theme-img-light" alt="Closr Peer Chat Interface (Light Theme)" style="width: 100%; height: auto;" loading="lazy">
          </div>
        </div>
      </div>

      <!-- Tab 4: 8-Digit SAS Verification -->
      <div id="showcase-tab-pairing" class="showcase-panel" style="display: none;">
        <div style="background: var(--card); border: 1px solid var(--border); border-radius: 20px; padding: 2rem; box-shadow: var(--shadow-card);">
          <div style="margin-bottom: 1.5rem;">
            <span style="color: var(--amber); font-weight: 700; font-size: 0.8rem; text-transform: uppercase; letter-spacing: 0.05em;">Cryptographic Identity</span>
            <h3 style="font-size: 1.5rem; font-weight: 800; color: var(--white); margin: 0.25rem 0 0.5rem;">Short Authentication String (SAS) Verification</h3>
            <p style="color: var(--silver); font-size: 0.95rem; line-height: 1.5;">
              Protect your file transfers against man-in-the-middle attacks on public Wi-Fi. Pairing generates a cryptographically derived 8-digit numeric verification code computed from both devices' SPKI public keys.
            </p>
          </div>
          <div style="border-radius: 14px; overflow: hidden; border: 1px solid var(--border);">
            <img src="/assets/beside-security-duo.png" class="theme-img-dark" alt="Closr SAS Pairing Verification" style="width: 100%; height: auto;" loading="lazy">
            <img src="/assets/beside-security-duo-light.png" class="theme-img-light" alt="Closr SAS Pairing Verification (Light Theme)" style="width: 100%; height: auto;" loading="lazy">
          </div>
        </div>
      </div>

      <!-- Tab 5: Hardware TrustStore -->
      <div id="showcase-tab-trust" class="showcase-panel" style="display: none;">
        <div style="background: var(--card); border: 1px solid var(--border); border-radius: 20px; padding: 2rem; box-shadow: var(--shadow-card);">
          <div style="margin-bottom: 1.5rem;">
            <span style="color: var(--emerald); font-weight: 700; font-size: 0.8rem; text-transform: uppercase; letter-spacing: 0.05em;">Zero-Trust Architecture</span>
            <h3 style="font-size: 1.5rem; font-weight: 800; color: var(--white); margin: 0.25rem 0 0.5rem;">Local TrustStore with Hardware-Backed Storage</h3>
            <p style="color: var(--silver); font-size: 0.95rem; line-height: 1.5;">
              Paired peers are saved securely in your device's local TrustStore (encrypted with Windows DPAPI on PC and Android Keystore on mobile). Enable zero-click auto-accept for trusted devices while unknown devices always require manual approval.
            </p>
          </div>
          <div style="border-radius: 14px; overflow: hidden; border: 1px solid var(--border);">
            <img src="/assets/beside-trust-duo.png" class="theme-img-dark" alt="Closr Hardware TrustStore Interface" style="width: 100%; height: auto;" loading="lazy">
            <img src="/assets/beside-trust-duo-light.png" class="theme-img-light" alt="Closr Hardware TrustStore Interface (Light Theme)" style="width: 100%; height: auto;" loading="lazy">
          </div>
        </div>
      </div>
    </section>

    <!-- Native OS Integrations (Windows & Android Side-by-Side) -->
    <section id="os-integrations" style="padding: 3rem 0 4rem; border-top: 1px solid var(--border);">
      <div style="text-align: center; margin-bottom: 2.75rem;">
        <div style="color: var(--cyan); font-weight: 700; font-size: 0.85rem; letter-spacing: 0.06em; margin-bottom: 0.4rem; text-transform: uppercase;">
          Deep OS Synergy
        </div>
        <h2 style="font-size: clamp(2rem, 4vw, 2.8rem); font-weight: 800; letter-spacing: -0.03em; color: var(--white);">
          Built as a Native Extension of Your System
        </h2>
        <p style="color: var(--silver); font-size: 1.05rem; max-width: 660px; margin: 0.5rem auto 0; line-height: 1.5;">
          No generic cross-platform wrappers. Closr hooks into the deepest native APIs of both Windows and Android to fit your workflow naturally.
        </p>
      </div>

      <div style="display: grid; grid-template-columns: repeat(auto-fit, minmax(320px, 1fr)); gap: 1.5rem;">
        <!-- Windows Integrations Card -->
        <div style="background: var(--card); border: 1px solid var(--border); border-radius: 18px; padding: 2rem; display: flex; flex-direction: column;">
          <div style="display: flex; align-items: center; gap: 0.75rem; margin-bottom: 1.5rem; padding-bottom: 1.25rem; border-bottom: 1px solid var(--border);">
            <div style="width: 44px; height: 44px; border-radius: 10px; background: rgba(0, 164, 239, 0.12); display: flex; align-items: center; justify-content: center; flex-shrink: 0;">
              <svg width="24" height="24" viewBox="0 0 24 24" fill="#00A4EF"><path d="M0 0h11.377v11.372H0zm12.623 0H24v11.372H12.623zM0 12.628h11.377V24H0zm12.623 0H24V24H12.623z"/></svg>
            </div>
            <div>
              <h3 style="font-size: 1.35rem; font-weight: 800; color: var(--white);">Windows Desktop Integration</h3>
              <span style="font-size: 0.8rem; color: var(--silver);">Windows 10 / 11 (64-bit x64)</span>
            </div>
          </div>

          <div style="display: flex; flex-direction: column; gap: 1.25rem; flex: 1;">
            <div>
              <h4 style="font-size: 1.02rem; font-weight: 700; color: var(--white); margin-bottom: 0.35rem; display: flex; align-items: center; gap: 0.5rem;">
                <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="var(--emerald)" stroke-width="2.2"><rect x="2" y="3" width="20" height="14" rx="2"/><line x1="8" y1="21" x2="16" y2="21"/><line x1="12" y1="17" x2="12" y2="21"/></svg>
                System Tray &amp; Background Minimization
              </h4>
              <p style="font-size: 0.88rem; color: var(--silver); line-height: 1.5;">
                Runs quietly in the notification tray. Quick context menu to pause receiving, toggle auto-accept, or send files. Optional first-run consent to start minimized with Windows.
              </p>
            </div>

            <div>
              <h4 style="font-size: 1.02rem; font-weight: 700; color: var(--white); margin-bottom: 0.35rem; display: flex; align-items: center; gap: 0.5rem;">
                <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="var(--emerald)" stroke-width="2.2"><path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z"/><polyline points="14 2 14 8 20 8"/></svg>
                Explorer Context Menu &amp; SendTo
              </h4>
              <p style="font-size: 0.88rem; color: var(--silver); line-height: 1.5;">
                Right-click any file or directory in Windows File Explorer and select <em>"Send with Closr"</em>. Dispatches immediately if one peer is online or presents a rapid target picker.
              </p>
            </div>

            <div>
              <h4 style="font-size: 1.02rem; font-weight: 700; color: var(--white); margin-bottom: 0.35rem; display: flex; align-items: center; gap: 0.5rem;">
                <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="var(--emerald)" stroke-width="2.2"><path d="M18 8A6 6 0 0 0 6 8c0 7-3 9-3 9h18s-3-2-3-9"/><path d="M13.73 21a2 2 0 0 1-3.46 0"/></svg>
                Interactive WinRT Toast Notifications
              </h4>
              <p style="font-size: 0.88rem; color: var(--silver); line-height: 1.5;">
                Native Windows toasts with actionable buttons: "Accept", "Decline", "Copy text", and "Open folder". Includes a 60-second pending queue for missed requests.
              </p>
            </div>
          </div>
        </div>

        <!-- Android Integrations Card -->
        <div style="background: var(--card); border: 1px solid var(--border); border-radius: 18px; padding: 2rem; display: flex; flex-direction: column;">
          <div style="display: flex; align-items: center; gap: 0.75rem; margin-bottom: 1.5rem; padding-bottom: 1.25rem; border-bottom: 1px solid var(--border);">
            <div style="width: 44px; height: 44px; border-radius: 10px; background: rgba(61, 220, 132, 0.12); display: flex; align-items: center; justify-content: center; flex-shrink: 0;">
              <svg width="24" height="24" viewBox="0 0 24 24" fill="#3DDC84"><path d="M17.523 15.3414c-.5511 0-.9993-.4486-.9993-.9997s.4482-.9993.9993-.9993c.551 0 .9993.4482.9993.9993.0001.5511-.4483.9997-.9993.9997m-11.046 0c-.5511 0-.9993-.4486-.9993-.9997s.4482-.9993.9993-.9993c.5511 0 .9993.4482.9993.9993 0 .5511-.4482.9997-.9993.9997m11.4045-6.02l1.9973-3.4592a.416.416 0 00-.1521-.5676.416.416 0 00-.5676.1521l-2.0223 3.503C15.5902 7.7853 13.8532 7.218 12 7.218s-3.5902.5673-5.1368 1.7317L4.8409 5.4467a.416.416 0 00-.5676-.1521.4157.4157 0 00-.1521.5676l1.9973 3.4592C2.6889 11.1867.3432 14.6589 0 18.761h24c-.3432-4.1021-2.6889-7.5743-6.1185-9.4396"/></svg>
            </div>
            <div>
              <h3 style="font-size: 1.35rem; font-weight: 800; color: var(--white);">Android Native Integration</h3>
              <span style="font-size: 0.8rem; color: var(--silver);">Android 8.0 through 14 (arm64-v8a)</span>
            </div>
          </div>

          <div style="display: flex; flex-direction: column; gap: 1.25rem; flex: 1;">
            <div>
              <h4 style="font-size: 1.02rem; font-weight: 700; color: var(--white); margin-bottom: 0.35rem; display: flex; align-items: center; gap: 0.5rem;">
                <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="var(--cyan)" stroke-width="2.2"><circle cx="18" cy="5" r="3"/><circle cx="6" cy="12" r="3"/><circle cx="18" cy="19" r="3"/><line x1="8.59" y1="13.51" x2="15.42" y2="17.49"/><line x1="15.41" y1="6.51" x2="8.59" y2="10.49"/></svg>
                Android System Share Sheet
              </h4>
              <p style="font-size: 0.88rem; color: var(--silver); line-height: 1.5;">
                Share directly from Google Photos, YouTube, Files, or browsers. Handles <code>ACTION_SEND</code> and <code>ACTION_SEND_MULTIPLE</code> intents smoothly with streamable content resolvers.
              </p>
            </div>

            <div>
              <h4 style="font-size: 1.02rem; font-weight: 700; color: var(--white); margin-bottom: 0.35rem; display: flex; align-items: center; gap: 0.5rem;">
                <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="var(--cyan)" stroke-width="2.2"><rect x="3" y="3" width="18" height="18" rx="2" ry="2"/><circle cx="8.5" cy="8.5" r="1.5"/><polyline points="21 15 16 10 5 21"/></svg>
                Gallery Auto-Scan &amp; MediaStore
              </h4>
              <p style="font-size: 0.88rem; color: var(--silver); line-height: 1.5;">
                Incoming pictures and videos are registered via <code>MediaScannerConnection</code> on completion, immediately appearing in camera roll albums and media pickers.
              </p>
            </div>

            <div>
              <h4 style="font-size: 1.02rem; font-weight: 700; color: var(--white); margin-bottom: 0.35rem; display: flex; align-items: center; gap: 0.5rem;">
                <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="var(--cyan)" stroke-width="2.2"><path d="M13 2L3 14h9l-1 8 10-12h-9l1-8z"/></svg>
                Foreground Service &amp; Storage Access Framework
              </h4>
              <p style="font-size: 0.88rem; color: var(--silver); line-height: 1.5;">
                <code>BesideTransferService</code> holds Wi-Fi and CPU WakeLocks during active transfers so large batches finish even if the screen turns off. SAF persists custom download locations.
              </p>
            </div>
          </div>
        </div>
      </div>
    </section>

    <!-- Pricing Section -->
    <section id="comparison" style="padding: 3rem 0 4rem; border-top: 1px solid var(--border);">
      <div style="background: var(--card); border: 1px solid var(--border); border-radius: 20px; padding: 2.5rem 2rem; box-shadow: var(--shadow-card);">
        <div style="text-align: center; margin-bottom: 2rem;">
          <div style="color: var(--emerald); font-weight: 700; font-size: 0.85rem; letter-spacing: 0.06em; margin-bottom: 0.4rem; text-transform: uppercase;">
            Clear &amp; Honest Pricing
          </div>
          <h2 style="font-size: clamp(1.8rem, 3.5vw, 2.5rem); font-weight: 800; letter-spacing: -0.025em; color: var(--white);">
            Closr Free vs. Closr Pro
          </h2>
          <p style="color: var(--silver); font-size: 0.95rem; max-width: 620px; margin: 0.4rem auto 0; line-height: 1.5;">
            Closr Free is permanently free for daily light sharing. Closr Pro unlocks unlimited wire-speed transfers via a ${proPrice} lifetime license for up to ${proDevices} personal devices.
          </p>
        </div>

        <div style="overflow-x: auto; margin-bottom: 2rem;">
          <table style="width: 100%; border-collapse: collapse; font-size: 0.92rem;">
            <thead>
              <tr style="border-bottom: 1px solid var(--border);">
                <th style="padding: 1rem 1.25rem; text-align: left; background: var(--table-header-bg); color: var(--white); font-weight: 700;">Feature &amp; Capability</th>
                <th style="padding: 1rem 1.25rem; text-align: left; background: var(--table-header-bg); color: var(--silver); font-weight: 600;">Closr Free ($0 Forever)</th>
                <th style="padding: 1rem 1.25rem; text-align: left; background: var(--emerald-subtle); color: var(--emerald); font-weight: 800;">Closr Pro (${proPrice} Lifetime &bull; ${proDevices} Devices)</th>
              </tr>
            </thead>
            <tbody>
              <tr style="border-bottom: 1px solid var(--border);">
                <td style="padding: 0.85rem 1.25rem; font-weight: 600; color: var(--white);">Outgoing File Size Limit</td>
                <td style="padding: 0.85rem 1.25rem; color: var(--silver);">1 MB per transfer</td>
                <td style="padding: 0.85rem 1.25rem; color: var(--emerald); font-weight: 700;">Unlimited (Bounded 64 KB RAM)</td>
              </tr>
              <tr style="border-bottom: 1px solid var(--border);">
                <td style="padding: 0.85rem 1.25rem; font-weight: 600; color: var(--white);">Batch Multi-File Transfers</td>
                <td style="padding: 0.85rem 1.25rem; color: var(--silver);">1 file per batch</td>
                <td style="padding: 0.85rem 1.25rem; color: var(--emerald); font-weight: 700;">Unlimited Multi-File Batches</td>
              </tr>
              <tr style="border-bottom: 1px solid var(--border);">
                <td style="padding: 0.85rem 1.25rem; font-weight: 600; color: var(--white);">Recursive Folder Hierarchy</td>
                <td style="padding: 0.85rem 1.25rem; color: var(--silver);">Single files only</td>
                <td style="padding: 0.85rem 1.25rem; color: var(--emerald); font-weight: 700;">Full Directory Trees Preserved</td>
              </tr>
              <tr style="border-bottom: 1px solid var(--border);">
                <td style="padding: 0.85rem 1.25rem; font-weight: 600; color: var(--white);">Direct LAN Text &amp; Clipboard</td>
                <td style="padding: 0.85rem 1.25rem; color: var(--silver);">Up to 40 characters</td>
                <td style="padding: 0.85rem 1.25rem; color: var(--emerald); font-weight: 700;">Full Messages up to 1 MB</td>
              </tr>
              <tr style="border-bottom: 1px solid var(--border);">
                <td style="padding: 0.85rem 1.25rem; font-weight: 600; color: var(--white);">Paired Devices in TrustStore</td>
                <td style="padding: 0.85rem 1.25rem; color: var(--silver);">1 paired peer</td>
                <td style="padding: 0.85rem 1.25rem; color: var(--emerald); font-weight: 700;">Unlimited Pinned Peers</td>
              </tr>
              <tr style="border-bottom: 1px solid var(--border);">
                <td style="padding: 0.85rem 1.25rem; font-weight: 600; color: var(--white);">Simultaneous Multi-Device Sharing</td>
                <td style="padding: 0.85rem 1.25rem; color: var(--silver);">1 recipient at a time</td>
                <td style="padding: 0.85rem 1.25rem; color: var(--emerald); font-weight: 700;">Simultaneous Multi-Peer Fanout</td>
              </tr>
              <tr style="border-bottom: 1px solid var(--border);">
                <td style="padding: 0.85rem 1.25rem; font-weight: 600; color: var(--white);">Device Groups</td>
                <td style="padding: 0.85rem 1.25rem; color: var(--silver);">0 groups</td>
                <td style="padding: 0.85rem 1.25rem; color: var(--emerald); font-weight: 700;">Unlimited Custom Device Groups</td>
              </tr>
              <tr style="border-bottom: 1px solid var(--border);">
                <td style="padding: 0.85rem 1.25rem; font-weight: 600; color: var(--white);">Zero-Click Auto-Accept</td>
                <td style="padding: 0.85rem 1.25rem; color: var(--silver);">Manual approval prompt</td>
                <td style="padding: 0.85rem 1.25rem; color: var(--emerald); font-weight: 700;">Opt-in toggle for trusted peers</td>
              </tr>
              <tr style="border-bottom: 1px solid var(--border);">
                <td style="padding: 0.85rem 1.25rem; font-weight: 600; color: var(--white);">App Themes &amp; Appearance</td>
                <td style="padding: 0.85rem 1.25rem; color: var(--silver);">Dark Theme default</td>
                <td style="padding: 0.85rem 1.25rem; color: var(--emerald); font-weight: 700;">Dark, Light &amp; Dynamic Theme Switching</td>
              </tr>
              <tr style="border-bottom: 1px solid var(--border);">
                <td style="padding: 0.85rem 1.25rem; font-weight: 600; color: var(--white);">Custom Download Directory</td>
                <td style="padding: 0.85rem 1.25rem; color: var(--silver);">Default Downloads/Closr</td>
                <td style="padding: 0.85rem 1.25rem; color: var(--emerald); font-weight: 700;">Any Local Drive or SAF Folder</td>
              </tr>
              <tr style="border-bottom: 1px solid var(--border);">
                <td style="padding: 0.85rem 1.25rem; font-weight: 600; color: var(--white);">Receiving from Pro Senders</td>
                <td style="padding: 0.85rem 1.25rem; color: var(--emerald); font-weight: 600;">Unlimited &amp; Free Forever</td>
                <td style="padding: 0.85rem 1.25rem; color: var(--emerald); font-weight: 700;">Unlimited &amp; Free Forever</td>
              </tr>
              <tr>
                <td style="padding: 0.85rem 1.25rem; font-weight: 600; color: var(--white);">OS Features (Tray, Toasts, Share Sheet)</td>
                <td style="padding: 0.85rem 1.25rem; color: var(--emerald); font-weight: 600;">Full Access Included</td>
                <td style="padding: 0.85rem 1.25rem; color: var(--emerald); font-weight: 700;">Full Access Included</td>
              </tr>
            </tbody>
          </table>
        </div>

        <div style="display: flex; gap: 1rem; justify-content: center; flex-wrap: wrap; align-items: center;">
          <a href="/buy/gumroad" target="_blank" rel="noopener noreferrer" class="btn btn-primary" style="padding: 0.8rem 1.6rem; font-size: 0.95rem;">
            Buy Closr Pro Lifetime (${proPrice}) &rarr;
          </a>
          <a href="/buy/itch" target="_blank" rel="noopener noreferrer" class="btn btn-secondary" style="padding: 0.8rem 1.6rem; font-size: 0.95rem;">
            Download Free on itch.io &rarr;
          </a>
        </div>
      </div>
    </section>

    <!-- Download Center & SHA-256 Checksums -->
    <section id="get-beside" style="padding: 3rem 0 4rem; border-top: 1px solid var(--border);">
      <div style="background: var(--card); border: 1px solid var(--border); border-radius: 20px; padding: 2.5rem 2rem; box-shadow: var(--shadow-card);">
        <div style="text-align: center; margin-bottom: 2.25rem;">
          <div style="color: var(--emerald); font-weight: 700; font-size: 0.85rem; letter-spacing: 0.06em; margin-bottom: 0.4rem; text-transform: uppercase;">
            Verified Binaries
          </div>
          <h2 style="font-size: clamp(1.8rem, 3.5vw, 2.5rem); font-weight: 800; letter-spacing: -0.025em; color: var(--white);">
            Get Closr v${version}
          </h2>
          <p style="color: var(--silver); font-size: 0.95rem; max-width: 600px; margin: 0.4rem auto 0; line-height: 1.5;">
            Zero cloud telemetry. Official binaries compiled cleanly from source with published SHA-256 digests.
            <time datetime="${release.publishedAt}" style="display: block; font-size: 0.82rem; color: var(--silver); margin-top: 0.25rem;">
              Released on ${releaseDateStr}
            </time>
          </p>
        </div>

        <div style="display: grid; grid-template-columns: repeat(auto-fit, minmax(300px, 1fr)); gap: 1.5rem; margin-bottom: 2rem;">
          <!-- Windows Installer Card -->
          <div style="background: var(--card-elevated); border: 1px solid var(--border); border-radius: 14px; padding: 1.75rem; display: flex; flex-direction: column;">
            <div style="display: flex; align-items: center; justify-content: space-between; margin-bottom: 0.75rem;">
              <span style="font-weight: 800; font-size: 1.15rem; color: var(--white);">Windows Setup (x64)</span>
              <span style="font-size: 0.78rem; color: var(--emerald); background: var(--emerald-subtle); padding: 0.2rem 0.5rem; border-radius: 4px; font-weight: 600;">${winSetup.sizeHuman}</span>
            </div>
            <p style="font-size: 0.85rem; color: var(--silver); margin-bottom: 1rem; line-height: 1.5;">
              Official Inno Setup installer. Configures desktop icon, Start menu shortcut, Explorer context menu, and clean uninstaller.
            </p>
            <div style="font-size: 0.72rem; color: var(--code-text); word-break: break-all; margin-bottom: 1.25rem; font-family: var(--font-mono); background: var(--code-bg); padding: 0.5rem; border-radius: 6px; border: 1px solid var(--border); display: flex; align-items: center; justify-content: space-between; gap: 0.5rem;">
              <span style="overflow: hidden; text-overflow: ellipsis;">SHA-256: ${winSetup.sha256}</span>
              ${winSetup.sha256 !== 'Checksum not published' ? `
                <button class="copy-sha-btn" data-sha="${winSetup.sha256}" onclick="copySha(this)" style="background: none; border: 1px solid var(--border); border-radius: 4px; padding: 0.15rem 0.4rem; font-size: 0.7rem; color: var(--silver); cursor: pointer; flex-shrink: 0;">
                  Copy
                </button>
              ` : ''}
            </div>
            <div style="margin-top: auto; display: flex; flex-direction: column; gap: 0.5rem;">
              <a href="/download/windows" class="btn btn-primary btn-sm" style="width: 100%; padding: 0.75rem; text-align: center; justify-content: center;">
                Download Windows Setup (.exe)
              </a>
              <div style="display: flex; justify-content: space-between; align-items: center; margin-top: 0.25rem; font-size: 0.8rem;">
                <a href="/download/windows-portable" style="color: var(--silver); text-decoration: underline;">
                  Portable ZIP (${winZip.sizeHuman})
                </a>
                <a href="${CONFIG.sourceforgeWindowsUrl}" target="_blank" rel="noopener noreferrer" style="color: var(--cyan); text-decoration: none;">
                  SourceForge Mirror &rarr;
                </a>
              </div>
            </div>
          </div>

          <!-- Android APK Card -->
          <div style="background: var(--card-elevated); border: 1px solid var(--border); border-radius: 14px; padding: 1.75rem; display: flex; flex-direction: column;">
            <div style="display: flex; align-items: center; justify-content: space-between; margin-bottom: 0.75rem;">
              <span style="font-weight: 800; font-size: 1.15rem; color: var(--white);">Android APK (arm64-v8a)</span>
              <span style="font-size: 0.78rem; color: var(--cyan); background: var(--cyan-subtle); padding: 0.2rem 0.5rem; border-radius: 4px; font-weight: 600;">${androidApk.sizeHuman}</span>
            </div>
            <p style="font-size: 0.85rem; color: var(--silver); margin-bottom: 1rem; line-height: 1.5;">
              Signed release APK for Android 8.0 through 14 (Android 15/16 compatible). Direct local installation with in-place upgrade guarantee.
            </p>
            <div style="font-size: 0.72rem; color: var(--code-text); word-break: break-all; margin-bottom: 1.25rem; font-family: var(--font-mono); background: var(--code-bg); padding: 0.5rem; border-radius: 6px; border: 1px solid var(--border); display: flex; align-items: center; justify-content: space-between; gap: 0.5rem;">
              <span style="overflow: hidden; text-overflow: ellipsis;">SHA-256: ${androidApk.sha256}</span>
              ${androidApk.sha256 !== 'Checksum not published' ? `
                <button class="copy-sha-btn" data-sha="${androidApk.sha256}" onclick="copySha(this)" style="background: none; border: 1px solid var(--border); border-radius: 4px; padding: 0.15rem 0.4rem; font-size: 0.7rem; color: var(--silver); cursor: pointer; flex-shrink: 0;">
                  Copy
                </button>
              ` : ''}
            </div>
            <div style="margin-top: auto; display: flex; flex-direction: column; gap: 0.5rem;">
              <a href="/download/android" class="btn btn-primary btn-sm" style="width: 100%; padding: 0.75rem; text-align: center; justify-content: center;">
                Download Signed APK
              </a>
              <div style="display: flex; justify-content: space-between; align-items: center; margin-top: 0.25rem; font-size: 0.8rem;">
                <span style="color: var(--silver);">Direct Sideload</span>
                <a href="${CONFIG.sourceforgeAndroidUrl}" target="_blank" rel="noopener noreferrer" style="color: var(--cyan); text-decoration: none;">
                  SourceForge Mirror &rarr;
                </a>
              </div>
            </div>
          </div>
        </div>

        <!-- Full Changelog Link -->
        <div style="text-align: center; margin-bottom: 2rem;">
          <a href="/releases" style="display: inline-flex; align-items: center; gap: 0.5rem; color: var(--emerald); font-weight: 700; text-decoration: underline; font-size: 0.95rem;">
            <span>View all versions, full changelogs &amp; release history</span>
            <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.5"><line x1="5" y1="12" x2="19" y2="12"/><polyline points="12 5 19 12 12 19"/></svg>
          </a>
        </div>

        <!-- Checksum Verification Guidance -->
        <div style="background: var(--emerald-subtle); border: 1px solid rgba(22, 163, 74, 0.3); border-radius: 12px; padding: 1.25rem; font-size: 0.85rem; color: var(--silver-light); margin-bottom: 1.5rem;">
          <strong style="color: var(--emerald); display: flex; align-items: center; gap: 0.4rem; margin-bottom: 0.5rem; font-size: 0.92rem;">
            <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M12 22s8-4 8-10V5l-8-3-8 3v7c0 6 8 10 8 10z"/></svg>
            Cryptographic Integrity Verification
          </strong>
          <p style="margin-bottom: 0.5rem; line-height: 1.5;">
            Always verify that your downloaded binaries match our published SHA-256 digests before execution:
          </p>
          <div style="display: grid; grid-template-columns: repeat(auto-fit, minmax(280px, 1fr)); gap: 0.75rem;">
            <div style="background: var(--card); border: 1px solid var(--border); padding: 0.6rem 0.8rem; border-radius: 6px; font-family: var(--font-mono); font-size: 0.78rem; color: var(--white);">
              <span style="color: var(--silver);"># Windows (PowerShell):</span><br>
              <code>Get-FileHash -Algorithm SHA256 ${winSetup.name}</code>
            </div>
            <div style="background: var(--card); border: 1px solid var(--border); padding: 0.6rem 0.8rem; border-radius: 6px; font-family: var(--font-mono); font-size: 0.78rem; color: var(--white);">
              <span style="color: var(--silver);"># Android / Linux / macOS Terminal:</span><br>
              <code>sha256sum ${androidApk.name}</code>
            </div>
          </div>
        </div>

        <!-- Installation & Trust Guidance Accordion -->
        <details style="background: var(--card-elevated); border: 1px solid var(--border); border-radius: 12px; padding: 1rem 1.25rem; font-size: 0.88rem; color: var(--silver-light);">
          <summary style="font-weight: 700; color: var(--white); cursor: pointer; display: flex; align-items: center; gap: 0.5rem;">
            <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><circle cx="12" cy="12" r="10"/><line x1="12" y1="16" x2="12" y2="12"/><line x1="12" y1="8" x2="12.01" y2="8"/></svg>
            Installation Assistance (Windows SmartScreen &amp; Android Sideloading)
          </summary>
          <div style="margin-top: 1rem; line-height: 1.6; padding-top: 0.75rem; border-top: 1px solid var(--border);">
            <p style="margin-bottom: 0.75rem;">
              <strong>Windows Defender SmartScreen:</strong> If Windows shows a prompt stating "Windows protected your PC", click <em>"More info"</em> and then select <em>"Run anyway"</em>. Because Closr is an independent release distributed without high-cost commercial EV certificates, SmartScreen builds reputation over time based on user installations.
            </p>
            <p style="margin-bottom: 0.75rem;">
              <strong>Android Unknown App Installation:</strong> When opening the APK in Chrome or Files, allow "Install unknown apps" for that application when prompted. Sideloaded Closr updates maintain cryptographic certificate continuity, enabling seamless in-place updates.
            </p>
            <p style="font-size: 0.8rem; color: var(--silver); font-family: var(--font-mono);">
              Official Release Signing Certificate SHA-256:<br>
              <code style="word-break: break-all; color: var(--emerald);">A5:C7:E2:61:74:93:18:2B:6F:AA:CD:D1:49:10:85:3E:04:7B:6C:59:71:03:62:38:29:1A:F3:49:EE:12:08:52</code>
            </p>
          </div>
        </details>

        ${previousReleasesHtml}
      </div>
    </section>

    <!-- Verified Storefronts & Official Mirrors -->
    <section id="stores" style="padding: 3rem 0 4rem; border-top: 1px solid var(--border);">
      <div style="text-align: center; margin-bottom: 2.5rem;">
        <div style="color: var(--cyan); font-weight: 700; font-size: 0.85rem; letter-spacing: 0.06em; margin-bottom: 0.4rem; text-transform: uppercase;">
          Official Distribution
        </div>
        <h2 style="font-size: clamp(1.8rem, 3.5vw, 2.5rem); font-weight: 800; letter-spacing: -0.025em; color: var(--white);">
          Storefronts &amp; Mirrors
        </h2>
      </div>

      <div style="display: grid; grid-template-columns: repeat(auto-fit, minmax(280px, 1fr)); gap: 1.5rem;">
        <!-- Gumroad -->
        <div style="background: var(--card); border: 1px solid var(--border); border-radius: 16px; padding: 1.75rem; display: flex; flex-direction: column; box-shadow: var(--shadow-card);">
          <div style="display: flex; align-items: center; gap: 0.85rem; margin-bottom: 1rem;">
            <div style="width: 44px; height: 44px; background: var(--icon-box-bg); border: 1px solid var(--border); border-radius: 10px; display: flex; align-items: center; justify-content: center; padding: 4px;">
              <img src="/assets/platforms/gumroad.png" alt="Gumroad" style="width: 100%; height: 100%; object-fit: contain; border-radius: 6px;">
            </div>
            <div>
              <h3 style="font-size: 1.15rem; font-weight: 700; color: var(--white);">Gumroad</h3>
              <span style="font-size: 0.78rem; color: var(--silver);">Closr Pro Storefront</span>
            </div>
          </div>
          <p style="color: var(--silver); font-size: 0.88rem; line-height: 1.5; margin-bottom: 1.25rem;">
            Official storefront for Closr Pro lifetime licenses (${proPrice}) with instant key generation, buyer protection, and email backup receipts.
          </p>
          <div style="margin-top: auto;">
            <a href="/buy/gumroad" target="_blank" rel="noopener noreferrer" class="btn btn-secondary" style="width: 100%; font-size: 0.85rem;">
              <span>Buy Pro on Gumroad</span>
              <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M18 13v6a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V8a2 2 0 0 1 2-2h6"/><polyline points="15 3 21 3 21 9"/><line x1="10" y1="14" x2="21" y2="3"/></svg>
            </a>
          </div>
        </div>

        <!-- itch.io -->
        <div style="background: var(--card); border: 1px solid var(--border); border-radius: 16px; padding: 1.75rem; display: flex; flex-direction: column; box-shadow: var(--shadow-card);">
          <div style="display: flex; align-items: center; gap: 0.85rem; margin-bottom: 1rem;">
            <div style="width: 44px; height: 44px; background: var(--icon-box-bg); border: 1px solid var(--border); border-radius: 10px; display: flex; align-items: center; justify-content: center; padding: 4px;">
              <img src="/assets/platforms/itchio.png" alt="itch.io" style="width: 100%; height: 100%; object-fit: contain; border-radius: 6px;">
            </div>
            <div>
              <h3 style="font-size: 1.15rem; font-weight: 700; color: var(--white);">itch.io</h3>
              <span style="font-size: 0.78rem; color: var(--silver);">Free Community Hub</span>
            </div>
          </div>
          <p style="color: var(--silver); font-size: 0.88rem; line-height: 1.5; margin-bottom: 1.25rem;">
            Download Closr Free community editions ($0 or optional donation) and track indie updates directly on itch.io.
          </p>
          <div style="margin-top: auto;">
            <a href="/buy/itch" target="_blank" rel="noopener noreferrer" class="btn btn-secondary" style="width: 100%; font-size: 0.85rem;">
              <span>Visit Closr on itch.io</span>
              <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M18 13v6a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V8a2 2 0 0 1 2-2h6"/><polyline points="15 3 21 3 21 9"/><line x1="10" y1="14" x2="21" y2="3"/></svg>
            </a>
          </div>
        </div>

        <!-- SourceForge Dual Platforms -->
        <div style="background: var(--card); border: 1px solid var(--border); border-radius: 16px; padding: 1.75rem; display: flex; flex-direction: column; box-shadow: var(--shadow-card);">
          <div style="display: flex; align-items: center; gap: 0.85rem; margin-bottom: 1rem;">
            <div style="width: 44px; height: 44px; background: var(--icon-box-bg); border: 1px solid var(--border); border-radius: 10px; display: flex; align-items: center; justify-content: center; padding: 4px;">
              <img src="/assets/platforms/sourceforge.png" alt="SourceForge" style="width: 100%; height: 100%; object-fit: contain; border-radius: 6px;">
            </div>
            <div>
              <h3 style="font-size: 1.15rem; font-weight: 700; color: var(--white);">SourceForge</h3>
              <span style="font-size: 0.78rem; color: var(--silver);">Global Mirror Network</span>
            </div>
          </div>
          <p style="color: var(--silver); font-size: 0.88rem; line-height: 1.5; margin-bottom: 1.25rem;">
            Dedicated platform projects on SourceForge with verified SHA-256 digests and fast worldwide CDN routing.
          </p>
          <div style="margin-top: auto; display: flex; flex-direction: column; gap: 0.5rem;">
            <a href="${CONFIG.sourceforgeWindowsUrl}" target="_blank" rel="noopener noreferrer" class="btn btn-secondary" style="width: 100%; font-size: 0.85rem; justify-content: center;">
              <span>SourceForge &mdash; Windows</span>
              <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M18 13v6a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V8a2 2 0 0 1 2-2h6"/><polyline points="15 3 21 3 21 9"/><line x1="10" y1="14" x2="21" y2="3"/></svg>
            </a>
            <a href="${CONFIG.sourceforgeAndroidUrl}" target="_blank" rel="noopener noreferrer" class="btn btn-secondary" style="width: 100%; font-size: 0.85rem; justify-content: center;">
              <span>SourceForge &mdash; Android</span>
              <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M18 13v6a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V8a2 2 0 0 1 2-2h6"/><polyline points="15 3 21 3 21 9"/><line x1="10" y1="14" x2="21" y2="3"/></svg>
            </a>
          </div>
        </div>
      </div>
    </section>

    <!-- FAQ & Neutral Factual Comparison -->
    <section id="faq" style="padding: 3rem 0 4rem; border-top: 1px solid var(--border);">
      <div style="text-align: center; margin-bottom: 2.5rem;">
        <div style="color: var(--emerald); font-weight: 700; font-size: 0.85rem; letter-spacing: 0.06em; margin-bottom: 0.4rem; text-transform: uppercase;">
          Frequently Asked Questions &amp; Architecture
        </div>
        <h2 style="font-size: clamp(1.8rem, 3.5vw, 2.5rem); font-weight: 800; letter-spacing: -0.025em; color: var(--white);">
          Questions &amp; System Requirements
        </h2>
      </div>

      <div style="display: grid; grid-template-columns: repeat(auto-fit, minmax(320px, 1fr)); gap: 1.5rem; margin-bottom: 2.5rem;">
        <div style="background: var(--card); border: 1px solid var(--border); border-radius: 14px; padding: 1.5rem;">
          <h3 style="font-size: 1.05rem; font-weight: 700; color: var(--white); margin-bottom: 0.5rem;">What are the minimum system requirements?</h3>
          <p style="font-size: 0.88rem; color: var(--silver); line-height: 1.5;">
            Windows requires Windows 10 or 11 (64-bit x64). Android requires Android 8.0 Oreo or higher on 64-bit ARM processors (arm64-v8a). Both devices must be connected to the same local Wi-Fi subnet or access point.
          </p>
        </div>

        <div style="background: var(--card); border: 1px solid var(--border); border-radius: 14px; padding: 1.5rem;">
          <h3 style="font-size: 1.05rem; font-weight: 700; color: var(--white); margin-bottom: 0.5rem;">Why doesn't discovery work on my network?</h3>
          <p style="font-size: 0.88rem; color: var(--silver); line-height: 1.5;">
            Closr utilizes standard mDNS (multicast DNS) on UDP port 5353. If devices cannot find each other, ensure that "AP Isolation" or "Client Isolation" is disabled on your Wi-Fi router, and that Windows Firewall permits Closr's local network traffic.
          </p>
        </div>

        <div style="background: var(--card); border: 1px solid var(--border); border-radius: 14px; padding: 1.5rem;">
          <h3 style="font-size: 1.05rem; font-weight: 700; color: var(--white); margin-bottom: 0.5rem;">How does Closr compare to LocalSend or Quick Share?</h3>
          <p style="font-size: 0.88rem; color: var(--silver); line-height: 1.5;">
            Unlike Quick Share, Closr requires zero Google accounts and operates purely peer-to-peer. Compared to LocalSend, Closr utilizes a compiled native Rust networking core with bounded 64 KB RAM streaming, preventing memory spikes during multi-gigabyte transfers, and employs 8-digit Short Authentication String (SAS) numeric verification.
          </p>
        </div>

        <div style="background: var(--card); border: 1px solid var(--border); border-radius: 14px; padding: 1.5rem;">
          <h3 style="font-size: 1.05rem; font-weight: 700; color: var(--white); margin-bottom: 0.5rem;">Are my files encrypted in transit?</h3>
          <p style="font-size: 0.88rem; color: var(--silver); line-height: 1.5;">
            Yes. Every connection is secured with TLS 1.3 using ephemeral self-signed certificates and pinned Subject Public Key Information (SPKI) SHA-256 hashes. Neither unencrypted plaintext nor file data can be observed on your local network.
          </p>
        </div>
      </div>
    </section>

    <!-- Support, Trust & Documentation -->
    <section id="trust" style="padding: 3rem 0 3.5rem; border-top: 1px solid var(--border);">
      <div style="background: var(--card); border: 1px solid var(--border); border-radius: 20px; padding: 2.5rem 2rem;">
        <div style="text-align: center; margin-bottom: 2rem;">
          <h2 style="font-size: 1.8rem; font-weight: 800; color: var(--white);">Official Support &amp; Knowledge Base</h2>
          <p style="color: var(--silver); font-size: 0.95rem; margin-top: 0.25rem;">
            Dedicated platform guides, network troubleshooting, and community issue tracking.
          </p>
        </div>

        <div style="display: flex; justify-content: center; gap: 0.75rem; flex-wrap: wrap; margin-bottom: 1.75rem;">
          <a href="/support" class="btn btn-primary btn-sm">Support Center Hub</a>
          <a href="/support/desktop" class="btn btn-secondary btn-sm">Windows Desktop Support</a>
          <a href="/support/mobile" class="btn btn-secondary btn-sm">Android Mobile Support</a>
          <a href="${CONFIG.supportRepoUrl}/issues" target="_blank" rel="noopener noreferrer" class="btn btn-secondary btn-sm">GitHub Issue Tracker</a>
        </div>

        <div style="display: flex; justify-content: center; gap: 1rem; flex-wrap: wrap; font-size: 0.85rem; color: var(--silver); border-top: 1px solid var(--border); padding-top: 1.25rem;">
          <a href="/privacy" style="color: var(--silver); text-decoration: none;">Privacy Policy</a> &bull;
          <a href="/terms" style="color: var(--silver); text-decoration: none;">Terms of Service</a> &bull;
          <a href="/refunds" style="color: var(--silver); text-decoration: none;">Refund Policy</a> &bull;
          <a href="/security" style="color: var(--silver); text-decoration: none;">Security Architecture</a>
        </div>
      </div>
    </section>

    <!-- Interactive Client-Side Script for Showcase Tabs & SHA Copy -->
    <script>
      function switchShowcaseTab(tabId) {
        var tabs = ['radar', 'transfer', 'chat', 'pairing', 'trust'];
        for (var i = 0; i < tabs.length; i++) {
          var t = tabs[i];
          var panel = document.getElementById('showcase-tab-' + t);
          var btn = document.getElementById('tab-btn-' + t);
          if (panel && btn) {
            if (t === tabId) {
              panel.style.display = 'block';
              btn.className = 'btn btn-sm btn-primary';
            } else {
              panel.style.display = 'none';
              btn.className = 'btn btn-sm btn-secondary';
            }
          }
        }
      }

      function copySha(btn) {
        var hash = btn.getAttribute('data-sha');
        if (!hash) return;
        navigator.clipboard.writeText(hash).then(function() {
          var old = btn.textContent;
          btn.textContent = 'Copied!';
          btn.style.color = 'var(--emerald)';
          setTimeout(function() {
            btn.textContent = old;
            btn.style.color = '';
          }, 1800);
        });
      }
    </script>
  </div>
  `;
}
