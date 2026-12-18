import 'dart:io' show Platform;

import 'package:flutter_test/flutter_test.dart';
import 'package:app_windows/platform/network_change_monitor.dart';
import 'package:app_windows/state/beside_state.dart';

/// Windows network-aware listener lifecycle. Windows has no ConnectivityManager: the OS
/// notification monitor drives the same reconcile path, even while the window is
/// unfocused, so Wi-Fi coming up after launch (or dropping and returning with the same
/// address) restores the listener, the mDNS advertisement and discovery without a restart.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  _WinState healthyListener() {
    final state = _WinState();
    state.configureStartupStateForTesting(
      initialized: true,
      startWithWindows: false,
      startupConsentAsked: true,
      isListening: true,
    );
    state.setBindingStaleCheckerForTesting(() async => false);
    state.setNetworkMonitorForTesting(NoopNetworkChangeMonitor());
    return state;
  }

  group('offline start (Windows launched without a network)', () {
    test('network event schedules offline recovery when the listener never started', () async {
      final state = _WinState();
      state.configureStartupStateForTesting(
        initialized: true,
        startWithWindows: false,
        startupConsentAsked: true,
        isListening: false,
      );
      state.setNetworkMonitorForTesting(NoopNetworkChangeMonitor());
      state.setBindingStaleCheckerForTesting(() async => false);

      expect(state.offlineListenerRecoveryTimerActiveForTesting, isFalse);
      await state.triggerPlatformNetworkChangeForTesting('available');
      expect(state.offlineListenerRecoveryTimerActiveForTesting, isTrue);
      state.dispose();
    });

    test('listener is bound as soon as the address exists (DHCP lag tolerated)', () async {
      final state = _WinState();
      state.configureStartupStateForTesting(
        initialized: true,
        startWithWindows: false,
        startupConsentAsked: true,
        isListening: false,
      );
      state.setNetworkMonitorForTesting(NoopNetworkChangeMonitor());
      var online = false;
      var rebinds = 0;
      state.setBindingStaleCheckerForTesting(() async => online);
      state.setRebindExecutorForTesting(() async {
        rebinds++;
        state.setListeningForTesting(true);
      });

      await state.triggerPlatformNetworkChangeForTesting('available');
      expect(rebinds, 0, reason: 'address not assigned yet');

      online = true;
      await Future.delayed(const Duration(milliseconds: 450));
      expect(rebinds, 1, reason: 'recovery step binds once the address appears');
      expect(state.isListening, isTrue);
      expect(state.offlineListenerRecoveryTimerActiveForTesting, isFalse);
      expect(state.refreshCallCount, greaterThanOrEqualTo(1));
      state.dispose();
    });

    test('OS event while the window is unfocused still recovers (no focus gating)', () async {
      final state = _WinState();
      state.configureStartupStateForTesting(
        initialized: true,
        startWithWindows: false,
        startupConsentAsked: true,
        isListening: false,
      );
      state.setNetworkMonitorForTesting(NoopNetworkChangeMonitor());
      state.setBindingStaleCheckerForTesting(() async => true);
      var rebinds = 0;
      state.setRebindExecutorForTesting(() async {
        rebinds++;
        state.setListeningForTesting(true);
      });

      // Window loses focus => Flutter reports `inactive` => app marked backgrounded.
      await state.onAppBackgrounded();
      state.handlePlatformNetworkChangeForTesting('available');
      await Future.delayed(const Duration(milliseconds: 800));

      expect(rebinds, 1);
      expect(state.isListening, isTrue);
      expect(state.refreshCallCount, greaterThanOrEqualTo(1),
          reason: 'discovery refresh must run on Windows even when unfocused');
      state.dispose();
    });
  });

  group('disconnect / reconnect', () {
    test('same-address reconnect forces exactly one rebind', () async {
      final state = healthyListener();
      var rebinds = 0;
      state.setRebindExecutorForTesting(() async => rebinds++);

      await state.triggerPlatformNetworkChangeForTesting('lost');
      expect(rebinds, 0);
      await state.triggerPlatformNetworkChangeForTesting('available');
      expect(rebinds, 1);
      await state.triggerPlatformNetworkChangeForTesting('linkPropertiesChanged');
      expect(rebinds, 1);
      state.dispose();
    });

    test('repeated cycles never rebind concurrently', () async {
      final state = healthyListener();
      var running = 0;
      var maxRunning = 0;
      var rebinds = 0;
      state.setRebindExecutorForTesting(() async {
        running++;
        if (running > maxRunning) maxRunning = running;
        await Future.delayed(const Duration(milliseconds: 20));
        rebinds++;
        running--;
      });

      for (var i = 0; i < 4; i++) {
        await state.triggerPlatformNetworkChangeForTesting('lost');
        await Future.wait([
          state.triggerPlatformNetworkChangeForTesting('available'),
          state.triggerPlatformNetworkChangeForTesting('linkPropertiesChanged'),
        ]);
      }
      expect(maxRunning, 1);
      expect(rebinds, 4);
      state.dispose();
    });

    test('noise without a loss never rebinds a healthy listener', () async {
      final state = healthyListener();
      var rebinds = 0;
      state.setRebindExecutorForTesting(() async => rebinds++);
      for (var i = 0; i < 10; i++) {
        await state.triggerPlatformNetworkChangeForTesting('linkPropertiesChanged');
      }
      expect(rebinds, 0);
      state.dispose();
    });
  });

  group('WindowsNetworkChangeMonitor (real IP Helper registration)', () {
    test('registers, stays idempotent and releases OS resources', () {
      final monitor = createPlatformNetworkChangeMonitor();
      if (!Platform.isWindows) {
        expect(monitor, isA<NoopNetworkChangeMonitor>());
        return;
      }
      expect(monitor, isA<WindowsNetworkChangeMonitor>());
      expect(monitor.isRunning, isFalse);
      monitor.start((_) {});
      expect(monitor.isRunning, isTrue, reason: 'NotifyUnicastIpAddressChange registered');
      monitor.start((_) {}); // idempotent: must not register twice
      monitor.stop();
      expect(monitor.isRunning, isFalse);
      monitor.stop(); // idempotent
      // Repeated start/stop cycles must not leak or crash.
      for (var i = 0; i < 20; i++) {
        monitor.start((_) {});
        monitor.stop();
      }
      expect(monitor.isRunning, isFalse);
    });
  });
}

class _WinState extends BesideState {
  int refreshCallCount = 0;

  @override
  Future<void> refreshDiscovery() async {
    refreshCallCount++;
  }
}
