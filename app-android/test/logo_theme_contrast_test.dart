import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app_android/widgets/closr_logo.dart';
import 'package:app_android/theme/beside_theme.dart';
import 'package:app_android/screens/home_screen.dart';
import 'package:app_android/screens/chat_screen.dart';
import 'package:app_android/screens/settings_sheet.dart';
import 'package:app_android/models/chat_message.dart';
import 'package:app_android/state/beside_state.dart';
import 'package:app_android/src/rust/api/app_api.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Closr App Logo Contrast and Theme Adaptability Tests', () {
    testWidgets('ClosrAppLogo in Light Mode renders closr-app-icon asset', (tester) async {
      BesideColors.isDark = false;
      addTearDown(() => BesideColors.isDark = true);

      await tester.pumpWidget(
        MaterialApp(
          theme: BesideTheme.lightTheme,
          home: const Scaffold(
            backgroundColor: Color(0xFFF4F0E8),
            body: Center(
              child: ClosrAppLogo(size: 32),
            ),
          ),
        ),
      );

      final imageFinder = find.descendant(
        of: find.byType(ClosrAppLogo),
        matching: find.byType(Image),
      );
      expect(imageFinder, findsOneWidget);

      final image = tester.widget<Image>(imageFinder);
      expect(image.image, equals(const AssetImage('assets/brand/closr-app-icon.png')));
      expect(image.width, equals(32.0));
      expect(image.height, equals(32.0));
    });

    testWidgets('ClosrAppLogo in Dark Mode renders closr-app-icon asset', (tester) async {
      BesideColors.isDark = true;

      await tester.pumpWidget(
        MaterialApp(
          theme: BesideTheme.darkTheme,
          home: const Scaffold(
            backgroundColor: Color(0xFF1C1E27),
            body: Center(
              child: ClosrAppLogo(size: 32),
            ),
          ),
        ),
      );

      final imageFinder = find.descendant(
        of: find.byType(ClosrAppLogo),
        matching: find.byType(Image),
      );
      expect(imageFinder, findsOneWidget);

      final image = tester.widget<Image>(imageFinder);
      expect(image.image, equals(const AssetImage('assets/brand/closr-app-icon.png')));
      expect(image.width, equals(32.0));
      expect(image.height, equals(32.0));
    });

    testWidgets('HomeScreen renders ClosrAppLogo with official icon asset in light mode', (tester) async {
      BesideColors.isDark = false;
      addTearDown(() => BesideColors.isDark = true);

      final state = BesideState();
      state.setDeviceInfoForTesting(
        const AppDeviceInfo(
          deviceName: 'Pixel 8',
          fingerprint: 'aaaa1111222233334444555566667777aaaa1111222233334444555566667777',
        ),
      );
      state.configureStartupStateForTesting(
        initialized: true,
        startWithWindows: false,
        startupConsentAsked: true,
      );

      tester.view.physicalSize = const Size(800, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        MaterialApp(
          theme: BesideTheme.lightTheme,
          home: HomeScreen(state: state),
        ),
      );
      await tester.pumpAndSettle();

      final logos = find.byType(ClosrAppLogo);
      expect(logos, findsWidgets);
    });

    testWidgets('SettingsSheet About section renders ClosrAppLogo', (tester) async {
      BesideColors.isDark = false;
      addTearDown(() => BesideColors.isDark = true);

      final state = BesideState();
      state.setDeviceInfoForTesting(
        const AppDeviceInfo(
          deviceName: 'My Laptop',
          fingerprint: 'bbbb1111222233334444555566667777bbbb1111222233334444555566667777',
        ),
      );

      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        MaterialApp(
          theme: BesideTheme.lightTheme,
          home: Scaffold(
            body: SettingsSheet(state: state, initialTab: 3),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final logos = find.byType(ClosrAppLogo);
      expect(logos, findsWidgets);
    });

    test('Light Mode design tokens match the cool-neutral palette specification while Dark Mode remains unchanged', () {
      BesideColors.isDark = false;
      addTearDown(() => BesideColors.isDark = true);

      expect(BesideColors.background, equals(const Color(0xFFF4F7FB)));
      expect(BesideColors.header, equals(const Color(0xFFFFFFFF)));
      expect(BesideColors.sidebar, equals(const Color(0xFFF0F4F8)));
      expect(BesideColors.card, equals(const Color(0xFFFFFFFF)));
      expect(BesideColors.tile, equals(const Color(0xFFF1F5F9)));
      expect(BesideColors.surfaceRaised, equals(const Color(0xFFF1F5F9)));
      expect(BesideColors.surfaceInput, equals(const Color(0xFFF1F5F9)));
      expect(BesideColors.border, equals(const Color(0xFFDCE4ED)));
      expect(BesideColors.textPrimary, equals(const Color(0xFF172033)));
      expect(BesideColors.textSecondary, equals(const Color(0xFF64748B)));
      expect(BesideColors.textMuted, equals(const Color(0xFF94A3B8)));
      expect(BesideColors.accent, equals(const Color(0xFF0D9488)));
      expect(BesideColors.accentHover, equals(const Color(0xFF0F766E)));
      expect(BesideColors.verified, equals(const Color(0xFF059669)));

      // Verify Dark Mode tokens remain untouched
      BesideColors.isDark = true;
      expect(BesideColors.background, equals(const Color(0xFF0B0C0E)));
      expect(BesideColors.sidebar, equals(const Color(0xFF101114)));
      expect(BesideColors.card, equals(const Color(0xFF1C1D21)));
      expect(BesideColors.tile, equals(const Color(0xFF282A2F)));
      expect(BesideColors.textPrimary, equals(const Color(0xFFF2F3F5)));
      expect(BesideColors.textSecondary, equals(const Color(0xFF8A8D96)));
      expect(BesideColors.accent, equals(const Color(0xFF38D39F)));
      expect(BesideColors.verified, equals(const Color(0xFF38D39F)));
    });

    testWidgets('ChatScreen failed file card does not overflow with long technical error message', (tester) async {
      BesideColors.isDark = false;
      addTearDown(() => BesideColors.isDark = true);

      const peerFp = 'cccc1111222233334444555566667777cccc1111222233334444555566667777';
      const peer = DiscoveredPeerCard(
        instanceName: 'Redmi Note 13',
        deviceName: 'Redmi Note 13',
        fingerprint: peerFp,
        pairingOpen: false,
        isTrusted: true,
        addresses: ['192.168.1.42'],
        port: 61734,
        endpoints: ['192.168.1.42:61734'],
        deviceType: 'phone',
      );

      final state = BesideState();
      state.addChatMessage(
        ChatMessage(
          id: 'msg-overflow-test',
          conversationFingerprint: peerFp,
          senderFingerprint: 'self',
          senderName: 'This Phone',
          isOutgoing: true,
          timestamp: DateTime.now(),
          type: ChatMessageType.photo,
          fileName: 'Closr Secure File Dashboard.png',
          filePath: 'C:/tmp/Closr Secure File Dashboard.png',
          fileSize: 1572864,
          status: ChatMessageStatus.failed,
          errorMessage: 'Batch transfer failed: Protocol error: Operation timed out waiting for transfer approval',
        ),
      );

      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        MaterialApp(
          theme: BesideTheme.lightTheme,
          home: ChatScreen(state: state, peer: peer),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('Transfer timed out (no response)'), findsOneWidget);
    });
  });
}
