import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:app_android/models/history_item.dart';
import 'package:app_android/state/beside_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Directory tempSaveDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('beside_config_android_test_');
    tempSaveDir = Directory.systemTemp.createTempSync('beside_save_android_test_');
  });

  tearDown(() {
    try {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      if (tempSaveDir.existsSync()) tempSaveDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('Step 6 Orphan .part Cleanup & Received File Disk Removal (Android)', () {
    test('bulk removal preserves concurrent changes', () async {
      final state = BesideState();
      state.setPathsForTesting(configDir: tempDir.path, saveDirectory: tempSaveDir.path);
      final file = File('${tempSaveDir.path}${Platform.pathSeparator}old.txt')..writeAsStringSync('old');
      BesideHistoryItem entry(String id) => BesideHistoryItem(id: id, type: HistoryType.file,
        isOutgoing: false, peerName: 'Peer', peerFingerprint: 'test', title: id,
        filePath: file.path, timestamp: DateTime.now());
      state.addHistoryItemForTesting(entry('old'));
      final pending = state.clearHistory(deleteFilesFromDisk: true);
      state.addHistoryItemForTesting(entry('new'));
      await pending;
      expect(state.history.map((item) => item.id), ['new']);
    });

    test('single removal preserves concurrent changes', () async {
      final state = BesideState();
      state.setPathsForTesting(configDir: tempDir.path, saveDirectory: tempSaveDir.path);
      final file = File('${tempSaveDir.path}${Platform.pathSeparator}old.txt')..writeAsStringSync('old');
      BesideHistoryItem entry(String id) => BesideHistoryItem(id: id, type: HistoryType.file,
        isOutgoing: false, peerName: 'Peer', peerFingerprint: 'test', title: id,
        filePath: file.path, timestamp: DateTime.now());
      state.addHistoryItemForTesting(entry('old'));
      final pending = state.deleteHistoryItem('old', deleteFileFromDisk: true);
      final second = state.deleteHistoryItem('old');
      state.addHistoryItemForTesting(entry('new'));
      await second;
      await pending;
      expect(state.history.map((item) => item.id), ['new']);
    });

    test('cleanOrphanPartFiles deletes .part files and preserves completed files', () async {
      final state = BesideState();
      state.setPathsForTesting(
        configDir: tempDir.path,
        saveDirectory: tempSaveDir.path,
      );

      // Create an abandoned .part file and a completed file
      final orphanPart = File('${tempSaveDir.path}${Platform.pathSeparator}.closr-abcd1234-1234-4321-8123-0123456789ab.part');
      orphanPart.writeAsStringSync('partial chunk bytes');
      orphanPart.setLastModifiedSync(DateTime.now().subtract(const Duration(days: 3)));
      final unrelated = File('${tempSaveDir.path}${Platform.pathSeparator}personal.part')..writeAsStringSync('personal');
      unrelated.setLastModifiedSync(orphanPart.lastModifiedSync());
      final active = File('${tempSaveDir.path}${Platform.pathSeparator}.closr-abcd1234-1234-4321-8123-0123456789ac.part')..writeAsStringSync('active');

      final completedFile = File('${tempSaveDir.path}${Platform.pathSeparator}document.pdf');
      completedFile.writeAsStringSync('complete pdf document bytes');

      expect(orphanPart.existsSync(), isTrue);
      expect(completedFile.existsSync(), isTrue);

      final cleanedCount = await state.cleanOrphanPartFiles();

      expect(cleanedCount, equals(1));
      expect(unrelated.existsSync(), isTrue);
      expect(active.existsSync(), isTrue);
      expect(orphanPart.existsSync(), isFalse);
      expect(completedFile.existsSync(), isTrue);
    });

    test('deleteHistoryItem with deleteFileFromDisk=true deletes received file from disk', () async {
      final state = BesideState();
      state.setPathsForTesting(
        configDir: tempDir.path,
        saveDirectory: tempSaveDir.path,
      );

      final receivedFile = File('${tempSaveDir.path}${Platform.pathSeparator}received_photo.jpg');
      receivedFile.writeAsStringSync('jpeg photo bytes');

      final item = BesideHistoryItem(
        id: 'rx_photo_1',
        type: HistoryType.file,
        isOutgoing: false,
        peerName: 'Pixel 8',
        peerFingerprint: 'fp_peer_1',
        title: 'received_photo.jpg',
        filePath: receivedFile.path,
        timestamp: DateTime.now(),
      );
      state.addHistoryItemForTesting(item);

      expect(state.history.length, equals(1));
      expect(receivedFile.existsSync(), isTrue);

      // Delete with deleteFileFromDisk: true
      await state.deleteHistoryItem(item.id, deleteFileFromDisk: true);

      expect(state.history.isEmpty, isTrue);
      expect(receivedFile.existsSync(), isFalse);
    });

    test('deleteHistoryItem with deleteFileFromDisk=false preserves received file on disk', () async {
      final state = BesideState();
      state.setPathsForTesting(
        configDir: tempDir.path,
        saveDirectory: tempSaveDir.path,
      );

      final receivedFile = File('${tempSaveDir.path}${Platform.pathSeparator}keep_photo.jpg');
      receivedFile.writeAsStringSync('jpeg photo bytes to keep');

      final item = BesideHistoryItem(
        id: 'rx_photo_2',
        type: HistoryType.file,
        isOutgoing: false,
        peerName: 'Pixel 8',
        peerFingerprint: 'fp_peer_1',
        title: 'keep_photo.jpg',
        filePath: receivedFile.path,
        timestamp: DateTime.now(),
      );
      state.addHistoryItemForTesting(item);

      // Delete with deleteFileFromDisk: false
      await state.deleteHistoryItem(item.id, deleteFileFromDisk: false);

      expect(state.history.isEmpty, isTrue);
      expect(receivedFile.existsSync(), isTrue);
    });

    test('deleteHistoryItem NEVER deletes outgoing (sent) original files from disk', () async {
      final state = BesideState();
      state.setPathsForTesting(
        configDir: tempDir.path,
        saveDirectory: tempSaveDir.path,
      );

      final originalSentFile = File('${tempSaveDir.path}${Platform.pathSeparator}my_original_presentation.pptx');
      originalSentFile.writeAsStringSync('my original private presentation');

      final item = BesideHistoryItem(
        id: 'tx_pres_1',
        type: HistoryType.file,
        isOutgoing: true, // User sent this file
        peerName: 'Nearby PC',
        peerFingerprint: 'fp_peer_2',
        title: 'my_original_presentation.pptx',
        filePath: originalSentFile.path,
        timestamp: DateTime.now(),
      );
      state.addHistoryItemForTesting(item);

      // Even if deleteFileFromDisk is true, outgoing files must NEVER be deleted
      await state.deleteHistoryItem(item.id, deleteFileFromDisk: true);

      expect(state.history.isEmpty, isTrue);
      expect(originalSentFile.existsSync(), isTrue); // Invariant maintained!
    });

    test('clearHistory with deleteFilesFromDisk=true deletes all received files and preserves outgoing files', () async {
      final state = BesideState();
      state.setPathsForTesting(
        configDir: tempDir.path,
        saveDirectory: tempSaveDir.path,
      );

      final rxFile1 = File('${tempSaveDir.path}${Platform.pathSeparator}rx_1.txt')..writeAsStringSync('rx1');
      final rxFile2 = File('${tempSaveDir.path}${Platform.pathSeparator}rx_2.txt')..writeAsStringSync('rx2');
      final txFile = File('${tempSaveDir.path}${Platform.pathSeparator}tx_local.txt')..writeAsStringSync('tx');

      state.addHistoryItemForTesting(BesideHistoryItem(
        id: 'rx_1',
        type: HistoryType.file,
        isOutgoing: false,
        peerName: 'Peer',
        peerFingerprint: 'fp',
        title: 'rx_1.txt',
        filePath: rxFile1.path,
        timestamp: DateTime.now(),
      ));
      state.addHistoryItemForTesting(BesideHistoryItem(
        id: 'rx_2',
        type: HistoryType.file,
        isOutgoing: false,
        peerName: 'Peer',
        peerFingerprint: 'fp',
        title: 'rx_2.txt',
        filePath: rxFile2.path,
        timestamp: DateTime.now(),
      ));
      state.addHistoryItemForTesting(BesideHistoryItem(
        id: 'tx_1',
        type: HistoryType.file,
        isOutgoing: true,
        peerName: 'Peer',
        peerFingerprint: 'fp',
        title: 'tx_local.txt',
        filePath: txFile.path,
        timestamp: DateTime.now(),
      ));

      expect(state.history.length, equals(3));

      await state.clearHistory(deleteFilesFromDisk: true);

      expect(state.history.isEmpty, isTrue);
      expect(rxFile1.existsSync(), isFalse);
      expect(rxFile2.existsSync(), isFalse);
      expect(txFile.existsSync(), isTrue); // Preserved!
    });
  });
}
