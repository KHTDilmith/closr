import 'dart:io';
import 'package:file_selector/file_selector.dart' as fs;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import '../src/rust/api/app_api.dart';
import 'foreground_service.dart';
import 'network_locks.dart';

class PlatformService {
  static const MethodChannel _safChannel = MethodChannel('com.beside.app/saf');
  static const MethodChannel _fgsChannel =
      MethodChannel('com.beside.app/foreground_service');
  static const MethodChannel _windowChannel =
      MethodChannel('com.beside.app/window');

  static void Function(String action)? _onTrayAction;
  static void Function(List<String> args)? _onExternalCommandLineArgs;
  static void Function(Map<String, String> payload)? _onToastAction;
  static void Function(SharedPayload payload)? _onExternalSharePayload;
  static bool _windowChannelInitialized = false;
  static bool _safChannelInitialized = false;

  /// Registers callbacks for Windows system tray menu actions, close-to-tray
  /// events, native Windows toast activations, secondary-instance IPC
  /// command-line arguments, and Android Share Sheet (`ACTION_SEND` / `ACTION_SEND_MULTIPLE`) payloads.
  static void initializeWindowChannel({
    required void Function(String action) onTrayAction,
    void Function(List<String> args)? onExternalCommandLineArgs,
    void Function(Map<String, String> payload)? onToastAction,
    void Function(SharedPayload payload)? onExternalSharePayload,
  }) {
    _onTrayAction = onTrayAction;
    _onExternalCommandLineArgs = onExternalCommandLineArgs;
    _onToastAction = onToastAction;
    _onExternalSharePayload = onExternalSharePayload;

    if (!_safChannelInitialized) {
      _safChannelInitialized = true;
      _safChannel.setMethodCallHandler((call) async {
        if (call.method == 'onExternalSharePayload') {
          final parsed = SharedPayload.fromMap(call.arguments);
          if (parsed != null) {
            _onExternalSharePayload?.call(parsed);
          }
        }
      });
    }

    if (_windowChannelInitialized) return;
    _windowChannelInitialized = true;

    _windowChannel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'onTrayAction':
          final args = call.arguments as Map?;
          final action = args?['action'] as String?;
          if (action != null) {
            _onTrayAction?.call(action);
          }
          break;
        case 'onExternalCommandLineArgs':
          final args = call.arguments as Map?;
          final rawList = args?['args'] as List?;
          if (rawList != null) {
            final parsed = rawList
                .map((e) => e?.toString() ?? '')
                .where((s) => s.isNotEmpty)
                .toList();
            if (parsed.isNotEmpty) {
              _onExternalCommandLineArgs?.call(parsed);
            }
          }
          break;
        case 'onToastAction':
          final args = call.arguments as Map?;
          if (args != null) {
            final payload = <String, String>{};
            args.forEach((key, value) {
              if (key != null && value != null) {
                payload[key.toString()] = value.toString();
              }
            });
            if (payload.isNotEmpty) {
              _onToastAction?.call(payload);
            }
          }
          break;
        case 'onExternalSharePayload':
          final parsed = SharedPayload.fromMap(call.arguments);
          if (parsed != null) {
            _onExternalSharePayload?.call(parsed);
          }
          break;
      }
    });
  }

  /// Retrieves any initial Android Share Sheet (`ACTION_SEND` / `ACTION_SEND_MULTIPLE`)
  /// payload queued during activity launch.
  static Future<SharedPayload?> getInitialSharedPayload() async {
    if (!_isAndroid()) return null;
    try {
      final res =
          await _safChannel.invokeMethod<dynamic>('getInitialSharedPayload');
      return SharedPayload.fromMap(res);
    } catch (e) {
      debugPrint('PlatformService.getInitialSharedPayload error: $e');
      return null;
    }
  }

  /// Cleans up temporary share staging files in the Android cache directory after transfer completion.
  static Future<void> cleanupShareStaging({String? stagingDir}) async {
    if (!_isAndroid()) return;
    try {
      await _safChannel.invokeMethod('cleanupShareStaging', {
        'stagingDir': stagingDir,
      });
    } catch (e) {
      debugPrint('PlatformService.cleanupShareStaging error: $e');
    }
  }

  /// Sweeps orphan share and staging directories in the Android cache directory.
  /// Only deletes directories older than [maxAge] (defaults to 1 hour).
  static Future<void> sweepOrphanStagingDirs({
    Duration maxAge = const Duration(hours: 1),
  }) async {
    if (!_isAndroid()) return;
    try {
      await _safChannel.invokeMethod('sweepOrphanStagingDirs', {
        'maxAgeMillis': maxAge.inMilliseconds,
      });
    } catch (e) {
      debugPrint('PlatformService.sweepOrphanStagingDirs error: $e');
    }
  }

  /// Returns true if Android battery optimizations are ignored for Beside.
  static Future<bool> isIgnoringBatteryOptimizations() =>
      NetworkLocksService.isIgnoringBatteryOptimizations();

  /// Opens the Android battery optimization exemption request or settings screen.
  static Future<bool> requestIgnoreBatteryOptimizations() =>
      NetworkLocksService.requestIgnoreBatteryOptimizations();

  /// Shows and brings the native Windows main window to the foreground.
  static Future<void> showWindow() async {
    if (!_isWindows()) return;
    try {
      await _windowChannel.invokeMethod('showWindow');
    } catch (e) {
      debugPrint('PlatformService.showWindow error: $e');
    }
  }

  /// Hides the native Windows main window to the system tray.
  static Future<void> hideWindow() async {
    if (!_isWindows()) return;
    try {
      await _windowChannel.invokeMethod('hideWindow');
    } catch (e) {
      debugPrint('PlatformService.hideWindow error: $e');
    }
  }

  /// Returns true if the native Windows main window is currently visible.
  static Future<bool> isWindowVisible() async {
    if (!_isWindows()) return true;
    try {
      final res = await _windowChannel.invokeMethod<bool>('isWindowVisible');
      return res ?? true;
    } catch (e) {
      debugPrint('PlatformService.isWindowVisible error: $e');
      return true;
    }
  }

  /// Exits the Windows application completely, removing the tray icon.
  static Future<void> quitApplication() async {
    if (!_isWindows()) return;
    try {
      await _windowChannel.invokeMethod('quitApplication');
    } catch (e) {
      debugPrint('PlatformService.quitApplication error: $e');
    }
  }

  /// Synchronizes the Windows system tray checkmarks and tooltip with app state.
  static Future<void> updateTrayState({
    required bool receivingPaused,
    required bool autoAccept,
    required String tooltip,
    String? updateAvailableVersion,
  }) async {
    if (!_isWindows()) return;
    try {
      await _windowChannel.invokeMethod('updateTrayState', {
        'receivingPaused': receivingPaused,
        'autoAccept': autoAccept,
        'tooltip': tooltip,
        'updateAvailableVersion': updateAvailableVersion ?? '',
      });
    } catch (e) {
      debugPrint('PlatformService.updateTrayState error: $e');
    }
  }

  /// Shows a system tray balloon notification (used for the one-time close-to-tray hint).
  static Future<void> showTrayBalloon({
    required String title,
    required String body,
  }) async {
    if (!_isWindows()) return;
    try {
      await _windowChannel.invokeMethod('showTrayBalloon', {
        'title': title,
        'body': body,
      });
    } catch (e) {
      debugPrint('PlatformService.showTrayBalloon error: $e');
    }
  }

  /// Reads whether "Start with Windows" is registered in HKCU\...\Run.
  static Future<bool> getStartWithWindows() async {
    if (!_isWindows()) return false;
    try {
      final res = await _windowChannel.invokeMethod<bool>('getStartWithWindows');
      return res ?? false;
    } catch (e) {
      debugPrint('PlatformService.getStartWithWindows error: $e');
      return false;
    }
  }

  /// Updates the per-user "Start with Windows" registration (`"<exe>" --minimized` in HKCU\...\Run).
  static Future<bool> setStartWithWindows(bool enabled) async {
    if (!_isWindows()) return false;
    try {
      final res = await _windowChannel.invokeMethod<bool>(
        'setStartWithWindows',
        {'enabled': enabled},
      );
      return res ?? false;
    } catch (e) {
      debugPrint('PlatformService.setStartWithWindows error: $e');
      return false;
    }
  }

  /// Reads whether the "Send with Closr" Windows Explorer context menu is registered in HKCU.
  static Future<bool> getExplorerContextMenu() async {
    if (!_isWindows()) return false;
    try {
      final res =
          await _windowChannel.invokeMethod<bool>('getExplorerContextMenu');
      return res ?? false;
    } catch (e) {
      debugPrint('PlatformService.getExplorerContextMenu error: $e');
      return false;
    }
  }

  /// Registers or removes the per-user "Send with Closr" Windows Explorer context menu
  /// (`HKCU\Software\Classes\*\shell\Beside`, `Directory\shell\Beside`, and `SendTo\Beside.lnk`).
  static Future<bool> setExplorerContextMenu(bool enabled) async {
    if (!_isWindows()) return false;
    try {
      final res = await _windowChannel.invokeMethod<bool>(
        'setExplorerContextMenu',
        {'enabled': enabled},
      );
      return res ?? false;
    } catch (e) {
      debugPrint('PlatformService.setExplorerContextMenu error: $e');
      return false;
    }
  }

  /// Resolves a list of CLI / Explorer context-menu file and folder paths into
  /// individual files while preserving folder structure via [computeTreeRelpath].
  /// Supports long paths (`\\?\`), Unicode/special characters, and deduplication.
  static QuickSendResolution resolvePathsForQuickSend(List<String> rawPaths) {
    final List<QuickSendResolvedItem> items = [];
    final List<String> missingPaths = [];
    final Set<String> seenLocalPaths = {};
    bool containsDirectory = false;

    for (final raw in rawPaths) {
      String cleaned = raw.trim();
      if (cleaned.isEmpty) continue;
      if (cleaned == '--minimized' ||
          cleaned == '--show' ||
          cleaned == '--toast-activated' ||
          cleaned == '-Embedding') {
        continue;
      }
      if (cleaned.length >= 2 &&
          cleaned.startsWith('"') &&
          cleaned.endsWith('"')) {
        cleaned = cleaned.substring(1, cleaned.length - 1).trim();
      }
      if (cleaned.isEmpty) continue;

      final displayPath = cleaned.startsWith(r'\\?\')
          ? cleaned.substring(4)
          : cleaned;

      File file = File(cleaned);
      Directory dir = Directory(cleaned);
      bool isFile = false;
      bool isDir = false;

      try {
        isFile = file.existsSync();
        if (!isFile) {
          isDir = dir.existsSync();
        }
      } catch (_) {}

      // Fallback with Windows extended-length path prefix (`\\?\`) for paths > 260 chars
      if (!isFile &&
          !isDir &&
          !kIsWeb &&
          Platform.isWindows &&
          !cleaned.startsWith(r'\\?\') &&
          cleaned.length >= 240) {
        final longPath = r'\\?\' + cleaned;
        try {
          final longFile = File(longPath);
          final longDir = Directory(longPath);
          if (longFile.existsSync()) {
            file = longFile;
            isFile = true;
          } else if (longDir.existsSync()) {
            dir = longDir;
            isDir = true;
          }
        } catch (_) {}
      }

      if (isFile) {
        final normKey = Platform.isWindows
            ? file.path.toLowerCase()
            : file.path;
        if (seenLocalPaths.add(normKey)) {
          final segments = displayPath
              .split(RegExp(r'[\\/]'))
              .where((s) => s.isNotEmpty)
              .toList();
          final fileName = segments.isNotEmpty ? segments.last : 'file';
          int size = 0;
          try {
            size = file.lengthSync();
          } catch (_) {}
          items.add(QuickSendResolvedItem(
            localPath: file.path,
            relpath: fileName,
            sizeBytes: size,
            fromDirectory: false,
          ));
        }
      } else if (isDir) {
        containsDirectory = true;
        try {
          final entities = dir.listSync(recursive: true, followLinks: false);
          final files = entities.whereType<File>().toList()
            ..sort((a, b) => a.path.compareTo(b.path));
          final cleanRoot = dir.path.startsWith(r'\\?\')
              ? dir.path.substring(4)
              : dir.path;
          for (final entity in files) {
            final normKey = Platform.isWindows
                ? entity.path.toLowerCase()
                : entity.path;
            if (!seenLocalPaths.add(normKey)) continue;
            final cleanEntityPath = entity.path.startsWith(r'\\?\')
                ? entity.path.substring(4)
                : entity.path;
            final relpath = computeTreeRelpath(
              filePath: cleanEntityPath,
              rootDirPath: cleanRoot,
            );
            int size = 0;
            try {
              size = entity.lengthSync();
            } catch (_) {}
            items.add(QuickSendResolvedItem(
              localPath: entity.path,
              relpath: relpath,
              sizeBytes: size,
              fromDirectory: true,
            ));
          }
        } catch (_) {
          missingPaths.add(displayPath);
        }
      } else {
        missingPaths.add(displayPath);
      }
    }

    return QuickSendResolution(
      items: items,
      missingPaths: missingPaths,
      containsDirectory: containsDirectory,
    );
  }

  /// Retrieves any initial non-flag command-line arguments passed at startup.
  static Future<List<String>> getInitialCommandLineArgs() async {
    if (!_isWindows()) return [];
    try {
      final res = await _windowChannel.invokeMethod<List<dynamic>>(
        'getInitialCommandLineArgs',
      );
      if (res == null) return [];
      return res
          .map((e) => e?.toString() ?? '')
          .where((s) => s.isNotEmpty)
          .toList();
    } catch (e) {
      debugPrint('PlatformService.getInitialCommandLineArgs error: $e');
      return [];
    }
  }

  /// Dynamically updates the native window title bar on Windows or system bars on Android
  /// to match the active theme.
  static Future<void> setWindowTheme(bool isDark) async {
    if (_isWindows()) {
      try {
        await _windowChannel.invokeMethod('setWindowTheme', {'isDark': isDark});
      } catch (e) {
        debugPrint('PlatformService.setWindowTheme windows error: $e');
      }
    } else if (_isAndroid()) {
      try {
        SystemChrome.setSystemUIOverlayStyle(
          SystemUiOverlayStyle(
            statusBarColor: Colors.transparent,
            statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
            systemNavigationBarColor:
                isDark ? const Color(0xFF0C0D10) : const Color(0xFFF8F9FA),
            systemNavigationBarIconBrightness:
                isDark ? Brightness.light : Brightness.dark,
            systemNavigationBarDividerColor: Colors.transparent,
          ),
        );
      } catch (e) {
        debugPrint('PlatformService.setWindowTheme android error: $e');
      }
    }
  }

  static bool _isAndroid() {
    return !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  }

  static bool _isWindows() {
    return !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
  }

  /// Requests notification permission on Android 13+ (API 33+).
  static Future<void> requestNotificationPermission() async {
    await ForegroundTransferService.requestNotificationPermission();
  }

  /// Gets the persistent default save directory (Downloads/Beside on Android & Windows).
  static Future<String?> getDefaultSaveDirectory() async {
    if (_isAndroid()) {
      try {
        final res = await _safChannel.invokeMethod<String>('getDefaultSaveDirectory');
        return res;
      } catch (e) {
        debugPrint('PlatformService.getDefaultSaveDirectory error: $e');
        return null;
      }
    } else if (_isWindows()) {
      try {
        final downloadsDir = await getDownloadsDirectory();
        if (downloadsDir != null) {
          final closrDir = Directory('${downloadsDir.path}\\Closr');
          if (!closrDir.existsSync()) {
            closrDir.createSync(recursive: true);
          }
          return closrDir.path;
        }
      } catch (e) {
        debugPrint('PlatformService.getDefaultSaveDirectory windows error: $e');
      }
      final userProfile = Platform.environment['USERPROFILE'];
      if (userProfile != null && userProfile.isNotEmpty) {
        final closrDir = Directory('$userProfile\\Downloads\\Closr');
        if (!closrDir.existsSync()) {
          closrDir.createSync(recursive: true);
        }
        return closrDir.path;
      }
    }
    return null;
  }

  /// Opens the file picker with multi-selection enabled.
  static Future<List<AppBatchSendItem>> pickFiles() async {
    if (_isAndroid()) {
      try {
        final res = await _safChannel.invokeMethod<List<dynamic>>('pickFiles');
        if (res == null) return [];
        return res.map((item) {
          final map = Map<String, dynamic>.from(item as Map);
          return AppBatchSendItem(
            localPath: map['localPath'] as String? ?? '',
            relpath: map['relpath'] as String? ?? '',
          );
        }).toList();
      } catch (e) {
        debugPrint('PlatformService.pickFiles error: $e');
        return [];
      }
    } else if (_isWindows()) {
      try {
        final files = await fs.openFiles();
        if (files.isEmpty) return [];
        return files.map((file) {
          return AppBatchSendItem(
            localPath: file.path,
            relpath: file.name,
          );
        }).toList();
      } catch (e) {
        debugPrint('PlatformService.pickFiles windows error: $e');
        return [];
      }
    }
    return [];
  }

  /// Computes the normalized relative path for a file inside a selected directory tree,
  /// preserving the root folder name with forward slashes (e.g., "my_folder/sub/file.txt").
  static String computeTreeRelpath({
    required String filePath,
    required String rootDirPath,
  }) {
    final rootDir = Directory(rootDirPath);
    final parentPath = rootDir.parent.path;
    String rel = filePath;
    if (rel.startsWith(parentPath)) {
      rel = rel.substring(parentPath.length);
      if (rel.startsWith('\\') || rel.startsWith('/')) {
        rel = rel.substring(1);
      }
    } else {
      rel = Uri.file(filePath).pathSegments.isNotEmpty
          ? Uri.file(filePath).pathSegments.last
          : 'file';
    }
    return rel.replaceAll('\\', '/');
  }

  /// Opens the directory picker with recursive file discovery.
  static Future<List<AppBatchSendItem>> pickFolder() => pickDirectory();
  static Future<List<AppBatchSendItem>> pickDirectory() async {
    if (_isAndroid()) {
      try {
        final res = await _safChannel.invokeMethod<List<dynamic>>('pickDirectory');
        if (res == null) return [];
        return res.map((item) {
          final map = Map<String, dynamic>.from(item as Map);
          return AppBatchSendItem(
            localPath: map['localPath'] as String? ?? '',
            relpath: map['relpath'] as String? ?? '',
          );
        }).toList();
      } catch (e) {
        debugPrint('PlatformService.pickDirectory error: $e');
        return [];
      }
    } else if (_isWindows()) {
      try {
        final dirPath = await fs.getDirectoryPath();
        if (dirPath == null) return [];
        final dir = Directory(dirPath);
        if (!dir.existsSync()) return [];
        final List<AppBatchSendItem> items = [];
        final entities = dir.listSync(recursive: true, followLinks: false);
        for (final entity in entities) {
          if (entity is File) {
            items.add(AppBatchSendItem(
              localPath: entity.path,
              relpath: computeTreeRelpath(
                filePath: entity.path,
                rootDirPath: dirPath,
              ),
            ));
          }
        }
        return items;
      } catch (e) {
        debugPrint('PlatformService.pickDirectory windows error: $e');
        return [];
      }
    }
    return [];
  }

  /// Lets the user choose a custom directory on desktop.
  static Future<String?> pickSaveDirectory() async {
    if (_isWindows()) {
      try {
        return await fs.getDirectoryPath();
      } catch (e) {
        debugPrint('PlatformService.pickSaveDirectory error: $e');
      }
    }
    return null;
  }

  /// Opens a received file using Android FileProvider or Windows Explorer / Shell.
  static Future<bool> openFile(String filePath) async {
    if (_isAndroid()) {
      try {
        final res = await _fgsChannel.invokeMethod<bool>('openFile', {
          'filePath': filePath,
        });
        return res ?? false;
      } catch (e) {
        debugPrint('PlatformService.openFile error: $e');
        return false;
      }
    } else if (_isWindows()) {
      try {
        final file = File(filePath);
        if (file.existsSync()) {
          final result = await Process.run('explorer.exe', [file.absolute.path]);
          return result.exitCode == 0;
        }
        final dir = Directory(filePath);
        if (dir.existsSync()) {
          final result = await Process.run('explorer.exe', [dir.absolute.path]);
          return result.exitCode == 0;
        }
        return false;
      } catch (e) {
        debugPrint('PlatformService.openFile windows error: $e');
        return false;
      }
    }
    return false;
  }

  /// Opens a folder in Windows File Explorer or Android file manager without shelling out via cmd.exe.
  static Future<void> openFolder(String folderPath) => openExplorer(folderPath);
  static Future<void> openExplorer(String folderPath) async {
    if (_isWindows()) {
      try {
        final dir = Directory(folderPath);
        final file = File(folderPath);
        if (!dir.existsSync() && !file.existsSync()) {
          try {
            dir.createSync(recursive: true);
          } catch (_) {}
        }
        final targetPath = dir.existsSync()
            ? dir.absolute.path
            : (file.existsSync() ? file.parent.absolute.path : folderPath);
        // Direct invocation of explorer.exe without cmd.exe avoids command line injection
        await Process.run('explorer.exe', [targetPath]);
      } catch (e) {
        debugPrint('PlatformService.openExplorer error: $e');
      }
    } else if (_isAndroid()) {
      try {
        await _fgsChannel.invokeMethod<bool>('openFolder', {
          'folderPath': folderPath,
        });
      } catch (e) {
        debugPrint('PlatformService.openFolder error: $e');
      }
    }
  }

  /// Reveals a specific file inside Windows File Explorer using the native
  /// Win32 shell API (`SHOpenFolderAndSelectItems`), or reveals the containing
  /// folder in the Android file manager.
  static Future<void> revealFileInFolder(String filePath) async {
    if (_isWindows()) {
      try {
        final file = File(filePath);
        if (file.existsSync()) {
          final ok = await _windowChannel.invokeMethod<bool>(
            'revealFileInFolder',
            {'path': file.absolute.path},
          );
          if (ok == true) return;
        }
        final parent = file.parent;
        if (parent.existsSync()) {
          await openExplorer(parent.absolute.path);
        }
      } catch (e) {
        debugPrint('PlatformService.revealFileInFolder error: $e');
      }
    } else if (_isAndroid()) {
      await openFolder(filePath);
    }
  }

  /// Opens an HTTPS URL in the default browser on Windows or Android.
  static Future<bool> openUrl(String url) async {
    final uri = Uri.tryParse(url.trim());
    if (uri == null ||
        uri.scheme.toLowerCase() != 'https' ||
        uri.host.trim().isEmpty) {
      debugPrint('PlatformService.openUrl blocked non-HTTPS URL');
      return false;
    }
    final safeUrl = uri.toString();
    if (_isWindows()) {
      try {
        final res = await _windowChannel.invokeMethod<bool>(
          'openUrl',
          {'url': safeUrl},
        );
        return res ?? false;
      } catch (e) {
        debugPrint('PlatformService.openUrl windows error: $e');
        return false;
      }
    } else if (_isAndroid()) {
      try {
        final res =
            await _safChannel.invokeMethod<bool>('openUrl', {'url': safeUrl});
        return res ?? false;
      } catch (e) {
        debugPrint('PlatformService.openUrl android error: $e');
        return false;
      }
    }
    return false;
  }

  /// Shows an interactive Windows native toast for an incoming transfer request
  /// with Accept and Decline buttons.
  static Future<void> showIncomingTransferToast({
    required String transferId,
    required String title,
    required String body,
  }) async {
    if (!_isWindows()) return;
    try {
      await _windowChannel.invokeMethod('showIncomingTransferToast', {
        'transferId': transferId,
        'title': title,
        'body': body,
      });
    } catch (e) {
      debugPrint('PlatformService.showIncomingTransferToast error: $e');
    }
  }

  /// Shows a coalesced Windows native toast when multiple transfer requests are queued.
  static Future<void> showPendingSummaryToast({
    required int pendingCount,
    required String latestSender,
  }) async {
    if (!_isWindows()) return;
    try {
      await _windowChannel.invokeMethod('showPendingSummaryToast', {
        'pendingCount': pendingCount,
        'latestSender': latestSender,
      });
    } catch (e) {
      debugPrint('PlatformService.showPendingSummaryToast error: $e');
    }
  }

  /// Dismisses a Windows toast notification by tag.
  static Future<void> dismissWindowsToast({
    required String tag,
  }) async {
    if (!_isWindows()) return;
    try {
      await _windowChannel.invokeMethod('dismissToast', {
        'tag': tag,
      });
    } catch (e) {
      debugPrint('PlatformService.dismissWindowsToast error: $e');
    }
  }

  /// Shows completion notification (Android foreground notification or Windows native toast).
  static Future<void> showCompletionNotification({
    required String title,
    required String message,
    String? savedPath,
    String? transferId,
    bool isText = false,
    String? textContent,
    bool isDirectory = false,
  }) async {
    if (_isAndroid()) {
      try {
        await _fgsChannel.invokeMethod('showCompletionNotification', {
          'title': title,
          'message': message,
          'savedPath': savedPath,
          'transferId': transferId,
          'isText': isText,
          'textContent': textContent,
        });
      } catch (e) {
        debugPrint('PlatformService.showCompletionNotification error: $e');
      }
    } else if (_isWindows()) {
      try {
        await _windowChannel.invokeMethod('showCompletionToast', {
          'transferId': transferId ?? 'completed',
          'title': title,
          'body': message,
          'isText': isText,
          'isDirectory': isDirectory,
          'savedPath': savedPath ?? '',
        });
      } catch (e) {
        debugPrint('PlatformService.showCompletionToast error: $e');
      }
    }
  }

  /// Shows failure summary notification when transfers fail (Android or Windows).
  static Future<void> showFailureNotification({
    required String title,
    required String message,
    List<String>? failedFiles,
    String? transferId,
  }) async {
    if (_isAndroid()) {
      try {
        await _fgsChannel.invokeMethod('showFailureNotification', {
          'title': title,
          'message': message,
          'failedFiles': failedFiles,
          'transferId': transferId,
        });
      } catch (e) {
        debugPrint('PlatformService.showFailureNotification error: $e');
      }
    } else if (_isWindows()) {
      try {
        await _windowChannel.invokeMethod('showFailureToast', {
          'transferId': transferId ?? 'failed',
          'title': title,
          'body': message,
        });
      } catch (e) {
        debugPrint('PlatformService.showFailureToast error: $e');
      }
    }
  }
}

class QuickSendResolvedItem {
  final String localPath;
  final String relpath;
  final int sizeBytes;
  final bool fromDirectory;

  const QuickSendResolvedItem({
    required this.localPath,
    required this.relpath,
    required this.sizeBytes,
    this.fromDirectory = false,
  });
}

class QuickSendResolution {
  final List<QuickSendResolvedItem> items;
  final List<String> missingPaths;
  final bool containsDirectory;

  const QuickSendResolution({
    required this.items,
    this.missingPaths = const [],
    this.containsDirectory = false,
  });

  int get totalBytes => items.fold(0, (sum, item) => sum + item.sizeBytes);
}

class SharedStagedFile {
  final String localPath;
  final String relpath;
  final int sizeBytes;

  const SharedStagedFile({
    required this.localPath,
    required this.relpath,
    required this.sizeBytes,
  });

  factory SharedStagedFile.fromMap(Map<dynamic, dynamic> map) {
    final localPath = map['localPath']?.toString() ?? '';
    final relpath =
        map['relpath']?.toString() ?? map['name']?.toString() ?? 'shared_file';
    int sizeBytes = (map['size'] as num?)?.toInt() ?? 0;
    if (sizeBytes <= 0 && localPath.isNotEmpty) {
      try {
        final f = File(localPath);
        if (f.existsSync()) {
          sizeBytes = f.lengthSync();
        }
      } catch (_) {}
    }
    return SharedStagedFile(
      localPath: localPath,
      relpath: relpath,
      sizeBytes: sizeBytes,
    );
  }
}

class SharedPayload {
  final String type; // 'files', 'text', or 'rejected'
  final String? text;
  final List<SharedStagedFile> files;
  final String? stagingDir;
  final int rejectedCount;
  final String? error;

  const SharedPayload({
    required this.type,
    this.text,
    this.files = const [],
    this.stagingDir,
    this.rejectedCount = 0,
    this.error,
  });

  bool get isText =>
      type == 'text' && text != null && text!.trim().isNotEmpty;
  bool get isFiles => type == 'files' && files.isNotEmpty;
  bool get isRejected => type == 'rejected';
  int get totalBytes => files.fold(0, (sum, item) => sum + item.sizeBytes);

  static SharedPayload? fromMap(dynamic raw) {
    if (raw is! Map) return null;
    final type = raw['type']?.toString() ?? '';
    final text = raw['text']?.toString();
    final stagingDir = raw['stagingDir']?.toString();
    final rejectedCount = (raw['rejectedCount'] as num?)?.toInt() ?? 0;
    final error = raw['error']?.toString();
    final rawFiles = raw['files'] as List?;
    final files = <SharedStagedFile>[];
    if (rawFiles != null) {
      for (final entry in rawFiles) {
        if (entry is Map) {
          files.add(SharedStagedFile.fromMap(entry));
        }
      }
    }
    if (type.isEmpty && (text == null || text.isEmpty) && files.isEmpty) {
      return null;
    }
    return SharedPayload(
      type: type.isNotEmpty
          ? type
          : (files.isNotEmpty ? 'files' : 'text'),
      text: text,
      files: files,
      stagingDir: stagingDir,
      rejectedCount: rejectedCount,
      error: error,
    );
  }
}
