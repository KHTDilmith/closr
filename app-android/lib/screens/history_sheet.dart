import '../widgets/activity_tools.dart';
import '../models/activity_review.dart';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/history_item.dart';
import '../platform/platform_service.dart';
import '../state/beside_state.dart';
import '../theme/beside_theme.dart';
import 'send_message_sheet.dart';

/// Redesigned Activity Page for Beside.
/// Provides a clear, comprehensive record of all transferred files,
/// expandable folders/batches, and text messages with direct open actions
/// for both Windows and Android.
class HistorySheet extends StatefulWidget {
  final BesideState state;
  final bool isInline;

  const HistorySheet({
    super.key,
    required this.state,
    this.isInline = false,
  });

  static Future<void> show(BuildContext context, BesideState state) {
    return showModalBottomSheet(
      context: context,
      isDismissible: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => HistorySheet(state: state),
    );
  }

  @override
  State<HistorySheet> createState() => _HistorySheetState();
}

class _HistorySheetState extends State<HistorySheet>
    with SingleTickerProviderStateMixin {
  final _search = TextEditingController();
  ActivityView _view = ActivityView.all;

  Widget _tools(List<BesideHistoryItem> rows) => ActivityTools(
    search: _search, view: _view, rows: rows,
    onSearch: () => setState(() {}),
    onFilter: (value) => setState(() => _view = value),
  );

  late TabController _tabController;
  final Set<String> _expandedItems = {};
  final Map<String, Future<List<FileSystemEntity>>> _scannedFolders = {};

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 4, vsync: this);
  }

  @override
  void dispose() {
    _search.dispose();
    _tabController.dispose();
    super.dispose();
  }

  String _formatTimestamp(DateTime dt) {
    final now = DateTime.now();
    final isToday =
        now.year == dt.year && now.month == dt.month && now.day == dt.day;
    final hour = dt.hour.toString().padLeft(2, '0');
    final minute = dt.minute.toString().padLeft(2, '0');

    if (isToday) {
      return 'Today at $hour:$minute';
    }
    final monthNames = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final month = monthNames[dt.month - 1];
    return '$month ${dt.day}, $hour:$minute';
  }

  String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  /// Resolves dedicated file type icons with distinct styling.
  IconData _getFileIcon(String filename, {bool isDirectory = false}) {
    if (isDirectory) return Icons.folder_rounded;
    final ext = filename.split('.').last.toLowerCase();
    switch (ext) {
      case 'png':
      case 'jpg':
      case 'jpeg':
      case 'gif':
      case 'webp':
      case 'bmp':
      case 'svg':
      case 'tiff':
        return Icons.image_rounded;
      case 'mp4':
      case 'mkv':
      case 'mov':
      case 'avi':
      case 'webm':
      case 'flv':
      case 'wmv':
        return Icons.movie_rounded;
      case 'mp3':
      case 'flac':
      case 'wav':
      case 'aac':
      case 'm4a':
      case 'ogg':
      case 'wma':
        return Icons.headphones_rounded;
      case 'pdf':
        return Icons.picture_as_pdf_rounded;
      case 'zip':
      case 'tar':
      case 'gz':
      case '7z':
      case 'rar':
      case 'bz2':
      case 'xz':
        return Icons.folder_zip_rounded;
      case 'apk':
      case 'aab':
      case 'xapk':
        return Icons.android_rounded;
      case 'exe':
      case 'msi':
      case 'bat':
      case 'ps1':
      case 'sh':
        return Icons.terminal_rounded;
      case 'dart':
      case 'rs':
      case 'py':
      case 'js':
      case 'ts':
      case 'json':
      case 'html':
      case 'css':
      case 'c':
      case 'cpp':
      case 'go':
      case 'java':
      case 'xml':
      case 'yaml':
      case 'toml':
        return Icons.code_rounded;
      case 'doc':
      case 'docx':
      case 'txt':
      case 'md':
      case 'rtf':
      case 'odt':
      case 'xls':
      case 'xlsx':
      case 'csv':
      case 'ppt':
      case 'pptx':
        return Icons.description_rounded;
      default:
        return Icons.insert_drive_file_rounded;
    }
  }

  Color _getFileIconColor(String filename, {bool isDirectory = false}) {
    return BesideColors.getFileIconColor(filename, isDirectory: isDirectory);
  }

  Future<void> _confirmClearAll() async {
    bool deleteFilesFromDisk = false;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: BesideColors.surfaceRaised,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(color: BesideColors.borderSubtle),
          ),
          title: Row(
            children: [
              Icon(
                Icons.delete_sweep_rounded,
                color: BesideColors.danger,
                size: 24,
              ),
              const SizedBox(width: 10),
              Text(
                'Clear History',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: BesideColors.textPrimary,
                ),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Are you sure you want to clear your transfer and message activity history? This cannot be undone.',
                style: TextStyle(
                  fontSize: 14,
                  color: BesideColors.textSecondary,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 14),
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () {
                  setDialogState(() {
                    deleteFilesFromDisk = !deleteFilesFromDisk;
                  });
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 24,
                        height: 24,
                        child: Checkbox(
                          value: deleteFilesFromDisk,
                          activeColor: BesideColors.danger,
                          onChanged: (val) {
                            setDialogState(() {
                              deleteFilesFromDisk = val ?? false;
                            });
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Also delete received files from disk',
                          style: TextStyle(
                            fontSize: 13,
                            color: BesideColors.textPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => safePopRoute(ctx, false),
              child: Text(
                'Cancel',
                style: TextStyle(color: BesideColors.textSecondary),
              ),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: BesideColors.danger,
                foregroundColor: BesideColors.accentForeground,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(BesideStyles.buttonRadius),
                ),
              ),
              onPressed: () => safePopRoute(ctx, true),
              child: const Text('Clear All'),
            ),
          ],
        ),
      ),
    );

    if (confirmed == true && mounted) {
      await widget.state.clearHistory(deleteFilesFromDisk: deleteFilesFromDisk);
      HapticFeedback.lightImpact();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              deleteFilesFromDisk
                  ? 'Activity history and received files deleted'
                  : 'Activity history cleared',
            ),
            duration: const Duration(seconds: 2),
            backgroundColor: BesideColors.surfaceRaised,
          ),
        );
      }
    }
  }

  Future<void> _confirmAndDeleteItem(BesideHistoryItem item) async {
    final hasLocalDiskFile = !item.isOutgoing &&
        item.filePath != null &&
        item.filePath!.trim().isNotEmpty &&
        (File(item.filePath!).existsSync() || Directory(item.filePath!).existsSync());

    if (!hasLocalDiskFile) {
      await widget.state.deleteHistoryItem(item.id);
      HapticFeedback.lightImpact();
      return;
    }

    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: BesideColors.card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(BesideStyles.cardRadius)),
        title: Text(
          'Remove Transfer',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w700,
            color: BesideColors.textPrimary,
          ),
        ),
        content: Text(
          'Do you want to delete "${item.title}" from your disk as well, or keep the downloaded file?',
          style: TextStyle(
            fontSize: 13.5,
            color: BesideColors.textSecondary,
            height: 1.4,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => safePopRoute(ctx, 'cancel'),
            child: Text('Cancel', style: TextStyle(color: BesideColors.textSecondary)),
          ),
          TextButton(
            onPressed: () => safePopRoute(ctx, 'history_only'),
            child: Text('Keep File', style: TextStyle(color: BesideColors.textPrimary)),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: BesideColors.danger,
              foregroundColor: BesideColors.accentForeground,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(BesideStyles.buttonRadius)),
            ),
            onPressed: () => safePopRoute(ctx, 'delete_disk'),
            child: const Text('Delete File'),
          ),
        ],
      ),
    );

    if (result == 'history_only') {
      await widget.state.deleteHistoryItem(item.id, deleteFileFromDisk: false);
      HapticFeedback.lightImpact();
    } else if (result == 'delete_disk') {
      await widget.state.deleteHistoryItem(item.id, deleteFileFromDisk: true);
      HapticFeedback.lightImpact();
    }
  }

  Future<void> _copyText(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    HapticFeedback.lightImpact();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Row(
            children: [
              Icon(
                Icons.check_circle_rounded,
                color: BesideColors.verified,
                size: 18,
              ),
              const SizedBox(width: 8),
              const Expanded(child: Text('Message copied to clipboard')),
            ],
          ),
          duration: const Duration(seconds: 2),
          backgroundColor: BesideColors.surfaceRaised,
        ),
      );
    }
  }

  Future<void> _openFileOrFolder(String path) async {
    final file = File(path);
    final dir = Directory(path);

    if (file.existsSync()) {
      final ok = await PlatformService.openFile(file.absolute.path);
      if (!ok && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Saved to: ${file.path}')),
        );
      }
    } else if (dir.existsSync()) {
      await PlatformService.openExplorer(dir.absolute.path);
    } else {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('File or folder no longer exists at: $path'),
            duration: const Duration(seconds: 2),
          ),
        );
      }
    }
  }

  Future<List<FileSystemEntity>> _getFolderContents(String path) async {
    try {
      return await Directory(path).list(followLinks: false).toList();
    } on FileSystemException {
      return const [];
    }
  }

  @override
  Widget build(BuildContext context) {
    final mediaQuery = MediaQuery.of(context);
    final bottomSafe = mediaQuery.padding.bottom;
    final totalBottom = bottomSafe > 0 ? bottomSafe + 12 : 24.0;

    return AnimatedBuilder(
      animation: widget.state,
      builder: (context, _) {
        final history = widget.state.history;
        final allItems = review(history, _search.text, _view, DateTime.now());
        final folderItems = <BesideHistoryItem>[];
        final fileItems = <BesideHistoryItem>[];
        final textItems = <BesideHistoryItem>[];
        for (final item in allItems) {
          (item.isTextMessage ? textItems : item.isDirectoryOrBatch ? folderItems : fileItems).add(item);
        }


        if (widget.isInline) {
          return Container(
            color: BesideColors.canvas,
            child: Column(
              children: [
                _buildHeader(history.length, showCloseButton: false),
                _tools(allItems),
                _buildFilterTabs(
                  allCount: allItems.length,
                  fileCount: fileItems.length,
                  folderCount: folderItems.length,
                  textCount: textItems.length,
                ),
                const SizedBox(height: 6),
                Expanded(
                  child: TabBarView(
                    controller: _tabController,
                    children: [
                      _buildHistoryList(
                        allItems,
                        history.isEmpty ? 'No activity yet' : 'No matches',
                        'Transferred files, folders, and messages will appear here.',
                      ),
                      _buildHistoryList(
                        fileItems,
                        'No file transfers',
                        'Sent and received files will appear here.',
                      ),
                      _buildHistoryList(
                        folderItems,
                        'No folders shared',
                        'Sent and received directory trees will appear here.',
                      ),
                      _buildHistoryList(
                        textItems,
                        'No messages',
                        'Direct text messages sent and received will appear here.',
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        }

        return Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 680,
              maxHeight: mediaQuery.size.height * 0.90,
            ),
            child: Container(
              margin: EdgeInsets.fromLTRB(
                14,
                12,
                14,
                bottomSafe > 0 ? bottomSafe + 8 : 16,
              ),
              decoration: BoxDecoration(
                color: BesideColors.surface,
                borderRadius: BorderRadius.circular(24),
                border: Border.all(
                  color: BesideColors.borderSubtle,
                  width: 1.5,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.35),
                    blurRadius: 32,
                    offset: const Offset(0, 12),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Center(
                    child: Container(
                      margin: const EdgeInsets.only(top: 12, bottom: 8),
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: BesideColors.borderSubtle,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  _buildHeader(history.length, showCloseButton: true),
                  _tools(allItems),
                  _buildFilterTabs(
                    allCount: allItems.length,
                    fileCount: fileItems.length,
                    folderCount: folderItems.length,
                    textCount: textItems.length,
                  ),
                  const SizedBox(height: 6),
                  Expanded(
                    child: TabBarView(
                      controller: _tabController,
                      children: [
                        _buildHistoryList(
                          allItems,
                          history.isEmpty ? 'No activity yet' : 'No matches',
                          'Transferred files, folders, and messages will appear here.',
                        ),
                        _buildHistoryList(
                          fileItems,
                          'No file transfers',
                          'Sent and received files will appear here.',
                        ),
                        _buildHistoryList(
                          folderItems,
                          'No folders shared',
                          'Sent and received directory trees will appear here.',
                        ),
                        _buildHistoryList(
                          textItems,
                          'No messages',
                          'Direct text messages sent and received will appear here.',
                        ),
                      ],
                    ),
                  ),
                  SizedBox(height: totalBottom),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildHeader(int totalCount, {required bool showCloseButton}) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: BesideColors.tile,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: BesideColors.border, width: 1),
            ),
            child: Icon(
              Icons.history_rounded,
              color: BesideColors.teal,
              size: 20,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Activity & History',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: BesideColors.textPrimary,
                  ),
                ),
                Text(
                  '$totalCount total ${totalCount == 1 ? "entry" : "entries"}',
                  style: TextStyle(
                    fontSize: 12,
                    color: BesideColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          if (totalCount > 0)
            IconButton(
              tooltip: 'Clear history',
              icon: Icon(
                Icons.delete_sweep_rounded,
                color: BesideColors.textSecondary,
                size: 22,
              ),
              onPressed: _confirmClearAll,
            ),
          if (showCloseButton)
            IconButton(
              tooltip: 'Close',
              icon: Icon(
                Icons.close_rounded,
                color: BesideColors.textSecondary,
                size: 22,
              ),
              onPressed: () => safePopRoute(context),
            ),
        ],
      ),
    );
  }

  Widget _buildFilterTabs({
    required int allCount,
    required int fileCount,
    required int folderCount,
    required int textCount,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
      child: Container(
        height: 42,
        decoration: BoxDecoration(
          color: BesideColors.surfaceRaised,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: BesideColors.borderSubtle),
        ),
        child: TabBar(
          controller: _tabController,
          indicatorSize: TabBarIndicatorSize.tab,
          indicator: BoxDecoration(
            color: BesideColors.teal.withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: BesideColors.teal.withValues(alpha: 0.5),
              width: 1.2,
            ),
          ),
          labelColor: BesideColors.teal,
          unselectedLabelColor: BesideColors.textSecondary,
          labelStyle:
              const TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
          unselectedLabelStyle:
              const TextStyle(fontWeight: FontWeight.w500, fontSize: 12),
          dividerColor: Colors.transparent,
          tabs: [
            Tab(text: 'All ($allCount)'),
            Tab(text: 'Files ($fileCount)'),
            Tab(text: 'Folders ($folderCount)'),
            Tab(text: 'Messages ($textCount)'),
          ],
        ),
      ),
    );
  }

  Widget _buildHistoryList(
    List<BesideHistoryItem> items,
    String emptyTitle,
    String emptySubtitle,
  ) {
    if (items.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: BesideColors.tile,
                  shape: BoxShape.circle,
                  border: Border.all(color: BesideColors.borderSubtle),
                ),
                child: Icon(
                  Icons.inbox_rounded,
                  size: 36,
                  color: BesideColors.textSecondary,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                emptyTitle,
                style: TextStyle(
                  color: BesideColors.textSecondary,
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                emptySubtitle,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: BesideColors.textMuted,
                  fontSize: 12,
                ),
              ),
              if (emptyTitle == 'No messages' &&
                  widget.state.discoveredPeers.isNotEmpty) ...[
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: () {
                    if (!widget.isInline && !safePopRoute(context)) return;
                    SendMessageSheet.show(
                      context,
                      widget.state,
                      widget.state.discoveredPeers.first,
                    );
                  },
                  icon: const Icon(Icons.chat_bubble_outline_rounded, size: 16),
                  label: const Text('Send Message to Nearby Device'),
                  style: FilledButton.styleFrom(
                    backgroundColor: BesideColors.buttonPrimary,
                    foregroundColor: BesideColors.buttonPrimaryForeground,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 10,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }

    final List<_HistoryRowItem> rows = [];
    String? currentGroup;

    for (final item in items) {
      final group = _getDateGroup(item.timestamp);
      if (group != currentGroup) {
        currentGroup = group;
        rows.add(_HistoryGroupHeaderItem(group));
      }
      rows.add(_HistoryCardItem(item));
    }

    return ListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
      itemCount: rows.length,
      itemBuilder: (context, index) {
        final row = rows[index];
        if (row is _HistoryGroupHeaderItem) {
          return _buildGroupHeader(row.title);
        } else if (row is _HistoryCardItem) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: _buildHistoryCard(row.item),
          );
        }
        return const SizedBox.shrink();
      },
    );
  }

  String _getDateGroup(DateTime dt) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = today.subtract(const Duration(days: 1));
    final itemDate = DateTime(dt.year, dt.month, dt.day);

    if (itemDate == today) return 'Today';
    if (itemDate == yesterday) return 'Yesterday';
    if (now.difference(dt).inDays < 7) return 'This Week';
    return 'Older';
  }

  Widget _buildGroupHeader(String title) {
    return Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 8, left: 4),
      child: Text(
        title.toUpperCase(),
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.bold,
          letterSpacing: 0.8,
          color: BesideColors.textMuted,
        ),
      ),
    );
  }

  Widget _buildHistoryCard(BesideHistoryItem item) {
    final isOut = item.isOutgoing;
    final isText = item.isTextMessage;
    final isFolder = item.isDirectoryOrBatch;
    final isExpanded = _expandedItems.contains(item.id);
    final replyPeer = widget.state.discoveredPeers
        .where(
          (p) =>
              p.deviceName == item.peerName ||
              (item.peerFingerprint.isNotEmpty &&
                  p.fingerprint == item.peerFingerprint),
        )
        .firstOrNull;

    final directionColor =
        isOut ? BesideColors.directionOutgoing : BesideColors.directionIncoming;
    final directionLabel =
        isOut ? 'Sent to ${item.peerName}' : 'Received from ${item.peerName}';
    final directionIcon =
        isOut ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded;

    return Container(
      decoration: BoxDecoration(
        color: BesideColors.surfaceRaised,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: item.isSuccess
              ? BesideColors.borderSubtle
              : BesideColors.danger.withValues(alpha: 0.35),
          width: 1,
        ),
      ),
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 1. Direction Badge + Peer Name + Time + Remove Action
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                decoration: BoxDecoration(
                  color: directionColor.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: directionColor.withValues(alpha: 0.3),
                    width: 0.8,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(directionIcon, size: 12, color: directionColor),
                    const SizedBox(width: 4),
                    Text(
                      isOut ? 'SENT' : 'RECEIVED',
                      style: TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 0.4,
                        color: directionColor,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            directionLabel,
                            style: TextStyle(
                              color: BesideColors.textPrimary,
                              fontWeight: FontWeight.w600,
                              fontSize: 13,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (!item.isSuccess) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color:
                                  BesideColors.danger.withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              'Failed',
                              style: TextStyle(
                                color: BesideColors.danger,
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    Text(
                      _formatTimestamp(item.timestamp),
                      style: TextStyle(
                        fontSize: 10.5,
                        color: BesideColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              // Remove individual history item button
              IconButton(
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                icon: Icon(
                  Icons.close_rounded,
                  size: 16,
                  color: BesideColors.textSecondary,
                ),
                tooltip: 'Remove from history',
                onPressed: () => _confirmAndDeleteItem(item),
              ),
            ],
          ),

          const SizedBox(height: 12),

          // 2. Content Display (Text message vs Folder vs File)
          if (isText) ...[
            _buildTextMessageBlock(item, replyPeer, isExpanded),
          ] else if (isFolder) ...[
            _buildFolderBlock(item, isExpanded),
          ] else ...[
            _buildSingleFileBlock(item),
          ],

          if (item.error != null && item.error!.isNotEmpty) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Icon(
                  Icons.error_outline_rounded,
                  size: 14,
                  color: BesideColors.danger,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    item.error!,
                    style: TextStyle(
                      color: BesideColors.danger,
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildTextMessageBlock(
    BesideHistoryItem item,
    dynamic replyPeer,
    bool isExpanded,
  ) {
    final fullText = item.content ?? item.title;
    final isLong = fullText.length > 120 || fullText.contains('\n');
    final displayText = (!isExpanded && isLong)
        ? '${fullText.substring(0, 110)}...'
        : fullText;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: BesideColors.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: BesideColors.borderSubtle.withValues(alpha: 0.6),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SelectableText(
                displayText,
                style: TextStyle(
                  color: BesideColors.textPrimary,
                  fontSize: 13.5,
                  height: 1.4,
                ),
              ),
              if (isLong) ...[
                const SizedBox(height: 6),
                InkWell(
                  onTap: () {
                    setState(() {
                      if (isExpanded) {
                        _expandedItems.remove(item.id);
                      } else {
                        _expandedItems.add(item.id);
                      }
                    });
                  },
                  child: Text(
                    isExpanded ? 'Show less' : 'Show full message',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.bold,
                      color: BesideColors.teal,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            if (replyPeer != null) ...[
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  backgroundColor: BesideColors.buttonPrimary,
                  foregroundColor: BesideColors.buttonPrimaryForeground,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius:
                        BorderRadius.circular(BesideStyles.buttonRadius),
                  ),
                ),
                icon: const Icon(Icons.reply_rounded, size: 14),
                label: const Text(
                  'Reply',
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
                ),
                onPressed: () {
                  if (!widget.isInline && !safePopRoute(context)) return;
                  SendMessageSheet.show(context, widget.state, replyPeer);
                },
              ),
              const SizedBox(width: 8),
            ],
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                visualDensity: VisualDensity.compact,
                foregroundColor: BesideColors.textPrimary,
                side: BorderSide(color: BesideColors.borderSubtle),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
              ),
              icon: const Icon(Icons.copy_rounded, size: 14),
              label: const Text(
                'Copy Text',
                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
              ),
              onPressed: () => _copyText(fullText),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildSingleFileBlock(BesideHistoryItem item) {
    final fileIcon = _getFileIcon(item.title);
    final iconColor = _getFileIconColor(item.title);
    final hasFilePath = item.filePath != null && item.filePath!.isNotEmpty;
    final fileExists = hasFilePath && File(item.filePath!).existsSync();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: BesideColors.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: BesideColors.borderSubtle.withValues(alpha: 0.6),
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: BesideColors.tile,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: BesideColors.border,
                    width: 1,
                  ),
                ),
                child: Icon(
                  fileIcon,
                  color: iconColor,
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.title,
                      style: TextStyle(
                        color: BesideColors.textPrimary,
                        fontSize: 13.5,
                        fontWeight: FontWeight.bold,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Text(
                          _formatBytes(item.totalBytes),
                          style: TextStyle(
                            fontSize: 11,
                            color: BesideColors.textSecondary,
                          ),
                        ),
                        if (hasFilePath && !fileExists) ...[
                          const SizedBox(width: 6),
                          Text(
                            '·',
                            style: TextStyle(
                              color: BesideColors.textMuted,
                              fontSize: 11,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            'Moved or deleted',
                            style: TextStyle(
                              fontSize: 10.5,
                              color: BesideColors.textMuted,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (hasFilePath) ...[
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              if (fileExists) ...[
                FilledButton.tonalIcon(
                  key: Key('history_open_file_${item.id}'),
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    backgroundColor: BesideColors.teal.withValues(alpha: 0.16),
                    foregroundColor: BesideColors.teal,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  icon: const Icon(Icons.file_open_rounded, size: 14),
                  label: const Text(
                    'Open File',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  onPressed: () => _openFileOrFolder(item.filePath!),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    foregroundColor: BesideColors.textSecondary,
                    side: BorderSide(color: BesideColors.borderSubtle),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  icon: const Icon(Icons.folder_open_rounded, size: 14),
                  label: const Text(
                    'Show in Folder',
                    style: TextStyle(fontSize: 11),
                  ),
                  onPressed: () {
                    final parent = File(item.filePath!).parent.path;
                    PlatformService.openExplorer(parent);
                  },
                ),
                const SizedBox(width: 8),
              ],
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  foregroundColor: BesideColors.textSecondary,
                  side: BorderSide(color: BesideColors.borderSubtle),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                icon: const Icon(Icons.copy_all_rounded, size: 14),
                label: const Text('Copy Path', style: TextStyle(fontSize: 11)),
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: item.filePath!));
                  HapticFeedback.lightImpact();
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('File path copied to clipboard'),
                        duration: Duration(seconds: 2),
                      ),
                    );
                  }
                },
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildFolderBlock(BesideHistoryItem item, bool isExpanded) {
    final hasPath = item.filePath != null && item.filePath!.isNotEmpty;
    if (!hasPath || !isExpanded) {
      return _folderView(item, isExpanded, hasPath, const []);
    }
    return FutureBuilder<List<FileSystemEntity>>(
      key: ValueKey(item.filePath),
      future: _scannedFolders.putIfAbsent(item.filePath!, () => _getFolderContents(item.filePath!)),
      builder: (_, snapshot) => Column(children: [
        if (snapshot.connectionState == ConnectionState.waiting) const Text('Checking local folder…'),
        _folderView(item, true, true, snapshot.data ?? const []),
      ]),
    );
  }

  Widget _folderView(BesideHistoryItem item, bool isExpanded, bool hasPath, List<FileSystemEntity> nestedFiles) {
    final fileCount = nestedFiles.isNotEmpty
        ? nestedFiles.length
        : (item.fileList.isNotEmpty ? item.fileList.length : 1);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Folder Header Row with Expand Toggle
        InkWell(
          key: Key('history_folder_header_${item.id}'),
          borderRadius: BorderRadius.circular(12),
          onTap: () {
            setState(() {
              if (isExpanded) {
                _expandedItems.remove(item.id);
                _scannedFolders.remove(item.filePath);
              } else {
                _expandedItems.add(item.id);
              }
            });
          },
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: BesideColors.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: isExpanded
                    ? BesideColors.folderCardBorder
                    : BesideColors.borderSubtle.withValues(alpha: 0.6),
                width: isExpanded ? 1.4 : 1.0,
              ),
            ),
            child: Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: BesideColors.tile,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: BesideColors.border,
                      width: 1,
                    ),
                  ),
                  child: Icon(
                    Icons.folder_rounded,
                    color: _getFileIconColor(item.title, isDirectory: true),
                    size: 24,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              item.title,
                              style: TextStyle(
                                color: BesideColors.textPrimary,
                                fontSize: 13.5,
                                fontWeight: FontWeight.bold,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 1.5,
                            ),
                            decoration: BoxDecoration(
                              color: BesideColors.tile,
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(
                                color: BesideColors.borderSubtle,
                                width: 0.8,
                              ),
                            ),
                            child: Text(
                              'FOLDER',
                              style: TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.bold,
                                color: BesideColors.textSecondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 3),
                      Row(
                        children: [
                          Text(
                            _formatBytes(item.totalBytes),
                            style: TextStyle(
                              fontSize: 11,
                              color: BesideColors.textSecondary,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            '·',
                            style: TextStyle(
                              color: BesideColors.textMuted,
                              fontSize: 11,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            '$fileCount ${fileCount == 1 ? "file" : "files"}',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: BesideColors.teal,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                Icon(
                  isExpanded
                      ? Icons.keyboard_arrow_up_rounded
                      : Icons.keyboard_arrow_down_rounded,
                  color: BesideColors.textSecondary,
                  size: 22,
                ),
              ],
            ),
          ),
        ),

        // Expandable Folder File Tree
        if (isExpanded) ...[
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
            decoration: BoxDecoration(
              color: BesideColors.surfaceInput,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: BesideColors.borderSubtle, width: 0.8),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(bottom: 6, left: 4),
                  child: Text(
                    'FOLDER CONTENTS',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 0.6,
                      color: BesideColors.textMuted,
                    ),
                  ),
                ),
                if (nestedFiles.isNotEmpty) ...[
                  ...nestedFiles.map((entity) {
                    final isDir = entity is Directory;
                    final name = entity.path.split(RegExp(r'[\\/]')).last;
                    final icon = _getFileIcon(name, isDirectory: isDir);
                    final iconColor =
                        _getFileIconColor(name, isDirectory: isDir);
                    final sizeStr = !isDir && entity is File
                        ? _formatBytes(entity.lengthSync())
                        : 'Directory';

                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          Icon(icon, size: 16, color: iconColor),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              name,
                              style: TextStyle(
                                fontSize: 12,
                                color: BesideColors.textPrimary,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          Text(
                            sizeStr,
                            style: TextStyle(
                              fontSize: 10.5,
                              color: BesideColors.textMuted,
                            ),
                          ),
                          const SizedBox(width: 8),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(
                              minWidth: 24,
                              minHeight: 24,
                            ),
                            icon: Icon(
                              Icons.open_in_new_rounded,
                              size: 13,
                              color: BesideColors.teal,
                            ),
                            tooltip: 'Open',
                            onPressed: () => _openFileOrFolder(entity.path),
                          ),
                        ],
                      ),
                    );
                  }),
                ] else if (item.fileList.isNotEmpty) ...[
                  ...item.fileList.map((filename) {
                    final icon = _getFileIcon(filename);
                    final iconColor = _getFileIconColor(filename);
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          Icon(icon, size: 16, color: iconColor),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              filename,
                              style: TextStyle(
                                fontSize: 12,
                                color: BesideColors.textPrimary,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    );
                  }),
                ] else ...[
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: 6,
                      horizontal: 4,
                    ),
                    child: Text(
                      'No local files found in directory.',
                      style: TextStyle(
                        fontSize: 11,
                        color: BesideColors.textMuted,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],

        // Action Buttons: Open Folder, Copy Path
        if (hasPath) ...[
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              FilledButton.tonalIcon(
                key: Key('history_open_folder_${item.id}'),
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  backgroundColor: BesideColors.teal.withValues(alpha: 0.16),
                  foregroundColor: BesideColors.teal,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                icon: const Icon(Icons.folder_open_rounded, size: 14),
                label: const Text(
                  'Open Folder',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                onPressed: () => PlatformService.openExplorer(item.filePath!),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  foregroundColor: BesideColors.textSecondary,
                  side: BorderSide(color: BesideColors.borderSubtle),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                icon: const Icon(Icons.copy_all_rounded, size: 14),
                label: const Text('Copy Path', style: TextStyle(fontSize: 11)),
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: item.filePath!));
                  HapticFeedback.lightImpact();
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Folder path copied to clipboard'),
                        duration: Duration(seconds: 2),
                      ),
                    );
                  }
                },
              ),
            ],
          ),
        ],
      ],
    );
  }
}

sealed class _HistoryRowItem {}

class _HistoryGroupHeaderItem extends _HistoryRowItem {
  final String title;
  _HistoryGroupHeaderItem(this.title);
}

class _HistoryCardItem extends _HistoryRowItem {
  final BesideHistoryItem item;
  _HistoryCardItem(this.item);
}
