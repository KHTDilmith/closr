import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app_android/state/beside_state.dart';

/// Network-aware listener lifecycle: a lost network followed by a reconnect to the SAME
/// address must rebind (the IP-based staleness check alone cannot see it), repeated
/// cycles must never run two rebinds at once, and noise events must not rebind.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const locksChannel = MethodChannel('com.beside.app/network_locks');

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(locksChannel, (call) async => true);
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(locksChannel, null);
  });

  _LifecycleState healthyListener() {
    final state = _LifecycleState();
    state.configureStartupStateForTesting(
      initialized: true,
      startWithWindows: false,
      startupConsentAsked: true,
      isListening: true,
    );
    // The bound address never changes: staleness check says "not stale".
    state.setBindingStaleCheckerForTesting(() async => false);
    return state;
  }

  group('network lost then reconnect to the same address', () {
    test('available without a prior loss does not rebind a healthy listener', () async {
      final state = healthyListener();
      var rebinds = 0;
      state.setRebindExecutorForTesting(() async => rebinds++);

      await state.triggerPlatformNetworkChangeForTesting('available');
      await state.triggerPlatformNetworkChangeForTesting('linkPropertiesChanged');

      expect(rebinds, 0);
      state.dispose();
    });

    test('lost does not rebind by itself, the reconnect does (exactly once)', () async {
      final state = healthyListener();
      var rebinds = 0;
      state.setRebindExecutorForTesting(() async => rebinds++);

      await state.triggerPlatformNetworkChangeForTesting('lost');
      expect(rebinds, 0, reason: 'nothing to bind to while offline');
      expect(state.networkLostSinceBindForTesting, isTrue);

      await state.triggerPlatformNetworkChangeForTesting('available');
      expect(rebinds, 1, reason: 'same-IP reconnect must force a fresh bind + advertiser');
      expect(state.networkLostSinceBindForTesting, isFalse);

      // Follow-up noise (DHCP link update on the same network) must not rebind again.
      await state.triggerPlatformNetworkChangeForTesting('linkPropertiesChanged');
      expect(rebinds, 1);
      state.dispose();
    });

    test('repeated disconnect/reconnect cycles rebind once per cycle', () async {
      final state = healthyListener();
      var rebinds = 0;
      state.setRebindExecutorForTesting(() async => rebinds++);

      for (var i = 0; i < 5; i++) {
        await state.triggerPlatformNetworkChangeForTesting('lost');
        await state.triggerPlatformNetworkChangeForTesting('available');
      }
      expect(rebinds, 5);
      state.dispose();
    });

    test('a loss is remembered even when lost and available are coalesced', () async {
      final state = healthyListener();
      var rebinds = 0;
      state.setRebindExecutorForTesting(() async => rebinds++);

      // The debounce keeps only the last event; the loss flag is recorded synchronously
      // when the event arrives, so a single reconcile for 'available' still rebinds.
      await state.triggerPlatformNetworkChangeForTesting('lost');
      await state.triggerPlatformNetworkChangeForTesting('available');
      expect(rebinds, 1);
      state.dispose();
    });

    test('never runs two rebinds concurrently', () async {
      final state = healthyListener();
      var running = 0;
      var maxRunning = 0;
      var rebinds = 0;
      state.setRebindExecutorForTesting(() async {
        running++;
        if (running > maxRunning) maxRunning = running;
        await Future.delayed(const Duration(milliseconds: 40));
        rebinds++;
        running--;
      });

      await state.triggerPlatformNetworkChangeForTesting('lost');
      await Future.wait([
        state.triggerPlatformNetworkChangeForTesting('available'),
        state.triggerPlatformNetworkChangeForTesting('available'),
        state.triggerPlatformNetworkChangeForTesting('linkPropertiesChanged'),
      ]);
      expect(maxRunning, 1);
      expect(rebinds, 1);
      state.dispose();
    });
  });

  group('offline start', () {
    test('listener that failed to start (offline) is bound once an address appears', () async {
      final state = _LifecycleState();
      state.configureStartupStateForTesting(
        initialized: true,
        startWithWindows: false,
        startupConsentAsked: true,
        isListening: false,
      );
      var online = false;
      var rebinds = 0;
      state.setBindingStaleCheckerForTesting(() async => online);
      state.setRebindExecutorForTesting(() async {
        rebinds++;
        state.setListeningForTesting(true);
      });

      await state.triggerPlatformNetworkChangeForTesting('available');
      expect(rebinds, 0, reason: 'no address yet (DHCP pending)');

      online = true;
      await state.triggerPlatformNetworkChangeForTesting('linkPropertiesChanged');
      expect(rebinds, 1);
      expect(state.isListening, isTrue);
      state.dispose();
    });
  });
}

class _LifecycleState extends BesideState {
  @override
  Future<void> refreshDiscovery() async {}
}
