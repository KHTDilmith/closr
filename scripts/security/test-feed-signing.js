const fs = require('fs');
const path = require('path');
const crypto = require('crypto');
const { signFeed, verifyFeed } = require('./sign-feed');

function runTest() {
  console.log('Testing Ed25519 Feed Signing and Tamper Detection...');

  // 1. Generate throwaway keypair
  const { publicKey, privateKey } = crypto.generateKeyPairSync('ed25519');
  const pubDer = publicKey.export({ type: 'spki', format: 'der' });
  const pubHex = pubDer.subarray(pubDer.length - 32).toString('hex');

  const privDer = privateKey.export({ type: 'pkcs8', format: 'der' });
  const privHex = privDer.subarray(16, 48).toString('hex');

  const testFile = path.join(__dirname, 'test-temp-feed.json');
  const sampleFeed = {
    schemaVersion: 1,
    platform: 'windows',
    version: '0.2.0',
    artifacts: {
      installer: {
        filename: 'Beside-Setup-v0.2.0-x64.exe',
        sha256: 'abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890'
      }
    },
    signature: null
  };

  fs.writeFileSync(testFile, JSON.stringify(sampleFeed, null, 2), 'utf8');

  try {
    // 2. Sign feed
    signFeed(testFile, privHex);
    const resultValid = verifyFeed(testFile, pubHex);
    if (!resultValid.verified) {
      throw new Error('FAIL: Valid feed signature verification failed!');
    }
    console.log('[PASS] Valid signature verified successfully.');

    // 3. Tamper test (modify sha256)
    const tampered = JSON.parse(fs.readFileSync(testFile, 'utf8'));
    tampered.artifacts.installer.sha256 = '0000000000000000000000000000000000000000000000000000000000000000';
    fs.writeFileSync(testFile, JSON.stringify(tampered, null, 2), 'utf8');

    const resultTampered = verifyFeed(testFile, pubHex);
    if (resultTampered.verified) {
      throw new Error('FAIL: Tampered feed was incorrectly accepted!');
    }
    console.log('[PASS] Tampered feed correctly rejected.');

    console.log('[SUCCESS] All Ed25519 feed signing tests passed!');
  } finally {
    if (fs.existsSync(testFile)) {
      fs.unlinkSync(testFile);
    }
  }
}

runTest();
