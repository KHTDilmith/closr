import 'package:flutter_test/flutter_test.dart';
import 'package:app_windows/models/history_item.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('BesideHistoryItem Model & Serialization', () {
    test('TextMessage JSON round-trip preserves all fields', () {
      final now = DateTime.now();
      final item = BesideHistoryItem(
        id: 'msg_101',
        type: HistoryType.text,
        isOutgoing: false,
        peerName: 'Pixel 8',
        peerFingerprint: 'abc123def456',
        title: 'Meeting at 5 PM',
        content: 'Hey, let us meet at 5 PM on the 3rd floor conference room.',
        filePath: '/data/user/0/com.beside.app/cache/beside_text_123.txt',
        totalBytes: 57,
        isSuccess: true,
        timestamp: now,
      );

      expect(item.isTextMessage, isTrue);
      expect(item.isFileTransfer, isFalse);

      final json = item.toJson();
      expect(json['id'], equals('msg_101'));
      expect(json['type'], equals('text'));
      expect(json['isOutgoing'], isFalse);
      expect(json['peerName'], equals('Pixel 8'));
      expect(json['peerFingerprint'], equals('abc123def456'));
      expect(json['title'], equals('Meeting at 5 PM'));
      expect(json['content'], equals('Hey, let us meet at 5 PM on the 3rd floor conference room.'));
      expect(json['totalBytes'], equals(57));
      expect(json['isSuccess'], isTrue);

      final parsed = BesideHistoryItem.fromJson(json);
      expect(parsed.id, equals(item.id));
      expect(parsed.type, equals(HistoryType.text));
      expect(parsed.isOutgoing, equals(item.isOutgoing));
      expect(parsed.peerName, equals(item.peerName));
      expect(parsed.peerFingerprint, equals(item.peerFingerprint));
      expect(parsed.title, equals(item.title));
      expect(parsed.content, equals(item.content));
      expect(parsed.filePath, equals(item.filePath));
      expect(parsed.totalBytes, equals(item.totalBytes));
      expect(parsed.isSuccess, equals(item.isSuccess));
      expect(parsed.timestamp.toIso8601String(), equals(now.toIso8601String()));

      final persisted = item.toPersistedJson();
      expect(persisted['content'], isNull);
      expect(persisted['filePath'], isNull);
      expect(persisted['title'], equals('Text Message (57 B)'));
    });

    test('FileTransfer JSON round-trip preserves all fields', () {
      final now = DateTime.now();
      final item = BesideHistoryItem(
        id: 'file_202',
        type: HistoryType.file,
        isOutgoing: true,
        peerName: 'MacBook Pro',
        peerFingerprint: '987fed654cba',
        title: 'presentation.key',
        filePath: '/Users/demo/Documents/presentation.key',
        totalBytes: 45000000,
        isSuccess: true,
        timestamp: now,
      );

      expect(item.isTextMessage, isFalse);
      expect(item.isFileTransfer, isTrue);

      final json = item.toJson();
      expect(json['type'], equals('file'));
      expect(json['isOutgoing'], isTrue);

      final parsed = BesideHistoryItem.fromJson(json);
      expect(parsed.id, equals('file_202'));
      expect(parsed.type, equals(HistoryType.file));
      expect(parsed.isOutgoing, isTrue);
      expect(parsed.title, equals('presentation.key'));
      expect(parsed.totalBytes, equals(45000000));
      expect(parsed.isSuccess, isTrue);
    });

    test('Failed transfer records error message in history', () {
      final now = DateTime.now();
      final item = BesideHistoryItem(
        id: 'err_303',
        type: HistoryType.file,
        isOutgoing: true,
        peerName: 'Redmi Note 11',
        peerFingerprint: 'redmi11fingerprint',
        title: 'archive.tar.gz',
        totalBytes: 10240,
        isSuccess: false,
        error: 'Connection timeout after 30s',
        timestamp: now,
      );

      expect(item.isSuccess, isFalse);
      expect(item.error, equals('Connection timeout after 30s'));

      final json = item.toJson();
      final parsed = BesideHistoryItem.fromJson(json);
      expect(parsed.isSuccess, isFalse);
      expect(parsed.error, equals('Connection timeout after 30s'));
    });
  });

  group('History Categorization & Filter Logic', () {
    test('Filtering separates files from text messages accurately', () {
      final items = [
        BesideHistoryItem(
          id: '1',
          type: HistoryType.text,
          isOutgoing: true,
          peerName: 'Peer A',
          peerFingerprint: 'f1',
          title: 'Direct msg 1',
          content: 'Hello World',
          timestamp: DateTime.now().subtract(const Duration(minutes: 5)),
        ),
        BesideHistoryItem(
          id: '2',
          type: HistoryType.file,
          isOutgoing: false,
          peerName: 'Peer B',
          peerFingerprint: 'f2',
          title: 'photo.jpg',
          totalBytes: 2048500,
          timestamp: DateTime.now().subtract(const Duration(minutes: 4)),
        ),
        BesideHistoryItem(
          id: '3',
          type: HistoryType.text,
          isOutgoing: false,
          peerName: 'Peer A',
          peerFingerprint: 'f1',
          title: 'Direct msg 2',
          content: 'Got it, thanks!',
          timestamp: DateTime.now().subtract(const Duration(minutes: 3)),
        ),
        BesideHistoryItem(
          id: '4',
          type: HistoryType.file,
          isOutgoing: true,
          peerName: 'Peer C',
          peerFingerprint: 'f3',
          title: 'document.pdf',
          totalBytes: 512000,
          timestamp: DateTime.now().subtract(const Duration(minutes: 1)),
        ),
      ];

      final fileHistory = items.where((i) => i.isFileTransfer).toList();
      final textHistory = items.where((i) => i.isTextMessage).toList();

      expect(items.length, equals(4));
      expect(fileHistory.length, equals(2));
      expect(textHistory.length, equals(2));

      expect(fileHistory.map((f) => f.title).toList(), equals(['photo.jpg', 'document.pdf']));
      expect(textHistory.map((t) => t.title).toList(), equals(['Direct msg 1', 'Direct msg 2']));
    });

    test('Receiver and sender can identify directional roles', () {
      final sent = BesideHistoryItem(
        id: 's1',
        type: HistoryType.text,
        isOutgoing: true,
        peerName: 'Recipient Device',
        peerFingerprint: 'fp1',
        title: 'Sent message',
        content: 'Sent text message',
        timestamp: DateTime.now(),
      );

      final received = BesideHistoryItem(
        id: 'r1',
        type: HistoryType.text,
        isOutgoing: false,
        peerName: 'Sender Device',
        peerFingerprint: 'fp2',
        title: 'Received message',
        content: 'Received text message',
        timestamp: DateTime.now(),
      );

      expect(sent.isOutgoing, isTrue);
      expect(received.isOutgoing, isFalse);
    });
  });
}
