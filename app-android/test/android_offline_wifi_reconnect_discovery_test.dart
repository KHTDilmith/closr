import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app_android/platform/network_locks.dart';
import 'package:app_android/src/rust/api/app_api.dart';
import 'package:app_android/state/beside_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const locksChannel = MethodChannel('com.beside.app/network_locks');
  final List<MethodCall> channelCalls = [];
  bool multicastHeld = false;

  setUp(() {
    channelCalls.clear();
    multicastHeld = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(locksChannel, (MethodCall call) async {
      channelCalls.add(call);
      switch (call.method) {
        case 'acquireMulticast':
          multicastHeld = true;
          return true;
        case 'releaseMulticast':
          multicastHeld = false;
          return false;
        case 'isMulticastHeld':
          return multicastHeld;
        default:
          return true;
      }
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(locksChannel, null);
  });

  group('Android Offline Wi-Fi Reconnect & Discovery Recovery Tests', () {
    test('Platform network change when listener is offline schedules offline listener recovery timer', () async {
      final state = TestableRecoveryBesideState();
      state.configureStartupStateForTesting(
        initialized: true,
        startWithWindows: false,
        startupConsentAsked: true,
        isListening: false,
      );

      expect(state.isListening, isFalse);
      expect(state.offlineListenerRecoveryTimerActiveForTesting, isFalse);

      await state.triggerPlatformNetworkChangeForTesting('available');

      expect(state.offlineListenerRecoveryTimerActiveForTesting, isTrue);
      state.dispose();
    });

    test('Offline listener recovery runs rebind when DHCP completes and cancels recovery timer', () async {
      final state = TestableRecoveryBesideState();
      state.configureStartupStateForTesting(
        initialized: true,
        startWithWindows: false,
        startupConsentAsked: true,
        isListening: false,
      );

      bool rebindExecuted = false;
      bool isDhcpComplete = false;
      state.setBindingStaleCheckerForTesting(() async => isDhcpComplete);
      state.setRebindExecutorForTesting(() async {
        rebindExecuted = true;
        state.setListeningForTesting(true);
      });

      // When network connects, DHCP is not yet complete (isDhcpComplete == false)
      await state.triggerPlatformNetworkChangeForTesting('available');
      expect(rebindExecuted, isFalse);
      expect(state.offlineListenerRecoveryTimerActiveForTesting, isTrue);

      // Now DHCP finishes
      isDhcpComplete = true;

      // Wait for the recovery timer (first attempt is 350ms)
      await Future.delayed(const Duration(milliseconds: 450));

      expect(rebindExecuted, isTrue);
      expect(state.isListening, isTrue);
      expect(state.offlineListenerRecoveryTimerActiveForTesting, isFalse);
      expect(state.refreshCallCount, greaterThanOrEqualTo(1));
      state.dispose();
    });

    test('Discovery peerFound event triggers immediate rebind if listener is not active', () async {
      final state = TestableRecoveryBesideState();
      state.configureStartupStateForTesting(
        initialized: true,
        startWithWindows: false,
        startupConsentAsked: true,
        isListening: false,
      );

      bool rebindExecuted = false;
      state.setBindingStaleCheckerForTesting(() async => true);
      state.setRebindExecutorForTesting(() async {
        rebindExecuted = true;
        state.setListeningForTesting(true);
      });

      const peerFp = '1122334455667788112233445566778811223344556677881122334455667788';
      state.applyDiscoveryEventForTesting(
        const DiscoveryEvent(
          eventType: DiscoveryEventType.peerFound,
          peer: DiscoveredPeerCard(
            instanceName: 'beside-windows._beside._tcp.local.',
            deviceName: 'Windows PC',
            addresses: ['192.168.43.10'],
            port: 61734,
            pairingOpen: false,
            isTrusted: true,
            fingerprint: peerFp,
            deviceType: 'pc',
            endpoints: ['192.168.43.10:61734'],
          ),
        ),
      );

      // Yield event loop for unawaited future
      await Future.delayed(const Duration(milliseconds: 50));

      expect(rebindExecuted, isTrue);
      expect(state.isListening, isTrue);
      state.dispose();
    });

    test('Stopping discovery does NOT release MulticastLock if listener is active', () async {
      final state = TestableRecoveryBesideState();
      state.configureStartupStateForTesting(
        initialized: true,
        startWithWindows: false,
        startupConsentAsked: true,
        isListening: true,
      );

      await NetworkLocksService.acquireMulticast();
      expect(await NetworkLocksService.isMulticastHeld(), isTrue);

      // Calling stopDiscovery while listener is running must NOT release MulticastLock
      await state.stopDiscovery();

      expect(await NetworkLocksService.isMulticastHeld(), isTrue);

      // Only when listener is also stopped should MulticastLock be released
      await state.stopListener();
      expect(await NetworkLocksService.isMulticastHeld(), isFalse);
      state.dispose();
    });
  });
}

class TestableRecoveryBesideState extends BesideState {
  int refreshCallCount = 0;

  @override
  Future<void> refreshDiscovery() async {
    refreshCallCount++;
  }
}
