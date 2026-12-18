/**
 * Beside — Internal Link & Anchor Verification Script
 * Validates that all relative links, image sources, and #anchor references
 * across HTML and Markdown documentation in public-repo/ resolve to real files and IDs.
 *
 * Usage:
 *   node scripts/check-links.js
 */

const fs = require('fs');
const path = require('path');

const targetDirs = process.argv[2]
  ? [path.resolve(process.argv[2])]
  : [
      path.resolve(__dirname, '..', 'public-repos', 'beside-windows-support'),
      path.resolve(__dirname, '..', 'public-repos', 'beside-android-support'),
      path.resolve(__dirname, '..', 'public-repo'),
      path.resolve(__dirname, '..', 'dist', 'beside-windows-support'),
      path.resolve(__dirname, '..', 'dist', 'beside-android-support'),
    ].filter(fs.existsSync);

let totalFilesChecked = 0;
let totalLinksChecked = 0;
const errors = [];

function getAllDocs(dir) {
  let results = [];
  const list = fs.readdirSync(dir, { withFileTypes: true });
  for (const item of list) {
    const fullPath = path.join(dir, item.name);
    if (item.isDirectory()) {
      if (item.name !== '.git' && item.name !== 'node_modules') {
        results = results.concat(getAllDocs(fullPath));
      }
    } else if (item.isFile() && (item.name.endsWith('.html') || item.name.endsWith('.md'))) {
      results.push(fullPath);
    }
  }
  return results;
}

function extractIds(filePath, content) {
  const ids = new Set();
  if (filePath.endsWith('.html')) {
    const idRegex = /\sid=["']([^"']+)["']/gi;
    let match;
    while ((match = idRegex.exec(content)) !== null) {
      ids.add(match[1]);
    }
    const nameRegex = /\sname=["']([^"']+)["']/gi;
    while ((match = nameRegex.exec(content)) !== null) {
      ids.add(match[1]);
    }
  } else if (filePath.endsWith('.md')) {
    // Markdown headings create anchors
    const headingRegex = /^#{1,6}\s+(.+)$/gm;
    let match;
    while ((match = headingRegex.exec(content)) !== null) {
      let rawText = match[1].trim().replace(/<[^>]+>/g, '');
      // GitHub slugger:
      // 1. replace spaces with hyphens first
      // 2. remove characters that are not letters, numbers, hyphens, or spaces
      const ghSlug = rawText.toLowerCase()
        .replace(/ /g, '-')
        .replace(/[^\p{L}\p{M}\p{N}\p{Pc}-]/gu, '');
      ids.add(ghSlug);

      // Also add collapsed-hyphen version
      ids.add(ghSlug.replace(/-+/g, '-'));

      // Also add basic sanitized
      const basicSlug = rawText.toLowerCase()
        .replace(/[^\w\s-]/g, '')
        .replace(/\s+/g, '-');
      ids.add(basicSlug);
      ids.add(rawText);
    }
    // Also look for explicit html anchors
    const anchorRegex = /<a\s+(?:[^>]*\s+)?(?:id|name)=["']([^"']+)["']/gi;
    while ((match = anchorRegex.exec(content)) !== null) {
      ids.add(match[1]);
    }
  }
  return ids;
}

function extractLinks(filePath, content) {
  const links = [];
  if (filePath.endsWith('.html')) {
    // a href
    const aRegex = /<a\s+[^>]*?href=["']([^"']+)["']/gi;
    let m;
    while ((m = aRegex.exec(content)) !== null) {
      links.push({ url: m[1], type: 'href' });
    }
    // img src
    const imgRegex = /<img\s+[^>]*?src=["']([^"']+)["']/gi;
    while ((m = imgRegex.exec(content)) !== null) {
      links.push({ url: m[1], type: 'src' });
    }
    // link href (css/icons)
    const linkRegex = /<link\s+[^>]*?href=["']([^"']+)["']/gi;
    while ((m = linkRegex.exec(content)) !== null) {
      links.push({ url: m[1], type: 'link' });
    }
  } else if (filePath.endsWith('.md')) {
    // Markdown [text](url)
    const mdLinkRegex = /\[([^\]]*)\]\(([^)]+)\)/g;
    let m;
    while ((m = mdLinkRegex.exec(content)) !== null) {
      // Exclude markdown reference badges like ![img](url)
      const isImg = m.index > 0 && content[m.index - 1] === '!';
      links.push({ url: m[2].trim(), type: isImg ? 'src' : 'href' });
    }
  }
  return links;
}

console.log('=== BESIDE PUBLIC REPO LINK & ANCHOR VERIFICATION ===\n');

for (const dir of targetDirs) {
  const docs = getAllDocs(dir);
  const fileIdCache = new Map();

  // 1. Build ID cache for all files
  for (const doc of docs) {
    const content = fs.readFileSync(doc, 'utf8');
    fileIdCache.set(doc, extractIds(doc, content));
  }

  // 2. Validate links
  for (const doc of docs) {
    totalFilesChecked++;
    const relDocPath = path.relative(dir, doc).replace(/\\/g, '/');
    const content = fs.readFileSync(doc, 'utf8');
    const links = extractLinks(doc, content);

    for (const { url, type } of links) {
      if (
        url.startsWith('http://') ||
        url.startsWith('https://') ||
        url.startsWith('mailto:') ||
        url.startsWith('javascript:') ||
        url.startsWith('tel:') ||
        url.startsWith('data:') ||
        url === '#'
      ) {
        continue;
      }

      totalLinksChecked++;
      const [urlPath, anchor] = url.split('#');

      let targetFilePath = doc;
      if (urlPath) {
        const decodedPath = decodeURIComponent(urlPath);
        targetFilePath = path.resolve(path.dirname(doc), decodedPath);
      }

      if (!fs.existsSync(targetFilePath)) {
        errors.push({
          dir: path.basename(dir),
          source: relDocPath,
          link: url,
          reason: `Target file does not exist: ${path.relative(dir, targetFilePath).replace(/\\/g, '/')}`
        });
        continue;
      }

      if (anchor) {
        const ids = fileIdCache.get(targetFilePath);
        if (ids && !ids.has(anchor)) {
          errors.push({
            dir: path.basename(dir),
            source: relDocPath,
            link: url,
            reason: `Anchor '#${anchor}' not found in target file: ${path.relative(dir, targetFilePath).replace(/\\/g, '/')}`
          });
        }
      }
    }
  }
}

console.log(`Scanned ${totalFilesChecked} files and verified ${totalLinksChecked} internal links & anchors.`);

if (errors.length > 0) {
  console.error(`\nFAILED: Found ${errors.length} broken links or anchor references:\n`);
  for (const err of errors) {
    console.error(`  - In [${err.source}]: "${err.link}" -> ${err.reason}`);
  }
  process.exit(1);
} else {
  console.log('SUCCESS: All internal links, stylesheets, assets, and anchor targets resolve cleanly.\n');
  process.exit(0);
}
