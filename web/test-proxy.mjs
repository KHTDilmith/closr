/**
 * Beside License Worker — Release Proxy Unit Tests
 * Tests platform allowlisting, actions, Cache-Control, ETag/304, and upstream error handling.
 */

import assert from 'node:assert';
import worker from './dist/worker.mjs';

const mockFeed = {
  schemaVersion: 1,
  platform: 'windows',
  channel: 'stable',
  version: '0.2.0',
  buildNumber: 11,
  releaseDate: '2026-11-01',
  artifacts: {}
};

const mockHistory = [mockFeed];

// Mock global fetch for upstream release feeds
const originalFetch = globalThis.fetch;

let fetchCallLog = [];
let mockUpstreamStatus = 200;
let mockUpstreamBody = JSON.stringify(mockFeed);
let mockUpstreamETag = '"etag-v0.2.0-win"';

globalThis.fetch = async (url, options = {}) => {
  const urlStr = String(url);
  fetchCallLog.push({ url: urlStr, options });

  if (urlStr.includes('/releases/')) {
    if (options.headers?.get?.('If-None-Match') === mockUpstreamETag) {
      return new Response(null, {
        status: 304,
        headers: { ETag: mockUpstreamETag }
      });
    }

    if (mockUpstreamStatus !== 200) {
      return new Response(mockUpstreamBody, {
        status: mockUpstreamStatus,
        headers: { 'Content-Type': 'text/plain' }
      });
    }

    const isHistory = urlStr.endsWith('history.json');
    return new Response(isHistory ? JSON.stringify(mockHistory) : mockUpstreamBody, {
      status: 200,
      headers: {
        'Content-Type': 'application/json',
        'ETag': mockUpstreamETag
      }
    });
  }

  return originalFetch(url, options);
};

const dummyEnv = {
  RELEASES_STATIC_BASE_URL: 'https://test-pages.github.io/releases-repo',
  DB: {
    prepare: () => ({ bind: () => ({ run: async () => {}, first: async () => null, all: async () => [] }) })
  }
};

const ctx = {
  waitUntil: () => {},
  passThroughOnException: () => {}
};

async function runTests() {
  console.log('=== Running Beside Worker Release Proxy Tests ===\n');
  let passed = 0;

  function test(name, fn) {
    try {
      fn();
      console.log(`[PASS] ${name}`);
      passed++;
    } catch (e) {
      console.error(`[FAIL] ${name}: ${e.message}`);
      throw e;
    }
  }

  async function asyncTest(name, fn) {
    try {
      await fn();
      console.log(`[PASS] ${name}`);
      passed++;
    } catch (e) {
      console.error(`[FAIL] ${name}: ${e.message}`);
      throw e;
    }
  }

  // 1. Allowed platform: Windows latest
  await asyncTest('Allowed platform (windows latest) returns 200 and feed data', async () => {
    fetchCallLog = [];
    mockUpstreamStatus = 200;
    mockUpstreamBody = JSON.stringify(mockFeed);

    const req = new Request('https://beside-worker.dev/api/v1/releases/windows/latest', { method: 'GET' });
    const res = await worker.fetch(req, dummyEnv, ctx);
    assert.strictEqual(res.status, 200);

    const data = await res.json();
    assert.strictEqual(data.platform, 'windows');
    assert.strictEqual(data.version, '0.2.0');
    assert.strictEqual(fetchCallLog.length, 1);
    assert.ok(fetchCallLog[0].url.endsWith('/releases/windows/latest.json'));
  });

  // 2. Allowed platform: Android latest
  await asyncTest('Allowed platform (android latest) returns 200 and routes correctly', async () => {
    fetchCallLog = [];
    mockUpstreamStatus = 200;
    mockUpstreamBody = JSON.stringify({ ...mockFeed, platform: 'android' });

    const req = new Request('https://beside-worker.dev/api/v1/releases/android/latest', { method: 'GET' });
    const res = await worker.fetch(req, dummyEnv, ctx);
    assert.strictEqual(res.status, 200);

    const data = await res.json();
    assert.strictEqual(data.platform, 'android');
    assert.ok(fetchCallLog[0].url.endsWith('/releases/android/latest.json'));
  });

  // 3. Allowed platform: Windows history
  await asyncTest('Allowed platform (windows history) returns 200 history array', async () => {
    fetchCallLog = [];
    mockUpstreamStatus = 200;

    const req = new Request('https://beside-worker.dev/api/v1/releases/windows/history', { method: 'GET' });
    const res = await worker.fetch(req, dummyEnv, ctx);
    assert.strictEqual(res.status, 200);

    const data = await res.json();
    assert.ok(Array.isArray(data));
    assert.ok(fetchCallLog[0].url.endsWith('/releases/windows/history.json'));
  });

  // 4. Platform allowlist: Rejects non-allowlisted platforms with 400
  const forbiddenPlatforms = ['macos', 'ios', 'linux', 'freebsd', 'unknown'];
  for (const plat of forbiddenPlatforms) {
    await asyncTest(`Strict platform allowlist: rejects '${plat}' with HTTP 400`, async () => {
      fetchCallLog = [];
      const req = new Request(`https://beside-worker.dev/api/v1/releases/${plat}/latest`, { method: 'GET' });
      const res = await worker.fetch(req, dummyEnv, ctx);
      assert.strictEqual(res.status, 400);

      const err = await res.json();
      assert.ok(err.error.includes(`Unsupported platform '${plat}'`));
      assert.strictEqual(fetchCallLog.length, 0, 'No upstream fetch must be made for invalid platform');
    });
  }

  // 5. Action allowlist: Rejects unsupported actions with 400
  await asyncTest("Strict action allowlist: rejects invalid action 'admin' with HTTP 400", async () => {
    fetchCallLog = [];
    const req = new Request('https://beside-worker.dev/api/v1/releases/windows/admin', { method: 'GET' });
    const res = await worker.fetch(req, dummyEnv, ctx);
    assert.strictEqual(res.status, 400);

    const err = await res.json();
    assert.ok(err.error.includes("Unsupported action 'admin'"));
    assert.strictEqual(fetchCallLog.length, 0);
  });

  // 6. Cache headers: verifies max-age=300, stale-while-revalidate, stale-if-error
  await asyncTest('Cache headers: verifies max-age=300, stale-while-revalidate=600, stale-if-error=86400', async () => {
    mockUpstreamStatus = 200;
    mockUpstreamBody = JSON.stringify(mockFeed);
    mockUpstreamETag = '"etag-fixed-123"';

    const req = new Request('https://beside-worker.dev/api/v1/releases/windows/latest', { method: 'GET' });
    const res = await worker.fetch(req, dummyEnv, ctx);
    assert.strictEqual(res.status, 200);

    const cacheControl = res.headers.get('Cache-Control');
    assert.ok(cacheControl, 'Cache-Control header missing');
    assert.ok(cacheControl.includes('public'), 'Cache-Control missing public');
    assert.ok(cacheControl.includes('max-age=300'), 'Cache-Control missing max-age=300');
    assert.ok(cacheControl.includes('stale-while-revalidate=600'), 'Cache-Control missing stale-while-revalidate=600');
    assert.ok(cacheControl.includes('stale-if-error=86400'), 'Cache-Control missing stale-if-error=86400');
    assert.strictEqual(res.headers.get('ETag'), '"etag-fixed-123"');
  });

  // 7. ETag / 304 handling
  await asyncTest('ETag / 304: returns HTTP 304 Not Modified when If-None-Match matches ETag', async () => {
    const req = new Request('https://beside-worker.dev/api/v1/releases/windows/latest', {
      method: 'GET',
      headers: { 'If-None-Match': '"etag-fixed-123"' }
    });
    const res = await worker.fetch(req, dummyEnv, ctx);
    assert.strictEqual(res.status, 304);
    assert.strictEqual(res.headers.get('ETag'), '"etag-fixed-123"');
    const cc = res.headers.get('Cache-Control');
    assert.ok(cc && cc.includes('max-age=300'));
  });

  // 8. Upstream 5xx handling
  await asyncTest('Upstream 500 error: returns 502 with JSON error details', async () => {
    mockUpstreamStatus = 500;
    mockUpstreamBody = 'Internal Server Error';

    const req = new Request('https://beside-worker.dev/api/v1/releases/windows/latest', { method: 'GET' });
    const res = await worker.fetch(req, dummyEnv, ctx);
    assert.strictEqual(res.status, 502);

    const err = await res.json();
    assert.ok(err.error.includes('Upstream feed returned status 500'));
  });

  // 9. Upstream malformed JSON handling
  await asyncTest('Upstream malformed JSON: returns 502 Bad Gateway', async () => {
    mockUpstreamStatus = 200;
    mockUpstreamBody = '<html>Truncated JSON payload';

    const req = new Request('https://beside-worker.dev/api/v1/releases/windows/latest', { method: 'GET' });
    const res = await worker.fetch(req, dummyEnv, ctx);
    assert.strictEqual(res.status, 502);

    const err = await res.json();
    assert.strictEqual(err.error, 'Upstream feed returned invalid JSON');
  });

  console.log(`\nAll ${passed} Worker Release Proxy tests PASSED successfully!`);
}

runTests().catch((e) => {
  console.error('\nWorker unit test failed:', e);
  process.exit(1);
});
