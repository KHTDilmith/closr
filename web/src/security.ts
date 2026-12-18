/**
 * Closr license worker — security & validation primitives.
 *
 * Extracted from `index.ts` during the v0.4.0 audit so they are small, dependency-free
 * and unit-testable (see `test-security.mjs`). Every function here is pure or only
 * depends on WebCrypto, which exists in Cloudflare Workers, browsers and Node >= 20.
 */

export function bytesToHex(bytes: Uint8Array): string {
  return Array.from(bytes)
    .map((b) => b.toString(16).padStart(2, '0'))
    .join('');
}

export function hexToBytes(hex: string): Uint8Array<ArrayBuffer> {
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

/**
 * Constant-time string comparison. The previous implementation returned early when the
 * lengths differed, leaking the secret's length. Both inputs are padded to the same
 * length and the length difference is folded into the accumulator.
 */
export function constantTimeEqual(a: string, b: string): boolean {
  const enc = new TextEncoder();
  const aBytes = enc.encode(a);
  const bBytes = enc.encode(b);
  const len = Math.max(aBytes.length, bBytes.length);
  let diff = aBytes.length ^ bBytes.length;
  for (let i = 0; i < len; i++) {
    diff |= (aBytes[i] ?? 0) ^ (bBytes[i] ?? 0);
  }
  return diff === 0;
}

// ---------------------------------------------------------------------------
// Rate limiting (per-isolate, bounded)
// ---------------------------------------------------------------------------

interface Bucket {
  count: number;
  resetAt: number;
}

export const RATE_LIMIT_MAX_KEYS = 5000;
const rateLimitMap = new Map<string, Bucket>();

/**
 * Fixed-window limiter. The old version never evicted entries, so a flood of unique
 * IPs/keys grew the Map without bound (memory exhaustion of the isolate). Expired buckets
 * are now pruned and the table is hard-capped; when full the oldest bucket is dropped.
 */
export function checkRateLimit(key: string, limit: number, windowMs = 60_000, now = Date.now()): boolean {
  const entry = rateLimitMap.get(key);
  if (!entry || entry.resetAt <= now) {
    if (rateLimitMap.size >= RATE_LIMIT_MAX_KEYS) {
      for (const [k, v] of rateLimitMap) {
        if (v.resetAt <= now) rateLimitMap.delete(k);
      }
      if (rateLimitMap.size >= RATE_LIMIT_MAX_KEYS) {
        const oldest = rateLimitMap.keys().next().value;
        if (oldest !== undefined) rateLimitMap.delete(oldest);
      }
    }
    rateLimitMap.set(key, { count: 1, resetAt: now + windowMs });
    return true;
  }
  entry.count++;
  return entry.count <= limit;
}

export function rateLimitSize(): number {
  return rateLimitMap.size;
}

export function resetRateLimits(): void {
  rateLimitMap.clear();
}

/**
 * Only trust `CF-Connecting-IP` (set by Cloudflare's edge and not client-forgeable).
 * `X-Forwarded-For` is attacker controlled and previously allowed rate-limit evasion.
 */
export function getClientIp(request: Request): string {
  const cf = request.headers.get('CF-Connecting-IP');
  return cf && cf.length <= 64 ? cf.trim() : 'unknown';
}

// ---------------------------------------------------------------------------
// Portal session cookie
// ---------------------------------------------------------------------------

const PORTAL_COOKIE = 'beside_portal_session';
export const PORTAL_SESSION_TTL_SECS = 30 * 60;

function b64urlEncode(bytes: Uint8Array): string {
  let bin = '';
  for (const b of bytes) bin += String.fromCharCode(b);
  return btoa(bin).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

function b64urlDecode(s: string): Uint8Array<ArrayBuffer> {
  const pad = s.length % 4 === 0 ? '' : '='.repeat(4 - (s.length % 4));
  const bin = atob(s.replace(/-/g, '+').replace(/_/g, '/') + pad);
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out;
}

/**
 * Domain-separated HMAC key. The vendor Ed25519 signing seed was previously used directly as
 * the HMAC key for session cookies (key reuse across algorithms). We now derive an independent
 * subkey: HMAC-SHA256(seed, "closr/portal-session/v1").
 */
async function deriveSessionKey(secretSeedHex: string, usage: KeyUsage[]): Promise<CryptoKey> {
  const seed = hexToBytes(secretSeedHex);
  const root = await crypto.subtle.importKey('raw', seed, { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
  const sub = await crypto.subtle.sign('HMAC', root, new TextEncoder().encode('closr/portal-session/v1'));
  return crypto.subtle.importKey('raw', sub, { name: 'HMAC', hash: 'SHA-256' }, false, usage);
}

export async function createPortalSessionCookie(
  licenseKey: string,
  secretSeedHex: string,
  nowSecs = Math.floor(Date.now() / 1000),
): Promise<string> {
  const payload = new TextEncoder().encode(JSON.stringify({ key: licenseKey, exp: nowSecs + PORTAL_SESSION_TTL_SECS }));
  const payloadB64 = b64urlEncode(payload); // UTF-8 safe (btoa(string) threw on non-Latin1)
  const key = await deriveSessionKey(secretSeedHex, ['sign']);
  const sig = await crypto.subtle.sign('HMAC', key, new TextEncoder().encode(payloadB64));
  return `${PORTAL_COOKIE}=${payloadB64}.${b64urlEncode(new Uint8Array(sig))}; Path=/; Max-Age=${PORTAL_SESSION_TTL_SECS}; HttpOnly; Secure; SameSite=Strict`;
}

export function readCookie(header: string, name: string): string | null {
  for (const part of header.split(';')) {
    const idx = part.indexOf('=');
    if (idx === -1) continue;
    if (part.slice(0, idx).trim() === name) return part.slice(idx + 1).trim();
  }
  return null;
}

export async function verifyPortalSessionCookie(
  request: Request,
  secretSeedHex: string,
  nowSecs = Math.floor(Date.now() / 1000),
): Promise<string | null> {
  const token = readCookie(request.headers.get('Cookie') || '', PORTAL_COOKIE);
  if (!token) return null;
  const parts = token.split('.');
  if (parts.length !== 2) return null;
  const [payloadB64, sigB64] = parts;
  try {
    const key = await deriveSessionKey(secretSeedHex, ['verify']);
    const ok = await crypto.subtle.verify('HMAC', key, b64urlDecode(sigB64), new TextEncoder().encode(payloadB64));
    if (!ok) return null;
    const parsed = JSON.parse(new TextDecoder().decode(b64urlDecode(payloadB64))) as { key?: string; exp?: number };
    if (!parsed.key || typeof parsed.exp !== 'number' || parsed.exp < nowSecs) return null;
    return parsed.key;
  } catch {
    return null;
  }
}

// ---------------------------------------------------------------------------
// Input validation
// ---------------------------------------------------------------------------

export const MAX_LICENSE_KEY_LEN = 128;
export const DEVICE_TYPES = ['phone', 'tablet', 'laptop', 'desktop'] as const;
/** Sources an admin may mint. `gumroad` is deliberately excluded: those rows are re-verified
 *  (and revoked) against Gumroad, so minting one by hand silently self-destructs. */
export const ADMIN_LICENSE_SOURCES = ['direct', 'itch', 'promo', 'lemonsqueezy', 'team', 'enterprise'] as const;

export function normalizeLicenseKey(raw: unknown): string {
  if (typeof raw !== 'string') return '';
  const key = raw.trim();
  return key.length > MAX_LICENSE_KEY_LEN ? '' : key;
}

export function normalizeDeviceType(raw: unknown): string {
  const t = typeof raw === 'string' ? raw.trim().toLowerCase() : '';
  if ((DEVICE_TYPES as readonly string[]).includes(t)) return t;
  return t === 'android' ? 'phone' : 'desktop';
}

export function normalizeDeviceName(raw: unknown): string {
  const name = typeof raw === 'string' ? raw : '';
  // strip control characters, then trim/limit
  const cleaned = name.replace(/[\u0000-\u001f\u007f]/g, '').trim().slice(0, 64);
  return cleaned || 'Closr Device';
}

export function parseMaxDevices(raw: unknown, fallback = 3, ceiling = 1000): number | null {
  if (raw === undefined || raw === null) return fallback;
  if (typeof raw !== 'number' || !Number.isInteger(raw) || raw < 1 || raw > ceiling) return null;
  return raw;
}

export function isValidEmail(raw: unknown): raw is string {
  return typeof raw === 'string' && raw.length <= 254 && /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(raw);
}

export function maskFingerprint(fp: string): string {
  return fp.length > 16 ? `${fp.slice(0, 8)}…${fp.slice(-8)}` : fp;
}

export function csvEscape(value: unknown): string {
  let s = value === null || value === undefined ? '' : String(value);
  // neutralise spreadsheet formula injection (=, +, -, @, tab, CR)
  if (/^[=+\-@\t\r]/.test(s)) s = `'${s}`;
  return /[",\n\r]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s;
}
