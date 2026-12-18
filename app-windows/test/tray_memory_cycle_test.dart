import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app_windows/models/chat_message.dart';
import 'package:app_windows/models/history_item.dart';
import 'package:app_windows/screens/home_screen.dart';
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
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(windowChannel, null);
  });

  group('Step 5: Tray Hide & Restore Memory Cycle Verification', () {
    testWidgets('Chat and history remain 100% intact after a hide/show cycle', (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final state = BesideState();
      state.setDeviceInfoForTesting(
        const AppDeviceInfo(
          deviceName: 'Test Windows PC',
          fingerprint: '11223344556677889900aabbccddeeff11223344556677889900aabbccddeeff',
        ),
      );

      // Seed chat messages
      final msg1 = ChatMessage(
        id: 'msg-1',
        conversationFingerprint: 'sender-fp-1',
        senderFingerprint: 'sender-fp-1',
        senderName: 'Laptop One',
        isOutgoing: false,
        type: ChatMessageType.text,
        text: 'Hello before tray hide',
        status: ChatMessageStatus.delivered,
        timestamp: DateTime.now().subtract(const Duration(minutes: 5)),
      );
      final msg2 = ChatMessage(
        id: 'msg-2',
        conversationFingerprint: 'sender-fp-1',
        senderFingerprint: 'local-fp',
        senderName: 'My PC',
        isOutgoing: true,
        type: ChatMessageType.text,
        text: 'Reply before tray hide',
        status: ChatMessageStatus.delivered,
        timestamp: DateTime.now().subtract(const Duration(minutes: 4)),
      );
      state.addChatMessage(msg1);
      state.addChatMessage(msg2);

      // Seed history items
      final hist1 = BesideHistoryItem(
        id: 'hist-1',
        title: 'photo.jpg',
        peerName: 'Laptop One',
        peerFingerprint: 'sender-fp-1',
        totalBytes: 1048576,
        type: HistoryType.file,
        isOutgoing: false,
        isSuccess: true,
        timestamp: DateTime.now().subtract(const Duration(minutes: 10)),
      );
      state.addHistoryItemForTesting(hist1);

      // Verify baseline before hide
      expect(state.getChatMessages('sender-fp-1').length, equals(2));
      expect(state.getChatMessages('sender-fp-1')[0].text, equals('Hello before tray hide'));
      expect(state.getChatMessages('sender-fp-1')[1].text, equals('Reply before tray hide'));
      expect(state.history.length, equals(1));
      expect(state.history[0].title, equals('photo.jpg'));

      // Mount HomeScreen
      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(state: state),
        ),
      );
      await tester.pump();

      // Simulate native tray event: windowHiddenToTray
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
        'com.beside.app/window',
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('onTrayAction', {'action': 'windowHiddenToTray'}),
        ),
        (ByteData? data) {},
      );
      await tester.pump();

      // ImageCache should be cleared
      expect(PaintingBinding.instance.imageCache.currentSize, equals(0));

      // Receive a new message while hidden in the tray
      final msgWhileHidden = ChatMessage(
        id: 'msg-3',
        conversationFingerprint: 'sender-fp-1',
        senderFingerprint: 'sender-fp-1',
        senderName: 'Laptop One',
        isOutgoing: false,
        type: ChatMessageType.text,
        text: 'Received while app in tray',
        status: ChatMessageStatus.delivered,
        timestamp: DateTime.now(),
      );
      state.addChatMessage(msgWhileHidden);

      // Also complete a transfer while hidden
      final histWhileHidden = BesideHistoryItem(
        id: 'hist-2',
        title: 'document.pdf',
        peerName: 'Laptop One',
        peerFingerprint: 'sender-fp-1',
        totalBytes: 2048576,
        type: HistoryType.file,
        isOutgoing: false,
        isSuccess: true,
        timestamp: DateTime.now(),
      );
      state.addHistoryItemForTesting(histWhileHidden);

      // While hidden, state notifications do not trigger setState(),
      // so neither the new history item nor the chat message are rendered in the visible UI yet.
      state.notifyListeners();
      await tester.pump();
      expect(find.text('document.pdf'), findsNothing);

      // Simulate restoring the window from the tray: windowShown
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
        'com.beside.app/window',
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('onTrayAction', {'action': 'windowShown'}),
        ),
        (ByteData? data) {},
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // 1. Verify the incoming history item now appears in the UI on HomeScreen
      expect(find.text('document.pdf'), findsOneWidget);

      // 2. Open ConversationsScreen from the AppBar and verify the incoming message preview appears in the UI
      await tester.tap(find.byKey(const Key('appbar_chat_button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Received while app in tray'), findsOneWidget);
    });
  });
}
