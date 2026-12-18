import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app_android/platform/network_locks.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('com.beside.app/network_locks');
  final List<MethodCall> log = [];
  bool multicastHeld = false;
  bool transferLocksHeld = false;
  bool backgroundVisibility = false;

  setUp(() {
    log.clear();
    multicastHeld = false;
    transferLocksHeld = false;
    backgroundVisibility = false;

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async {
      log.add(call);
      switch (call.method) {
        case 'acquireMulticast':
          multicastHeld = true;
          return true;
        case 'releaseMulticast':
          multicastHeld = false;
          return false;
        case 'isMulticastHeld':
          return multicastHeld;
        case 'acquireTransferLocks':
          transferLocksHeld = true;
          return true;
        case 'releaseTransferLocks':
          transferLocksHeld = false;
          return false;
        case 'areTransferLocksHeld':
          return transferLocksHeld;
        case 'releaseAll':
          multicastHeld = false;
          transferLocksHeld = false;
          return true;
        case 'setBackgroundVisibility':
          backgroundVisibility = call.arguments['enabled'] as bool? ?? false;
          return backgroundVisibility;
        default:
          return null;
      }
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('NetworkLocksService lifecycle and idempotency test', () async {
    // 1. Initial state
    expect(await NetworkLocksService.isMulticastHeld(), isFalse);
    expect(await NetworkLocksService.areTransferLocksHeld(), isFalse);

    // 2. Acquire transfer locks
    expect(await NetworkLocksService.acquireTransferLocks(), isTrue);
    expect(await NetworkLocksService.areTransferLocksHeld(), isTrue);

    // 3. Idempotent acquire
    expect(await NetworkLocksService.acquireTransferLocks(), isTrue);
    expect(await NetworkLocksService.areTransferLocksHeld(), isTrue);

    // 4. Release transfer locks
    expect(await NetworkLocksService.releaseTransferLocks(), isFalse);
    expect(await NetworkLocksService.areTransferLocksHeld(), isFalse);

    // 5. Idempotent release
    expect(await NetworkLocksService.releaseTransferLocks(), isFalse);
    expect(await NetworkLocksService.areTransferLocksHeld(), isFalse);

    // 6. Multicast lock lifecycle
    expect(await NetworkLocksService.acquireMulticast(), isTrue);
    expect(await NetworkLocksService.isMulticastHeld(), isTrue);
    expect(await NetworkLocksService.releaseMulticast(), isFalse);
    expect(await NetworkLocksService.isMulticastHeld(), isFalse);

    // 7. Release all
    await NetworkLocksService.acquireMulticast();
    await NetworkLocksService.acquireTransferLocks();
    expect(await NetworkLocksService.isMulticastHeld(), isTrue);
    expect(await NetworkLocksService.areTransferLocksHeld(), isTrue);

    await NetworkLocksService.releaseAll();
    expect(await NetworkLocksService.isMulticastHeld(), isFalse);
    expect(await NetworkLocksService.areTransferLocksHeld(), isFalse);

    // 8. Background visibility toggle
    expect(await NetworkLocksService.setBackgroundVisibility(true), isTrue);
    expect(backgroundVisibility, isTrue);
    expect(await NetworkLocksService.setBackgroundVisibility(false), isFalse);
    expect(backgroundVisibility, isFalse);
  });
}
