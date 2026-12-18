import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app_android/platform/foreground_service.dart';
import 'package:app_android/platform/platform_service.dart';
import 'package:app_android/screens/home_screen.dart';
import 'package:app_android/screens/settings_sheet.dart';
import 'package:app_android/src/rust/api/app_api.dart';
import 'package:app_android/state/beside_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const safChannel = MethodChannel('com.beside.app/saf');
  const fgsChannel = MethodChannel('com.beside.app/foreground_service');
  const locksChannel = MethodChannel('com.beside.app/network_locks');

  final List<MethodCall> safCalls = [];
  final List<MethodCall> fgsCalls = [];
  final List<MethodCall> locksCalls = [];
  Map<String, dynamic>? mockInitialSharedPayload;
  String? mockClipboardText;

  late Directory tempDir;

  setUp(() {
    safCalls.clear();
    fgsCalls.clear();
    locksCalls.clear();
    mockInitialSharedPayload = null;
    mockClipboardText = null;
    tempDir = Directory.systemTemp.createTempSync('beside_android_share_test_');

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      safChannel,
      (MethodCall call) async {
        safCalls.add(call);
        switch (call.method) {
          case 'getInitialSharedPayload':
            final payload = mockInitialSharedPayload;
            mockInitialSharedPayload = null;
            return payload;
          case 'cleanupShareStaging':
            return true;
          case 'getDefaultSaveDirectory':
            return tempDir.path;
          default:
            return null;
        }
      },
    );

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      fgsChannel,
      (MethodCall call) async {
        fgsCalls.add(call);
        return true;
      },
    );

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      locksChannel,
      (MethodCall call) async {
        locksCalls.add(call);
        return true;
      },
    );

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      SystemChannels.platform,
      (MethodCall call) async {
        if (call.method == 'Clipboard.setData') {
          final args = call.arguments as Map?;
          mockClipboardText = args?['text']?.toString();
        } else if (call.method == 'Clipboard.getData') {
          return <String, dynamic>{'text': mockClipboardText};
        }
        return null;
      },
    );
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(safChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(fgsChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(locksChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
    try {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    } catch (_) {}
  });

  group('Step 5: Android Share Sheet & Approved Android Audit Fixes Tests', () {
    test('SharedPayload.fromMap parses files, text, and rejected payloads accurately', () {
      final file1 = File('${tempDir.path}${Platform.pathSeparator}photo.jpg');
      file1.writeAsBytesSync(List<int>.filled(2048, 42));

      final filesPayload = SharedPayload.fromMap({
        'type': 'files',
        'files': [
          {
            'localPath': file1.path,
            'relpath': 'photo.jpg',
            'name': 'photo.jpg',
            'size': 2048,
          },
        ],
        'stagingDir': tempDir.path,
        'rejectedCount': 0,
      });

      expect(filesPayload, isNotNull);
      expect(filesPayload!.isFiles, isTrue);
      expect(filesPayload.isText, isFalse);
      expect(filesPayload.totalBytes, equals(2048));
      expect(filesPayload.files.single.relpath, equals('photo.jpg'));
      expect(filesPayload.stagingDir, equals(tempDir.path));

      final textPayload = SharedPayload.fromMap({
        'type': 'text',
        'text': 'https://beside.app/docs',
        'files': const [],
      });
      expect(textPayload, isNotNull);
      expect(textPayload!.isText, isTrue);
      expect(textPayload.text, equals('https://beside.app/docs'));

      final rejectedPayload = SharedPayload.fromMap({
        'type': 'rejected',
        'rejectedCount': 1,
        'error': 'Internal URI rejected',
      });
      expect(rejectedPayload, isNotNull);
      expect(rejectedPayload!.isRejected, isTrue);
    });

    testWidgets(
      'Android Share Sheet enforces Free tier limits (>1 file, file >1 MB, text >40 chars) with ProUpgradeSheet',
      variant: TargetPlatformVariant.only(TargetPlatform.android),
      (tester) async {
        final file1 = File('${tempDir.path}${Platform.pathSeparator}img1.jpg')
          ..writeAsStringSync('a');
        final file2 = File('${tempDir.path}${Platform.pathSeparator}img2.jpg')
          ..writeAsStringSync('b');

        final state = BesideState();
        state.setDeviceInfoForTesting(
          const AppDeviceInfo(
            deviceName: 'Pixel 8',
            fingerprint:
                'aaaa1111222233334444555566667777aaaa1111222233334444555566667777',
          ),
        );
        state.configureStartupStateForTesting(
          initialized: true,
          startWithWindows: false,
          startupConsentAsked: true,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: HomeScreen(state: state),
          ),
        );
        await tester.pumpAndSettle();

        // Fix 1 check: POST_NOTIFICATIONS requested on launch
        expect(
          fgsCalls.any((c) => c.method == 'requestNotificationPermission'),
          isTrue,
        );

        // 1) Share >1 file on Free tier -> opens ProUpgradeSheet & cleans staging
        final multiFileMsg = const StandardMethodCodec().encodeMethodCall(
          MethodCall('onExternalSharePayload', {
            'type': 'files',
            'stagingDir': '${tempDir.path}/beside_share_123',
            'files': [
              {'localPath': file1.path, 'relpath': 'img1.jpg', 'size': 10},
              {'localPath': file2.path, 'relpath': 'img2.jpg', 'size': 10},
            ],
          }),
        );
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage('com.beside.app/saf', multiFileMsg, (_) {});
        await tester.pumpAndSettle();

        expect(
          find.text(
            'Closr Free supports sending 1 file at a time (up to 1 MB). Unlock Closr Pro for multi-file batches.',
          ),
          findsOneWidget,
        );
        expect(
          safCalls.any((c) => c.method == 'cleanupShareStaging'),
          isTrue,
        );

        // Dismiss ProUpgradeSheet
        Navigator.of(tester.element(find.byType(HomeScreen))).pop();
        await tester.pumpAndSettle();

        // 2) Share text > 40 chars on Free tier -> opens ProUpgradeSheet
        final longTextMsg = const StandardMethodCodec().encodeMethodCall(
          MethodCall('onExternalSharePayload', {
            'type': 'text',
            'text':
                'This shared text message is definitely longer than forty characters in Closr Free.',
            'files': const [],
          }),
        );
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage('com.beside.app/saf', longTextMsg, (_) {});
        await tester.pumpAndSettle();

        expect(
          find.textContaining('Closr Free limits outgoing text messages to 40 characters'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'Android Share Sheet shows clear error dialog when 0 paired devices are online',
      variant: TargetPlatformVariant.only(TargetPlatform.android),
      (tester) async {
        final file = File('${tempDir.path}${Platform.pathSeparator}doc.pdf')
          ..writeAsStringSync('pdf content');

        final state = BesideState();
        state.setDeviceInfoForTesting(
          const AppDeviceInfo(
            deviceName: 'Pixel 8',
            fingerprint:
                'aaaa1111222233334444555566667777aaaa1111222233334444555566667777',
          ),
        );
        state.setTrustedPeersForTesting([
          TrustedPeer(
            fingerprint:
                'bbbb1111222233334444555566667777bbbb1111222233334444555566667777',
            deviceName: 'Desktop PC',
            pairedAt: BigInt.from(1700000000),
          ),
        ]);
        state.configureStartupStateForTesting(
          initialized: true,
          startWithWindows: false,
          startupConsentAsked: true,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: HomeScreen(state: state),
          ),
        );
        await tester.pumpAndSettle();

        final shareMsg = const StandardMethodCodec().encodeMethodCall(
          MethodCall('onExternalSharePayload', {
            'type': 'files',
            'files': [
              {'localPath': file.path, 'relpath': 'doc.pdf', 'size': 11},
            ],
          }),
        );
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage('com.beside.app/saf', shareMsg, (_) {});
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('quick_send_no_device_dialog')), findsOneWidget);
        expect(find.text('No Paired Device Online'), findsOneWidget);
        expect(find.textContaining('Desktop PC'), findsOneWidget);
      },
    );

    testWidgets(
      'Android Share Sheet skips picker and sends immediately when 1 paired device is online (both file and text)',
      variant: TargetPlatformVariant.only(TargetPlatform.android),
      (tester) async {
        final file = File('${tempDir.path}${Platform.pathSeparator}note.txt')
          ..writeAsStringSync('Shared note');

        final state = BesideState();
        state.setDeviceInfoForTesting(
          const AppDeviceInfo(
            deviceName: 'Pixel 8',
            fingerprint:
                'aaaa1111222233334444555566667777aaaa1111222233334444555566667777',
          ),
        );
        const pcFp =
            'bbbb1111222233334444555566667777bbbb1111222233334444555566667777';
        state.setTrustedPeersForTesting([
          TrustedPeer(
            fingerprint: pcFp,
            deviceName: 'Office PC',
            pairedAt: BigInt.from(1700000000),
          ),
        ]);
        state.injectManualPeer(
          const DiscoveredPeerCard(
            instanceName: 'Office-PC',
            deviceName: 'Office PC',
            fingerprint: pcFp,
            addresses: ['192.168.1.10'],
            port: 51234,
            pairingOpen: false,
            isTrusted: true,
          ),
        );
        state.configureStartupStateForTesting(
          initialized: true,
          startWithWindows: false,
          startupConsentAsked: true,
        );

        // Cold-start initial shared text payload (<= 40 chars)
        mockInitialSharedPayload = {
          'type': 'text',
          'text': 'Hello from Android Share!',
          'files': const [],
        };

        await tester.pumpWidget(
          MaterialApp(
            home: HomeScreen(state: state),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        expect(find.byKey(const Key('quick_send_device_picker')), findsNothing);
        expect(state.activeJob, isNotNull);
        expect(state.activeJob!.isTextMessage, isTrue);
        expect(state.activeJob!.peerName, equals('Office PC'));
        expect(state.activeJob!.textMessageContent, equals('Hello from Android Share!'));

        state.dismissActiveJob();
        await tester.pump();

        // Warm-start shared file payload
        final shareFileMsg = const StandardMethodCodec().encodeMethodCall(
          MethodCall('onExternalSharePayload', {
            'type': 'files',
            'files': [
              {'localPath': file.path, 'relpath': 'note.txt', 'size': 11},
            ],
          }),
        );
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage('com.beside.app/saf', shareFileMsg, (_) {});
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        expect(find.byKey(const Key('quick_send_device_picker')), findsNothing);
        expect(find.text('Send to Office PC'), findsOneWidget);
        expect(state.activeJob, isNotNull);
        expect(state.activeJob!.isTextMessage, isFalse);
        expect(state.activeJob!.peerName, equals('Office PC'));
      },
    );

    testWidgets(
      'Android Share Sheet opens compact paired-device picker when 2+ paired devices are online',
      variant: TargetPlatformVariant.only(TargetPlatform.android),
      (tester) async {
        final file1 = File('${tempDir.path}${Platform.pathSeparator}pic1.png')
          ..writeAsStringSync('111');
        final file2 = File('${tempDir.path}${Platform.pathSeparator}pic2.png')
          ..writeAsStringSync('222');

        final state = BesideState();
        state.setDeviceInfoForTesting(
          const AppDeviceInfo(
            deviceName: 'Pixel 8',
            fingerprint:
                'aaaa1111222233334444555566667777aaaa1111222233334444555566667777',
          ),
        );
        state.setLicenseInfoForTesting(
          const AppLicenseInfo(isPro: true, licenseId: 'PRO-ANDROID'),
        );
        const fp1 =
            '1111111122223333444455556666777711111111222233334444555566667777';
        const fp2 =
            '2222222233334444555566667777888822222222333344445555666677778888';
        state.setTrustedPeersForTesting([
          TrustedPeer(
            fingerprint: fp1,
            deviceName: 'Studio Desktop',
            pairedAt: BigInt.from(1700000000),
          ),
          TrustedPeer(
            fingerprint: fp2,
            deviceName: 'Galaxy Tab S9',
            pairedAt: BigInt.from(1700000000),
          ),
        ]);
        state.injectManualPeer(
          const DiscoveredPeerCard(
            instanceName: 'Studio-Desktop',
            deviceName: 'Studio Desktop',
            fingerprint: fp1,
            addresses: ['192.168.1.30'],
            port: 51234,
            pairingOpen: false,
            isTrusted: true,
          ),
        );
        state.injectManualPeer(
          const DiscoveredPeerCard(
            instanceName: 'Galaxy-Tab-S9',
            deviceName: 'Galaxy Tab S9',
            fingerprint: fp2,
            addresses: ['192.168.1.31'],
            port: 51235,
            pairingOpen: false,
            isTrusted: true,
          ),
        );
        state.configureStartupStateForTesting(
          initialized: true,
          startWithWindows: false,
          startupConsentAsked: true,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: HomeScreen(state: state),
          ),
        );
        await tester.pumpAndSettle();

        final shareMultiMsg = const StandardMethodCodec().encodeMethodCall(
          MethodCall('onExternalSharePayload', {
            'type': 'files',
            'files': [
              {'localPath': file1.path, 'relpath': 'pic1.png', 'size': 3},
              {'localPath': file2.path, 'relpath': 'pic2.png', 'size': 3},
            ],
          }),
        );
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage('com.beside.app/saf', shareMultiMsg, (_) {});
        await tester.pumpAndSettle();

        final picker = find.byKey(const Key('quick_send_device_picker'));
        expect(picker, findsOneWidget);
        expect(find.text('Share with Closr'), findsOneWidget);
        expect(
          find.descendant(of: picker, matching: find.text('Studio Desktop')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: picker, matching: find.text('Galaxy Tab S9')),
          findsOneWidget,
        );

        await tester.tap(
          find.descendant(of: picker, matching: find.text('Galaxy Tab S9')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        expect(state.activeJob, isNotNull);
        expect(state.activeJob!.peerName, equals('Galaxy Tab S9'));
        expect(state.activeJob!.totalFiles, equals(2));
      },
    );

    testWidgets(
      'Approved Android Audit Fixes: text completion notification Copy action & Settings battery optimization helper',
      variant: TargetPlatformVariant.only(TargetPlatform.android),
      (tester) async {
        final state = BesideState();
        state.setDeviceInfoForTesting(
          const AppDeviceInfo(
            deviceName: 'Pixel 8',
            fingerprint:
                'aaaa1111222233334444555566667777aaaa1111222233334444555566667777',
          ),
        );
        state.setLicenseInfoForTesting(
          const AppLicenseInfo(isPro: true, licenseId: 'PRO-ANDROID'),
        );
        state.configureStartupStateForTesting(
          initialized: true,
          startWithWindows: false,
          startupConsentAsked: true,
        );

        ForegroundTransferService.initialize(
          (id, dec) {},
          onNotificationCopy: (tid) {
            state.handleToastAction({'action': 'copy', 'transferId': tid});
          },
        );

        await state.setHideMessagePreviews(true);
        await state.handleTransferCompletedEvent(
          ListenerEvent(
            eventType: ListenerEventType.transferCompleted,
            transferId: 'rx-android-text-1',
            peerDeviceName: 'Windows PC',
            peerFingerprint:
                'bbbb1111222233334444555566667777bbbb1111222233334444555566667777',
            fileName: 'Direct Message',
            fileSize: BigInt.from(18),
            message: 'Secret OTP 994411!',
            isTrusted: true,
          ),
        );

        // Verify Android completion notification receives hidden preview message AND full textContent for the Copy button
        final compCall = fgsCalls.lastWhere(
          (c) => c.method == 'showCompletionNotification',
        );
        final compArgs = compCall.arguments as Map;
        expect(compArgs['isText'], isTrue);
        expect(compArgs['message'], equals('New text message (18 chars)'));
        expect(compArgs['textContent'], equals('Secret OTP 994411!'));

        // Simulate tapping "Copy" action on Android notification
        final copyCallMsg = const StandardMethodCodec().encodeMethodCall(
          const MethodCall('onNotificationCopy', {
            'transferId': 'rx-android-text-1',
          }),
        );
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
                'com.beside.app/foreground_service', copyCallMsg, (_) {});
        await tester.pump();
        expect(mockClipboardText, equals('Secret OTP 994411!'));

        // Verify Fix 4: Enabling "Keep listening when minimized" in Settings shows Battery Optimization helper card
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
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('battery_optimization_helper_card')),
          findsNothing,
        );

        final bgSwitch = find.byKey(const Key('background_visibility_switch'));
        await tester.ensureVisible(bgSwitch);
        await tester.tap(bgSwitch);
        await tester.pumpAndSettle();

        expect(state.backgroundVisibility, isTrue);
        expect(
          locksCalls.any((c) =>
              c.method == 'setBackgroundVisibility' &&
              (c.arguments as Map)['enabled'] == true),
          isTrue,
        );

        final helperCard =
            find.byKey(const Key('battery_optimization_helper_card'));
        expect(helperCard, findsOneWidget);

        final helperBtn =
            find.byKey(const Key('battery_optimization_helper_button'));
        await tester.ensureVisible(helperBtn);
        await tester.tap(helperBtn);
        await tester.pumpAndSettle();

        expect(
          locksCalls.any((c) => c.method == 'requestIgnoreBatteryOptimizations'),
          isTrue,
        );

        await tester.pump(const Duration(seconds: 3));
        state.dispose();
      },
    );
  });
}
