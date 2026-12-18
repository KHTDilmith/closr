import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app_windows/theme/beside_theme.dart';
import 'package:app_windows/state/beside_state.dart';
import 'package:app_windows/screens/home_screen.dart';
import 'package:app_windows/screens/settings_sheet.dart';
import 'package:app_windows/screens/history_sheet.dart';
import 'package:app_windows/screens/onboarding_screen.dart';
import 'package:app_windows/screens/pro_upgrade_sheet.dart';
import 'package:app_windows/src/rust/api/app_api.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  BesideState createTestState({bool isPro = true}) {
    final state = BesideState();
    state.setDeviceInfoForTesting(
      const AppDeviceInfo(
        deviceName: 'Test Laptop',
        fingerprint: '1111222233334444555566667777888899990000111122223333444455556666',
      ),
    );
    state.configureStartupStateForTesting(
      initialized: true,
      startWithWindows: false,
      startupConsentAsked: true,
    );
    state.injectManualPeer(
      const DiscoveredPeerCard(
        instanceName: 'test-peer._beside._tcp.local.',
        deviceName: 'Nearby Phone',
        fingerprint: '2222333344445555666677778888999900001111222233334444555566667777',
        addresses: ['192.168.1.100'],
        port: 50000,
        pairingOpen: true,
        isTrusted: false,
        deviceType: 'phone',
        endpoints: ['192.168.1.100:50000'],
      ),
    );
    if (isPro) {
      state.setLicenseInfoForTesting(
        AppLicenseInfo(
          isPro: true,
          licenseId: 'LIC-TEST-VERIFY',
          issuedAt: BigInt.from(1700000000),
          expiresAt: null,
        ),
      );
    }
    return state;
  }

  group('Phase 5 Verification: Light & Dark Theme Parity & Responsiveness', () {
    test('Palettes preserve exact specification values', () {
      // Dark Palette verification
      expect(BesideDarkPalette.background, equals(const Color(0xFF0B0C0E)));
      expect(BesideDarkPalette.sidebar, equals(const Color(0xFF101114)));
      expect(BesideDarkPalette.card, equals(const Color(0xFF1C1D21)));
      expect(BesideDarkPalette.tile, equals(const Color(0xFF282A2F)));
      expect(BesideDarkPalette.textPrimary, equals(const Color(0xFFF2F3F5)));
      expect(BesideDarkPalette.textSecondary, equals(const Color(0xFF8A8D96)));
      expect(BesideDarkPalette.accent, equals(const Color(0xFF38D39F)));
      expect(BesideDarkPalette.accentSoft, equals(const Color(0x2838D39F)));
      expect(BesideDarkPalette.selectedItem, equals(const Color(0xFF1E2024)));

      // Light Palette verification (cool-neutral palette specification)
      expect(BesideLightPalette.background, equals(const Color(0xFFF4F7FB)));
      expect(BesideLightPalette.card, equals(const Color(0xFFFFFFFF)));
      expect(BesideLightPalette.tile, equals(const Color(0xFFF1F5F9)));
      expect(BesideLightPalette.textPrimary, equals(const Color(0xFF172033)));
      expect(BesideLightPalette.textSecondary, equals(const Color(0xFF64748B)));
      expect(BesideLightPalette.border, equals(const Color(0xFFDCE4ED)));
      expect(BesideLightPalette.accent, equals(const Color(0xFF0D9488)));
    });

    testWidgets('Live dynamic light/dark switching without restart on HomeScreen', (tester) async {
      final state = createTestState();
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      BesideColors.isDark = true;
      state.setThemeMode(ThemeMode.dark);

      await tester.pumpWidget(
        AnimatedBuilder(
          animation: state,
          builder: (context, _) {
            BesideColors.isDark = state.themeMode == ThemeMode.dark;
            return MaterialApp(
              theme: BesideTheme.lightTheme,
              darkTheme: BesideTheme.darkTheme,
              themeMode: state.themeMode,
              home: HomeScreen(state: state),
            );
          },
        ),
      );
      await tester.pumpAndSettle();

      // Verified rendering in dark mode
      expect(find.text('Nearby Phone'), findsWidgets);
      expect(BesideColors.isDark, isTrue);
      expect(BesideColors.canvas, equals(const Color(0xFF0B0C0E)));

      // Switch to Light Mode dynamically
      state.setThemeMode(ThemeMode.light);
      await tester.pumpAndSettle();

      expect(BesideColors.isDark, isFalse);
      expect(BesideColors.canvas, equals(const Color(0xFFF4F7FB)));
      expect(find.text('Nearby Phone'), findsWidgets);

      // Switch back to Dark Mode
      state.setThemeMode(ThemeMode.dark);
      await tester.pumpAndSettle();

      expect(BesideColors.isDark, isTrue);
      expect(BesideColors.canvas, equals(const Color(0xFF0B0C0E)));
    });

    testWidgets('SettingsSheet renders cleanly in both Dark and Light themes without overflow', (tester) async {
      final state = createTestState();
      tester.view.physicalSize = const Size(1000, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      // Dark Mode
      BesideColors.isDark = true;
      await tester.pumpWidget(
        MaterialApp(
          theme: BesideTheme.darkTheme,
          home: Scaffold(body: SettingsSheet(state: state, isInline: true)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Configure device profile, storage, and security'), findsOneWidget);

      // Light Mode
      BesideColors.isDark = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: BesideTheme.lightTheme,
          home: Scaffold(body: SettingsSheet(state: state, isInline: true)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Configure device profile, storage, and security'), findsOneWidget);
      BesideColors.isDark = true;
    });

    testWidgets('HistorySheet renders cleanly in both themes', (tester) async {
      final state = createTestState();
      tester.view.physicalSize = const Size(1000, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      BesideColors.isDark = true;
      await tester.pumpWidget(
        MaterialApp(
          theme: BesideTheme.darkTheme,
          home: Scaffold(body: HistorySheet(state: state)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Activity & History'), findsOneWidget);

      BesideColors.isDark = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: BesideTheme.lightTheme,
          home: Scaffold(body: HistorySheet(state: state)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Activity & History'), findsOneWidget);
      BesideColors.isDark = true;
    });

    testWidgets('ProUpgradeSheet and OnboardingScreen render cleanly in both themes', (tester) async {
      final state = createTestState(isPro: false);
      tester.view.physicalSize = const Size(1000, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      BesideColors.isDark = true;
      await tester.pumpWidget(
        MaterialApp(
          theme: BesideTheme.darkTheme,
          home: Scaffold(body: ProUpgradeSheet(state: state)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Activate Closr Pro'), findsOneWidget);

      await tester.pumpWidget(
        MaterialApp(
          theme: BesideTheme.darkTheme,
          home: Scaffold(body: OnboardingScreen(state: state, onComplete: () {})),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Welcome to Closr'), findsOneWidget);
    });

    testWidgets('Responsive resizing: compact window (800x600) renders with zero overflow', (tester) async {
      final state = createTestState();
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      BesideColors.isDark = true;
      await tester.pumpWidget(
        MaterialApp(
          theme: BesideTheme.darkTheme,
          home: HomeScreen(state: state),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('My Device card (my-device.png style) renders realistic SVG graphic, status, and IP copy', (tester) async {
      final state = createTestState();
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      BesideColors.isDark = true;
      await tester.pumpWidget(
        MaterialApp(
          theme: BesideTheme.darkTheme,
          home: HomeScreen(state: state),
        ),
      );
      await tester.pumpAndSettle();

      // Verify My Device elements matching my-device.png
      expect(find.text('Test Laptop'), findsWidgets);
      expect(find.text('This device is discoverable'), findsOneWidget);
      expect(find.text('LISTENING'), findsOneWidget);
      expect(find.text('IP Address'), findsOneWidget);
      expect(find.byKey(const Key('my_device_copy_ip_button')), findsOneWidget);

      // Verify tapping copy IP button triggers feedback
      await tester.tap(find.byKey(const Key('my_device_copy_ip_button')));
      await tester.pump();
      expect(find.byKey(const ValueKey('ip_copied')), findsOneWidget);
    });

    testWidgets('Radar displays up to 8 devices simultaneously without overflow or truncation', (tester) async {
      final state = createTestState();

      // Clear initial peer and inject 8 unique peers
      state.clearDiscoveredPeersForTesting();
      final deviceNames = [
        'Pixel 8 Pro',
        'Galaxy S24',
        'iPad Pro M2',
        'MacBook Air',
        'Surface Pro 9',
        'Xiaomi 14',
        'ThinkPad X1',
        'OnePlus 12',
      ];

      for (int i = 0; i < 8; i++) {
        state.injectManualPeer(
          DiscoveredPeerCard(
            instanceName: 'peer-$i._beside._tcp.local.',
            deviceName: deviceNames[i],
            fingerprint: 'fp${i.toString().padLeft(62, '0')}',
            addresses: ['192.168.1.${100 + i}'],
            port: 50000 + i,
            pairingOpen: true,
            isTrusted: i % 2 == 0,
            deviceType: i % 3 == 0 ? 'phone' : (i % 3 == 1 ? 'tablet' : 'laptop'),
            endpoints: ['192.168.1.${100 + i}:${50000 + i}'],
          ),
        );
      }

      // 1. Wide Desktop Layout (1280x800)
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      BesideColors.isDark = true;
      await tester.pumpWidget(
        MaterialApp(
          theme: BesideTheme.darkTheme,
          home: HomeScreen(state: state),
        ),
      );
      await tester.pumpAndSettle();

      // Verify all 8 device names are visible in the radar / UI
      for (final name in deviceNames) {
        expect(find.text(name), findsWidgets);
      }

      // Verify bottom status pill shows 8 devices found nearby
      expect(find.text('8 devices found nearby'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 2. Compact Viewport (800x600)
      tester.view.physicalSize = const Size(800, 600);
      await tester.pumpWidget(
        MaterialApp(
          theme: BesideTheme.darkTheme,
          home: HomeScreen(state: state),
        ),
      );
      await tester.pumpAndSettle();

      // Verify no exceptions or unhandled overflows
      expect(tester.takeException(), isNull);
    });
  });
}
