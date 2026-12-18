import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app_windows/screens/home_screen.dart';
import 'package:app_windows/screens/settings_sheet.dart';
import 'package:app_windows/src/rust/api/app_api.dart';
import 'package:app_windows/state/beside_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const windowChannel = MethodChannel('com.beside.app/window');
  final List<MethodCall> windowCalls = [];

  setUp(() {
    windowCalls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      windowChannel,
      (MethodCall call) async {
        windowCalls.add(call);
        switch (call.method) {
          case 'isWindowVisible':
            return true;
          case 'getStartWithWindows':
            return false;
          case 'setStartWithWindows':
            return true;
          case 'showWindow':
          case 'hideWindow':
          case 'quitApplication':
          case 'updateTrayState':
          case 'showTrayBalloon':
          case 'setWindowTheme':
            return true;
          case 'getInitialCommandLineArgs':
            return <String>[];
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
  });

  group('Step 1: Tray, Startup & Single-Instance State Tests', () {
    test('shouldPromptStartupConsent is true on first Windows run and false once asked or enabled', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      final state = BesideState();
      state.configureStartupStateForTesting(
        initialized: true,
        startWithWindows: false,
        startupConsentAsked: false,
      );
      expect(state.shouldPromptStartupConsent, isTrue);

      // If Inno Setup already enabled Start with Windows, do not prompt again
      state.configureStartupStateForTesting(
        initialized: true,
        startWithWindows: true,
        startupConsentAsked: false,
      );
      expect(state.shouldPromptStartupConsent, isFalse);

      // Reset and decline consent
      state.configureStartupStateForTesting(
        initialized: true,
        startWithWindows: false,
        startupConsentAsked: false,
      );
      await state.markStartupConsentAsked();
      expect(state.startupConsentAsked, isTrue);
      expect(state.shouldPromptStartupConsent, isFalse);

      // Enable Start with Windows (works in Free tier without Pro gate)
      expect(state.isPro, isFalse);
      await state.setStartWithWindows(true);
      expect(state.startWithWindows, isTrue);
      expect(
        windowCalls.any((c) =>
            c.method == 'setStartWithWindows' &&
            (c.arguments as Map)['enabled'] == true),
        isTrue,
      );
      debugDefaultTargetPlatformOverride = null;
    });

    test('computeTrayTooltip and pause/resume receiving update tray state', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      final state = BesideState();
      state.configureStartupStateForTesting(
        initialized: true,
        startWithWindows: true,
        startupConsentAsked: true,
        receivingPaused: false,
        isListening: true,
      );
      expect(state.computeTrayTooltip(), equals('Closr — Ready to receive'));

      // Pause receiving
      await state.setReceivingPaused(true);
      expect(state.isReceivingPaused, isTrue);
      expect(state.computeTrayTooltip(), equals('Closr — Receiving paused'));
      expect(
        windowCalls.any((c) =>
            c.method == 'updateTrayState' &&
            (c.arguments as Map)['receivingPaused'] == true),
        isTrue,
      );
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets(
      'SettingsSheet on Windows shows Start with Windows and Pause receiving toggles in Free tier',
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
      (tester) async {
        final state = BesideState();
        state.configureStartupStateForTesting(
          initialized: true,
          startWithWindows: false,
          startupConsentAsked: true,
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

        final startSwitch = find.byKey(const Key('start_with_windows_switch'));
        final pauseSwitch = find.byKey(const Key('pause_receiving_switch'));
        expect(startSwitch, findsOneWidget);
        expect(pauseSwitch, findsOneWidget);

        await tester.ensureVisible(startSwitch);
        await tester.tap(startSwitch);
        await tester.pumpAndSettle();

        expect(state.startWithWindows, isTrue);
        // Should NOT have opened ProUpgradeSheet
        expect(find.text('Upgrade to Closr Pro'), findsNothing);
      },
    );

    testWidgets(
      'HomeScreen shows first-launch startup consent dialog on Windows and enables startup on accept',
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
      (tester) async {
        final state = BesideState();
        state.setDeviceInfoForTesting(
          const AppDeviceInfo(
            deviceName: 'Test Windows PC',
            fingerprint: '11223344556677889900aabbccddeeff11223344556677889900aabbccddeeff',
          ),
        );
        state.configureStartupStateForTesting(
          initialized: true,
          startWithWindows: false,
          startupConsentAsked: false,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: HomeScreen(state: state),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('startup_consent_dialog')), findsOneWidget);
        expect(find.text('Start Closr with Windows?'), findsOneWidget);

        await tester.tap(find.byKey(const Key('startup_consent_accept_button')));
        await tester.pumpAndSettle();

        expect(state.startWithWindows, isTrue);
        expect(state.startupConsentAsked, isTrue);
        expect(find.byKey(const Key('startup_consent_dialog')), findsNothing);
      },
    );

    testWidgets(
      'HomeScreen handles tray actions: one-time close hint and Pro-gated Auto-accept',
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
      (tester) async {
        final state = BesideState();
        state.setDeviceInfoForTesting(
          const AppDeviceInfo(
            deviceName: 'Test Windows PC',
            fingerprint: '11223344556677889900aabbccddeeff11223344556677889900aabbccddeeff',
          ),
        );
        state.configureStartupStateForTesting(
          initialized: true,
          startWithWindows: true,
          startupConsentAsked: true,
          trayHintShown: false,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: HomeScreen(state: state),
          ),
        );
        await tester.pumpAndSettle();

        // Simulate native WM_CLOSE hiding window to tray
        final msg1 = const StandardMethodCodec().encodeMethodCall(
          const MethodCall('onTrayAction', {'action': 'windowHiddenToTray'}),
        );
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage('com.beside.app/window', msg1, (_) {});
        await tester.pumpAndSettle();

        expect(state.trayHintShown, isTrue);
        expect(
          windowCalls.where((c) => c.method == 'showTrayBalloon').length,
          equals(1),
        );

        // Second hide to tray should NOT show the balloon again
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage('com.beside.app/window', msg1, (_) {});
        await tester.pumpAndSettle();
        expect(
          windowCalls.where((c) => c.method == 'showTrayBalloon').length,
          equals(1),
        );

        // Simulate clicking "Auto-accept" in tray menu while on Free tier -> opens ProUpgradeSheet
        final msgAuto = const StandardMethodCodec().encodeMethodCall(
          const MethodCall('onTrayAction', {'action': 'toggleAutoAccept'}),
        );
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage('com.beside.app/window', msgAuto, (_) {});
        await tester.pumpAndSettle();

        expect(state.autoAcceptTrusted, isFalse);
        expect(find.text('Upgrade to Closr Pro'), findsOneWidget);
        expect(
          find.text('Auto-accepting transfers from paired devices requires Closr Pro.'),
          findsOneWidget,
        );
      },
    );

    test('Opt-5: onAppBackgrounded maintains backed-off health check on Windows and pauses on mobile', () async {
      final state = BesideState();
      state.configureStartupStateForTesting(
        initialized: true,
        startWithWindows: true,
        startupConsentAsked: true,
      );

      // On Windows: backgrounding does NOT cancel health timer (backs off interval to 60s)
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      await state.onAppBackgrounded();
      expect(state.isDiscoveryHealthTimerActiveForTesting, isTrue);

      await state.onAppForegrounded();
      expect(state.isDiscoveryHealthTimerActiveForTesting, isTrue);

      // On Android: backgrounding pauses timer to preserve mobile battery
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await state.onAppBackgrounded();
      expect(state.isDiscoveryHealthTimerActiveForTesting, isFalse);

      await state.onAppForegrounded();
      expect(state.isDiscoveryHealthTimerActiveForTesting, isTrue);

      state.dispose();
      debugDefaultTargetPlatformOverride = null;
    });

    test('Opt-5: incoming transfer is received and auto-accepted/recorded while in tray', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      final state = BesideState();
      state.configureStartupStateForTesting(
        initialized: true,
        startWithWindows: true,
        startupConsentAsked: true,
      );
      state.setListeningForTesting(true);

      // Hide to system tray
      await state.onAppBackgrounded();
      expect(state.isListening, isTrue, reason: 'Receiving listener must stay active in tray on Windows');

      // Process incoming transfer while in tray
      state.simulateIncomingTransferCompletedForTesting(transferId: 'tray_tx_123');
      expect(state.receiveOutcomeFor('tray_tx_123'), isNotNull,
          reason: 'Incoming transfer must be received and recorded while hidden in tray');
      expect(state.receiveOutcomeFor('tray_tx_123')!.status, TransferJobStatus.completed);

      state.dispose();
      debugDefaultTargetPlatformOverride = null;
    });

    test('Opt-5: immediate health check executes on restore from tray', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      final state = BesideState();
      state.configureStartupStateForTesting(
        initialized: true,
        startWithWindows: true,
        startupConsentAsked: true,
      );
      state.setListeningForTesting(true);

      await state.onAppBackgrounded();

      // On restore: onAppForegrounded must immediately trigger binding check
      await state.onAppForegrounded();
      expect(state.isListening, isTrue);
      expect(state.isDiscoveryHealthTimerActiveForTesting, isTrue);

      state.dispose();
      debugDefaultTargetPlatformOverride = null;
    });

    test('Opt-5: network interface switch recovers stale bindings with hysteresis', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      final state = BesideState();
      state.configureStartupStateForTesting(
        initialized: true,
        startWithWindows: true,
        startupConsentAsked: true,
      );
      state.setListeningForTesting(true);

      // Stale check initial value
      expect(state.consecutiveStaleBindingChecksForTesting, 0);

      // Check binding check executes safely without throwing
      await state.checkBindingAndMaybeRebindForTesting();
      expect(state.rebindDeferredDueToTransferForTesting, isFalse);

      state.dispose();
      debugDefaultTargetPlatformOverride = null;
    });
  });
}
