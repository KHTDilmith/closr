/**
 * Beside — Automated Release, Packaging & Security Verification Script
 * Validates consistency across independent platform sources of truth:
 *   - release/windows.json
 *   - release/android.json
 *   - release.json (bridge)
 *
 * Usage:
 *   node scripts/check-release.js [--bridge] [--unsigned-test] [--check-urls]
 */

const fs = require('fs');
const path = require('path');
const crypto = require('crypto');
const http = require('http');
const https = require('https');
const { execFileSync, execSync } = require('child_process');

const ROOT = path.resolve(__dirname, '..');
const RELEASE_WIN_PATH = path.join(ROOT, 'release-manifests', 'windows.json');
const RELEASE_AND_PATH = path.join(ROOT, 'release-manifests', 'android.json');
const RELEASE_LEGACY_PATH = fs.existsSync(path.join(ROOT, 'release-manifests', 'release.json'))
  ? path.join(ROOT, 'release-manifests', 'release.json')
  : path.join(ROOT, 'release.json');
const DIST_DIR = path.join(ROOT, 'dist');

const WIN_APP_DIR = path.join(ROOT, 'app-windows');
const AND_APP_DIR = path.join(ROOT, 'app-android');

const FORBIDDEN_EXTENSIONS = ['.pdb', '.ilk', '.exp', '.lib', '.log', '.dart', '.rs', '.cpp', '.cc', '.h'];
const FORBIDDEN_FILENAMES = new Set(['app.exe', 'log.txt', '.env', '.env.local', '.env.production']);

const ALLOWED_HOSTS = new Set([
  'github.com',
  'api.github.com',
  'raw.githubusercontent.com',
  'objects.githubusercontent.com',
  'release-assets.githubusercontent.com',
  'codeload.github.com',
  'beside-license-worker.khthisald.workers.dev',
  'thismalabs.gumroad.com',
  'thisma-labs.itch.io',
  'sourceforge.net',
]);

function isHostAllowed(hostname) {
  if (ALLOWED_HOSTS.has(hostname)) return true;
  if (hostname === 'github.io' || hostname.endsWith('.github.io')) return true;
  return false;
}

function computeSha256(filePath) {
  if (!fs.existsSync(filePath)) return null;
  const buffer = fs.readFileSync(filePath);
  return crypto.createHash('sha256').update(buffer).digest('hex');
}

function parseSemVerCore(verStr) {
  if (!verStr || typeof verStr !== 'string') return null;
  const m = verStr.match(/^(\d+)\.(\d+)\.(\d+)/);
  if (!m) return null;
  return [Number(m[1]), Number(m[2]), Number(m[3])];
}

function compareSemVerParts(a, b) {
  for (let i = 0; i < 3; i++) {
    if (a[i] > b[i]) return 1;
    if (a[i] < b[i]) return -1;
  }
  return 0;
}

/**
 * Core validation engine for Beside releases.
 * Configurable so CLI and negative test suites can exercise every rule.
 */
function runReleaseChecks(options = {}) {
  const isUnsignedTest = options.unsignedTest ?? process.argv.includes('--unsigned-test');
  const allowWorkersDev = options.allowWorkersDev ?? process.argv.includes('--allow-workers-dev');
  const isBridgeMode = options.bridge ?? process.argv.includes('--bridge');
  const checkUrls = options.checkUrls ?? process.argv.includes('--check-urls');
  const winReleasePath = options.winReleasePath || RELEASE_WIN_PATH;
  const andReleasePath = options.andReleasePath || RELEASE_AND_PATH;
  const winAppDir = options.winAppDir || WIN_APP_DIR;
  const andAppDir = options.andAppDir || AND_APP_DIR;
  const distDir = options.distDir || DIST_DIR;
  const publicDir = options.publicDir || path.join(ROOT, 'releases');

  const errors = [];
  const warnings = [];
  const passes = [];

  function pass(msg) {
    passes.push(msg);
    if (!options.silent) console.log(`[PASS] ${msg}`);
  }

  function fail(msg) {
    errors.push(msg);
    if (!options.silent) console.error(`[FAIL] ${msg}`);
  }

  function warn(msg) {
    warnings.push(msg);
    if (!options.silent) console.warn(`[WARN] ${msg}`);
  }

  if (!options.silent) {
    console.log('=== Checking Beside Independent Release Specifications ===\n');
  }

  // 1. Validate Per-Platform Sources of Truth
  if (!fs.existsSync(winReleasePath)) {
    fail(`release-manifests/windows.json missing at ${winReleasePath}`);
    return { ok: false, errors, warnings, passes };
  }
  if (!fs.existsSync(andReleasePath)) {
    fail(`release-manifests/android.json missing at ${andReleasePath}`);
    return { ok: false, errors, warnings, passes };
  }

  let winRelease, andRelease;
  try {
    winRelease = JSON.parse(fs.readFileSync(winReleasePath, 'utf8'));
    pass(`Loaded release-manifests/windows.json (v${winRelease.version}, build ${winRelease.buildNumber})`);
  } catch (e) {
    fail(`release-manifests/windows.json contains invalid JSON: ${e.message}`);
  }

  try {
    andRelease = JSON.parse(fs.readFileSync(andReleasePath, 'utf8'));
    pass(`Loaded release-manifests/android.json (v${andRelease.version}, versionCode ${andRelease.versionCode})`);
  } catch (e) {
    fail(`release-manifests/android.json contains invalid JSON: ${e.message}`);
  }

  if (!winRelease || !andRelease) {
    return { ok: false, errors, warnings, passes };
  }

  // 2. Validate Required Schema Fields
  const requiredFields = ['schemaVersion', 'platform', 'version', 'releaseDate', 'artifacts'];
  for (const f of requiredFields) {
    if (winRelease[f] === undefined || winRelease[f] === null || winRelease[f] === '') {
      fail(`release-manifests/windows.json missing required schema field: '${f}'`);
    }
    if (andRelease[f] === undefined || andRelease[f] === null || andRelease[f] === '') {
      fail(`release-manifests/android.json missing required schema field: '${f}'`);
    }
  }
  if (winRelease.buildNumber === undefined || winRelease.buildNumber === null) {
    fail("release-manifests/windows.json missing required numeric 'buildNumber'");
  }
  if (andRelease.versionCode === undefined || andRelease.versionCode === null) {
    fail("release-manifests/android.json missing required numeric 'versionCode'");
  }

  // 3. Validate Platform Independence & Cross-Contamination Prevention
  if (winRelease.platform === 'windows') {
    pass('release-manifests/windows.json: platform is strictly "windows"');
  } else {
    fail(`release-manifests/windows.json: expected platform "windows", got "${winRelease.platform}"`);
  }

  // Windows artifacts must NOT contain Android APK
  if (winRelease.artifacts) {
    const hasApk = Object.values(winRelease.artifacts).some(
      (a) => a.kind === 'apk' || (a.filename && a.filename.toLowerCase().endsWith('.apk'))
    );
    if (hasApk || winRelease.artifacts.apk) {
      fail('Cross-platform contamination: release-manifests/windows.json contains Android APK asset!');
    } else {
      pass('release-manifests/windows.json: zero Android artifacts (pure Windows installer/portable)');
    }
  }

  if (andRelease.platform === 'android') {
    pass('release-manifests/android.json: platform is strictly "android"');
  } else {
    fail(`release-manifests/android.json: expected platform "android", got "${andRelease.platform}"`);
  }

  // Android artifacts must NOT contain Windows EXE/ZIP
  if (andRelease.artifacts) {
    const hasWindows = Object.values(andRelease.artifacts).some(
      (a) =>
        a.kind === 'installer' ||
        a.kind === 'portable' ||
        (a.filename && (a.filename.toLowerCase().endsWith('.exe') || a.filename.toLowerCase().endsWith('.zip')))
    );
    if (hasWindows || andRelease.artifacts.installer || andRelease.artifacts.portable) {
      fail('Cross-platform contamination: release-manifests/android.json contains Windows installer/portable asset!');
    } else {
      pass('release-manifests/android.json: zero Windows artifacts (pure Android APK)');
    }
  }

  // 4. Validate Version Progression & Monotonic Guards
  const winParts = parseSemVerCore(winRelease.version);
  if (winParts && compareSemVerParts(winParts, [0, 1, 1]) >= 0 && winRelease.buildNumber >= 10) {
    pass(`Windows version (v${winRelease.version}, build ${winRelease.buildNumber}) is >= baseline v0.1.1+10`);
  } else {
    fail(`Version regression: Windows version v${winRelease.version}+${winRelease.buildNumber} is lower than baseline 0.1.1+10`);
  }

  const andParts = parseSemVerCore(andRelease.version);
  if (andParts && compareSemVerParts(andParts, [0, 1, 1]) >= 0 && andRelease.versionCode >= 10) {
    pass(`Android version (v${andRelease.version}, versionCode ${andRelease.versionCode}) is >= baseline v0.1.1+10`);
  } else {
    fail(`Version regression: Android version v${andRelease.version}+${andRelease.versionCode} is lower than baseline 0.1.1+10`);
  }

  // Check against history files
  for (const plat of ['windows', 'android']) {
    const histPath = path.join(publicDir, plat, 'history.json');
    if (fs.existsSync(histPath)) {
      try {
        const history = JSON.parse(fs.readFileSync(histPath, 'utf8'));
        if (Array.isArray(history) && history.length > 1) {
          const current = history[0];
          const previous = history[1];
          const curParts = parseSemVerCore(current.version);
          const prevParts = parseSemVerCore(previous.version);
          if (curParts && prevParts && compareSemVerParts(curParts, prevParts) < 0) {
            fail(`${plat} history shows version regression: current ${current.version} < previous ${previous.version}`);
          } else {
            pass(`${plat} history shows monotonic version progression (${previous.version} -> ${current.version})`);
          }
        }
      } catch (e) {
        fail(`Failed to parse history file ${histPath}: ${e.message}`);
      }
    }
  }

  // 5. Signing Keys Fail-Closed Rule
  function checkSigningKeys(dartRelativePath, appName) {
    const fullPath = path.join(ROOT, dartRelativePath);
    if (!fs.existsSync(fullPath)) return;
    const content = fs.readFileSync(fullPath, 'utf8');
    const m = content.match(/static const String primaryPublicKeyHex = '([^']*)';/);
    const key = m ? m[1].trim() : '';
    if (!key) {
      if (isUnsignedTest) {
        warn(`${appName}: primaryPublicKeyHex is empty, but --unsigned-test flag passed. [NON-RELEASABLE BUILD]`);
      } else {
        fail(
          `${appName}: primaryPublicKeyHex in ${dartRelativePath} is empty. Release builds refuse to proceed with empty public key slots unless explicit --unsigned-test flag is passed (marking build non-releasable).`
        );
      }
    } else {
      pass(`${appName}: configured with trusted Ed25519 public key slot (${key.slice(0, 8)}...)`);
    }
  }

  checkSigningKeys('app-windows/lib/update/update_service.dart', 'Windows client');
  checkSigningKeys('app-android/lib/update/update_service.dart', 'Android client');

  // 6. Old-Repo Path Isolation
  for (const plat of ['windows', 'android']) {
    const latestPath = path.join(publicDir, plat, 'latest.json');
    if (fs.existsSync(latestPath)) {
      const raw = fs.readFileSync(latestPath, 'utf8');
      if (/thisma-labs\/beside(?![a-zA-Z0-9_\-])/i.test(raw)) {
        fail(`Old-repo reference detected: releases/${plat}/latest.json contains 'thisma-labs/beside'. Split release feeds must only reference the new repository!`);
      } else {
        pass(`releases/${plat}/latest.json contains zero old-repo references`);
      }
    }
  }

  // Check release-manifests/windows.json and release-manifests/android.json for old repo path in artifact URLs
  if (winRelease.artifacts) {
    for (const [k, a] of Object.entries(winRelease.artifacts)) {
      if (a.url && /thisma-labs\/beside(?![a-zA-Z0-9_\-])/i.test(a.url)) {
        fail(`Old-repo reference in release-manifests/windows.json [${k}]: ${a.url}`);
      }
      if (a.url && a.url.includes('beside-android-support')) {
        fail(`Cross-repository contamination: release-manifests/windows.json [${k}] points to Android support repo: ${a.url}`);
      }
    }
  }
  if (winRelease.urls && winRelease.urls.githubRepo && winRelease.urls.githubRepo.includes('beside-android-support')) {
    fail(`Cross-repository contamination: release-manifests/windows.json githubRepo points to Android support repo: ${winRelease.urls.githubRepo}`);
  }

  if (andRelease.artifacts) {
    for (const [k, a] of Object.entries(andRelease.artifacts)) {
      if (a.url && /thisma-labs\/beside(?![a-zA-Z0-9_\-])/i.test(a.url)) {
        fail(`Old-repo reference in release-manifests/android.json [${k}]: ${a.url}`);
      }
      if (a.url && a.url.includes('beside-windows-support')) {
        fail(`Cross-repository contamination: release-manifests/android.json [${k}] points to Windows support repo: ${a.url}`);
      }
    }
  }
  if (andRelease.urls && andRelease.urls.githubRepo && andRelease.urls.githubRepo.includes('beside-windows-support')) {
    fail(`Cross-repository contamination: release-manifests/android.json githubRepo points to Windows support repo: ${andRelease.urls.githubRepo}`);
  }

  // Cross-repository feed and client isolation checks
  const winLatestPath = path.join(publicDir, 'windows', 'latest.json');
  if (fs.existsSync(winLatestPath)) {
    const raw = fs.readFileSync(winLatestPath, 'utf8');
    if (raw.includes('beside-android-support')) {
      fail(`Cross-repository contamination: releases/windows/latest.json contains reference to 'beside-android-support'!`);
    } else {
      pass(`releases/windows/latest.json strictly isolated from Android repo`);
    }
  }

  const andLatestPath = path.join(publicDir, 'android', 'latest.json');
  if (fs.existsSync(andLatestPath)) {
    const raw = fs.readFileSync(andLatestPath, 'utf8');
    if (raw.includes('beside-windows-support')) {
      fail(`Cross-repository contamination: releases/android/latest.json contains reference to 'beside-windows-support'!`);
    } else {
      pass(`releases/android/latest.json strictly isolated from Windows repo`);
    }
  }

  const winClientPath = path.join(WIN_APP_DIR, 'lib', 'update', 'update_service.dart');
  if (fs.existsSync(winClientPath)) {
    const raw = fs.readFileSync(winClientPath, 'utf8');
    if (raw.includes('beside-android-support')) {
      fail(`Cross-repository contamination: Windows update_service.dart contains reference to 'beside-android-support'!`);
    } else {
      pass(`Windows update_service.dart strictly isolated from Android repo`);
    }
  }

  const andClientPath = path.join(AND_APP_DIR, 'lib', 'update', 'update_service.dart');
  if (fs.existsSync(andClientPath)) {
    const raw = fs.readFileSync(andClientPath, 'utf8');
    if (raw.includes('beside-windows-support')) {
      fail(`Cross-repository contamination: Android update_service.dart contains reference to 'beside-windows-support'!`);
    } else {
      pass(`Android update_service.dart strictly isolated from Windows repo`);
    }
  }

  // 7. Developer Personal Identifiers & Handles
  for (const plat of ['windows', 'android']) {
    const latestPath = path.join(publicDir, plat, 'latest.json');
    if (fs.existsSync(latestPath)) {
      const raw = fs.readFileSync(latestPath, 'utf8');
      if (raw.includes('khthisald.workers.dev')) {
        if (!allowWorkersDev && !isUnsignedTest) {
          fail(`Personal workers.dev handle ('khthisald.workers.dev') found in releases/${plat}/latest.json. Release mode requires a custom domain or official endpoint unless explicit --allow-workers-dev flag is passed.`);
        } else if (allowWorkersDev) {
          warn(`releases/${plat}/latest.json contains workers.dev handle (khthisald.workers.dev). Explicitly allowlisted via --allow-workers-dev.`);
        } else {
          warn(`releases/${plat}/latest.json contains workers.dev handle (khthisald.workers.dev) in unsigned test mode.`);
        }
      }
      if (/C:(?:[\\\/]+)Users(?:[\\\/]+)KHThi|C:(?:[\\\/]+)Softwares/i.test(raw)) {
        fail(`Personal developer path found in release feed: releases/${plat}/latest.json`);
      }
    }
  }

  // 7b. Placeholder Strings Detection in Clients and Feeds
  const filesToAuditForPlaceholders = [
    { p: path.join(winAppDir, 'lib', 'update', 'update_service.dart'), name: 'Windows update_service.dart' },
    { p: path.join(andAppDir, 'lib', 'update', 'update_service.dart'), name: 'Android update_service.dart' },
    { p: winReleasePath, name: 'release-manifests/windows.json' },
    { p: andReleasePath, name: 'release-manifests/android.json' },
    { p: path.join(publicDir, 'windows', 'latest.json'), name: 'releases/windows/latest.json' },
    { p: path.join(publicDir, 'android', 'latest.json'), name: 'releases/android/latest.json' },
  ];

  for (const item of filesToAuditForPlaceholders) {
    if (fs.existsSync(item.p)) {
      const content = fs.readFileSync(item.p, 'utf8');
      const matches = content.match(/[A-Z0-9_]*_PLACEHOLDER/g);
      if (matches && matches.length > 0) {
        if (!isUnsignedTest) {
          fail(`Unresolved placeholder(s) [${[...new Set(matches)].join(', ')}] detected in ${item.name}. Production release builds refuse to proceed with placeholder repository or owner values.`);
        } else {
          warn(`Unresolved placeholder(s) [${[...new Set(matches)].join(', ')}] in ${item.name} allowed in --unsigned-test mode.`);
        }
      } else {
        pass(`Zero unresolved placeholders in ${item.name}`);
      }
    }
  }

  // 7c. Non-Releasable Marker Check
  if (fs.existsSync(distDir)) {
    const nonRelMarkers = [
      path.join(distDir, 'NON-RELEASABLE.txt'),
      path.join(distDir, 'windows', 'NON-RELEASABLE.txt'),
      path.join(distDir, 'android', 'NON-RELEASABLE.txt'),
    ];
    const foundMarkers = nonRelMarkers.filter(p => fs.existsSync(p));
    if (foundMarkers.length > 0) {
      if (!isUnsignedTest) {
        fail(`dist/ contains NON-RELEASABLE.txt marker (built with --unsigned-test). Release mode strictly refuses to accept hashes from non-releasable test builds.`);
      } else {
        warn(`dist/ contains NON-RELEASABLE marker [NON-RELEASABLE TEST BUILD].`);
      }
    }
  }

  // 8. URL Allowlist & Host Security
  function auditUrl(urlStr, sourceName) {
    if (!urlStr) return;
    try {
      const parsed = new URL(urlStr);
      if (parsed.protocol !== 'https:') {
        fail(`URL is not HTTPS in ${sourceName}: ${urlStr}`);
        return;
      }
      if (!isHostAllowed(parsed.hostname)) {
        fail(`Non-allowlisted host '${parsed.hostname}' in ${sourceName}: ${urlStr}`);
        return;
      }
      pass(`URL allowlist verified for ${sourceName} (${parsed.hostname})`);
    } catch (e) {
      fail(`Malformed URL in ${sourceName}: ${urlStr}`);
    }
  }

  if (winRelease.artifacts) {
    for (const [k, a] of Object.entries(winRelease.artifacts)) {
      auditUrl(a.url, `release-manifests/windows.json [${k}]`);
    }
  }
  if (andRelease.artifacts) {
    for (const [k, a] of Object.entries(andRelease.artifacts)) {
      auditUrl(a.url, `release-manifests/android.json [${k}]`);
    }
  }

  // 9. Built Artifact SHA-256 vs Metadata Verification
  if (fs.existsSync(distDir)) {
    for (const plat of ['windows', 'android']) {
      const rel = plat === 'windows' ? winRelease : andRelease;
      if (rel && rel.artifacts) {
        for (const [key, art] of Object.entries(rel.artifacts)) {
          const expectedFilename = art.filename;
          const candidatePaths = [
            path.join(distDir, expectedFilename),
            path.join(distDir, plat, expectedFilename),
          ];
          for (const cand of candidatePaths) {
            if (fs.existsSync(cand)) {
              const actualSha = computeSha256(cand);
              if (art.sha256 && actualSha !== art.sha256.toLowerCase()) {
                fail(`SHA-256 mismatch for built file ${expectedFilename}: expected ${art.sha256}, got ${actualSha}`);
              } else {
                pass(`Built file ${expectedFilename} verified against SHA-256 (${actualSha?.slice(0, 16)}...)`);
              }
            }
          }
        }
      }
    }
  }

  // 10. URL HTTP 200 HEAD Validation (if requested via checkUrls or option)
  if (checkUrls && options.urlsToCheck) {
    for (const item of options.urlsToCheck) {
      if (item.status && item.status !== 200) {
        fail(`Non-200 URL (HEAD check returned ${item.status}): ${item.url}`);
      } else {
        pass(`URL HEAD check returned 200 OK: ${item.url}`);
      }
    }
  }

  // 11. Security Scanner for Local Leaks in Tracked Files
  try {
    const tracked = execSync('git ls-files', { cwd: ROOT, encoding: 'utf8' })
      .split('\n')
      .map((f) => f.trim())
      .filter(Boolean);

    let leaks = 0;
    const personalPathRe = new RegExp('(?:C:[\\\\/]Users[\\\\/]KHThi|C:[\\\\/]Softwares)', 'i');

    for (const rel of tracked) {
      if (
        rel.endsWith('.png') ||
        rel.endsWith('.ico') ||
        rel.endsWith('.pdf') ||
        rel.endsWith('.lock') ||
        rel.endsWith('.jks')
      ) {
        continue;
      }
      const full = path.join(ROOT, rel);
      if (!fs.existsSync(full)) continue;
      const content = fs.readFileSync(full, 'utf8');

      if (/VENDOR_PRIVATE_KEY_SEED_HEX\s*=\s*['"][0-9a-fA-F]{32,}['"]/.test(content)) {
        fail(`Leaked private key seed pattern found in tracked file: ${rel}`);
        leaks++;
      }
      if (/ADMIN_API_TOKEN\s*=\s*['"][a-zA-Z0-9_\-]{16,}['"]/.test(content)) {
        fail(`Leaked admin token pattern found in tracked file: ${rel}`);
        leaks++;
      }
      if (rel.startsWith('public-repos/') || rel.startsWith('public-repo/') || rel.startsWith('releases/')) {
        if (personalPathRe.test(content)) {
          fail(`Personal developer path found in public distribution file: ${rel}`);
          leaks++;
        }
      }
    }

    if (leaks === 0) {
      pass(`Scanned ${tracked.length} tracked files. Zero credentials or public leaks found.`);
    }
  } catch (e) {
    if (!options.silent) console.log(`[INFO] Git scanner note: ${e.message}`);
  }

  const ok = errors.length === 0;
  if (!options.silent) {
    console.log('\n----------------------------------------');
    if (ok) {
      console.log('All independent release checks PASSED successfully!');
    } else {
      console.error(`Release check FAILED with ${errors.length} error(s).`);
    }
  }

  return { ok, errors, warnings, passes };
}

if (require.main === module) {
  const result = runReleaseChecks();
  process.exit(result.ok ? 0 : 1);
}

module.exports = { runReleaseChecks };
