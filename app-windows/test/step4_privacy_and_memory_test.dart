import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app_windows/models/chat_message.dart';
import 'package:app_windows/models/history_item.dart';
import 'package:app_windows/screens/chat_screen.dart';
import 'package:app_windows/screens/history_sheet.dart';
import 'package:app_windows/state/beside_state.dart';
import 'package:app_windows/src/rust/api/app_api.dart' as rust_api;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('step4_test_windows_');
  });

  tearDown(() async {
    try {
      if (tempDir.existsSync()) {
        await tempDir.delete(recursive: true);
      }
    } catch (_) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      try {
        if (tempDir.existsSync()) {
          await tempDir.delete(recursive: true);
        }
      } catch (_) {}
    }
  });

  group('Step 4 Privacy and Memory Verification (Windows)', () {
    test('hideMessagePreviews is TRUE for new installs and preserves existing user choices', () async {
      // 1. Fresh install (no settings.json)
      final freshState = BesideState();
      await freshState.reloadSettingsForTesting(tempDir.path);
      expect(freshState.hideMessagePreviews, isTrue,
          reason: 'Fresh install without settings.json must default hideMessagePreviews to true');

      // 2. Existing user explicitly set hideMessagePreviews to false
      final settingsFile = File('${tempDir.path}/settings.json');
      await settingsFile.writeAsString(jsonEncode({
        'hideMessagePreviews': false,
        'deviceName': 'ExistingDevice',
      }));

      final existingFalseState = BesideState();
      await existingFalseState.reloadSettingsForTesting(tempDir.path);
      expect(existingFalseState.hideMessagePreviews, isFalse,
          reason: 'Existing user with hideMessagePreviews=false must be preserved');

      // 3. Existing user explicitly set hideMessagePreviews to true
      await settingsFile.writeAsString(jsonEncode({
        'hideMessagePreviews': true,
        'deviceName': 'ExistingDevice',
      }));

      final existingTrueState = BesideState();
      await existingTrueState.reloadSettingsForTesting(tempDir.path);
      expect(existingTrueState.hideMessagePreviews, isTrue,
          reason: 'Existing user with hideMessagePreviews=true must be preserved');
    });

    testWidgets('HistorySheet renders with ListView.builder preserving date grouping', (tester) async {
      tester.view.physicalSize = const Size(800, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final state = BesideState();
      final now = DateTime.now();
      final yesterday = now.subtract(const Duration(days: 1));

      final todayItem = BesideHistoryItem(
        id: 'hist_today_1',
        type: HistoryType.file,
        isOutgoing: false,
        peerName: 'Workstation',
        peerFingerprint: 'fp_work',
        title: 'photo_today.jpg',
        filePath: '/downloads/photo_today.jpg',
        totalBytes: 1024,
        isSuccess: true,
        timestamp: now,
      );

      final yesterdayItem = BesideHistoryItem(
        id: 'hist_yesterday_1',
        type: HistoryType.file,
        isOutgoing: true,
        peerName: 'Tablet',
        peerFingerprint: 'fp_tablet',
        title: 'notes_yesterday.txt',
        filePath: '/downloads/notes_yesterday.txt',
        totalBytes: 2048,
        isSuccess: true,
        timestamp: yesterday,
      );

      state.addHistoryItem(todayItem);
      state.addHistoryItem(yesterdayItem);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HistorySheet(state: state, isInline: true),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Verify ListView exists
      expect(find.byType(ListView), findsOneWidget);

      // Verify date group headers are rendered (uppercase)
      expect(find.text('TODAY'), findsOneWidget);
      expect(find.text('YESTERDAY'), findsOneWidget);

      // Verify history items are rendered
      expect(find.text('photo_today.jpg'), findsOneWidget);
      expect(find.text('notes_yesterday.txt'), findsOneWidget);
    });

    testWidgets('ChatScreen image message uses cacheWidth 800', (tester) async {
      tester.view.physicalSize = const Size(800, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      // Valid 1x1 transparent PNG bytes
      const validPngBase64 =
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';
      final fakeImageFile = File('${tempDir.path}/test_chat_image.png');
      fakeImageFile.writeAsBytesSync(base64Decode(validPngBase64));

      final state = BesideState();
      const peerFp = 'test_fingerprint_001';
      final peer = rust_api.DiscoveredPeerCard(
        instanceName: 'test_peer',
        deviceName: 'Windows Laptop',
        fingerprint: peerFp,
        addresses: ['192.168.1.60'],
        port: 61734,
        pairingOpen: false,
        isTrusted: true,
      );
      state.injectManualPeer(peer);

      state.addChatMessage(ChatMessage(
        id: BesideId.generate('msg'),
        conversationFingerprint: peerFp,
        senderFingerprint: peerFp,
        senderName: 'Windows Laptop',
        isOutgoing: false,
        type: ChatMessageType.file,
        fileName: 'test_chat_image.png',
        filePath: fakeImageFile.path,
        fileSize: 100,
        timestamp: DateTime.now(),
        status: ChatMessageStatus.delivered,
      ));

      await tester.pumpWidget(
        MaterialApp(
          home: ChatScreen(
            state: state,
            peer: peer,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));

      // Find the Image widget rendered for the chat bubble
      final imageFinder = find.byType(Image);
      expect(imageFinder, findsWidgets);

      bool foundCacheWidth800 = false;
      for (final widget in tester.widgetList<Image>(imageFinder)) {
        final imageProvider = widget.image;
        if (imageProvider is ResizeImage) {
          if (imageProvider.width == 800) {
            foundCacheWidth800 = true;
          }
        }
      }

      expect(foundCacheWidth800, isTrue,
          reason: 'Image.file in ChatScreen must specify cacheWidth: 800');
      expect(find.text('Open'), findsWidgets,
          reason: 'Open button must be visible when filePath exists');
      expect(find.text('Folder'), findsWidgets,
          reason: 'Folder button must be visible when filePath exists');
      await state.saveChatHistoryForTesting();
    });
  });
}
