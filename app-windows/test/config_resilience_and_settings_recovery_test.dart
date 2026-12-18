import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app_windows/constants.dart';
import 'package:app_windows/models/history_item.dart';
import 'package:app_windows/state/beside_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  const windowChannel = MethodChannel('com.beside.app/window');
  const fgsChannel = MethodChannel('com.beside.app/foreground_service');

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('beside_config_test_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(windowChannel, (call) async => true);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(fgsChannel, (call) async => true);
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(windowChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(fgsChannel, null);
    try {
      if (tempDir.existsSync()) {
        await tempDir.delete(recursive: true);
      }
    } catch (_) {
      try {
        if (tempDir.existsSync()) {
          await tempDir.delete(recursive: true);
        }
      } catch (_) {}
    }
  });

  group('BesideConstants Centralization & Invariants', () {
    test('Free tier limits match code and product specification', () {
      expect(BesideConstants.freeMaxFileSizeBytes, 1048576);
      expect(BesideConstants.freeMaxFilesPerTransfer, 1);
      expect(BesideConstants.freeMaxTextChars, 40);
      expect(BesideConstants.freeMaxTrustedDevices, 1);
    });

    test('Safety bounds and timeouts are bounded', () {
      expect(BesideConstants.approvalTimeout, const Duration(seconds: 60));
      expect(BesideConstants.pairingWindowTimeout, const Duration(seconds: 60));
      expect(BesideConstants.handshakeTimeout, const Duration(seconds: 10));
      expect(BesideConstants.updateCheckTimeout, const Duration(seconds: 10));
      expect(BesideConstants.updatePeriodicInterval, const Duration(hours: 24));
      expect(BesideConstants.quickSendCoalesceDelay, const Duration(milliseconds: 220));
      expect(BesideConstants.maxDeviceNameLength, 64);
      expect(BesideConstants.maxHistoryItems, 500);
      expect(BesideConstants.defaultChunkSizeBytes, 65536);
    });
  });

  group('Corrupted Settings Recovery & Validation', () {
    test('corrupted settings.json is backed up to .corrupt.<timestamp> and resets cleanly', () async {
      final settingsFile = File('${tempDir.path}/settings.json');
      await settingsFile.writeAsString('{{INVALID_JSON_CORRUPTED_BYTES');

      final state = BesideState();
      await state.reloadSettingsForTesting(tempDir.path);

      // Verify corrupt file backup exists
      final files = tempDir.listSync();
      final corruptBackups = files.where(
        (f) => f.path.contains('settings.json.corrupt.'),
      );
      expect(corruptBackups.isNotEmpty, isTrue,
          reason: 'Expected settings.json.corrupt.<timestamp> backup to exist');

      // Verify settings reset safely without crashing
      expect(state.autoAcceptTrusted, isFalse);
      expect(state.hideMessagePreviews, isTrue);
      expect(state.autoCopyReceivedText, isFalse);
      expect(state.checkUpdatesAutomatically, isTrue);
    });

    test('settings.json with non-object root is backed up and resets', () async {
      final settingsFile = File('${tempDir.path}/settings.json');
      await settingsFile.writeAsString('[1, 2, 3, "not an object"]');

      final state = BesideState();
      await state.reloadSettingsForTesting(tempDir.path);

      final files = tempDir.listSync();
      final corruptBackups = files.where(
        (f) => f.path.contains('settings.json.corrupt.'),
      );
      expect(corruptBackups.isNotEmpty, isTrue);
      expect(state.autoAcceptTrusted, isFalse);
    });

    test('deviceName sanitization strips control characters and bounds length', () async {
      final settingsFile = File('${tempDir.path}/settings.json');
      final overlongName = 'AlicePhone_${'A' * 100}\r\n\t\x00Device';
      await settingsFile.writeAsString(jsonEncode({
        'deviceName': overlongName,
        'licenseServerUrl': 'https://custom-license.example.com',
      }));

      final state = BesideState();
      await state.reloadSettingsForTesting(tempDir.path);

      expect(state.customDeviceName, isNotNull);
      expect(state.customDeviceName!.length, lessThanOrEqualTo(BesideConstants.maxDeviceNameLength));
      expect(state.customDeviceName!.contains('\n'), isFalse);
      expect(state.customDeviceName!.contains('\r'), isFalse);
      expect(state.customDeviceName!.contains('\t'), isFalse);
      expect(state.customDeviceName!.contains('\x00'), isFalse);
    });

    test('invalid or empty licenseServerUrl falls back to default', () async {
      final settingsFile = File('${tempDir.path}/settings.json');
      await settingsFile.writeAsString(jsonEncode({
        'licenseServerUrl': 'ftp://not-an-http-url',
      }));

      final state = BesideState();
      await state.reloadSettingsForTesting(tempDir.path);

      // Falls back to safe default
      expect(state.licenseServerUrl, BesideConstants.defaultLicenseServerUrl);
    });
  });

  group('Corrupted History Recovery & Validation', () {
    test('corrupted history.json is backed up to .corrupt.<timestamp> and resets cleanly', () async {
      final historyFile = File('${tempDir.path}/history.json');
      await historyFile.writeAsString('MALFORMED_HISTORY_DATA_!@#\$%');

      final state = BesideState();
      await state.reloadSettingsForTesting(tempDir.path);

      final files = tempDir.listSync();
      final corruptBackups = files.where(
        (f) => f.path.contains('history.json.corrupt.'),
      );
      expect(corruptBackups.isNotEmpty, isTrue,
          reason: 'Expected history.json.corrupt.<timestamp> backup to exist');
      expect(state.history, isEmpty);
    });

    test('history with malformed items loads valid items and skips malformed ones', () async {
      final historyFile = File('${tempDir.path}/history.json');
      final validItem = BesideHistoryItem(
        id: 'hist-1',
        type: HistoryType.file,
        isOutgoing: false,
        peerName: 'Bob Phone',
        peerFingerprint: 'abc123def456',
        title: 'test.png',
        totalBytes: 1024,
        isSuccess: true,
        timestamp: DateTime.now().subtract(const Duration(minutes: 5)),
      );

      final rawList = [
        validItem.toPersistedJson(),
        {'invalid_item': 'missing_all_required_fields'},
        'just_a_string',
      ];
      await historyFile.writeAsString(jsonEncode(rawList));

      final state = BesideState();
      await state.reloadSettingsForTesting(tempDir.path);

      expect(state.history.length, 1);
      expect(state.history.first.title, 'test.png');
    });

    test('history prunes when exceeding maxHistoryItems', () async {
      final state = BesideState();
      await state.reloadSettingsForTesting(tempDir.path);

      for (int i = 0; i < BesideConstants.maxHistoryItems + 20; i++) {
        await state.addHistoryItem(
          BesideHistoryItem(
            id: 'hist-$i',
            type: HistoryType.file,
            isOutgoing: true,
            peerName: 'PC',
            peerFingerprint: 'abc123def456',
            title: 'doc_$i.pdf',
            totalBytes: 2048,
            isSuccess: true,
            timestamp: DateTime.now().add(Duration(seconds: i)),
          ),
          save: i >= BesideConstants.maxHistoryItems,
        );
      }

      expect(state.history.length, BesideConstants.maxHistoryItems);

      // Verify persistence to disk after pruning
      final reloadedState = BesideState();
      await reloadedState.reloadSettingsForTesting(tempDir.path);
      expect(reloadedState.history.length, BesideConstants.maxHistoryItems);
    }, timeout: const Timeout(Duration(minutes: 1)));
  });

  group('Corrupted Chat History Recovery & Validation', () {
    test('corrupted chat_messages.json is backed up to .corrupt.<timestamp> and resets cleanly', () async {
      final chatFile = File('${tempDir.path}/chat_messages.json');
      await chatFile.writeAsString('MALFORMED_CHAT_DATA_!@#\$%^&*');

      final state = BesideState();
      await state.reloadSettingsForTesting(tempDir.path);

      final files = tempDir.listSync();
      final corruptBackups = files.where(
        (f) => f.path.contains('chat_messages.json.corrupt.'),
      );
      expect(corruptBackups.isNotEmpty, isTrue,
          reason: 'Expected chat_messages.json.corrupt.<timestamp> backup to exist');
      expect(state.getChatMessages('peer123'), isEmpty);
      expect(state.totalUnreadChatCount, 0);
    });

    test('chat_messages.json with non-object/non-list root is backed up and resets', () async {
      final chatFile = File('${tempDir.path}/chat_messages.json');
      await chatFile.writeAsString('"just a raw string, not a json map"');

      final state = BesideState();
      await state.reloadSettingsForTesting(tempDir.path);

      final files = tempDir.listSync();
      final corruptBackups = files.where(
        (f) => f.path.contains('chat_messages.json.corrupt.'),
      );
      expect(corruptBackups.isNotEmpty, isTrue);
      expect(state.getChatMessages('peer123'), isEmpty);
    });
  });

  group('Atomic File Write Resilience', () {
    test('safeAtomicWriteString writes via .tmp and leaves no leftover temporary file', () async {
      final state = BesideState();
      final targetFile = File('${tempDir.path}/atomic_sample.json');
      await state.safeAtomicWriteStringForTesting(targetFile, '{"key": "value"}');

      expect(targetFile.existsSync(), isTrue);
      expect(await targetFile.readAsString(), '{"key": "value"}');

      final tmpFile = File('${targetFile.path}.tmp');
      expect(tmpFile.existsSync(), isFalse, reason: 'Temporary .tmp file must be renamed away');

      // Overwrite existing file atomically
      await state.safeAtomicWriteStringForTesting(targetFile, '{"key": "updated_value"}');
      expect(await targetFile.readAsString(), '{"key": "updated_value"}');
      expect(tmpFile.existsSync(), isFalse);
    });

    test('saving settings, history, chat, and peer endpoints uses atomic write without leaving .tmp files', () async {
      final state = BesideState();
      await state.reloadSettingsForTesting(tempDir.path);

      await state.saveSettingsForTesting();
      await state.addHistoryItem(BesideHistoryItem(
        id: 'hist-atomic-1',
        type: HistoryType.text,
        isOutgoing: true,
        peerName: 'Device A',
        peerFingerprint: 'peer_fp_1',
        title: 'Atomic Text',
        totalBytes: 11,
        isSuccess: true,
        timestamp: DateTime.now(),
      ));
      await state.saveChatHistoryForTesting();
      await state.savePeerEndpointsForTesting();

      final files = tempDir.listSync();
      final tmpFiles = files.where((f) => f.path.endsWith('.tmp'));
      expect(tmpFiles, isEmpty, reason: 'No .tmp files should linger after saves');

      expect(File('${tempDir.path}/settings.json').existsSync(), isTrue);
      expect(File('${tempDir.path}/history.json').existsSync(), isTrue);
      expect(File('${tempDir.path}/chat_messages.json').existsSync(), isTrue);
      expect(File('${tempDir.path}/peer_endpoints.json').existsSync(), isTrue);
    });
  });
}
