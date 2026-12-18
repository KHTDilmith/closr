/**
 * Beside — Multi-Repo Release & Support Site Packaging Script
 *
 * Prepares release feeds, binary assets, and customer support documentation
 * for the two independent public support repositories kept inside this workspace:
 *   1. public-repos/beside-windows-support
 *   2. public-repos/beside-android-support
 *
 * Also prepares dist/ packaging with compiled binary assets when present.
 *
 * Usage:
 *   node scripts/prepare-release.js windows
 *   node scripts/prepare-release.js android
 *   node scripts/prepare-release.js all
 */

if (process.env.BESIDE_ALLOW_PUBLISH !== '1') {
  console.error('[SAFETY GUARD] scripts/prepare-release.js is disabled unless BESIDE_ALLOW_PUBLISH=1 is set.');
  process.exit(1);
}

const fs = require('fs');
const path = require('path');
const crypto = require('crypto');

const ROOT = path.resolve(__dirname, '..');
const DIST_DIR = path.join(ROOT, 'dist');
const PUBLIC_REPOS_DIR = path.join(ROOT, 'public-repos');
const PUBLIC_REPO_SRC = path.join(ROOT, 'public-repo');
const CONFIG_FILE = fs.existsSync(path.join(ROOT, 'release-manifests', 'release.config.json'))
  ? path.join(ROOT, 'release-manifests', 'release.config.json')
  : fs.existsSync(path.join(ROOT, 'release.config.json'))
  ? path.join(ROOT, 'release.config.json')
  : fs.existsSync(path.join(ROOT, 'release-manifests', 'release.config.example.json'))
  ? path.join(ROOT, 'release-manifests', 'release.config.example.json')
  : path.join(ROOT, 'release.config.example.json');

const config = JSON.parse(fs.readFileSync(CONFIG_FILE, 'utf8'));
const winRelease = JSON.parse(fs.readFileSync(path.join(ROOT, 'release-manifests', 'windows.json'), 'utf8'));
const andRelease = JSON.parse(fs.readFileSync(path.join(ROOT, 'release-manifests', 'android.json'), 'utf8'));

function copyRecursive(src, dest, ignoreExts = []) {
  if (!fs.existsSync(src)) return;
  const stat = fs.statSync(src);
  if (stat.isDirectory()) {
    fs.mkdirSync(dest, { recursive: true });
    for (const child of fs.readdirSync(src)) {
      copyRecursive(path.join(src, child), path.join(dest, child), ignoreExts);
    }
  } else {
    if (ignoreExts.some(ext => src.endsWith(ext))) return;
    fs.mkdirSync(path.dirname(dest), { recursive: true });
    fs.copyFileSync(src, dest);
  }
}

function computeSha256(filePath) {
  const buf = fs.readFileSync(filePath);
  return crypto.createHash('sha256').update(buf).digest('hex');
}

function prepareWindowsSupportRepo() {
  console.log('\n======================================================');
  console.log('PREPARING: beside-windows-support');
  console.log('======================================================');

  const targets = [
    { dir: path.join(PUBLIC_REPOS_DIR, 'beside-windows-support'), includeBinaries: false },
    { dir: path.join(DIST_DIR, 'beside-windows-support'), includeBinaries: true },
  ];

  for (const { dir: outDir, includeBinaries } of targets) {
    fs.rmSync(outDir, { recursive: true, force: true });
    fs.mkdirSync(outDir, { recursive: true });

    // 1. Feeds
    const feedDir = path.join(outDir, 'releases', 'windows');
    fs.mkdirSync(feedDir, { recursive: true });
    const winLatestSrc = path.join(ROOT, 'releases', 'windows', 'latest.json');
    const winHistorySrc = path.join(ROOT, 'releases', 'windows', 'history.json');
    if (fs.existsSync(winLatestSrc)) fs.copyFileSync(winLatestSrc, path.join(feedDir, 'latest.json'));
    if (fs.existsSync(winHistorySrc)) fs.copyFileSync(winHistorySrc, path.join(feedDir, 'history.json'));

    // 2. Binary Artifacts (dist only) & SHA256SUMS
    const sumsLines = [];
    if (includeBinaries) {
      const assetsDir = path.join(outDir, 'assets', 'release');
      fs.mkdirSync(assetsDir, { recursive: true });
      const winDistDir = path.join(DIST_DIR, 'windows');
      if (fs.existsSync(winDistDir)) {
        for (const f of fs.readdirSync(winDistDir)) {
          if (f.endsWith('.exe') || f.endsWith('.zip')) {
            const srcFile = path.join(winDistDir, f);
            const destFile = path.join(assetsDir, f);
            fs.copyFileSync(srcFile, destFile);
            const hash = computeSha256(srcFile);
            sumsLines.push(`${hash}  ${f}`);
          }
        }
      }
    } else {
      // In public repo, SHA256SUMS reflects published manifest hashes
      if (winRelease.artifacts?.installer?.sha256 && winRelease.artifacts?.installer?.filename) {
        sumsLines.push(`${winRelease.artifacts.installer.sha256}  ${winRelease.artifacts.installer.filename}`);
      }
      if (winRelease.artifacts?.portable?.sha256 && winRelease.artifacts?.portable?.filename) {
        sumsLines.push(`${winRelease.artifacts.portable.sha256}  ${winRelease.artifacts.portable.filename}`);
      }
    }
    fs.writeFileSync(path.join(outDir, 'SHA256SUMS.txt'), sumsLines.join('\n') + '\n', 'utf8');

    // 3. Customer Support Site Assets & Pages
    const srcAssets = fs.existsSync(path.join(PUBLIC_REPO_SRC, 'assets'))
      ? path.join(PUBLIC_REPO_SRC, 'assets')
      : path.join(ROOT, 'assets');
    copyRecursive(srcAssets, path.join(outDir, 'assets'), ['.exe', '.zip', '.apk']);

    const srcStyles = path.join(PUBLIC_REPO_SRC, 'styles.css');
    if (fs.existsSync(srcStyles)) fs.copyFileSync(srcStyles, path.join(outDir, 'styles.css'));

    const srcSecurity = path.join(PUBLIC_REPO_SRC, 'SECURITY.md');
    if (fs.existsSync(srcSecurity)) fs.copyFileSync(srcSecurity, path.join(outDir, 'SECURITY.md'));

    const srcLicense = path.join(PUBLIC_REPO_SRC, 'LICENSE');
    if (fs.existsSync(srcLicense)) fs.copyFileSync(srcLicense, path.join(outDir, 'LICENSE'));

    // Windows Support Hub (index.html & desktop.html)
    const srcDesktop = path.join(PUBLIC_REPO_SRC, 'desktop.html');
    if (fs.existsSync(srcDesktop)) {
      let desktopHtml = fs.readFileSync(srcDesktop, 'utf8');
      desktopHtml = desktopHtml.replace(/href=["']legal\/privacy\.html["']/g, `href="${config.legal.privacyUrl}"`);
      desktopHtml = desktopHtml.replace(/href=["']legal\/terms\.html["']/g, `href="${config.legal.termsUrl}"`);
      desktopHtml = desktopHtml.replace(/href=["']mobile\.html["']/g, `href="${config.platforms.android.pagesUrl}"`);
      fs.writeFileSync(path.join(outDir, 'index.html'), desktopHtml, 'utf8');
      fs.writeFileSync(path.join(outDir, 'desktop.html'), desktopHtml, 'utf8');
    }

    // Windows README.md
    const winReadme = `# Beside for Windows — Customer Support & Release Distribution

Official customer support portal and release distribution repository for **Beside for Windows** (\`Windows 10\` & \`Windows 11\`, 64-bit \`x64\`).

- **Official Website**: [${config.worker.baseUrl}](${config.worker.baseUrl})
- **Support Documentation**: [${config.platforms.windows.pagesUrl}](${config.platforms.windows.pagesUrl})
- **Android Support Portal**: [https://github.com/${config.platforms.android.githubOwner}/${config.platforms.android.githubRepo}](https://github.com/${config.platforms.android.githubOwner}/${config.platforms.android.githubRepo})
- **Legal Policies**: [Privacy Policy](${config.legal.privacyUrl}) • [Terms of Service](${config.legal.termsUrl}) • [Refund Policy](${config.legal.refundsUrl})

---

## Downloads (Windows v${winRelease.version})

| Package | Format | Size | Checksum (SHA-256) | Download |
| :--- | :---: | :---: | :---: | :---: |
| **Setup Installer (Recommended)** | \`.exe\` | ${winRelease.artifacts?.installer?.sizeDisplay || '12.12 MB'} | \`${winRelease.artifacts?.installer?.sha256 || ''}\` | [**Download Beside-Setup-v${winRelease.version}-x64.exe**](${winRelease.artifacts?.installer?.url || ''}) |
| **Portable ZIP Archive** | \`.zip\` | ${winRelease.artifacts?.portable?.sizeDisplay || '14.02 MB'} | \`${winRelease.artifacts?.portable?.sha256 || ''}\` | [**Download Beside-v${winRelease.version}-Windows-x64.zip**](${winRelease.artifacts?.portable?.url || ''}) |

### Verifying Checksums (PowerShell)
\`\`\`powershell
Get-FileHash -Algorithm SHA256 Beside-Setup-v${winRelease.version}-x64.exe
# Expected: ${winRelease.artifacts?.installer?.sha256 || ''}
\`\`\`
`;
    fs.writeFileSync(path.join(outDir, 'README.md'), winReadme, 'utf8');

    // Windows CHANGELOG.md
    const winChangelog = `# Beside for Windows — Changelog

## [${winRelease.version}] — ${winRelease.releaseDate}
### Added & Improved
- Independent platform release cycle (tagged as \`windows-v${winRelease.version}\`).
- Cryptographic Ed25519 release feed signature verification.
- Windows Defender SmartScreen guidance and reputation verification.
- File Explorer context menu and WinRT toast notification resilience.
- Bounded 64 KB streaming over Mutual TLS 1.3.
`;
    fs.writeFileSync(path.join(outDir, 'CHANGELOG.md'), winChangelog, 'utf8');

    // .gitignore for clean repo tracking
    fs.writeFileSync(path.join(outDir, '.gitignore'), `*.exe\n*.zip\n*.part\n.DS_Store\nThumbs.db\n`, 'utf8');

    console.log(`[OK] Staged Windows Support Repo in: ${path.relative(ROOT, outDir)}`);
  }
}

function prepareAndroidSupportRepo() {
  console.log('\n======================================================');
  console.log('PREPARING: beside-android-support');
  console.log('======================================================');

  const targets = [
    { dir: path.join(PUBLIC_REPOS_DIR, 'beside-android-support'), includeBinaries: false },
    { dir: path.join(DIST_DIR, 'beside-android-support'), includeBinaries: true },
  ];

  for (const { dir: outDir, includeBinaries } of targets) {
    fs.rmSync(outDir, { recursive: true, force: true });
    fs.mkdirSync(outDir, { recursive: true });

    // 1. Feeds
    const feedDir = path.join(outDir, 'releases', 'android');
    fs.mkdirSync(feedDir, { recursive: true });
    const andLatestSrc = path.join(ROOT, 'releases', 'android', 'latest.json');
    const andHistorySrc = path.join(ROOT, 'releases', 'android', 'history.json');
    if (fs.existsSync(andLatestSrc)) fs.copyFileSync(andLatestSrc, path.join(feedDir, 'latest.json'));
    if (fs.existsSync(andHistorySrc)) fs.copyFileSync(andHistorySrc, path.join(feedDir, 'history.json'));

    // 2. Binary Artifacts (dist only) & SHA256SUMS
    const sumsLines = [];
    if (includeBinaries) {
      const assetsDir = path.join(outDir, 'assets', 'release');
      fs.mkdirSync(assetsDir, { recursive: true });
      const andDistDir = path.join(DIST_DIR, 'android');
      if (fs.existsSync(andDistDir)) {
        for (const f of fs.readdirSync(andDistDir)) {
          if (f.endsWith('.apk')) {
            const srcFile = path.join(andDistDir, f);
            const destFile = path.join(assetsDir, f);
            fs.copyFileSync(srcFile, destFile);
            const hash = computeSha256(srcFile);
            sumsLines.push(`${hash}  ${f}`);
          }
        }
      }
    } else {
      // In public repo, SHA256SUMS reflects published manifest hashes
      if (andRelease.artifacts?.apk?.sha256 && andRelease.artifacts?.apk?.filename) {
        sumsLines.push(`${andRelease.artifacts.apk.sha256}  ${andRelease.artifacts.apk.filename}`);
      }
    }
    fs.writeFileSync(path.join(outDir, 'SHA256SUMS.txt'), sumsLines.join('\n') + '\n', 'utf8');

    // 3. Customer Support Site Assets & Pages
    const srcAssets = fs.existsSync(path.join(PUBLIC_REPO_SRC, 'assets'))
      ? path.join(PUBLIC_REPO_SRC, 'assets')
      : path.join(ROOT, 'assets');
    copyRecursive(srcAssets, path.join(outDir, 'assets'), ['.exe', '.zip', '.apk']);

    const srcStyles = path.join(PUBLIC_REPO_SRC, 'styles.css');
    if (fs.existsSync(srcStyles)) fs.copyFileSync(srcStyles, path.join(outDir, 'styles.css'));

    const srcSecurity = path.join(PUBLIC_REPO_SRC, 'SECURITY.md');
    if (fs.existsSync(srcSecurity)) fs.copyFileSync(srcSecurity, path.join(outDir, 'SECURITY.md'));

    const srcLicense = path.join(PUBLIC_REPO_SRC, 'LICENSE');
    if (fs.existsSync(srcLicense)) fs.copyFileSync(srcLicense, path.join(outDir, 'LICENSE'));

    // Android Support Hub (index.html & mobile.html)
    const srcMobile = path.join(PUBLIC_REPO_SRC, 'mobile.html');
    if (fs.existsSync(srcMobile)) {
      let mobileHtml = fs.readFileSync(srcMobile, 'utf8');
      mobileHtml = mobileHtml.replace(/href=["']legal\/privacy\.html["']/g, `href="${config.legal.privacyUrl}"`);
      mobileHtml = mobileHtml.replace(/href=["']legal\/terms\.html["']/g, `href="${config.legal.termsUrl}"`);
      mobileHtml = mobileHtml.replace(/href=["']desktop\.html["']/g, `href="${config.platforms.windows.pagesUrl}"`);
      fs.writeFileSync(path.join(outDir, 'index.html'), mobileHtml, 'utf8');
      fs.writeFileSync(path.join(outDir, 'mobile.html'), mobileHtml, 'utf8');
    }

    // Android README.md
    const andReadme = `# Beside for Android — Customer Support & Release Distribution

Official customer support portal and release distribution repository for **Beside for Android** (\`Android 8.0+\`, 64-bit \`arm64-v8a\`).

- **Official Website**: [${config.worker.baseUrl}](${config.worker.baseUrl})
- **Support Documentation**: [${config.platforms.android.pagesUrl}](${config.platforms.android.pagesUrl})
- **Windows Support Portal**: [https://github.com/${config.platforms.windows.githubOwner}/${config.platforms.windows.githubRepo}](https://github.com/${config.platforms.windows.githubOwner}/${config.platforms.windows.githubRepo})
- **Legal Policies**: [Privacy Policy](${config.legal.privacyUrl}) • [Terms of Service](${config.legal.termsUrl}) • [Refund Policy](${config.legal.refundsUrl})

---

## Downloads (Android v${andRelease.version})

| Package | Format | Size | Checksum (SHA-256) | Download |
| :--- | :---: | :---: | :---: | :---: |
| **Signed Release APK** | \`.apk\` | ${andRelease.artifacts?.apk?.sizeDisplay || '33.11 MB'} | \`${andRelease.artifacts?.apk?.sha256 || ''}\` | [**Download Beside-v${andRelease.version}-Android-arm64.apk**](${andRelease.artifacts?.apk?.url || ''}) |

### Verifying Checksums
\`\`\`bash
sha256sum Beside-v${andRelease.version}-Android-arm64.apk
# Expected: ${andRelease.artifacts?.apk?.sha256 || ''}
\`\`\`

### In-Place Upgrade & Signature Guarantee
All official Beside releases are signed with our consistent cryptographic release certificate (SHA-256 digest: \`8475D93B2FC46C14247A77A466BCC86D495D9BD395684758E46DAF581BAEA29E\`). Installing this APK over an existing Beside installation performs a seamless in-place upgrade without data loss.
`;
    fs.writeFileSync(path.join(outDir, 'README.md'), andReadme, 'utf8');

    // Android CHANGELOG.md
    const andChangelog = `# Beside for Android — Changelog

## [${andRelease.version}] (versionCode ${andRelease.versionCode}) — ${andRelease.releaseDate}
### Added & Improved
- Independent platform release cycle (tagged as \`android-v${andRelease.version}\`).
- Cryptographic Ed25519 release feed signature verification.
- Android 12 through Android 16 sideloading guide and in-place upgrade preservation.
- Xiaomi MIUI / HyperOS and Samsung One UI background listening battery optimization instructions.
- Bounded 64 KB streaming over Mutual TLS 1.3 with Android Keystore AES-256-GCM.
`;
    fs.writeFileSync(path.join(outDir, 'CHANGELOG.md'), andChangelog, 'utf8');

    // .gitignore for clean repo tracking
    fs.writeFileSync(path.join(outDir, '.gitignore'), `*.apk\n*.part\n.DS_Store\nThumbs.db\n`, 'utf8');

    console.log(`[OK] Staged Android Support Repo in: ${path.relative(ROOT, outDir)}`);
  }
}

const target = (process.argv[2] || 'all').toLowerCase();

if (target === 'windows' || target === 'all') {
  prepareWindowsSupportRepo();
}
if (target === 'android' || target === 'all') {
  prepareAndroidSupportRepo();
}

console.log('\n======================================================');
console.log('SUPPORT REPOSITORIES PACKAGING COMPLETE');
console.log('======================================================');
console.log('Main Workspace Tracked: public-repos/beside-windows-support/');
console.log('Main Workspace Tracked: public-repos/beside-android-support/');
console.log('Binary Packaging (dist): dist/beside-windows-support/');
console.log('Binary Packaging (dist): dist/beside-android-support/\n');
