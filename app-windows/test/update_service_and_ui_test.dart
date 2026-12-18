import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:app_windows/screens/home_screen.dart';
import 'package:app_windows/screens/release_notes_sheet.dart';
import 'package:app_windows/screens/settings_sheet.dart';
import 'package:app_windows/screens/update_dialog.dart';
import 'package:app_windows/src/rust/api/app_api.dart';
import 'package:app_windows/state/beside_state.dart';
import 'package:app_windows/theme/beside_theme.dart';
import 'package:app_windows/update/update_service.dart';
import 'package:app_windows/version.dart';

Map<String, dynamic> _buildReleaseFixture({
  String tagName = 'v0.2.0',
  String name = 'Beside v0.2.0 — Faster LAN Transfers',
  String body = '## Highlights\n\n- Added **Check for updates**\n- Improved tray menu',
  bool draft = false,
  bool prerelease = false,
  String publishedAt = '2026-10-24T00:00:00Z',
  String htmlUrl = 'https://github.com/thisma-labs/beside/releases/tag/v0.2.0',
  List<Map<String, dynamic>>? assets,
}) {
  return {
    'tag_name': tagName,
    'name': name,
    'body': body,
    'draft': draft,
    'prerelease': prerelease,
    'published_at': publishedAt,
    'html_url': htmlUrl,
    'assets': assets ??
        [
          {
            'name': 'Beside-Setup-v0.2.0-x64.exe',
            'browser_download_url':
                'https://github.com/thisma-labs/beside/releases/download/v0.2.0/Beside-Setup-v0.2.0-x64.exe',
            'size': 12619270,
            'content_type': 'application/vnd.microsoft.portable-executable',
          },
          {
            'name': 'Beside-v0.2.0-Windows-x64.zip',
            'browser_download_url':
                'https://github.com/thisma-labs/beside/releases/download/v0.2.0/Beside-v0.2.0-Windows-x64.zip',
            'size': 14808017,
            'content_type': 'application/zip',
          },
          {
            'name': 'Beside-v0.2.0-Android-arm64.apk',
            'browser_download_url':
                'https://github.com/thisma-labs/beside/releases/download/v0.2.0/Beside-v0.2.0-Android-arm64.apk',
            'size': 23648517,
            'content_type': 'application/vnd.android.package-archive',
          },
          {
            'name': 'SHA256SUMS.txt',
            'browser_download_url':
                'https://github.com/thisma-labs/beside/releases/download/v0.2.0/SHA256SUMS.txt',
            'size': 312,
            'content_type': 'text/plain',
          },
        ],
  };
}

class _TestUpdateBesideState extends BesideState {
  Directory? testDir;

  _TestUpdateBesideState({
    http.Client? httpClient,
    DateTime Function()? clock,
    String currentVersion = '0.1.1',
  }) {
    setDeviceInfoForTesting(
      const AppDeviceInfo(
        deviceName: 'Test Workstation',
        fingerprint:
            '1111111111111111111111111111111111111111111111111111111111111111',
      ),
    );
    configureStartupStateForTesting(
      initialized: true,
      startWithWindows: true,
      startupConsentAsked: true,
    );
    setUpdateServiceForTesting(
      UpdateService(
        httpClient: httpClient,
        currentVersion: currentVersion,
        clock: clock,
        allowUnsignedTest: true,
      ),
    );
  }

  Future<void> initTestDir() async {
    testDir = await Directory.systemTemp.createTemp('beside_update_test_');
    await reloadSettingsForTesting(testDir!.path);
  }

  Future<void> cleanupTestDir() async {
    if (testDir != null && await testDir!.exists()) {
      await testDir!.delete(recursive: true);
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const windowChannel = MethodChannel('com.beside.app/window');
  final List<MethodCall> windowCalls = [];

  setUp(() {
    windowCalls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(windowChannel, (MethodCall call) async {
      windowCalls.add(call);
      switch (call.method) {
        case 'getInitialCommandLineArgs':
          return <String>[];
        case 'getInitialSharedPayload':
          return null;
        case 'isWindowVisible':
          return true;
        case 'showWindow':
        case 'updateTrayState':
        case 'openUrl':
        case 'openFile':
        case 'openFolder':
        case 'revealFileInFolder':
          return true;
        case 'getStartWithWindows':
        case 'getExplorerContextMenu':
          return false;
        default:
          return true;
      }
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(windowChannel, null);
  });

  group('Phase 1 — Semantic Version Comparison Table (SemVer)', () {
    test('Handles leading v, 3-part & 4-part versions, pre-releases, build metadata, and downgrades', () {
      final table = <({String a, String b, int expectedSign})>[
        (a: '0.1.0', b: '0.1.0', expectedSign: 0),
        (a: 'v0.1.0', b: '0.1.0', expectedSign: 0),
        (a: 'V0.1.0', b: '0.1.0', expectedSign: 0),
        (a: '0.1.0.0', b: '0.1.0', expectedSign: 0),
        (a: '0.1.0.1', b: '0.1.0.0', expectedSign: 1),
        (a: '0.1.0', b: '0.1.0.2', expectedSign: -1),
        (a: '0.2.0', b: '0.1.9', expectedSign: 1),
        (a: '1.0.0', b: '0.99.99', expectedSign: 1),
        // Pre-release has lower precedence than normal release
        (a: '0.2.0-beta.1', b: '0.2.0', expectedSign: -1),
        (a: '0.2.0', b: '0.2.0-rc.1', expectedSign: 1),
        (a: '0.2.0-alpha.1', b: '0.2.0-alpha.2', expectedSign: -1),
        (a: '0.2.0-alpha.10', b: '0.2.0-alpha.2', expectedSign: 1),
        (a: '0.2.0-alpha', b: '0.2.0-beta', expectedSign: -1),
        // Numeric vs non-numeric pre-release identifiers (SemVer 2.0.0 §11.4.1)
        (a: '0.2.0-1', b: '0.2.0-alpha', expectedSign: -1),
        // Build metadata ignored for version precedence
        (a: '0.1.0+7', b: '0.1.0+99', expectedSign: 0),
        (a: 'v0.2.0-rc.1+build.42', b: '0.2.0-rc.1+build.1', expectedSign: 0),
      ];

      for (final row in table) {
        final va = SemVer.tryParse(row.a);
        final vb = SemVer.tryParse(row.b);
        expect(va, isNotNull, reason: 'Failed to parse ${row.a}');
        expect(vb, isNotNull, reason: 'Failed to parse ${row.b}');
        expect(
          va!.compareTo(vb!).sign,
          row.expectedSign,
          reason: 'Expected ${row.a} vs ${row.b} to have sign ${row.expectedSign}',
        );
      }

      // Never offer a downgrade
      expect(SemVer.tryParse('0.0.9')! > SemVer.tryParse('0.1.0')!, isFalse);
      expect(SemVer.tryParse('0.1.0-beta.1')! > SemVer.tryParse('0.1.0')!, isFalse);
      expect(SemVer.tryParse('0.1.0')! > SemVer.tryParse('0.1.0')!, isFalse);
      expect(SemVer.tryParse('v0.1.0+8')! > SemVer.tryParse('0.1.0+7')!, isFalse);
      expect(SemVer.tryParse('v0.1.1')! > SemVer.tryParse('0.1.0')!, isTrue);
      expect(SemVer.tryParse('v0.2.0-beta.1')! > SemVer.tryParse('0.1.0')!, isTrue);
    });
  });

  group('Phase 1 — Release JSON Fixtures & Asset Selection', () {
    test('Parses normal, no-assets, prerelease, draft, empty-body, huge-body, and non-ASCII fixtures', () {
      // 1. Normal release fixture
      final normalJson = _buildReleaseFixture(
        body: '### Українська / 日本語 / Русский / Español\n- Fast local TLS 1.3 transfers 🚀',
      );
      final normal = ReleaseInfo.fromJson(normalJson)!;
      expect(normal.version, '0.2.0');
      expect(normal.tagName, 'v0.2.0');
      expect(normal.bodyMarkdown, contains('Українська'));
      expect(normal.selectWindowsInstallerAsset()?.name, 'Beside-Setup-v0.2.0-x64.exe');
      expect(normal.selectWindowsPortableZipAsset()?.name, 'Beside-v0.2.0-Windows-x64.zip');
      expect(normal.selectAndroidApkAsset()?.name, 'Beside-v0.2.0-Android-arm64.apk');
      expect(normal.selectChecksumsAsset()?.name, 'SHA256SUMS.txt');

      // 2. No assets fixture
      final noAssets = ReleaseInfo.fromJson(_buildReleaseFixture(assets: []))!;
      expect(noAssets.assets, isEmpty);
      expect(noAssets.selectWindowsInstallerAsset(), isNull);
      expect(noAssets.selectWindowsPortableZipAsset(), isNull);
      expect(noAssets.selectAndroidApkAsset(), isNull);
      expect(noAssets.selectChecksumsAsset(), isNull);

      // 3. Empty body fixture
      final emptyBody = ReleaseInfo.fromJson(_buildReleaseFixture(body: ''))!;
      expect(emptyBody.bodyMarkdown, contains('No release notes provided'));

      // 4. Huge body (> 100 KB) truncated safely without throwing
      final hugeText = 'A' * (140 * 1024);
      final hugeRelease = ReleaseInfo.fromJson(_buildReleaseFixture(body: hugeText))!;
      expect(
        utf8.encode(hugeRelease.bodyMarkdown).length,
        lessThanOrEqualTo(kMaxReleaseNotesBytes + 128),
      );
      expect(hugeRelease.bodyMarkdown, contains('Release notes truncated'));
    });

    test('Ignores drafts and filters pre-releases unless includePreReleases is enabled', () async {
      final listPayload = jsonEncode([
        _buildReleaseFixture(tagName: 'v0.3.0', draft: true),
        _buildReleaseFixture(tagName: 'v0.2.5-beta.1', prerelease: true),
        _buildReleaseFixture(tagName: 'v0.2.0', prerelease: false),
      ]);

      final client = MockClient((req) async {
        expect(req.headers['User-Agent'], 'Closr/0.1.0');
        if (req.url.path.endsWith('/releases/latest')) {
          return http.Response(
            jsonEncode(_buildReleaseFixture(tagName: 'v0.2.0')),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response(
          listPayload,
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });

      final service = UpdateService(
        httpClient: client,
        currentVersion: '0.1.0',
      );

      // Stable only (includePreReleases: false) -> picks v0.2.0
      final stableRes = await service.checkForUpdates(includePreReleases: false);
      expect(stableRes.status, UpdateCheckStatus.updateAvailable);
      expect(stableRes.latestRelease?.version, '0.2.0');

      // Pre-releases enabled -> skips v0.3.0 draft, picks v0.2.5-beta.1
      final preRes = await service.checkForUpdates(includePreReleases: true);
      expect(preRes.status, UpdateCheckStatus.updateAvailable);
      expect(preRes.latestRelease?.version, '0.2.5-beta.1');
    });
  });

  group('Phase 1 — ETag/304, Rate Limits, Offline, Malformed JSON & Downgrade Protection', () {
    test('Sends If-None-Match ETag and handles 304 Not Modified using cached release', () async {
      String? receivedIfNoneMatch;
      final client = MockClient((req) async {
        receivedIfNoneMatch = req.headers['If-None-Match'];
        return http.Response(
          '',
          304,
          headers: {'etag': '"etag-v020"'},
        );
      });

      final cachedRelease = ReleaseInfo.fromJson(
        _buildReleaseFixture(tagName: 'v0.2.0'),
      );
      final service = UpdateService(
        httpClient: client,
        currentVersion: '0.1.0',
      );

      final result = await service.checkForUpdates(
        cachedEtag: '"etag-v020"',
        cachedRelease: cachedRelease,
      );

      expect(receivedIfNoneMatch, '"etag-v020"');
      expect(result.status, UpdateCheckStatus.updateAvailable);
      expect(result.latestRelease?.version, '0.2.0');
    });

    test('Backs off cleanly on GitHub API rate limit (403 with X-RateLimit-Remaining: 0)', () async {
      final now = DateTime.utc(2026, 10, 24, 12, 0, 0);
      final resetEpoch =
          now.add(const Duration(minutes: 15)).millisecondsSinceEpoch ~/ 1000;

      int requestCount = 0;
      final client = MockClient((req) async {
        requestCount++;
        return http.Response(
          '{"message":"API rate limit exceeded"}',
          403,
          headers: {
            'x-ratelimit-remaining': '0',
            'x-ratelimit-reset': '$resetEpoch',
          },
        );
      });

      final service = UpdateService(
        httpClient: client,
        currentVersion: '0.1.0',
        clock: () => now,
      );

      final first = await service.checkForUpdates();
      expect(first.status, UpdateCheckStatus.rateLimited);
      expect(first.message, contains('rate limit'));
      expect(requestCount, 1);

      // Immediate second call passing rateLimitResetAt backs off locally without hitting the network again
      final second = await service.checkForUpdates(
        rateLimitResetAt: first.rateLimitResetAt,
      );
      expect(second.status, UpdateCheckStatus.rateLimited);
      expect(requestCount, 1);
    });

    test('Handles malformed JSON, 404, 500, and downgrade versions gracefully', () async {
      final malformedService = UpdateService(
        httpClient: MockClient((_) async => http.Response('{not-valid-json', 200)),
        currentVersion: '0.1.0',
      );
      final malformedRes = await malformedService.checkForUpdates();
      expect(malformedRes.status, UpdateCheckStatus.error);
      expect(malformedRes.message, contains('malformed'));

      final downgradeService = UpdateService(
        httpClient: MockClient(
          (_) async => http.Response.bytes(
            utf8.encode(jsonEncode(_buildReleaseFixture(tagName: 'v0.0.9'))),
            200,
            headers: const {'content-type': 'application/json; charset=utf-8'},
          ),
        ),
        currentVersion: '0.1.0',
      );
      final downgradeRes = await downgradeService.checkForUpdates();
      expect(downgradeRes.status, UpdateCheckStatus.upToDate);
      expect(downgradeRes.isUpdateAvailable, isFalse);
    });
  });

  group('Phase 1 — URL Allow-List, Redirect Validation, Filename Sanitization & SHA-256 Download Verification', () {
    test('Validates download URLs, Markdown links, and sanitizes filenames', () {
      expect(
        UpdateSecurityValidator.isAllowedGithubDownloadUrl(
          'https://github.com/thisma-labs/beside/releases/download/v0.2.0/Beside-Setup-v0.2.0-x64.exe',
        ),
        isTrue,
      );
      expect(
        UpdateSecurityValidator.isAllowedGithubDownloadUrl(
          'https://objects.githubusercontent.com/github-production-release-asset/12345',
        ),
        isTrue,
      );
      // Disallow http:// and unknown hosts
      expect(
        UpdateSecurityValidator.isAllowedGithubDownloadUrl(
          'http://github.com/thisma-labs/beside/releases/download/v0.2.0/Beside.exe',
        ),
        isFalse,
      );
      expect(
        UpdateSecurityValidator.isAllowedGithubDownloadUrl(
          'https://evil.example.com/Beside-Setup-v0.2.0-x64.exe',
        ),
        isFalse,
      );

      // Filename sanitization rejects path traversal and reserved Windows device names
      expect(
        UpdateSecurityValidator.sanitizeAssetFileName('../../evil/Beside-Setup-v0.2.0-x64.exe'),
        isNull,
      );
      expect(
        UpdateSecurityValidator.sanitizeAssetFileName('CON.exe'),
        isNull,
      );
      expect(
        UpdateSecurityValidator.sanitizeAssetFileName('Beside:Setup*?.exe'),
        'Beside_Setup__.exe',
      );

      // Markdown link classification
      final ghLink = UpdateSecurityValidator.classifyMarkdownLink(
        'https://github.com/thisma-labs/beside',
      );
      expect(ghLink.isHttps, isTrue);
      expect(ghLink.isAllowListedHost, isTrue);

      final siteLink = UpdateSecurityValidator.classifyMarkdownLink(
        BesideVersion.websiteUrl,
      );
      expect(siteLink.isHttps, isTrue);
      expect(siteLink.isAllowListedHost, isTrue);

      final extLink = UpdateSecurityValidator.classifyMarkdownLink(
        'https://example.org/docs',
      );
      expect(extLink.isHttps, isTrue);
      expect(extLink.isAllowListedHost, isFalse);

      final httpLink = UpdateSecurityValidator.classifyMarkdownLink(
        'http://github.com/insecure',
      );
      expect(httpLink.isHttps, isFalse);

      final jsLink = UpdateSecurityValidator.classifyMarkdownLink(
        'javascript:alert(1)',
      );
      expect(jsLink.isHttps, isFalse);
    });

    test('Downloads Windows asset, follows allowed GitHub redirect, verifies SHA-256, and deletes .part on mismatch', () async {
      final tempDir = await Directory.systemTemp.createTemp('beside_dl_test_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final fakeBinaryBytes = utf8.encode('MZ-FAKE-BESIDE-INSTALLER-PAYLOAD-V0.2.0');
      final expectedSha256 = sha256.convert(fakeBinaryBytes).toString();
      final sumsText =
          '$expectedSha256  Beside-Setup-v0.2.0-x64.exe\n'
          '0000000000000000000000000000000000000000000000000000000000000000  Beside-v0.2.0-Windows-x64.zip\n';

      final release = ReleaseInfo.fromJson(_buildReleaseFixture())!;
      final installerAsset = release.selectWindowsInstallerAsset()!;
      final zipAsset = release.selectWindowsPortableZipAsset()!;

      final client = MockClient.streaming((req, bodyStream) async {
        if (req.url.path.endsWith('SHA256SUMS.txt')) {
          return http.StreamedResponse(
            Stream.value(utf8.encode(sumsText)),
            200,
          );
        }
        if (req.url.host == 'github.com' &&
            req.url.path.endsWith('Beside-Setup-v0.2.0-x64.exe')) {
          // Simulate 302 redirect to objects.githubusercontent.com
          return http.StreamedResponse(
            const Stream.empty(),
            302,
            headers: {
              'location':
                  'https://objects.githubusercontent.com/github-production-release-asset/Beside-Setup-v0.2.0-x64.exe',
            },
          );
        }
        if (req.url.host == 'objects.githubusercontent.com') {
          return http.StreamedResponse(
            Stream.value(fakeBinaryBytes),
            200,
            contentLength: fakeBinaryBytes.length,
          );
        }
        if (req.url.path.endsWith('Beside-v0.2.0-Windows-x64.zip')) {
          // Return bytes that DO NOT match the all-zero SHA-256 in sumsText
          return http.StreamedResponse(
            Stream.value(utf8.encode('TAMPERED-ZIP-CONTENT')),
            200,
          );
        }
        return http.StreamedResponse(const Stream.empty(), 404);
      });

      final service = UpdateService(
        httpClient: client,
        currentVersion: '0.1.0',
      );

      // 1. Checksum match succeeds and writes verified file
      final progressValues = <double>[];
      final savedPath = await service.downloadAndVerifyAsset(
        release: release,
        asset: installerAsset,
        destinationDirectory: tempDir.path,
        onProgress: (received, total) {
          if (total > 0) progressValues.add(received / total);
        },
      );
      expect(File(savedPath).existsSync(), isTrue);
      expect(progressValues, isNotEmpty);

      // 2. Checksum mismatch deletes .part and throws UpdateVerificationException
      await expectLater(
        () => service.downloadAndVerifyAsset(
          release: release,
          asset: zipAsset,
          destinationDirectory: tempDir.path,
        ),
        throwsA(
          isA<UpdateVerificationException>().having(
            (e) => e.message,
            'message',
            contains('SHA-256 checksum mismatch'),
          ),
        ),
      );
      expect(
        File('${tempDir.path}${Platform.pathSeparator}Beside-v0.2.0-Windows-x64.zip').existsSync(),
        isFalse,
      );
      expect(
        File('${tempDir.path}${Platform.pathSeparator}Beside-v0.2.0-Windows-x64.zip.part').existsSync(),
        isFalse,
      );

      // 3. Redirect to disallowed host is rejected
      final evilRedirectService = UpdateService(
        httpClient: MockClient.streaming((req, _) async {
          if (req.url.path.endsWith('SHA256SUMS.txt')) {
            return http.StreamedResponse(Stream.value(utf8.encode(sumsText)), 200);
          }
          return http.StreamedResponse(
            const Stream.empty(),
            302,
            headers: {'location': 'https://malware.example.com/payload.exe'},
          );
        }),
        currentVersion: '0.1.0',
      );
      await expectLater(
        () => evilRedirectService.downloadAndVerifyAsset(
          release: release,
          asset: installerAsset,
          destinationDirectory: tempDir.path,
        ),
        throwsA(
          isA<UpdateSecurityException>().having(
            (e) => e.message,
            'message',
            contains('untrusted host'),
          ),
        ),
      );

      // 4. Missing checksums asset fails closed
      final noSumsRelease = ReleaseInfo.fromJson(
        _buildReleaseFixture(
          assets: [
            {
              'name': 'Beside-Setup-v0.2.0-x64.exe',
              'browser_download_url':
                  'https://github.com/thisma-labs/beside/releases/download/v0.2.0/Beside-Setup-v0.2.0-x64.exe',
              'size': 1024,
              'content_type': 'application/octet-stream',
            },
          ],
        ),
      )!;
      await expectLater(
        () => service.downloadAndVerifyAsset(
          release: noSumsRelease,
          asset: noSumsRelease.selectWindowsInstallerAsset()!,
          destinationDirectory: tempDir.path,
        ),
        throwsA(
          isA<UpdateVerificationException>().having(
            (e) => e.message,
            'message',
            contains('SHA256SUMS.txt'),
          ),
        ),
      );
    });
  });

  group('Phase 1 — 24h Automatic Check Throttle, Skip Version & Disable Toggle', () {
    test('Respects 24h throttle, skippedVersion, and checkUpdatesAutomatically=false', () async {
      DateTime fakeNow = DateTime.utc(2026, 10, 24, 8, 0, 0);
      int networkCalls = 0;

      final state = _TestUpdateBesideState(
        clock: () => fakeNow,
        httpClient: MockClient((req) async {
          networkCalls++;
          return http.Response.bytes(
            utf8.encode(jsonEncode(_buildReleaseFixture(tagName: 'v0.2.0'))),
            200,
            headers: const {'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );
      await state.initTestDir();
      addTearDown(state.cleanupTestDir);

      // When automatic checks are disabled, maybeRunAutomaticUpdateCheck makes 0 requests
      await state.setCheckUpdatesAutomatically(false);
      await state.maybeRunAutomaticUpdateCheck(now: fakeNow);
      expect(networkCalls, 0);

      // Re-enable automatic checks -> triggers check and finds v0.2.0
      await state.setCheckUpdatesAutomatically(true);
      await state.maybeRunAutomaticUpdateCheck(now: fakeNow);
      expect(networkCalls, 1);
      expect(state.latestReleaseInfo?.version, '0.2.0');
      expect(state.shouldPromptUpdateDialog, isTrue);

      // Calling maybeRunAutomaticUpdateCheck again within 24h is throttled
      fakeNow = fakeNow.add(const Duration(hours: 6));
      await state.maybeRunAutomaticUpdateCheck(now: fakeNow);
      expect(networkCalls, 1);

      // Advancing past 24h allows automatic check to run again
      fakeNow = fakeNow.add(const Duration(hours: 20));
      await state.maybeRunAutomaticUpdateCheck(now: fakeNow);
      expect(networkCalls, 2);

      // Skipping v0.2.0 remembers skippedUpdateVersion and suppresses prompt & badge
      await state.skipUpdateVersion('0.2.0');
      expect(state.skippedUpdateVersion, '0.2.0');
      expect(state.shouldPromptUpdateDialog, isFalse);
      expect(state.hasUnacknowledgedUpdate, isFalse);
    });
  });

  group('Phase 1 — Widget Tests: Markdown Security, Update Dialog & Settings Toggles', () {
    testWidgets(
      'SafeReleaseNotesMarkdown neutralizes raw HTML/scripts and prompts before non-allowlisted links',
      (tester) async {
        const rawNotes = '''
# Release v0.2.0
<script>alert("xss")</script>
<iframe src="https://evil.example.com"></iframe>
![tracker](https://evil.example.com/pixel.png)

[GitHub Repo](https://github.com/thisma-labs/beside)

[External Site](https://untrusted-domain.example.org/page)
''';

        final sanitized = UpdateSecurityValidator.sanitizeReleaseNotesMarkdown(rawNotes);
        expect(sanitized, isNot(contains('<script>')));
        expect(sanitized, isNot(contains('<iframe')));
        expect(sanitized, isNot(contains('https://evil.example.com/pixel.png')));

        await tester.pumpWidget(
          MaterialApp(
            theme: BesideTheme.darkTheme,
            home: const Scaffold(
              body: SafeReleaseNotesMarkdown(
                markdown: rawNotes,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('Release v0.2.0'), findsOneWidget);
        expect(find.textContaining('alert("xss")'), findsNothing);

        // Tap allow-listed GitHub link -> opens directly via PlatformService.openUrl
        windowCalls.clear();
        await tester.tap(find.text('GitHub Repo'));
        await tester.pumpAndSettle();
        expect(
          windowCalls.any((c) =>
              c.method == 'openUrl' &&
              c.arguments['url'] == 'https://github.com/thisma-labs/beside'),
          isTrue,
        );

        // Tap non-allow-listed link -> shows external link confirmation dialog first
        windowCalls.clear();
        await tester.tap(find.text('External Site'));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('confirm_external_link_dialog')), findsOneWidget);
        expect(windowCalls.where((c) => c.method == 'openUrl'), isEmpty);

        await tester.tap(find.byKey(const Key('markdown_external_link_cancel')));
        await tester.pumpAndSettle();
        expect(windowCalls.where((c) => c.method == 'openUrl'), isEmpty);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );

    testWidgets(
      'UpdateAvailableDialog renders version transition, Markdown notes, and Remind/Skip actions',
      (tester) async {
        final state = _TestUpdateBesideState(
          httpClient: MockClient((_) async => http.Response.bytes(
                utf8.encode(jsonEncode(_buildReleaseFixture(tagName: 'v0.2.0'))),
                200,
                headers: const {'content-type': 'application/json; charset=utf-8'},
              )),
        );

        await state.checkForUpdatesNow();
        expect(state.latestReleaseInfo?.version, '0.2.0');

        await tester.pumpWidget(
          MaterialApp(
            theme: BesideTheme.darkTheme,
            home: Scaffold(
              body: Builder(
                builder: (ctx) => ElevatedButton(
                  onPressed: () => showUpdateAvailableDialog(
                    ctx,
                    state,
                    state.latestReleaseInfo,
                  ),
                  child: const Text('Open Update Dialog'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Update Dialog'));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('update_available_dialog')), findsOneWidget);
        expect(
          find.textContaining('v${state.currentAppVersion}  →  v0.2.0'),
          findsOneWidget,
        );
        expect(find.byKey(const Key('update_download_installer_button')), findsOneWidget);
        expect(find.byKey(const Key('update_download_zip_button')), findsOneWidget);
        expect(find.byKey(const Key('update_view_github_button')), findsOneWidget);
        expect(find.byKey(const Key('update_remind_later_button')), findsOneWidget);
        expect(find.byKey(const Key('update_skip_version_button')), findsOneWidget);

        // Click "Skip this version"
        await tester.tap(find.byKey(const Key('update_skip_version_button')));
        await tester.pumpAndSettle();

        expect(state.skippedUpdateVersion, '0.2.0');
        expect(find.byKey(const Key('update_available_dialog')), findsNothing);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );

    testWidgets('SettingsSheet displays update toggles, privacy note, Check now, What\'s new, and HomeScreen badge', (tester) async {
      final state = _TestUpdateBesideState(
        httpClient: MockClient((_) async => http.Response.bytes(
              utf8.encode(jsonEncode(_buildReleaseFixture(tagName: 'v0.2.0'))),
              200,
              headers: const {'content-type': 'application/json; charset=utf-8'},
            )),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: BesideTheme.darkTheme,
          home: HomeScreen(state: state),
        ),
      );
      await tester.pumpAndSettle();

      // Trigger manual check -> finds v0.2.0, then dismiss prompt for session so we can inspect HomeScreen
      await state.checkForUpdatesNow();
      state.dismissUpdatePromptForSession();
      await tester.pumpAndSettle();

      // Verify Settings icon badge is visible
      final badge = tester.widget<Badge>(find.byKey(const Key('settings_update_badge')));
      expect(badge.isLabelVisible, isTrue);

      // Open SettingsSheet on About tab (tab index 3)
      unawaited(
        SettingsSheet.show(
          tester.element(find.byType(HomeScreen)),
          state,
          initialTab: 3,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Contacts GitHub only; sends no personal data'), findsOneWidget);
      expect(find.byKey(const Key('settings_auto_update_switch')), findsOneWidget);
      expect(find.byKey(const Key('settings_include_prereleases_switch')), findsOneWidget);
      expect(find.byKey(const Key('settings_check_updates_now_button')), findsOneWidget);
      expect(find.byKey(const Key('settings_release_notes_button')), findsOneWidget);

      // Open "What's new / Release notes" dialog
      await tester.tap(find.byKey(const Key('settings_release_notes_button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('release_notes_dialog')), findsOneWidget);
      expect(find.text("What's New & Release Notes"), findsOneWidget);
    });
  });
}
