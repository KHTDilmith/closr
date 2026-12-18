import 'dart:io';

/// One-time, non-destructive copy-then-verify migration from legacy
/// `beside_config` to `closr_config`.
///
/// Handles all 4 states:
/// 1. Neither exists -> creates [targetDirPath] and returns it.
/// 2. New [targetDirPath] only -> returns [targetDirPath].
/// 3. Both exist -> returns [targetDirPath] without overwriting or deleting old data.
/// 4. Old [legacyDirPath] only -> copies into a staging `.migrating` directory,
///    verifies every file's existence and byte length, then renames to
///    [targetDirPath]. Never deletes [legacyDirPath]. If copy or verification
///    fails partway, cleans staging and falls back to [legacyDirPath].
String resolveAndMigrateConfigDir(
  String legacyDirPath,
  String targetDirPath, {
  bool Function(File src, File dst)? copyFileOverride,
}) {
  final targetDir = Directory(targetDirPath);
  if (targetDir.existsSync()) {
    return targetDirPath;
  }

  final legacyDir = Directory(legacyDirPath);
  if (!legacyDir.existsSync()) {
    targetDir.createSync(recursive: true);
    return targetDirPath;
  }

  final stagingPath = '$targetDirPath.migrating';
  final stagingDir = Directory(stagingPath);
  try {
    if (stagingDir.existsSync()) {
      stagingDir.deleteSync(recursive: true);
    }
    stagingDir.createSync(recursive: true);

    final copiedFiles = <(File, File)>[];
    for (final entity in legacyDir.listSync(recursive: true, followLinks: false)) {
      final rel = _relativePath(legacyDir.path, entity.path);
      if (rel.isEmpty) continue;
      final destPath = '$stagingPath${Platform.pathSeparator}$rel';
      if (entity is Directory) {
        Directory(destPath).createSync(recursive: true);
      } else if (entity is File) {
        final dstFile = File(destPath);
        dstFile.parent.createSync(recursive: true);
        if (copyFileOverride != null) {
          final ok = copyFileOverride(entity, dstFile);
          if (!ok) {
            throw const FileSystemException('Copy override returned false');
          }
        } else {
          entity.copySync(destPath);
        }
        copiedFiles.add((entity, dstFile));
      }
    }

    // Verify every copied file exists and matches source byte length.
    for (final pair in copiedFiles) {
      final src = pair.$1;
      final dst = pair.$2;
      if (!dst.existsSync() || dst.lengthSync() != src.lengthSync()) {
        throw FileSystemException(
          'Migration verification failed for ${dst.path}',
          dst.path,
        );
      }
    }

    stagingDir.renameSync(targetDirPath);
    return targetDirPath;
  } catch (_) {
    try {
      if (stagingDir.existsSync()) {
        stagingDir.deleteSync(recursive: true);
      }
    } catch (_) {}
    return legacyDirPath;
  }
}

String _relativePath(String baseDir, String fullPath) {
  final normalizedBase = baseDir.endsWith(Platform.pathSeparator)
      ? baseDir
      : '$baseDir${Platform.pathSeparator}';
  if (fullPath.startsWith(normalizedBase)) {
    return fullPath.substring(normalizedBase.length);
  }
  return '';
}
