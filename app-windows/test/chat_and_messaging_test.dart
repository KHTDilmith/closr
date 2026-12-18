import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app_windows/models/chat_message.dart';
import 'package:app_windows/screens/chat_screen.dart';
import 'package:app_windows/screens/conversations_screen.dart';
import 'package:app_windows/screens/home_screen.dart';
import 'package:app_windows/src/rust/api/app_api.dart';
import 'package:app_windows/state/beside_state.dart';
import 'package:app_windows/theme/beside_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ChatMessage Model & Serialization', () {
    test('TextMessage JSON round-trip preserves all fields', () {
      final now = DateTime.now();
      final msg = ChatMessage(
        id: 'chat_msg_001',
        conversationFingerprint: 'abcd1234efgh5678',
        senderFingerprint: 'abcd1234efgh5678',
        senderName: 'Pixel 8 Pro',
        isOutgoing: false,
        type: ChatMessageType.text,
        status: ChatMessageStatus.delivered,
        text: 'Hello from across the room! Direct peer-to-peer.',
        timestamp: now,
      );

      expect(msg.isTextMessage, isTrue);
      expect(msg.isFileTransfer, isFalse);

      final json = msg.toJson();
      expect(json['id'], equals('chat_msg_001'));
      expect(json['conversationFingerprint'], equals('abcd1234efgh5678'));
      expect(json['senderFingerprint'], equals('abcd1234efgh5678'));
      expect(json['senderName'], equals('Pixel 8 Pro'));
      expect(json['isOutgoing'], isFalse);
      expect(json['type'], equals('text'));
      expect(json['status'], equals('delivered'));
      expect(json['text'], equals('Hello from across the room! Direct peer-to-peer.'));

      final parsed = ChatMessage.fromJson(json);
      expect(parsed.id, equals(msg.id));
      expect(parsed.conversationFingerprint, equals(msg.conversationFingerprint));
      expect(parsed.senderFingerprint, equals(msg.senderFingerprint));
      expect(parsed.senderName, equals(msg.senderName));
      expect(parsed.isOutgoing, equals(msg.isOutgoing));
      expect(parsed.type, equals(ChatMessageType.text));
      expect(parsed.status, equals(ChatMessageStatus.delivered));
      expect(parsed.text, equals(msg.text));
      expect(parsed.timestamp.toIso8601String(), equals(now.toIso8601String()));
    });

    test('FileTransfer and FolderTransfer JSON round-trip preserves metadata', () {
      final now = DateTime.now();
      final fileMsg = ChatMessage(
        id: 'chat_file_002',
        conversationFingerprint: '1122334455667788',
        senderFingerprint: '1122334455667788',
        senderName: 'Windows Workstation',
        isOutgoing: true,
        type: ChatMessageType.file,
        status: ChatMessageStatus.saved,
        fileName: 'project_blueprint_final.pdf',
        fileSize: 10485760,
        filePath: 'C:\\Users\\Closr\\Downloads\\project_blueprint_final.pdf',
        timestamp: now,
      );

      expect(fileMsg.isTextMessage, isFalse);
      expect(fileMsg.isFileTransfer, isTrue);
      expect(fileMsg.type, equals(ChatMessageType.file));

      final fileJson = fileMsg.toJson();
      final parsedFile = ChatMessage.fromJson(fileJson);
      expect(parsedFile.id, equals('chat_file_002'));
      expect(parsedFile.fileName, equals('project_blueprint_final.pdf'));
      expect(parsedFile.fileSize, equals(10485760));
      expect(parsedFile.filePath, equals('C:\\Users\\Closr\\Downloads\\project_blueprint_final.pdf'));
      expect(parsedFile.status, equals(ChatMessageStatus.saved));

      final folderMsg = ChatMessage(
        id: 'chat_folder_003',
        conversationFingerprint: '1122334455667788',
        senderFingerprint: '1122334455667788',
        senderName: 'Windows Workstation',
        isOutgoing: false,
        type: ChatMessageType.folder,
        status: ChatMessageStatus.transferring,
        fileName: 'DesignAssets',
        fileSize: 52428800,
        isFolder: true,
        fileCount: 42,
        progress: 0.65,
        speedMbps: 15.0,
        timestamp: now,
      );

      expect(folderMsg.type, equals(ChatMessageType.folder));
      expect(folderMsg.isFolder, isTrue);
      expect(folderMsg.fileCount, equals(42));
      final folderJson = folderMsg.toJson();
      final parsedFolder = ChatMessage.fromJson(folderJson);
      expect(parsedFolder.type, equals(ChatMessageType.folder));
      expect(parsedFolder.fileCount, equals(42));
      expect(parsedFolder.progress, equals(0.65));
      expect(parsedFolder.speedMbps, equals(15.0));
    });

    test('10,000 BesideId generated quickly have zero duplicates', () {
      final ids = <String>{};
      for (int i = 0; i < 10000; i++) {
        final id = BesideId.generate('msg');
        expect(ids.add(id), isTrue, reason: 'Collision detected on generation $i: $id');
      }
      expect(ids.length, equals(10000));
    });

    test('Old-format message with legacy timestamp ID loads and round-trips correctly', () {
      final legacyJson = {
        'id': 'msg-1730500000000000',
        'conversationFingerprint': 'abcd1234efgh5678',
        'senderFingerprint': 'abcd1234efgh5678',
        'senderName': 'Pixel 8 Pro',
        'isOutgoing': false,
        'type': 'text',
        'status': 'delivered',
        'text': 'Legacy message loaded from earlier version',
        'timestamp': '2026-11-01T12:00:00.000Z',
      };

      final msg = ChatMessage.fromJson(legacyJson);
      expect(msg.id, equals('msg-1730500000000000'));
      expect(msg.text, equals('Legacy message loaded from earlier version'));

      final exported = msg.toJson();
      expect(exported['id'], equals('msg-1730500000000000'));
    });

    test('Message sorting strictly depends on timestamp, not on message ID', () {
      final olderTime = DateTime(2026, 1, 1, 10, 0, 0);
      final newerTime = DateTime(2026, 1, 1, 11, 0, 0);

      // olderMsg has a lexicographically "larger" ID prefix / value than newerMsg
      final olderMsg = ChatMessage(
        id: 'zzz-older-id',
        conversationFingerprint: 'fp1',
        senderFingerprint: 'fp1',
        senderName: 'Device',
        isOutgoing: false,
        timestamp: olderTime,
        type: ChatMessageType.text,
        text: 'Older message',
      );

      final newerMsg = ChatMessage(
        id: 'aaa-newer-id',
        conversationFingerprint: 'fp1',
        senderFingerprint: 'fp1',
        senderName: 'Device',
        isOutgoing: false,
        timestamp: newerTime,
        type: ChatMessageType.text,
        text: 'Newer message',
      );

      final list = [newerMsg, olderMsg];
      list.sort((a, b) => a.timestamp.compareTo(b.timestamp));

      expect(list.first.id, equals('zzz-older-id'));
      expect(list.last.id, equals('aaa-newer-id'));
    });

    test('Truncation and formatting helpers work properly', () {
      // truncateMiddle
      expect(ChatMessage.truncateMiddle('short.txt', 20), equals('short.txt'));
      final longName = 'this_is_a_very_long_filename_that_needs_to_be_truncated_properly.tar.gz';
      final truncated = ChatMessage.truncateMiddle(longName, 26);
      expect(truncated.contains('...'), isTrue);
      expect(truncated.endsWith('.tar.gz'), isTrue);
      expect(truncated.length, lessThanOrEqualTo(26));

      // formatBytes
      expect(ChatMessage.formatBytes(500), equals('500 B'));
      expect(ChatMessage.formatBytes(2048), equals('2.0 KB'));
      expect(ChatMessage.formatBytes(5242880), equals('5.0 MB'));
      expect(ChatMessage.formatBytes(3221225472), equals('3.0 GB'));

      // formatSpeed
      expect(ChatMessage.formatSpeed(0.0), equals(''));
      expect(ChatMessage.formatSpeed(0.001), equals('1.0 KB/s'));
      expect(ChatMessage.formatSpeed(15.0), equals('15.0 MB/s'));
    });
  });

  group('BesideState Chat Management, Paging, Search & Persistence', () {
    late Directory tempConfigDir;
    late BesideState state;

    setUp(() async {
      tempConfigDir = await Directory.systemTemp.createTemp('beside_chat_test_');
      state = BesideState();
      await state.reloadSettingsForTesting(tempConfigDir.path);
    });

    tearDown(() async {
      if (tempConfigDir.existsSync()) {
        try {
          tempConfigDir.deleteSync(recursive: true);
        } catch (_) {}
      }
    });

    test('State chat message storage and pagination work upward', () {
      const fp = 'peer_fingerprint_alpha';
      expect(state.getChatMessages(fp), isEmpty);

      // Add 15 mock messages
      final baseTime = DateTime.now().subtract(const Duration(hours: 1));
      for (int i = 0; i < 15; i++) {
        state.addChatMessage(ChatMessage(
          id: 'msg_$i',
          conversationFingerprint: fp,
          senderFingerprint: fp,
          senderName: 'Pixel 8',
          isOutgoing: i % 2 == 0,
          type: ChatMessageType.text,
          status: ChatMessageStatus.delivered,
          text: 'Message index $i content',
          timestamp: baseTime.add(Duration(minutes: i)),
        ));
      }

      // Check all retrieved
      final all = state.getChatMessages(fp);
      expect(all.length, equals(15));
      expect(all.first.id, equals('msg_0'));
      expect(all.last.id, equals('msg_14'));

      // Paged: latest 5 messages (page 0)
      final page0 = state.getPagedChatMessages(fp, page: 0, pageSize: 5);
      expect(page0.length, equals(5));
      expect(page0.first.id, equals('msg_10'));
      expect(page0.last.id, equals('msg_14'));

      // Paged: previous 5 messages (page 1)
      final page1 = state.getPagedChatMessages(fp, page: 1, pageSize: 5);
      expect(page1.length, equals(5));
      expect(page1.first.id, equals('msg_5'));
      expect(page1.last.id, equals('msg_9'));
    });

    test('Unread counts and marking read behave accurately', () {
      const fp1 = 'peer_1';
      const fp2 = 'peer_2';

      expect(state.unreadCountForPeer(fp1), equals(0));
      expect(state.totalUnreadChatCount, equals(0));

      // Outgoing messages do NOT increase unread count
      state.addChatMessage(ChatMessage(
        id: 'out_1',
        conversationFingerprint: fp1,
        senderFingerprint: 'local_device',
        senderName: 'Me',
        isOutgoing: true,
        type: ChatMessageType.text,
        status: ChatMessageStatus.delivered,
        text: 'Outgoing to Peer 1',
        timestamp: DateTime.now(),
      ));
      expect(state.unreadCountForPeer(fp1), equals(0));
      expect(state.totalUnreadChatCount, equals(0));

      // Incoming message increases unread count
      state.addChatMessage(ChatMessage(
        id: 'in_1',
        conversationFingerprint: fp1,
        senderFingerprint: fp1,
        senderName: 'Peer 1',
        isOutgoing: false,
        type: ChatMessageType.text,
        status: ChatMessageStatus.delivered,
        text: 'Incoming from Peer 1',
        timestamp: DateTime.now(),
      ));
      expect(state.unreadCountForPeer(fp1), equals(1));
      expect(state.totalUnreadChatCount, equals(1));

      // Another incoming on fp2
      state.addChatMessage(ChatMessage(
        id: 'in_2',
        conversationFingerprint: fp2,
        senderFingerprint: fp2,
        senderName: 'Peer 2',
        isOutgoing: false,
        type: ChatMessageType.text,
        status: ChatMessageStatus.delivered,
        text: 'Incoming from Peer 2',
        timestamp: DateTime.now(),
      ));
      expect(state.unreadCountForPeer(fp2), equals(1));
      expect(state.totalUnreadChatCount, equals(2));

      // Mark fp1 as read
      state.markChatAsRead(fp1);
      expect(state.unreadCountForPeer(fp1), equals(0));
      expect(state.totalUnreadChatCount, equals(1));

      // Mark fp2 as read
      state.markChatAsRead(fp2);
      expect(state.totalUnreadChatCount, equals(0));
    });

    test('Chat search correctly matches text and file names', () {
      const fp = 'peer_search_fp';
      state.addChatMessage(ChatMessage(
        id: 's_1',
        conversationFingerprint: fp,
        senderFingerprint: fp,
        senderName: 'Peer Search',
        isOutgoing: false,
        type: ChatMessageType.text,
        status: ChatMessageStatus.delivered,
        text: 'Can you send the financial report for Q3?',
        timestamp: DateTime.now(),
      ));

      state.addChatMessage(ChatMessage(
        id: 's_2',
        conversationFingerprint: fp,
        senderFingerprint: 'local_device',
        senderName: 'Me',
        isOutgoing: true,
        type: ChatMessageType.file,
        status: ChatMessageStatus.saved,
        fileName: 'q3_financial_report.xlsx',
        fileSize: 204800,
        timestamp: DateTime.now(),
      ));

      state.addChatMessage(ChatMessage(
        id: 's_3',
        conversationFingerprint: fp,
        senderFingerprint: fp,
        senderName: 'Peer Search',
        isOutgoing: false,
        type: ChatMessageType.text,
        status: ChatMessageStatus.delivered,
        text: 'Thanks! Let us meet tomorrow.',
        timestamp: DateTime.now(),
      ));

      // Search 'financial' matches both text message s_1 and filename s_2
      final results1 = state.searchChatMessages(fp, 'financial');
      expect(results1.length, equals(2));
      expect(results1.any((m) => m.id == 's_1'), isTrue);
      expect(results1.any((m) => m.id == 's_2'), isTrue);

      // Search 'xlsx' matches only s_2
      final results2 = state.searchChatMessages(fp, 'xlsx');
      expect(results2.length, equals(1));
      expect(results2.first.id, equals('s_2'));

      // Search 'tomorrow' matches only s_3
      final results3 = state.searchChatMessages(fp, 'tomorrow');
      expect(results3.length, equals(1));
      expect(results3.first.id, equals('s_3'));
    });

    test('Shared files filters categorize transfers accurately', () {
      const fp = 'peer_filter_fp';
      state.addChatMessage(ChatMessage(
        id: 'f_photo',
        conversationFingerprint: fp,
        senderFingerprint: fp,
        senderName: 'Peer Filter',
        isOutgoing: false,
        type: ChatMessageType.photo,
        status: ChatMessageStatus.saved,
        fileName: 'team_retreat.jpg',
        fileSize: 3145728,
        timestamp: DateTime.now(),
      ));

      state.addChatMessage(ChatMessage(
        id: 'f_doc',
        conversationFingerprint: fp,
        senderFingerprint: 'local',
        senderName: 'Me',
        isOutgoing: true,
        type: ChatMessageType.file,
        status: ChatMessageStatus.delivered,
        fileName: 'project_architecture.pdf',
        fileSize: 1048576,
        timestamp: DateTime.now(),
      ));

      state.addChatMessage(ChatMessage(
        id: 'f_folder',
        conversationFingerprint: fp,
        senderFingerprint: fp,
        senderName: 'Peer Filter',
        isOutgoing: false,
        type: ChatMessageType.folder,
        status: ChatMessageStatus.saved,
        fileName: 'Wireframes_Export',
        fileSize: 8388608,
        isFolder: true,
        fileCount: 15,
        timestamp: DateTime.now(),
      ));

      state.addChatMessage(ChatMessage(
        id: 'f_text',
        conversationFingerprint: fp,
        senderFingerprint: 'local',
        senderName: 'Me',
        isOutgoing: true,
        type: ChatMessageType.text,
        status: ChatMessageStatus.delivered,
        text: 'Just sending pure text note',
        timestamp: DateTime.now(),
      ));

      // All shared files: 3 files (photo, doc, folder), excludes text
      final allFiles = state.getSharedFilesForPeer(fp, filter: 'all');
      expect(allFiles.length, equals(3));

      // Sent: only f_doc
      final sentFiles = state.getSharedFilesForPeer(fp, filter: 'sent');
      expect(sentFiles.length, equals(1));
      expect(sentFiles.first.id, equals('f_doc'));

      // Received: f_photo, f_folder
      final receivedFiles = state.getSharedFilesForPeer(fp, filter: 'received');
      expect(receivedFiles.length, equals(2));

      // Photos filter
      final photos = state.getSharedFilesForPeer(fp, filter: 'photos');
      expect(photos.length, equals(1));
      expect(photos.first.id, equals('f_photo'));

      // Folders filter
      final folders = state.getSharedFilesForPeer(fp, filter: 'folders');
      expect(folders.length, equals(1));
      expect(folders.first.id, equals('f_folder'));
    });

    test('Chat history persists to disk and reloads across restarts', () async {
      const fp = 'peer_persistence_test';
      state.addChatMessage(ChatMessage(
        id: 'persisted_1',
        conversationFingerprint: fp,
        senderFingerprint: fp,
        senderName: 'Workstation',
        isOutgoing: false,
        type: ChatMessageType.text,
        status: ChatMessageStatus.delivered,
        text: 'Persistent conversation test message',
        timestamp: DateTime.now(),
      ));

      await state.saveChatHistoryForTesting();

      final chatFile = File('${tempConfigDir.path}/chat_messages.json');
      expect(chatFile.existsSync(), isTrue);

      // Create a new BesideState instance simulating app restart
      final restartedState = BesideState();
      await restartedState.reloadSettingsForTesting(tempConfigDir.path);

      // History should have been reloaded
      final recovered = restartedState.getChatMessages(fp);
      expect(recovered.length, equals(1));
      expect(recovered.first.id, equals('persisted_1'));
      expect(recovered.first.text, equals('Persistent conversation test message'));
      expect(restartedState.unreadCountForPeer(fp), equals(1));
    });

    test('Offline peer queues message as pending', () async {
      const fp = 'peer_offline_test';
      expect(state.discoveredPeers.isEmpty, isTrue);

      const offlinePeer = DiscoveredPeerCard(
        instanceName: 'offline_tablet',
        deviceName: 'Nearby Tablet',
        fingerprint: fp,
        addresses: [],
        port: 61734,
        pairingOpen: false,
        isTrusted: true,
      );

      // Attempt to send text message to offline peer
      await state.sendChatTextMessage(
        peer: offlinePeer,
        text: 'Hey are you back on the network?',
      );

      final messages = state.getChatMessages(fp);
      expect(messages.length, equals(1));
      expect(messages.first.status, equals(ChatMessageStatus.pending));
    });
  });

  group('Chat UI Widgets Smoke Tests', () {
    testWidgets('ChatScreen renders header, empty state, and composer', (tester) async {
      final state = BesideState();
      const peer = DiscoveredPeerCard(
        instanceName: 'test_peer',
        deviceName: 'Pixel 8 Pro',
        fingerprint: 'test_fingerprint_001',
        addresses: ['192.168.1.50'],
        port: 61734,
        pairingOpen: false,
        isTrusted: true,
      );
      state.injectManualPeer(peer);

      await tester.pumpWidget(
        MaterialApp(
          home: ChatScreen(
            state: state,
            peer: peer,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Check header
      expect(find.text('Pixel 8 Pro'), findsOneWidget);
      expect(find.text('Connected'), findsOneWidget);
      expect(find.byKey(const Key('chat_shared_files_button')), findsOneWidget);

      // Check empty state
      expect(find.text('No messages yet'), findsOneWidget);

      // Check composer
      expect(find.byKey(const Key('chat_text_input')), findsOneWidget);
      expect(find.byKey(const Key('chat_send_button')), findsOneWidget);

      // Check quick action buttons (Files, Folder, Photos)
      expect(find.byKey(const Key('chat_quick_files')), findsOneWidget);
      expect(find.byKey(const Key('chat_quick_folder')), findsOneWidget);
      expect(find.byKey(const Key('chat_quick_photos')), findsOneWidget);
    });

    testWidgets('ConversationsScreen renders active conversations and unread badges', (tester) async {
      final state = BesideState();
      const fp = 'peer_convo_test';
      state.addChatMessage(ChatMessage(
        id: 'c_1',
        conversationFingerprint: fp,
        senderFingerprint: fp,
        senderName: 'MacBook Air',
        isOutgoing: false,
        type: ChatMessageType.text,
        status: ChatMessageStatus.delivered,
        text: 'Are you available to transfer the wireframes?',
        timestamp: DateTime.now(),
      ));

      await tester.pumpWidget(
        MaterialApp(
          home: ConversationsScreen(state: state),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Chats & Messages'), findsOneWidget);
      expect(find.text('MacBook Air'), findsOneWidget);
      expect(find.text('Are you available to transfer the wireframes?'), findsOneWidget);
      // Unread badge '1'
      expect(find.text('1'), findsOneWidget);
    });

    testWidgets('ChatScreen renders clustered messages and retry action for failed outgoing text', (tester) async {
      final state = BesideState();
      const peer = DiscoveredPeerCard(
        instanceName: 'note_15',
        deviceName: 'note 15',
        fingerprint: 'fp_note_15',
        addresses: ['192.168.1.102'],
        port: 61734,
        pairingOpen: false,
        isTrusted: true,
      );
      state.injectManualPeer(peer);

      final t1 = DateTime.now().subtract(const Duration(minutes: 5));
      // First incoming message
      state.addChatMessage(ChatMessage(
        id: 'msg_1',
        conversationFingerprint: peer.fingerprint,
        senderFingerprint: peer.fingerprint,
        senderName: 'note 15',
        isOutgoing: false,
        type: ChatMessageType.text,
        status: ChatMessageStatus.delivered,
        text: 'hi kelle',
        timestamp: t1,
      ));

      // Second incoming message in same cluster (<2m)
      state.addChatMessage(ChatMessage(
        id: 'msg_2',
        conversationFingerprint: peer.fingerprint,
        senderFingerprint: peer.fingerprint,
        senderName: 'note 15',
        isOutgoing: false,
        type: ChatMessageType.text,
        status: ChatMessageStatus.delivered,
        text: 'ochchara taraha gann epa',
        timestamp: t1.add(const Duration(seconds: 30)),
      ));

      // Third message: outgoing failed
      state.addChatMessage(ChatMessage(
        id: 'msg_3',
        conversationFingerprint: peer.fingerprint,
        senderFingerprint: 'local_fp',
        senderName: 'Me',
        isOutgoing: true,
        type: ChatMessageType.text,
        status: ChatMessageStatus.failed,
        errorMessage: 'Peer unreachable',
        text: 'harii',
        timestamp: t1.add(const Duration(minutes: 1)),
      ));

      await tester.pumpWidget(
        MaterialApp(
          home: ChatScreen(state: state, peer: peer),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('hi kelle'), findsOneWidget);
      expect(find.text('ochchara taraha gann epa'), findsOneWidget);
      expect(find.text('harii'), findsOneWidget);
      expect(find.text('Failed • Tap to retry'), findsOneWidget);

      // Tap to retry
      await tester.tap(find.text('Failed • Tap to retry'));
      await tester.pumpAndSettle();
    });

    test('Single image file transfer details text and preview invariants', () {
      final imgMsg = ChatMessage(
        id: 'img_001',
        conversationFingerprint: 'fp_123',
        senderFingerprint: 'fp_123',
        senderName: 'note 15',
        isOutgoing: false,
        type: ChatMessageType.photo,
        fileName: 'Screenshot_2026-11-01.jpg',
        fileSize: 665190, // 649.6 KB
        isFolder: false,
        fileCount: 1,
        status: ChatMessageStatus.saved,
        timestamp: DateTime.now(),
      );

      expect(imgMsg.isImage, isTrue);
      expect(imgMsg.isActuallyFolder, isFalse);
      expect(imgMsg.fileDetailsText, equals('JPG • 649.6 KB'));
      expect(imgMsg.previewText, equals('Photo: Screenshot_2026-11-01.jpg'));
    });

    test('Category getters for videos, audio, pdf, archives, and documents work properly', () {
      final videoMsg = ChatMessage(
        id: 'v_1',
        conversationFingerprint: 'fp_1',
        senderFingerprint: 'fp_1',
        senderName: 'peer',
        isOutgoing: false,
        type: ChatMessageType.file,
        fileName: 'demo_recording.mp4',
        timestamp: DateTime.now(),
      );
      expect(videoMsg.isVideo, isTrue);
      expect(videoMsg.isAudio, isFalse);

      final audioMsg = ChatMessage(
        id: 'a_1',
        conversationFingerprint: 'fp_1',
        senderFingerprint: 'fp_1',
        senderName: 'peer',
        isOutgoing: false,
        type: ChatMessageType.file,
        fileName: 'voice_memo.mp3',
        timestamp: DateTime.now(),
      );
      expect(audioMsg.isAudio, isTrue);

      final pdfMsg = ChatMessage(
        id: 'p_1',
        conversationFingerprint: 'fp_1',
        senderFingerprint: 'fp_1',
        senderName: 'peer',
        isOutgoing: false,
        type: ChatMessageType.file,
        fileName: 'specification.pdf',
        timestamp: DateTime.now(),
      );
      expect(pdfMsg.isPdf, isTrue);

      final archiveMsg = ChatMessage(
        id: 'arc_1',
        conversationFingerprint: 'fp_1',
        senderFingerprint: 'fp_1',
        senderName: 'peer',
        isOutgoing: false,
        type: ChatMessageType.file,
        fileName: 'release_v2.zip',
        timestamp: DateTime.now(),
      );
      expect(archiveMsg.isArchive, isTrue);

      final docMsg = ChatMessage(
        id: 'd_1',
        conversationFingerprint: 'fp_1',
        senderFingerprint: 'fp_1',
        senderName: 'peer',
        isOutgoing: false,
        type: ChatMessageType.file,
        fileName: 'notes.docx',
        timestamp: DateTime.now(),
      );
      expect(docMsg.isDocument, isTrue);
    });

    testWidgets('ChatScreen renders More attachment button and opens attachment menu', (tester) async {
      final state = BesideState();
      const peer = DiscoveredPeerCard(
        instanceName: 'test_peer',
        deviceName: 'Test Peer',
        fingerprint: 'fp_test_peer',
        addresses: ['192.168.1.100'],
        port: 61734,
        pairingOpen: false,
        isTrusted: true,
      );
      state.injectManualPeer(peer);

      await tester.pumpWidget(
        MaterialApp(
          home: ChatScreen(state: state, peer: peer),
        ),
      );
      await tester.pumpAndSettle();

      // Check all 4 attachment buttons
      expect(find.byKey(const Key('chat_quick_photos')), findsOneWidget);
      expect(find.byKey(const Key('chat_quick_files')), findsOneWidget);
      expect(find.byKey(const Key('chat_quick_folder')), findsOneWidget);
      expect(find.byKey(const Key('chat_quick_more')), findsOneWidget);

      // Open the Attachment Menu
      await tester.tap(find.byKey(const Key('chat_quick_more')));
      await tester.pumpAndSettle();

      // Verify attachment categories are presented
      expect(find.text('Attach & Share Content'), findsOneWidget);
      expect(find.text('Photos & Images'), findsOneWidget);
      expect(find.text('Videos'), findsOneWidget);
      expect(find.text('Audio & Music'), findsOneWidget);
      expect(find.text('Documents & PDFs'), findsOneWidget);
      expect(find.text('Archives & ZIPs'), findsOneWidget);
      expect(find.text('Any Files'), findsOneWidget);
      expect(find.text('Entire Folder'), findsOneWidget);
    });

    testWidgets('Search input and composer input have consistent transparent fill decorations', (tester) async {
      final state = BesideState();
      const peer = DiscoveredPeerCard(
        instanceName: 'test_peer',
        deviceName: 'Test Peer',
        fingerprint: 'fp_test_peer',
        addresses: ['192.168.1.100'],
        port: 61734,
        pairingOpen: false,
        isTrusted: true,
      );
      state.injectManualPeer(peer);

      await tester.pumpWidget(
        MaterialApp(
          home: ChatScreen(state: state, peer: peer),
        ),
      );
      await tester.pumpAndSettle();

      // Verify the composer input TextField has filled: false to prevent double-background
      final composerInput = tester.widget<TextField>(find.byKey(const Key('chat_text_input')));
      expect(composerInput.decoration?.filled, isFalse);
      expect(composerInput.decoration?.fillColor, equals(Colors.transparent));
      expect(composerInput.decoration?.border, equals(InputBorder.none));
      expect(composerInput.decoration?.enabledBorder, equals(InputBorder.none));
      expect(composerInput.decoration?.focusedBorder, equals(InputBorder.none));
      expect(composerInput.decoration?.disabledBorder, equals(InputBorder.none));
      expect(composerInput.decoration?.errorBorder, equals(InputBorder.none));
      expect(composerInput.decoration?.focusedErrorBorder, equals(InputBorder.none));
    });

    testWidgets('HomeScreen search input has single border without nested border artifacts', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final state = BesideState();
      state.setDeviceInfoForTesting(
        const AppDeviceInfo(
          deviceName: 'Test Host',
          fingerprint: '1111222233334444555566667777888899990000111122223333444455556666',
        ),
      );
      const peer = DiscoveredPeerCard(
        instanceName: 'test_peer',
        deviceName: 'Test Peer',
        fingerprint: 'fp_test_peer',
        addresses: ['192.168.1.100'],
        port: 61734,
        pairingOpen: false,
        isTrusted: true,
      );
      state.injectManualPeer(peer);

      await tester.pumpWidget(
        MaterialApp(
          theme: BesideTheme.darkTheme,
          home: HomeScreen(state: state),
        ),
      );
      await tester.pump();

      final searchInput = tester.widget<TextField>(find.byKey(const Key('home_device_search_input')));
      expect(searchInput.decoration?.filled, isFalse);
      expect(searchInput.decoration?.fillColor, equals(Colors.transparent));
      expect(searchInput.decoration?.border, equals(InputBorder.none));
      expect(searchInput.decoration?.enabledBorder, equals(InputBorder.none));
      expect(searchInput.decoration?.focusedBorder, equals(InputBorder.none));
      expect(searchInput.decoration?.disabledBorder, equals(InputBorder.none));
      expect(searchInput.decoration?.errorBorder, equals(InputBorder.none));
      expect(searchInput.decoration?.focusedErrorBorder, equals(InputBorder.none));

      tester.view.resetPhysicalSize();
    });

    testWidgets('Attachment file card renders action buttons and copy path', (tester) async {
      final state = BesideState();
      const peer = DiscoveredPeerCard(
        instanceName: 'note_15',
        deviceName: 'note 15',
        fingerprint: 'fp_card_actions',
        addresses: ['192.168.1.102'],
        port: 61734,
        pairingOpen: false,
        isTrusted: true,
      );
      state.injectManualPeer(peer);

      // Add a delivered file message
      state.addChatMessage(ChatMessage(
        id: 'msg_doc',
        conversationFingerprint: peer.fingerprint,
        senderFingerprint: peer.fingerprint,
        senderName: 'note 15',
        isOutgoing: false,
        type: ChatMessageType.file,
        status: ChatMessageStatus.saved,
        fileName: 'architecture.pdf',
        filePath: 'C:\\fake_test_path\\architecture.pdf',
        fileSize: 1048576,
        timestamp: DateTime.now(),
      ));

      await tester.pumpWidget(
        MaterialApp(
          home: ChatScreen(state: state, peer: peer),
        ),
      );
      await tester.pumpAndSettle();

      // File card is displayed
      expect(find.text('architecture.pdf'), findsWidgets);
      expect(find.text('Saved'), findsOneWidget);
      // Non-existent path renders missing or copy path action
      expect(find.byIcon(Icons.content_copy_outlined), findsWidgets);
    });
  });

  group('Chat Panel Send & Recent Activities Integration', () {
    test('sendChatTextMessage logs to state.history when peer is unreachable', () async {
      final state = BesideState();
      const peer = DiscoveredPeerCard(
        instanceName: 'offline_peer',
        deviceName: 'Offline Phone',
        fingerprint: 'fp_offline_001',
        addresses: [],
        port: 61734,
        pairingOpen: false,
        isTrusted: true,
      );

      final initialHistoryCount = state.history.length;
      final msg = await state.sendChatTextMessage(peer: peer, text: 'Hello from chat panel');

      expect(msg.status, equals(ChatMessageStatus.pending));
      expect(state.history.length, equals(initialHistoryCount + 1));
      final hist = state.history.first;
      expect(hist.isTextMessage, isTrue);
      expect(hist.isOutgoing, isTrue);
      expect(hist.content, equals('Hello from chat panel'));
      expect(hist.isSuccess, isFalse);
      expect(hist.error, contains('not reachable'));
    });

    test('sendChatFiles logs to state.history when peer is unreachable', () async {
      final state = BesideState();
      const peer = DiscoveredPeerCard(
        instanceName: 'offline_peer',
        deviceName: 'Offline Phone',
        fingerprint: 'fp_offline_002',
        addresses: [],
        port: 61734,
        pairingOpen: false,
        isTrusted: true,
      );

      final initialHistoryCount = state.history.length;
      final item = AppBatchSendItem(localPath: 'test_photo.jpg', relpath: 'test_photo.jpg');
      final msg = await state.sendChatFiles(peer: peer, items: [item]);

      expect(msg.status, equals(ChatMessageStatus.pending));
      expect(state.history.length, equals(initialHistoryCount + 1));
      final hist = state.history.first;
      expect(hist.isFileTransfer, isTrue);
      expect(hist.isOutgoing, isTrue);
      expect(hist.isSuccess, isFalse);
      expect(hist.error, contains('not reachable'));
    });
  });

  group('Chat file retry & cancel', () {
    const offlinePeer = DiscoveredPeerCard(
      instanceName: 'offline_peer',
      deviceName: 'Offline Phone',
      fingerprint: 'fp_retry_001',
      addresses: [],
      port: 61734,
      pairingOpen: false,
      isTrusted: true,
    );

    ChatMessage failedFile(String id, String path) => ChatMessage(
          id: id,
          conversationFingerprint: 'fp_retry_001',
          senderFingerprint: 'me',
          senderName: 'Me',
          isOutgoing: true,
          timestamp: DateTime.now(),
          type: ChatMessageType.file,
          fileName: 'report.pdf',
          filePath: path,
          fileSize: 10,
          status: ChatMessageStatus.failed,
          errorMessage: 'Connection interrupted',
          transferId: id,
        );

    test('retrying a failed file is no longer a silent no-op (missing file)', () async {
      final state = BesideState();
      state.addChatMessage(failedFile('msg-retry-1', 'Z:/definitely/missing/report.pdf'));
      await state.retryChatMessage(state.getChatMessages('fp_retry_001').last, offlinePeer);
      final m = state.getChatMessages('fp_retry_001').last;
      expect(m.status, ChatMessageStatus.failed);
      expect(m.errorMessage, contains('moved or deleted'));
    });

    test('retrying a failed file with an existing file re-attempts the send', () async {
      final dir = await Directory.systemTemp.createTemp('beside_retry');
      final f = File('${dir.path}/report.pdf')..writeAsStringSync('0123456789');
      final state = BesideState();
      state.addChatMessage(failedFile('msg-retry-2', f.path));
      await state.retryChatMessage(state.getChatMessages('fp_retry_001').last, offlinePeer);
      final m = state.getChatMessages('fp_retry_001').last;
      // Peer has no addresses, so the retry reaches the reachability check (not ignored).
      expect(m.status, ChatMessageStatus.failed);
      expect(m.errorMessage, contains('not reachable'));
      await dir.delete(recursive: true);
    });

    test('cancelActiveTransfer marks the chat bubble cancelled and clears progress', () async {
      final state = BesideState();
      state.addChatMessage(ChatMessage(
        id: 'msg-cancel-1',
        conversationFingerprint: 'fp_retry_001',
        senderFingerprint: 'me',
        senderName: 'Me',
        isOutgoing: true,
        timestamp: DateTime.now(),
        type: ChatMessageType.file,
        fileName: 'big.iso',
        fileSize: 1000,
        status: ChatMessageStatus.transferring,
        progress: 0.4,
        speedMbps: 12,
        transferId: 'msg-cancel-1',
      ));
      await state.cancelActiveTransfer('msg-cancel-1');
      final m = state.getChatMessages('fp_retry_001').last;
      expect(m.status, ChatMessageStatus.cancelled);
      expect(m.progress, 0.0);
      expect(m.speedMbps, 0.0);
      expect(state.activeJob, isNull);
    });

    testWidgets('failed outgoing file shows exactly one Retry control', (tester) async {
      final state = BesideState();
      state.addChatMessage(failedFile('msg-retry-3', 'Z:/missing/report.pdf'));
      await tester.pumpWidget(MaterialApp(home: ChatScreen(state: state, peer: offlinePeer)));
      await tester.pumpAndSettle();
      expect(find.text('Failed • Tap to retry'), findsOneWidget);
      expect(find.text('Retry'), findsNothing);
      expect(find.byIcon(Icons.refresh_rounded), findsOneWidget);
    });

    test('startSendJob progresses past connecting when Rust assigns transferId UUID and records sent file in sender chat', () async {
      final state = BesideState();
      const peer = DiscoveredPeerCard(
        instanceName: 'rx_peer',
        deviceName: 'Galaxy Tab',
        fingerprint: 'fp_sender_sync_01',
        addresses: ['192.168.1.42'],
        port: 61734,
        pairingOpen: false,
        isTrusted: true,
      );

      final controller = StreamController<BatchProgressEvent>();
      const rustTransferUuid = 'rust-uuid-9988-7766';

      state.startSendJob(
        peerAddr: '192.168.1.42:61734',
        peer: peer,
        items: [
          const AppBatchSendItem(
            localPath: 'C:/tmp/presentation.pdf',
            relpath: 'presentation.pdf',
          ),
        ],
        totalBytes: 2048,
        testStreamOverride: controller.stream,
      );

      expect(state.activeJob, isNotNull);
      expect(state.activeJob!.status, equals(TransferJobStatus.connecting));

      // 1. Connecting event with Rust-assigned transferId UUID (re-keys activeJob)
      controller.add(const BatchProgressEvent(
        eventType: BatchProgressEventType.connecting,
        transferId: rustTransferUuid,
      ));
      await Future<void>.delayed(Duration.zero);
      expect(state.activeJob!.id, equals(rustTransferUuid));
      expect(state.activeJob!.status, equals(TransferJobStatus.connecting));

      // 2. WaitingForApproval event
      controller.add(const BatchProgressEvent(
        eventType: BatchProgressEventType.waitingForApproval,
        transferId: rustTransferUuid,
      ));
      await Future<void>.delayed(Duration.zero);
      expect(state.activeJob!.status, equals(TransferJobStatus.waitingApproval));

      // 3. Transferring event after receiver approves
      controller.add(BatchProgressEvent(
        eventType: BatchProgressEventType.transferring,
        transferId: rustTransferUuid,
        currentFileName: 'presentation.pdf',
        fileIndex: 1,
        totalFiles: 1,
        batchBytesTransferred: BigInt.from(1024),
        batchTotalBytes: BigInt.from(2048),
        speedMbps: 48.5,
      ));
      await Future<void>.delayed(Duration.zero);
      expect(state.activeJob!.status, equals(TransferJobStatus.transferring));
      expect(state.activeJob!.bytesTransferred, equals(1024));
      expect(state.activeJob!.speedMbps, equals(48.5));

      // 4. Success event
      controller.add(BatchProgressEvent(
        eventType: BatchProgressEventType.success,
        transferId: rustTransferUuid,
        batchBytesTransferred: BigInt.from(2048),
        batchTotalBytes: BigInt.from(2048),
        message: 'Successfully sent 1 file(s)!',
      ));
      await Future<void>.delayed(Duration.zero);

      expect(state.activeJob!.status, equals(TransferJobStatus.completed));
      final chatMsgs = state.getChatMessages(peer.fingerprint);
      expect(chatMsgs.length, equals(1));
      expect(chatMsgs.first.isOutgoing, isTrue);
      expect(chatMsgs.first.fileName, equals('presentation.pdf'));
      expect(chatMsgs.first.status, equals(ChatMessageStatus.delivered));
      expect(chatMsgs.first.transferId, equals(rustTransferUuid));

      await controller.close();
      state.dismissActiveJob(rustTransferUuid);
    });
  });
}
