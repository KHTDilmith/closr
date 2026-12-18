import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:app_android/update/update_service.dart';

void main() {
  group('Blocker A.1 — Installed-Version Trap & Bridge SemVer Analysis', () {
    test('Demonstrates the 0.8.0 vs 0.2.0 trap and verifies proposed bridge versions', () {
      final v011 = SemVer.tryParse('0.1.1')!;
      final v080 = SemVer.tryParse('0.8.0')!;
      final v020 = SemVer.tryParse('0.2.0')!;
      final v090 = SemVer.tryParse('0.9.0')!;
      final v100 = SemVer.tryParse('1.0.0')!;

      // 1. Shipped v0.1.1 vs Bridge v0.2.0
      expect(v020 > v011, isTrue, reason: 'v0.2.0 is strictly greater than shipped v0.1.1');

      // 2. The 0.8.0 Trap: If any client thought it was 0.8.0, 0.2.0 would FAIL to offer an update!
      expect(v020 > v080, isFalse, reason: 'TRAP CONFIRMED: 0.2.0 is NOT greater than 0.8.0');

      // 3. Safe bridge version candidates that defeat the trap:
      expect(v090 > v011, isTrue);
      expect(v090 > v080, isTrue, reason: '0.9.0 is strictly greater than BOTH 0.1.1 and 0.8.0');

      expect(v100 > v011, isTrue);
      expect(v100 > v080, isTrue, reason: '1.0.0 is strictly greater than BOTH 0.1.1 and 0.8.0');
    });
  });

  group('Blocker A.2 — Legacy Asset Contract Verification for Bridge Release', () {
    test('Legacy v0.1.1 UpdateService detects bridge release, verifies SHA256SUMS.txt, and downloads asset', () async {
      final tempDir = await Directory.systemTemp.createTemp('beside_bridge_test_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      const bridgeVersion = '0.9.0';
      const bridgeTag = 'v$bridgeVersion';
      final fakeInstallerBytes = utf8.encode('MZ-REALISTIC-BESIDE-BRIDGE-INSTALLER-V$bridgeVersion');
      final installerSha256 = sha256.convert(fakeInstallerBytes).toString();
      final installerFilename = 'Closr-Setup-v$bridgeVersion-x64.exe';
      final zipFilename = 'Closr-v$bridgeVersion-Windows-x64.zip';
      final apkFilename = 'Closr-v$bridgeVersion-Android-arm64.apk';

      final sumsContent =
          '$installerSha256  $installerFilename\n'
          '1111111111111111111111111111111111111111111111111111111111111111  $zipFilename\n'
          '2222222222222222222222222222222222222222222222222222222222222222  $apkFilename\n';

      final mockGitHubRelease = {
        'tag_name': bridgeTag,
        'name': 'Closr v$bridgeVersion — Platform Architecture Bridge Release',
        'body': '## Bridge Release\n\nMigrates Closr to independent platform feeds.',
        'draft': false,
        'prerelease': false,
        'published_at': '2026-11-02T12:00:00Z',
        'html_url': 'https://github.com/thisma-labs/beside/releases/tag/$bridgeTag',
        'assets': [
          {
            'name': installerFilename,
            'browser_download_url':
                'https://github.com/thisma-labs/beside/releases/download/$bridgeTag/$installerFilename',
            'size': fakeInstallerBytes.length,
            'content_type': 'application/vnd.microsoft.portable-executable',
          },
          {
            'name': zipFilename,
            'browser_download_url':
                'https://github.com/thisma-labs/beside/releases/download/$bridgeTag/$zipFilename',
            'size': 15000000,
            'content_type': 'application/zip',
          },
          {
            'name': apkFilename,
            'browser_download_url':
                'https://github.com/thisma-labs/beside/releases/download/$bridgeTag/$apkFilename',
            'size': 34000000,
            'content_type': 'application/vnd.android.package-archive',
          },
          {
            'name': 'SHA256SUMS.txt',
            'browser_download_url':
                'https://github.com/thisma-labs/beside/releases/download/$bridgeTag/SHA256SUMS.txt',
            'size': sumsContent.length,
            'content_type': 'text/plain',
          },
        ],
      };

      final client = MockClient((req) async {
        if (req.url.path == '/repos/thisma-labs/beside/releases/latest') {
          return http.Response(jsonEncode(mockGitHubRelease), 200, headers: {
            'content-type': 'application/json',
            'etag': '"bridge-etag-123"',
          });
        }
        if (req.url.path.endsWith('SHA256SUMS.txt')) {
          return http.Response(sumsContent, 200, headers: {
            'content-type': 'text/plain',
          });
        }
        if (req.url.path.endsWith(installerFilename)) {
          return http.Response.bytes(fakeInstallerBytes, 200, headers: {
            'content-type': 'application/octet-stream',
          });
        }
        return http.Response('Not Found', 404);
      });

      // Legacy client running installed version 0.1.1 targeting legacy GitHub releases endpoint
      final legacyService = UpdateService(
        httpClient: client,
        currentVersion: '0.1.1',
        customEndpoints: ['https://api.github.com/repos/thisma-labs/beside/releases/latest'],
        allowUnsignedTest: true,
      );

      // 1. Detect Bridge Update
      final result = await legacyService.checkForUpdates();
      expect(result.status, UpdateCheckStatus.updateAvailable);
      expect(result.latestRelease, isNotNull);
      expect(result.latestRelease!.version, bridgeVersion);

      // 2. Verify Asset Selection Contract
      final release = result.latestRelease!;
      final installer = release.selectWindowsInstallerAsset();
      final zip = release.selectWindowsPortableZipAsset();
      final apk = release.selectAndroidApkAsset();
      final checksums = release.selectChecksumsAsset();

      expect(installer, isNotNull);
      expect(installer!.name, installerFilename);
      expect(zip, isNotNull);
      expect(zip!.name, zipFilename);
      expect(apk, isNotNull);
      expect(apk!.name, apkFilename);
      expect(checksums, isNotNull);
      expect(checksums!.name, 'SHA256SUMS.txt');

      // 3. Download and Verify with SHA-256
      final downloadedPath = await legacyService.downloadAndVerifyAsset(
        release: release,
        asset: installer,
        destinationDirectory: tempDir.path,
      );

      expect(File(downloadedPath).existsSync(), isTrue);
      final downloadedBytes = await File(downloadedPath).readAsBytes();
      expect(sha256.convert(downloadedBytes).toString(), installerSha256);
    });

    test('Throws UpdateVerificationException if SHA256SUMS.txt is missing from release', () async {
      final mockReleaseNoSums = {
        'tag_name': 'v0.9.0',
        'name': 'Closr v0.9.0',
        'body': 'Notes',
        'draft': false,
        'prerelease': false,
        'published_at': '2026-11-02T12:00:00Z',
        'html_url': 'https://github.com/thisma-labs/beside/releases/tag/v0.9.0',
        'assets': [
          {
            'name': 'Closr-Setup-v0.9.0-x64.exe',
            'browser_download_url':
                'https://github.com/thisma-labs/beside/releases/download/v0.9.0/Beside-Setup-v0.9.0-x64.exe',
            'size': 12000000,
            'content_type': 'application/octet-stream',
          }
          // Note: SHA256SUMS.txt is intentionally omitted
        ],
      };

      final client = MockClient((req) async {
        return http.Response(jsonEncode(mockReleaseNoSums), 200, headers: {
          'content-type': 'application/json',
        });
      });

      final service = UpdateService(
        httpClient: client,
        currentVersion: '0.1.1',
        allowUnsignedTest: true,
      );
      final check = await service.checkForUpdates();
      final release = check.latestRelease!;
      final installer = release.selectWindowsInstallerAsset()!;

      expect(
        () => service.downloadAndVerifyAsset(
          release: release,
          asset: installer,
          destinationDirectory: Directory.systemTemp.path,
        ),
        throwsA(isA<UpdateVerificationException>()),
      );
    });
  });
}
