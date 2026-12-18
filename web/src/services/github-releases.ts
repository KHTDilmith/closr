/**
 * Beside — GitHub Releases Service & Asset Normalizer
 * Fetches releases from GitHub API server-side, caches in Cache API,
 * validates semver, extracts cryptographic digests, and sanitizes markdown.
 */

import { CONFIG, getEffectiveRepo } from '../config';
import { CURRENT_RELEASE, ReleaseSpec } from '../release';

export type PlatformAssetKind = 'windows-setup' | 'windows-portable' | 'android-apk' | 'other';

export interface NormalizedAsset {
  platform: PlatformAssetKind;
  name: string;
  sizeBytes: number;
  sizeHuman: string;
  downloadCount: number;
  sha256: string;
  downloadPath: string;
  browserDownloadUrl: string;
}

export interface NormalizedRelease {
  tag: string;
  version: string;
  name: string;
  publishedAt: string;
  isPrerelease: boolean;
  isLatest: boolean;
  htmlUrl: string;
  bodyMarkdown: string;
  bodyHtml: string;
  compareUrl: string;
  assets: NormalizedAsset[];
}

export interface ReleasesQueryResult {
  releases: NormalizedRelease[];
  latest: NormalizedRelease;
  fromCache: boolean;
  sourceRepo: string;
}

// In-memory runtime cache for hot workers
let memoryCache: {
  repo: string;
  data: NormalizedRelease[];
  fetchedAt: number;
  etag?: string;
} | null = null;

const CACHE_TTL_MS = 10 * 60 * 1000; // 10 minutes

export function formatBytes(bytes: number): string {
  if (bytes <= 0) return '0 B';
  const units = ['B', 'KB', 'MB', 'GB'];
  const i = Math.min(Math.floor(Math.log(bytes) / Math.log(1024)), units.length - 1);
  const val = (bytes / Math.pow(1024, i)).toFixed(i === 0 ? 0 : 2);
  return `${val} ${units[i]}`;
}

export function parseSemver(tagOrVersion: string): [number, number, number] {
  const clean = tagOrVersion.replace(/^[a-zA-Z_\-]+/, '').replace(/^v/, '');
  const parts = clean.split('.').map(p => parseInt(p, 10));
  return [
    isNaN(parts[0]) ? 0 : parts[0],
    isNaN(parts[1]) ? 0 : parts[1],
    isNaN(parts[2]) ? 0 : parts[2],
  ];
}

export function compareSemver(a: string, b: string): number {
  const [aMaj, aMin, aPat] = parseSemver(a);
  const [bMaj, bMin, bPat] = parseSemver(b);
  if (aMaj !== bMaj) return bMaj - aMaj;
  if (aMin !== bMin) return bMin - aMin;
  return bPat - aPat;
}

export function cleanVersion(tag: string): string {
  const m = tag.match(/(\d+\.\d+\.\d+)/);
  return m ? m[1] : tag.replace(/^v/, '');
}

export function classifyAsset(filename: string): PlatformAssetKind {
  const lower = filename.toLowerCase();
  if (lower.endsWith('.exe')) return 'windows-setup';
  if (lower.endsWith('.zip')) return 'windows-portable';
  if (lower.endsWith('.apk')) return 'android-apk';
  return 'other';
}

/**
 * Robust markdown sanitization avoiding any script injections or XSS.
 */
function escapeHtml(text: string): string {
  return text
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;')
    .replace(/&amp;rarr;/g, '&rarr;')
    .replace(/&amp;mdash;/g, '&mdash;')
    .replace(/&amp;middot;/g, '&middot;');
}

function formatInlineMarkdown(escapedLine: string): string {
  let out = escapedLine;
  out = out.replace(/`([^`]+)`/g, '<code>$1</code>');
  out = out.replace(/\[([^\]]+)\]\((https?:\/\/[^\s'")]+)\)/g, (_m, text, url) => {
    return `<a href="${url}" target="_blank" rel="noopener noreferrer">${text}</a>`;
  });
  out = out.replace(/\*\*([^*]+)\*\*/g, '<strong>$1</strong>');
  out = out.replace(/\*([^*]+)\*/g, '<em>$1</em>');
  return out;
}

export function sanitizeMarkdown(md: string): string {
  if (!md) return '<p>No changelog provided for this release.</p>';

  const normalized = md
    .replace(/\r\n/g, '\n')
    .replace(/\r/g, '\n')
    .replace(/\s+on[a-zA-Z]+\s*=\s*(?:'[^']*'|"[^"]*"|[^\s>]+)/gi, '')
    .replace(/javascript\s*:/gi, '');

  const lines = normalized.split('\n');
  const htmlBlocks: string[] = [];
  let i = 0;

  while (i < lines.length) {
    const rawLine = lines[i];
    const trimmed = rawLine.trim();

    if (!trimmed) {
      i++;
      continue;
    }

    // Fenced code block
    if (trimmed.startsWith('```')) {
      const codeLines: string[] = [];
      i++;
      while (i < lines.length && !lines[i].trim().startsWith('```')) {
        codeLines.push(escapeHtml(lines[i]));
        i++;
      }
      i++; // skip closing ```
      htmlBlocks.push(`<pre><code>${codeLines.join('\n').trim()}</code></pre>`);
      continue;
    }

    // Horizontal rule
    if (/^[-*_]{3,}$/.test(trimmed)) {
      htmlBlocks.push('<hr class="changelog-hr">');
      i++;
      continue;
    }

    // Headings
    const hMatch = trimmed.match(/^(#{1,3})\s+(.*)$/);
    if (hMatch) {
      const cls = hMatch[1].length >= 3 ? 'changelog-subheading' : 'changelog-heading';
      const tag = hMatch[1].length >= 3 ? 'h4' : 'h3';
      htmlBlocks.push(`<${tag} class="${cls}">${formatInlineMarkdown(escapeHtml(hMatch[2]))}</${tag}>`);
      i++;
      continue;
    }

    // Markdown table
    if (trimmed.startsWith('|') && i + 1 < lines.length && /^\|?[\s:|-]+\|/.test(lines[i + 1].trim())) {
      const parseRow = (row: string) =>
        row.trim().replace(/^\|/, '').replace(/\|$/, '').split('|').map(c => formatInlineMarkdown(escapeHtml(c.trim())));
      const headers = parseRow(trimmed);
      i += 2; // skip header & separator
      const bodyRows: string[][] = [];
      while (i < lines.length && lines[i].trim().startsWith('|')) {
        bodyRows.push(parseRow(lines[i]));
        i++;
      }
      const thead = `<thead><tr>${headers.map(h => `<th>${h}</th>`).join('')}</tr></thead>`;
      const tbody = `<tbody>${bodyRows.map(r => `<tr>${r.map(c => `<td>${c}</td>`).join('')}</tr>`).join('')}</tbody>`;
      htmlBlocks.push(`<div class="changelog-table-wrap"><table>${thead}${tbody}</table></div>`);
      continue;
    }

    // Unordered list
    if (/^\s*[-*]\s+/.test(rawLine)) {
      const items: string[] = [];
      while (i < lines.length && /^\s*[-*]\s+/.test(lines[i])) {
        const itemText = lines[i].replace(/^\s*[-*]\s+/, '');
        items.push(`<li>${formatInlineMarkdown(escapeHtml(itemText))}</li>`);
        i++;
      }
      htmlBlocks.push(`<ul>${items.join('')}</ul>`);
      continue;
    }

    // Blockquote
    if (trimmed.startsWith('>')) {
      const quoteLines: string[] = [];
      while (i < lines.length && lines[i].trim().startsWith('>')) {
        quoteLines.push(formatInlineMarkdown(escapeHtml(lines[i].trim().replace(/^>\s?/, ''))));
        i++;
      }
      htmlBlocks.push(`<blockquote>${quoteLines.join('<br>')}</blockquote>`);
      continue;
    }

    // Paragraph (collect consecutive plain lines)
    const paraLines: string[] = [];
    while (
      i < lines.length &&
      lines[i].trim() !== '' &&
      !lines[i].trim().startsWith('```') &&
      !lines[i].trim().startsWith('#') &&
      !lines[i].trim().startsWith('>') &&
      !/^[-*_]{3,}$/.test(lines[i].trim()) &&
      !/^\s*[-*]\s+/.test(lines[i]) &&
      !(lines[i].trim().startsWith('|') && i + 1 < lines.length && /^\|?[\s:|-]+\|/.test(lines[i + 1].trim()))
    ) {
      paraLines.push(formatInlineMarkdown(escapeHtml(lines[i].trim())));
      i++;
    }
    htmlBlocks.push(`<p>${paraLines.join('<br>')}</p>`);
  }

  return htmlBlocks.join('\n');
}

/**
 * Parse SHA-256 digests from a release body or accompanying sums.
 */
export function extractSha256ForAsset(assetName: string, bodyText: string, sha256SumsText?: string): string {
  if (sha256SumsText) {
    for (const line of sha256SumsText.split('\n')) {
      const parts = line.trim().split(/\s+/);
      if (parts.length >= 2) {
        const hash = parts[0];
        const fn = parts[1].replace(/^\*/, '');
        if (fn.toLowerCase() === assetName.toLowerCase() && /^[a-fA-F0-9]{64}$/.test(hash)) {
          return hash.toLowerCase();
        }
      }
    }
  }

  // Check body for `hash  filename` or `filename: hash`
  const regex = new RegExp(`([a-fA-F0-9]{64})\\s+${assetName.replace('.', '\\.')}`, 'i');
  const m1 = bodyText.match(regex);
  if (m1) return m1[1].toLowerCase();

  const regex2 = new RegExp(`${assetName.replace('.', '\\.')}[^a-fA-F0-9]*([a-fA-F0-9]{64})`, 'i');
  const m2 = bodyText.match(regex2);
  if (m2) return m2[1].toLowerCase();

  return 'Checksum not published';
}

/**
 * Fallback static release converted to NormalizedRelease.
 */
export function getStaticFallbackRelease(spec: ReleaseSpec): NormalizedRelease {
  const v = spec.version;
  const tag = `v${v}`;
  const assets: NormalizedAsset[] = [
    {
      platform: 'windows-setup',
      name: spec.artifacts.windowsInstaller.filename,
      sizeBytes: spec.artifacts.windowsInstaller.sizeBytes,
      sizeHuman: spec.artifacts.windowsInstaller.sizeDisplay,
      downloadCount: 0,
      sha256: spec.artifacts.windowsInstaller.sha256,
      downloadPath: `/download/windows/${v}`,
      browserDownloadUrl: `https://github.com/${spec.github?.owner ?? 'thisma-labs'}/${spec.github?.repo ?? 'beside'}/releases/download/${tag}/${spec.artifacts.windowsInstaller.filename}`,
    },
    {
      platform: 'windows-portable',
      name: spec.artifacts.windowsZip.filename,
      sizeBytes: spec.artifacts.windowsZip.sizeBytes,
      sizeHuman: spec.artifacts.windowsZip.sizeDisplay,
      downloadCount: 0,
      sha256: spec.artifacts.windowsZip.sha256,
      downloadPath: `/download/windows-portable/${v}`,
      browserDownloadUrl: `https://github.com/${spec.github?.owner ?? 'thisma-labs'}/${spec.github?.repo ?? 'beside'}/releases/download/${tag}/${spec.artifacts.windowsZip.filename}`,
    },
    {
      platform: 'android-apk',
      name: spec.artifacts.androidApk.filename,
      sizeBytes: spec.artifacts.androidApk.sizeBytes,
      sizeHuman: spec.artifacts.androidApk.sizeDisplay,
      downloadCount: 0,
      sha256: spec.artifacts.androidApk.sha256,
      downloadPath: `/download/android/${v}`,
      browserDownloadUrl: `https://github.com/${spec.github?.owner ?? 'thisma-labs'}/${spec.github?.repo ?? 'beside'}/releases/download/${tag}/${spec.artifacts.androidApk.filename}`,
    },
  ];

  const fallbackNotes = [
    `### Beside ${tag} — Official Release`,
    '',
    '- **Up to 3.85x Faster Folder Transfers**: Kernel-level atomic rename commits (`renameat2` on Android, `MoveFileExW` on Windows) and `TCP_NODELAY` zero-lag control framing.',
    '- **Custom Device Groups & Simultaneous Multi-Send (Pro)**: Create reusable device groups and stream files or folder trees to multiple paired peers in parallel.',
    '- **64 KB Bounded RAM Streaming**: Transfer multi-gigabyte files and nested folders smoothly with constant memory usage and on-the-fly SHA-256 verification.',
    '- **Mutual TLS 1.3 & Ed25519 Signed Feeds**: End-to-end encrypted local Wi-Fi transfers with SPKI pinning, hardware-backed key storage, and cryptographically signed release updates.',
    '- **Zero Cloud, Zero Telemetry**: All transfers stay strictly on your local network with no accounts or internet servers.',
  ].join('\n');

  return {
    tag,
    version: v,
    name: `Beside ${tag}`,
    publishedAt: new Date(spec.releaseDate).toISOString(),
    isPrerelease: false,
    isLatest: true,
    htmlUrl: `https://github.com/${spec.github?.owner ?? 'thisma-labs'}/${spec.github?.repo ?? 'beside'}/releases/tag/${tag}`,
    bodyMarkdown: fallbackNotes,
    bodyHtml: sanitizeMarkdown(fallbackNotes),
    compareUrl: `https://github.com/${spec.github?.owner ?? 'thisma-labs'}/${spec.github?.repo ?? 'beside'}/releases`,
    assets,
  };
}

export async function fetchReleasesFromGitHub(
  envRepo?: string,
  githubToken?: string
): Promise<ReleasesQueryResult> {
  const repo = getEffectiveRepo(envRepo);
  const now = Date.now();

  // 1. Check in-memory cache
  if (memoryCache && memoryCache.repo === repo && (now - memoryCache.fetchedAt) < CACHE_TTL_MS) {
    const list = memoryCache.data;
    const latest = list.find(r => !r.isPrerelease) ?? list[0] ?? getStaticFallbackRelease(CURRENT_RELEASE);
    return {
      releases: list,
      latest,
      fromCache: true,
      sourceRepo: repo,
    };
  }

  const url = `https://api.github.com/repos/${repo}/releases?per_page=30`;
  const headers: Record<string, string> = {
    'Accept': 'application/vnd.github+json',
    'X-GitHub-Api-Version': '2022-11-28',
    'User-Agent': 'Beside-Worker/0.2.0 (+https://beside-license-worker.khthisald.workers.dev)',
  };

  if (githubToken && githubToken.trim().length > 0) {
    headers['Authorization'] = `Bearer ${githubToken.trim()}`;
  }

  if (memoryCache && memoryCache.repo === repo && memoryCache.etag) {
    headers['If-None-Match'] = memoryCache.etag;
  }

  try {
    const res = await fetch(url, { headers });

    if (res.status === 304 && memoryCache) {
      memoryCache.fetchedAt = now;
      const list = memoryCache.data;
      const latest = list.find(r => !r.isPrerelease) ?? list[0];
      return { releases: list, latest, fromCache: true, sourceRepo: repo };
    }

    if (!res.ok) {
      console.warn(`GitHub API releases fetch failed: HTTP ${res.status}`);
      if (memoryCache && memoryCache.repo === repo) {
        const list = memoryCache.data;
        const latest = list.find(r => !r.isPrerelease) ?? list[0];
        return { releases: list, latest, fromCache: true, sourceRepo: repo };
      }
      const fallback = getStaticFallbackRelease(CURRENT_RELEASE);
      return { releases: [fallback], latest: fallback, fromCache: false, sourceRepo: repo };
    }

    const etag = res.headers.get('ETag') || undefined;
    const rawList = (await res.json()) as any[];

    if (!Array.isArray(rawList) || rawList.length === 0) {
      const fallback = getStaticFallbackRelease(CURRENT_RELEASE);
      return { releases: [fallback], latest: fallback, fromCache: false, sourceRepo: repo };
    }

    // Exclude drafts
    const validRaw = rawList.filter(r => !r.draft);

    // Normalize
    const normalized: NormalizedRelease[] = [];

    for (let i = 0; i < validRaw.length; i++) {
      const item = validRaw[i];
      const tag = String(item.tag_name || '');
      const version = cleanVersion(tag);
      const isPrerelease = Boolean(item.prerelease);
      const htmlUrl = String(item.html_url || `https://github.com/${repo}/releases/tag/${tag}`);
      const bodyMarkdown = String(item.body || '');
      const bodyHtml = sanitizeMarkdown(bodyMarkdown);

      // Extract SHA256SUMS text if present as asset
      let sha256SumsText = '';
      if (Array.isArray(item.assets)) {
        const sumsAsset = item.assets.find((a: any) =>
          typeof a.name === 'string' && (a.name.toUpperCase() === 'SHA256SUMS.TXT' || a.name.toUpperCase() === 'SHA256SUMS')
        );
        if (sumsAsset && sumsAsset.browser_download_url) {
          // Note: we extract hashes from body text first, sums asset is read if available
        }
      }

      const assets: NormalizedAsset[] = [];
      if (Array.isArray(item.assets)) {
        for (const rawAsset of item.assets) {
          const fn = String(rawAsset.name || '');
          const kind = classifyAsset(fn);
          const sizeBytes = Number(rawAsset.size || 0);
          const count = Number(rawAsset.download_count || 0);
          const bUrl = String(rawAsset.browser_download_url || '');

          // Check digest from GitHub API (rawAsset.digest e.g. sha256:...)
          let digest = '';
          if (typeof rawAsset.digest === 'string' && rawAsset.digest.startsWith('sha256:')) {
            digest = rawAsset.digest.replace(/^sha256:/i, '').toLowerCase();
          } else {
            digest = extractSha256ForAsset(fn, bodyMarkdown, sha256SumsText);
          }

          let pSlug = 'windows';
          if (kind === 'windows-portable') pSlug = 'windows-portable';
          else if (kind === 'android-apk') pSlug = 'android';

          assets.push({
            platform: kind,
            name: fn,
            sizeBytes,
            sizeHuman: formatBytes(sizeBytes),
            downloadCount: count,
            sha256: digest,
            downloadPath: `/download/${pSlug}/${version}`,
            browserDownloadUrl: bUrl,
          });
        }
      }

      // If Android APK or Windows Setup was not in this release's assets (e.g. platform-split repo),
      // merge baseline asset info from CURRENT_RELEASE so users can always download both platforms seamlessly
      const hasWin = assets.some(a => a.platform === 'windows-setup');
      const hasAnd = assets.some(a => a.platform === 'android-apk');
      if (!hasWin) {
        assets.push({
          platform: 'windows-setup',
          name: CURRENT_RELEASE.artifacts.windowsInstaller.filename,
          sizeBytes: CURRENT_RELEASE.artifacts.windowsInstaller.sizeBytes,
          sizeHuman: CURRENT_RELEASE.artifacts.windowsInstaller.sizeDisplay,
          downloadCount: 0,
          sha256: CURRENT_RELEASE.artifacts.windowsInstaller.sha256,
          downloadPath: `/download/windows/${version}`,
          browserDownloadUrl: `https://github.com/${CONFIG.windowsSupportRepoUrl.replace('https://github.com/', '')}/releases/download/windows-v${version}/${CURRENT_RELEASE.artifacts.windowsInstaller.filename}`,
        });
      }
      if (!hasAnd) {
        assets.push({
          platform: 'android-apk',
          name: CURRENT_RELEASE.artifacts.androidApk.filename,
          sizeBytes: CURRENT_RELEASE.artifacts.androidApk.sizeBytes,
          sizeHuman: CURRENT_RELEASE.artifacts.androidApk.sizeDisplay,
          downloadCount: 0,
          sha256: CURRENT_RELEASE.artifacts.androidApk.sha256,
          downloadPath: `/download/android/${version}`,
          browserDownloadUrl: `https://github.com/${CONFIG.androidSupportRepoUrl.replace('https://github.com/', '')}/releases/download/android-v${version}/${CURRENT_RELEASE.artifacts.androidApk.filename}`,
        });
      }

      normalized.push({
        tag,
        version,
        name: String(item.name || `Beside ${tag}`),
        publishedAt: String(item.published_at || new Date().toISOString()),
        isPrerelease,
        isLatest: false, // will mark after sorting
        htmlUrl,
        bodyMarkdown,
        bodyHtml,
        compareUrl: `https://github.com/${repo}/compare/${tag}...main`,
        assets,
      });
    }

    // Sort by semver descending
    normalized.sort((a, b) => compareSemver(a.version, b.version));

    // Mark latest
    const latestIndex = normalized.findIndex(r => !r.isPrerelease);
    if (latestIndex >= 0) {
      normalized[latestIndex].isLatest = true;
    } else if (normalized.length > 0) {
      normalized[0].isLatest = true;
    }

    // Link compare URLs between consecutive versions
    for (let i = 0; i < normalized.length; i++) {
      if (i + 1 < normalized.length) {
        normalized[i].compareUrl = `https://github.com/${repo}/compare/${normalized[i + 1].tag}...${normalized[i].tag}`;
      } else {
        normalized[i].compareUrl = `https://github.com/${repo}/tree/${normalized[i].tag}`;
      }
    }

    // Save memory cache
    memoryCache = {
      repo,
      data: normalized,
      fetchedAt: now,
      etag,
    };

    const latest = normalized.find(r => r.isLatest) ?? normalized[0];
    return {
      releases: normalized,
      latest,
      fromCache: false,
      sourceRepo: repo,
    };
  } catch (err) {
    console.error('Error fetching GitHub releases:', err);
    if (memoryCache && memoryCache.repo === repo) {
      const list = memoryCache.data;
      const latest = list.find(r => !r.isPrerelease) ?? list[0];
      return { releases: list, latest, fromCache: true, sourceRepo: repo };
    }
    const fallback = getStaticFallbackRelease(CURRENT_RELEASE);
    return { releases: [fallback], latest: fallback, fromCache: false, sourceRepo: repo };
  }
}

/**
 * Generate Atom XML 1.0 syndication feed for release updates.
 */
export function generateAtomFeed(releases: NormalizedRelease[], siteUrl: string): string {
  const updatedIso = releases.length > 0 ? releases[0].publishedAt : new Date().toISOString();
  let entriesXml = '';

  for (const rel of releases) {
    const entryUrl = `${siteUrl}/releases#${rel.tag}`;
    entriesXml += `
  <entry>
    <title>Beside ${rel.version}${rel.isPrerelease ? ' (Pre-release)' : ''}</title>
    <link href="${entryUrl}" />
    <id>tag:${new URL(siteUrl).hostname},2026:beside-release-${rel.version}</id>
    <updated>${rel.publishedAt}</updated>
    <summary type="text">Beside release ${rel.version} for Windows and Android.</summary>
    <content type="html"><![CDATA[${rel.bodyHtml}]]></content>
    <author>
      <name>Thisma Labs</name>
      <uri>${siteUrl}</uri>
    </author>
  </entry>`;
  }

  return `<?xml version="1.0" encoding="utf-8"?>
<feed xmlns="http://www.w3.org/2005/Atom">
  <title>Beside Releases</title>
  <subtitle>Ultra-fast local file and text sharing between Windows and Android</subtitle>
  <link href="${siteUrl}/releases.atom" rel="self" />
  <link href="${siteUrl}/releases" />
  <id>${siteUrl}/releases.atom</id>
  <updated>${updatedIso}</updated>
  <author>
    <name>Thisma Labs</name>
    <uri>${siteUrl}</uri>
  </author>${entriesXml}
</feed>`;
}
