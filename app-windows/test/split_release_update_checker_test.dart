import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:app_windows/update/update_service.dart';

void main() {
  group('Phase 3 — Platform Metadata JSON Schema & Asset Parsing', () {
    test('Parses canonical platform metadata JSON with embedded sha256 checksums', () {
      final json = {
        'schemaVersion': 1,
        'platform': 'windows',
        'channel': 'stable',
        'version': '0.2.0',
        'buildNumber': 15,
        'coreVersion': '0.2.0',
        'releaseDate': '2026-11-01',
        'minSupportedVersion': '0.1.0',
        'mandatory': false,
        'releaseNotesUrl': 'https://github.com/thisma-labs/beside/releases/tag/windows-v0.2.0',
        'releaseNotes': '### Beside v0.2.0\n\n- Independent platform releases',
        'artifacts': {
          'installer': {
            'kind': 'installer',
            'filename': 'Beside-Setup-v0.2.0-x64.exe',
            'url': 'https://github.com/thisma-labs/beside/releases/download/v0.2.0/Beside-Setup-v0.2.0-x64.exe',
            'sizeBytes': 12345678,
            'sha256': '998342efed9e95a1707cc82a337c0c95b45695269c66dc375ecbcf6126546e6a',
            'arch': 'x64',
          },
          'portable': {
            'kind': 'portable',
            'filename': 'Beside-v0.2.0-Windows-x64.zip',
            'url': 'https://github.com/thisma-labs/beside/releases/download/v0.2.0/Beside-v0.2.0-Windows-x64.zip',
            'sizeBytes': 14567890,
            'sha256': 'c63d7859d20efb4917141a8ec0568de71bb55f6273b097430ba2342cb2ee0f0b',
            'arch': 'x64',
          },
        },
        'signature': null,
      };

      final release = ReleaseInfo.fromJson(json, targetPlatform: 'windows');
      expect(release, isNotNull);
      expect(release!.version, '0.2.0');
      expect(release.buildNumber, 15);
      expect(release.platform, 'windows');
      expect(release.isPrerelease, isFalse);
      expect(release.assets.length, 2);

      final installer = release.selectWindowsInstallerAsset();
      expect(installer, isNotNull);
      expect(installer!.name, 'Beside-Setup-v0.2.0-x64.exe');
      expect(installer.sha256Hex, '998342efed9e95a1707cc82a337c0c95b45695269c66dc375ecbcf6126546e6a');

      final zip = release.selectWindowsPortableZipAsset();
      expect(zip, isNotNull);
      expect(zip!.name, 'Beside-v0.2.0-Windows-x64.zip');
    });

    test('Strictly rejects cross-platform metadata (Windows client rejects Android feed)', () {
      final androidJson = {
        'schemaVersion': 1,
        'platform': 'android',
        'channel': 'stable',
        'version': '0.3.0',
        'buildNumber': 25,
        'artifacts': {
          'apk': {
            'kind': 'apk',
            'filename': 'Beside-v0.3.0-Android-arm64.apk',
            'url': 'https://github.com/thisma-labs/beside/releases/download/v0.3.0/Beside-v0.3.0-Android-arm64.apk',
            'sizeBytes': 35000000,
          },
        },
      };

      // Windows target platform should strictly reject Android platform JSON
      final release = ReleaseInfo.fromJson(androidJson, targetPlatform: 'windows');
      expect(release, isNull);
    });

    test('Handles unknown extra fields gracefully (forward compatibility)', () {
      final json = {
        'schemaVersion': 1,
        'platform': 'windows',
        'version': '0.2.1',
        'buildNumber': 16,
        'unknownFutureField': 'should-not-crash',
        'telemetryOptions': {'enabled': false},
        'releaseNotes': 'Notes',
        'artifacts': {},
      };

      final release = ReleaseInfo.fromJson(json, targetPlatform: 'windows');
      expect(release, isNotNull);
      expect(release!.version, '0.2.1');
    });
  });

  group('Phase 3 — Version Progression, Monotonic Build Numbers & Downgrade Protection', () {
    final baseJson = {
      'schemaVersion': 1,
      'platform': 'windows',
      'artifacts': {},
    };

    test('Offers update when remote SemVer is strictly newer', () async {
      final client = MockClient((_) async => http.Response(
            jsonEncode({...baseJson, 'version': '0.2.0', 'buildNumber': 11}),
            200,
            headers: {'content-type': 'application/json'},
          ));

      final service = UpdateService(
        httpClient: client,
        currentVersion: '0.1.1',
        currentBuildNumber: 10,
        platform: 'windows',
        allowUnsignedTest: true,
      );

      final res = await service.checkForUpdates();
      expect(res.status, UpdateCheckStatus.updateAvailable);
      expect(res.isUpdateAvailable, isTrue);
      expect(res.latestRelease?.version, '0.2.0');
    });

    test('Offers update when SemVer is equal but buildNumber is strictly newer', () async {
      final client = MockClient((_) async => http.Response(
            jsonEncode({...baseJson, 'version': '0.1.1', 'buildNumber': 12}),
            200,
            headers: {'content-type': 'application/json'},
          ));

      final service = UpdateService(
        httpClient: client,
        currentVersion: '0.1.1',
        currentBuildNumber: 10,
        platform: 'windows',
        allowUnsignedTest: true,
      );

      final res = await service.checkForUpdates();
      expect(res.status, UpdateCheckStatus.updateAvailable);
      expect(res.isUpdateAvailable, isTrue);
    });

    test('Reports upToDate when remote SemVer is equal and buildNumber is equal or lower', () async {
      final client = MockClient((_) async => http.Response(
            jsonEncode({...baseJson, 'version': '0.1.1', 'buildNumber': 10}),
            200,
            headers: {'content-type': 'application/json'},
          ));

      final service = UpdateService(
        httpClient: client,
        currentVersion: '0.1.1',
        currentBuildNumber: 10,
        platform: 'windows',
        allowUnsignedTest: true,
      );

      final res = await service.checkForUpdates();
      expect(res.status, UpdateCheckStatus.upToDate);
      expect(res.isUpdateAvailable, isFalse);
    });

    test('Downgrade protection: strictly rejects older remote versions (reports upToDate)', () async {
      final client = MockClient((_) async => http.Response(
            jsonEncode({...baseJson, 'version': '0.1.0', 'buildNumber': 5}),
            200,
            headers: {'content-type': 'application/json'},
          ));

      final service = UpdateService(
        httpClient: client,
        currentVersion: '0.1.1',
        currentBuildNumber: 10,
        platform: 'windows',
        allowUnsignedTest: true,
      );

      final res = await service.checkForUpdates();
      expect(res.status, UpdateCheckStatus.upToDate);
      expect(res.isUpdateAvailable, isFalse);
    });

    test('Android monotonic rule: strictly enforces versionCode increase', () async {
      final androidBase = {
        'schemaVersion': 1,
        'platform': 'android',
        'artifacts': {},
      };

      // Equal semver, lower buildNumber -> upToDate
      final service = UpdateService(
        httpClient: MockClient((_) async => http.Response(
              jsonEncode({...androidBase, 'version': '0.1.1', 'buildNumber': 9}),
              200,
              headers: {'content-type': 'application/json'},
            )),
        currentVersion: '0.1.1',
        currentBuildNumber: 10,
        platform: 'android',
        allowUnsignedTest: true,
      );

      final res = await service.checkForUpdates();
      expect(res.status, UpdateCheckStatus.upToDate);
      expect(res.isUpdateAvailable, isFalse);
    });
  });

  group('Phase 3 — Ordered Endpoint Sequence & Fault-Tolerant Fallback', () {
    final validReleaseJson = jsonEncode({
      'schemaVersion': 1,
      'platform': 'windows',
      'version': '0.2.0',
      'buildNumber': 11,
      'artifacts': {},
    });

    test('Stops at primary endpoint on success and does NOT hit fallback mirrors', () async {
      int requestCount = 0;
      final requestedUrls = <String>[];

      final client = MockClient((req) async {
        requestCount++;
        requestedUrls.add(req.url.toString());
        return http.Response(validReleaseJson, 200, headers: {'content-type': 'application/json'});
      });

      final service = UpdateService(
        httpClient: client,
        currentVersion: '0.1.1',
        platform: 'windows',
        allowUnsignedTest: true,
      );

      final res = await service.checkForUpdates();
      expect(res.status, UpdateCheckStatus.updateAvailable);
      expect(requestCount, 1);
      expect(requestedUrls.first, contains('/api/v1/releases/windows/latest'));
    });

    test('Falls back from primary to secondary mirror on 500 server error', () async {
      int requestCount = 0;
      final requestedUrls = <String>[];

      final client = MockClient((req) async {
        requestCount++;
        requestedUrls.add(req.url.toString());
        if (requestCount == 1) {
          // Primary worker returns 500 error
          return http.Response('Server Error', 500);
        }
        // Secondary mirror returns 200 OK
        return http.Response(validReleaseJson, 200, headers: {'content-type': 'application/json'});
      });

      final service = UpdateService(
        httpClient: client,
        currentVersion: '0.1.1',
        platform: 'windows',
        allowUnsignedTest: true,
      );

      final res = await service.checkForUpdates();
      expect(res.status, UpdateCheckStatus.updateAvailable);
      expect(requestCount, 2);
      expect(requestedUrls[0], contains('/api/v1/releases/windows/latest'));
      expect(requestedUrls[1], contains('github.io'));
    });

    test('Falls back on network timeout and succeeds on secondary mirror', () async {
      int requestCount = 0;
      final client = MockClient((req) async {
        requestCount++;
        if (requestCount == 1) {
          throw TimeoutException('Request timed out');
        }
        return http.Response(validReleaseJson, 200, headers: {'content-type': 'application/json'});
      });

      final service = UpdateService(
        httpClient: client,
        currentVersion: '0.1.1',
        platform: 'windows',
        allowUnsignedTest: true,
      );

      final res = await service.checkForUpdates();
      expect(res.status, UpdateCheckStatus.updateAvailable);
      expect(requestCount, 2);
    });

    test('Captive portal defense: rejects HTML response and falls back to secondary mirror', () async {
      int requestCount = 0;
      final client = MockClient((req) async {
        requestCount++;
        if (requestCount == 1) {
          // Captive portal returns Wi-Fi login HTML with 200 OK
          return http.Response(
            '<!DOCTYPE html><html><body>Login to Airport Wi-Fi</body></html>',
            200,
            headers: {'content-type': 'text/html; charset=utf-8'},
          );
        }
        return http.Response(validReleaseJson, 200, headers: {'content-type': 'application/json'});
      });

      final service = UpdateService(
        httpClient: client,
        currentVersion: '0.1.1',
        platform: 'windows',
        allowUnsignedTest: true,
      );

      final res = await service.checkForUpdates();
      expect(res.status, UpdateCheckStatus.updateAvailable);
      expect(requestCount, 2);
    });

    test('Malformed JSON: rejects truncated JSON and falls back to secondary mirror', () async {
      int requestCount = 0;
      final client = MockClient((req) async {
        requestCount++;
        if (requestCount == 1) {
          return http.Response('{"schemaVersion": 1, "platform": "win', 200,
              headers: {'content-type': 'application/json'});
        }
        return http.Response(validReleaseJson, 200, headers: {'content-type': 'application/json'});
      });

      final service = UpdateService(
        httpClient: client,
        currentVersion: '0.1.1',
        platform: 'windows',
        allowUnsignedTest: true,
      );

      final res = await service.checkForUpdates();
      expect(res.status, UpdateCheckStatus.updateAvailable);
      expect(requestCount, 2);
    });

    test('Platform mismatch fallback: rejects cross-platform payload and falls back', () async {
      final wrongPlatformJson = jsonEncode({
        'schemaVersion': 1,
        'platform': 'android',
        'version': '0.3.0',
        'artifacts': {},
      });

      int requestCount = 0;
      final client = MockClient((req) async {
        requestCount++;
        if (requestCount == 1) {
          return http.Response(wrongPlatformJson, 200,
              headers: {'content-type': 'application/json'});
        }
        return http.Response(validReleaseJson, 200, headers: {'content-type': 'application/json'});
      });

      final service = UpdateService(
        httpClient: client,
        currentVersion: '0.1.1',
        platform: 'windows',
        allowUnsignedTest: true,
      );

      final res = await service.checkForUpdates();
      expect(res.status, UpdateCheckStatus.updateAvailable);
      expect(requestCount, 2);
    });

    test('Returns upToDate when all endpoints return 404 (no releases published yet)', () async {
      final client = MockClient((_) async => http.Response('Not Found', 404));

      final service = UpdateService(
        httpClient: client,
        currentVersion: '0.1.1',
        platform: 'windows',
        allowUnsignedTest: true,
      );

      final res = await service.checkForUpdates();
      expect(res.status, UpdateCheckStatus.upToDate);
    });

    test('Reports clean error when all endpoints throw network errors', () async {
      final client = MockClient((_) async => throw const SocketException('Network unreachable'));

      final service = UpdateService(
        httpClient: client,
        currentVersion: '0.1.1',
        platform: 'windows',
        allowUnsignedTest: true,
      );

      final res = await service.checkForUpdates();
      expect(res.status, UpdateCheckStatus.error);
      expect(res.message, contains('Network error'));
    });

    test('Strict isolation: split client never sends requests to api.github.com or old repository', () async {
      final requestedUrls = <String>[];
      final client = MockClient((req) async {
        requestedUrls.add(req.url.toString());
        return http.Response('Error', 500);
      });

      final service = UpdateService(
        httpClient: client,
        currentVersion: '0.1.1',
        platform: 'windows',
        allowUnsignedTest: true,
      );

      await service.checkForUpdates();

      expect(requestedUrls, isNotEmpty);
      for (final url in requestedUrls) {
        expect(url, isNot(contains('api.github.com')),
            reason: 'Requests to api.github.com are strictly forbidden for split clients');
        expect(url, isNot(contains('thisma-labs/beside')),
            reason: 'Requests to old repository thisma-labs/beside are strictly forbidden for split clients');
      }
    });
  });

  group('Phase 3 — Ed25519 Feed Signature Verification & Fail-Closed Security', () {
    final unsignedPayload = {
      'schemaVersion': 1,
      'platform': 'windows',
      'version': '0.2.0',
      'buildNumber': 11,
      'artifacts': {},
      'signature': null,
    };

    test('Fail closed: strictly rejects unsigned feed in production mode (allowUnsignedTest: false) when keys empty', () {
      final isValid = FeedSignatureVerifier.verifyFeedSignature(
        rawJson: jsonEncode(unsignedPayload),
        metadataJson: unsignedPayload,
        testPublicKeyHex: '',
        allowUnsignedTest: false,
      );
      expect(isValid, isFalse, reason: 'Production mode with empty keys must fail closed and reject unsigned feeds');
    });

    test('Allows feed in explicit test mode (allowUnsignedTest: true) when keys empty', () {
      final isValid = FeedSignatureVerifier.verifyFeedSignature(
        rawJson: jsonEncode(unsignedPayload),
        metadataJson: unsignedPayload,
        testPublicKeyHex: '',
        allowUnsignedTest: true,
      );
      expect(isValid, isTrue);
    });

    test('Rejects unsigned feed when trusted public key is configured', () {
      const mockKeyHex = '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
      final isValid = FeedSignatureVerifier.verifyFeedSignature(
        rawJson: jsonEncode(unsignedPayload),
        metadataJson: unsignedPayload,
        testPublicKeyHex: mockKeyHex,
      );
      expect(isValid, isFalse);
    });

    test('Verifies valid signature with pluggable Ed25519 verifier hook', () {
      const mockKeyHex = '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
      const mockSignature = 'bW9jay1zaWduYXR1cmUtYmFzZTY0';

      final signedPayload = {
        ...unsignedPayload,
        'signature': mockSignature,
      };

      bool verifierCalled = false;
      final isValid = FeedSignatureVerifier.verifyFeedSignature(
        rawJson: jsonEncode(signedPayload),
        metadataJson: signedPayload,
        testPublicKeyHex: mockKeyHex,
        verifier: ({required messageBytes, required signatureBase64, required publicKeyHex}) {
          verifierCalled = true;
          expect(signatureBase64, mockSignature);
          expect(publicKeyHex, mockKeyHex);
          // Verify canonical JSON excluded the signature field
          final canonical = utf8.decode(messageBytes);
          expect(canonical, isNot(contains('"signature"')));
          return true;
        },
      );

      expect(verifierCalled, isTrue);
      expect(isValid, isTrue);
    });

    test('Rejects invalid signature when verifier hook returns false', () {
      const mockKeyHex = '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
      final signedPayload = {
        ...unsignedPayload,
        'signature': 'bad-signature',
      };

      final isValid = FeedSignatureVerifier.verifyFeedSignature(
        rawJson: jsonEncode(signedPayload),
        metadataJson: signedPayload,
        testPublicKeyHex: mockKeyHex,
        verifier: ({required messageBytes, required signatureBase64, required publicKeyHex}) => false,
      );

      expect(isValid, isFalse);
    });

    test('Real Ed25519 signature test: verifies throwaway signed feed with real Dart ed25519_edwards (no mock hook)', () {
      // Throwaway keypair generated specifically for this test fixture (no real secrets)
      const throwawayPubHex = '0795becce82c66a38ff64625c59304fbcede56933862bbc225a491c03f0201e9';
      const throwawaySigB64 = 'CPx56ATXyDKfJzlwffhGak8ROjces2p+2WqFlD0YbAvvnyNkGRHLNmppxfIxtKunaE0i2rhZXrEonviQhANODw==';

      final validSignedFeed = {
        'schemaVersion': 1,
        'platform': 'windows',
        'channel': 'stable',
        'version': '0.2.0',
        'buildNumber': 11,
        'releaseDate': '2026-11-01',
        'artifacts': {
          'installer': {
            'kind': 'installer',
            'filename': 'Beside-Setup-v0.2.0-x64.exe',
            'url': 'https://github.com/NEW_PUBLIC_OWNER_PLACEHOLDER/NEW_PUBLIC_REPO_PLACEHOLDER/releases/download/windows-v0.2.0/Beside-Setup-v0.2.0-x64.exe',
            'sizeBytes': 12345678,
            'sha256': '998342efed9e95a1707cc82a337c0c95b45695269c66dc375ecbcf6126546e6a',
            'arch': 'x64',
          },
        },
        'signature': throwawaySigB64,
      };

      // 1. Verify that real cryptographic verifier accepts valid signature (without mock verifier hook)
      final isValid = FeedSignatureVerifier.verifyFeedSignature(
        rawJson: jsonEncode(validSignedFeed),
        metadataJson: validSignedFeed,
        testPublicKeyHex: throwawayPubHex,
      );
      expect(isValid, isTrue, reason: 'Valid Ed25519 signature must verify using real ed25519_edwards');

      // 2. Tampering test 1: Flip 1 byte of payload (change version to 0.2.1)
      final tamperedFeed = Map<String, dynamic>.from(validSignedFeed);
      tamperedFeed['version'] = '0.2.1';
      final isTamperedValid = FeedSignatureVerifier.verifyFeedSignature(
        rawJson: jsonEncode(tamperedFeed),
        metadataJson: tamperedFeed,
        testPublicKeyHex: throwawayPubHex,
      );
      expect(isTamperedValid, isFalse, reason: 'Tampering 1 byte of feed metadata must cause signature verification to fail');

      // 3. Tampering test 2: Flip 1 byte of signature
      final rawSigBytes = base64Decode(throwawaySigB64);
      rawSigBytes[0] ^= 0x01; // flip 1 bit/byte
      final badSigB64 = base64Encode(rawSigBytes);
      final badSigFeed = Map<String, dynamic>.from(validSignedFeed);
      badSigFeed['signature'] = badSigB64;

      final isBadSigValid = FeedSignatureVerifier.verifyFeedSignature(
        rawJson: jsonEncode(badSigFeed),
        metadataJson: badSigFeed,
        testPublicKeyHex: throwawayPubHex,
      );
      expect(isBadSigValid, isFalse, reason: 'Flipping 1 byte in Ed25519 signature must cause verification to fail');
    });
  });

  group('Phase 3 — Download & Checksum Verification', () {
    test('Verifies SHA-256 hash embedded directly in release asset metadata', () async {
      final fakeBytes = utf8.encode('Installer test binary data for Beside v0.2.0');
      final expectedSha256 = sha256.convert(fakeBytes).toString();

      final release = ReleaseInfo(
        tagName: 'v0.2.0',
        version: '0.2.0',
        semVer: SemVer.tryParse('0.2.0')!,
        title: 'Beside v0.2.0',
        publishedAt: '2026-11-01',
        bodyMarkdown: 'Notes',
        htmlUrl: 'https://github.com/thisma-labs/beside',
        isDraft: false,
        isPrerelease: false,
        assets: [
          ReleaseAsset(
            name: 'Beside-Setup-v0.2.0-x64.exe',
            browserDownloadUrl:
                'https://github.com/thisma-labs/beside/releases/download/v0.2.0/Beside-Setup-v0.2.0-x64.exe',
            sizeBytes: fakeBytes.length,
            sha256Hex: expectedSha256,
          ),
        ],
      );

      final client = MockClient((req) async {
        return http.Response.bytes(fakeBytes, 200, headers: {'content-type': 'application/octet-stream'});
      });

      final service = UpdateService(
        httpClient: client,
        currentVersion: '0.1.1',
      );

      final tempDir = Directory.systemTemp.createTempSync('beside_test_download_');
      try {
        final savedPath = await service.downloadAndVerifyAsset(
          release: release,
          asset: release.assets.first,
          destinationDirectory: tempDir.path,
        );

        final savedFile = File(savedPath);
        expect(savedFile.existsSync(), isTrue);
        expect(savedFile.readAsBytesSync(), fakeBytes);
      } finally {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('Deletes partial file immediately on SHA-256 checksum mismatch', () async {
      final fakeBytes = utf8.encode('Actual payload bytes');
      const badSha256 = '0000000000000000000000000000000000000000000000000000000000000000';

      final release = ReleaseInfo(
        tagName: 'v0.2.0',
        version: '0.2.0',
        semVer: SemVer.tryParse('0.2.0')!,
        title: 'Beside v0.2.0',
        publishedAt: '2026-11-01',
        bodyMarkdown: 'Notes',
        htmlUrl: 'https://github.com/thisma-labs/beside',
        isDraft: false,
        isPrerelease: false,
        assets: [
          ReleaseAsset(
            name: 'Beside-Setup-v0.2.0-x64.exe',
            browserDownloadUrl:
                'https://github.com/thisma-labs/beside/releases/download/v0.2.0/Beside-Setup-v0.2.0-x64.exe',
            sizeBytes: fakeBytes.length,
            sha256Hex: badSha256,
          ),
        ],
      );

      final client = MockClient((req) async {
        return http.Response.bytes(fakeBytes, 200);
      });

      final service = UpdateService(
        httpClient: client,
        currentVersion: '0.1.1',
      );

      final tempDir = Directory.systemTemp.createTempSync('beside_test_mismatch_');
      try {
        await expectLater(
          () => service.downloadAndVerifyAsset(
            release: release,
            asset: release.assets.first,
            destinationDirectory: tempDir.path,
          ),
          throwsA(isA<UpdateVerificationException>()),
        );

        // Verify partial file was deleted and no files remain
        expect(tempDir.listSync(), isEmpty);
      } finally {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('Rejects non-allowlisted download hosts', () async {
      final release = ReleaseInfo(
        tagName: 'v0.2.0',
        version: '0.2.0',
        semVer: SemVer.tryParse('0.2.0')!,
        title: 'Beside v0.2.0',
        publishedAt: '2026-11-01',
        bodyMarkdown: 'Notes',
        htmlUrl: 'https://github.com/thisma-labs/beside',
        isDraft: false,
        isPrerelease: false,
        assets: [
          const ReleaseAsset(
            name: 'Beside-Setup-v0.2.0-x64.exe',
            browserDownloadUrl: 'https://attacker-domain.evil.com/malicious.exe',
            sizeBytes: 100,
          ),
        ],
      );

      final service = UpdateService(currentVersion: '0.1.1');

      await expectLater(
        () => service.downloadAndVerifyAsset(
          release: release,
          asset: release.assets.first,
          destinationDirectory: Directory.systemTemp.path,
        ),
        throwsA(isA<UpdateSecurityException>()),
      );
    });
  });
}
