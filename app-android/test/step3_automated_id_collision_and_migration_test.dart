import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:app_android/models/chat_message.dart';
import 'package:app_android/state/beside_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('step3_auto_test_');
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

  group('Automated ID Collision & Migration Verification (Android)', () {
    test('AUTOMATED CHECK 1: 30,000 rapid IDs (10k msg, 10k tx, 10k rx) have ZERO duplicates', () {
      final generatedIds = <String>{};
      final sw = Stopwatch()..start();

      for (int i = 0; i < 10000; i++) {
        final id = BesideId.generate('msg');
        expect(generatedIds.add(id), isTrue, reason: 'Duplicate msg ID at index $i: $id');
        expect(id, matches(r'^msg-\d+-[0-9a-f]{12}$'));
      }

      for (int i = 0; i < 10000; i++) {
        final id = BesideId.generate('tx');
        expect(generatedIds.add(id), isTrue, reason: 'Duplicate tx ID at index $i: $id');
        expect(id, matches(r'^tx-\d+-[0-9a-f]{12}$'));
      }

      for (int i = 0; i < 10000; i++) {
        final id = BesideId.generate('rx');
        expect(generatedIds.add(id), isTrue, reason: 'Duplicate rx ID at index $i: $id');
        expect(id, matches(r'^rx-\d+-[0-9a-f]{12}$'));
      }

      sw.stop();
      expect(generatedIds.length, equals(30000));
      // ignore: avoid_print
      print('[AUTOMATED TEST RESULT] Generated 30,000 collision-safe IDs in ${sw.elapsedMilliseconds}ms with 0 collisions.');
    });

    test('AUTOMATED CHECK 2: Legacy messages with old ID format load from disk and coexist with new IDs', () async {
      final chatFile = File('${tempDir.path}/chat_messages.json');
      const testPeerFp = 'peer_fingerprint_legacy_001';

      // Seed disk with 3 legacy messages using the old ID formats
      final legacyPayload = {
        'messages': [
          {
            'id': 'msg-1730500000000001',
            'conversationFingerprint': testPeerFp,
            'senderFingerprint': testPeerFp,
            'senderName': 'Remote Peer',
            'isOutgoing': false,
            'type': 'text',
            'status': 'delivered',
            'text': 'Legacy incoming text message',
            'timestamp': '2026-01-01T10:00:00.000Z',
          },
          {
            'id': 'tx-1730500000000002',
            'conversationFingerprint': testPeerFp,
            'senderFingerprint': 'my_fingerprint',
            'senderName': 'My Phone',
            'isOutgoing': true,
            'type': 'file',
            'fileName': 'document.pdf',
            'fileSize': 1024,
            'status': 'delivered',
            'timestamp': '2026-01-01T10:05:00.000Z',
          },
          {
            'id': 'rx-1730500000000003',
            'conversationFingerprint': testPeerFp,
            'senderFingerprint': testPeerFp,
            'senderName': 'Remote Peer',
            'isOutgoing': false,
            'type': 'photo',
            'fileName': 'photo.jpg',
            'fileSize': 2048,
            'status': 'delivered',
            'timestamp': '2026-01-01T10:10:00.000Z',
          },
        ],
        'unreadCounts': {testPeerFp: 0},
      };

      await chatFile.writeAsString(jsonEncode(legacyPayload), flush: true);

      // Boot BesideState and load config from temp directory
      final state = BesideState();
      await state.reloadSettingsForTesting(tempDir.path);

      // Verify all 3 legacy messages loaded into memory with their exact original IDs
      final loadedMessages = state.getChatMessages(testPeerFp);
      expect(loadedMessages.length, equals(3));
      expect(loadedMessages[0].id, equals('msg-1730500000000001'));
      expect(loadedMessages[1].id, equals('tx-1730500000000002'));
      expect(loadedMessages[2].id, equals('rx-1730500000000003'));

      // Send a new message that receives a new collision-safe ID
      final newId = BesideId.generate('msg');
      state.addChatMessage(ChatMessage(
        id: newId,
        conversationFingerprint: testPeerFp,
        senderFingerprint: 'my_fingerprint',
        senderName: 'My Phone',
        isOutgoing: true,
        type: ChatMessageType.text,
        text: 'New message with collision-safe ID',
        timestamp: DateTime.parse('2026-01-01T10:15:00.000Z'),
        status: ChatMessageStatus.delivered,
      ));

      // Force save to disk
      await state.saveChatHistoryForTesting();

      // Read raw disk file and assert coexistence
      final diskContent = await chatFile.readAsString();
      final diskJson = jsonDecode(diskContent) as Map<String, dynamic>;
      final diskMsgs = diskJson['messages'] as List;

      expect(diskMsgs.length, equals(4));

      // Verify legacy IDs were preserved exactly
      expect(diskMsgs[0]['id'], equals('msg-1730500000000001'));
      expect(diskMsgs[1]['id'], equals('tx-1730500000000002'));
      expect(diskMsgs[2]['id'], equals('rx-1730500000000003'));

      // Verify new ID format
      expect(diskMsgs[3]['id'], equals(newId));
      expect(diskMsgs[3]['id'], matches(r'^msg-\d+-[0-9a-f]{12}$'));

      // ignore: avoid_print
      print('[AUTOMATED TEST RESULT] Legacy IDs and new collision-safe IDs co-exist seamlessly on disk.');
    });

    test('AUTOMATED CHECK 3: Rapid consecutive messages in the same millisecond do NOT overwrite each other', () async {
      final state = BesideState();
      await state.reloadSettingsForTesting(tempDir.path);
      const testPeerFp = 'rapid_peer_001';

      final fixedTimestamp = DateTime.now();

      // Rapidly add 50 messages with same conversation and exact same timestamp
      for (int i = 0; i < 50; i++) {
        state.addChatMessage(ChatMessage(
          id: BesideId.generate('msg'),
          conversationFingerprint: testPeerFp,
          senderFingerprint: 'me',
          senderName: 'Me',
          isOutgoing: true,
          type: ChatMessageType.text,
          text: 'Rapid message #$i',
          timestamp: fixedTimestamp,
          status: ChatMessageStatus.delivered,
        ));
      }

      final messages = state.getChatMessages(testPeerFp);
      expect(messages.length, equals(50), reason: 'Every message must have a unique ID and not overwrite previous messages');

      // Verify all 50 IDs are strictly distinct
      final uniqueIds = messages.map((m) => m.id).toSet();
      expect(uniqueIds.length, equals(50));

      // Ensure all queued writes settle
      await state.saveChatHistoryForTesting();

      // ignore: avoid_print
      print('[AUTOMATED TEST RESULT] 50 messages generated in the same millisecond all received distinct IDs with 0 overwrites.');
    });
  });
}
