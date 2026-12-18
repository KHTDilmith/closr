import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ed25519_edwards/ed25519_edwards.dart' as ed;

dynamic _canonicalize(dynamic obj, {bool root = true}) {
  if (obj == null || obj is! Map) {
    if (obj is List) {
      return obj.map((e) => _canonicalize(e, root: false)).toList();
    }
    return obj;
  }
  final sortedKeys = obj.keys.map((k) => k.toString()).toList()..sort();
  final result = <String, dynamic>{};
  for (final key in sortedKeys) {
    // Only the root-level signature is excluded (must match the clients' canonicalization).
    if (root && key == 'signature') continue;
    result[key] = _canonicalize(obj[key], root: false);
  }
  return result;
}

String _toHex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

void main(List<String> args) {
  if (Platform.environment['CLOSR_ALLOW_PUBLISH'] != '1') {
    stderr.writeln('[SAFETY GUARD] scripts/sign_release_feed.dart is disabled unless CLOSR_ALLOW_PUBLISH=1 is set.');
    exit(1);
  }
  if (args.isEmpty) {
    stderr.writeln('Usage: dart run scripts/sign_release_feed.dart <keyfile> [feed1.json ...]');
    exit(1);
  }

  final keyFile = File(args[0]);
  late ed.KeyPair keyPair;

  if (!keyFile.existsSync()) {
    keyFile.parent.createSync(recursive: true);
    keyPair = ed.generateKey();
    final keyData = {
      'privateKeyHex': _toHex(keyPair.privateKey.bytes),
      'publicKeyHex': _toHex(keyPair.publicKey.bytes),
    };
    keyFile.writeAsStringSync(const JsonEncoder.withIndent('  ').convert(keyData) + '\n');
    stdout.writeln('Generated new Ed25519 keypair: ${keyFile.path}');
  } else {
    final keyData = jsonDecode(keyFile.readAsStringSync()) as Map<String, dynamic>;
    final privHex = keyData['privateKeyHex'] as String;
    final pubHex = keyData['publicKeyHex'] as String;
    final privBytes = Uint8List.fromList(List.generate(
      privHex.length ~/ 2,
      (i) => int.parse(privHex.substring(i * 2, i * 2 + 2), radix: 16),
    ));
    final pubBytes = Uint8List.fromList(List.generate(
      pubHex.length ~/ 2,
      (i) => int.parse(pubHex.substring(i * 2, i * 2 + 2), radix: 16),
    ));
    keyPair = ed.KeyPair(ed.PrivateKey(privBytes), ed.PublicKey(pubBytes));
  }

  final pubHex = _toHex(keyPair.publicKey.bytes);
  stdout.writeln('PUBLIC_KEY_HEX=$pubHex');

  for (final feedPath in args.skip(1)) {
    final feedFile = File(feedPath);
    if (!feedFile.existsSync()) {
      stderr.writeln('Feed file not found: $feedPath');
      exit(1);
    }
    final decoded = jsonDecode(feedFile.readAsStringSync()) as Map<String, dynamic>;
    final canonicalJson = jsonEncode(_canonicalize(decoded));
    final messageBytes = utf8.encode(canonicalJson);
    final sigBytes = ed.sign(keyPair.privateKey, Uint8List.fromList(messageBytes));
    final sigBase64 = base64Encode(sigBytes);

    if (!ed.verify(keyPair.publicKey, Uint8List.fromList(messageBytes), sigBytes)) {
      stderr.writeln('Self-verification failed for $feedPath');
      exit(1);
    }

    decoded['signature'] = sigBase64;
    feedFile.writeAsStringSync(const JsonEncoder.withIndent('  ').convert(decoded) + '\n');
    stdout.writeln('Signed & verified: $feedPath');
  }
}
