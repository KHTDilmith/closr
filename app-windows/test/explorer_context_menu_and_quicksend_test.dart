import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app_windows/platform/platform_service.dart';
import 'package:app_windows/screens/home_screen.dart';
import 'package:app_windows/screens/settings_sheet.dart';
import 'package:app_windows/src/rust/api/app_api.dart';
import 'package:app_windows/state/beside_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const windowChannel = MethodChannel('com.beside.app/window');
  final List<MethodCall> windowCalls = [];
  List<String> mockInitialArgs = [];

  late Directory tempDir;

  setUp(() {
    windowCalls.clear();
    mockInitialArgs = [];
    tempDir = Directory.systemTemp.createTempSync('beside_quicksend_test_');

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      windowChannel,
      (MethodCall call) async {
        windowCalls.add(call);
        switch (call.method) {
          case 'isWindowVisible':
            return true;
          case 'getStartWithWindows':
            return true;
          case 'setStartWithWindows':
            return true;
          case 'getExplorerContextMenu':
            return true;
          case 'setExplorerContextMenu':
            return true;
          case 'showWindow':
          case 'hideWindow':
          case 'quitApplication':
          case 'updateTrayState':
          case 'showTrayBalloon':
          case 'setWindowTheme':
            return true;
          case 'getInitialCommandLineArgs':
            final res = List<String>.from(mockInitialArgs);
            mockInitialArgs.clear();
            return res;
          default:
            return null;
        }
      },
    );
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(windowChannel, null);
    try {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    } catch (_) {}
  });

  group('Step 4: Explorer Context Menu ("Send with Closr") & Quick-Send Tests', () {
    test('resolvePathsForQuickSend handles single file, multiple files, special characters, folders with preserved hierarchy, and missing paths', () {
      final file1 = File('${tempDir.path}${Platform.pathSeparator}report & summary (2026).txt');
      file1.writeAsStringSync('Hello world 12345');

      final folder = Directory('${tempDir.path}${Platform.pathSeparator}Project Alpha');
      final subFolder = Directory('${folder.path}${Platform.pathSeparator}docs${Platform.pathSeparator}specs');
      subFolder.createSync(recursive: true);
      final nestedFile1 = File('${folder.path}${Platform.pathSeparator}README.md');
      final nestedFile2 = File('${subFolder.path}${Platform.pathSeparator}architecture.md');
      nestedFile1.writeAsStringSync('# Project Alpha');
      nestedFile2.writeAsStringSync('TLS 1.3 spec');

      final missingPath = '${tempDir.path}${Platform.pathSeparator}does_not_exist.bin';

      final resolution = PlatformService.resolvePathsForQuickSend([
        '--minimized',
        '"${file1.path}"',
        file1.path, // duplicate should be deduplicated
        folder.path,
        missingPath,
      ]);

      expect(resolution.containsDirectory, isTrue);
      expect(resolution.missingPaths, equals([missingPath]));
      expect(resolution.items.length, equals(3));

      final relpaths = resolution.items.map((e) => e.relpath).toList();
      expect(relpaths, contains('report & summary (2026).txt'));
      expect(relpaths, contains('Project Alpha/README.md'));
      expect(relpaths, contains('Project Alpha/docs/specs/architecture.md'));
    });

    testWidgets(
      'SettingsSheet on Windows toggles "Show Send with Closr in Explorer context menu" in Free tier',
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
      (tester) async {
        final state = BesideState();
        state.configureStartupStateForTesting(
          initialized: true,
          startWithWindows: true,
          startupConsentAsked: true,
          explorerContextMenu: true,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SettingsSheet(
                state: state,
                initialTab: 1, // Transfers tab
                isInline: true,
              ),
            ),
          ),
        );

        final menuSwitch = find.byKey(const Key('explorer_context_menu_switch'));
        expect(menuSwitch, findsOneWidget);

        await tester.ensureVisible(menuSwitch);
        await tester.tap(menuSwitch);
        await tester.pumpAndSettle();

        expect(state.explorerContextMenu, isFalse);
        expect(
          windowCalls.any((c) =>
              c.method == 'setExplorerContextMenu' &&
              (c.arguments as Map)['enabled'] == false),
          isTrue,
        );
        // Must not trigger ProUpgradeSheet
        expect(find.text('Upgrade to Closr Pro'), findsNothing);
      },
    );

    testWidgets(
      'Quick-Send enforces Free tier limits (folder, >1 file, >1 MB) with ProUpgradeSheet',
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
      (tester) async {
        final folder = Directory('${tempDir.path}${Platform.pathSeparator}MyFolder');
        folder.createSync(recursive: true);
        final nestedFile = File('${folder.path}${Platform.pathSeparator}item.txt');
        nestedFile.writeAsStringSync('content');

        final state = BesideState();
        state.setDeviceInfoForTesting(
          const AppDeviceInfo(
            deviceName: 'Test PC',
            fingerprint: 'aaaa1111222233334444555566667777aaaa1111222233334444555566667777',
          ),
        );
        state.configureStartupStateForTesting(
          initialized: true,
          startWithWindows: true,
          startupConsentAsked: true,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: HomeScreen(state: state),
          ),
        );
        await tester.pumpAndSettle();

        // Send folder via IPC while on Free tier -> opens ProUpgradeSheet
        final msg = const StandardMethodCodec().encodeMethodCall(
          MethodCall('onExternalCommandLineArgs', {
            'args': [folder.path],
          }),
        );
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage('com.beside.app/window', msg, (_) {});
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();

        expect(
          find.text(
            'Recursive folder transfers require Closr Pro. Closr Free supports single files up to 1 MB.',
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'Quick-Send shows clear error dialog when no paired device is online (even if unpaired device is online)',
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
      (tester) async {
        final file = File('${tempDir.path}${Platform.pathSeparator}note.txt');
        file.writeAsStringSync('Small file');

        final state = BesideState();
        state.setDeviceInfoForTesting(
          const AppDeviceInfo(
            deviceName: 'Test PC',
            fingerprint: 'aaaa1111222233334444555566667777aaaa1111222233334444555566667777',
          ),
        );
        state.setTrustedPeersForTesting([
          TrustedPeer(
            fingerprint: 'bbbb1111222233334444555566667777bbbb1111222233334444555566667777',
            deviceName: 'Galaxy S24',
            pairedAt: BigInt.from(1700000000),
          ),
        ]);
        // Only an UNPAIRED device is online
        state.injectManualPeer(
          const DiscoveredPeerCard(
            instanceName: 'Stranger-PC',
            deviceName: 'Stranger PC',
            fingerprint: 'cccc1111222233334444555566667777cccc1111222233334444555566667777',
            addresses: ['192.168.1.55'],
            port: 51234,
            pairingOpen: false,
            isTrusted: false,
          ),
        );
        state.configureStartupStateForTesting(
          initialized: true,
          startWithWindows: true,
          startupConsentAsked: true,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: HomeScreen(state: state),
          ),
        );
        await tester.pumpAndSettle();

        final msg = const StandardMethodCodec().encodeMethodCall(
          MethodCall('onExternalCommandLineArgs', {
            'args': [file.path],
          }),
        );
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage('com.beside.app/window', msg, (_) {});
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('quick_send_no_device_dialog')), findsOneWidget);
        expect(find.text('No Paired Device Online'), findsOneWidget);
        expect(find.textContaining('Galaxy S24'), findsOneWidget);
      },
    );

    testWidgets(
      'Quick-Send skips device picker and starts sending immediately when exactly 1 paired device is online',
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
      (tester) async {
        final file = File('${tempDir.path}${Platform.pathSeparator}quick_doc.txt');
        file.writeAsStringSync('Hello quick send');

        final state = BesideState();
        state.setDeviceInfoForTesting(
          const AppDeviceInfo(
            deviceName: 'Test PC',
            fingerprint: 'aaaa1111222233334444555566667777aaaa1111222233334444555566667777',
          ),
        );
        const trustedFp =
            'bbbb1111222233334444555566667777bbbb1111222233334444555566667777';
        state.setTrustedPeersForTesting([
          TrustedPeer(
            fingerprint: trustedFp,
            deviceName: 'Pixel 9 Pro',
            pairedAt: BigInt.from(1700000000),
          ),
        ]);
        state.injectManualPeer(
          const DiscoveredPeerCard(
            instanceName: 'Pixel-9-Pro',
            deviceName: 'Pixel 9 Pro',
            fingerprint: trustedFp,
            addresses: ['192.168.1.20'],
            port: 51234,
            pairingOpen: false,
            isTrusted: true,
          ),
        );
        state.configureStartupStateForTesting(
          initialized: true,
          startWithWindows: true,
          startupConsentAsked: true,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: HomeScreen(state: state),
          ),
        );
        await tester.pumpAndSettle();

        final msg = const StandardMethodCodec().encodeMethodCall(
          MethodCall('onExternalCommandLineArgs', {
            'args': [file.path],
          }),
        );
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage('com.beside.app/window', msg, (_) {});
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        // Picker was skipped; SendSheet opened directly and started active send job
        expect(find.byKey(const Key('quick_send_device_picker')), findsNothing);
        expect(find.text('Send to Pixel 9 Pro'), findsOneWidget);
        expect(state.activeJob, isNotNull);
        expect(state.activeJob!.direction, equals(TransferDirection.sending));
        expect(state.activeJob!.peerName, equals('Pixel 9 Pro'));
        expect(state.activeJob!.totalFiles, equals(1));
      },
    );

    testWidgets(
      'Quick-Send coalesces multi-file IPC launches and opens compact device picker when 2+ paired devices are online',
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
      (tester) async {
        final file1 = File('${tempDir.path}${Platform.pathSeparator}part1.txt');
        final file2 = File('${tempDir.path}${Platform.pathSeparator}part2.txt');
        file1.writeAsStringSync('Part 1');
        file2.writeAsStringSync('Part 2');

        final state = BesideState();
        state.setDeviceInfoForTesting(
          const AppDeviceInfo(
            deviceName: 'Test PC',
            fingerprint: 'aaaa1111222233334444555566667777aaaa1111222233334444555566667777',
          ),
        );
        state.setLicenseInfoForTesting(
          const AppLicenseInfo(
            isPro: true,
            licenseId: 'PRO-TEST-1',
          ),
        );
        const fp1 =
            '1111111122223333444455556666777711111111222233334444555566667777';
        const fp2 =
            '2222222233334444555566667777888822222222333344445555666677778888';
        state.setTrustedPeersForTesting([
          TrustedPeer(
            fingerprint: fp1,
            deviceName: 'Work Phone',
            pairedAt: BigInt.from(1700000000),
          ),
          TrustedPeer(
            fingerprint: fp2,
            deviceName: 'Android Tablet',
            pairedAt: BigInt.from(1700000000),
          ),
        ]);
        state.injectManualPeer(
          const DiscoveredPeerCard(
            instanceName: 'Work-Phone',
            deviceName: 'Work Phone',
            fingerprint: fp1,
            addresses: ['192.168.1.21'],
            port: 51234,
            pairingOpen: false,
            isTrusted: true,
          ),
        );
        state.injectManualPeer(
          const DiscoveredPeerCard(
            instanceName: 'Android-Tablet',
            deviceName: 'Android Tablet',
            fingerprint: fp2,
            addresses: ['192.168.1.22'],
            port: 51235,
            pairingOpen: false,
            isTrusted: true,
          ),
        );
        // Also inject an unpaired online peer — must NOT appear in quick-send picker
        state.injectManualPeer(
          const DiscoveredPeerCard(
            instanceName: 'Unpaired-Laptop',
            deviceName: 'Unpaired Laptop',
            fingerprint: '9999999933334444555566667777888899999999333344445555666677778888',
            addresses: ['192.168.1.99'],
            port: 51236,
            pairingOpen: false,
            isTrusted: false,
          ),
        );
        state.configureStartupStateForTesting(
          initialized: true,
          startWithWindows: true,
          startupConsentAsked: true,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: HomeScreen(state: state),
          ),
        );
        await tester.pumpAndSettle();

        // Simulate Windows Explorer spawning two rapid secondary instances
        final msg1 = const StandardMethodCodec().encodeMethodCall(
          MethodCall('onExternalCommandLineArgs', {
            'args': [file1.path],
          }),
        );
        final msg2 = const StandardMethodCodec().encodeMethodCall(
          MethodCall('onExternalCommandLineArgs', {
            'args': [file2.path],
          }),
        );
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage('com.beside.app/window', msg1, (_) {});
        await tester.pump(const Duration(milliseconds: 50));
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage('com.beside.app/window', msg2, (_) {});
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();

        // Compact device picker is shown with 2 paired devices (and NOT Unpaired Laptop)
        final picker = find.byKey(const Key('quick_send_device_picker'));
        expect(picker, findsOneWidget);
        expect(find.text('Send with Closr'), findsOneWidget);
        expect(find.textContaining('2 files'), findsOneWidget);
        expect(
          find.descendant(of: picker, matching: find.text('Work Phone')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: picker, matching: find.text('Android Tablet')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: picker, matching: find.text('Unpaired Laptop')),
          findsNothing,
        );

        // Tap 'Android Tablet' in the compact picker -> starts sending the 2 coalesced files
        await tester.tap(
          find.descendant(of: picker, matching: find.text('Android Tablet')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        expect(state.activeJob, isNotNull);
        expect(state.activeJob!.direction, equals(TransferDirection.sending));
        expect(state.activeJob!.peerName, equals('Android Tablet'));
        expect(state.activeJob!.totalFiles, equals(2));
      },
    );
  });
}
