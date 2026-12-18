/**
 * Closr — Releases & Version History Template
 * Displays complete changelogs, platform asset download rows,
 * cryptographic verification hashes, and version comparisons.
 */

import { NormalizedRelease, NormalizedAsset } from '../services/github-releases';
import { CONFIG } from '../config';

export function renderReleasesPage(releases: NormalizedRelease[], latest: NormalizedRelease): string {
  const jsonLd = {
    '@context': 'https://schema.org',
    '@type': 'SoftwareApplication',
    'name': 'Closr',
    'operatingSystem': 'Windows 10/11 x64, Android 8.0+',
    'applicationCategory': 'UtilitiesApplication',
    'softwareVersion': latest.version,
    'downloadUrl': `${CONFIG.siteUrl}/download/windows`,
    'offers': [
      {
        '@type': 'Offer',
        'price': '0',
        'priceCurrency': 'USD',
        'name': 'Closr Free',
      },
      {
        '@type': 'Offer',
        'price': '14.99',
        'priceCurrency': 'USD',
        'name': 'Closr Pro Lifetime',
      },
    ],
  };

  const releasesCardsHtml = releases.map((rel, index) => {
    const isLatest = rel.isLatest;
    const pubDate = new Date(rel.publishedAt);
    const dateFormatted = pubDate.toLocaleDateString('en-US', {
      year: 'numeric',
      month: 'short',
      day: 'numeric',
    });

    // Relative date
    let relativeStr = '';
    const diffDays = Math.round((Date.now() - pubDate.getTime()) / (1000 * 60 * 60 * 24));
    if (diffDays <= 0) relativeStr = 'Today';
    else if (diffDays === 1) relativeStr = 'Yesterday';
    else if (diffDays < 30) relativeStr = `${diffDays} days ago`;
    else relativeStr = `${Math.floor(diffDays / 30)} months ago`;

    const olderWarningBanner = !isLatest ? `
      <div class="older-version-banner" role="alert" style="background: rgba(245, 158, 11, 0.1); border: 1px solid rgba(245, 158, 11, 0.35); border-radius: 10px; padding: 0.85rem 1.15rem; margin-bottom: 1.25rem; font-size: 0.86rem; color: var(--silver-light);">
        <strong style="color: var(--amber); display: flex; align-items: center; gap: 0.4rem; margin-bottom: 0.35rem;">
          <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.5"><path d="M10.29 3.86L1.82 18a2 2 0 0 0 1.71 3h16.94a2 2 0 0 0 1.71-3L13.71 3.86a2 2 0 0 0-3.42 0z"/><line x1="12" y1="9" x2="12" y2="13"/><line x1="12" y1="17" x2="12.01" y2="17"/></svg>
          Previous Release Notice
        </strong>
        You are viewing an older release. We recommend installing the latest version for improved security and stability.<br>
        <span style="font-size: 0.8rem; color: var(--silver); margin-top: 0.3rem; display: block;">
          Note: Windows Setup upgrades in place. Downgrading an Android APK requires uninstalling the newer version first and will reset your paired TrustStore.
        </span>
      </div>
    ` : '';

    const assetRowsHtml = rel.assets.map(asset => {
      let icon = '';
      let label = '';
      if (asset.platform === 'windows-setup') {
        label = 'Windows Setup (x64 Installer)';
        icon = `<svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><rect x="3" y="3" width="8" height="8"/><rect x="13" y="3" width="8" height="8"/><rect x="3" y="13" width="8" height="8"/><rect x="13" y="13" width="8" height="8"/></svg>`;
      } else if (asset.platform === 'windows-portable') {
        label = 'Windows Portable (ZIP Archive)';
        icon = `<svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><polyline points="21 8 21 21 3 21 3 8"/><rect x="1" y="3" width="22" height="5"/><line x1="10" y1="12" x2="14" y2="12"/></svg>`;
      } else if (asset.platform === 'android-apk') {
        label = 'Android APK (arm64-v8a)';
        icon = `<svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><rect x="5" y="2" width="14" height="20" rx="2" ry="2"/><line x1="12" y1="18" x2="12.01" y2="18"/></svg>`;
      } else {
        label = asset.name;
        icon = `<svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4"/><polyline points="7 10 12 15 17 10"/><line x1="12" y1="15" x2="12" y2="3"/></svg>`;
      }

      const copyBtn = asset.sha256 !== 'Checksum not published'
        ? `<button class="copy-sha-btn" data-sha="${asset.sha256}" onclick="copySha(this)" title="Copy SHA-256 Digest" style="background: none; border: 1px solid var(--border); border-radius: 4px; padding: 0.15rem 0.45rem; font-size: 0.72rem; color: var(--silver); cursor: pointer; display: inline-flex; align-items: center; gap: 0.3rem;">
            <svg width="12" height="12" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><rect x="9" y="9" width="13" height="13" rx="2" ry="2"/><path d="M5 15H4a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2h9a2 2 0 0 1 2 2v1"/></svg>
            <span>Copy</span>
          </button>`
        : '';

      const countBadge = asset.downloadCount > 0
        ? `<span style="font-size: 0.75rem; color: var(--silver); background: var(--card); border: 1px solid var(--border); padding: 0.15rem 0.5rem; border-radius: 9999px;">${asset.downloadCount.toLocaleString()} downloads</span>`
        : '';

      return `
        <div class="release-asset-row">
          <div class="release-asset-info">
            <div style="color: var(--emerald); flex-shrink: 0;">${icon}</div>
            <div style="min-width: 0;">
              <div style="font-weight: 700; color: var(--white); font-size: 0.95rem; overflow: hidden; text-overflow: ellipsis; white-space: nowrap;">${label}</div>
              <div style="font-size: 0.78rem; color: var(--silver); font-family: var(--font-mono); overflow: hidden; text-overflow: ellipsis; white-space: nowrap;">${asset.name} &bull; ${asset.sizeHuman}</div>
            </div>
          </div>

          <div class="release-asset-actions">
            ${countBadge}
            <div class="release-sha-pill">
              <span style="color: var(--silver);">SHA-256:</span>
              <span style="overflow: hidden; text-overflow: ellipsis;">${asset.sha256.slice(0, 16)}...</span>
              ${copyBtn}
            </div>
            <a href="${asset.downloadPath}" class="btn btn-primary btn-sm" style="padding: 0.45rem 1rem; font-size: 0.82rem; display: inline-flex; align-items: center; gap: 0.35rem; white-space: nowrap; flex-shrink: 0; margin-left: auto;">
              <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.5"><path d="M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4"/><polyline points="7 10 12 15 17 10"/><line x1="12" y1="15" x2="12" y2="3"/></svg>
              <span>Download</span>
            </a>
          </div>
        </div>
      `;
    }).join('\n');

    return `
      <article id="${rel.tag}" class="release-card" style="background: var(--card); border: 1px solid var(--border); border-radius: 18px; padding: 2rem; margin-bottom: 2rem; box-shadow: var(--shadow-card);">
        <header style="display: flex; align-items: center; justify-content: space-between; flex-wrap: wrap; gap: 1rem; margin-bottom: 1.25rem; border-bottom: 1px solid var(--border); padding-bottom: 1rem;">
          <div style="display: flex; align-items: center; gap: 0.75rem; flex-wrap: wrap;">
            <h2 style="font-size: 1.6rem; font-weight: 800; color: var(--white); margin: 0;">
              v${rel.version}
            </h2>
            ${isLatest
              ? `<span style="background: var(--emerald-subtle); color: var(--emerald); border: 1px solid rgba(34, 197, 94, 0.4); font-size: 0.76rem; font-weight: 700; padding: 0.2rem 0.65rem; border-radius: 9999px; text-transform: uppercase; letter-spacing: 0.05em;">Latest Release</span>`
              : ''}
            ${rel.isPrerelease
              ? `<span style="background: var(--cyan-subtle); color: var(--cyan); border: 1px solid rgba(0, 230, 215, 0.4); font-size: 0.76rem; font-weight: 700; padding: 0.2rem 0.65rem; border-radius: 9999px; text-transform: uppercase; letter-spacing: 0.05em;">Pre-release</span>`
              : ''}
          </div>

          <div style="font-size: 0.85rem; color: var(--silver); display: flex; align-items: center; gap: 0.5rem;">
            <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><rect x="3" y="4" width="18" height="18" rx="2" ry="2"/><line x1="16" y1="2" x2="16" y2="6"/><line x1="8" y1="2" x2="8" y2="6"/><line x1="3" y1="10" x2="21" y2="10"/></svg>
            <time datetime="${rel.publishedAt}" title="${rel.publishedAt}">
              Released ${dateFormatted} (${relativeStr})
            </time>
          </div>
        </header>

        ${olderWarningBanner}

        <!-- Downloads Grid -->
        <div style="margin-bottom: 1.75rem;">
          <h3 style="font-size: 0.95rem; font-weight: 700; color: var(--white); margin-bottom: 0.85rem; text-transform: uppercase; letter-spacing: 0.04em;">
            Release Binaries
          </h3>
          ${assetRowsHtml}
        </div>

        <!-- Changelog Section -->
        <div class="changelog-container" style="background: var(--code-bg); border: 1px solid var(--border); border-radius: 12px; padding: 1.5rem; margin-bottom: 1.25rem;">
          <h3 style="font-size: 0.95rem; font-weight: 700; color: var(--white); margin-bottom: 1rem; text-transform: uppercase; letter-spacing: 0.04em;">
            Changelog &amp; Release Notes
          </h3>
          <div class="changelog-content" style="font-size: 0.92rem; line-height: 1.6; color: var(--silver-light);">
            ${rel.bodyHtml}
          </div>
        </div>

        <footer style="display: flex; align-items: center; justify-content: space-between; flex-wrap: wrap; gap: 1rem; font-size: 0.85rem; color: var(--silver); padding-top: 0.75rem;">
          <div style="display: flex; gap: 1.25rem;">
            <a href="${rel.compareUrl}" target="_blank" rel="noopener noreferrer" style="color: var(--cyan); text-decoration: underline; display: inline-flex; align-items: center; gap: 0.3rem;">
              <span>Compare changes &rarr;</span>
            </a>
            <a href="${rel.htmlUrl}" target="_blank" rel="noopener noreferrer" style="color: var(--silver); text-decoration: underline; display: inline-flex; align-items: center; gap: 0.3rem;">
              <span>View tag on GitHub</span>
            </a>
          </div>
          <div>
            <a href="#${rel.tag}" style="color: var(--silver); text-decoration: none; font-size: 0.8rem;">
              Direct anchor: #${rel.tag}
            </a>
          </div>
        </footer>
      </article>
    `;
  }).join('\n');

  return `
    <style>
      .release-asset-row {
        background: var(--card-elevated);
        border: 1px solid var(--border);
        border-radius: 10px;
        padding: 1rem 1.25rem;
        display: grid;
        grid-template-columns: minmax(0, 1fr) auto;
        align-items: center;
        gap: 0.85rem 1rem;
        margin-bottom: 0.65rem;
      }
      .release-asset-info {
        display: flex;
        align-items: center;
        gap: 0.75rem;
        min-width: 0;
      }
      .release-asset-actions {
        display: flex;
        align-items: center;
        justify-content: flex-end;
        gap: 0.65rem;
        flex-wrap: nowrap;
      }
      .release-sha-pill {
        display: flex;
        align-items: center;
        gap: 0.35rem;
        font-size: 0.72rem;
        font-family: var(--font-mono);
        color: var(--code-text);
        background: var(--code-bg);
        padding: 0.3rem 0.6rem;
        border-radius: 6px;
        border: 1px solid var(--border);
        white-space: nowrap;
      }
      @media (max-width: 780px) {
        .release-asset-row {
          grid-template-columns: 1fr;
        }
        .release-asset-actions {
          width: 100%;
          justify-content: flex-start;
          flex-wrap: wrap;
        }
      }
      .changelog-content .changelog-heading,
      .changelog-content .changelog-subheading {
        color: var(--white);
        font-weight: 700;
        font-size: 1rem;
        margin: 0 0 0.85rem 0;
      }
      .changelog-content .changelog-heading:not(:first-child),
      .changelog-content .changelog-subheading:not(:first-child) {
        margin-top: 1.25rem;
      }
      .changelog-content ul {
        list-style: disc;
        padding-left: 1.35rem;
        margin: 0.5rem 0 0.75rem 0;
      }
      .changelog-content li {
        margin-bottom: 0.55rem;
        line-height: 1.65;
      }
      .changelog-content li:last-child {
        margin-bottom: 0;
      }
      .changelog-content strong {
        color: var(--white);
      }
      .changelog-content code {
        background: rgba(255, 255, 255, 0.08);
        padding: 0.12rem 0.4rem;
        border-radius: 5px;
        font-size: 0.85em;
        color: var(--cyan);
      }
      .changelog-content p {
        margin: 0.5rem 0;
      }
      .changelog-content a {
        color: var(--cyan);
        text-decoration: underline;
        word-break: break-word;
      }
      .changelog-content .changelog-hr {
        border: 0;
        border-top: 1px solid var(--border);
        margin: 1.25rem 0;
      }
      .changelog-content pre {
        background: rgba(0, 0, 0, 0.35);
        border: 1px solid var(--border);
        border-radius: 8px;
        padding: 0.85rem 1rem;
        overflow-x: auto;
        margin: 0.75rem 0;
      }
      .changelog-content pre code {
        background: transparent;
        padding: 0;
        color: var(--silver-light);
        font-size: 0.85rem;
      }
      .changelog-content .changelog-table-wrap {
        overflow-x: auto;
        margin: 0.85rem 0;
      }
      .changelog-content table {
        width: 100%;
        border-collapse: collapse;
        font-size: 0.85rem;
      }
      .changelog-content th,
      .changelog-content td {
        border: 1px solid var(--border);
        padding: 0.55rem 0.75rem;
        text-align: left;
      }
      .changelog-content th {
        background: rgba(255, 255, 255, 0.04);
        color: var(--white);
        font-weight: 600;
      }
      .changelog-content blockquote {
        border-left: 3px solid var(--emerald);
        padding-left: 0.9rem;
        margin: 0.75rem 0;
        color: var(--silver);
      }
    </style>

    <script type="application/ld+json">
      ${JSON.stringify(jsonLd)}
    </script>

    <div class="container" style="padding-top: 2.5rem; padding-bottom: 4rem;">
      <div style="text-align: center; margin-bottom: 3rem;">
        <div style="display: inline-flex; align-items: center; gap: 0.4rem; background: var(--emerald-subtle); border: 1px solid rgba(34, 197, 94, 0.35); color: var(--emerald); font-size: 0.8rem; font-weight: 700; letter-spacing: 0.06em; padding: 0.35rem 1rem; border-radius: 9999px; margin-bottom: 1.25rem; text-transform: uppercase;">
          <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.5"><polyline points="20 6 9 17 4 12"/></svg>
          Official Release Log &amp; Verified Downloads
        </div>
        <h1 style="font-size: clamp(2.2rem, 5vw, 3.2rem); font-weight: 800; letter-spacing: -0.03em; color: var(--white); margin-bottom: 0.75rem;">
          Closr Version History
        </h1>
        <p style="font-size: 1.1rem; color: var(--silver); max-width: 680px; margin: 0 auto; line-height: 1.6;">
          Browse changelogs, audit cryptographic SHA-256 digests, and download verified binaries across all Windows and Android releases.
        </p>
      </div>

      <!-- Filter Controls Bar -->
      <div style="display: flex; align-items: center; justify-content: space-between; flex-wrap: wrap; gap: 1rem; background: var(--card); border: 1px solid var(--border); border-radius: 12px; padding: 0.85rem 1.25rem; margin-bottom: 2.5rem;">
        <div style="display: flex; gap: 0.5rem;" role="tablist" aria-label="Platform Filter">
          <button class="filter-tab active" onclick="filterPlatform('all')" style="background: var(--card-elevated); border: 1px solid var(--border); color: var(--white); padding: 0.45rem 1rem; border-radius: 8px; font-size: 0.85rem; font-weight: 600; cursor: pointer;">All Releases</button>
        </div>
        <div style="display: flex; align-items: center; gap: 1rem; font-size: 0.85rem; color: var(--silver);">
          <a href="/releases.atom" style="display: inline-flex; align-items: center; gap: 0.35rem; color: var(--amber); text-decoration: none;">
            <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M4 11a9 9 0 0 1 9 9"/><path d="M4 4a16 16 0 0 1 16 16"/><circle cx="5" cy="19" r="1"/></svg>
            <span>Atom Feed</span>
          </a>
        </div>
      </div>

      <!-- Release List -->
      <div id="releases-list">
        ${releasesCardsHtml}
      </div>
    </div>

    <script>
      function copySha(btn) {
        const hash = btn.getAttribute('data-sha');
        if (!hash) return;
        navigator.clipboard.writeText(hash).then(() => {
          const span = btn.querySelector('span');
          if (span) {
            const old = span.textContent;
            span.textContent = 'Copied!';
            btn.style.color = 'var(--emerald)';
            setTimeout(() => {
              span.textContent = old;
              btn.style.color = '';
            }, 1800);
          }
        });
      }
    </script>
  `;
}
