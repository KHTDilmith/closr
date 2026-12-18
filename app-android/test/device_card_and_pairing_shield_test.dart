import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app_android/screens/home_screen.dart';
import 'package:app_android/screens/chat_screen.dart';
import 'package:app_android/src/rust/api/app_api.dart';
import 'package:app_android/state/beside_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('com.beside.app/platform'),
      (call) async {
        if (call.method == 'getDeviceIdentity') {
          return {
            'deviceName': 'My Android Device',
            'deviceType': 'phone',
          };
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

  group('Device Card Actions & Pairing Shield Tests (Android)', () {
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
      tester.view.physicalSize = const Size(400, 800);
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

      // Cancel before test ends
      await tester.tap(shieldFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(state.isPairingOpen, isFalse);

      state.dispose();
    });

    testWidgets('Pairing completion automatically resets shield and pairing window', (tester) async {
      tester.view.physicalSize = const Size(400, 800);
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

    testWidgets('Tapping trusted device row opens ChatScreen', (tester) async {
      tester.view.physicalSize = const Size(400, 800);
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
        instanceName: 'Work Laptop',
        deviceName: 'Work Laptop',
        fingerprint: fp,
        addresses: ['192.168.1.120'],
        port: 61734,
        pairingOpen: false,
        isTrusted: true,
        deviceType: 'desktop',
        endpoints: ['192.168.1.120:61734'],
      );
      state.injectManualPeer(peer);

      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(state: state),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // Tap on the device card
      final deviceCard = find.text('Work Laptop');
      expect(deviceCard, findsWidgets);

      await tester.ensureVisible(deviceCard.first);
      await tester.pumpAndSettle();

      await tester.tap(deviceCard.first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // ChatScreen should be opened
      expect(find.byType(ChatScreen), findsOneWidget);

      state.dispose();
    });
  });
}
