import 'dart:io';

import 'package:app_android/state/config_migration.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tempRoot;

  setUp(() {
    tempRoot = Directory.systemTemp.createTempSync('closr_migration_android_');
  });

  tearDown(() {
    if (tempRoot.existsSync()) {
      tempRoot.deleteSync(recursive: true);
    }
  });

  test('neither old nor new exists -> creates closr_config and returns it', () {
    final legacy = '${tempRoot.path}${Platform.pathSeparator}beside_config';
    final target = '${tempRoot.path}${Platform.pathSeparator}closr_config';

    final resolved = resolveAndMigrateConfigDir(legacy, target);
    expect(resolved, equals(target));
    expect(Directory(target).existsSync(), isTrue);
    expect(Directory(legacy).existsSync(), isFalse);
  });

  test('old data only -> copies and verifies into closr_config without deleting old', () {
    final legacyDir = Directory('${tempRoot.path}${Platform.pathSeparator}beside_config')
      ..createSync(recursive: true);
    File('${legacyDir.path}${Platform.pathSeparator}settings.json')
        .writeAsStringSync('{"deviceName":"My Phone"}');

    final target = '${tempRoot.path}${Platform.pathSeparator}closr_config';
    final resolved = resolveAndMigrateConfigDir(legacyDir.path, target);

    expect(resolved, equals(target));
    expect(
      File('$target${Platform.pathSeparator}settings.json').readAsStringSync(),
      equals('{"deviceName":"My Phone"}'),
    );
    expect(
      File('${legacyDir.path}${Platform.pathSeparator}settings.json').existsSync(),
      isTrue,
    );
  });

  test('new data only -> returns closr_config untouched', () {
    final legacy = '${tempRoot.path}${Platform.pathSeparator}beside_config';
    final targetDir = Directory('${tempRoot.path}${Platform.pathSeparator}closr_config')
      ..createSync(recursive: true);
    File('${targetDir.path}${Platform.pathSeparator}settings.json')
        .writeAsStringSync('{"deviceName":"Closr Phone"}');

    final resolved = resolveAndMigrateConfigDir(legacy, targetDir.path);
    expect(resolved, equals(targetDir.path));
  });

  test('both exist -> prefers closr_config without overwriting or deleting old', () {
    final legacyDir = Directory('${tempRoot.path}${Platform.pathSeparator}beside_config')
      ..createSync(recursive: true);
    File('${legacyDir.path}${Platform.pathSeparator}settings.json')
        .writeAsStringSync('{"deviceName":"Old Phone"}');

    final targetDir = Directory('${tempRoot.path}${Platform.pathSeparator}closr_config')
      ..createSync(recursive: true);
    File('${targetDir.path}${Platform.pathSeparator}settings.json')
        .writeAsStringSync('{"deviceName":"New Phone"}');

    final resolved = resolveAndMigrateConfigDir(legacyDir.path, targetDir.path);
    expect(resolved, equals(targetDir.path));
    expect(
      File('${targetDir.path}${Platform.pathSeparator}settings.json').readAsStringSync(),
      equals('{"deviceName":"New Phone"}'),
    );
    expect(
      File('${legacyDir.path}${Platform.pathSeparator}settings.json').existsSync(),
      isTrue,
    );
  });

  test('partial copy failure -> cleans staging, falls back to beside_config, no crash', () {
    final legacyDir = Directory('${tempRoot.path}${Platform.pathSeparator}beside_config')
      ..createSync(recursive: true);
    File('${legacyDir.path}${Platform.pathSeparator}a.txt').writeAsStringSync('alpha');
    File('${legacyDir.path}${Platform.pathSeparator}b.txt').writeAsStringSync('beta');

    final target = '${tempRoot.path}${Platform.pathSeparator}closr_config';
    var calls = 0;
    final resolved = resolveAndMigrateConfigDir(
      legacyDir.path,
      target,
      copyFileOverride: (src, dst) {
        calls++;
        if (calls == 2) {
          return false;
        }
        src.copySync(dst.path);
        return true;
      },
    );

    expect(resolved, equals(legacyDir.path));
    expect(Directory(target).existsSync(), isFalse);
    expect(Directory('$target.migrating').existsSync(), isFalse);
  });
}
