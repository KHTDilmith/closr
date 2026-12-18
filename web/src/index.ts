/**
 * Beside Pro — Cloudflare Worker + D1 Ed25519 License Activation Server
 *
 * Security & Anti-Copy Architecture:
 * 1. Holds the vendor Ed25519 32-byte private seed in Cloudflare Worker Secrets
 *    (`VENDOR_PRIVATE_KEY_SEED_HEX`). The app only embeds the 32-byte public key.
 * 2. Binds every issued `ProLicenseCert` to the requesting device's hardware
 *    SPKI SHA-256 fingerprint (`device_fingerprint`).
 * 3. Canonical signed payload matches `core/src/identity/license.rs`:
 *    `BESIDE-LICENSE-v1:${license_id}:${device_fingerprint}:${tier}:${issued_at}:${expires_at ?? 0}`
 * 4. Enforces per-license device activation limits (`max_devices`, default 3)
 *    in Cloudflare D1 (`device_activations` table).
 * 5. Supports direct keys (`BESIDE-PRO-...`) as well as automatic Gumroad and
 *    Lemon Squeezy storefront license verification.
 */

import { CURRENT_RELEASE } from './release';
import {
  ADMIN_LICENSE_SOURCES,
  bytesToHex,
  checkRateLimit,
  constantTimeEqual,
  createPortalSessionCookie,
  csvEscape,
  getClientIp,
  hexToBytes,
  isValidEmail,
  maskFingerprint,
  normalizeDeviceName,
  normalizeDeviceType,
  normalizeLicenseKey,
  parseMaxDevices,
  verifyPortalSessionCookie,
} from './security';
import { fetchReleasesFromGitHub, generateAtomFeed, NormalizedRelease } from './services/github-releases';
import { renderReleasesPage } from './templates/releases';
import { renderSourceForgeChooserPage } from './templates/sourceforge';
import { CONFIG } from './config';
import { THISMA_MARK_BASE64, BESIDE_HERO_BASE64, LAPTOP_HERO_BASE64, PHONE_HERO_BASE64, TRANSFER_DUO_BASE64, CHAT_DUO_BASE64, SECURITY_DUO_BASE64, TRUST_DUO_BASE64, BESIDE_MATRIX_BASE64, BESIDE_LOGO_SVG, WINDOWS_MAIN_BASE64, WINDOWS_PAIRING_BASE64, WINDOWS_TRANSFER_BASE64, GUMROAD_LOGO_BASE64, ITCHIO_LOGO_BASE64, SOURCEFORGE_LOGO_BASE64, BESIDE_HERO_LIGHT_BASE64, LAPTOP_HERO_LIGHT_BASE64, PHONE_HERO_LIGHT_BASE64, TRANSFER_LIGHT_BASE64, CHAT_LIGHT_BASE64, SECURITY_LIGHT_BASE64, TRUST_LIGHT_BASE64 } from './templates/assets';
import { renderLayout } from './templates/layout';
import { renderHomePage } from './templates/home';
import { renderPrivacyPage } from './templates/privacy';
import { renderStorePrivacyPage } from './templates/privacy-store';
import { renderTermsPage } from './templates/terms';
import { renderRefundsPage } from './templates/refunds';
import { renderSecurityPage } from './templates/security';
import { renderDevicesPage } from './templates/devices';
import { renderSupportLandingPage, renderDesktopSupportPage, renderMobileSupportPage } from './templates/support';

export interface Env {
  DB: D1Database;
  VENDOR_PRIVATE_KEY_SEED_HEX: string;
  ADMIN_API_TOKEN?: string;
  GITHUB_REPO?: string;
  GITHUB_TOKEN?: string;
  GUMROAD_PRODUCT_ID?: string;
  GUMROAD_PRODUCT_PERMALINK?: string;
  GUMROAD_STORE_URL?: string;
  GUMROAD_WEBHOOK_SECRET?: string;
  LEMONSQUEEZY_STORE_URL?: string;
  ITCH_STORE_URL?: string;
  SOURCEFORGE_URL?: string;
  SOURCEFORGE_WINDOWS_URL?: string;
  SOURCEFORGE_ANDROID_URL?: string;
  WINDOWS_DOWNLOAD_URL?: string;
  ANDROID_DOWNLOAD_URL?: string;
  GITHUB_RELEASE_URL?: string;
  RELEASES_STATIC_BASE_URL?: string;
  RELEASES_WINDOWS_STATIC_BASE_URL?: string;
  RELEASES_ANDROID_STATIC_BASE_URL?: string;
}

interface LicenseRow {
  license_key: string;
  license_id: string;
  customer_email: string | null;
  tier: string;
  max_devices: number;
  revoked: number;
  expires_at: number | null;
  source: string;
  created_at: number;
  last_gumroad_verified_at?: number | null;
  reclaim_count?: number;
  reclaim_window_start?: number | null;
  organization?: string | null;
}

interface DeviceActivationRow {
  id: number;
  license_key: string;
  device_fingerprint: string;
  device_name: string;
  device_type: string;
  activated_at: number;
  last_seen_at?: number | null;
}

interface ProLicenseCert {
  license_id: string;
  device_fingerprint: string;
  tier: string;
  issued_at: number;
  expires_at: number | null;
  signature_hex: string;
}

interface ReviewRow {
  id: number;
  rating: number;
  sentiment: string;
  review_text: string | null;
  author_name: string | null;
  platform: string;
  app_version: string;
  allow_website_display: number;
  is_approved: number;
  created_at: number;
}





const CORS_HEADERS: Record<string, string> = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Methods': 'GET, POST, OPTIONS',
  'Access-Control-Allow-Headers': 'Content-Type, Authorization',
};

function jsonResponse(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      'Content-Type': 'application/json',
      'X-Content-Type-Options': 'nosniff',
      ...CORS_HEADERS,
    },
  });
}

function htmlResponse(html: string): Response {
  return new Response(html, {
    headers: {
      'Content-Type': 'text/html; charset=utf-8',
      'Cache-Control': 'public, max-age=300',
      'X-Content-Type-Options': 'nosniff',
      'X-Frame-Options': 'DENY',
      'Referrer-Policy': 'strict-origin-when-cross-origin',
      'Permissions-Policy': 'camera=(), microphone=(), geolocation=(), interest-cohort=()',
      'Content-Security-Policy':
        "default-src 'self'; img-src 'self' data: https:; style-src 'self' 'unsafe-inline' https://fonts.googleapis.com; font-src 'self' https://fonts.gstatic.com; script-src 'self' 'unsafe-inline'; frame-ancestors 'none'; base-uri 'self'",
    },
  });
}

/**
 * Proxies platform-specific release metadata at request time with short edge cache TTL
 * and stale-if-error fallback, so publishing never requires redeploying the Worker.
 */
async function proxyReleaseFeed(
  request: Request,
  platform: string,
  filename: 'latest.json' | 'history.json',
  env: Env,
): Promise<Response> {
  const allowedPlatforms = ['windows', 'android'];
  if (!allowedPlatforms.includes(platform)) {
    return jsonResponse({ error: `Unsupported platform '${platform}'. Supported platforms: windows, android` }, 400);
  }

  // Base URL maps to each platform's independent support repository on GitHub Pages.
  let baseUrl: string;
  if (platform === 'windows') {
    baseUrl = env.RELEASES_WINDOWS_STATIC_BASE_URL ?? env.RELEASES_STATIC_BASE_URL ?? 'https://thisma-labs.github.io/beside-windows-support';
  } else {
    baseUrl = env.RELEASES_ANDROID_STATIC_BASE_URL ?? env.RELEASES_STATIC_BASE_URL ?? 'https://thisma-labs.github.io/beside-android-support';
  }
  const upstreamUrl = `${baseUrl.replace(/\/+$/, '')}/releases/${platform}/${filename}`;

  const headers = new Headers();
  headers.set('User-Agent', 'Beside-Worker-Proxy/1.0');
  headers.set('Accept', 'application/json');
  const ifNoneMatch = request.headers.get('If-None-Match');
  if (ifNoneMatch) {
    headers.set('If-None-Match', ifNoneMatch);
  }

  try {
    const fetchOptions: RequestInit & { cf?: any } = {
      method: 'GET',
      headers,
    };
    fetchOptions.cf = {
      cacheTtl: 300,
      cacheEverything: true,
    };

    const upstreamRes = await fetch(upstreamUrl, fetchOptions);

    if (upstreamRes.status === 304) {
      return new Response(null, {
        status: 304,
        headers: {
          'Cache-Control': 'public, max-age=300, stale-while-revalidate=600, stale-if-error=86400',
          'ETag': upstreamRes.headers.get('ETag') || (ifNoneMatch ?? ''),
          ...CORS_HEADERS,
        },
      });
    }

    if (!upstreamRes.ok) {
      return jsonResponse(
        { error: `Upstream feed returned status ${upstreamRes.status}`, platform, file: filename },
        upstreamRes.status >= 500 ? 502 : upstreamRes.status,
      );
    }

    const data = await upstreamRes.text();
    try {
      JSON.parse(data);
    } catch {
      return jsonResponse({ error: 'Upstream feed returned invalid JSON' }, 502);
    }

    const responseHeaders: Record<string, string> = {
      'Content-Type': 'application/json; charset=utf-8',
      'Cache-Control': 'public, max-age=300, stale-while-revalidate=600, stale-if-error=86400',
      'X-Content-Type-Options': 'nosniff',
      ...CORS_HEADERS,
    };
    const etag = upstreamRes.headers.get('ETag');
    if (etag) {
      responseHeaders['ETag'] = etag;
    }

    return new Response(data, {
      status: 200,
      headers: responseHeaders,
    });
  } catch (err: any) {
    return jsonResponse(
      { error: 'Failed to fetch upstream release feed', details: err?.message || String(err) },
      502,
    );
  }
}




/**
 * Wraps a 32-byte raw Ed25519 private key seed into RFC 8410 PKCS#8 v1 DER
 * so WebCrypto `crypto.subtle.importKey('pkcs8', ...)` can import it directly.
 */
function wrapEd25519SeedToPkcs8(seed32: Uint8Array): Uint8Array<ArrayBuffer> {
  if (seed32.length !== 32) {
    throw new Error('Ed25519 seed must be 32 bytes');
  }
  // ASN.1 prefix: SEQUENCE (46 bytes) { INTEGER 0, SEQUENCE { OID 1.3.101.112 }, OCTET STRING (34 bytes) { OCTET STRING (32 bytes) } }
  const prefix = new Uint8Array([
    0x30, 0x2e, 0x02, 0x01, 0x00, 0x30, 0x05, 0x06, 0x03, 0x2b, 0x65, 0x70,
    0x04, 0x22, 0x04, 0x20,
  ]);
  const pkcs8 = new Uint8Array(prefix.length + 32);
  pkcs8.set(prefix, 0);
  pkcs8.set(seed32, prefix.length);
  return pkcs8;
}

async function signProLicenseCert(
  seedHex: string,
  licenseId: string,
  deviceFingerprint: string,
  tier: string,
  issuedAt: number,
  expiresAt: number | null,
): Promise<ProLicenseCert> {
  const seed = hexToBytes(seedHex);
  const pkcs8 = wrapEd25519SeedToPkcs8(seed);
  const privateKey = await crypto.subtle.importKey(
    'pkcs8',
    pkcs8,
    { name: 'Ed25519' },
    false,
    ['sign'],
  );

  const canonical = `BESIDE-LICENSE-v1:${licenseId}:${deviceFingerprint.toLowerCase()}:${tier}:${issuedAt}:${expiresAt ?? 0}`;
  const data = new TextEncoder().encode(canonical);
  const sigBuf = await crypto.subtle.sign('Ed25519', privateKey, data);

  return {
    license_id: licenseId,
    device_fingerprint: deviceFingerprint.toLowerCase(),
    tier,
    issued_at: issuedAt,
    expires_at: expiresAt,
    signature_hex: bytesToHex(new Uint8Array(sigBuf)),
  };
}




async function hashIp(ip: string): Promise<string> {
  const buf = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(ip));
  return bytesToHex(new Uint8Array(buf)).slice(0, 16);
}

async function logAuditEvent(
  env: Env,
  licenseKey: string,
  action: string,
  fingerprint: string | null,
  deviceName: string | null,
  ip: string,
): Promise<void> {
  try {
    const ipHash = await hashIp(ip);
    const now = Math.floor(Date.now() / 1000);
    await env.DB.prepare(
      `INSERT INTO activation_audit_log (license_key, action, device_fingerprint, device_name, ip_hash, created_at)
       VALUES (?1, ?2, ?3, ?4, ?5, ?6)`
    )
      .bind(licenseKey, action, fingerprint, deviceName, ipHash, now)
      .run();
  } catch (err) {
    console.error('Audit log write error:', err);
  }
}



interface GumroadVerificationResult {
  valid: boolean;
  refunded: boolean;
  licenseId?: string;
  email?: string | null;
  source: string;
  maxDevices: number;
}

async function verifyGumroadKey(
  licenseKey: string,
  env: Env,
): Promise<GumroadVerificationResult> {
  if (env.GUMROAD_PRODUCT_ID || env.GUMROAD_PRODUCT_PERMALINK) {
    try {
      const form = new URLSearchParams();
      if (env.GUMROAD_PRODUCT_ID) {
        form.set('product_id', env.GUMROAD_PRODUCT_ID);
      }
      if (env.GUMROAD_PRODUCT_PERMALINK) {
        form.set('product_permalink', env.GUMROAD_PRODUCT_PERMALINK);
      }
      form.set('license_key', licenseKey);
      form.set('increment_uses_count', 'false');

      const resp = await fetch('https://api.gumroad.com/v2/licenses/verify', {
        method: 'POST',
        headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
        body: form.toString(),
      });
      if (resp.ok) {
        const data = (await resp.json()) as {
          success?: boolean;
          purchase?: {
            id?: string;
            product_id?: string;
            email?: string;
            refunded?: boolean;
            chargebacked?: boolean;
            disputed?: boolean;
            test?: boolean;
          };
        };
        if (data.success && data.purchase) {
          // Reject keys belonging to different products
          if (env.GUMROAD_PRODUCT_ID && data.purchase.product_id && data.purchase.product_id !== env.GUMROAD_PRODUCT_ID) {
            return { valid: false, refunded: false, source: 'gumroad', maxDevices: 3 };
          }
          const isRevoked = !!(
            data.purchase.refunded ||
            data.purchase.chargebacked ||
            data.purchase.disputed
          );
          if (isRevoked) {
            return {
              valid: false,
              refunded: true,
              licenseId: `GUM-${data.purchase.id ?? licenseKey.slice(0, 8)}`,
              email: data.purchase.email ?? null,
              source: 'gumroad',
              maxDevices: 3,
            };
          }
          return {
            valid: true,
            refunded: false,
            licenseId: `GUM-${data.purchase.id ?? licenseKey.slice(0, 8)}`,
            email: data.purchase.email ?? null,
            source: 'gumroad',
            maxDevices: 3,
          };
        }
      }
    } catch (err) {
      console.error('Gumroad verify API exception:', err);
    }
  }
  return { valid: false, refunded: false, source: 'gumroad', maxDevices: 3 };
}

function generateLicenseKey(): string {
  const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  const rand = new Uint8Array(12);
  crypto.getRandomValues(rand);
  const chars = Array.from(rand).map((b) => alphabet[b % alphabet.length]);
  return `BESIDE-PRO-${chars.slice(0, 4).join('')}-${chars.slice(4, 8).join('')}-${chars.slice(8, 12).join('')}`;
}

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    if (request.method === 'OPTIONS') {
      return new Response(null, { status: 204, headers: CORS_HEADERS });
    }

    const url = new URL(request.url);

    const isGetOrHead = request.method === 'GET' || request.method === 'HEAD';

    // Health endpoint
    if (url.pathname === '/api/v1/health' && isGetOrHead) {
      return jsonResponse({
        status: 'ok',
        service: 'beside-license-worker',
        protocol: 'BESIDE-LICENSE-v1',
        version: CURRENT_RELEASE.version,
      });
    }

    // Architecture Note: Future Cloudflare KV Migration
    // -------------------------------------------------
    // Currently, release metadata is bundled at build time via release.ts (generated from release.json).
    // To decouple releases completely from worker deployments in the future:
    // 1. Bind a KV namespace in wrangler.toml: [[kv_namespaces]] binding = "RELEASES_KV", id = "..."
    // 2. In scripts/release.js finalize step: run `wrangler kv:key put --binding=RELEASES_KV "latest" --path=release.json`
    // 3. In this endpoint:
    //      const cached = await env.RELEASES_KV?.get('latest', 'json');
    //      return jsonResponse(cached ?? CURRENT_RELEASE);
    // This allows instant zero-downtime release metadata updates without redeploying Worker code.
    //
    // Platform-specific release metadata proxy endpoints
    // /api/v1/releases/:platform/:action -> releases/:platform/:action.json
    const releaseRouteMatch = url.pathname.match(/^\/api\/v1\/releases\/([^/]+)(?:\/([^/]+))?$/);
    if (releaseRouteMatch && isGetOrHead) {
      const platformParam = releaseRouteMatch[1]?.toLowerCase();
      const actionParam = (releaseRouteMatch[2] ?? 'latest').replace(/\.json$/, '').toLowerCase();

      const allowedPlatforms = ['windows', 'android'];
      if (!allowedPlatforms.includes(platformParam)) {
        return jsonResponse(
          { error: `Unsupported platform '${platformParam}'. Supported platforms: windows, android` },
          400,
        );
      }

      const allowedActions = ['latest', 'history'];
      if (!allowedActions.includes(actionParam)) {
        return jsonResponse(
          { error: `Unsupported action '${actionParam}'. Supported actions: latest, history` },
          400,
        );
      }

      const filename = actionParam === 'history' ? 'history.json' : 'latest.json';
      return proxyReleaseFeed(request, platformParam, filename, env);
    }

    // Releases API (JSON)
    if (url.pathname === '/api/releases' && isGetOrHead) {
      const releasesData = await fetchReleasesFromGitHub(env.GITHUB_REPO, env.GITHUB_TOKEN);
      const page = parseInt(url.searchParams.get('page') || '1', 10);
      const perPage = parseInt(url.searchParams.get('per_page') || '10', 10);
      const includePrereleases = url.searchParams.get('include_prereleases') === 'true';
      const platform = url.searchParams.get('platform') || 'all';

      let filtered = releasesData.releases;
      if (!includePrereleases) {
        filtered = filtered.filter(r => !r.isPrerelease);
      }
      if (platform !== 'all') {
        filtered = filtered.filter(r => r.assets.some(a => a.platform.includes(platform)));
      }

      const total = filtered.length;
      const startIndex = (page - 1) * perPage;
      const paginated = filtered.slice(startIndex, startIndex + perPage);

      return jsonResponse({
        releases: paginated,
        page,
        per_page: perPage,
        total,
        total_pages: Math.ceil(total / perPage),
        latest_version: releasesData.latest.version,
      });
    }

    // Latest release metadata endpoints
    if ((url.pathname === '/api/releases/latest' || url.pathname === '/latest.json' || url.pathname === '/api/v1/latest' || url.pathname === '/release.json') && isGetOrHead) {
      const releasesData = await fetchReleasesFromGitHub(env.GITHUB_REPO, env.GITHUB_TOKEN);
      return jsonResponse(releasesData.latest);
    }

    // Atom Syndication Feed
    if (url.pathname === '/releases.atom' && isGetOrHead) {
      const releasesData = await fetchReleasesFromGitHub(env.GITHUB_REPO, env.GITHUB_TOKEN);
      const atomXml = generateAtomFeed(releasesData.releases, CONFIG.siteUrl);
      return new Response(atomXml, {
        headers: {
          'Content-Type': 'application/atom+xml; charset=utf-8',
          'Cache-Control': 'public, max-age=600',
        },
      });
    }

    // Version History & Full Changelog Page
    if (url.pathname === '/releases' && isGetOrHead) {
      const releasesData = await fetchReleasesFromGitHub(env.GITHUB_REPO, env.GITHUB_TOKEN);
      const html = renderLayout(
        {
          title: 'Beside — Release History, Verified Downloads & Changelog',
          description: 'Official release log, changelogs, and SHA-256 cryptographic digests for Beside Windows and Android peer sharing.',
          canonicalPath: '/releases',
        },
        renderReleasesPage(releasesData.releases, releasesData.latest)
      );
      return htmlResponse(html);
    }

    // Technical SEO: robots.txt and sitemap.xml
    if (url.pathname === '/robots.txt' && isGetOrHead) {
      const robots = [
        'User-agent: *',
        'Allow: /',
        'Disallow: /api/',
        'Disallow: /assets/',
        'Sitemap: https://beside-license-worker.khthisald.workers.dev/sitemap.xml',
      ].join('\n');
      return new Response(robots, {
        headers: {
          'Content-Type': 'text/plain; charset=utf-8',
          'Cache-Control': 'public, max-age=86400',
        },
      });
    }

    if (url.pathname === '/sitemap.xml' && isGetOrHead) {
      const sitemap = `<?xml version="1.0" encoding="UTF-8"?>
<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
  <url>
    <loc>https://beside-license-worker.khthisald.workers.dev/</loc>
    <changefreq>weekly</changefreq>
    <priority>1.0</priority>
  </url>
  <url>
    <loc>https://beside-license-worker.khthisald.workers.dev/releases</loc>
    <changefreq>weekly</changefreq>
    <priority>0.9</priority>
  </url>
  <url>
    <loc>https://beside-license-worker.khthisald.workers.dev/download/sourceforge</loc>
    <changefreq>monthly</changefreq>
    <priority>0.6</priority>
  </url>
  <url>
    <loc>https://beside-license-worker.khthisald.workers.dev/privacy</loc>
    <changefreq>monthly</changefreq>
    <priority>0.5</priority>
  </url>
  <url>
    <loc>https://beside-license-worker.khthisald.workers.dev/terms</loc>
    <changefreq>monthly</changefreq>
    <priority>0.5</priority>
  </url>
  <url>
    <loc>https://beside-license-worker.khthisald.workers.dev/refunds</loc>
    <changefreq>monthly</changefreq>
    <priority>0.5</priority>
  </url>
  <url>
    <loc>https://beside-license-worker.khthisald.workers.dev/security</loc>
    <changefreq>monthly</changefreq>
    <priority>0.7</priority>
  </url>
  <url>
    <loc>https://beside-license-worker.khthisald.workers.dev/support</loc>
    <changefreq>weekly</changefreq>
    <priority>0.9</priority>
  </url>
  <url>
    <loc>https://beside-license-worker.khthisald.workers.dev/support/desktop</loc>
    <changefreq>weekly</changefreq>
    <priority>0.8</priority>
  </url>
  <url>
    <loc>https://beside-license-worker.khthisald.workers.dev/support/mobile</loc>
    <changefreq>weekly</changefreq>
    <priority>0.8</priority>
  </url>
</urlset>`;
      return new Response(sitemap, {
        headers: {
          'Content-Type': 'application/xml; charset=utf-8',
          'Cache-Control': 'public, max-age=86400',
        },
      });
    }

    // Dynamic Storefront & Download Redirects
    if (url.pathname === '/buy/gumroad' && isGetOrHead) {
      const target = env.GUMROAD_STORE_URL ?? CONFIG.gumroadStoreUrl;
      return Response.redirect(target, 302);
    }
    if (url.pathname === '/buy/lemonsqueezy' && isGetOrHead) {
      const target = env.LEMONSQUEEZY_STORE_URL ?? 'https://lemonsqueezy.com';
      return Response.redirect(target, 302);
    }
    if (url.pathname === '/buy/itch' && isGetOrHead) {
      const target = env.ITCH_STORE_URL ?? CONFIG.itchStoreUrl;
      return Response.redirect(target, 302);
    }

    // Dynamic & Backward-Compatible Download Routing
    const downloadMatch = url.pathname.match(/^\/download\/([^/]+)(?:\/([^/]+))?$/);
    if (downloadMatch && isGetOrHead) {
      const platformKey = downloadMatch[1]?.toLowerCase();
      const requestedVersion = downloadMatch[2];

      if (platformKey === 'sourceforge') {
        if (!requestedVersion) {
          return htmlResponse(renderLayout(
            {
              title: 'SourceForge Global CDN Mirrors — Beside',
              description: 'Official Beside download mirrors on SourceForge for Windows and Android.',
              canonicalPath: '/download/sourceforge',
            },
            renderSourceForgeChooserPage()
          ));
        } else if (requestedVersion === 'windows') {
          return Response.redirect(env.SOURCEFORGE_WINDOWS_URL ?? CONFIG.sourceforgeWindowsUrl, 302);
        } else if (requestedVersion === 'android') {
          return Response.redirect(env.SOURCEFORGE_ANDROID_URL ?? CONFIG.sourceforgeAndroidUrl, 302);
        }
      }

      const validPlatforms = ['windows', 'windows-setup', 'windows-portable', 'android'];
      if (validPlatforms.includes(platformKey)) {
        const releasesData = await fetchReleasesFromGitHub(env.GITHUB_REPO, env.GITHUB_TOKEN);

        let targetRelease: NormalizedRelease | undefined;
        if (requestedVersion) {
          targetRelease = releasesData.releases.find(r =>
            r.version === requestedVersion || r.tag === requestedVersion || r.tag === `v${requestedVersion}` || r.tag === `windows-v${requestedVersion}` || r.tag === `android-v${requestedVersion}`
          );
        } else {
          targetRelease = releasesData.latest;
        }

        if (targetRelease) {
          let kindToFind: string = 'windows-setup';
          if (platformKey === 'windows-portable') kindToFind = 'windows-portable';
          else if (platformKey === 'android') kindToFind = 'android-apk';

          const asset = targetRelease.assets.find(a => a.platform === kindToFind);
          if (asset && asset.browserDownloadUrl) {
            return Response.redirect(asset.browserDownloadUrl, 302);
          }
        }

        // Friendly 404 for missing version/asset
        const notFoundHtml = renderLayout(
          {
            title: 'Download Not Found — Beside',
            description: 'Requested release binary could not be found.',
            canonicalPath: url.pathname,
          },
          `
          <div class="container" style="text-align: center; padding: 5rem 1.25rem;">
            <h1 style="font-size: 2.2rem; font-weight: 800; color: var(--white); margin-bottom: 1rem;">Release Binary Not Found</h1>
            <p style="color: var(--silver); max-width: 540px; margin: 0 auto 2rem; line-height: 1.6;">
              The requested download for <code>${platformKey}</code> ${requestedVersion ? `(v${requestedVersion})` : ''} could not be located in our verified release repository.
            </p>
            <a href="/releases" class="btn btn-primary">Browse All Releases &rarr;</a>
          </div>
          `
        );
        return new Response(notFoundHtml, { status: 404, headers: { 'Content-Type': 'text/html; charset=utf-8' } });
      }
    }

    // Static Visual Assets
    if (url.pathname === '/assets/brand/thisma-mark.png' && isGetOrHead) {
      const binary = Uint8Array.from(atob(THISMA_MARK_BASE64), c => c.charCodeAt(0));
      return new Response(binary, {
        headers: { 'Content-Type': 'image/png', 'Cache-Control': 'public, max-age=86400, immutable' },
      });
    }
    if ((url.pathname === '/assets/beside-hero.png' || url.pathname === '/assets/beside-duo-hero.png') && isGetOrHead) {
      const binary = Uint8Array.from(atob(BESIDE_HERO_BASE64), c => c.charCodeAt(0));
      return new Response(binary, {
        headers: { 'Content-Type': 'image/png', 'Cache-Control': 'public, max-age=86400, immutable' },
      });
    }
    if ((url.pathname === '/assets/beside-duo-hero-light.png' || url.pathname === '/assets/beside-hero-light.png') && isGetOrHead) {
      const binary = Uint8Array.from(atob(BESIDE_HERO_LIGHT_BASE64), c => c.charCodeAt(0));
      return new Response(binary, {
        headers: { 'Content-Type': 'image/png', 'Cache-Control': 'public, max-age=86400, immutable' },
      });
    }
    if (url.pathname === '/assets/laptop-hero.png' && isGetOrHead) {
      const binary = Uint8Array.from(atob(LAPTOP_HERO_BASE64), c => c.charCodeAt(0));
      return new Response(binary, {
        headers: { 'Content-Type': 'image/png', 'Cache-Control': 'public, max-age=86400, immutable' },
      });
    }
    if ((url.pathname === '/assets/laptop-hero-light.png' || url.pathname === '/assets/laptop-hero-light-opt.png') && isGetOrHead) {
      const binary = Uint8Array.from(atob(LAPTOP_HERO_LIGHT_BASE64), c => c.charCodeAt(0));
      return new Response(binary, {
        headers: { 'Content-Type': 'image/png', 'Cache-Control': 'public, max-age=86400, immutable' },
      });
    }
    if (url.pathname === '/assets/phone-hero.png' && isGetOrHead) {
      const binary = Uint8Array.from(atob(PHONE_HERO_BASE64), c => c.charCodeAt(0));
      return new Response(binary, {
        headers: { 'Content-Type': 'image/png', 'Cache-Control': 'public, max-age=86400, immutable' },
      });
    }
    if ((url.pathname === '/assets/phone-hero-light.png' || url.pathname === '/assets/phone-hero-light-opt.png') && isGetOrHead) {
      const binary = Uint8Array.from(atob(PHONE_HERO_LIGHT_BASE64), c => c.charCodeAt(0));
      return new Response(binary, {
        headers: { 'Content-Type': 'image/png', 'Cache-Control': 'public, max-age=86400, immutable' },
      });
    }
    if (url.pathname === '/assets/beside-transfer-duo.png' && isGetOrHead) {
      const binary = Uint8Array.from(atob(TRANSFER_DUO_BASE64), c => c.charCodeAt(0));
      return new Response(binary, {
        headers: { 'Content-Type': 'image/png', 'Cache-Control': 'public, max-age=86400, immutable' },
      });
    }
    if ((url.pathname === '/assets/beside-transfer-duo-light.png' || url.pathname === '/assets/mockups/windows/11-file-sharing-light.png' || url.pathname === '/assets/transfer-light.png') && isGetOrHead) {
      const binary = Uint8Array.from(atob(TRANSFER_LIGHT_BASE64), c => c.charCodeAt(0));
      return new Response(binary, {
        headers: { 'Content-Type': 'image/png', 'Cache-Control': 'public, max-age=86400, immutable' },
      });
    }
    if (url.pathname === '/assets/beside-chat-duo.png' && isGetOrHead) {
      const binary = Uint8Array.from(atob(CHAT_DUO_BASE64), c => c.charCodeAt(0));
      return new Response(binary, {
        headers: { 'Content-Type': 'image/png', 'Cache-Control': 'public, max-age=86400, immutable' },
      });
    }
    if ((url.pathname === '/assets/beside-chat-duo-light.png' || url.pathname === '/assets/mockups/windows/12-chat-and-message-light.png' || url.pathname === '/assets/chat-light.png') && isGetOrHead) {
      const binary = Uint8Array.from(atob(CHAT_LIGHT_BASE64), c => c.charCodeAt(0));
      return new Response(binary, {
        headers: { 'Content-Type': 'image/png', 'Cache-Control': 'public, max-age=86400, immutable' },
      });
    }
    if (url.pathname === '/assets/beside-security-duo.png' && isGetOrHead) {
      const binary = Uint8Array.from(atob(SECURITY_DUO_BASE64), c => c.charCodeAt(0));
      return new Response(binary, {
        headers: { 'Content-Type': 'image/png', 'Cache-Control': 'public, max-age=86400, immutable' },
      });
    }
    if ((url.pathname === '/assets/beside-security-duo-light.png' || url.pathname === '/assets/mockups/windows/10-device-popup-light.png' || url.pathname === '/assets/security-light.png') && isGetOrHead) {
      const binary = Uint8Array.from(atob(SECURITY_LIGHT_BASE64), c => c.charCodeAt(0));
      return new Response(binary, {
        headers: { 'Content-Type': 'image/png', 'Cache-Control': 'public, max-age=86400, immutable' },
      });
    }
    if ((url.pathname === '/assets/beside-trust-duo.png' || url.pathname === '/assets/trust-duo.png') && isGetOrHead) {
      const binary = Uint8Array.from(atob(TRUST_DUO_BASE64), c => c.charCodeAt(0));
      return new Response(binary, {
        headers: { 'Content-Type': 'image/png', 'Cache-Control': 'public, max-age=86400, immutable' },
      });
    }
    if ((url.pathname === '/assets/beside-trust-duo-light.png' || url.pathname === '/assets/mockups/windows/04-settings-and-preferences-trusted-light.png' || url.pathname === '/assets/trust-light.png') && isGetOrHead) {
      const binary = Uint8Array.from(atob(TRUST_LIGHT_BASE64), c => c.charCodeAt(0));
      return new Response(binary, {
        headers: { 'Content-Type': 'image/png', 'Cache-Control': 'public, max-age=86400, immutable' },
      });
    }
    if (url.pathname === '/assets/beside-pro-matrix.png' && isGetOrHead) {
      const binary = Uint8Array.from(atob(BESIDE_MATRIX_BASE64), c => c.charCodeAt(0));
      return new Response(binary, {
        headers: { 'Content-Type': 'image/png', 'Cache-Control': 'public, max-age=86400, immutable' },
      });
    }
    if ((url.pathname === '/assets/logo.svg' || url.pathname === '/favicon.ico' || url.pathname === '/favicon.png') && isGetOrHead) {
      return new Response(BESIDE_LOGO_SVG, {
        headers: { 'Content-Type': 'image/svg+xml; charset=utf-8', 'Cache-Control': 'public, max-age=86400, immutable' },
      });
    }

    if (url.pathname === '/assets/screenshots/windows-main.png' && isGetOrHead) {
      const binary = Uint8Array.from(atob(WINDOWS_MAIN_BASE64), c => c.charCodeAt(0));
      return new Response(binary, {
        headers: { 'Content-Type': 'image/png', 'Cache-Control': 'public, max-age=86400, immutable' },
      });
    }
    if (url.pathname === '/assets/screenshots/windows-pairing.png' && isGetOrHead) {
      const binary = Uint8Array.from(atob(WINDOWS_PAIRING_BASE64), c => c.charCodeAt(0));
      return new Response(binary, {
        headers: { 'Content-Type': 'image/png', 'Cache-Control': 'public, max-age=86400, immutable' },
      });
    }
    if (url.pathname === '/assets/screenshots/windows-transfer.png' && isGetOrHead) {
      const binary = Uint8Array.from(atob(WINDOWS_TRANSFER_BASE64), c => c.charCodeAt(0));
      return new Response(binary, {
        headers: { 'Content-Type': 'image/png', 'Cache-Control': 'public, max-age=86400, immutable' },
      });
    }
    if (url.pathname === '/assets/platforms/gumroad.png' && isGetOrHead) {
      const binary = Uint8Array.from(atob(GUMROAD_LOGO_BASE64), c => c.charCodeAt(0));
      return new Response(binary, {
        headers: { 'Content-Type': 'image/png', 'Cache-Control': 'public, max-age=86400, immutable' },
      });
    }
    if (url.pathname === '/assets/platforms/sourceforge.png' && isGetOrHead) {
      const binary = Uint8Array.from(atob(SOURCEFORGE_LOGO_BASE64), c => c.charCodeAt(0));
      return new Response(binary, {
        headers: { 'Content-Type': 'image/png', 'Cache-Control': 'public, max-age=86400, immutable' },
      });
    }
    if ((url.pathname.startsWith('/assets/mockups/') || url.pathname.endsWith('-light.png') || url.pathname.endsWith('-light-opt.png')) && isGetOrHead) {
      let upstreamUrl: string;
      if (url.pathname.startsWith('/assets/mockups/')) {
        const subpath = url.pathname.replace('/assets/mockups/', '');
        upstreamUrl = `https://raw.githubusercontent.com/thisma-labs/beside/main/mockups/${subpath}`;
      } else {
        const filename = url.pathname.split('/').pop();
        upstreamUrl = `https://raw.githubusercontent.com/thisma-labs/beside/main/assets/${filename}`;
      }
      try {
        const upstreamRes = await fetch(upstreamUrl);
        if (upstreamRes.ok) {
          const contentType = url.pathname.endsWith('.jpg') || url.pathname.endsWith('.jpeg') ? 'image/jpeg' : 'image/png';
          return new Response(upstreamRes.body, {
            status: 200,
            headers: {
              'Content-Type': contentType,
              'Cache-Control': 'public, max-age=604800, stale-while-revalidate=86400',
              ...CORS_HEADERS,
            },
          });
        }
      } catch {}
      return jsonResponse({ error: 'Asset not found' }, 404);
    }

    if (url.pathname === '/assets/platforms/itchio.png' && isGetOrHead) {
      const binary = Uint8Array.from(atob(ITCHIO_LOGO_BASE64), c => c.charCodeAt(0));
      return new Response(binary, {
        headers: { 'Content-Type': 'image/png', 'Cache-Control': 'public, max-age=86400, immutable' },
      });
    }

    // Official Product Homepage (Product First: Beside)
    if (url.pathname === '/' && isGetOrHead) {
      const releasesData = await fetchReleasesFromGitHub(env.GITHUB_REPO, env.GITHUB_TOKEN);
      const html = renderLayout(
        {
          title: 'Beside — Wire-Speed Local Peer Sharing for Windows & Android',
          description: 'Fast. Private. Together. — Direct local-first file, folder, and clipboard sharing between Windows and Android over Wi-Fi. Up to 110 MB/s wire speed, mutual TLS 1.3, zero cloud.',
          canonicalPath: '/',
        },
        renderHomePage(releasesData.latest, releasesData.releases),
      );
      return htmlResponse(html);
    }

    // Real Legal & Cryptographic Pages (Canonical product legal routes + /legal/* aliases)
    if ((url.pathname === '/privacy' || url.pathname === '/legal/privacy') && isGetOrHead) {
      const html = renderLayout(
        {
          title: 'Privacy Policy',
          description: 'Privacy Policy for Beside and Thisma Labs software. Zero tracking, zero telemetry, local-first data processing.',
          canonicalPath: '/privacy',
        },
        renderPrivacyPage(),
      );
      return htmlResponse(html);
    }

    if ((url.pathname === '/privacy-store' || url.pathname === '/legal/privacy-store') && isGetOrHead) {
      const html = renderLayout(
        {
          title: 'Privacy Policy (Microsoft Store)',
          description: 'Privacy Policy for Beside (Microsoft Store edition). Zero cloud, zero telemetry, local LAN transfers only.',
          canonicalPath: '/privacy-store',
        },
        renderStorePrivacyPage(),
      );
      return htmlResponse(html);
    }

    if ((url.pathname === '/terms' || url.pathname === '/legal/terms') && isGetOrHead) {
      const html = renderLayout(
        {
          title: 'Terms of Service',
          description: 'Terms of Service for Beside and Thisma Labs digital software products.',
          canonicalPath: '/terms',
        },
        renderTermsPage(),
      );
      return htmlResponse(html);
    }

    if ((url.pathname === '/refunds' || url.pathname === '/legal/refunds') && isGetOrHead) {
      const html = renderLayout(
        {
          title: 'Refund Policy',
          description: 'Refund Policy for Beside Pro purchases on Gumroad.',
          canonicalPath: '/refunds',
        },
        renderRefundsPage(),
      );
      return htmlResponse(html);
    }

    if (url.pathname === '/security' && isGetOrHead) {
      const html = renderLayout(
        {
          title: 'Security & Cryptography Policy',
          description: 'Cryptographic architecture of Beside: Mutual TLS 1.3, SAS pairing, DPAPI key storage, and bounded streaming.',
          canonicalPath: '/security',
        },
        renderSecurityPage(),
      );
      return htmlResponse(html);
    }

    // Portal routes: Self-service Beside Pro device management
    if ((url.pathname === '/devices' || url.pathname === '/manage') && isGetOrHead) {
      const html = renderLayout(
        {
          title: 'Manage Beside Pro Devices — Beside',
          description: 'Self-service device management portal for Beside Pro licenses.',
          canonicalPath: '/devices',
        },
        renderDevicesPage(),
      );
      return htmlResponse(html);
    }

    // Customer Support Help Center: Main Landing Hub, Desktop Support (Windows), and Mobile Support (Android)
    if (url.pathname === '/support' && isGetOrHead) {
      const html = renderLayout(
        {
          title: 'Support Center — Beside Help for Windows & Android',
          description: 'Official Beside customer support center. Choose Windows Desktop Support or Android Mobile Support for installation, discovery, firewall, battery optimization, and pairing guides.',
          canonicalPath: '/support',
        },
        renderSupportLandingPage(CURRENT_RELEASE),
      );
      return htmlResponse(html);
    }

    if ((url.pathname === '/support/desktop' || url.pathname === '/support/windows') && isGetOrHead) {
      const html = renderLayout(
        {
          title: 'Windows Desktop Support — Beside Help Center',
          description: 'Dedicated Windows 10/11 support for Beside: installer and portable setup, system requirements, Windows Defender Firewall configuration, Explorer context menus, and troubleshooting.',
          canonicalPath: '/support/desktop',
        },
        renderDesktopSupportPage(CURRENT_RELEASE),
      );
      return htmlResponse(html);
    }

    if ((url.pathname === '/support/mobile' || url.pathname === '/support/android') && isGetOrHead) {
      const html = renderLayout(
        {
          title: 'Android Mobile Support — Beside Help Center',
          description: 'Dedicated Android 8.0+ support for Beside: APK installation, local Wi-Fi multicast permissions, Share Sheet, Gallery auto-scan, and MIUI/HyperOS/One UI battery optimization.',
          canonicalPath: '/support/mobile',
        },
        renderMobileSupportPage(CURRENT_RELEASE),
      );
      return htmlResponse(html);
    }

    // Activate endpoint: exchanges license_key + device_fingerprint for an Ed25519-signed ProLicenseCert
    if (url.pathname === '/api/v1/activate' && request.method === 'POST') {
      try {
        const clientIp = getClientIp(request);
        if (!checkRateLimit(`act:${clientIp}`, 30, 60000)) {
          return jsonResponse({ error: 'Rate limit exceeded. Please wait a minute.' }, 429);
        }

        const body = (await request.json().catch(() => ({}))) as {
          license_key?: string;
          device_fingerprint?: string;
          device_name?: string;
          device_type?: string;
        };

        const licenseKey = normalizeLicenseKey(body.license_key);
        const deviceFingerprint = String(body.device_fingerprint ?? '').trim().toLowerCase();
        const deviceName = normalizeDeviceName(body.device_name);
        const deviceType = normalizeDeviceType(body.device_type);

        if (!licenseKey) {
          return jsonResponse({ error: 'Missing license_key.' }, 400);
        }
        if (!/^[0-9a-f]{64}$/.test(deviceFingerprint)) {
          return jsonResponse(
            { error: 'Invalid device_fingerprint: expected 64-character hex SHA-256 SPKI fingerprint.' },
            400,
          );
        }

        const now = Math.floor(Date.now() / 1000);

        // 1. Look up license in D1
        let license = await env.DB.prepare(
          'SELECT * FROM licenses WHERE license_key = ?1',
        )
          .bind(licenseKey)
          .first<LicenseRow>();

        // 2. If not in D1 yet, verify with Gumroad live
        if (!license) {
          const ext = await verifyGumroadKey(licenseKey, env);
          if (ext && ext.valid) {
            await env.DB.prepare(
              `INSERT OR IGNORE INTO licenses
               (license_key, license_id, customer_email, tier, max_devices, revoked, expires_at, source, created_at, last_gumroad_verified_at)
               VALUES (?1, ?2, ?3, 'pro', ?4, 0, NULL, ?5, ?6, ?7)`,
            )
              .bind(
                licenseKey,
                ext.licenseId,
                ext.email,
                ext.maxDevices,
                ext.source,
                now,
                now,
              )
              .run();

            license = await env.DB.prepare(
              'SELECT * FROM licenses WHERE license_key = ?1',
            )
              .bind(licenseKey)
              .first<LicenseRow>();
          }
        }

        if (!license) {
          return jsonResponse(
            { error: 'Invalid or unrecognized Beside Pro license key.' },
            404,
          );
        }

        if (license.revoked !== 0) {
          return jsonResponse(
            { error: 'This license key has been revoked.' },
            403,
          );
        }

        if (license.expires_at !== null && now > license.expires_at) {
          return jsonResponse(
            { error: 'This license key has expired.' },
            403,
          );
        }

        // 3. Check existing activations for this license_key
        const existingDevice = await env.DB.prepare(
          'SELECT id FROM device_activations WHERE license_key = ?1 AND device_fingerprint = ?2',
        )
          .bind(licenseKey, deviceFingerprint)
          .first<{ id: number }>();

        if (!existingDevice) {
          // Check if an activation with the same device name exists (e.g. app reinstalled on the same phone/PC)
          const sameNameDevice = await env.DB.prepare(
            'SELECT id FROM device_activations WHERE license_key = ?1 AND LOWER(device_name) = LOWER(?2)',
          )
            .bind(licenseKey, deviceName)
            .first<{ id: number }>();

          if (sameNameDevice) {
            // Reinstalled device with the same device name: enforce 30-day reclaim limit (max 3 reclaims per 30 days)
            const windowStart = license.reclaim_window_start ?? 0;
            const currentReclaims = license.reclaim_count ?? 0;
            const windowExpired = (now - windowStart) > (30 * 86400);

            if (windowExpired) {
              await env.DB.prepare(
                'UPDATE licenses SET reclaim_count = 1, reclaim_window_start = ?1 WHERE license_key = ?2',
              )
                .bind(now, licenseKey)
                .run();
            } else if (currentReclaims >= 3) {
              return jsonResponse(
                {
                  error: 'Reclaim limit reached for this 30-day period (max 3 reclaims). Please manage your active devices in the Beside Device Manager.',
                },
                429,
              );
            } else {
              await env.DB.prepare(
                'UPDATE licenses SET reclaim_count = reclaim_count + 1 WHERE license_key = ?1',
              )
                .bind(licenseKey)
                .run();
            }

            await env.DB.prepare(
              'UPDATE device_activations SET device_fingerprint = ?1, activated_at = ?2, last_seen_at = ?3, device_type = ?4 WHERE id = ?5',
            )
              .bind(deviceFingerprint, now, now, deviceType, sameNameDevice.id)
              .run();

            await logAuditEvent(env, licenseKey, 'reclaim_replace', deviceFingerprint, deviceName, clientIp);
          } else {
            // Atomic slot claim: the limit check and the INSERT are a single statement, so two
            // concurrent activations can no longer both pass a stale COUNT(*) and exceed max_devices.
            const inserted = await env.DB.prepare(
              `INSERT INTO device_activations (license_key, device_fingerprint, device_name, device_type, activated_at, last_seen_at)
               SELECT ?1, ?2, ?3, ?4, ?5, ?6
               WHERE (SELECT COUNT(*) FROM device_activations WHERE license_key = ?1) < ?7`,
            )
              .bind(licenseKey, deviceFingerprint, deviceName, deviceType, now, now, license.max_devices)
              .run();

            if (!inserted.meta?.changes) {
              return jsonResponse(
                {
                  error: `Activation limit reached (${license.max_devices}/${license.max_devices} devices in use). Please deactivate an existing device to free up a slot.`,
                },
                403,
              );
            }

            await logAuditEvent(env, licenseKey, 'activate_new', deviceFingerprint, deviceName, clientIp);
          }
        } else {
          // Same fingerprint re-activating: refresh device name, type, and last_seen_at
          await env.DB.prepare(
            'UPDATE device_activations SET device_name = ?1, device_type = ?2, activated_at = ?3, last_seen_at = ?4 WHERE id = ?5',
          )
            .bind(deviceName, deviceType, now, now, existingDevice.id)
            .run();

          await logAuditEvent(env, licenseKey, 'reactivate_same', deviceFingerprint, deviceName, clientIp);
        }

        // 4. Sign the hardware-bound certificate with Ed25519 (~30-day validity)
        const certDuration = 30 * 86400;
        let certExpiresAt: number | null = now + certDuration;
        if (license.expires_at !== null && license.expires_at < certExpiresAt) {
          certExpiresAt = license.expires_at;
        }

        const cert = await signProLicenseCert(
          env.VENDOR_PRIVATE_KEY_SEED_HEX,
          license.license_id,
          deviceFingerprint,
          license.tier,
          now,
          certExpiresAt,
        );

        return jsonResponse({
          status: 'activated',
          certificate: cert,
        });
      } catch (err) {
        console.error('License activation internal error:', err);
        return jsonResponse(
          {
            error:
              'The activation server encountered a temporary internal error. Please try again shortly or contact support.',
          },
          500,
        );
      }
    }

    // Validate endpoint: Device Sync for periodic background verification
    if (url.pathname === '/api/v1/validate' && request.method === 'POST') {
      try {
        const clientIp = getClientIp(request);
        if (!checkRateLimit(`val:${clientIp}`, 60, 60000)) {
          return jsonResponse({ error: 'Rate limit exceeded. Please wait a minute.' }, 429);
        }

        const body = (await request.json().catch(() => ({}))) as {
          license_key?: string;
          device_fingerprint?: string;
        };

        const licenseKey = normalizeLicenseKey(body.license_key);
        const deviceFingerprint = String(body.device_fingerprint ?? '').trim().toLowerCase();

        if (!licenseKey || !/^[0-9a-f]{64}$/.test(deviceFingerprint)) {
          return jsonResponse({ error: 'Missing or invalid license_key or device_fingerprint.' }, 400);
        }

        const now = Math.floor(Date.now() / 1000);

        // 1. Look up license
        const license = await env.DB.prepare(
          'SELECT * FROM licenses WHERE license_key = ?1',
        )
          .bind(licenseKey)
          .first<LicenseRow>();

        if (!license) {
          return jsonResponse({ error: 'License not found.' }, 404);
        }

        if (license.revoked !== 0) {
          return jsonResponse({ error: 'License revoked.' }, 403);
        }

        // Expired licenses previously still received a (born-expired) certificate.
        if (license.expires_at !== null && now > license.expires_at) {
          return jsonResponse({ error: 'This license key has expired.' }, 403);
        }

        // 2. For Gumroad licenses, re-verify with Gumroad at most once per 24 hours per license
        if (license.source === 'gumroad') {
          const lastVerified = license.last_gumroad_verified_at ?? 0;
          if (now - lastVerified > 86400) {
            const ext = await verifyGumroadKey(licenseKey, env);
            await env.DB.prepare(
              'UPDATE licenses SET last_gumroad_verified_at = ?1 WHERE license_key = ?2',
            )
              .bind(now, licenseKey)
              .run();

            if (ext.refunded) {
              await env.DB.prepare(
                'UPDATE licenses SET revoked = 1 WHERE license_key = ?1',
              )
                .bind(licenseKey)
                .run();
              await env.DB.prepare(
                'DELETE FROM device_activations WHERE license_key = ?1',
              )
                .bind(licenseKey)
                .run();
              await logAuditEvent(env, licenseKey, 'gumroad_revoked', deviceFingerprint, null, clientIp);
              return jsonResponse({ error: 'License revoked.' }, 403);
            }
          }
        }

        // 3. Verify device registration
        const activation = await env.DB.prepare(
          'SELECT id, device_name, device_type FROM device_activations WHERE license_key = ?1 AND device_fingerprint = ?2',
        )
          .bind(licenseKey, deviceFingerprint)
          .first<DeviceActivationRow>();

        if (!activation) {
          // Device slot was deactivated via portal, uninstaller, or reclaim
          return jsonResponse({ error: 'Device not registered.' }, 404);
        }

        // 4. Update last_seen_at
        await env.DB.prepare(
          'UPDATE device_activations SET last_seen_at = ?1 WHERE id = ?2',
        )
          .bind(now, activation.id)
          .run();

        // 5. Issue fresh 30-day certificate
        const certDuration = 30 * 86400;
        let certExpiresAt: number | null = now + certDuration;
        if (license.expires_at !== null && license.expires_at < certExpiresAt) {
          certExpiresAt = license.expires_at;
        }

        const cert = await signProLicenseCert(
          env.VENDOR_PRIVATE_KEY_SEED_HEX,
          license.license_id,
          deviceFingerprint,
          license.tier,
          now,
          certExpiresAt,
        );

        return jsonResponse({
          status: 'valid',
          certificate: cert,
        });
      } catch (err) {
        console.error('License validation internal error:', err);
        return jsonResponse({ error: 'Internal server error' }, 500);
      }
    }

    // Portal Session Login: exchanges license_key + purchase email for an HMAC-signed session cookie
    if (url.pathname === '/api/v1/portal/session' && request.method === 'POST') {
      try {
        const clientIp = getClientIp(request);
        if (!checkRateLimit(`portal_login:${clientIp}`, 10, 60000)) {
          return jsonResponse({ error: 'Too many login attempts. Please try again later.' }, 429);
        }

        const body = (await request.json().catch(() => ({}))) as {
          license_key?: string;
          email?: string;
        };
        const licenseKey = normalizeLicenseKey(body.license_key);
        const inputEmail = String(body.email ?? '').trim().toLowerCase().slice(0, 254);

        if (!licenseKey) {
          return jsonResponse({ error: 'Please enter your license key.' }, 400);
        }

        const genericError = 'Invalid license key or email address. Check your purchase receipt.';
        const now = Math.floor(Date.now() / 1000);

        // 1. Look up in D1
        let license = await env.DB.prepare(
          'SELECT * FROM licenses WHERE license_key = ?1',
        )
          .bind(licenseKey)
          .first<LicenseRow>();

        // 2. If not found in D1, verify with Gumroad live
        if (!license) {
          const ext = await verifyGumroadKey(licenseKey, env);
          if (ext && ext.valid) {
            await env.DB.prepare(
              `INSERT OR IGNORE INTO licenses
               (license_key, license_id, customer_email, tier, max_devices, revoked, expires_at, source, created_at, last_gumroad_verified_at)
               VALUES (?1, ?2, ?3, 'pro', ?4, 0, NULL, ?5, ?6, ?7)`,
            )
              .bind(
                licenseKey,
                ext.licenseId,
                ext.email,
                ext.maxDevices,
                ext.source,
                now,
                now,
              )
              .run();

            license = await env.DB.prepare(
              'SELECT * FROM licenses WHERE license_key = ?1',
            )
              .bind(licenseKey)
              .first<LicenseRow>();
          }
        }

        if (!license || license.revoked !== 0) {
          return jsonResponse({ error: genericError }, 400);
        }

        // 3. Authenticate based on license source
        if (license.source === 'gumroad') {
          // Gumroad licenses strictly require both license key and purchase email
          if (!inputEmail) {
            return jsonResponse({ error: 'Purchase email is required for Gumroad licenses.' }, 400);
          }

          // Live Gumroad check if older than 24h
          const lastVerified = license.last_gumroad_verified_at ?? 0;
          if (now - lastVerified > 86400) {
            const ext = await verifyGumroadKey(licenseKey, env);
            if (ext.refunded) {
              await env.DB.prepare('UPDATE licenses SET revoked = 1, last_gumroad_verified_at = ?1 WHERE license_key = ?2').bind(now, licenseKey).run();
              await env.DB.prepare('DELETE FROM device_activations WHERE license_key = ?1').bind(licenseKey).run();
              await logAuditEvent(env, licenseKey, 'gumroad_revoked', null, null, clientIp);
              return jsonResponse({ error: genericError }, 400);
            }
            if (ext.valid && ext.email) {
              license.customer_email = ext.email;
              await env.DB.prepare('UPDATE licenses SET customer_email = ?1, last_gumroad_verified_at = ?2 WHERE license_key = ?3').bind(ext.email, now, licenseKey).run();
            }
          }

          const storedEmail = (license.customer_email ?? '').trim().toLowerCase();
          if (!storedEmail || !constantTimeEqual(inputEmail, storedEmail)) {
            return jsonResponse({ error: genericError }, 400);
          }
        } else {
          // Grandfathered / legacy licenses: use key only unless customer_email was set and provided
          // If an email is on file it is ALWAYS required (omitting it used to skip the check).
          if (license.customer_email) {
            const storedEmail = license.customer_email.trim().toLowerCase();
            if (!inputEmail || !constantTimeEqual(inputEmail, storedEmail)) {
              return jsonResponse({ error: genericError }, 400);
            }
          }
        }

        // 4. Issue HMAC-SHA256 HttpOnly session cookie
        const sessionCookie = await createPortalSessionCookie(license.license_key, env.VENDOR_PRIVATE_KEY_SEED_HEX);
        await logAuditEvent(env, licenseKey, 'portal_login', null, null, clientIp);

        return new Response(JSON.stringify({ status: 'authenticated' }), {
          status: 200,
          headers: {
            'Content-Type': 'application/json',
            'Set-Cookie': sessionCookie,
            ...CORS_HEADERS,
          },
        });
      } catch (err) {
        console.error('Portal session login error:', err);
        return jsonResponse({ error: 'Internal server error' }, 500);
      }
    }

    // Portal Devices: returns license overview & registered devices for the active portal session
    if (url.pathname === '/api/v1/portal/devices' && isGetOrHead) {
      try {
        const sessionKey = await verifyPortalSessionCookie(request, env.VENDOR_PRIVATE_KEY_SEED_HEX);
        if (!sessionKey) {
          return jsonResponse({ error: 'Unauthorized' }, 401);
        }

        const license = await env.DB.prepare(
          'SELECT * FROM licenses WHERE license_key = ?1',
        )
          .bind(sessionKey)
          .first<LicenseRow>();

        if (!license) {
          return jsonResponse({ error: 'License not found' }, 404);
        }

        const devices = await env.DB.prepare(
          'SELECT device_fingerprint, device_name, device_type, activated_at, last_seen_at FROM device_activations WHERE license_key = ?1 ORDER BY activated_at DESC',
        )
          .bind(sessionKey)
          .all<DeviceActivationRow>();

        return jsonResponse({
          license: {
            license_key: license.license_key,
            license_id: license.license_id,
            customer_email: license.customer_email,
            tier: license.tier,
            max_devices: license.max_devices,
            active_devices: devices.results?.length ?? 0,
            source: license.source,
            revoked: license.revoked !== 0,
          },
          devices: devices.results ?? [],
        });
      } catch (err) {
        console.error('Portal devices error:', err);
        return jsonResponse({ error: 'Internal server error' }, 500);
      }
    }

    // Portal Deactivate: deactivates a specific device slot from the portal
    if (url.pathname === '/api/v1/portal/deactivate' && request.method === 'POST') {
      try {
        const clientIp = getClientIp(request);
        const sessionKey = await verifyPortalSessionCookie(request, env.VENDOR_PRIVATE_KEY_SEED_HEX);
        if (!sessionKey) {
          return jsonResponse({ error: 'Unauthorized' }, 401);
        }

        const body = (await request.json().catch(() => ({}))) as { device_fingerprint?: string };
        const fp = (body.device_fingerprint ?? '').trim().toLowerCase();

        if (!/^[0-9a-f]{64}$/.test(fp)) {
          return jsonResponse({ error: 'Invalid device_fingerprint.' }, 400);
        }

        await env.DB.prepare(
          'DELETE FROM device_activations WHERE license_key = ?1 AND device_fingerprint = ?2',
        )
          .bind(sessionKey, fp)
          .run();

        await logAuditEvent(env, sessionKey, 'portal_deactivate', fp, null, clientIp);

        return jsonResponse({ status: 'deactivated' });
      } catch (err) {
        console.error('Portal deactivation error:', err);
        return jsonResponse({ error: 'Internal server error' }, 500);
      }
    }

    // Portal Logout: clears the session cookie
    if (url.pathname === '/api/v1/portal/logout' && request.method === 'POST') {
      return new Response(JSON.stringify({ status: 'logged_out' }), {
        status: 200,
        headers: {
          'Content-Type': 'application/json',
          'Set-Cookie': 'beside_portal_session=; Path=/; Max-Age=0; HttpOnly; Secure; SameSite=Strict',
          ...CORS_HEADERS,
        },
      });
    }

    // List activations for a license key so user/app can view registered devices.
    // Hardened: rate-limited, tolerant JSON parsing, fingerprints masked (the key alone is a weak credential).
    if (url.pathname === '/api/v1/devices' && request.method === 'POST') {
      try {
        if (!checkRateLimit(`devices:${getClientIp(request)}`, 20, 60000)) {
          return jsonResponse({ error: 'Rate limit exceeded. Please wait a minute.' }, 429);
        }
        const body = (await request.json().catch(() => ({}))) as { license_key?: string };
        const licenseKey = normalizeLicenseKey(body.license_key);
        if (!licenseKey) {
          return jsonResponse({ error: 'Missing license_key.' }, 400);
        }
        const devices = await env.DB.prepare(
          'SELECT device_name, device_fingerprint, activated_at FROM device_activations WHERE license_key = ?1 ORDER BY activated_at DESC',
        )
          .bind(licenseKey)
          .all<{ device_name: string; device_fingerprint: string; activated_at: number }>();
        return jsonResponse({
          devices: (devices.results ?? []).map((d) => ({ ...d, device_fingerprint: maskFingerprint(d.device_fingerprint) })),
        });
      } catch (err) {
        console.error('Device list error:', err);
        return jsonResponse({ error: 'Internal server error' }, 500);
      }
    }

    // Deactivate endpoint: frees a device slot for a license key by fingerprint or device name
    if (url.pathname === '/api/v1/deactivate' && request.method === 'POST') {
      try {
        const clientIp = getClientIp(request);
        if (!checkRateLimit(`deact:${clientIp}`, 20, 60000)) {
          return jsonResponse({ error: 'Rate limit exceeded. Please wait a minute.' }, 429);
        }
        const body = (await request.json().catch(() => ({}))) as {
          license_key?: string;
          device_fingerprint?: string;
          device_name?: string;
        };
        const licenseKey = normalizeLicenseKey(body.license_key);
        const deviceFingerprint = String(body.device_fingerprint ?? '').trim().toLowerCase();
        const deviceName = String(body.device_name ?? '').trim().slice(0, 64);
        if (deviceFingerprint && !/^[0-9a-f]{64}$/.test(deviceFingerprint)) {
          return jsonResponse({ error: 'Invalid device_fingerprint.' }, 400);
        }

        if (!licenseKey || (!deviceFingerprint && !deviceName)) {
          return jsonResponse(
            { error: 'license_key and either device_fingerprint or device_name are required.' },
            400,
          );
        }

        if (deviceFingerprint) {
          await env.DB.prepare(
            'DELETE FROM device_activations WHERE license_key = ?1 AND device_fingerprint = ?2',
          )
            .bind(licenseKey, deviceFingerprint)
            .run();
          await logAuditEvent(env, licenseKey, 'uninstall_deactivate', deviceFingerprint, null, clientIp);
        } else if (deviceName) {
          await env.DB.prepare(
            'DELETE FROM device_activations WHERE license_key = ?1 AND LOWER(device_name) = LOWER(?2)',
          )
            .bind(licenseKey, deviceName)
            .run();
          await logAuditEvent(env, licenseKey, 'uninstall_deactivate', null, deviceName, clientIp);
        }

        return jsonResponse({ status: 'deactivated' });
      } catch (err) {
        console.error('License deactivation internal error:', err);
        return jsonResponse({ error: 'Internal server error' }, 500);
      }
    }

    // Feedback & Review Submission from Windows/Android client apps
    if (url.pathname === '/api/v1/feedback' && request.method === 'POST') {
      try {
        const clientIp = getClientIp(request);
        if (!checkRateLimit(`feedback:${clientIp}`, 6, 10 * 60 * 1000)) {
          return jsonResponse({ error: 'Too many submissions. Please wait a few minutes.' }, 429);
        }

        const body = (await request.json().catch(() => ({}))) as {
          rating?: number;
          review_text?: string;
          author_name?: string;
          platform?: string;
          app_version?: string;
          allow_website_display?: boolean;
        };

        const rating = Math.round(Number(body.rating) || 0);
        if (rating < 1 || rating > 5) {
          return jsonResponse({ error: 'Rating must be an integer between 1 and 5.' }, 400);
        }

        const sentiment = rating >= 4 ? 'positive' : rating === 3 ? 'neutral' : 'negative';
        const reviewText = typeof body.review_text === 'string' && body.review_text.trim().length > 0
          ? body.review_text.trim().slice(0, 1000)
          : null;
        const authorName = typeof body.author_name === 'string' && body.author_name.trim().length > 0
          ? body.author_name.trim().slice(0, 40)
          : 'Beside User';

        let platform = (body.platform ?? 'windows').toLowerCase().trim();
        if (!['windows', 'android', 'other'].includes(platform)) {
          platform = 'windows';
        }

        const appVersion = (body.app_version ?? '1.0.0').trim().slice(0, 20);
        const allowWebsiteDisplay = body.allow_website_display !== false ? 1 : 0;
        const now = Math.floor(Date.now() / 1000);

        const result = await env.DB.prepare(
          `INSERT INTO reviews (rating, sentiment, review_text, author_name, platform, app_version, allow_website_display, is_approved, created_at)
           VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, 0, ?8)`
        )
          .bind(rating, sentiment, reviewText, authorName, platform, appVersion, allowWebsiteDisplay, now)
          .run();

        return jsonResponse({
          ok: true,
          message: 'Thank you for your feedback!',
          id: result.meta?.last_row_id ?? 0,
        });
      } catch (err) {
        console.error('Feedback submission error:', err);
        return jsonResponse({ error: 'Internal server error' }, 500);
      }
    }

    // Public vetted reviews for website display
    if (url.pathname === '/api/v1/reviews' && isGetOrHead) {
      try {
        const rows = await env.DB.prepare(
          `SELECT id, rating, sentiment, review_text, author_name, platform, app_version, created_at
           FROM reviews
           WHERE is_approved = 1 AND allow_website_display = 1
           ORDER BY created_at DESC
           LIMIT 12`
        ).all<ReviewRow>();

        return jsonResponse({
          ok: true,
          reviews: rows.results ?? [],
        });
      } catch (err) {
        console.error('Failed to query public reviews:', err);
        return jsonResponse({ ok: false, reviews: [] });
      }
    }

    // ------------------------------------------------------------------
    // Admin API (Bearer token ONLY — the former `?token=` query fallback leaked the secret
    // into access logs, browser history and Referer headers).
    // ------------------------------------------------------------------
    if (url.pathname.startsWith('/api/v1/admin/')) {
      const adminIp = getClientIp(request);
      if (!checkRateLimit(`admin:${adminIp}`, 120, 60000)) {
        return jsonResponse({ error: 'Rate limit exceeded.' }, 429);
      }
      const auth = request.headers.get('Authorization') ?? '';
      if (!env.ADMIN_API_TOKEN || !constantTimeEqual(auth, `Bearer ${env.ADMIN_API_TOKEN}`)) {
        // Throttle credential guessing separately and more strictly than normal traffic.
        if (!checkRateLimit(`adminfail:${adminIp}`, 10, 60000)) {
          return jsonResponse({ error: 'Too many failed attempts.' }, 429);
        }
        return jsonResponse({ error: 'Unauthorized' }, 401);
      }
      const now = Math.floor(Date.now() / 1000);
      const adminPath = url.pathname.slice('/api/v1/admin'.length);
      const readBody = async <T,>(): Promise<T> => (await request.json().catch(() => ({}))) as T;

      try {
        // --- Reviews moderation -------------------------------------------------
        if (adminPath === '/reviews/list' && (request.method === 'POST' || request.method === 'GET')) {
          const rows = await env.DB.prepare('SELECT * FROM reviews ORDER BY created_at DESC LIMIT 50').all<ReviewRow>();
          return jsonResponse({ ok: true, reviews: rows.results ?? [] });
        }

        if (adminPath === '/reviews/approve' && request.method === 'POST') {
          const body = await readBody<{ id?: number; is_approved?: boolean }>();
          if (typeof body.id !== 'number' || !Number.isInteger(body.id) || body.id < 1) {
            return jsonResponse({ error: 'Missing or invalid review id.' }, 400);
          }
          const isApproved = body.is_approved !== false ? 1 : 0;
          await env.DB.prepare('UPDATE reviews SET is_approved = ?1 WHERE id = ?2').bind(isApproved, body.id).run();
          return jsonResponse({ ok: true, id: body.id, is_approved: isApproved });
        }

        // --- License issuing (single or team batch) -----------------------------
        if (adminPath === '/issue' && request.method === 'POST') {
          const body = await readBody<{
            customer_email?: string;
            max_devices?: number;
            source?: string;
            organization?: string;
            count?: number;
            expires_in_days?: number;
          }>();
          const maxDevices = parseMaxDevices(body.max_devices, 3, 1000);
          if (maxDevices === null) {
            return jsonResponse({ error: 'max_devices must be an integer between 1 and 1000.' }, 400);
          }
          const source = body.source ?? 'direct';
          if (!(ADMIN_LICENSE_SOURCES as readonly string[]).includes(source)) {
            return jsonResponse({ error: `source must be one of: ${ADMIN_LICENSE_SOURCES.join(', ')}` }, 400);
          }
          if (body.customer_email !== undefined && body.customer_email !== null && !isValidEmail(body.customer_email)) {
            return jsonResponse({ error: 'customer_email is not a valid email address.' }, 400);
          }
          const count = body.count === undefined ? 1 : body.count;
          if (typeof count !== 'number' || !Number.isInteger(count) || count < 1 || count > 100) {
            return jsonResponse({ error: 'count must be an integer between 1 and 100.' }, 400);
          }
          let expiresAt: number | null = null;
          if (body.expires_in_days !== undefined && body.expires_in_days !== null) {
            if (!Number.isInteger(body.expires_in_days) || body.expires_in_days < 1 || body.expires_in_days > 3650) {
              return jsonResponse({ error: 'expires_in_days must be an integer between 1 and 3650.' }, 400);
            }
            expiresAt = now + body.expires_in_days * 86400;
          }
          const organization = typeof body.organization === 'string' ? body.organization.trim().slice(0, 80) || null : null;

          const issued: Array<{ license_key: string; license_id: string }> = [];
          for (let n = 0; n < count; n++) {
            const licenseKey = generateLicenseKey();
            const licenseId = `LIC-${crypto.randomUUID().slice(0, 8).toUpperCase()}`;
            await env.DB.prepare(
              `INSERT INTO licenses
               (license_key, license_id, customer_email, tier, max_devices, revoked, expires_at, source, created_at, organization)
               VALUES (?1, ?2, ?3, 'pro', ?4, 0, ?5, ?6, ?7, ?8)`,
            )
              .bind(licenseKey, licenseId, body.customer_email ?? null, maxDevices, expiresAt, source, now, organization)
              .run();
            await logAuditEvent(env, licenseKey, 'admin_issue', null, organization, adminIp);
            issued.push({ license_key: licenseKey, license_id: licenseId });
          }

          // Backwards compatible: single issue keeps the original flat response shape.
          if (count === 1) {
            return jsonResponse({
              ...issued[0],
              max_devices: maxDevices,
              source,
              organization,
              expires_at: expiresAt,
            });
          }
          return jsonResponse({ licenses: issued, max_devices: maxDevices, source, organization, expires_at: expiresAt });
        }

        // --- Fleet management ---------------------------------------------------
        if (adminPath === '/licenses' && request.method === 'GET') {
          const q = (url.searchParams.get('q') ?? '').replace(/[%_]/g, '').trim().slice(0, 64);
          const limit = Math.min(Math.max(parseInt(url.searchParams.get('limit') ?? '50', 10) || 50, 1), 200);
          const offset = Math.max(parseInt(url.searchParams.get('offset') ?? '0', 10) || 0, 0);
          const rows = await env.DB.prepare(
            `SELECT l.license_key, l.license_id, l.customer_email, l.tier, l.max_devices, l.revoked, l.expires_at,
                    l.source, l.organization, l.created_at,
                    (SELECT COUNT(*) FROM device_activations d WHERE d.license_key = l.license_key) AS active_devices
             FROM licenses l
             WHERE (?1 = '' OR l.organization LIKE ?2 OR l.customer_email LIKE ?2 OR l.license_id LIKE ?2)
             ORDER BY l.created_at DESC LIMIT ?3 OFFSET ?4`,
          )
            .bind(q, `%${q}%`, limit, offset)
            .all();
          return jsonResponse({ ok: true, limit, offset, licenses: rows.results ?? [] });
        }

        if (adminPath === '/licenses/revoke' && request.method === 'POST') {
          const body = await readBody<{ license_key?: string; revoked?: boolean }>();
          const licenseKey = normalizeLicenseKey(body.license_key);
          if (!licenseKey) return jsonResponse({ error: 'Missing license_key.' }, 400);
          const revoke = body.revoked !== false;
          const res = await env.DB.prepare('UPDATE licenses SET revoked = ?1 WHERE license_key = ?2')
            .bind(revoke ? 1 : 0, licenseKey)
            .run();
          if (!res.meta?.changes) return jsonResponse({ error: 'License not found.' }, 404);
          if (revoke) {
            await env.DB.prepare('DELETE FROM device_activations WHERE license_key = ?1').bind(licenseKey).run();
          }
          await logAuditEvent(env, licenseKey, revoke ? 'admin_revoke' : 'admin_restore', null, null, adminIp);
          return jsonResponse({ ok: true, license_key: licenseKey, revoked: revoke });
        }

        if (adminPath === '/licenses/seats' && request.method === 'POST') {
          const body = await readBody<{ license_key?: string; max_devices?: number }>();
          const licenseKey = normalizeLicenseKey(body.license_key);
          const maxDevices = parseMaxDevices(body.max_devices, 0, 1000);
          if (!licenseKey || maxDevices === null || maxDevices < 1) {
            return jsonResponse({ error: 'license_key and max_devices (1-1000) are required.' }, 400);
          }
          const res = await env.DB.prepare('UPDATE licenses SET max_devices = ?1 WHERE license_key = ?2')
            .bind(maxDevices, licenseKey)
            .run();
          if (!res.meta?.changes) return jsonResponse({ error: 'License not found.' }, 404);
          const active = await env.DB.prepare('SELECT COUNT(*) AS cnt FROM device_activations WHERE license_key = ?1')
            .bind(licenseKey)
            .first<{ cnt: number }>();
          await logAuditEvent(env, licenseKey, `admin_set_seats:${maxDevices}`, null, null, adminIp);
          return jsonResponse({ ok: true, license_key: licenseKey, max_devices: maxDevices, active_devices: active?.cnt ?? 0 });
        }

        // --- Auditability: JSON or CSV export of the activation audit trail -------
        if (adminPath === '/audit' && request.method === 'GET') {
          const licenseKey = normalizeLicenseKey(url.searchParams.get('license_key'));
          const limit = Math.min(Math.max(parseInt(url.searchParams.get('limit') ?? '500', 10) || 500, 1), 5000);
          const rows = await env.DB.prepare(
            `SELECT id, license_key, action, device_fingerprint, device_name, ip_hash, created_at
             FROM activation_audit_log WHERE (?1 = '' OR license_key = ?1) ORDER BY id DESC LIMIT ?2`,
          )
            .bind(licenseKey, limit)
            .all<{
              id: number;
              license_key: string;
              action: string;
              device_fingerprint: string | null;
              device_name: string | null;
              ip_hash: string | null;
              created_at: number;
            }>();
          const events = rows.results ?? [];
          if (url.searchParams.get('format') === 'csv') {
            const header = 'id,license_key,action,device_fingerprint,device_name,ip_hash,created_at_iso';
            const lines = events.map((e) =>
              [e.id, e.license_key, e.action, e.device_fingerprint, e.device_name, e.ip_hash, new Date(e.created_at * 1000).toISOString()]
                .map(csvEscape)
                .join(','),
            );
            return new Response([header, ...lines].join('\n') + '\n', {
              status: 200,
              headers: {
                'Content-Type': 'text/csv; charset=utf-8',
                'Content-Disposition': 'attachment; filename="closr-audit.csv"',
                'X-Content-Type-Options': 'nosniff',
                'Cache-Control': 'no-store',
              },
            });
          }
          return jsonResponse({ ok: true, events });
        }

        if (adminPath === '/stats' && request.method === 'GET') {
          const [lic, act, rev, recent, bySource] = await Promise.all([
            env.DB.prepare('SELECT COUNT(*) AS n FROM licenses').first<{ n: number }>(),
            env.DB.prepare('SELECT COUNT(*) AS n FROM device_activations').first<{ n: number }>(),
            env.DB.prepare('SELECT COUNT(*) AS n FROM licenses WHERE revoked = 1').first<{ n: number }>(),
            env.DB.prepare('SELECT COUNT(*) AS n FROM activation_audit_log WHERE created_at > ?1')
              .bind(now - 86400)
              .first<{ n: number }>(),
            env.DB.prepare('SELECT source, COUNT(*) AS n FROM licenses GROUP BY source').all<{ source: string; n: number }>(),
          ]);
          return jsonResponse({
            ok: true,
            licenses: lic?.n ?? 0,
            active_devices: act?.n ?? 0,
            revoked: rev?.n ?? 0,
            audit_events_24h: recent?.n ?? 0,
            by_source: bySource.results ?? [],
          });
        }
      } catch (err) {
        console.error('Admin API error:', err);
        return jsonResponse({ error: 'Internal server error' }, 500);
      }
      return jsonResponse({ error: 'Not found' }, 404);
    }

    if (request.headers.get('Accept')?.includes('text/html')) {
      const notFoundHtml = renderLayout(
        {
          title: 'Page Not Found — Beside',
          description: 'The requested page does not exist on Beside.',
          canonicalPath: url.pathname,
        },
        `
        <div class="container" style="text-align: center; padding: 6rem 1rem;">
          <h1 style="font-size: 3.5rem; font-weight: 800; margin-bottom: 1rem; color: var(--emerald);">404</h1>
          <h2 style="font-size: 1.5rem; margin-bottom: 1rem;">Page Not Found</h2>
          <p style="color: var(--silver); margin-bottom: 2rem; max-width: 500px; margin-left: auto; margin-right: auto;">
            The page you are looking for does not exist or has been moved.
          </p>
          <a href="/" class="btn btn-primary" style="display: inline-flex;">Back to Home &rarr;</a>
        </div>
        `
      );
      return new Response(notFoundHtml, {
        status: 404,
        headers: {
          'Content-Type': 'text/html; charset=utf-8',
          'X-Content-Type-Options': 'nosniff',
        },
      });
    }

    return jsonResponse({ error: 'Not found' }, 404);
  },
};
