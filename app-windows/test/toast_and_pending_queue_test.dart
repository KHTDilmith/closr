import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app_windows/screens/home_screen.dart';
import 'package:app_windows/screens/receive_dialog.dart';
import 'package:app_windows/screens/settings_sheet.dart';
import 'package:app_windows/src/rust/api/app_api.dart' as rust_api;
import 'package:app_windows/state/beside_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const windowChannel = MethodChannel('com.beside.app/window');
  const fgsChannel = MethodChannel('com.beside.app/foreground_service');
  final List<MethodCall> windowCalls = [];
  String? lastClipboardText;

  setUp(() {
    windowCalls.clear();
    lastClipboardText = null;

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(windowChannel, (call) async {
      windowCalls.add(call);
      switch (call.method) {
        case 'isWindowVisible':
          return true;
        case 'getStartWithWindows':
          return false;
        case 'setStartWithWindows':
          return true;
        default:
          return true;
      }
    });

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(fgsChannel, (call) async {
      return true;
    });

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        final args = call.arguments as Map?;
        lastClipboardText = args?['text']?.toString();
      } else if (call.method == 'Clipboard.getData') {
        return <String, dynamic>{'text': lastClipboardText};
      }
      return null;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(windowChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(fgsChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  test('Text message settings default to privacy ON and sanitize/hide previews properly', () async {
    final state = BesideState();
    expect(state.autoCopyReceivedText, isFalse);
    expect(state.hideMessagePreviews, isTrue);

    // Control characters stripped and newlines collapsed
    final raw = 'Line 1\n\nLine 2\twith\x00\x07\x1b control chars';
    expect(
      BesideState.sanitizeTextPreview(raw, maxChars: 60),
      equals('Line 1 Line 2 with control chars'),
    );

    // Truncates at 60 chars
    final longText = 'X' * 85;
    final truncated = BesideState.sanitizeTextPreview(longText, maxChars: 60);
    expect(truncated, equals('${'X' * 60}...'));

    final textEvent = rust_api.ListenerEvent(
      eventType: rust_api.ListenerEventType.incomingTransfer,
      transferId: 'txt-1',
      peerDeviceName: 'Pixel 9',
      peerFingerprint: 'fp-1',
      fileName: 'Direct Message',
      fileSize: BigInt.from(42),
      message: 'Secret OTP code: 123456\nDo not share',
      isTrusted: true,
      isBatch: false,
    );

    // With hideMessagePreviews ON (default for new installs): hides preview and shows character count only
    expect(
      state.formatIncomingToastBody(textEvent),
      equals('New text message (42 chars)'),
    );
    expect(
      state.formatCompletionToastBody(
        event: textEvent,
        isText: true,
        messageContent: 'Secret OTP code: 123456\nDo not share',
      ),
      equals('New text message (36 chars)'),
    );

    // With hideMessagePreviews OFF: shows single-line sanitized preview
    await state.setHideMessagePreviews(false);
    expect(state.hideMessagePreviews, isFalse);
    expect(
      state.formatIncomingToastBody(textEvent),
      equals('Secret OTP code: 123456 Do not share'),
    );
    expect(
      state.formatCompletionToastBody(
        event: textEvent,
        isText: true,
        messageContent: 'Secret OTP code: 123456\nDo not share',
      ),
      equals('Secret OTP code: 123456 Do not share'),
    );

    // Re-enable hideMessagePreviews: hides preview again
    await state.setHideMessagePreviews(true);
    expect(state.hideMessagePreviews, isTrue);
    expect(
      state.formatIncomingToastBody(textEvent),
      equals('New text message (42 chars)'),
    );
    expect(
      state.formatCompletionToastBody(
        event: textEvent,
        isText: true,
        messageContent: 'Secret OTP code: 123456',
      ),
      equals('New text message (23 chars)'),
    );
  });

  testWidgets(
    'Pending transfer queue shows toast, coalesces burst requests, handles background Accept/Decline/Copy, and expires unanswered requests',
    (tester) async {
      final state = BesideState();

      final req1 = rust_api.ListenerEvent(
        eventType: rust_api.ListenerEventType.incomingTransfer,
        transferId: 'req-1',
        peerDeviceName: 'Galaxy S24',
        peerFingerprint: 'fp-s24',
        fileName: 'report.pdf',
        fileSize: BigInt.from(2097152), // 2.0 MB
        isTrusted: true,
        isBatch: false,
      );

      await state.enqueueIncomingTransferRequest(
        req1,
        expiry: const Duration(milliseconds: 200),
      );

      expect(state.pendingIncomingTransfers.length, equals(1));
      expect(state.activeIncomingTransfer?.transferId, equals('req-1'));
      expect(
        windowCalls.any((c) =>
            c.method == 'showIncomingTransferToast' &&
            (c.arguments as Map)['transferId'] == 'req-1' &&
            (c.arguments as Map)['title'] == 'Incoming from Galaxy S24' &&
            (c.arguments as Map)['body'] == 'report.pdf (2.0 MB)'),
        isTrue,
      );

      // Enqueue a second simultaneous request -> coalesces into summary toast (anti-spam)
      final req2 = rust_api.ListenerEvent(
        eventType: rust_api.ListenerEventType.incomingTransfer,
        transferId: 'req-2',
        peerDeviceName: 'Tablet Pro',
        peerFingerprint: 'fp-tab',
        fileName: 'photo_1.jpg',
        fileSize: BigInt.from(5242880),
        isTrusted: true,
        isBatch: true,
        batchTotalFiles: 3,
      );

      await state.enqueueIncomingTransferRequest(
        req2,
        expiry: const Duration(milliseconds: 150),
      );

      expect(state.pendingIncomingTransfers.length, equals(2));
      expect(
        windowCalls.any((c) =>
            c.method == 'showPendingSummaryToast' &&
            (c.arguments as Map)['pendingCount'] == 2 &&
            (c.arguments as Map)['latestSender'] == 'Tablet Pro'),
        isTrue,
      );

      // Accept req-1 via background toast action (without opening window)
      windowCalls.clear();
      await state.handleToastAction({
        'action': 'accept',
        'transferId': 'req-1',
      });

      expect(state.pendingIncomingTransfers.length, equals(1));
      expect(state.activeIncomingTransfer?.transferId, equals('req-2'));
      expect(state.activeJob, isNotNull);
      expect(state.activeJob!.id, equals('req-1'));
      expect(
        windowCalls.any((c) =>
            c.method == 'dismissToast' &&
            (c.arguments as Map)['tag'] == 'rx_req-1'),
        isTrue,
      );
      // Window was NOT forced open by background accept
      expect(windowCalls.any((c) => c.method == 'showWindow'), isFalse);

      // Let req-2 expire after 150ms -> moves to expiredIncomingTransfers
      await tester.pump(const Duration(milliseconds: 220));
      expect(state.pendingIncomingTransfers, isEmpty);
      expect(state.expiredIncomingTransfers.length, equals(1));
      expect(state.expiredIncomingTransfers.first.transferId, equals('req-2'));

      // Copy action from toast copies cached text message to clipboard
      state.cacheReceivedTextForTesting('txt-99', 'Copied from Windows toast!');
      await state.handleToastAction({
        'action': 'copy',
        'transferId': 'txt-99',
      });
      expect(lastClipboardText, equals('Copied from Windows toast!'));
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'SettingsSheet Transfers tab exposes Auto-copy text and Hide message previews switches',
    (tester) async {
      final state = BesideState();
      state.setDeviceInfoForTesting(
        const rust_api.AppDeviceInfo(
          deviceName: 'Test PC',
          fingerprint: 'ABCD1234',
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SettingsSheet(
              state: state,
              initialTab: 1,
              isInline: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final autoCopyFinder = find.byKey(const Key('auto_copy_text_switch'));
      final hidePreviewFinder = find.byKey(const Key('hide_message_previews_switch'));
      expect(autoCopyFinder, findsOneWidget);
      expect(hidePreviewFinder, findsOneWidget);

      await tester.ensureVisible(autoCopyFinder);
      await tester.tap(autoCopyFinder);
      await tester.pumpAndSettle();
      expect(state.autoCopyReceivedText, isTrue);

      await tester.ensureVisible(hidePreviewFinder);
      await tester.tap(hidePreviewFinder);
      await tester.pumpAndSettle();
      expect(state.hideMessagePreviews, isFalse);

      await tester.tap(hidePreviewFinder);
      await tester.pumpAndSettle();
      expect(state.hideMessagePreviews, isTrue);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'HomeScreen displays Pending / Missed Transfer Requests card when requests expire',
    (tester) async {
      final state = BesideState();
      state.setDeviceInfoForTesting(
        const rust_api.AppDeviceInfo(
          deviceName: 'Test PC',
          fingerprint: 'ABCD1234',
        ),
      );
      state.configureStartupStateForTesting(
        initialized: true,
        startWithWindows: true,
        startupConsentAsked: true,
      );

      final req = rust_api.ListenerEvent(
        eventType: rust_api.ListenerEventType.incomingTransfer,
        transferId: 'req-missed',
        peerDeviceName: 'Office Laptop',
        peerFingerprint: 'fp-office',
        fileName: 'slides.pptx',
        fileSize: BigInt.from(1048576),
        isTrusted: true,
        isBatch: false,
      );
      await state.enqueueIncomingTransferRequest(
        req,
        expiry: const Duration(milliseconds: 50),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(state.expiredIncomingTransfers.length, equals(1));

      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(state: state),
        ),
      );
      await tester.pump();

      expect(find.byKey(const Key('pending_requests_card')), findsOneWidget);
      expect(find.textContaining('Missed Transfer Requests (1)'), findsOneWidget);

      await tester.tap(find.byKey(const Key('clear_expired_requests_button')));
      await tester.pump();
      expect(state.expiredIncomingTransfers, isEmpty);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'ReceiveDialog stays on Transfer Complete after activeJob auto-dismisses and closes when Open folder is clicked in toast',
    (tester) async {
      final state = BesideState();
      final incoming = rust_api.ListenerEvent(
        eventType: rust_api.ListenerEventType.incomingTransfer,
        transferId: 'bug1-tid',
        peerDeviceName: 'Android Phone',
        peerFingerprint: 'fp-android',
        fileName: 'photo.jpg',
        fileSize: BigInt.from(146022), // 142.6 KB
        isTrusted: true,
        isBatch: false,
      );
      await state.enqueueIncomingTransferRequest(incoming);

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () => ReceiveDialog.show(context, state, incoming),
                  child: const Text('Show Receive Dialog'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Show Receive Dialog'));
      await tester.pumpAndSettle();
      expect(find.text('Incoming File Transfer'), findsOneWidget);

      // User accepts inside dialog
      await tester.tap(find.text('Accept File'));
      await tester.pump();
      expect(find.text('Receiving Files'), findsOneWidget);

      // Transfer completes and schedules activeJob auto-dismiss in 100ms
      state.simulateIncomingTransferCompletedForTesting(
        transferId: 'bug1-tid',
        totalBytes: 146022,
        autoDismissDelay: const Duration(milliseconds: 100),
      );
      await tester.pump();
      expect(find.text('Transfer Complete'), findsOneWidget);
      expect(find.text('Done'), findsOneWidget);

      // Wait for activeJob to auto-dismiss (becomes null)
      await tester.pump(const Duration(milliseconds: 200));
      expect(state.activeJob, isNull);

      // Dialog must NOT revert to "Receiving Files 0%"!
      expect(find.text('Transfer Complete'), findsOneWidget);
      expect(find.text('Receiving Files'), findsNothing);
      expect(find.text('0%'), findsNothing);

      // Now user clicks "Open folder" on the Windows completion notification
      await state.handleToastAction({
        'action': 'open_folder',
        'transferId': 'bug1-tid',
        'path': '',
      });
      await tester.pumpAndSettle();

      // The completion dialog closes automatically
      expect(find.text('Transfer Complete'), findsNothing);
      expect(find.text('Receiving Files'), findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'Accepting and completing a transfer via toast while hidden in system tray never shows stale Accept/Decline popup when reopening from tray',
    (tester) async {
      final state = BesideState();
      state.setDeviceInfoForTesting(
        const rust_api.AppDeviceInfo(
          deviceName: 'Test PC',
          fingerprint: 'ABCD1234',
        ),
      );
      state.configureStartupStateForTesting(
        initialized: true,
        startWithWindows: true,
        startupConsentAsked: true,
        trayHintShown: true,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(state: state),
        ),
      );
      await tester.pump();

      Future<void> sendTrayEvent(String action) async {
        const codec = StandardMethodCodec();
        final data = codec.encodeMethodCall(
          MethodCall('onTrayAction', <String, dynamic>{'action': action}),
        );
        await TestDefaultBinaryMessengerBinding
            .instance.defaultBinaryMessenger
            .handlePlatformMessage('com.beside.app/window', data, (_) {});
      }

      // 1. Hide window to system tray
      await sendTrayEvent('windowHiddenToTray');
      await tester.pump();

      // 2. Incoming transfer arrives while app is in system tray
      final incoming = rust_api.ListenerEvent(
        eventType: rust_api.ListenerEventType.incomingTransfer,
        transferId: 'bug2-tid',
        peerDeviceName: 'Android Phone',
        peerFingerprint: 'fp-android',
        fileName: 'document.pdf',
        fileSize: BigInt.from(146022),
        isTrusted: true,
        isBatch: false,
      );
      await state.enqueueIncomingTransferRequest(incoming);
      await tester.pump();

      // 3. User presses Accept in Windows toast notification
      await state.handleToastAction({
        'action': 'accept',
        'transferId': 'bug2-tid',
      });
      await tester.pump();

      // 4. Transfer completes and user presses Open folder in Windows toast
      state.simulateIncomingTransferCompletedForTesting(
        transferId: 'bug2-tid',
        totalBytes: 146022,
        autoDismissDelay: const Duration(milliseconds: 50),
      );
      await state.handleToastAction({
        'action': 'open_folder',
        'transferId': 'bug2-tid',
        'path': '',
      });
      await tester.pump(const Duration(milliseconds: 100));

      // 5. User opens the app from the system tray
      await sendTrayEvent('open');
      await tester.pumpAndSettle();

      // Neither the Accept/Decline dialog nor the Receiving Files dialog should appear!
      expect(find.text('Incoming File Transfer'), findsNothing);
      expect(find.text('Receiving Files'), findsNothing);
      expect(find.text('Accept File'), findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
}
