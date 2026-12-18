import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:app_android/update/update_service.dart';

void main() {
  group('Phase 3 — Platform Metadata JSON Schema & Asset Parsing (Android)', () {
    test('Parses canonical Android platform metadata JSON with embedded sha256 checksums', () {
      final json = {
        'schemaVersion': 1,
        'platform': 'android',
        'channel': 'stable',
        'version': '0.2.0',
        'buildNumber': 15,
        'versionCode': 15,
        'coreVersion': '0.2.0',
        'releaseDate': '2026-11-01',
        'minSupportedVersion': '0.1.0',
        'mandatory': false,
        'releaseNotesUrl': 'https://github.com/thisma-labs/beside/releases/tag/android-v0.2.0',
        'releaseNotes': '### Beside Android v0.2.0\n\n- Independent Android releases',
        'artifacts': {
          'apk': {
            'kind': 'apk',
            'filename': 'Beside-v0.2.0-Android-arm64.apk',
            'url': 'https://github.com/thisma-labs/beside/releases/download/v0.2.0/Beside-v0.2.0-Android-arm64.apk',
            'sizeBytes': 34567890,
            'sha256': '42621793e8426f2391afeda7c2e8ecad01c313c1d2e36001b8b60486bc7754cc',
            'arch': 'arm64-v8a',
          },
        },
        'signature': null,
      };

      final release = ReleaseInfo.fromJson(json, targetPlatform: 'android');
      expect(release, isNotNull);
      expect(release!.version, '0.2.0');
      expect(release.buildNumber, 15);
      expect(release.platform, 'android');
      expect(release.isPrerelease, isFalse);
      expect(release.assets.length, 1);

      final apk = release.selectAndroidApkAsset();
      expect(apk, isNotNull);
      expect(apk!.name, 'Beside-v0.2.0-Android-arm64.apk');
      expect(apk.sha256Hex, '42621793e8426f2391afeda7c2e8ecad01c313c1d2e36001b8b60486bc7754cc');
    });

    test('Strictly rejects cross-platform metadata (Android client rejects Windows feed)', () {
      final windowsJson = {
        'schemaVersion': 1,
        'platform': 'windows',
        'channel': 'stable',
        'version': '0.3.0',
        'buildNumber': 25,
        'artifacts': {
          'installer': {
            'kind': 'installer',
            'filename': 'Beside-Setup-v0.3.0-x64.exe',
            'url': 'https://github.com/thisma-labs/beside/releases/download/v0.3.0/Beside-Setup-v0.3.0-x64.exe',
            'sizeBytes': 12000000,
          },
        },
      };

      // Android target platform should strictly reject Windows platform JSON
      final release = ReleaseInfo.fromJson(windowsJson, targetPlatform: 'android');
      expect(release, isNull);
    });

    test('Handles unknown extra fields gracefully (forward compatibility)', () {
      final json = {
        'schemaVersion': 1,
        'platform': 'android',
        'version': '0.2.1',
        'buildNumber': 16,
        'unknownFutureField': 'should-not-crash',
        'releaseNotes': 'Notes',
        'artifacts': {},
      };

      final release = ReleaseInfo.fromJson(json, targetPlatform: 'android');
      expect(release, isNotNull);
      expect(release!.version, '0.2.1');
    });
  });

  group('Phase 3 — Version Progression, Monotonic Build Numbers & Downgrade Protection (Android)', () {
    final baseJson = {
      'schemaVersion': 1,
      'platform': 'android',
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
        platform: 'android',
        allowUnsignedTest: true,
      );

      final res = await service.checkForUpdates();
      expect(res.status, UpdateCheckStatus.updateAvailable);
      expect(res.isUpdateAvailable, isTrue);
      expect(res.latestRelease?.version, '0.2.0');
    });

    test('Offers update when SemVer is equal but versionCode is strictly newer', () async {
      final client = MockClient((_) async => http.Response(
            jsonEncode({...baseJson, 'version': '0.1.1', 'buildNumber': 12}),
            200,
            headers: {'content-type': 'application/json'},
          ));

      final service = UpdateService(
        httpClient: client,
        currentVersion: '0.1.1',
        currentBuildNumber: 10,
        platform: 'android',
        allowUnsignedTest: true,
      );

      final res = await service.checkForUpdates();
      expect(res.status, UpdateCheckStatus.updateAvailable);
      expect(res.isUpdateAvailable, isTrue);
    });

    test('Reports upToDate when remote SemVer is equal and versionCode is equal or lower', () async {
      final client = MockClient((_) async => http.Response(
            jsonEncode({...baseJson, 'version': '0.1.1', 'buildNumber': 10}),
            200,
            headers: {'content-type': 'application/json'},
          ));

      final service = UpdateService(
        httpClient: client,
        currentVersion: '0.1.1',
        currentBuildNumber: 10,
        platform: 'android',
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
        platform: 'android',
        allowUnsignedTest: true,
      );

      final res = await service.checkForUpdates();
      expect(res.status, UpdateCheckStatus.upToDate);
      expect(res.isUpdateAvailable, isFalse);
    });
  });

  group('Phase 3 — Ordered Endpoint Sequence & Fault-Tolerant Fallback (Android)', () {
    final validReleaseJson = jsonEncode({
      'schemaVersion': 1,
      'platform': 'android',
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
        platform: 'android',
        allowUnsignedTest: true,
      );

      final res = await service.checkForUpdates();
      expect(res.status, UpdateCheckStatus.updateAvailable);
      expect(requestCount, 1);
      expect(requestedUrls.first, contains('/api/v1/releases/android/latest'));
    });

    test('Falls back from primary to secondary mirror on 500 server error', () async {
      int requestCount = 0;
      final requestedUrls = <String>[];

      final client = MockClient((req) async {
        requestCount++;
        requestedUrls.add(req.url.toString());
        if (requestCount == 1) {
          return http.Response('Server Error', 500);
        }
        return http.Response(validReleaseJson, 200, headers: {'content-type': 'application/json'});
      });

      final service = UpdateService(
        httpClient: client,
        currentVersion: '0.1.1',
        platform: 'android',
        allowUnsignedTest: true,
      );

      final res = await service.checkForUpdates();
      expect(res.status, UpdateCheckStatus.updateAvailable);
      expect(requestCount, 2);
      expect(requestedUrls[0], contains('/api/v1/releases/android/latest'));
      expect(requestedUrls[1], contains('github.io'));
    });

    test('Captive portal defense: rejects HTML response and falls back to secondary mirror', () async {
      int requestCount = 0;
      final client = MockClient((req) async {
        requestCount++;
        if (requestCount == 1) {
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
        platform: 'android',
        allowUnsignedTest: true,
      );

      final res = await service.checkForUpdates();
      expect(res.status, UpdateCheckStatus.updateAvailable);
      expect(requestCount, 2);
    });

    test('Platform mismatch fallback: rejects Windows payload on Android client and falls back', () async {
      final wrongPlatformJson = jsonEncode({
        'schemaVersion': 1,
        'platform': 'windows',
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
        platform: 'android',
        allowUnsignedTest: true,
      );

      final res = await service.checkForUpdates();
      expect(res.status, UpdateCheckStatus.updateAvailable);
      expect(requestCount, 2);
    });

    test('Returns upToDate when all endpoints return 404', () async {
      final client = MockClient((_) async => http.Response('Not Found', 404));

      final service = UpdateService(
        httpClient: client,
        currentVersion: '0.1.1',
        platform: 'android',
        allowUnsignedTest: true,
      );

      final res = await service.checkForUpdates();
      expect(res.status, UpdateCheckStatus.upToDate);
    });

    test('Strict isolation: Android client never sends requests to api.github.com or old repository', () async {
      final requestedUrls = <String>[];
      final client = MockClient((req) async {
        requestedUrls.add(req.url.toString());
        return http.Response('Error', 500);
      });

      final service = UpdateService(
        httpClient: client,
        currentVersion: '0.1.1',
        platform: 'android',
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

  group('Phase 3 — Ed25519 Feed Signature Verification & Fail-Closed Security (Android)', () {
    final unsignedPayload = {
      'schemaVersion': 1,
      'platform': 'android',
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
          return true;
        },
      );

      expect(verifierCalled, isTrue);
      expect(isValid, isTrue);
    });

    test('Real Ed25519 signature test: verifies throwaway signed feed with real Dart ed25519_edwards (no mock hook)', () {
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

      // 1. Valid signature verifies
      final isValid = FeedSignatureVerifier.verifyFeedSignature(
        rawJson: jsonEncode(validSignedFeed),
        metadataJson: validSignedFeed,
        testPublicKeyHex: throwawayPubHex,
      );
      expect(isValid, isTrue);

      // 2. Tampering payload fails
      final tamperedFeed = Map<String, dynamic>.from(validSignedFeed);
      tamperedFeed['version'] = '0.2.1';
      final isTamperedValid = FeedSignatureVerifier.verifyFeedSignature(
        rawJson: jsonEncode(tamperedFeed),
        metadataJson: tamperedFeed,
        testPublicKeyHex: throwawayPubHex,
      );
      expect(isTamperedValid, isFalse);

      // 3. Tampering signature byte fails
      final rawSigBytes = base64Decode(throwawaySigB64);
      rawSigBytes[0] ^= 0x01;
      final badSigFeed = Map<String, dynamic>.from(validSignedFeed);
      badSigFeed['signature'] = base64Encode(rawSigBytes);
      final isBadSigValid = FeedSignatureVerifier.verifyFeedSignature(
        rawJson: jsonEncode(badSigFeed),
        metadataJson: badSigFeed,
        testPublicKeyHex: throwawayPubHex,
      );
      expect(isBadSigValid, isFalse);
    });
  });

  group('Phase 3 — Checksum & Download Security (Android)', () {
    test('Verifies SHA-256 hash embedded directly in Android APK metadata', () async {
      final fakeBytes = utf8.encode('APK payload test data for Beside Android');
      final expectedSha256 = sha256.convert(fakeBytes).toString();

      final release = ReleaseInfo(
        tagName: 'v0.2.0',
        version: '0.2.0',
        semVer: SemVer.tryParse('0.2.0')!,
        title: 'Beside Android v0.2.0',
        publishedAt: '2026-11-01',
        bodyMarkdown: 'Notes',
        htmlUrl: 'https://github.com/thisma-labs/beside',
        isDraft: false,
        isPrerelease: false,
        assets: [
          ReleaseAsset(
            name: 'Beside-v0.2.0-Android-arm64.apk',
            browserDownloadUrl:
                'https://github.com/thisma-labs/beside/releases/download/v0.2.0/Beside-v0.2.0-Android-arm64.apk',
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
        platform: 'android',
      );

      final tempDir = Directory.systemTemp.createTempSync('beside_test_apk_');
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
            name: 'Beside-v0.2.0-Android-arm64.apk',
            browserDownloadUrl: 'https://attacker-domain.evil.com/malicious.apk',
            sizeBytes: 100,
          ),
        ],
      );

      final service = UpdateService(
        currentVersion: '0.1.1',
        platform: 'android',
      );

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
