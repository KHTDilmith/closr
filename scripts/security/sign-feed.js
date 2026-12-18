/**
 * Beside — Update Feed Ed25519 Signer
 * Canonicalizes release metadata JSON and signs it with an offline Ed25519 private key.
 *
 * Usage:
 *   node scripts/security/sign-feed.js <path-to-latest.json> <private-key-hex-or-env>
 */

const fs = require('fs');
const crypto = require('crypto');

function canonicalizeJson(obj, root = true) {
  if (obj === null || typeof obj !== 'object') {
    return obj;
  }
  if (Array.isArray(obj)) {
    return obj.map((o) => canonicalizeJson(o, false));
  }
  const sorted = {};
  for (const key of Object.keys(obj).sort()) {
    if (root && key === 'signature') continue; // only the ROOT signature is excluded from the signed payload
    sorted[key] = canonicalizeJson(obj[key], false);
  }
  return sorted;
}

function getCanonicalBuffer(metadataObj) {
  const canonicalObj = canonicalizeJson(metadataObj);
  const jsonStr = JSON.stringify(canonicalObj);
  return Buffer.from(jsonStr, 'utf8');
}

function signFeed(metadataFilePath, privateKeyHex) {
  if (!fs.existsSync(metadataFilePath)) {
    throw new Error(`Feed file not found: ${metadataFilePath}`);
  }
  const cleanHex = privateKeyHex.trim().toLowerCase();
  if (cleanHex.length !== 64 || !/^[0-9a-f]+$/.test(cleanHex)) {
    throw new Error('Private key seed must be a 64-hex character string (32 bytes).');
  }

  const rawSeed = Buffer.from(cleanHex, 'hex');
  // RFC 8410 PKCS8 prefix for Ed25519 seed (16 bytes):
  // 30 2e 02 01 00 30 05 06 03 2b 65 70 04 22 04 20 <32-byte-seed>
  const pkcs8Prefix = Buffer.from('302e020100300506032b657004220420', 'hex');
  const pkcs8Key = Buffer.concat([pkcs8Prefix, rawSeed]);

  const privateKey = crypto.createPrivateKey({
    key: pkcs8Key,
    format: 'der',
    type: 'pkcs8'
  });

  const rawJson = fs.readFileSync(metadataFilePath, 'utf8');
  const metadata = JSON.parse(rawJson);

  const payloadBuf = getCanonicalBuffer(metadata);
  const signature = crypto.sign(null, payloadBuf, privateKey);
  const signatureBase64 = signature.toString('base64');

  metadata.signature = signatureBase64;
  fs.writeFileSync(metadataFilePath, JSON.stringify(metadata, null, 2) + '\n', 'utf8');
  console.log(`[SIGN] Successfully signed ${metadataFilePath} with Ed25519 signature.`);
  return signatureBase64;
}

function verifyFeed(metadataFilePath, publicKeyHex) {
  if (!fs.existsSync(metadataFilePath)) {
    throw new Error(`Feed file not found: ${metadataFilePath}`);
  }
  const cleanHex = publicKeyHex.trim().toLowerCase();
  if (cleanHex.length !== 64 || !/^[0-9a-f]+$/.test(cleanHex)) {
    throw new Error('Public key must be a 64-hex character string (32 bytes).');
  }

  const rawPub = Buffer.from(cleanHex, 'hex');
  // RFC 8410 SPKI prefix for Ed25519 public key (12 bytes):
  // 30 2a 30 05 06 03 2b 65 70 03 21 00 <32-byte-raw-pubkey>
  const spkiPrefix = Buffer.from('302a300506032b6570032100', 'hex');
  const spkiKey = Buffer.concat([spkiPrefix, rawPub]);

  const publicKey = crypto.createPublicKey({
    key: spkiKey,
    format: 'der',
    type: 'spki'
  });

  const metadata = JSON.parse(fs.readFileSync(metadataFilePath, 'utf8'));
  if (!metadata.signature) {
    return { verified: false, error: 'Feed metadata has no signature field' };
  }

  const signatureBuf = Buffer.from(metadata.signature, 'base64');
  const payloadBuf = getCanonicalBuffer(metadata);

  const isVerified = crypto.verify(null, payloadBuf, publicKey, signatureBuf);
  return { verified: isVerified };
}

if (require.main === module) {
  if (process.env.BESIDE_ALLOW_PUBLISH !== '1') {
    console.error('[SAFETY GUARD] scripts/security/sign-feed.js is disabled unless BESIDE_ALLOW_PUBLISH=1 is set.');
    process.exit(1);
  }
  const args = process.argv.slice(2);
  if (args.length < 2) {
    console.log('Usage: node scripts/security/sign-feed.js <path-to-latest.json> <private-key-hex>');
    process.exit(1);
  }
  signFeed(args[0], args[1]);
}

module.exports = { signFeed, verifyFeed, getCanonicalBuffer, canonicalizeJson };
