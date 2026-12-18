import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app_windows/models/chat_message.dart';
import 'package:app_windows/screens/chat_screen.dart';
import 'package:app_windows/screens/conversations_screen.dart';
import 'package:app_windows/src/rust/api/app_api.dart' as rust_api;
import 'package:app_windows/state/beside_state.dart';

void main() {
  group('Chat Deletion & Clear All Chats Tests', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('beside_chat_del_test_');
    });

    tearDown(() async {
      if (tempDir.existsSync()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('clearChatForPeer removes only target peer chat and persists to disk', () async {
      final state = BesideState();
      state.setPathsForTesting(configDir: tempDir.path);

      const fpA = 'aaaa1111bbbb2222cccc3333dddd4444eeee5555ffff6666aaaa1111bbbb2222';
      const fpB = '9999888877776666555544443333222211110000aaaabbbbccccddddeeeeffff';

      state.addChatMessage(ChatMessage(
        id: 'msg-a1',
        conversationFingerprint: fpA,
        senderFingerprint: fpA,
        senderName: 'Laptop A',
        isOutgoing: false,
        timestamp: DateTime.now(),
        type: ChatMessageType.text,
        text: 'Hello from A',
      ));
      state.addChatMessage(ChatMessage(
        id: 'msg-b1',
        conversationFingerprint: fpB,
        senderFingerprint: fpB,
        senderName: 'Phone B',
        isOutgoing: false,
        timestamp: DateTime.now(),
        type: ChatMessageType.text,
        text: 'Hello from B',
      ));

      expect(state.getChatMessages(fpA).length, 1);
      expect(state.getChatMessages(fpB).length, 1);
      expect(state.unreadCountForPeer(fpA), 1);
      expect(state.unreadCountForPeer(fpB), 1);

      await state.clearChatForPeer(fpA);

      expect(state.getChatMessages(fpA), isEmpty);
      expect(state.unreadCountForPeer(fpA), 0);
      expect(state.conversationFingerprints.contains(fpA), isFalse);
      expect(state.getChatMessages(fpB).length, 1);
      expect(state.unreadCountForPeer(fpB), 1);

      final reloaded = BesideState();
      await reloaded.reloadSettingsForTesting(tempDir.path);

      expect(reloaded.getChatMessages(fpA), isEmpty);
      expect(reloaded.getChatMessages(fpB).length, 1);

      state.dispose();
      reloaded.dispose();
    });

    test('clearChatForPeer with deleteFilesFromDisk deletes received files but NEVER outgoing files', () async {
      final state = BesideState();
      state.setPathsForTesting(configDir: tempDir.path);

      const fp = 'aaaa1111bbbb2222cccc3333dddd4444eeee5555ffff6666aaaa1111bbbb2222';
      final receivedFile = File('${tempDir.path}/received_photo.jpg')
        ..writeAsStringSync('received-bytes');
      final sentFile = File('${tempDir.path}/my_original_doc.pdf')
        ..writeAsStringSync('important-original-bytes');

      state.addChatMessage(ChatMessage(
        id: 'rx-file',
        conversationFingerprint: fp,
        senderFingerprint: fp,
        senderName: 'Peer',
        isOutgoing: false,
        timestamp: DateTime.now(),
        type: ChatMessageType.photo,
        fileName: 'received_photo.jpg',
        filePath: receivedFile.path,
      ));
      state.addChatMessage(ChatMessage(
        id: 'tx-file',
        conversationFingerprint: fp,
        senderFingerprint: 'self',
        senderName: 'Me',
        isOutgoing: true,
        timestamp: DateTime.now(),
        type: ChatMessageType.file,
        fileName: 'my_original_doc.pdf',
        filePath: sentFile.path,
      ));

      await state.clearChatForPeer(fp, deleteFilesFromDisk: true);

      expect(state.getChatMessages(fp), isEmpty);
      expect(receivedFile.existsSync(), isFalse);
      expect(sentFile.existsSync(), isTrue);

      state.dispose();
    });

    test('clearAllChats removes all conversations and respects deleteFilesFromDisk safety', () async {
      final state = BesideState();
      state.setPathsForTesting(configDir: tempDir.path);

      const fpA = 'aaaa1111bbbb2222cccc3333dddd4444eeee5555ffff6666aaaa1111bbbb2222';
      const fpB = '9999888877776666555544443333222211110000aaaabbbbccccddddeeeeffff';

      final rxFileA = File('${tempDir.path}/rx_a.txt')..writeAsStringSync('rx-a');
      final txFileB = File('${tempDir.path}/tx_b.txt')..writeAsStringSync('tx-b');

      state.addChatMessage(ChatMessage(
        id: 'm1',
        conversationFingerprint: fpA,
        senderFingerprint: fpA,
        senderName: 'Peer A',
        isOutgoing: false,
        timestamp: DateTime.now(),
        type: ChatMessageType.file,
        fileName: 'rx_a.txt',
        filePath: rxFileA.path,
      ));
      state.addChatMessage(ChatMessage(
        id: 'm2',
        conversationFingerprint: fpB,
        senderFingerprint: 'self',
        senderName: 'Me',
        isOutgoing: true,
        timestamp: DateTime.now(),
        type: ChatMessageType.file,
        fileName: 'tx_b.txt',
        filePath: txFileB.path,
      ));

      expect(state.conversationFingerprints.length, 2);

      await state.clearAllChats(deleteFilesFromDisk: true);

      expect(state.conversationFingerprints, isEmpty);
      expect(state.totalUnreadChatCount, 0);
      expect(rxFileA.existsSync(), isFalse);
      expect(txFileB.existsSync(), isTrue);

      state.dispose();
    });

    test('deleteChatMessage deletes single message and removes empty conversation', () async {
      final state = BesideState();
      state.setPathsForTesting(configDir: tempDir.path);

      const fp = 'aaaa1111bbbb2222cccc3333dddd4444eeee5555ffff6666aaaa1111bbbb2222';
      state.addChatMessage(ChatMessage(
        id: 'm1',
        conversationFingerprint: fp,
        senderFingerprint: fp,
        senderName: 'Peer A',
        isOutgoing: false,
        timestamp: DateTime.now(),
        type: ChatMessageType.text,
        text: 'First',
      ));
      state.addChatMessage(ChatMessage(
        id: 'm2',
        conversationFingerprint: fp,
        senderFingerprint: fp,
        senderName: 'Peer A',
        isOutgoing: false,
        timestamp: DateTime.now(),
        type: ChatMessageType.text,
        text: 'Second',
      ));

      await state.deleteChatMessage(fp, 'm1');
      expect(state.getChatMessages(fp).length, 1);
      expect(state.getChatMessages(fp).first.id, 'm2');

      await state.deleteChatMessage(fp, 'm2');
      expect(state.getChatMessages(fp), isEmpty);
      expect(state.conversationFingerprints.contains(fp), isFalse);

      state.dispose();
    });

    testWidgets('ChatScreen more options menu allows clearing chat history', (tester) async {
      final state = BesideState();
      const fp = 'aaaa1111bbbb2222cccc3333dddd4444eeee5555ffff6666aaaa1111bbbb2222';
      final peer = rust_api.DiscoveredPeerCard(
        instanceName: 'Office PC',
        deviceName: 'Office PC',
        fingerprint: fp,
        addresses: const ['192.168.1.25'],
        port: 61734,
        pairingOpen: false,
        isTrusted: true,
        deviceType: 'desktop',
        endpoints: const ['192.168.1.25:61734'],
      );

      state.addChatMessage(ChatMessage(
        id: 'msg-1',
        conversationFingerprint: fp,
        senderFingerprint: fp,
        senderName: 'Office PC',
        isOutgoing: false,
        timestamp: DateTime.now(),
        type: ChatMessageType.text,
        text: 'Confidential note',
      ));

      await tester.pumpWidget(
        MaterialApp(
          home: ChatScreen(state: state, peer: peer),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Confidential note'), findsOneWidget);

      await tester.tap(find.byKey(const Key('chat_more_options_button')));
      await tester.pumpAndSettle();

      expect(find.text('Clear Chat History'), findsOneWidget);
      await tester.tap(find.text('Clear Chat History'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('confirm_clear_chat_button')), findsOneWidget);
      await tester.tap(find.byKey(const Key('confirm_clear_chat_button')));
      await tester.pumpAndSettle();

      expect(state.getChatMessages(fp), isEmpty);
      expect(find.text('Confidential note'), findsNothing);

      state.dispose();
    });

    testWidgets('ConversationsScreen supports deleting a specific chat and clearing all chats', (tester) async {
      final state = BesideState();
      const fpA = 'aaaa1111bbbb2222cccc3333dddd4444eeee5555ffff6666aaaa1111bbbb2222';
      const fpB = '9999888877776666555544443333222211110000aaaabbbbccccddddeeeeffff';

      state.addChatMessage(ChatMessage(
        id: 'msg-a',
        conversationFingerprint: fpA,
        senderFingerprint: fpA,
        senderName: 'Peer Alpha',
        isOutgoing: false,
        timestamp: DateTime.now(),
        type: ChatMessageType.text,
        text: 'Message Alpha',
      ));
      state.addChatMessage(ChatMessage(
        id: 'msg-b',
        conversationFingerprint: fpB,
        senderFingerprint: fpB,
        senderName: 'Peer Beta',
        isOutgoing: false,
        timestamp: DateTime.now(),
        type: ChatMessageType.text,
        text: 'Message Beta',
      ));

      await tester.pumpWidget(
        MaterialApp(
          home: ConversationsScreen(state: state),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Peer Alpha'), findsOneWidget);
      expect(find.text('Peer Beta'), findsOneWidget);

      // Delete specific chat (Peer Alpha)
      await tester.tap(find.byKey(const Key('conversation_delete_button_$fpA')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirm_clear_chat_button')));
      await tester.pumpAndSettle();

      expect(state.getChatMessages(fpA), isEmpty);
      expect(find.text('Peer Alpha'), findsNothing);
      expect(find.text('Peer Beta'), findsOneWidget);

      // Clear all remaining chats
      await tester.tap(find.byKey(const Key('conversations_clear_all_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirm_clear_all_chats_button')));
      await tester.pumpAndSettle();

      expect(state.conversationFingerprints, isEmpty);
      expect(find.text('No conversations found'), findsOneWidget);

      state.dispose();
    });
  });
}
