import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app_android/platform/multicast_lock.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('com.beside.app/multicast_lock');
  final List<String> methodCalls = [];
  bool lockHeld = false;

  setUp(() {
    methodCalls.clear();
    lockHeld = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async {
      methodCalls.add(call.method);
      switch (call.method) {
        case 'acquire':
          lockHeld = true;
          return lockHeld;
        case 'release':
          lockHeld = false;
          return lockHeld;
        case 'isHeld':
          return lockHeld;
        default:
          return null;
      }
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('MulticastLockService runs safely and does not throw', () async {
    final acquired = await MulticastLockService.acquire();
    expect(acquired, isTrue);

    final released = await MulticastLockService.release();
    expect(released, isFalse);
  });
}
