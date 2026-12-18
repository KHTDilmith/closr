// Unit tests for src/security.ts — run via `npm run test:security`
// (bundles the TS module with esbuild first, then executes with the built-in node:test runner).
import test from 'node:test';
import assert from 'node:assert/strict';
import * as sec from './dist/security.mjs';

const SEED = '11'.repeat(32);
const req = (headers) => new Request('https://example.test/', { headers });

test('constantTimeEqual: equal, unequal, different lengths', () => {
  assert.equal(sec.constantTimeEqual('Bearer abc', 'Bearer abc'), true);
  assert.equal(sec.constantTimeEqual('Bearer abc', 'Bearer abd'), false);
  assert.equal(sec.constantTimeEqual('a', 'abc'), false);
  assert.equal(sec.constantTimeEqual('', ''), true);
});

test('hex helpers round-trip and reject garbage', () => {
  assert.equal(sec.bytesToHex(sec.hexToBytes('00ff10')), '00ff10');
  assert.throws(() => sec.hexToBytes('zz'));
  assert.throws(() => sec.hexToBytes('abc'));
});

test('rate limiter blocks after limit and resets after the window', () => {
  sec.resetRateLimits();
  for (let i = 0; i < 3; i++) assert.equal(sec.checkRateLimit('k', 3, 1000, 0), true);
  assert.equal(sec.checkRateLimit('k', 3, 1000, 10), false);
  assert.equal(sec.checkRateLimit('k', 3, 1000, 1001), true);
});

test('rate limiter table is bounded (memory-leak regression)', () => {
  sec.resetRateLimits();
  for (let i = 0; i < sec.RATE_LIMIT_MAX_KEYS * 2; i++) sec.checkRateLimit(`ip:${i}`, 5, 60000, 0);
  assert.ok(sec.rateLimitSize() <= sec.RATE_LIMIT_MAX_KEYS);
});

test('client IP: ignores spoofable X-Forwarded-For', () => {
  assert.equal(sec.getClientIp(req({ 'X-Forwarded-For': '1.2.3.4' })), 'unknown');
  assert.equal(sec.getClientIp(req({ 'CF-Connecting-IP': '9.9.9.9', 'X-Forwarded-For': '1.2.3.4' })), '9.9.9.9');
});

test('portal cookie: round trip, tamper, expiry, wrong secret, unicode key', async () => {
  const now = 1_700_000_000;
  const cookie = await sec.createPortalSessionCookie('BESIDE-PRO-ÄÖÜ-1', SEED, now);
  const pair = cookie.split(';')[0];
  assert.ok(cookie.includes('HttpOnly') && cookie.includes('Secure') && cookie.includes('SameSite=Strict'));
  assert.equal(await sec.verifyPortalSessionCookie(req({ Cookie: pair }), SEED, now + 10), 'BESIDE-PRO-ÄÖÜ-1');
  assert.equal(await sec.verifyPortalSessionCookie(req({ Cookie: pair }), SEED, now + 31 * 60), null);
  assert.equal(await sec.verifyPortalSessionCookie(req({ Cookie: pair }), '22'.repeat(32), now + 10), null);
  const [name, token] = pair.split('=');
  const tampered = `${name}=${token.slice(0, -2)}AA`;
  assert.equal(await sec.verifyPortalSessionCookie(req({ Cookie: tampered }), SEED, now + 10), null);
  // cookie-name suffix confusion must not authenticate
  assert.equal(await sec.verifyPortalSessionCookie(req({ Cookie: `x${pair}` }), SEED, now + 10), null);
});

test('validators', () => {
  assert.equal(sec.parseMaxDevices(undefined), 3);
  assert.equal(sec.parseMaxDevices(5), 5);
  for (const bad of [0, -1, 1.5, 1001, '3', NaN]) assert.equal(sec.parseMaxDevices(bad), null);
  assert.equal(sec.normalizeLicenseKey('  K  '), 'K');
  assert.equal(sec.normalizeLicenseKey('x'.repeat(500)), '');
  assert.equal(sec.normalizeLicenseKey(42), '');
  assert.equal(sec.normalizeDeviceType('LAPTOP'), 'laptop');
  assert.equal(sec.normalizeDeviceType('<script>'), 'desktop');
  assert.equal(sec.normalizeDeviceName('Bob\u0000\nPC'), 'BobPC');
  assert.equal(sec.normalizeDeviceName('  '), 'Closr Device');
  assert.ok(sec.isValidEmail('a@b.co'));
  assert.ok(!sec.isValidEmail('nope'));
  assert.ok(!sec.ADMIN_LICENSE_SOURCES.includes('gumroad'));
});

test('csvEscape neutralises formula injection and quotes', () => {
  assert.equal(sec.csvEscape('=cmd|calc'), "'=cmd|calc");
  assert.equal(sec.csvEscape('a,b'), '"a,b"');
  assert.equal(sec.csvEscape('say "hi"'), '"say ""hi"""');
  assert.equal(sec.csvEscape(null), '');
});

test('maskFingerprint hides the middle of a 64-char fingerprint', () => {
  const fp = 'a'.repeat(32) + 'b'.repeat(32);
  assert.equal(sec.maskFingerprint(fp), `${'a'.repeat(8)}…${'b'.repeat(8)}`);
});
