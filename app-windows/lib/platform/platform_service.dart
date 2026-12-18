import 'dart:io';
import 'package:file_selector/file_selector.dart' as fs;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import '../constants.dart';
import '../src/rust/api/app_api.dart';

class PlatformService {
  static const MethodChannel _windowChannel =
      MethodChannel('com.beside.app/window');

  /// Returns true when the native runner is executing inside an MSIX package.
  static Future<bool> isPackaged() async {
    if (!Platform.isWindows) return false;
    try {
      final result = await _windowChannel.invokeMethod<bool>('isPackaged');
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Returns the MSIX packaged `LocalState` directory path, or null when
  /// running unpackaged or unavailable.
  static Future<String?> getPackagedLocalDataDir() async {
    if (!Platform.isWindows) return null;
    try {
      final result =
          await _windowChannel.invokeMethod<String>('getPackagedLocalDataDir');
      final trimmed = result?.trim();
      return (trimmed != null && trimmed.isNotEmpty) ? trimmed : null;
    } catch (_) {
      return null;
    }
  }

  static void Function(String action)? _onTrayAction;
  static void Function(List<String> args)? _onExternalCommandLineArgs;
  static void Function(Map<String, String> payload)? _onToastAction;
  static void Function(SharedPayload payload)? _onExternalSharePayload;
  static bool _windowChannelInitialized = false;

  /// Registers callbacks for Windows system tray menu actions, close-to-tray
  /// events, native Windows toast activations, and secondary-instance IPC
  /// command-line arguments.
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

  /// Initial shared payload on Windows is not applicable (used on Android Share Sheet).
  static Future<SharedPayload?> getInitialSharedPayload() async => null;

  /// Share staging cleanup is a no-op on Windows.
  static Future<void> cleanupShareStaging({String? stagingDir}) async {}

  /// Startup orphan sweep is a no-op on Windows.
  static Future<void> sweepOrphanStagingDirs({
    Duration maxAge = const Duration(hours: 1),
  }) async {}

  /// Windows doesn't throttle background transfers via Android Doze/battery optimizations.
  static Future<bool> isIgnoringBatteryOptimizations() async => true;

  /// No-op on Windows desktop.
  static Future<bool> requestIgnoreBatteryOptimizations() async => true;

  /// Brings the main Windows application window to the foreground and unminimizes it.
  static Future<void> showWindow() async {
    try {
      await _windowChannel.invokeMethod('showWindow');
    } catch (e) {
      debugPrint('PlatformService.showWindow error: $e');
    }
  }

  /// Hides the main Windows application window to the system tray.
  static Future<void> hideWindow() async {
    try {
      await _windowChannel.invokeMethod('hideWindow');
    } catch (e) {
      debugPrint('PlatformService.hideWindow error: $e');
    }
  }

  /// Trims the process working set via native Windows SetProcessWorkingSetSize.
  static Future<void> trimWorkingSet() async {
    try {
      await _windowChannel.invokeMethod('trimWorkingSet');
    } catch (e) {
      debugPrint('PlatformService.trimWorkingSet error: $e');
    }
  }

  /// Checks whether the Windows window is currently visible.
  static Future<bool> isWindowVisible() async {
    try {
      final res = await _windowChannel.invokeMethod<bool>('isWindowVisible');
      return res ?? true;
    } catch (e) {
      debugPrint('PlatformService.isWindowVisible error: $e');
      return true;
    }
  }

  /// Completely exits the Windows desktop application process.
  static Future<void> quitApplication() async {
    try {
      await _windowChannel.invokeMethod('quitApplication');
    } catch (e) {
      debugPrint('PlatformService.quitApplication error: $e');
      exit(0);
    }
  }

  /// Synchronizes the Windows system tray checkmarks and tooltip with app state.
  static Future<void> updateTrayState({
    required bool receivingPaused,
    required bool autoAccept,
    required String tooltip,
    String? updateAvailableVersion,
  }) async {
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

  /// Displays an informational balloon notification from the Windows system tray.
  static Future<void> showTrayBalloon({
    required String title,
    required String body,
  }) async {
    try {
      await _windowChannel.invokeMethod('showTrayBalloon', {
        'title': title,
        'body': body,
      });
    } catch (e) {
      debugPrint('PlatformService.showTrayBalloon error: $e');
    }
  }

  /// Queries whether "Start Closr with Windows" is registered in HKCU Run registry.
  static Future<bool> getStartWithWindows() async {
    try {
      final res =
          await _windowChannel.invokeMethod<bool>('getStartWithWindows');
      return res ?? false;
    } catch (e) {
      debugPrint('PlatformService.getStartWithWindows error: $e');
      return false;
    }
  }

  /// Registers or unregisters Beside from HKCU Run key for autostart with Windows.
  static Future<bool> setStartWithWindows(bool enabled) async {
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

  /// Checks whether the Windows Explorer context menu ("Send with Closr") is registered.
  static Future<bool> getExplorerContextMenu() async {
    try {
      final res =
          await _windowChannel.invokeMethod<bool>('getExplorerContextMenu');
      return res ?? false;
    } catch (e) {
      debugPrint('PlatformService.getExplorerContextMenu error: $e');
      return false;
    }
  }

  /// Registers or unregisters the Windows Explorer right-click shell context menu.
  static Future<bool> setExplorerContextMenu(bool enabled) async {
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

  /// Retrieves initial command-line arguments provided at startup.
  static Future<List<String>> getInitialCommandLineArgs() async {
    try {
      final res = await _windowChannel
          .invokeMethod<List<dynamic>>('getInitialCommandLineArgs');
      if (res != null) {
        return res
            .map((e) => e?.toString() ?? '')
            .where((s) => s.isNotEmpty)
            .toList();
      }
    } catch (e) {
      debugPrint('PlatformService.getInitialCommandLineArgs error: $e');
    }
    return [];
  }

  /// Dynamically updates the Windows TitleBar and window frame dark/light theme mode.
  static Future<void> setWindowTheme(bool isDark) async {
    try {
      await _windowChannel.invokeMethod('setWindowTheme', {'isDark': isDark});
    } catch (e) {
      debugPrint('PlatformService.setWindowTheme error: $e');
    }
  }

  /// Notification permission on Windows is granted by system toast registration.
  static Future<void> requestNotificationPermission() async {}

  /// Gets the persistent default save directory (%USERPROFILE%\Downloads\Closr).
  static Future<String?> getDefaultSaveDirectory() async {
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
    return null;
  }

  /// Opens the Windows desktop file picker with multi-selection enabled.
  /// Optionally filters by [allowedExtensions] and [label].
  static Future<List<AppBatchSendItem>> pickFiles({
    List<String>? allowedExtensions,
    String? label,
  }) async {
    try {
      final groups = (allowedExtensions != null && allowedExtensions.isNotEmpty)
          ? [fs.XTypeGroup(label: label ?? 'files', extensions: allowedExtensions)]
          : null;
      final files = await fs.openFiles(acceptedTypeGroups: groups ?? const []);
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

  /// Opens file picker filtered for images/photos.
  static Future<List<AppBatchSendItem>> pickPhotos() => pickFiles(
        allowedExtensions: const ['jpg', 'jpeg', 'png', 'webp', 'gif', 'bmp', 'heic', 'svg'],
        label: 'Images',
      );

  /// Opens file picker filtered for video files.
  static Future<List<AppBatchSendItem>> pickVideos() => pickFiles(
        allowedExtensions: const ['mp4', 'mkv', 'mov', 'avi', 'webm', 'wmv', 'flv', 'm4v'],
        label: 'Videos',
      );

  /// Opens file picker filtered for audio files.
  static Future<List<AppBatchSendItem>> pickAudio() => pickFiles(
        allowedExtensions: const ['mp3', 'wav', 'flac', 'aac', 'ogg', 'm4a', 'wma', 'opus'],
        label: 'Audio',
      );

  /// Opens file picker filtered for documents & PDFs.
  static Future<List<AppBatchSendItem>> pickDocuments() => pickFiles(
        allowedExtensions: const [
          'pdf',
          'doc',
          'docx',
          'txt',
          'rtf',
          'xlsx',
          'xls',
          'pptx',
          'ppt',
          'csv',
          'md',
        ],
        label: 'Documents',
      );

  /// Opens file picker filtered for compressed archive files.
  static Future<List<AppBatchSendItem>> pickArchives() => pickFiles(
        allowedExtensions: const ['zip', 'rar', '7z', 'tar', 'gz', 'bz2', 'xz'],
        label: 'Archives',
      );

  /// Computes the relative path preserving nested directory tree structure.
  static String computeTreeRelpath({
    required String filePath,
    required String rootDirPath,
  }) {
    String cleanRoot =
        rootDirPath.replaceAll('/', '\\').replaceAll(RegExp(r'\\+$'), '');
    String cleanFile = filePath.replaceAll('/', '\\');

    String folderBaseName = '';
    final rootSepIdx = cleanRoot.lastIndexOf('\\');
    if (rootSepIdx >= 0 && rootSepIdx < cleanRoot.length - 1) {
      folderBaseName = cleanRoot.substring(rootSepIdx + 1);
    } else {
      folderBaseName = cleanRoot;
    }

    String rel = '';
    if (cleanFile.toLowerCase().startsWith(cleanRoot.toLowerCase())) {
      rel = cleanFile.substring(cleanRoot.length);
      if (rel.startsWith('\\')) {
        rel = rel.substring(1);
      }
      if (folderBaseName.isNotEmpty) {
        rel = '$folderBaseName/$rel';
      }
    } else {
      rel = Uri.file(filePath).pathSegments.isNotEmpty
          ? Uri.file(filePath).pathSegments.last
          : 'file';
    }
    return rel.replaceAll('\\', '/');
  }

  /// Opens the Windows directory picker with recursive file discovery.
  static Future<List<AppBatchSendItem>> pickFolder() => pickDirectory();
  static Future<List<AppBatchSendItem>> pickDirectory() async {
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

  /// Lets the user choose a custom download directory on Windows desktop.
  static Future<String?> pickSaveDirectory() async {
    try {
      return await fs.getDirectoryPath();
    } catch (e) {
      debugPrint('PlatformService.pickSaveDirectory error: $e');
      return null;
    }
  }

  /// Opens a received file using Windows File Explorer / Shell execution.
  static Future<bool> openFile(String filePath) async {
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

  /// Opens a folder in Windows File Explorer without shelling out via cmd.exe.
  static Future<void> openFolder(String folderPath) => openExplorer(folderPath);
  static Future<void> openExplorer(String folderPath) async {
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
      await Process.run('explorer.exe', [targetPath]);
    } catch (e) {
      debugPrint('PlatformService.openExplorer error: $e');
    }
  }

  /// Reveals a specific file inside Windows File Explorer using the native
  /// Win32 shell API (`SHOpenFolderAndSelectItems`), avoiding command-line
  /// argument concatenation.
  static Future<void> revealFileInFolder(String filePath) async {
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
  }

  /// Opens an HTTPS URL in the default browser on Windows via the native shell channel.
  static Future<bool> openUrl(String url) async {
    final uri = Uri.tryParse(url.trim());
    final scheme = uri?.scheme.toLowerCase() ?? '';
    final isAllowedScheme = scheme == 'https' ||
        (BesideConstants.isStoreDistribution && scheme == 'ms-windows-store');
    if (uri == null || !isAllowedScheme || uri.host.trim().isEmpty) {
      debugPrint('PlatformService.openUrl blocked unsupported URL scheme');
      return false;
    }
    final safeUrl = uri.toString();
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
  }

  /// Shows an interactive Windows native toast for an incoming transfer request
  /// with Accept and Decline buttons.
  static Future<void> showIncomingTransferToast({
    required String transferId,
    required String title,
    required String body,
  }) async {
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
    try {
      await _windowChannel.invokeMethod('dismissToast', {
        'tag': tag,
      });
    } catch (e) {
      debugPrint('PlatformService.dismissWindowsToast error: $e');
    }
  }

  /// Shows completion notification (Windows native toast).
  static Future<void> showCompletionNotification({
    required String title,
    required String message,
    String? savedPath,
    String? transferId,
    bool isText = false,
    String? textContent,
    bool isDirectory = false,
  }) async {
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

  /// Shows failure summary notification when transfers fail on Windows.
  static Future<void> showFailureNotification({
    required String title,
    required String message,
    List<String>? failedFiles,
    String? transferId,
  }) async {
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
    return SharedStagedFile(
      localPath: map['localPath']?.toString() ?? '',
      relpath: map['relpath']?.toString() ?? 'shared_file',
      sizeBytes: (map['size'] as num?)?.toInt() ?? 0,
    );
  }
}

class SharedPayload {
  final String type;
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

  bool get isText => type == 'text' && text != null && text!.trim().isNotEmpty;
  bool get isFiles => type == 'files' && files.isNotEmpty;
  bool get isRejected => type == 'rejected';
  int get totalBytes => files.fold(0, (sum, item) => sum + item.sizeBytes);

  static SharedPayload? fromMap(dynamic raw) {
    if (raw is! Map) return null;
    return SharedPayload(
      type: raw['type']?.toString() ?? 'text',
      text: raw['text']?.toString(),
    );
  }
}
