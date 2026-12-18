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

function constantTimeEqual(a: string, b: string): boolean {
  const enc = new TextEncoder();
  const aBytes = enc.encode(a);
  const bBytes = enc.encode(b);
  if (aBytes.length !== bBytes.length) {
    return false;
  }
  let diff = 0;
  for (let i = 0; i < aBytes.length; i++) {
    diff |= aBytes[i] ^ bBytes[i];
  }
  return diff === 0;
}

function hexToBytes(hex: string): Uint8Array {
  const clean = hex.trim().toLowerCase();
  if (clean.length % 2 !== 0 || !/^[0-9a-f]+$/.test(clean)) {
    throw new Error('Invalid hex string');
  }
  const out = new Uint8Array(clean.length / 2);
  for (let i = 0; i < out.length; i++) {
    out[i] = parseInt(clean.substring(i * 2, i * 2 + 2), 16);
  }
  return out;
}

function bytesToHex(bytes: Uint8Array): string {
  return Array.from(bytes)
    .map((b) => b.toString(16).padStart(2, '0'))
    .join('');
}

/**
 * Wraps a 32-byte raw Ed25519 private key seed into RFC 8410 PKCS#8 v1 DER
 * so WebCrypto `crypto.subtle.importKey('pkcs8', ...)` can import it directly.
 */
function wrapEd25519SeedToPkcs8(seed32: Uint8Array): Uint8Array {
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

const rateLimitMap = new Map<string, { count: number; resetAt: number }>();

function checkRateLimit(key: string, limit: number, windowMs = 60000): boolean {
  const now = Date.now();
  const entry = rateLimitMap.get(key);
  if (!entry || entry.resetAt < now) {
    rateLimitMap.set(key, { count: 1, resetAt: now + windowMs });
    return true;
  }
  entry.count++;
  if (entry.count > limit) {
    return false;
  }
  return true;
}

function getClientIp(request: Request): string {
  return request.headers.get('CF-Connecting-IP') || request.headers.get('X-Forwarded-For') || '127.0.0.1';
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

async function createPortalSessionCookie(licenseKey: string, secretSeedHex: string): Promise<string> {
  const exp = Math.floor(Date.now() / 1000) + (30 * 60); // 30 minutes
  const payload = JSON.stringify({ key: licenseKey, exp });
  const payloadB64 = btoa(payload).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
  const keyBytes = hexToBytes(secretSeedHex);
  const cryptoKey = await crypto.subtle.importKey(
    'raw',
    keyBytes,
    { name: 'HMAC', hash: 'SHA-256' },
    false,
    ['sign'],
  );
  const sigBuf = await crypto.subtle.sign('HMAC', cryptoKey, new TextEncoder().encode(payloadB64));
  const sigB64 = btoa(String.fromCharCode(...new Uint8Array(sigBuf)))
    .replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
  const token = `${payloadB64}.${sigB64}`;
  return `beside_portal_session=${token}; Path=/; Max-Age=1800; HttpOnly; Secure; SameSite=Strict`;
}

async function verifyPortalSessionCookie(request: Request, secretSeedHex: string): Promise<string | null> {
  const cookieHeader = request.headers.get('Cookie') || '';
  const match = cookieHeader.match(/beside_portal_session=([^;]+)/);
  if (!match) return null;
  const token = match[1].trim();
  const parts = token.split('.');
  if (parts.length !== 2) return null;
  const [payloadB64, sigB64] = parts;
  try {
    const keyBytes = hexToBytes(secretSeedHex);
    const cryptoKey = await crypto.subtle.importKey(
      'raw',
      keyBytes,
      { name: 'HMAC', hash: 'SHA-256' },
      false,
      ['verify'],
    );
    const sigStr = atob(sigB64.replace(/-/g, '+').replace(/_/g, '/'));
    const sigBytes = new Uint8Array(sigStr.length);
    for (let i = 0; i < sigStr.length; i++) sigBytes[i] = sigStr.charCodeAt(i);
    const isValid = await crypto.subtle.verify(
      'HMAC',
      cryptoKey,
      sigBytes,
      new TextEncoder().encode(payloadB64),
    );
    if (!isValid) return null;

    const payloadJson = atob(payloadB64.replace(/-/g, '+').replace(/_/g, '/'));
    const parsed = JSON.parse(payloadJson) as { key: string; exp: number };
    const now = Math.floor(Date.now() / 1000);
    if (!parsed.key || parsed.exp < now) return null;
    return parsed.key;
  } catch (_) {
    return null;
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

        const licenseKey = (body.license_key ?? '').trim();
        const deviceFingerprint = (body.device_fingerprint ?? '').trim().toLowerCase();
        const deviceName = (body.device_name ?? 'Beside Device').trim().slice(0, 64);
        const deviceType = (body.device_type ?? 'desktop').trim().toLowerCase().slice(0, 16);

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
            const countRow = await env.DB.prepare(
              'SELECT COUNT(*) as cnt FROM device_activations WHERE license_key = ?1',
            )
              .bind(licenseKey)
              .first<{ cnt: number }>();
            const currentCount = countRow?.cnt ?? 0;

            if (currentCount >= license.max_devices) {
              return jsonResponse(
                {
                  error: `Activation limit reached (${currentCount}/${license.max_devices} devices in use). Please deactivate an existing device to free up a slot.`,
                },
                403,
              );
            }

            await env.DB.prepare(
              `INSERT INTO device_activations (license_key, device_fingerprint, device_name, device_type, activated_at, last_seen_at)
               VALUES (?1, ?2, ?3, ?4, ?5, ?6)`,
            )
              .bind(licenseKey, deviceFingerprint, deviceName, deviceType, now, now)
              .run();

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

        const licenseKey = (body.license_key ?? '').trim();
        const deviceFingerprint = (body.device_fingerprint ?? '').trim().toLowerCase();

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
        const licenseKey = (body.license_key ?? '').trim();
        const inputEmail = (body.email ?? '').trim().toLowerCase();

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
          if (license.customer_email && inputEmail) {
            const storedEmail = license.customer_email.trim().toLowerCase();
            if (!constantTimeEqual(inputEmail, storedEmail)) {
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

    // List activations for a license key so user/app can view registered devices
    if (url.pathname === '/api/v1/devices' && request.method === 'POST') {
      try {
        const body = (await request.json()) as { license_key?: string };
        const licenseKey = (body.license_key ?? '').trim();
        if (!licenseKey) {
          return jsonResponse({ error: 'Missing license_key.' }, 400);
        }
        const devices = await env.DB.prepare(
          'SELECT device_name, device_fingerprint, activated_at FROM device_activations WHERE license_key = ?1 ORDER BY activated_at DESC',
        )
          .bind(licenseKey)
          .all<{ device_name: string; device_fingerprint: string; activated_at: number }>();
        return jsonResponse({ devices: devices.results ?? [] });
      } catch (err) {
        return jsonResponse({ error: 'Internal server error' }, 500);
      }
    }

    // Deactivate endpoint: frees a device slot for a license key by fingerprint or device name
    if (url.pathname === '/api/v1/deactivate' && request.method === 'POST') {
      try {
        const clientIp = getClientIp(request);
        const body = (await request.json()) as {
          license_key?: string;
          device_fingerprint?: string;
          device_name?: string;
        };
        const licenseKey = (body.license_key ?? '').trim();
        const deviceFingerprint = (body.device_fingerprint ?? '').trim().toLowerCase();
        const deviceName = (body.device_name ?? '').trim();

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

    // Admin endpoint: list recent user reviews / feedback
    if (url.pathname === '/api/v1/admin/reviews/list' && (request.method === 'POST' || request.method === 'GET')) {
      const auth = request.headers.get('Authorization') ?? '';
      const queryToken = url.searchParams.get('token');
      const isAuthorized = env.ADMIN_API_TOKEN && (
        constantTimeEqual(auth, `Bearer ${env.ADMIN_API_TOKEN}`) ||
        (queryToken && constantTimeEqual(queryToken, env.ADMIN_API_TOKEN))
      );
      if (!isAuthorized) {
        return jsonResponse({ error: 'Unauthorized' }, 401);
      }

      const rows = await env.DB.prepare(
        'SELECT * FROM reviews ORDER BY created_at DESC LIMIT 50'
      ).all<ReviewRow>();

      return jsonResponse({ ok: true, reviews: rows.results ?? [] });
    }

    // Admin endpoint: approve or unapprove a review for website display
    if (url.pathname === '/api/v1/admin/reviews/approve' && request.method === 'POST') {
      const auth = request.headers.get('Authorization') ?? '';
      const queryToken = url.searchParams.get('token');
      const isAuthorized = env.ADMIN_API_TOKEN && (
        constantTimeEqual(auth, `Bearer ${env.ADMIN_API_TOKEN}`) ||
        (queryToken && constantTimeEqual(queryToken, env.ADMIN_API_TOKEN))
      );
      if (!isAuthorized) {
        return jsonResponse({ error: 'Unauthorized' }, 401);
      }

      const body = (await request.json().catch(() => ({}))) as {
        id?: number;
        is_approved?: boolean;
      };

      if (!body.id || typeof body.id !== 'number') {
        return jsonResponse({ error: 'Missing or invalid review id.' }, 400);
      }

      const isApproved = body.is_approved !== false ? 1 : 0;
      await env.DB.prepare(
        'UPDATE reviews SET is_approved = ?1 WHERE id = ?2'
      )
        .bind(isApproved, body.id)
        .run();

      return jsonResponse({ ok: true, id: body.id, is_approved: isApproved });
    }

    // Admin endpoint: issue new direct license keys (for itch.io / direct sales / promos)
    if (url.pathname === '/api/v1/admin/issue' && request.method === 'POST') {
      const auth = request.headers.get('Authorization') ?? '';
      if (
        !env.ADMIN_API_TOKEN ||
        !constantTimeEqual(auth, `Bearer ${env.ADMIN_API_TOKEN}`)
      ) {
        return jsonResponse({ error: 'Unauthorized' }, 401);
      }

      const body = (await request.json().catch(() => ({}))) as {
        customer_email?: string;
        max_devices?: number;
        source?: string;
      };
      const licenseKey = generateLicenseKey();
      const licenseId = `LIC-${crypto.randomUUID().slice(0, 8).toUpperCase()}`;
      const maxDevices = body.max_devices ?? 3;
      const source = body.source ?? 'direct';
      const now = Math.floor(Date.now() / 1000);

      await env.DB.prepare(
        `INSERT INTO licenses
         (license_key, license_id, customer_email, tier, max_devices, revoked, expires_at, source, created_at)
         VALUES (?1, ?2, ?3, 'pro', ?4, 0, NULL, ?5, ?6)`,
      )
        .bind(
          licenseKey,
          licenseId,
          body.customer_email ?? null,
          maxDevices,
          source,
          now,
        )
        .run();

      return jsonResponse({
        license_key: licenseKey,
        license_id: licenseId,
        max_devices: maxDevices,
        source,
      });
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
