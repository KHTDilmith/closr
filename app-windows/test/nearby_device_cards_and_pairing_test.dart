import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app_windows/screens/home_screen.dart';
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

  group('Nearby Device Cards & Pairing UX Tests', () {
    testWidgets('Renders unpaired peer card with Pair button as primary action (Desktop)', (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final state = BesideState();
      state.setDeviceInfoForTesting(
        const AppDeviceInfo(deviceName: 'Host Device', fingerprint: '1234567890abcdef'),
      );
      const unpairedPeer = DiscoveredPeerCard(
        instanceName: 'peer-desktop-3',
        deviceName: 'Office Desktop PC',
        fingerprint: '99998888777766665555444433332222',
        addresses: ['192.168.1.100'],
        port: 61734,
        pairingOpen: false,
        isTrusted: false,
      );

      state.injectManualPeer(unpairedPeer);

      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(state: state),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // Desktop Peer Card:
      // 1. Prominent name is rendered
      expect(find.text('Office Desktop PC'), findsWidgets);

      // 2. Secondary description (Readable type, platform, and IP)
      expect(find.text('Desktop · Windows · 192.168.1.100'), findsOneWidget);

      // 3. Primary Pair button
      final pairBtnFinder = find.byKey(const Key('peer_card_pair_button_peer-desktop-3'));
      expect(pairBtnFinder, findsOneWidget);
      expect(find.descendant(of: pairBtnFinder, matching: find.text('Pair')), findsOneWidget);

      // Secondary action 'Send Files' also available on the card
      final desktopCardFinder = find.ancestor(
        of: pairBtnFinder,
        matching: find.byType(Container),
      );
      expect(find.descendant(of: desktopCardFinder, matching: find.text('Send Files')), findsOneWidget);
    });

    testWidgets('Renders paired peer card with Send Files as primary action (Desktop)', (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final state = BesideState();
      state.setDeviceInfoForTesting(
        const AppDeviceInfo(deviceName: 'Host Device', fingerprint: '1234567890abcdef'),
      );
      const pairedPeer = DiscoveredPeerCard(
        instanceName: 'peer-tablet-4',
        deviceName: 'iPad Air Tablet (iOS)',
        fingerprint: 'ffffeeddccbbaa998877665544332211',
        addresses: ['192.168.1.115'],
        port: 61734,
        pairingOpen: false,
        isTrusted: true,
      );

      state.injectManualPeer(pairedPeer);

      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(state: state),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // 1. Prominent name is rendered
      expect(find.text('iPad Air Tablet (iOS)'), findsWidgets);

      // 2. Verified checkmark
      expect(find.byIcon(Icons.verified_rounded), findsWidgets);

      // 3. Secondary description
      expect(find.text('Tablet · iOS · 192.168.1.115'), findsOneWidget);

      // 4. Primary Send Files button
      final sendBtnFinder = find.byKey(const Key('peer_card_send_button_peer-tablet-4'));
      expect(sendBtnFinder, findsOneWidget);
      expect(find.descendant(of: sendBtnFinder, matching: find.text('Send Files')), findsOneWidget);
    });

    testWidgets('Tapping Pair button opens PairingSheet for unpaired peer', (tester) async {
      tester.view.physicalSize = const Size(412, 892);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final state = BesideState();
      state.setDeviceInfoForTesting(
        const AppDeviceInfo(deviceName: 'Host Device', fingerprint: '1234567890abcdef'),
      );
      const unpairedPeer = DiscoveredPeerCard(
        instanceName: 'peer-pair-test',
        deviceName: 'Pixel 8a (Android)',
        fingerprint: '33334444555566667777888899990000',
        addresses: ['192.168.1.150'],
        port: 61734,
        pairingOpen: false,
        isTrusted: false,
      );

      state.injectManualPeer(unpairedPeer);

      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(state: state),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      final pairBtnFinder = find.byKey(const Key('peer_card_pair_button_peer-pair-test'));
      expect(pairBtnFinder, findsOneWidget);

      await tester.tap(pairBtnFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // PairingSheet shows up with device name
      expect(find.textContaining('Pixel 8a'), findsWidgets);
    });
  });
}
