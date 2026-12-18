import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app_windows/screens/home_screen.dart';
import 'package:app_windows/src/rust/api/app_api.dart';
import 'package:app_windows/state/beside_state.dart';
import 'package:app_windows/theme/beside_theme.dart';

void main() {
  group('Option C: Peer Discovery Indicator Verification', () {
    BesideState createTestState() {
      final state = BesideState();
      state.setDeviceInfoForTesting(
        const AppDeviceInfo(
          deviceName: 'Test Host',
          fingerprint: '1111222233334444555566667777888899990000111122223333444455556666',
        ),
      );
      state.configureStartupStateForTesting(
        initialized: true,
        startWithWindows: false,
        startupConsentAsked: true,
      );
      state.setIsDiscoveringForTesting(true);
      return state;
    }

    testWidgets('Idle state renders static emerald dot with no active ticker passes', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final state = createTestState();

      await tester.pumpWidget(
        MaterialApp(
          theme: BesideTheme.darkTheme,
          home: Scaffold(
            body: HomeScreen(state: state),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Verify static dot exists
      expect(find.byKey(const Key('discovery_status_dot')), findsOneWidget);

      // Verify no frames are continuously scheduled while idle
      final initialTransientFrameCount = tester.binding.transientCallbackCount;
      expect(initialTransientFrameCount, 0, reason: 'Idle discovery must have zero active animation tickers');
    });

    testWidgets('Peer count change triggers 300ms ripple and stops completely', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final state = createTestState();

      await tester.pumpWidget(
        MaterialApp(
          theme: BesideTheme.darkTheme,
          home: Scaffold(
            body: HomeScreen(state: state),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Inject a newly discovered peer
      const peer = DiscoveredPeerCard(
        instanceName: 'test-peer-1',
        deviceName: 'Test Phone',
        fingerprint: '641f051588e0bc71a9d4f0faea28ff3e306281cf074cf125cd54066a64a3d252',
        addresses: ['192.168.1.100'],
        port: 4242,
        pairingOpen: false,
        isTrusted: false,
      );
      state.injectManualPeer(peer);
      await tester.pump();

      // At +50ms, ripple is actively animating (transient callback active)
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.binding.transientCallbackCount, greaterThan(0), reason: 'Ripple animation should be ticking');

      // At +350ms, the 300ms ripple has finished and stopped
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.binding.transientCallbackCount, 0, reason: 'Ripple must halt after 300ms; idle ticker must be off');
    });

    testWidgets('Manual refresh displays circular spinner; clears when done', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final state = createTestState();

      await tester.pumpWidget(
        MaterialApp(
          theme: BesideTheme.darkTheme,
          home: Scaffold(
            body: HomeScreen(state: state),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Start manual refresh
      state.setRefreshingForTesting(true);
      await tester.pump();

      // Spinner should be visible in header
      expect(find.byType(CircularProgressIndicator), findsWidgets);

      // End manual refresh
      state.setRefreshingForTesting(false);
      await tester.pumpAndSettle();

      // Reverts back to static dot
      expect(find.byKey(const Key('discovery_status_dot')), findsOneWidget);
    });
  });
}
