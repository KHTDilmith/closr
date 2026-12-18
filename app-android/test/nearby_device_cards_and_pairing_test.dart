import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app_android/screens/home_screen.dart';
import 'package:app_android/src/rust/api/app_api.dart';
import 'package:app_android/state/beside_state.dart';
import 'package:app_android/theme/beside_theme.dart';
import 'package:app_android/theme/device_svgs.dart';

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
    testWidgets('Renders unpaired peer with prominent name, readable type & primary Pair button (Mobile)', (tester) async {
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
      const unpairedPhone = DiscoveredPeerCard(
        instanceName: 'peer-phone-1',
        deviceName: 'Redmi Note 15 (Android)',
        fingerprint: '11112222333344445555666677778888',
        addresses: ['192.168.43.15'],
        port: 61734,
        pairingOpen: false,
        isTrusted: false,
      );

      state.injectManualPeer(unpairedPhone);

      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(state: state),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // 1. Device name is prominently displayed
      expect(find.text('Redmi Note 15 (Android)'), findsOneWidget);

      // 2. Secondary line shows readable Device Type and Platform and IP
      // Expected: "Phone · Android · 192.168.43.15"
      expect(find.text('Phone · Android · 192.168.43.15'), findsOneWidget);

      // 3. Redundant card labels must NOT be present on the peer card
      expect(find.text('Nearby · Ready to pair'), findsNothing);
      expect(find.text('Ready to pair'), findsNothing);
      expect(find.text('NOT PAIRED'), findsNothing);

      // 4. Pair button is clear primary action (FilledButton with key peer_card_pair_button_peer-phone-1)
      final pairBtnFinder = find.byKey(const Key('peer_card_pair_button_peer-phone-1'));
      expect(pairBtnFinder, findsOneWidget);
      expect(find.descendant(of: pairBtnFinder, matching: find.text('Pair')), findsOneWidget);
      expect(find.descendant(of: pairBtnFinder, matching: find.byIcon(Icons.link_rounded)), findsOneWidget);

      // 5. Unpaired device card does not have verified badge
      final peerCardFinder = find.ancestor(
        of: find.text('Redmi Note 15 (Android)'),
        matching: find.byType(Container),
      );
      expect(find.descendant(of: peerCardFinder, matching: find.byIcon(Icons.verified_rounded)), findsNothing);
    });

    testWidgets('Renders paired peer with prominent name, verified badge & Send button (Mobile)', (tester) async {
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
      const pairedLaptop = DiscoveredPeerCard(
        instanceName: 'peer-laptop-2',
        deviceName: 'ThinkPad Windows 11',
        fingerprint: 'aaaabbbbccccddddeeeeffff00001111',
        addresses: ['192.168.43.20'],
        port: 61734,
        pairingOpen: false,
        isTrusted: true,
      );

      state.injectManualPeer(pairedLaptop);

      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(state: state),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // 1. Device name is prominently displayed
      expect(find.text('ThinkPad Windows 11'), findsOneWidget);

      // 2. Verified checkmark icon is present in the peer card
      final peerCardFinder = find.ancestor(
        of: find.text('ThinkPad Windows 11'),
        matching: find.byType(Container),
      );
      expect(find.descendant(of: peerCardFinder, matching: find.byIcon(Icons.verified_rounded)), findsWidgets);

      // 3. Secondary line shows readable Device Type, Platform, IP
      expect(find.text('Laptop · Windows · 192.168.43.20'), findsOneWidget);

      // 4. Redundant labels must NOT be present
      expect(find.text('Nearby · Ready to receive'), findsNothing);
      expect(find.text('PAIRED'), findsNothing);

      // 5. Send button is clear primary action
      final sendBtnFinder = find.byKey(const Key('peer_card_send_button_peer-laptop-2'));
      expect(sendBtnFinder, findsOneWidget);
      expect(find.descendant(of: sendBtnFinder, matching: find.text('Send')), findsOneWidget);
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

    testWidgets('Showcase UI Redesign renders Hero Radar card, BesideDeviceAvatar, and Quick Share dropzone', (tester) async {
      tester.view.physicalSize = const Size(412, 1100);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final state = BesideState();
      state.setDeviceInfoForTesting(
        const AppDeviceInfo(deviceName: 'My Android Phone', fingerprint: '1234567890abcdef'),
      );
      const peer = DiscoveredPeerCard(
        instanceName: 'peer-showcase-1',
        deviceName: 'ThinkPad X1 (Windows)',
        fingerprint: 'abcdef0123456789abcdef0123456789',
        addresses: ['192.168.1.42'],
        port: 61734,
        pairingOpen: false,
        isTrusted: true,
        deviceType: 'laptop',
      );
      state.injectManualPeer(peer);

      await tester.pumpWidget(
        MaterialApp(
          theme: BesideTheme.darkTheme,
          home: HomeScreen(state: state),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // 1. Hero Radar card is present with tagline, Tap to scan, local device pill, and live peer orbit node
      expect(find.byKey(const Key('android_hero_radar_card')), findsOneWidget);
      expect(find.byKey(const Key('radar_local_device_pill')), findsOneWidget);
      expect(find.byKey(const Key('radar_orbit_node_peer-showcase-1')), findsOneWidget);
      expect(find.text('Tap to scan'), findsOneWidget);
      expect(find.text('Fast. Private. Together.'), findsOneWidget);

      // 2. Windows Dark Theme Color Parity & Realistic SVG Hardware Avatars (DeviceSvgImage)
      expect(BesideDarkPalette.background, const Color(0xFF0B0C0E));
      expect(BesideDarkPalette.card, const Color(0xFF1C1D21));
      expect(BesideDarkPalette.tile, const Color(0xFF282A2F));
      expect(BesideDarkPalette.accent, const Color(0xFF38D39F));
      expect(BesideDarkPalette.buttonPrimary, const Color(0xFFF2F3F5));
      expect(find.byType(BesideDeviceAvatar), findsAtLeastNWidgets(2));
      expect(find.byType(DeviceSvgImage), findsAtLeastNWidgets(2));

      // 3. Scroll down to verify Showcase Quick Share card and dropzone
      await tester.scrollUntilVisible(
        find.byKey(const Key('showcase_send_files_card')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.byKey(const Key('showcase_send_files_card')), findsOneWidget);
      expect(find.text('Quick Share'), findsOneWidget);
      expect(find.text('Drop files or folders here, or tap to browse'), findsOneWidget);
      expect(find.text('Send Files'), findsOneWidget);
      expect(find.text('Send Folder'), findsOneWidget);
      expect(find.text('Send Direct Message'), findsOneWidget);
    });

    testWidgets('Mobile Radar plots up to 8 discovered devices on concentric orbit rings', (tester) async {
      tester.view.physicalSize = const Size(412, 1100);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final state = BesideState();
      state.setDeviceInfoForTesting(
        const AppDeviceInfo(deviceName: 'Host Phone', fingerprint: '1234567890abcdef'),
      );

      for (int i = 1; i <= 9; i++) {
        state.injectManualPeer(
          DiscoveredPeerCard(
            instanceName: 'radar-peer-$i',
            deviceName: 'Device $i',
            fingerprint: '${i}0001111222233334444555566667777',
            addresses: ['192.168.1.${10 + i}'],
            port: 61734,
            pairingOpen: false,
            isTrusted: i.isEven,
            deviceType: i % 2 == 0 ? 'laptop' : 'phone',
          ),
        );
      }

      await tester.pumpWidget(
        MaterialApp(
          theme: BesideTheme.darkTheme,
          home: HomeScreen(state: state),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // Up to 8 online peers are plotted on the radar orbit rings
      for (int i = 1; i <= 8; i++) {
        expect(find.byKey(Key('radar_orbit_node_radar-peer-$i')), findsOneWidget);
      }
      // 9th peer is capped from the radar canvas (still shown in Nearby Devices list)
      expect(find.byKey(const Key('radar_orbit_node_radar-peer-9')), findsNothing);
      expect(find.text('8 devices on radar · Tap node to share'), findsOneWidget);
      expect(find.text('Nearby Devices (9)'), findsOneWidget);
    });

    testWidgets('Radar local device avatar is geometrically centered in canvas in empty state', (tester) async {
      final state = BesideState();
      state.setDeviceInfoForTesting(
        const AppDeviceInfo(deviceName: 'My Android Phone', fingerprint: '1234567890abcdef'),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: BesideTheme.darkTheme,
          home: HomeScreen(state: state),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      final radarCard = find.byKey(const Key('android_hero_radar_card'));
      expect(radarCard, findsOneWidget);

      final customPaintFinder = find.descendant(
        of: radarCard,
        matching: find.byWidgetPredicate((w) => w is CustomPaint && w.child is Stack),
      );
      expect(customPaintFinder, findsOneWidget);

      final canvasCenter = tester.getCenter(customPaintFinder);

      final localAvatarFinder = find.descendant(
        of: customPaintFinder,
        matching: find.byType(BesideDeviceAvatar),
      );
      expect(localAvatarFinder, findsOneWidget);

      final avatarCenter = tester.getCenter(localAvatarFinder);

      // Geometric centers must match precisely (within 0.5px float tolerance)
      expect(avatarCenter.dx, closeTo(canvasCenter.dx, 0.5));
      expect(avatarCenter.dy, closeTo(canvasCenter.dy, 0.5));
    });
  });
}
