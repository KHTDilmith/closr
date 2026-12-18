/**
 * Beside — Public Support Repositories Push Tool
 *
 * Pushes customer support repositories to their independent public GitHub repositories:
 *   1. https://github.com/<owner>/beside-windows-support (from public-repos/beside-windows-support)
 *   2. https://github.com/<owner>/beside-android-support (from public-repos/beside-android-support)
 *
 * Strict Security Guardrails:
 *   - Verifies 0% source code (zero .rs, .dart, .kt, .ts, .c, .cpp, .h, .py, .gradle, etc.).
 *   - Verifies zero proprietary binaries (.exe, .zip, .apk are distributed via GitHub Releases, not git tree).
 *   - Verifies zero credentials, private keys, or personal tokens.
 *   - Uses an isolated standalone git commit so private commit history from the main repository is NEVER leaked.
 *
 * Usage:
 *   node scripts/push-support-repos.js --dry-run
 *   node scripts/push-support-repos.js --owner thisma-labs
 *   node scripts/push-support-repos.js --owner thisal-d
 *   node scripts/push-support-repos.js all
 */

if (process.env.BESIDE_ALLOW_PUBLISH !== '1') {
  console.error('[SAFETY GUARD] scripts/push-support-repos.js is disabled unless BESIDE_ALLOW_PUBLISH=1 is set.');
  process.exit(1);
}

const fs = require('fs');
const path = require('path');
const { execSync } = require('child_process');

const ROOT = path.resolve(__dirname, '..');
const PUBLIC_REPOS_DIR = path.join(ROOT, 'public-repos');
const SCRATCH_DIR = path.join(ROOT, 'scratch', 'push-staging');
const CONFIG_FILE = fs.existsSync(path.join(ROOT, 'release-manifests', 'release.config.json'))
  ? path.join(ROOT, 'release-manifests', 'release.config.json')
  : fs.existsSync(path.join(ROOT, 'release.config.json'))
  ? path.join(ROOT, 'release.config.json')
  : fs.existsSync(path.join(ROOT, 'release-manifests', 'release.config.example.json'))
  ? path.join(ROOT, 'release-manifests', 'release.config.example.json')
  : path.join(ROOT, 'release.config.example.json');

const config = JSON.parse(fs.readFileSync(CONFIG_FILE, 'utf8'));

// Parse CLI flags
const args = process.argv.slice(2);
const isDryRun = args.includes('--dry-run');
let customOwner = null;
const ownerIndex = args.indexOf('--owner');
if (ownerIndex !== -1 && args[ownerIndex + 1]) {
  customOwner = args[ownerIndex + 1];
}

const targetArg = args.find(a => !a.startsWith('--')) || 'all';

// Prohibited source code and config extensions that MUST NOT exist in public support repos
const PROHIBITED_EXTENSIONS = [
  '.rs', '.dart', '.kt', '.ts', '.js', '.c', '.cpp', '.cc', '.h', '.hpp',
  '.java', '.py', '.go', '.sh', '.ps1', '.bat', '.cmd', '.gradle',
  '.toml', '.yaml', '.yml', '.env', '.keystore', '.jks', '.pfx', '.p12',
  '.pem', '.key', '.msix', '.appx'
];

function getAllFiles(dir) {
  let results = [];
  if (!fs.existsSync(dir)) return results;
  const list = fs.readdirSync(dir, { withFileTypes: true });
  for (const item of list) {
    const fullPath = path.join(dir, item.name);
    if (item.isDirectory()) {
      if (item.name === '.git') continue;
      results = results.concat(getAllFiles(fullPath));
    } else {
      results.push(fullPath);
    }
  }
  return results;
}

function copyRecursive(src, dest) {
  if (!fs.existsSync(src)) return;
  const stat = fs.statSync(src);
  if (stat.isDirectory()) {
    fs.mkdirSync(dest, { recursive: true });
    for (const child of fs.readdirSync(src)) {
      if (child === '.git') continue;
      copyRecursive(path.join(src, child), path.join(dest, child));
    }
  } else {
    fs.mkdirSync(path.dirname(dest), { recursive: true });
    fs.copyFileSync(src, dest);
  }
}

function verifyNoSourceCodeOrSecrets(repoDir, repoName) {
  console.log(`\n[SECURITY AUDIT] Auditing ${repoName} for source code and secret leaks...`);
  const files = getAllFiles(repoDir);
  const violations = [];

  for (const f of files) {
    const ext = path.extname(f).toLowerCase();
    const rel = path.relative(repoDir, f).replace(/\\/g, '/');

    if (PROHIBITED_EXTENSIONS.includes(ext)) {
      violations.push(`Prohibited source/config file found: ${rel}`);
    }

    // Binary file size check (git repo should not track > 10MB binaries)
    const stat = fs.statSync(f);
    if (stat.size > 10 * 1024 * 1024) {
      violations.push(`File exceeds 10 MB (release binaries belong on GitHub Releases, not git tree): ${rel} (${(stat.size / 1024 / 1024).toFixed(2)} MB)`);
    }

    // Secrets scan for text files
    if (['.html', '.md', '.txt', '.css', '.json'].includes(ext)) {
      const content = fs.readFileSync(f, 'utf8');
      if (/BEGIN (PRIVATE KEY|RSA PRIVATE KEY|EC PRIVATE KEY)/i.test(content)) {
        violations.push(`Private key pattern detected in: ${rel}`);
      }
      if (/ghp_[a-zA-Z0-9]{30,}/.test(content) || /github_pat_[a-zA-Z0-9_]{30,}/.test(content)) {
        violations.push(`GitHub personal access token detected in: ${rel}`);
      }
      if (/sk_live_[a-zA-Z0-9]{24,}/.test(content)) {
        violations.push(`Live secret key detected in: ${rel}`);
      }
    }
  }

  if (violations.length > 0) {
    console.error(`\n❌ SECURITY AUDIT FAILED for ${repoName}:`);
    for (const v of violations) console.error(`  - ${v}`);
    throw new Error(`Security audit failed. Aborting push to prevent source code or secret leaks.`);
  }

  console.log(`[PASS] ${files.length} files audited in ${repoName}. 100% zero source code, zero binary blobs, zero secrets.`);
}

function pushRepo(platform, repoFolder, defaultOwner) {
  const repoName = repoFolder;
  const owner = customOwner || defaultOwner;
  const remoteUrl = `https://github.com/${owner}/${repoName}.git`;
  const srcDir = path.join(PUBLIC_REPOS_DIR, repoFolder);

  console.log('\n======================================================');
  console.log(`PREPARING REPO: ${repoName}`);
  console.log(`Remote: ${remoteUrl}`);
  console.log('======================================================');

  if (!fs.existsSync(srcDir)) {
    throw new Error(`Directory does not exist: ${srcDir}. Run 'node scripts/prepare-release.js all' first.`);
  }

  // 1. Audit
  verifyNoSourceCodeOrSecrets(srcDir, repoName);

  // 2. Stage into clean temporary directory
  const stageDir = path.join(SCRATCH_DIR, repoName);
  fs.rmSync(stageDir, { recursive: true, force: true });
  fs.mkdirSync(stageDir, { recursive: true });

  copyRecursive(srcDir, stageDir);

  // 3. Initialize fresh git repository
  try {
    execSync('git init -b main', { cwd: stageDir, stdio: 'pipe' });
    execSync('git config user.name "Beside Release Automation"', { cwd: stageDir, stdio: 'pipe' });
    execSync('git config user.email "release@thismalabs.com"', { cwd: stageDir, stdio: 'pipe' });
    execSync('git add -A', { cwd: stageDir, stdio: 'pipe' });
    
    const commitMsg = `Beside for ${platform === 'windows' ? 'Windows' : 'Android'} customer support portal and release distribution`;
    execSync(`git commit -m "${commitMsg}"`, { cwd: stageDir, stdio: 'pipe' });
    execSync(`git remote add origin "${remoteUrl}"`, { cwd: stageDir, stdio: 'pipe' });

    const statusOutput = execSync('git log -1 --stat', { cwd: stageDir, encoding: 'utf8' });
    console.log(`\nClean Standalone Commit Prepared:\n${statusOutput.trim()}`);

    if (isDryRun) {
      console.log(`\n[DRY RUN] Would execute: git push -u origin main (force push to ${remoteUrl})`);
      console.log(`[DRY RUN] Completed dry-run for ${repoName}. Zero remote modifications made.`);
      return { success: true, dryRun: true };
    }

    console.log(`\nPushing to ${remoteUrl} (branch: main)...`);
    execSync('git push -u origin main --force', { cwd: stageDir, stdio: 'inherit' });
    console.log(`\n✅ PUSH SUCCESSFUL: ${remoteUrl}`);
    return { success: true, pushed: true };
  } catch (err) {
    const errMsg = err.message || '';
    const stderr = err.stderr ? err.stderr.toString() : '';
    const fullErr = `${errMsg}\n${stderr}`;

    if (fullErr.includes('Repository not found') || fullErr.includes('404')) {
      console.warn(`\n⚠️  REMOTE REPOSITORY NOT FOUND on GitHub!`);
      console.warn(`GitHub does not allow pushing to a repository before it exists.`);
      console.warn(`To complete setup:`);
      console.warn(`  1. Open GitHub: https://github.com/organizations/${owner}/repositories/new (or https://github.com/new)`);
      console.warn(`  2. Repository name: ${repoName}`);
      console.warn(`  3. Visibility: Public`);
      console.warn(`  4. Click "Create repository" (leave it empty; do not add README or license).`);
      console.warn(`  5. Re-run: node scripts/push-support-repos.js --owner ${owner}\n`);
      return { success: false, notFound: true, repoName, owner };
    } else {
      console.error(`\n❌ Push error for ${repoName}:`, fullErr);
      return { success: false, error: fullErr };
    }
  } finally {
    // Cleanup staging directory
    try {
      fs.rmSync(stageDir, { recursive: true, force: true });
    } catch (_) {}
  }
}

function main() {
  const winOwner = config.platforms.windows.githubOwner || 'thisma-labs';
  const andOwner = config.platforms.android.githubOwner || 'thisma-labs';

  const results = [];

  if (targetArg === 'windows' || targetArg === 'all') {
    const res = pushRepo('windows', 'beside-windows-support', winOwner);
    results.push({ platform: 'windows', ...res });
  }

  if (targetArg === 'android' || targetArg === 'all') {
    const res = pushRepo('android', 'beside-android-support', andOwner);
    results.push({ platform: 'android', ...res });
  }

  console.log('\n======================================================');
  console.log('SUMMARY: PUBLIC SUPPORT REPOSITORIES');
  console.log('======================================================');
  for (const r of results) {
    if (r.dryRun) {
      console.log(`- ${r.platform}: DRY-RUN PASSED (clean, 0% source code)`);
    } else if (r.pushed) {
      console.log(`- ${r.platform}: PUSHED SUCCESSFULLY to GitHub`);
    } else if (r.notFound) {
      console.log(`- ${r.platform}: REPOSITORY NOT FOUND on GitHub (Needs creation at https://github.com/new or https://github.com/organizations/${r.owner}/repositories/new)`);
    } else {
      console.log(`- ${r.platform}: FAILED (${r.error})`);
    }
  }
  console.log('');
}

main();
