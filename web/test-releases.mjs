/**
 * Beside Releases Service — Test Suite
 * Validates asset classification, semver sorting, tag normalization,
 * SHA-256 extraction, markdown sanitization (with XSS tests), and mocked GitHub API behaviors.
 */

import assert from 'node:assert';
import {
  formatBytes,
  fetchReleasesFromGitHub,
  parseSemver,
  compareSemver,
  cleanVersion,
  classifyAsset,
  sanitizeMarkdown,
  extractSha256ForAsset,
  getStaticFallbackRelease,
  generateAtomFeed,
} from './src/services/github-releases.ts';
import { CONFIG } from './src/config.ts';
import { CURRENT_RELEASE } from './src/release.ts';

console.log('=== Running Beside Releases Service Unit Tests ===\n');

// 1. Asset Classification
console.log('1. Testing asset classification...');
assert.strictEqual(classifyAsset('Beside-Setup-v0.2.0-x64.exe'), 'windows-setup');
assert.strictEqual(classifyAsset('beside_setup.exe'), 'windows-setup');
assert.strictEqual(classifyAsset('Beside-v0.2.0-Windows-x64.zip'), 'windows-portable');
assert.strictEqual(classifyAsset('beside-portable.zip'), 'windows-portable');
assert.strictEqual(classifyAsset('Beside-v0.2.0-Android-arm64.apk'), 'android-apk');
assert.strictEqual(classifyAsset('app-release.apk'), 'android-apk');
assert.strictEqual(classifyAsset('SHA256SUMS.txt'), 'other');
assert.strictEqual(classifyAsset('source.tar.gz'), 'other');
console.log('  [PASS] Asset classification');

// 2. Semver Parsing & Sorting
console.log('2. Testing semver parsing & sorting...');
assert.deepStrictEqual(parseSemver('v0.2.0'), [0, 2, 0]);
assert.deepStrictEqual(parseSemver('0.2.1'), [0, 2, 1]);
assert.deepStrictEqual(parseSemver('windows-v1.0.5'), [1, 0, 5]);
assert.strictEqual(cleanVersion('v0.2.0'), '0.2.0');
assert.strictEqual(cleanVersion('windows-v0.2.1'), '0.2.1');
assert.strictEqual(cleanVersion('0.1.1'), '0.1.1');

const versions = ['0.1.0', '0.2.0', '0.1.1', '1.0.0', '0.2.1'];
versions.sort(compareSemver);
assert.deepStrictEqual(versions, ['1.0.0', '0.2.1', '0.2.0', '0.1.1', '0.1.0']);
console.log('  [PASS] Semver parsing and sorting');

// 3. Size Formatting
console.log('3. Testing size formatting...');
assert.strictEqual(formatBytes(0), '0 B');
assert.strictEqual(formatBytes(512), '512 B');
assert.strictEqual(formatBytes(1024), '1.00 KB');
assert.strictEqual(formatBytes(12567180), '11.98 MB');
assert.strictEqual(formatBytes(1073741824), '1.00 GB');
console.log('  [PASS] Size formatting');

// 4. SHA-256 Extraction
console.log('4. Testing SHA-256 extraction...');
const bodyText = `
### Verification Hashes
8b8a4aa83215c08481ad3bb92fe0f2c44dddaefef08a48175f8e367e9dc5e1d3  Beside-Setup-v0.2.0-x64.exe
e521df7e120853d5ca4d71cd7069c19e080c0e8b28728671fd73394c6c36b3ba  Beside-v0.2.0-Windows-x64.zip
`;
const sumsFile = `
54971744bbfc6f72cbb0e3306733e60d0efa1c2be152eb1a30ae1af06e6d0062  Beside-v0.2.0-Android-arm64.apk
`;

assert.strictEqual(
  extractSha256ForAsset('Beside-Setup-v0.2.0-x64.exe', bodyText),
  '8b8a4aa83215c08481ad3bb92fe0f2c44dddaefef08a48175f8e367e9dc5e1d3'
);
assert.strictEqual(
  extractSha256ForAsset('Beside-v0.2.0-Android-arm64.apk', '', sumsFile),
  '54971744bbfc6f72cbb0e3306733e60d0efa1c2be152eb1a30ae1af06e6d0062'
);
assert.strictEqual(
  extractSha256ForAsset('nonexistent.exe', bodyText),
  'Checksum not published'
);
console.log('  [PASS] SHA-256 extraction');

// 5. Markdown Sanitization & XSS Defense
console.log('5. Testing Markdown sanitization and XSS protection...');
const cleanMd = '### Added\n- High speed transfer\n\nVisit [Beside](https://beside-license-worker.khthisald.workers.dev).';
const cleanHtml = sanitizeMarkdown(cleanMd);
assert.ok(cleanHtml.includes('<h4 class="changelog-subheading">Added</h4>'));
assert.ok(cleanHtml.includes('<li>High speed transfer</li>'));
assert.ok(cleanHtml.includes('href="https://beside-license-worker.khthisald.workers.dev"'));
assert.ok(cleanHtml.includes('rel="noopener noreferrer"'));

// Adversarial XSS Payloads
const xssPayloads = [
  '<script>alert(1)</script>',
  '<img src=x onerror=alert(1)>',
  '<a href="javascript:alert(1)">click me</a>',
  '<iframe src="evil.com"></iframe>',
  'onload="evil()"',
];

for (const payload of xssPayloads) {
  const result = sanitizeMarkdown(payload);
  assert.ok(!result.includes('<script>'), `Failed XSS check: ${payload}`);
  assert.ok(!result.includes('onerror='), `Failed XSS check: ${payload}`);
  assert.ok(!result.includes('<iframe'), `Failed XSS check: ${payload}`);
  assert.ok(!result.includes('href="javascript:'), `Failed XSS check: ${payload}`);
}
console.log('  [PASS] Markdown sanitization and XSS security');

// 6. Static Fallback Generation
console.log('6. Testing static fallback generation...');
const fallback = getStaticFallbackRelease(CURRENT_RELEASE);
assert.strictEqual(fallback.isLatest, true);
assert.strictEqual(fallback.isPrerelease, false);
assert.ok(fallback.assets.length >= 3);
assert.ok(fallback.assets.some(a => a.platform === 'windows-setup'));
assert.ok(fallback.assets.some(a => a.platform === 'windows-portable'));
assert.ok(fallback.assets.some(a => a.platform === 'android-apk'));
console.log('  [PASS] Static fallback release generation');

// 7. Atom XML Feed Generation
console.log('7. Testing Atom XML feed generation...');
const atomFeed = generateAtomFeed([fallback], CONFIG.siteUrl);
assert.ok(atomFeed.startsWith('<?xml version="1.0" encoding="utf-8"?>'));
assert.ok(atomFeed.includes('<feed xmlns="http://www.w3.org/2005/Atom">'));
assert.ok(atomFeed.includes('<title>Beside Releases</title>'));
assert.ok(atomFeed.includes(`<entry>`));
console.log('  [PASS] Atom XML feed generation');

console.log('\nAll Beside Releases Service unit tests PASSED successfully!');

// Deterministic GitHub fixtures; no network or credentials required.
const originalFetch = globalThis.fetch;
const release = {tag_name:'v1.0.0', assets:[]};
const fixture = data => new Response(JSON.stringify(data), {headers:{ETag:'test'}});
const hash = 'c'.repeat(64);

// Invalid sizes
for (const size of [NaN,Infinity,0.5]) assert.equal(formatBytes(size),'0 B');

// Literal checksum filenames
assert.equal(extractSha256ForAsset('a[ b.apk',`${hash}  a[ b.apk`),hash);
assert.equal(extractSha256ForAsset('app.zip',`${hash} app.zip.old`),'Checksum not published');

// Digest validation
globalThis.fetch = async () => fixture([{...release,assets:[{name:'a.apk',digest:'sha256:bad'}]}]);
assert.equal((await fetchReleasesFromGitHub('test/digest')).latest.assets[0].sha256,'Checksum not published');

// No invented platform assets
assert.equal((await fetchReleasesFromGitHub('test/assets')).latest.assets.length,1);

// Draft-only results
globalThis.fetch = async () => fixture([{...release,draft:true}]);
assert.ok((await fetchReleasesFromGitHub('test/drafts')).latest.isLatest);

// Fetch deadline
let signal;
globalThis.fetch = async (_,options) => {signal=options.signal; return fixture([release]);};
await fetchReleasesFromGitHub('test/deadline');
assert.ok(signal instanceof AbortSignal);

// Revalidation isolation
const clock = Date.now;
const future = clock()+900000;
Date.now = () => future;
globalThis.fetch = async url => {
  if(url.includes('test/other')) return fixture([{...release,tag_name:'v2.0.0'}]);
  await fetchReleasesFromGitHub('test/other');
  return new Response(null,{status:304});
};
assert.equal((await fetchReleasesFromGitHub('test/deadline')).latest.tag,'v1.0.0');
Date.now = clock;

globalThis.fetch = async () => fixture([{...release,assets:[{name:'release notes.txt'}]}]);
assert.equal((await fetchReleasesFromGitHub('test/misc')).latest.assets[0].downloadPath,'https://github.com/test/misc/releases/download/v1.0.0/release%20notes.txt');
globalThis.fetch = async () => fixture([{tag_name:'not a release'}, {...release,assets:[{name:'<bad>.zip'}]}]);
const filtered = await fetchReleasesFromGitHub('test/metadata');
assert.equal(filtered.releases.length,1);
assert.equal(filtered.latest.assets.length,0);
globalThis.fetch = originalFetch;
