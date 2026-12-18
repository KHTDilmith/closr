/**
 * Beside — Automated Release, Packaging & Version Synchronization System
 * Independent Platform Release Architecture (Windows & Android Decoupled)
 *
 * Sources of Truth:
 *   - Windows: release/windows.json
 *   - Android: release/android.json
 *   - Legacy / Bridge: release.json
 *
 * Generated Public Feeds:
 *   - releases/windows/latest.json & releases/windows/history.json
 *   - releases/android/latest.json & releases/android/history.json
 *
 * Usage:
 *   node scripts/release.js status [windows|android|all]
 *   node scripts/release.js bump <windows|android> [patch|minor|major|<version>]
 *   node scripts/release.js sync [windows|android|all]
 *   node scripts/release.js finalize <windows|android>
 *   node scripts/release.js rollback <windows|android>
 *   node scripts/release.js bridge <version>
 */

const fs = require('fs');
const path = require('path');
const crypto = require('crypto');
const { execFileSync } = require('child_process');

const ROOT = path.resolve(__dirname, '..');
const RELEASE_DIR = path.join(ROOT, 'release-manifests');
const RELEASES_PUBLIC_DIR = path.join(ROOT, 'releases');
const DIST_DIR = path.join(ROOT, 'dist');

const WIN_APP_DIR = path.join(ROOT, 'app-windows');
const ANDROID_APP_DIR = path.join(ROOT, 'app-android');

const GENERATED_HEADER_JS = '// GENERATED FROM release-manifests/<platform>.json, DO NOT EDIT.\n';
const GENERATED_HEADER_DART = '// GENERATED FROM release-manifests/<platform>.json, DO NOT EDIT.\n';
const GENERATED_HEADER_ISS = '; GENERATED FROM release-manifests/windows.json, DO NOT EDIT.\n';
const GENERATED_HEADER_MD = '<!-- GENERATED FROM release-manifests/<platform>.json, DO NOT EDIT. -->\n\n';

const FORBIDDEN_EXTENSIONS = ['.pdb', '.ilk', '.exp', '.lib', '.log', '.dart', '.rs', '.cpp', '.cc', '.h'];
const FORBIDDEN_FILENAMES = new Set(['app.exe', 'log.txt', '.env', '.env.local', '.env.production']);

function getPlatformPaths(platform) {
  if (platform !== 'windows' && platform !== 'android') {
    throw new Error(`Invalid platform: '${platform}'. Must be 'windows' or 'android'.`);
  }
  return {
    sourceOfTruth: path.join(RELEASE_DIR, `${platform}.json`),
    publicFeedDir: path.join(RELEASES_PUBLIC_DIR, platform),
    latestFeed: path.join(RELEASES_PUBLIC_DIR, platform, 'latest.json'),
    historyFeed: path.join(RELEASES_PUBLIC_DIR, platform, 'history.json'),
    distPlatformDir: path.join(DIST_DIR, platform)
  };
}

function loadPlatformRelease(platform) {
  const { sourceOfTruth } = getPlatformPaths(platform);
  if (!fs.existsSync(sourceOfTruth)) {
    throw new Error(`Source of truth not found: ${sourceOfTruth}`);
  }
  return JSON.parse(fs.readFileSync(sourceOfTruth, 'utf8'));
}

function savePlatformRelease(platform, data) {
  const { sourceOfTruth } = getPlatformPaths(platform);
  fs.mkdirSync(path.dirname(sourceOfTruth), { recursive: true });
  fs.writeFileSync(sourceOfTruth, JSON.stringify(data, null, 2) + '\n', 'utf8');
}

function computeSha256(filePath) {
  if (!fs.existsSync(filePath)) return null;
  const buffer = fs.readFileSync(filePath);
  return crypto.createHash('sha256').update(buffer).digest('hex');
}

function formatBytes(bytes) {
  if (bytes === 0) return '0 B';
  const mb = bytes / (1024 * 1024);
  return `${mb.toFixed(1)} MB`;
}

function verifyAppDirectories() {
  if (!fs.existsSync(WIN_APP_DIR)) {
    throw new Error(`Windows application directory not found at ${WIN_APP_DIR}. Legacy app_windows must not be used.`);
  }
  if (!fs.existsSync(ANDROID_APP_DIR)) {
    throw new Error(`Android application directory not found at ${ANDROID_APP_DIR}.`);
  }
}

// -----------------------------------------------------------------------------
// Manifest Synchronization
// -----------------------------------------------------------------------------

function syncWindowsManifests(release) {
  verifyAppDirectories();

  // 1. Windows pubspec.yaml
  const pubPath = path.join(WIN_APP_DIR, 'pubspec.yaml');
  let pub = fs.readFileSync(pubPath, 'utf8');
  pub = pub.replace(/^version:\s*.+$/m, `version: ${release.version}+${release.buildNumber}`);
  fs.writeFileSync(pubPath, pub, 'utf8');

  // 2. Windows Runner.rc
  const rcPath = path.join(WIN_APP_DIR, 'windows', 'runner', 'Runner.rc');
  if (fs.existsSync(rcPath)) {
    const parts = release.version.split('.').map(Number);
    const commaVer = `${parts[0] || 0},${parts[1] || 0},${parts[2] || 0},${release.buildNumber || 0}`;
    let rc = fs.readFileSync(rcPath, 'utf8');
    rc = rc.replace(/^#define VERSION_AS_NUMBER\s+\d+,\d+,\d+,\d+$/m, `#define VERSION_AS_NUMBER ${commaVer}`);
    rc = rc.replace(/^#define VERSION_AS_STRING\s+"[^"]+"$/m, `#define VERSION_AS_STRING "${release.version}"`);
    fs.writeFileSync(rcPath, rc, 'utf8');
  }

  // 3. Inno Setup beside.iss
  const issPath = path.join(ROOT, 'packaging', 'windows', 'beside.iss');
  if (fs.existsSync(issPath)) {
    let iss = fs.readFileSync(issPath, 'utf8');
    iss = iss.replace(/^#define MyAppVersion\s+".*"$/m, `#define MyAppVersion "${release.version}"`);
    // Retarget source directory to app-windows
    iss = iss.replace(
      /^#define MyAppSourceDir\s+".*"$/m,
      `#define MyAppSourceDir "..\\\\..\\\\app-windows\\\\build\\\\windows\\\\x64\\\\runner\\\\Release"`
    );
    iss = iss.replace(
      /SetupIconFile=.*app_icon\.ico/m,
      `SetupIconFile=..\\..\\app-windows\\windows\\runner\\resources\\app_icon.ico`
    );
    if (!iss.includes('GENERATED FROM release-manifests/windows.json, DO NOT EDIT.') && !iss.includes('GENERATED FROM release/windows.json, DO NOT EDIT.')) {
      iss = GENERATED_HEADER_ISS + iss;
    }
    fs.writeFileSync(issPath, iss, 'utf8');
  }

  // 4. Windows version.dart
  const repoMatch = (release.urls.githubRepo || '').match(/github\.com\/([^\/]+)\/([^\/]+)/);
  const owner = repoMatch ? repoMatch[1] : (release.urls.githubOwner || 'thisma-labs');
  const repo = repoMatch ? repoMatch[2] : (release.urls.repoName || 'beside-windows-support');
  const dartPath = path.join(WIN_APP_DIR, 'lib', 'version.dart');
  const dartCode = `${GENERATED_HEADER_DART}
class BesideVersion {
  static const String platform = 'windows';
  static const String version = '${release.version}';
  static const String coreVersion = '${release.coreVersion || '0.1.1'}';
  static const int buildNumber = ${release.buildNumber};
  static const int versionCode = ${release.buildNumber};
  static const String releaseDate = '${release.releaseDate}';
  static const String channel = '${release.channel}';
  static const String displayVersion = 'Beside v${release.version} · Rust Core Engine v${release.coreVersion || '0.1.1'}';

  static const String githubOwner = '${owner}';
  static const String githubRepo = '${repo}';
  static const String checksumsAssetName = 'SHA256SUMS.txt';

  static const String websiteUrl = '${release.urls.website}';
  static const String licenseServerUrl = '${release.urls.licenseServer || release.urls.website}';
  static const String githubRepoUrl = '${release.urls.githubRepo}';
  static const String downloadPortalUrl = '${release.urls.downloadPortal || release.urls.website}';
  static const String gumroadUrl = '${release.urls.gumroad}';
  static const String itchUrl = '${release.urls.itch}';
  static const String sourceforgeUrl = '${release.urls.sourceforge}';
  static const String proPriceUsd = r'${release.pricing?.proUsd || '$14.99'}';
  static const int proMaxDevices = ${release.pricing?.maxDevices || 3};
}
`;
  fs.writeFileSync(dartPath, dartCode, 'utf8');

  // 5. Generate public feed releases/windows/latest.json
  generatePublicFeed('windows', release);
}

function syncAndroidManifests(release) {
  verifyAppDirectories();

  // 1. Verify applicationId in build.gradle.kts
  const gradlePath = path.join(ANDROID_APP_DIR, 'android', 'app', 'build.gradle.kts');
  if (fs.existsSync(gradlePath)) {
    const gradle = fs.readFileSync(gradlePath, 'utf8');
    const match = gradle.match(/applicationId\s*=\s*"([^"]+)"/);
    if (match && match[1] !== release.applicationId) {
      throw new Error(`applicationId in release-manifests/android.json (${release.applicationId}) does not match build.gradle.kts (${match[1]})`);
    }
  }

  // 2. Android pubspec.yaml
  const pubPath = path.join(ANDROID_APP_DIR, 'pubspec.yaml');
  let pub = fs.readFileSync(pubPath, 'utf8');
  pub = pub.replace(/^version:\s*.+$/m, `version: ${release.version}+${release.versionCode}`);
  fs.writeFileSync(pubPath, pub, 'utf8');

  // 3. Android version.dart
  const repoMatch = (release.urls.githubRepo || '').match(/github\.com\/([^\/]+)\/([^\/]+)/);
  const owner = repoMatch ? repoMatch[1] : (release.urls.githubOwner || 'thisma-labs');
  const repo = repoMatch ? repoMatch[2] : (release.urls.repoName || 'beside-android-support');
  const dartPath = path.join(ANDROID_APP_DIR, 'lib', 'version.dart');
  const dartCode = `${GENERATED_HEADER_DART}
class BesideVersion {
  static const String platform = 'android';
  static const String version = '${release.version}';
  static const String coreVersion = '${release.coreVersion || '0.1.1'}';
  static const int versionCode = ${release.versionCode};
  static const int buildNumber = ${release.versionCode};
  static const String releaseDate = '${release.releaseDate}';
  static const String channel = '${release.channel}';
  static const String displayVersion = 'Beside v${release.version} · Rust Core Engine v${release.coreVersion || '0.1.1'}';

  static const String githubOwner = '${owner}';
  static const String githubRepo = '${repo}';
  static const String checksumsAssetName = 'SHA256SUMS.txt';

  static const String websiteUrl = '${release.urls.website}';
  static const String licenseServerUrl = '${release.urls.licenseServer || release.urls.website}';
  static const String githubRepoUrl = '${release.urls.githubRepo}';
  static const String downloadPortalUrl = '${release.urls.downloadPortal || release.urls.website}';
  static const String gumroadUrl = '${release.urls.gumroad}';
  static const String itchUrl = '${release.urls.itch}';
  static const String sourceforgeUrl = '${release.urls.sourceforge}';
  static const String proPriceUsd = r'${release.pricing?.proUsd || '$14.99'}';
  static const int proMaxDevices = ${release.pricing?.maxDevices || 3};
}
`;
  fs.writeFileSync(dartPath, dartCode, 'utf8');

  // 4. Generate public feed releases/android/latest.json
  generatePublicFeed('android', release);
}

// -----------------------------------------------------------------------------
// Public Feed & History Generation
// -----------------------------------------------------------------------------

function generatePublicFeed(platform, release) {
  const { publicFeedDir, latestFeed, historyFeed } = getPlatformPaths(platform);
  fs.mkdirSync(publicFeedDir, { recursive: true });

  const feedData = {
    schemaVersion: 1,
    platform: release.platform,
    channel: release.channel,
    version: release.version,
    buildNumber: release.buildNumber || release.versionCode,
    versionCode: release.versionCode,
    coreVersion: release.coreVersion || '0.1.1',
    releaseDate: release.releaseDate,
    minSupportedVersion: release.minSupportedVersion || '0.1.0',
    mandatory: Boolean(release.mandatory),
    releaseNotesUrl: release.releaseNotesUrl,
    releaseNotes: release.releaseNotes || '',
    artifacts: release.artifacts,
    signature: release.signature || null
  };

  fs.writeFileSync(latestFeed, JSON.stringify(feedData, null, 2) + '\n', 'utf8');
}

function appendToHistory(platform, release) {
  const { historyFeed } = getPlatformPaths(platform);
  let history = [];
  if (fs.existsSync(historyFeed)) {
    try {
      history = JSON.parse(fs.readFileSync(historyFeed, 'utf8'));
    } catch (_) {
      history = [];
    }
  }

  // Remove existing entry for the same version if updating in-place
  history = history.filter(h => h.version !== release.version);
  history.unshift({
    version: release.version,
    buildNumber: release.buildNumber || release.versionCode,
    releaseDate: release.releaseDate,
    artifacts: release.artifacts,
    signature: release.signature || null
  });

  fs.writeFileSync(historyFeed, JSON.stringify(history, null, 2) + '\n', 'utf8');
}

// -----------------------------------------------------------------------------
// Version Bump Logic
// -----------------------------------------------------------------------------

function bumpSemVer(currentVersion, bumpType) {
  const parts = currentVersion.split('.').map(Number);
  if (parts.length !== 3 || parts.some(isNaN)) {
    throw new Error(`Invalid semver: ${currentVersion}`);
  }
  let [major, minor, patch] = parts;

  if (bumpType === 'major') {
    major += 1; minor = 0; patch = 0;
  } else if (bumpType === 'minor') {
    minor += 1; patch = 0;
  } else if (bumpType === 'patch') {
    patch += 1;
  } else if (/^\d+\.\d+\.\d+$/.test(bumpType)) {
    return bumpType;
  } else {
    throw new Error(`Unknown bump type: '${bumpType}'. Use patch, minor, major, or explicit X.Y.Z`);
  }
  return `${major}.${minor}.${patch}`;
}

function bumpPlatform(platform, bumpType = 'patch') {
  const release = loadPlatformRelease(platform);
  const oldVer = release.version;
  const newVer = bumpSemVer(oldVer, bumpType);

  release.version = newVer;
  release.releaseDate = new Date().toISOString().split('T')[0];

  if (platform === 'windows') {
    release.buildNumber = (release.buildNumber || 0) + 1;
    release.artifacts.installer.filename = `Beside-Setup-v${newVer}-x64.exe`;
    release.artifacts.portable.filename = `Beside-v${newVer}-Windows-x64.zip`;
    release.artifacts.installer.sizeBytes = 0;
    release.artifacts.installer.sha256 = '';
    release.artifacts.portable.sizeBytes = 0;
    release.artifacts.portable.sha256 = '';
    release.signature = null;
    savePlatformRelease('windows', release);
    syncWindowsManifests(release);
    console.log(`[BUMP] Windows bumped: ${oldVer} -> ${newVer} (build ${release.buildNumber})`);
  } else if (platform === 'android') {
    release.versionCode = (release.versionCode || 0) + 1;
    release.artifacts.apk.filename = `Beside-v${newVer}-Android-arm64.apk`;
    release.artifacts.apk.sizeBytes = 0;
    release.artifacts.apk.sha256 = '';
    release.signature = null;
    savePlatformRelease('android', release);
    syncAndroidManifests(release);
    console.log(`[BUMP] Android bumped: ${oldVer} -> ${newVer} (versionCode ${release.versionCode})`);
  }

  appendToHistory(platform, release);
}

// -----------------------------------------------------------------------------
// Finalize & Rollback
// -----------------------------------------------------------------------------

function finalizePlatform(platform) {
  const release = loadPlatformRelease(platform);
  const { distPlatformDir } = getPlatformPaths(platform);

  // Guard against non-releasable unsigned test builds
  const nonReleasableMarkers = [
    path.join(DIST_DIR, 'NON-RELEASABLE.txt'),
    path.join(distPlatformDir, 'NON-RELEASABLE.txt'),
  ];
  for (const m of nonReleasableMarkers) {
    if (fs.existsSync(m)) {
      throw new Error(`[RELEASE ERROR] Artifacts in dist/ are marked NON-RELEASABLE (built with --unsigned-test). Refusing to write or accept hashes from non-releasable build into ${platform} release feed.`);
    }
  }

  console.log(`[FINALIZE] Verifying built artifacts for ${platform} v${release.version}...`);

  for (const [key, artifact] of Object.entries(release.artifacts)) {
    // Check both dist/<platform>/ and dist/ root for compatibility
    const localPlatformPath = path.join(distPlatformDir, artifact.filename);
    const rootDistPath = path.join(DIST_DIR, artifact.filename);
    const chosenPath = fs.existsSync(localPlatformPath) ? localPlatformPath : rootDistPath;

    if (!fs.existsSync(chosenPath)) {
      throw new Error(`Required artifact not found for ${platform}: ${artifact.filename}`);
    }

    const stat = fs.statSync(chosenPath);
    const hash = computeSha256(chosenPath);
    artifact.sizeBytes = stat.size;
    artifact.sizeDisplay = formatBytes(stat.size);
    artifact.sha256 = hash;
    console.log(`  - ${key}: ${artifact.filename} (${artifact.sizeDisplay}) [sha256: ${hash.slice(0, 16)}...]`);
  }

  savePlatformRelease(platform, release);
  generatePublicFeed(platform, release);
  appendToHistory(platform, release);

  // Generate SHA256SUMS.txt in public feed directory
  const { publicFeedDir } = getPlatformPaths(platform);
  const sumsLines = Object.values(release.artifacts).map(a => `${a.sha256}  ${a.filename}`);
  fs.writeFileSync(path.join(publicFeedDir, 'SHA256SUMS.txt'), sumsLines.join('\n') + '\n', 'utf8');

  console.log(`[FINALIZE] Successfully updated ${platform} metadata feed and checksums.`);
}

function rollbackPlatform(platform) {
  const { historyFeed, latestFeed } = getPlatformPaths(platform);
  if (!fs.existsSync(historyFeed)) {
    throw new Error(`No history file found for rollback: ${historyFeed}`);
  }
  const history = JSON.parse(fs.readFileSync(historyFeed, 'utf8'));
  if (history.length < 2) {
    throw new Error(`Cannot rollback ${platform}: history contains only ${history.length} release(s).`);
  }

  const previousRelease = history[1]; // Index 0 is current, index 1 is previous
  console.log(`[ROLLBACK] Rolling back ${platform} from current to previous version v${previousRelease.version}...`);

  const current = loadPlatformRelease(platform);
  current.version = previousRelease.version;
  current.releaseDate = previousRelease.releaseDate;
  current.artifacts = previousRelease.artifacts;
  current.signature = previousRelease.signature || null;
  if (platform === 'windows') {
    current.buildNumber = previousRelease.buildNumber;
    savePlatformRelease('windows', current);
    syncWindowsManifests(current);
  } else {
    current.versionCode = previousRelease.versionCode || previousRelease.buildNumber;
    savePlatformRelease('android', current);
    syncAndroidManifests(current);
  }

  // Remove the bad release from history
  history.shift();
  fs.writeFileSync(historyFeed, JSON.stringify(history, null, 2) + '\n', 'utf8');

  console.log(`[ROLLBACK] Successfully rolled back ${platform} to v${previousRelease.version}.`);
}

// -----------------------------------------------------------------------------
// Legacy Bridge Release Preparation
// -----------------------------------------------------------------------------

function prepareBridgeRelease(bridgeVersion = '0.9.0') {
  console.log(`[BRIDGE] Preparing Unified Legacy Bridge Release v${bridgeVersion}...`);
  let legacyPath = path.join(ROOT, 'release-manifests', 'release.json');
  if (!fs.existsSync(legacyPath)) {
    legacyPath = path.join(ROOT, 'release.json');
  }
  if (!fs.existsSync(legacyPath)) {
    throw new Error(`release.json not found at ${legacyPath}`);
  }
  const legacy = JSON.parse(fs.readFileSync(legacyPath, 'utf8'));
  legacy.version = bridgeVersion;
  legacy.versionCode = 11;
  legacy.releaseDate = new Date().toISOString().split('T')[0];
  legacy.artifacts.windowsInstaller.filename = `Beside-Setup-v${bridgeVersion}-x64.exe`;
  legacy.artifacts.windowsZip.filename = `Beside-v${bridgeVersion}-Windows-x64.zip`;
  legacy.artifacts.androidApk.filename = `Beside-v${bridgeVersion}-Android-arm64.apk`;

  fs.writeFileSync(legacyPath, JSON.stringify(legacy, null, 2) + '\n', 'utf8');

  // Synchronize Worker release.ts
  const workerTs = path.join(ROOT, 'web', 'src', 'release.ts');
  if (fs.existsSync(workerTs)) {
    const code = `${GENERATED_HEADER_JS}
export interface ReleaseArtifact {
  filename: string;
  sizeBytes: number;
  sizeDisplay: string;
  sha256: string;
  target: string;
  type: string;
}

export interface ReleaseSpec {
  version: string;
  coreVersion?: string;
  versionCode: number;
  releaseDate: string;
  channel: string;
  name: string;
  tagline: string;
  shortDescription: string;
  appId: string;
  urls: any;
  artifacts: any;
}

export const CURRENT_RELEASE: ReleaseSpec = ${JSON.stringify(legacy, null, 2)};
`;
    fs.writeFileSync(workerTs, code, 'utf8');
  }

  console.log(`[BRIDGE] Bridge release v${bridgeVersion} manifests prepared.`);
}

// -----------------------------------------------------------------------------
// CLI Dispatcher
// -----------------------------------------------------------------------------

const args = process.argv.slice(2);
const command = args[0] || 'status';
const target = args[1] || 'all';

if (command !== 'status' && process.env.BESIDE_ALLOW_PUBLISH !== '1') {
  console.error(`[SAFETY GUARD] scripts/release.js command '${command}' is disabled unless BESIDE_ALLOW_PUBLISH=1 is set.`);
  process.exit(1);
}

switch (command) {
  case 'status': {
    console.log('=== Beside Release Specification Status ===\n');
    if (target === 'all' || target === 'windows') {
      const win = loadPlatformRelease('windows');
      console.log(`[Windows] Version: ${win.version} (build ${win.buildNumber}) Channel: ${win.channel}`);
      for (const [k, v] of Object.entries(win.artifacts)) {
        console.log(`  - ${k}: ${v.filename} (${v.sizeDisplay || 'unfinalized'})`);
      }
    }
    if (target === 'all' || target === 'android') {
      const and = loadPlatformRelease('android');
      console.log(`[Android] Version: ${and.version} (versionCode ${and.versionCode}) Channel: ${and.channel}`);
      for (const [k, v] of Object.entries(and.artifacts)) {
        console.log(`  - ${k}: ${v.filename} (${v.sizeDisplay || 'unfinalized'})`);
      }
    }
    break;
  }

  case 'sync': {
    if (target === 'all' || target === 'windows') {
      console.log('[SYNC] Synchronizing Windows manifests from release-manifests/windows.json...');
      syncWindowsManifests(loadPlatformRelease('windows'));
    }
    if (target === 'all' || target === 'android') {
      console.log('[SYNC] Synchronizing Android manifests from release-manifests/android.json...');
      syncAndroidManifests(loadPlatformRelease('android'));
    }
    console.log('[SYNC] Completed manifest synchronization.');
    break;
  }

  case 'bump': {
    if (target !== 'windows' && target !== 'android') {
      console.error("Usage: node scripts/release.js bump <windows|android> [patch|minor|major|<version>]");
      process.exit(1);
    }
    const bumpType = args[2] || 'patch';
    bumpPlatform(target, bumpType);
    break;
  }

  case 'finalize': {
    if (target !== 'windows' && target !== 'android') {
      console.error("Usage: node scripts/release.js finalize <windows|android>");
      process.exit(1);
    }
    finalizePlatform(target);
    break;
  }

  case 'rollback': {
    if (target !== 'windows' && target !== 'android') {
      console.error("Usage: node scripts/release.js rollback <windows|android>");
      process.exit(1);
    }
    rollbackPlatform(target);
    break;
  }

  case 'bridge': {
    const bridgeVer = args[1] || '0.9.0';
    prepareBridgeRelease(bridgeVer);
    break;
  }

  default:
    console.error(`Unknown command: ${command}`);
    console.log(`Available commands:`);
    console.log(`  node scripts/release.js status [windows|android|all]`);
    console.log(`  node scripts/release.js sync [windows|android|all]`);
    console.log(`  node scripts/release.js bump <windows|android> [patch|minor|major|<version>]`);
    console.log(`  node scripts/release.js finalize <windows|android>`);
    console.log(`  node scripts/release.js rollback <windows|android>`);
    console.log(`  node scripts/release.js bridge [version]`);
    process.exit(1);
}
