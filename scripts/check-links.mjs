/**
 * Beside — Worker Link Crawler & Route Health Checker
 * Crawls and validates all internal and external routes served by the Cloudflare Worker:
 *   - / (Home)
 *   - /releases (Version History)
 *   - /releases.atom (Atom Feed)
 *   - /api/releases & /api/releases/latest & /latest.json
 *   - /download/* (/download/windows, /download/windows-portable, /download/android, /download/sourceforge)
 *   - /download/sourceforge/windows & /download/sourceforge/android
 *   - /buy/gumroad, /buy/itch, /buy/lemonsqueezy
 *   - /support, /support/desktop, /support/mobile
 *   - /security, /privacy, /terms, /refunds, /devices
 *
 * Usage:
 *   node scripts/check-links.mjs
 */

import assert from 'node:assert';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const ROOT = path.resolve(__dirname, '..');

// Import built worker bundle
const workerPath = path.join(ROOT, 'web', 'dist', 'worker.mjs');
const workerModule = await import(`file://${workerPath.replace(/\\/g, '/')}`);
const worker = workerModule.default;

const mockEnv = {
  DB: {
    prepare: () => ({
      bind: () => ({
        first: async () => null,
        all: async () => ({ results: [] }),
        run: async () => ({ meta: { changes: 1 } }),
      }),
    }),
  },
  VENDOR_PRIVATE_KEY_SEED_HEX: '00'.repeat(32),
  GUMROAD_STORE_URL: 'https://thismalabs.gumroad.com/l/beside-pro',
  ITCH_STORE_URL: 'https://thisma-labs.itch.io/beside',
  SOURCEFORGE_WINDOWS_URL: 'https://sourceforge.net/projects/beside-windows',
  SOURCEFORGE_ANDROID_URL: 'https://sourceforge.net/projects/beside-android',
  GITHUB_REPO: 'thisma-labs/beside-windows-support',
};

const BASE = 'https://beside-license-worker.khthisald.workers.dev';

const routesToTest = [
  { path: '/', expectedStatus: 200, type: 'html' },
  { path: '/releases', expectedStatus: 200, type: 'html' },
  { path: '/releases.atom', expectedStatus: 200, type: 'xml' },
  { path: '/api/releases', expectedStatus: 200, type: 'json' },
  { path: '/api/releases/latest', expectedStatus: 200, type: 'json' },
  { path: '/latest.json', expectedStatus: 200, type: 'json' },
  { path: '/release.json', expectedStatus: 200, type: 'json' },
  { path: '/download/windows', expectedStatus: 302, type: 'redirect' },
  { path: '/download/windows-portable', expectedStatus: 302, type: 'redirect' },
  { path: '/download/android', expectedStatus: 302, type: 'redirect' },
  { path: '/download/sourceforge', expectedStatus: 200, type: 'html' },
  { path: '/download/sourceforge/windows', expectedStatus: 302, type: 'redirect' },
  { path: '/download/sourceforge/android', expectedStatus: 302, type: 'redirect' },
  { path: '/buy/gumroad', expectedStatus: 302, type: 'redirect' },
  { path: '/buy/itch', expectedStatus: 302, type: 'redirect' },
  { path: '/buy/lemonsqueezy', expectedStatus: 302, type: 'redirect' },
  { path: '/support', expectedStatus: 200, type: 'html' },
  { path: '/support/desktop', expectedStatus: 200, type: 'html' },
  { path: '/support/mobile', expectedStatus: 200, type: 'html' },
  { path: '/security', expectedStatus: 200, type: 'html' },
  { path: '/privacy', expectedStatus: 200, type: 'html' },
  { path: '/terms', expectedStatus: 200, type: 'html' },
  { path: '/refunds', expectedStatus: 200, type: 'html' },
  { path: '/devices', expectedStatus: 200, type: 'html' },
  { path: '/robots.txt', expectedStatus: 200, type: 'text' },
  { path: '/sitemap.xml', expectedStatus: 200, type: 'xml' },
];

console.log('=== Checking Beside Worker Link Crawler & Route Health ===\n');

let passCount = 0;
let failCount = 0;

for (const r of routesToTest) {
  const reqUrl = `${BASE}${r.path}`;
  const req = new Request(reqUrl, { method: 'GET' });
  const res = await worker.fetch(req, mockEnv);

  const status = res.status;
  if (status === r.expectedStatus) {
    console.log(`[PASS] ${r.path} -> HTTP ${status} (expected ${r.expectedStatus})`);
    passCount++;

    // If redirect, log target
    if (status === 302) {
      const loc = res.headers.get('Location');
      console.log(`       Redirect target: ${loc}`);
    }
  } else {
    console.error(`[FAIL] ${r.path} -> HTTP ${status} (expected ${r.expectedStatus})`);
    failCount++;
  }
}

console.log('\n----------------------------------------');
console.log(`Summary: ${passCount} PASSED, ${failCount} FAILED.`);

if (failCount > 0) {
  process.exit(1);
} else {
  console.log('All Beside Worker route and link health checks PASSED!\n');
}
