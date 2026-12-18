import 'dart:io';

import 'package:app_windows/state/config_migration.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tempRoot;

  setUp(() {
    tempRoot = Directory.systemTemp.createTempSync('closr_migration_win_');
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
        .writeAsStringSync('{"deviceName":"My PC"}');
    File('${legacyDir.path}${Platform.pathSeparator}trust_store.json')
        .writeAsStringSync('{"peers":[]}');
    final subDir = Directory('${legacyDir.path}${Platform.pathSeparator}certs')
      ..createSync(recursive: true);
    File('${subDir.path}${Platform.pathSeparator}device.der')
        .writeAsBytesSync([1, 2, 3, 4, 5]);

    final target = '${tempRoot.path}${Platform.pathSeparator}closr_config';
    final resolved = resolveAndMigrateConfigDir(legacyDir.path, target);

    expect(resolved, equals(target));
    expect(
      File('$target${Platform.pathSeparator}settings.json').readAsStringSync(),
      equals('{"deviceName":"My PC"}'),
    );
    expect(
      File('$target${Platform.pathSeparator}trust_store.json').readAsStringSync(),
      equals('{"peers":[]}'),
    );
    expect(
      File('$target${Platform.pathSeparator}certs${Platform.pathSeparator}device.der')
          .readAsBytesSync(),
      equals([1, 2, 3, 4, 5]),
    );
    // Old data must remain intact.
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
        .writeAsStringSync('{"deviceName":"Closr PC"}');

    final resolved = resolveAndMigrateConfigDir(legacy, targetDir.path);
    expect(resolved, equals(targetDir.path));
    expect(
      File('${targetDir.path}${Platform.pathSeparator}settings.json').readAsStringSync(),
      equals('{"deviceName":"Closr PC"}'),
    );
  });

  test('both exist -> prefers closr_config without overwriting or deleting old', () {
    final legacyDir = Directory('${tempRoot.path}${Platform.pathSeparator}beside_config')
      ..createSync(recursive: true);
    File('${legacyDir.path}${Platform.pathSeparator}settings.json')
        .writeAsStringSync('{"deviceName":"Old PC"}');

    final targetDir = Directory('${tempRoot.path}${Platform.pathSeparator}closr_config')
      ..createSync(recursive: true);
    File('${targetDir.path}${Platform.pathSeparator}settings.json')
        .writeAsStringSync('{"deviceName":"New PC"}');

    final resolved = resolveAndMigrateConfigDir(legacyDir.path, targetDir.path);
    expect(resolved, equals(targetDir.path));
    expect(
      File('${targetDir.path}${Platform.pathSeparator}settings.json').readAsStringSync(),
      equals('{"deviceName":"New PC"}'),
    );
    expect(
      File('${legacyDir.path}${Platform.pathSeparator}settings.json').readAsStringSync(),
      equals('{"deviceName":"Old PC"}'),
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
          return false; // Simulate mid-migration failure.
        }
        src.copySync(dst.path);
        return true;
      },
    );

    expect(resolved, equals(legacyDir.path));
    expect(Directory(target).existsSync(), isFalse);
    expect(Directory('$target.migrating').existsSync(), isFalse);
    expect(File('${legacyDir.path}${Platform.pathSeparator}b.txt').existsSync(), isTrue);
  });
}
