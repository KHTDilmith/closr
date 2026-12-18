import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app_android/platform/foreground_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('com.beside.app/foreground_service');
  final List<MethodCall> methodCalls = [];

  setUp(() {
    methodCalls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async {
      methodCalls.add(call);
      switch (call.method) {
        case 'startTransfer':
        case 'updateProgress':
        case 'stopTransfer':
        case 'showIncomingPrompt':
        case 'dismissIncomingPrompt':
          return true;
        default:
          return null;
      }
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('ForegroundTransferService start, progress, and stop lifecycle', () async {
    expect(
      await ForegroundTransferService.startTransfer(
        fileName: 'test.iso',
        direction: 'Sending',
        totalBytes: 1048576,
      ),
      isTrue,
    );

    expect(
      await ForegroundTransferService.updateProgress(
        fileName: 'test.iso',
        bytesTransferred: 524288,
        totalBytes: 1048576,
        speedMbps: 12.5,
        isSluggish: false,
      ),
      isTrue,
    );

    expect(await ForegroundTransferService.stopTransfer(), isTrue);

    expect(methodCalls.map((c) => c.method).toList(), [
      'startTransfer',
      'updateProgress',
      'stopTransfer',
    ]);
  });

  test('Incoming transfer notification preserves complete security context (R5-compliant)', () async {
    const transferId = 'tx-1234';
    const senderName = 'Alice Laptop';
    const fingerprint = 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855';
    const isVerified = true;
    const fileName = 'presentation.pdf';
    const fileSize = 2097152;

    expect(
      await ForegroundTransferService.showIncomingPrompt(
        transferId: transferId,
        senderName: senderName,
        fingerprint: fingerprint,
        isVerified: isVerified,
        fileName: fileName,
        fileSize: fileSize,
      ),
      isTrue,
    );

    final showCall = methodCalls.firstWhere((c) => c.method == 'showIncomingPrompt');
    expect(showCall.arguments['transferId'], equals(transferId));
    expect(showCall.arguments['senderName'], equals(senderName));
    expect(showCall.arguments['fingerprint'], equals(fingerprint));
    expect(showCall.arguments['isVerified'], isTrue);
    expect(showCall.arguments['fileName'], equals(fileName));
    expect(showCall.arguments['fileSize'], equals(fileSize));
  });

  test('Incoming notification action dispatches decision callback to Flutter', () async {
    String? capturedTransferId;
    bool? capturedDecision;

    ForegroundTransferService.initialize((transferId, decision) {
      capturedTransferId = transferId;
      capturedDecision = decision;
    });

    // Simulate native platform sending accept action from notification button
    final ByteData acceptMessage = const StandardMethodCodec().encodeMethodCall(
      const MethodCall('onIncomingDecision', {
        'transferId': 'transfer-abc',
        'decision': true,
      }),
    );

    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage('com.beside.app/foreground_service', acceptMessage, (data) {});

    expect(capturedTransferId, equals('transfer-abc'));
    expect(capturedDecision, isTrue);

    // Simulate native platform sending decline action
    final ByteData declineMessage = const StandardMethodCodec().encodeMethodCall(
      const MethodCall('onIncomingDecision', {
        'transferId': 'transfer-xyz',
        'decision': false,
      }),
    );

    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage('com.beside.app/foreground_service', declineMessage, (data) {});

    expect(capturedTransferId, equals('transfer-xyz'));
    expect(capturedDecision, isFalse);
  });
}
