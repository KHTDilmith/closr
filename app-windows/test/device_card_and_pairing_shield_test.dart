import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app_windows/screens/home_screen.dart';
import 'package:app_windows/screens/chat_screen.dart';
import 'package:app_windows/src/rust/api/app_api.dart';
import 'package:app_windows/state/beside_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('com.beside.app/platform'),
      (call) async {
        if (call.method == 'getDeviceIdentity') {
          return {
            'deviceName': 'My Host Machine',
            'deviceType': 'desktop',
          };
        }
        if (call.method == 'getInitialCommandLineArgs') {
          return <String>[];
        }
        return null;
      },
    );
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('com.beside.app/platform'),
      null,
    );
  });

  group('Device Card Actions & Pairing Shield Tests (Windows)', () {
    test('BesideState openPairing and closePairing manage isPairingOpen state correctly', () async {
      final state = BesideState();
      expect(state.isPairingOpen, isFalse);

      await state.openPairing(durationSecs: 60);
      expect(state.isPairingOpen, isTrue);

      await state.closePairing();
      expect(state.isPairingOpen, isFalse);

      // Reopening creates fresh window
      await state.openPairing(durationSecs: 60);
      expect(state.isPairingOpen, isTrue);

      state.dispose();
    });

    testWidgets('Shield button opens pairing window and tapping again closes it immediately', (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final state = BesideState();
      state.configureStartupStateForTesting(
        initialized: true,
        startWithWindows: false,
        startupConsentAsked: true,
      );
      state.setDeviceInfoForTesting(
        const AppDeviceInfo(deviceName: 'Host Device', fingerprint: '1234567890abcdef'),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(state: state),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      final shieldFinder = find.byKey(const Key('home_pairing_shield_button'));
      expect(shieldFinder, findsOneWidget);

      // 1. Tap to open pairing window
      await tester.tap(shieldFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(state.isPairingOpen, isTrue);
      expect(find.descendant(of: shieldFinder, matching: find.byIcon(Icons.shield_rounded)), findsOneWidget);

      // 2. Tap again while active: closes pairing immediately instead of blocking user
      await tester.tap(shieldFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(state.isPairingOpen, isFalse);
      expect(find.descendant(of: shieldFinder, matching: find.byIcon(Icons.shield_outlined)), findsOneWidget);

      // 3. Tap once more: reopens fresh pairing window for another device!
      await tester.tap(shieldFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(state.isPairingOpen, isTrue);
      expect(find.descendant(of: shieldFinder, matching: find.byIcon(Icons.shield_rounded)), findsOneWidget);

      // Tap shield again to cancel timer before test ends
      await tester.tap(shieldFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(state.isPairingOpen, isFalse);

      state.dispose();
    });

    testWidgets('Pairing completion automatically resets shield and pairing window', (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final state = BesideState();
      state.configureStartupStateForTesting(
        initialized: true,
        startWithWindows: false,
        startupConsentAsked: true,
      );
      state.setDeviceInfoForTesting(
        const AppDeviceInfo(deviceName: 'Host Device', fingerprint: '1234567890abcdef'),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(state: state),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      final shieldFinder = find.byKey(const Key('home_pairing_shield_button'));
      await tester.tap(shieldFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(state.isPairingOpen, isTrue);
      expect(find.descendant(of: shieldFinder, matching: find.byIcon(Icons.shield_rounded)), findsOneWidget);

      // Simulate pairing completion
      await state.closePairing();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(state.isPairingOpen, isFalse);
      expect(find.descendant(of: shieldFinder, matching: find.byIcon(Icons.shield_outlined)), findsOneWidget);

      state.dispose();
    });

    testWidgets('Device Details dialog shows redesigned buttons and copy fingerprint action', (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final state = BesideState();
      state.configureStartupStateForTesting(
        initialized: true,
        startWithWindows: false,
        startupConsentAsked: true,
      );
      state.setDeviceInfoForTesting(
        const AppDeviceInfo(deviceName: 'Host Device', fingerprint: '1234567890abcdef'),
      );
      const fp = '1111222233334444555566667777888899990000aaaabbbbccccddddeeeeffff';
      const peer = DiscoveredPeerCard(
        instanceName: 'Test Phone',
        deviceName: 'Test Phone',
        fingerprint: fp,
        addresses: ['192.168.1.100'],
        port: 61734,
        pairingOpen: false,
        isTrusted: true,
        deviceType: 'phone',
        endpoints: ['192.168.1.100:61734'],
      );

      state.injectManualPeer(peer);

      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(state: state),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // Tap info button on device card
      final infoBtn = find.byKey(const Key('peer_card_details_button_Test Phone'));
      expect(infoBtn, findsOneWidget);
      await tester.tap(infoBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // Verify redesigned buttons exist in dialog
      expect(find.byKey(const Key('device_details_close_button')), findsOneWidget);
      expect(find.byKey(const Key('device_details_unpair_button')), findsOneWidget);
      expect(find.byKey(const Key('device_details_chat_button')), findsOneWidget);
      expect(find.byTooltip('Copy Fingerprint'), findsOneWidget);

      // Tap close
      await tester.tap(find.byKey(const Key('device_details_close_button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('device_details_close_button')), findsNothing);

      state.dispose();
    });

    testWidgets('Chevron ">" button on trusted peer navigates directly to ChatScreen', (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final state = BesideState();
      state.configureStartupStateForTesting(
        initialized: true,
        startWithWindows: false,
        startupConsentAsked: true,
      );
      state.setDeviceInfoForTesting(
        const AppDeviceInfo(deviceName: 'Host Device', fingerprint: '1234567890abcdef'),
      );
      const fp = '2222333344445555666677778888999900001111aaaabbbbccccddddeeeeffff';
      const peer = DiscoveredPeerCard(
        instanceName: 'Office Tablet',
        deviceName: 'Office Tablet',
        fingerprint: fp,
        addresses: ['192.168.1.105'],
        port: 61734,
        pairingOpen: false,
        isTrusted: true,
        deviceType: 'tablet',
        endpoints: ['192.168.1.105:61734'],
      );
      state.injectManualPeer(peer);

      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(state: state),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      final chevronBtn = find.byKey(const Key('peer_card_chevron_Office Tablet'));
      expect(chevronBtn, findsOneWidget);

      await tester.tap(chevronBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // ChatScreen should now be opened
      expect(find.byType(ChatScreen), findsOneWidget);

      state.dispose();
    });

    testWidgets('Device options modal on trusted peer shows Re-Pair Device action with explanation', (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final state = BesideState();
      state.configureStartupStateForTesting(
        initialized: true,
        startWithWindows: false,
        startupConsentAsked: true,
      );
      state.setDeviceInfoForTesting(
        const AppDeviceInfo(deviceName: 'Host Device', fingerprint: '1234567890abcdef'),
      );
      const fp = '3333444455556666777788889999000011112222aaaabbbbccccddddeeeeffff';
      const peer = DiscoveredPeerCard(
        instanceName: 'Office Laptop',
        deviceName: 'Office Laptop',
        fingerprint: fp,
        addresses: ['192.168.1.106'],
        port: 61734,
        pairingOpen: false,
        isTrusted: true,
        deviceType: 'laptop',
        endpoints: ['192.168.1.106:61734'],
      );
      state.injectManualPeer(peer);

      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(state: state),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      final moreOptionsBtn = find.byTooltip('Device Options');
      expect(moreOptionsBtn, findsOneWidget);
      await tester.tap(moreOptionsBtn);
      await tester.pumpAndSettle();

      expect(find.text('Re-Pair Device'), findsOneWidget);
      expect(find.textContaining('Preserves current trust until confirmed'), findsOneWidget);

      state.dispose();
    });

    testWidgets('Active transfer dock shows Trust Rejected and actionable Re-Pair button on peer rejection', (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final state = BesideState();
      state.configureStartupStateForTesting(
        initialized: true,
        startWithWindows: false,
        startupConsentAsked: true,
      );
      state.setDeviceInfoForTesting(
        const AppDeviceInfo(deviceName: 'Host Device', fingerprint: '1234567890abcdef'),
      );
      const fp = '3333444455556666777788889999000011112222aaaabbbbccccddddeeeeffff';
      const peer = DiscoveredPeerCard(
        instanceName: 'Office Laptop',
        deviceName: 'Office Laptop',
        fingerprint: fp,
        addresses: ['192.168.1.106'],
        port: 61734,
        pairingOpen: false,
        isTrusted: true,
        deviceType: 'laptop',
        endpoints: ['192.168.1.106:61734'],
      );
      state.injectManualPeer(peer);

      final job = ActiveTransferJob(
        id: 'job-1',
        direction: TransferDirection.sending,
        peerName: 'Office Laptop',
        peerFingerprint: fp,
        title: 'sample.txt',
        status: TransferJobStatus.failed,
        error: 'PEER_TRUST_REJECTED: Remote device rejected your certificate. It may have removed this device from its trusted list.',
      );
      state.setActiveJobForTesting(job);

      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(state: state),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('Trust Rejected'), findsOneWidget);
      expect(find.textContaining('Office Laptop may have removed you. Re-pairing required.'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Re-Pair'), findsOneWidget);

      state.dispose();
    });
  });
}
