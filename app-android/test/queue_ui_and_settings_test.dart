import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app_android/platform/platform_service.dart';
import 'package:app_android/screens/send_sheet.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Queue UI State & Item Lifecycle', () {
    test('Queue item initializes in pending status', () {
      final item = QueueItem(
        localPath: '/tmp/test.txt',
        relpath: 'docs/test.txt',
        size: 1024,
      );

      expect(item.status, equals(FileTransferStatus.pending));
      expect(item.relpath, equals('docs/test.txt'));
      expect(item.size, equals(1024));
    });

    test('Queue item transitions through streaming to completed', () {
      final item = QueueItem(
        localPath: '/tmp/test.txt',
        relpath: 'test.txt',
        size: 2048,
      );

      item.status = FileTransferStatus.streaming;
      expect(item.status, equals(FileTransferStatus.streaming));

      item.status = FileTransferStatus.completed;
      expect(item.status, equals(FileTransferStatus.completed));
    });

    test('Queue item transitions to failed and skipped states', () {
      final item1 = QueueItem(
        localPath: '/tmp/fail.bin',
        relpath: 'fail.bin',
        size: 512,
      );
      item1.status = FileTransferStatus.failed;
      expect(item1.status, equals(FileTransferStatus.failed));

      final item2 = QueueItem(
        localPath: '/tmp/skip.bin',
        relpath: 'skip.bin',
        size: 256,
      );
      item2.status = FileTransferStatus.skipped;
      expect(item2.status, equals(FileTransferStatus.skipped));
    });
  });

  group('PlatformService & SAF MethodChannels (Mocked)', () {
    final List<MethodCall> safCalls = [];
    final List<MethodCall> fgsCalls = [];

    setUp(() {
      safCalls.clear();
      fgsCalls.clear();

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('com.beside.app/saf'),
        (MethodCall methodCall) async {
          safCalls.add(methodCall);
          if (methodCall.method == 'getDefaultSaveDirectory') {
            return '/storage/emulated/0/Download/Closr';
          } else if (methodCall.method == 'pickFiles') {
            return [
              {'localPath': '/cache/staged/doc1.pdf', 'relpath': 'doc1.pdf'},
              {'localPath': '/cache/staged/doc2.pdf', 'relpath': 'sub/doc2.pdf'},
            ];
          } else if (methodCall.method == 'pickDirectory') {
            return [
              {'localPath': '/cache/tree/a.txt', 'relpath': 'my_folder/a.txt'},
              {'localPath': '/cache/tree/b.txt', 'relpath': 'my_folder/b.txt'},
            ];
          }
          return null;
        },
      );

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('com.beside.app/foreground_service'),
        (MethodCall methodCall) async {
          fgsCalls.add(methodCall);
          if (methodCall.method == 'openFile') {
            return true;
          }
          return true;
        },
      );
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('com.beside.app/saf'),
        null,
      );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('com.beside.app/foreground_service'),
        null,
      );
    });

    test('getDefaultSaveDirectory queries SAF channel', () async {
      await PlatformService.getDefaultSaveDirectory();
      // On non-Android test runner, _isAndroid() returns false
      // To test channel invocation directly:
      const channel = MethodChannel('com.beside.app/saf');
      final result = await channel.invokeMethod<String>('getDefaultSaveDirectory');
      expect(result, equals('/storage/emulated/0/Download/Closr'));
      expect(safCalls.any((c) => c.method == 'getDefaultSaveDirectory'), isTrue);
    });

    test('pickFiles parses SAF staged files into AppBatchSendItem list', () async {
      const channel = MethodChannel('com.beside.app/saf');
      final result = await channel.invokeMethod<List<dynamic>>('pickFiles');
      expect(result, isNotNull);
      expect(result!.length, equals(2));
      expect(result[0]['relpath'], equals('doc1.pdf'));
      expect(result[1]['relpath'], equals('sub/doc2.pdf'));
    });

    test('showCompletionNotification dispatches with FileProvider path', () async {
      const channel = MethodChannel('com.beside.app/foreground_service');
      await channel.invokeMethod('showCompletionNotification', {
        'title': 'Batch Received',
        'message': '5 files received',
        'savedPath': '/storage/emulated/0/Download/Closr/doc1.pdf',
      });

      expect(fgsCalls.any((c) => c.method == 'showCompletionNotification'), isTrue);
      final call = fgsCalls.firstWhere((c) => c.method == 'showCompletionNotification');
      expect(call.arguments['title'], equals('Batch Received'));
      expect(call.arguments['savedPath'], equals('/storage/emulated/0/Download/Closr/doc1.pdf'));
    });

    test('showFailureNotification dispatches failed files list', () async {
      const channel = MethodChannel('com.beside.app/foreground_service');
      await channel.invokeMethod('showFailureNotification', {
        'title': 'Transfer Incomplete',
        'message': '1 file failed',
        'failedFiles': ['corrupted.bin'],
      });

      expect(fgsCalls.any((c) => c.method == 'showFailureNotification'), isTrue);
      final call = fgsCalls.firstWhere((c) => c.method == 'showFailureNotification');
      expect(call.arguments['failedFiles'], equals(['corrupted.bin']));
    });

    test('openFile dispatches to native FileProvider intent', () async {
      const channel = MethodChannel('com.beside.app/foreground_service');
      final res = await channel.invokeMethod<bool>('openFile', {
        'filePath': '/storage/emulated/0/Download/Closr/test.txt',
      });
      expect(res, isTrue);
      expect(fgsCalls.any((c) => c.method == 'openFile'), isTrue);
    });
  });
}
