/**
 * Beside — Update Feed Ed25519 Keypair Generator
 * Generates an independent signing keypair specifically for release metadata feeds.
 *
 * DO NOT COMMIT OR LEAK THE GENERATED PRIVATE KEY.
 * Store the private key offline / in an environment secret for releases.
 *
 * Usage:
 *   node scripts/security/keygen-feed.js
 */

const crypto = require('crypto');

function generateKeyPair() {
  const { publicKey, privateKey } = crypto.generateKeyPairSync('ed25519');

  const pubDer = publicKey.export({ type: 'spki', format: 'der' });
  // Ed25519 SPKI DER prefix is 12 bytes; the raw 32-byte public key is the last 32 bytes
  const rawPublicKey = pubDer.subarray(pubDer.length - 32);
  const pubHex = rawPublicKey.toString('hex');
  const pubBase64 = rawPublicKey.toString('base64');

  const privDer = privateKey.export({ type: 'pkcs8', format: 'der' });
  // Ed25519 PKCS8 DER prefix is 16 bytes; the raw 32-byte private seed is at offset 16..48
  const rawPrivateKey = privDer.subarray(16, 48);
  const privHex = rawPrivateKey.toString('hex');

  console.log('=== Beside Update Feed Ed25519 Keypair ===\n');
  console.log('PUBLIC KEY (Embed in client UpdateSecurityValidator):');
  console.log(`  Hex:    ${pubHex}`);
  console.log(`  Base64: ${pubBase64}\n`);
  console.log('PRIVATE KEY SEED (KEEP SECRET! Store in secure offline storage):');
  console.log(`  Hex:    ${privHex}\n`);
  console.log('---------------------------------------------------------');
  console.log('Instructions:');
  console.log('1. Copy the Public Key Hex into the primary slot in:');
  console.log('   - app_windows_redesign/lib/update/update_service.dart');
  console.log('   - app_android/lib/update/update_service.dart');
  console.log('2. Save the Private Key Hex in an offline manager / environment variable BESIDE_UPDATE_SIGNING_KEY_HEX.');
  console.log('3. NEVER commit private keys or key files into git.');
}

if (require.main === module) {
  generateKeyPair();
}

module.exports = { generateKeyPair };
