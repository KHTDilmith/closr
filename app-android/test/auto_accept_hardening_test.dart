import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app_android/src/rust/api/app_api.dart' as rust_api;
import 'package:app_android/state/beside_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const windowChannel = MethodChannel('com.beside.app/window');
  const fgsChannel = MethodChannel('com.beside.app/foreground_service');
  final List<MethodCall> windowCalls = [];

  setUp(() {
    windowCalls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(windowChannel, (call) async {
      windowCalls.add(call);
      return true;
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(fgsChannel, (call) async {
      return true;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(windowChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(fgsChannel, null);
  });

  testWidgets(
    'Auto-accept defaults to OFF, requires Pro, never auto-accepts unpaired devices, and shows completion toast for paired devices',
    (tester) async {
      final state = BesideState();

      // 1. Default state: autoAcceptTrusted is OFF
      expect(state.autoAcceptTrusted, isFalse);

      // 2. Attempting to enable auto-accept on Free tier is rejected
      await state.setAutoAcceptTrusted(true);
      expect(state.autoAcceptTrusted, isFalse);

      // 3. Unlock Pro and register one trusted peer ('fp-paired-phone')
      state.setLicenseInfoForTesting(
        const rust_api.AppLicenseInfo(
          isPro: true,
          licenseId: 'BESIDE-PRO-TEST',
        ),
      );
      state.setTrustedPeersForTesting([
        rust_api.TrustedPeer(
          fingerprint: 'fp-paired-phone',
          deviceName: 'Phone',
          pairedAt: BigInt.from(1700000000),
        ),
      ]);
      await state.setAutoAcceptTrusted(true);
      expect(state.autoAcceptTrusted, isTrue);

      // 4. Unpaired device ('fp-stranger', isTrusted: false) -> NEVER auto-accepted
      // even if autoAccepted field were true
      windowCalls.clear();
      final strangerEvent = rust_api.ListenerEvent(
        eventType: rust_api.ListenerEventType.incomingTransfer,
        transferId: 'tx-stranger',
        peerDeviceName: 'Stranger Laptop',
        peerFingerprint: 'fp-stranger',
        fileName: 'suspicious.exe',
        fileSize: BigInt.from(4096),
        isTrusted: false,
        autoAccepted: true,
        isBatch: false,
      );
      expect(state.shouldAutoAcceptIncomingEvent(strangerEvent), isFalse);
      await state.handleIncomingTransferEvent(strangerEvent);

      // Must be queued for interactive confirmation, not auto-accepted
      expect(state.pendingIncomingTransfers.length, equals(1));
      expect(state.pendingIncomingTransfers.first.transferId, equals('tx-stranger'));
      expect(state.activeJob, isNull);
      expect(
        windowCalls.any((c) => c.method == 'showIncomingTransferToast'),
        isTrue,
      );

      // Clear the stranger request by declining
      await state.confirmIncomingTransfer('tx-stranger', false);
      expect(state.pendingIncomingTransfers, isEmpty);

      // 5. Revoked/unlisted fingerprint ('fp-revoked') even with isTrusted=true -> NEVER auto-accepted
      final revokedEvent = rust_api.ListenerEvent(
        eventType: rust_api.ListenerEventType.incomingTransfer,
        transferId: 'tx-revoked',
        peerDeviceName: 'Old Tablet',
        peerFingerprint: 'fp-revoked',
        fileName: 'notes.txt',
        fileSize: BigInt.from(512),
        isTrusted: true,
        autoAccepted: true,
        isBatch: false,
      );
      expect(state.shouldAutoAcceptIncomingEvent(revokedEvent), isFalse);

      // 6. Paired device ('fp-paired-phone') with Auto-accept ON -> receives immediately without prompting
      windowCalls.clear();
      final pairedBatchEvent = rust_api.ListenerEvent(
        eventType: rust_api.ListenerEventType.incomingTransfer,
        transferId: 'tx-paired-batch',
        peerDeviceName: 'Phone',
        peerFingerprint: 'fp-paired-phone',
        fileName: 'IMG_001.jpg',
        fileSize: BigInt.from(3145728),
        isTrusted: true,
        autoAccepted: true,
        isBatch: true,
        batchTotalFiles: 3,
      );
      expect(state.shouldAutoAcceptIncomingEvent(pairedBatchEvent), isTrue);
      await state.handleIncomingTransferEvent(pairedBatchEvent);

      // Did NOT prompt or enqueue
      expect(state.pendingIncomingTransfers, isEmpty);
      expect(
        windowCalls.any((c) => c.method == 'showIncomingTransferToast'),
        isFalse,
      );
      // Started receiving immediately
      expect(state.activeJob, isNotNull);
      expect(state.activeJob!.id, equals('tx-paired-batch'));
      expect(state.activeJob!.direction, equals(TransferDirection.receiving));

      // 7. When the auto-accepted transfer completes, shows completion toast ("Received 3 files from Phone")
      windowCalls.clear();
      await state.handleTransferCompletedEvent(
        rust_api.ListenerEvent(
          eventType: rust_api.ListenerEventType.transferCompleted,
          transferId: 'tx-paired-batch',
          peerDeviceName: 'Phone',
          peerFingerprint: 'fp-paired-phone',
          fileName: 'IMG_001.jpg',
          fileSize: BigInt.from(3145728),
          isTrusted: true,
          isBatch: true,
          batchTotalFiles: 3,
          savedPath: r'C:\Users\Test\Downloads\Closr\IMG_001.jpg',
          success: true,
        ),
        autoDismissDelay: const Duration(milliseconds: 50),
      );

      expect(
        windowCalls.any((c) =>
            c.method == 'showCompletionToast' &&
            (c.arguments as Map)['transferId'] == 'tx-paired-batch' &&
            (c.arguments as Map)['title'] == 'Received from Phone' &&
            (c.arguments as Map)['body'] == 'Received 3 files from Phone' &&
            (c.arguments as Map)['isDirectory'] == true),
        isTrue,
      );

      await tester.pump(const Duration(milliseconds: 100));
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
}
