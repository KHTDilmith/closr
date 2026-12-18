const https = require('https');

const endpoints = [
  { path: '/', expectedStatus: 200, contentType: 'text/html' },
  { path: '/privacy', expectedStatus: 200, contentType: 'text/html' },
  { path: '/terms', expectedStatus: 200, contentType: 'text/html' },
  { path: '/refunds', expectedStatus: 200, contentType: 'text/html' },
  { path: '/security', expectedStatus: 200, contentType: 'text/html' },
  { path: '/release.json', expectedStatus: 200, contentType: 'application/json' },
  { path: '/api/v1/latest', expectedStatus: 200, contentType: 'application/json' },
  { path: '/robots.txt', expectedStatus: 200, contentType: 'text/plain' },
  { path: '/sitemap.xml', expectedStatus: 200, contentType: 'application/xml' },
  { path: '/non-existent-page-test-404', expectedStatus: 404, contentType: 'text/html' },
];

async function checkEndpoint(ep) {
  return new Promise((resolve) => {
    const options = {
      hostname: 'beside-license-worker.khthisald.workers.dev',
      port: 443,
      path: ep.path,
      method: 'GET',
      headers: {
        'User-Agent': 'Beside-QA-Verifier/1.0',
        'Accept': ep.contentType.includes('html') ? 'text/html' : '*/*',
      },
    };
    const req = https.request(options, (res) => {
      let body = '';
      res.on('data', (chunk) => {
        body += chunk;
      });
      res.on('end', () => {
        const statusMatch = res.statusCode === ep.expectedStatus;
        const ctHeader = res.headers['content-type'] || '';
        const ctMatch = ctHeader.includes(ep.contentType);
        const csp = res.headers['content-security-policy'] ? 'YES' : 'NO';
        const hsts = res.headers['strict-transport-security'] ? 'YES' : 'NO';
        const nosniff = res.headers['x-content-type-options'] === 'nosniff' ? 'YES' : 'NO';
        console.log(
          `[${statusMatch && ctMatch ? 'PASS' : 'FAIL'}] ${ep.path} -> HTTP ${res.statusCode} (expected ${ep.expectedStatus}), Content-Type: ${ctHeader}, CSP: ${csp}, nosniff: ${nosniff}`
        );
        resolve({ ep, statusMatch, ctMatch, statusCode: res.statusCode, bodyLength: body.length });
      });
    });
    req.on('error', (err) => {
      console.log(`[FAIL] ${ep.path} -> ${err.message}`);
      resolve({ ep, error: err.message });
    });
    req.end();
  });
}

(async () => {
  console.log('=== Verifying Live Cloudflare Deployment ===\n');
  let allPassed = true;
  for (const ep of endpoints) {
    const res = await checkEndpoint(ep);
    if (!res.statusMatch || !res.ctMatch) {
      allPassed = false;
    }
  }
  console.log(`\nOverall Live Verification: ${allPassed ? 'ALL PASSED 100%' : 'SOME FAILED'}`);
  process.exit(allPassed ? 0 : 1);
})();
