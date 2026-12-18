/**
 * Beside — Negative Test Suite for check-release.js
 * Exercises 9 deliberately malformed fixtures to prove that every security
 * and release invariant is strictly enforced.
 */

const fs = require('fs');
const path = require('path');
const os = require('os');
const assert = require('assert');
const { runReleaseChecks } = require('../check-release.js');

const ROOT = path.resolve(__dirname, '..');
const FIXTURES_DIR = fs.mkdtempSync(path.join(os.tmpdir(), 'beside_check_release_neg_'));

function createValidBase() {
  const win = {
    schemaVersion: 1,
    platform: 'windows',
    channel: 'stable',
    version: '0.2.0',
    buildNumber: 11,
    releaseDate: '2026-11-01',
    artifacts: {
      installer: {
        kind: 'installer',
        filename: 'Beside-Setup-v0.2.0-x64.exe',
        url: 'https://github.com/NEW_PUBLIC_OWNER_PLACEHOLDER/NEW_PUBLIC_REPO_PLACEHOLDER/releases/download/windows-v0.2.0/Beside-Setup-v0.2.0-x64.exe',
        sha256: '998342efed9e95a1707cc82a337c0c95b45695269c66dc375ecbcf6126546e6a',
      },
    },
  };

  const andr = {
    schemaVersion: 1,
    platform: 'android',
    channel: 'stable',
    version: '0.2.0',
    versionCode: 11,
    releaseDate: '2026-11-01',
    artifacts: {
      apk: {
        kind: 'apk',
        filename: 'Beside-v0.2.0-Android-arm64.apk',
        url: 'https://github.com/NEW_PUBLIC_OWNER_PLACEHOLDER/NEW_PUBLIC_REPO_PLACEHOLDER/releases/download/android-v0.2.0/Beside-v0.2.0-Android-arm64.apk',
        sha256: '42621793e8426f2391afeda7c2e8ecad01c313c1d2e36001b8b60486bc7754cc',
      },
    },
  };

  return { win, andr };
}

function writeFixture(testDir, winObj, andObj) {
  fs.mkdirSync(testDir, { recursive: true });
  const winPath = path.join(testDir, 'windows.json');
  const andPath = path.join(testDir, 'android.json');
  fs.writeFileSync(winPath, JSON.stringify(winObj, null, 2), 'utf8');
  fs.writeFileSync(andPath, JSON.stringify(andObj, null, 2), 'utf8');
  return { winPath, andPath };
}

let testIndex = 0;
let passedCount = 0;

function runNegativeTest(testName, setupFn, assertFn) {
  testIndex++;
  console.log(`\n======================================================`);
  console.log(`NEGATIVE TEST #${testIndex}: ${testName}`);
  console.log(`======================================================`);

  const testDir = path.join(FIXTURES_DIR, `test_${testIndex}`);
  const { win, andr } = createValidBase();
  const context = { win, andr, testDir };

  const customOptions = setupFn(context) || {};
  const { winPath, andPath } = writeFixture(testDir, context.win, context.andr);

  const result = runReleaseChecks({
    winReleasePath: winPath,
    andReleasePath: andPath,
    unsignedTest: customOptions.unsignedTest ?? true, // default to true unless testing signing keys
    silent: false,
    ...customOptions,
  });

  assertFn(result);
  console.log(`>>> VERIFIED: Caught as expected with message: "${result.errors.find((e) => assertFn.matchError ? assertFn.matchError(e) : true) || result.warnings[0]}"\n`);
  passedCount++;
}

try {
  // 1. Old-repo path in output
  runNegativeTest(
    'Rejects old-repo path in release artifact URLs',
    ({ win }) => {
      win.artifacts.installer.url = 'https://github.com/thisma-labs/beside/releases/download/v0.2.0/Beside-Setup-v0.2.0-x64.exe';
    },
    (res) => {
      assert.strictEqual(res.ok, false);
      assert.ok(res.errors.some((e) => e.includes('Old-repo reference')));
    }
  );

  // 2. Personal identifiers: local developer path in release feeds & workers.dev audit warning
  runNegativeTest(
    'Catches personal local developer paths and flags workers.dev handle',
    ({ testDir }) => {
      const publicDir = path.join(testDir, 'releases');
      fs.mkdirSync(path.join(publicDir, 'windows'), { recursive: true });
      fs.mkdirSync(path.join(publicDir, 'android'), { recursive: true });
      fs.writeFileSync(
        path.join(publicDir, 'windows', 'latest.json'),
        JSON.stringify({
          schemaVersion: 1,
          platform: 'windows',
          version: '0.2.0',
          buildNumber: 11,
          devPath: 'C:\\Users\\KHThi\\documents\\build.log',
          updateUrl: 'https://beside-license-worker.khthisald.workers.dev/api/v1/releases/windows/latest',
          artifacts: {},
        }),
        'utf8'
      );
      fs.writeFileSync(
        path.join(publicDir, 'android', 'latest.json'),
        JSON.stringify({
          schemaVersion: 1,
          platform: 'android',
          version: '0.2.0',
          versionCode: 11,
          artifacts: {},
        }),
        'utf8'
      );
      return { publicDir };
    },
    (res) => {
      assert.strictEqual(res.ok, false);
      assert.ok(res.errors.some((e) => e.includes('Personal developer path found')));
      assert.ok(res.warnings.some((w) => w.includes('khthisald.workers.dev')));
    }
  );

  // 3. Cross-platform asset contamination
  runNegativeTest(
    'Rejects cross-platform asset contamination (Windows metadata containing Android APK)',
    ({ win }) => {
      win.artifacts.apk = {
        kind: 'apk',
        filename: 'Beside-v0.2.0-Android-arm64.apk',
        url: 'https://github.com/NEW_PUBLIC_OWNER_PLACEHOLDER/NEW_PUBLIC_REPO_PLACEHOLDER/releases/download/android-v0.2.0/Beside-v0.2.0-Android-arm64.apk',
      };
    },
    (res) => {
      assert.strictEqual(res.ok, false);
      assert.ok(res.errors.some((e) => e.includes('Cross-platform contamination')));
    }
  );

  // 4. Version regression
  runNegativeTest(
    'Rejects version regression (Windows version 0.1.0 lower than baseline 0.1.1)',
    ({ win }) => {
      win.version = '0.1.0';
      win.buildNumber = 5;
    },
    (res) => {
      assert.strictEqual(res.ok, false);
      assert.ok(res.errors.some((e) => e.includes('Version regression')));
    }
  );

  // 5. Missing required field
  runNegativeTest(
    'Rejects missing required schema field (missing releaseDate)',
    ({ win }) => {
      delete win.releaseDate;
    },
    (res) => {
      assert.strictEqual(res.ok, false);
      assert.ok(res.errors.some((e) => e.includes("missing required schema field: 'releaseDate'")));
    }
  );

  // 6. Empty signing keys in release mode
  runNegativeTest(
    'Rejects release build with empty signing keys when --unsigned-test flag is omitted',
    () => {
      return { unsignedTest: false };
    },
    (res) => {
      assert.strictEqual(res.ok, false);
      assert.ok(res.errors.some((e) => e.includes('primaryPublicKeyHex in app-windows/lib/update/update_service.dart is empty')));
    }
  );

  // 7. Bad SHA-256 vs built file
  runNegativeTest(
    'Rejects built file on disk whose actual SHA-256 does not match metadata',
    ({ testDir, win }) => {
      const distDir = path.join(testDir, 'dist');
      fs.mkdirSync(distDir, { recursive: true });
      const fakeInstallerPath = path.join(distDir, win.artifacts.installer.filename);
      fs.writeFileSync(fakeInstallerPath, 'Corrupted binary data that does not match sha256', 'utf8');
      return { distDir };
    },
    (res) => {
      assert.strictEqual(res.ok, false);
      assert.ok(res.errors.some((e) => e.includes('SHA-256 mismatch for built file')));
    }
  );

  // 8. Non-200 URL (HEAD check)
  runNegativeTest(
    'Rejects dead / non-200 URLs when URL verification is enabled',
    () => {
      return {
        checkUrls: true,
        urlsToCheck: [
          { url: 'https://github.com/NEW_PUBLIC_OWNER_PLACEHOLDER/NEW_PUBLIC_REPO_PLACEHOLDER/releases/download/windows-v0.2.0/Beside-Setup-v0.2.0-x64.exe', status: 404 },
        ],
      };
    },
    (res) => {
      assert.strictEqual(res.ok, false);
      assert.ok(res.errors.some((e) => e.includes('Non-200 URL (HEAD check returned 404)')));
    }
  );

  // 9. Non-allowlisted host
  runNegativeTest(
    'Rejects non-allowlisted download host (untrusted attacker domain)',
    ({ win }) => {
      win.artifacts.installer.url = 'https://malicious.evil.com/Beside-Setup-v0.2.0-x64.exe';
    },
    (res) => {
      assert.strictEqual(res.ok, false);
      assert.ok(res.errors.some((e) => e.includes("Non-allowlisted host 'malicious.evil.com'")));
    }
  );

  // 10. Unresolved PLACEHOLDER strings in release mode
  runNegativeTest(
    'Rejects unresolved *_PLACEHOLDER strings in release mode',
    ({ win }) => {
      win.releaseNotesUrl = 'https://github.com/NEW_PUBLIC_OWNER_PLACEHOLDER/releases';
      return { unsignedTest: false };
    },
    (res) => {
      assert.strictEqual(res.ok, false);
      assert.ok(res.errors.some((e) => e.includes('Unresolved placeholder')));
    }
  );

  // 11. Empty public key slots in release mode
  runNegativeTest(
    'Rejects empty public key slots in release mode',
    () => {
      return { unsignedTest: false };
    },
    (res) => {
      assert.strictEqual(res.ok, false);
      assert.ok(res.errors.some((e) => e.includes('primaryPublicKeyHex in') && e.includes('is empty')));
    }
  );

  // 12. Workers.dev personal handle in release mode without --allow-workers-dev
  runNegativeTest(
    'Rejects personal workers.dev handle in release mode unless --allow-workers-dev is set',
    ({ testDir }) => {
      const publicDir = path.join(testDir, 'releases');
      const winPublic = path.join(publicDir, 'windows');
      fs.mkdirSync(winPublic, { recursive: true });
      fs.writeFileSync(path.join(winPublic, 'latest.json'), JSON.stringify({ url: 'https://khthisald.workers.dev/api/v1/latest' }), 'utf8');
      return { publicDir, unsignedTest: false, allowWorkersDev: false };
    },
    (res) => {
      assert.strictEqual(res.ok, false);
      assert.ok(res.errors.some((e) => e.includes("Personal workers.dev handle ('khthisald.workers.dev')")));
    }
  );

  // 13. Non-releasable marker file in dist/
  runNegativeTest(
    'Rejects dist directory marked with NON-RELEASABLE.txt in release mode',
    ({ testDir }) => {
      const distDir = path.join(testDir, 'dist');
      fs.mkdirSync(distDir, { recursive: true });
      fs.writeFileSync(path.join(distDir, 'NON-RELEASABLE.txt'), 'NON-RELEASABLE TEST BUILD', 'utf8');
      return { distDir, unsignedTest: false };
    },
    (res) => {
      assert.strictEqual(res.ok, false);
      assert.ok(res.errors.some((e) => e.includes('dist/ contains NON-RELEASABLE.txt marker')));
    }
  );

  // 14. Rejects Windows asset pointing to Android support repository
  runNegativeTest(
    'Rejects Windows asset pointing to Android support repository (beside-android-support)',
    ({ win }) => {
      win.artifacts.installer.url = 'https://github.com/thisma-labs/beside-android-support/releases/download/windows-v0.2.0/Beside-Setup-v0.2.0-x64.exe';
    },
    (res) => {
      assert.strictEqual(res.ok, false);
      assert.ok(res.errors.some((e) => e.includes("Cross-repository contamination") && e.includes("beside-android-support")));
    }
  );

  // 15. Rejects Android asset pointing to Windows support repository
  runNegativeTest(
    'Rejects Android asset pointing to Windows support repository (beside-windows-support)',
    ({ andr }) => {
      andr.artifacts.apk.url = 'https://github.com/thisma-labs/beside-windows-support/releases/download/android-v0.2.0/Beside-v0.2.0-Android-arm64.apk';
    },
    (res) => {
      assert.strictEqual(res.ok, false);
      assert.ok(res.errors.some((e) => e.includes("Cross-repository contamination") && e.includes("beside-windows-support")));
    }
  );

  console.log(`\n======================================================`);
  console.log(`SUMMARY: ALL 15 DELIBERATELY BAD FIXTURES CAUGHT SUCCESSFULLY (${passedCount}/15 PASSED)`);
  console.log(`======================================================\n`);
} finally {
  try {
    fs.rmSync(FIXTURES_DIR, { recursive: true, force: true });
  } catch (_) {}
}
