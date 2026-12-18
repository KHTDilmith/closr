import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:app_windows/platform/platform_service.dart';

void main() {
  group('PlatformService.computeTreeRelpath Unit Tests', () {
    late Directory tempRoot;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('relpath_unit_test_');
    });

    tearDown(() {
      try {
        tempRoot.deleteSync(recursive: true);
      } catch (_) {}
    });

    test('preserves root folder name in relpath with forward slashes', () {
      final selectedFolder = Directory('${tempRoot.path}${Platform.pathSeparator}MyFolder');
      selectedFolder.createSync(recursive: true);

      final testFile = File('${selectedFolder.path}${Platform.pathSeparator}sub${Platform.pathSeparator}document.pdf');
      testFile.parent.createSync(recursive: true);
      testFile.writeAsStringSync('dummy content');

      final relpath = PlatformService.computeTreeRelpath(
        filePath: testFile.path,
        rootDirPath: selectedFolder.path,
      );

      // Must be "MyFolder/sub/document.pdf"
      expect(relpath, equals('MyFolder/sub/document.pdf'));
      expect(relpath.contains('\\'), isFalse, reason: 'Must not contain Windows backslashes');
    });

    test('handles single-level root folder file', () {
      final selectedFolder = Directory('${tempRoot.path}${Platform.pathSeparator}Archive');
      selectedFolder.createSync(recursive: true);

      final testFile = File('${selectedFolder.path}${Platform.pathSeparator}readme.txt');
      testFile.writeAsStringSync('hello world');

      final relpath = PlatformService.computeTreeRelpath(
        filePath: testFile.path,
        rootDirPath: selectedFolder.path,
      );

      expect(relpath, equals('Archive/readme.txt'));
    });

    test('handles deeply nested subdirectories cleanly', () {
      final selectedFolder = Directory('${tempRoot.path}${Platform.pathSeparator}Project');
      selectedFolder.createSync(recursive: true);

      final testFile = File(
        '${selectedFolder.path}${Platform.pathSeparator}src${Platform.pathSeparator}deep${Platform.pathSeparator}nested${Platform.pathSeparator}code.dart',
      );
      testFile.parent.createSync(recursive: true);
      testFile.writeAsStringSync('void main() {}');

      final relpath = PlatformService.computeTreeRelpath(
        filePath: testFile.path,
        rootDirPath: selectedFolder.path,
      );

      expect(relpath, equals('Project/src/deep/nested/code.dart'));
    });

    test('handles filenames with special characters without corruption', () {
      final selectedFolder = Directory('${tempRoot.path}${Platform.pathSeparator}Special Folder');
      selectedFolder.createSync(recursive: true);

      final testFile = File(
        '${selectedFolder.path}${Platform.pathSeparator}invoice & report (1) %20.pdf',
      );
      testFile.writeAsStringSync('data');

      final relpath = PlatformService.computeTreeRelpath(
        filePath: testFile.path,
        rootDirPath: selectedFolder.path,
      );

      expect(relpath, equals('Special Folder/invoice & report (1) %20.pdf'));
    });
  });
}
