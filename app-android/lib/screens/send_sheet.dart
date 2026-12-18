import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import '../platform/platform_service.dart';
import '../src/rust/api/app_api.dart' as rust_api;
import '../state/beside_state.dart';
import '../theme/beside_theme.dart';
import '../theme/device_svgs.dart';
import 'pairing_sheet.dart';
import 'pro_upgrade_sheet.dart';
import 'send_message_sheet.dart';

enum FileTransferStatus { pending, streaming, completed, failed, skipped }

class QueueItem {
  final String localPath;
  final String relpath;
  final int size;
  FileTransferStatus status;

  QueueItem({
    required this.localPath,
    required this.relpath,
    required this.size,
    this.status = FileTransferStatus.pending,
  });
}

class SendSheet extends StatefulWidget {
  final BesideState state;
  final rust_api.DiscoveredPeerCard peer;
  final bool autoPickFiles;
  final bool autoPickFolder;
  final List<QueueItem>? initialItems;
  final bool autoStartSend;
  final String? shareStagingDir;

  const SendSheet({
    super.key,
    required this.state,
    required this.peer,
    this.autoPickFiles = false,
    this.autoPickFolder = false,
    this.initialItems,
    this.autoStartSend = false,
    this.shareStagingDir,
  });

  static Future<void> show(
    BuildContext context,
    BesideState state,
    rust_api.DiscoveredPeerCard peer, {
    bool autoPickFiles = false,
    bool autoPickFolder = false,
    List<QueueItem>? initialItems,
    bool autoStartSend = false,
    String? shareStagingDir,
  }) {
    return showModalBottomSheet(
      context: context,
      isDismissible: true,
      enableDrag: false,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => SendSheet(
        state: state,
        peer: peer,
        autoPickFiles: autoPickFiles,
        autoPickFolder: autoPickFolder,
        initialItems: initialItems,
        autoStartSend: autoStartSend,
        shareStagingDir: shareStagingDir,
      ),
    );
  }

  @override
  State<SendSheet> createState() => _SendSheetState();
}

class _SendSheetState extends State<SendSheet> {
  final List<QueueItem> _queue = [];
  String? _activeTransferId;

  bool _isTransferring = false;
  bool _isCompleted = false;
  bool _isCancelled = false;
  bool _isSluggish = false;
  String _statusMessage = 'Select files or folder to send';

  double _batchProgress = 0.0;
  int _batchBytesTransferred = 0;
  int _batchTotalBytes = 0;
  double _speedMbps = 0.0;
  String _currentFileName = '';
  String? _errorMessage;
  List<String> _failedFiles = [];

  @override
  void initState() {
    super.initState();
    widget.state.addListener(_onStateChanged);
    _syncWithActiveJob();

    if (widget.initialItems != null && widget.initialItems!.isNotEmpty) {
      _queue.addAll(widget.initialItems!);
      _statusMessage =
          'Ready to send ${_queue.length} items (${_formatBytes(_totalQueueBytes())})';
      if (widget.autoStartSend) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && !_isTransferring && !_isCompleted && _queue.isNotEmpty) {
            _startSend();
          }
        });
      }
      return;
    }

    // Auto-trigger native pickers if requested from action buttons
    if (widget.autoPickFiles) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_isTransferring && !_isCompleted) {
          _pickFiles();
        }
      });
    } else if (widget.autoPickFolder) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_isTransferring && !_isCompleted) {
          _pickFolder();
        }
      });
    }
  }

  void _onStateChanged() {
    if (!mounted) return;
    _syncWithActiveJob();
  }

  void _syncWithActiveJob() {
    final job = widget.state.activeJob;
    final peerFp = widget.peer.fingerprint.trim().toLowerCase();
    final jobFp = job?.peerFingerprint.trim().toLowerCase() ?? '';
    // 1. Only sync as active if a transfer is currently running for THIS peer
    if (job != null &&
        job.isActive &&
        job.direction == TransferDirection.sending &&
        jobFp == peerFp) {
      setState(() {
        _isTransferring = true;
        _isCompleted = false;
        _activeTransferId = job.id;
        _batchProgress = job.progress;
        _batchBytesTransferred = job.bytesTransferred;
        _batchTotalBytes = job.totalBytes;
        _speedMbps = job.speedMbps;
        if (job.currentFileName.isNotEmpty) {
          _currentFileName = job.currentFileName;
        }
        _statusMessage = job.message ?? 'Transferring...';
        _errorMessage = job.error;

        if (_queue.isNotEmpty) {
          final idx = job.currentFileIndex - 1;
          if (idx >= 0 && idx < _queue.length) {
            _queue[idx].status = FileTransferStatus.streaming;
          }
        }
      });
    } else if (_isTransferring &&
        job != null &&
        !job.isActive &&
        (job.id == _activeTransferId ||
            (job.direction == TransferDirection.sending && jobFp == peerFp))) {
      // 2. The transfer we initiated just completed/ended while this sheet was open
      setState(() {
        _isTransferring = false;
        _isCompleted = true;
        _activeTransferId = job.id;
        _batchProgress = job.progress;
        _batchBytesTransferred = job.bytesTransferred;
        _batchTotalBytes = job.totalBytes;
        _speedMbps = 0.0;
        _statusMessage = job.message ?? 'Transfer completed!';
        _errorMessage = job.error;
        _isCancelled = job.status == TransferJobStatus.cancelled;

        if (job.status == TransferJobStatus.completed) {
          for (final item in _queue) {
            if (item.status != FileTransferStatus.failed) {
              item.status = FileTransferStatus.completed;
            }
          }
        }
      });
    } else if (!_isTransferring && !_isCompleted) {
      // 3. Fresh sheet: if an inactive job is lingering, dismiss it
      if (job != null && !job.isActive) {
        widget.state.dismissActiveJob();
      }
    }
  }

  void _clearQueue() {
    setState(() {
      _queue.clear();
      _errorMessage = null;
      _statusMessage = 'Select files or a folder to send';
    });
  }

  Future<void> _pickFiles() async {
    final isPro = widget.state.isPro;
    if (!isPro && _queue.length >= BesideState.freeMaxFilesPerTransfer) {
      if (mounted) {
        await showProUpgradeSheet(
          context,
          widget.state,
          reason:
              'Closr Free sends up to 1 file per transfer. Unlock Closr Pro for unlimited multi-file batches.',
        );
      }
      return;
    }

    final items = await PlatformService.pickFiles();
    if (items.isNotEmpty) {
      if (!isPro && items.length > BesideState.freeMaxFilesPerTransfer) {
        if (mounted) {
          await showProUpgradeSheet(
            context,
            widget.state,
            reason:
                'Closr Free sends 1 file per transfer (you selected ${items.length}). Unlock Closr Pro for multi-file batches.',
          );
        }
        return;
      }

      for (final item in items) {
        final file = File(item.localPath);
        final size = file.existsSync() ? file.lengthSync() : 0;
        if (!isPro && size > BesideState.freeMaxFileSizeBytes) {
          if (mounted) {
            await showProUpgradeSheet(
              context,
              widget.state,
              reason:
                  'File "${item.relpath}" (${_formatBytes(size)}) exceeds the 1 MB Closr Free limit. Unlock Closr Pro for unlimited file sizes.',
            );
          }
          return;
        }
      }

      setState(() {
        for (final item in items) {
          final file = File(item.localPath);
          final size = file.existsSync() ? file.lengthSync() : 0;
          if (!_queue.any((q) => q.localPath == item.localPath)) {
            _queue.add(QueueItem(
              localPath: item.localPath,
              relpath: item.relpath,
              size: size,
            ));
          }
        }
        _errorMessage = null;
        _statusMessage = 'Selected ${_queue.length} files (${_formatBytes(_totalQueueBytes())})';
      });
    }
  }

  Future<void> _pickFolder() async {
    if (!widget.state.isPro) {
      if (mounted) {
        await showProUpgradeSheet(
          context,
          widget.state,
          reason:
              'Recursive folder transfers require Closr Pro. Closr Free supports single files up to 1 MB.',
        );
      }
      return;
    }
    final items = await PlatformService.pickDirectory();
    if (items.isNotEmpty) {
      setState(() {
        for (final item in items) {
          final file = File(item.localPath);
          final size = file.existsSync() ? file.lengthSync() : 0;
          if (!_queue.any((q) => q.localPath == item.localPath)) {
            _queue.add(QueueItem(
              localPath: item.localPath,
              relpath: item.relpath,
              size: size,
            ));
          }
        }
        _errorMessage = null;
        _statusMessage = 'Selected ${_queue.length} items (${_formatBytes(_totalQueueBytes())})';
      });
    }
  }

  int _totalQueueBytes() {
    return _queue.fold(0, (sum, item) => sum + item.size);
  }

  void _startSend() {
    if (_queue.isEmpty || _isTransferring) return;

    if (!widget.state.isPro) {
      if (_queue.length > BesideState.freeMaxFilesPerTransfer) {
        showProUpgradeSheet(
          context,
          widget.state,
          reason:
              'Multi-file batch transfers require Closr Pro (max 1 file per transfer in Free).',
        );
        return;
      }
      for (final item in _queue) {
        if (item.relpath.contains('/') || item.relpath.contains('\\')) {
          showProUpgradeSheet(
            context,
            widget.state,
            reason: 'Folder transfers require Closr Pro.',
          );
          return;
        }
        if (item.size > BesideState.freeMaxFileSizeBytes) {
          showProUpgradeSheet(
            context,
            widget.state,
            reason:
                'File "${item.relpath}" exceeds the 1 MB Closr Free limit.',
          );
          return;
        }
      }
    }

    final resolved = widget.state.resolveBestPeerEndpoint(widget.peer);
    final addr = (resolved != null && resolved.isNotEmpty)
        ? resolved
        : (widget.peer.addresses.isNotEmpty
            ? '${widget.peer.addresses.first}:${widget.peer.port}'
            : '127.0.0.1:${widget.peer.port}');

    final totalBytes = _totalQueueBytes();

    setState(() {
      _isTransferring = true;
      _isCompleted = false;
      _isCancelled = false;
      _isSluggish = false;
      _batchProgress = 0.0;
      _batchBytesTransferred = 0;
      _batchTotalBytes = totalBytes;
      _speedMbps = 0.0;
      _errorMessage = null;
      _failedFiles = [];
      _statusMessage = 'Connecting...';
      for (final item in _queue) {
        item.status = FileTransferStatus.pending;
      }
    });

    final sendItems = _queue
        .map((item) => rust_api.AppBatchSendItem(
              localPath: item.localPath,
              relpath: item.relpath,
            ))
        .toList();

    widget.state.startSendJob(
      peerAddr: addr,
      peer: widget.peer,
      items: sendItems,
      totalBytes: totalBytes,
      shareStagingDir: widget.shareStagingDir,
    );
  }

  void _cancelTransfer() {
    final tid = widget.state.activeJob?.id ?? _activeTransferId;
    if (tid != null) {
      widget.state.cancelActiveTransfer(tid);
    }
    setState(() {
      _isTransferring = false;
      _isCompleted = true;
      _isCancelled = true;
      _statusMessage = 'Transfer Cancelled by User';
    });
  }

  @override
  void dispose() {
    widget.state.removeListener(_onStateChanged);
    if (!_isTransferring || _isCompleted) {
      widget.state.dismissActiveJob();
    }
    super.dispose();
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1048576) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1073741824) {
      return '${(bytes / 1048576).toStringAsFixed(2)} MB';
    }
    return '${(bytes / 1073741824).toStringAsFixed(2)} GB';
  }

  @override
  Widget build(BuildContext context) {
    final mediaQuery = MediaQuery.of(context);
    final bottomSafe = mediaQuery.padding.bottom;
    final bottomInsets = mediaQuery.viewInsets.bottom;

    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 580,
          maxHeight: mediaQuery.size.height * 0.88,
        ),
        child: Container(
          margin: EdgeInsets.fromLTRB(14, 12, 14, bottomSafe > 0 ? bottomSafe + 8 : 16),
          padding: EdgeInsets.only(
            top: 20,
            left: 20,
            right: 20,
            bottom: bottomInsets + 20,
          ),
          decoration: BoxDecoration(
            color: BesideColors.surface,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: BesideColors.border, width: 1.5),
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
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (true) ...[
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.grey.withValues(alpha: 0.4),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
              ],

          // Header
          Row(
            children: [
              BesideDeviceAvatar(
                category: widget.peer.deviceType,
                fallbackName: widget.peer.deviceName,
                size: 40,
                isOnline: true,
                isTrusted: widget.peer.isTrusted,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Send to ${widget.peer.deviceName}',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                        color: BesideColors.textPrimary,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: widget.peer.isTrusted ? BesideColors.verified : BesideColors.amber,
                          ),
                        ),
                        const SizedBox(width: 5),
                        Text(
                          widget.peer.isTrusted ? 'Verified Peer (TLS 1.3)' : 'Unpaired Peer',
                          style: TextStyle(
                            fontSize: 11,
                            color: widget.peer.isTrusted ? BesideColors.verified : BesideColors.amber,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (_isCompleted && _errorMessage == null && !_isCancelled)
                Icon(Icons.check_circle_rounded, color: BesideColors.verified, size: 24)
              else if (_isCancelled)
                Icon(Icons.cancel_rounded, color: BesideColors.amber, size: 24)
              else ...[
                IconButton(
                  tooltip: 'Send Direct Message Instead',
                  icon: Icon(Icons.chat_bubble_outline_rounded, size: 20, color: BesideColors.textSecondary),
                  onPressed: () {
                    if (!safePopRoute(context)) return;
                    SendMessageSheet.show(context, widget.state, widget.peer);
                  },
                ),
                IconButton(
                  icon: Icon(Icons.close_rounded, size: 20, color: BesideColors.textSecondary),
                  onPressed: () => safePopRoute(context),
                ),
              ],
            ],
          ),
          const SizedBox(height: 16),

          // Action Buttons: Pick Files / Pick Folder (when not transferring)
          if (!_isTransferring && !_isCompleted) ...[
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _pickFiles,
                    icon: const Icon(Icons.file_open_rounded, size: 17),
                    label: Text(widget.state.isPro ? 'Pick Files' : 'Pick 1 File (<=1 MB)'),
                    style: OutlinedButton.styleFrom(
                      backgroundColor: BesideColors.surfaceRaised,
                      foregroundColor: BesideColors.textPrimary,
                      side: BorderSide(color: BesideColors.border, width: 1),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    key: const Key('pick_folder_button'),
                    onPressed: _pickFolder,
                    icon: Icon(
                      widget.state.isPro ? Icons.folder_open_rounded : Icons.lock_outline_rounded,
                      size: 17,
                      color: widget.state.isPro ? BesideColors.textPrimary : BesideColors.coral,
                    ),
                    label: Text(
                      widget.state.isPro ? 'Pick Folder' : 'Pick Folder (PRO)',
                      style: TextStyle(
                        color: widget.state.isPro ? BesideColors.textPrimary : BesideColors.coral,
                      ),
                    ),
                    style: OutlinedButton.styleFrom(
                      backgroundColor: BesideColors.surfaceRaised,
                      foregroundColor: BesideColors.textPrimary,
                      side: BorderSide(
                        color: widget.state.isPro
                            ? BesideColors.border
                            : BesideColors.coral.withValues(alpha: 0.4),
                        width: 1,
                      ),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
          ],

          // Empty state placeholder when no items chosen yet
          if (_queue.isEmpty && !_isTransferring && !_isCompleted) ...[
            Material(
              color: Colors.transparent,
              child: InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: _pickFiles,
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(vertical: 22, horizontal: 16),
                  decoration: BoxDecoration(
                    color: BesideColors.surfaceInput,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: BesideColors.border,
                      width: 1,
                    ),
                  ),
                  child: Column(
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: BesideColors.surfaceRaised,
                          shape: BoxShape.circle,
                          border: Border.all(color: BesideColors.border, width: 1),
                        ),
                        child: Icon(
                          Icons.cloud_upload_outlined,
                          size: 22,
                          color: BesideColors.verified,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'No files selected',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: BesideColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Drop files or folders here, or tap to browse',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 12,
                          color: BesideColors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Tap "Pick Files" or "Pick Folder" to add items to send to ${widget.peer.deviceName}',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 11,
                          color: BesideColors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 14),
          ],

          // Queue Screen with Per-File States
          if (_queue.isNotEmpty) ...[
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'TRANSFER QUEUE (${_queue.length} items • ${_formatBytes(_totalQueueBytes())})',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 0.9,
                    color: BesideColors.textMuted,
                  ),
                ),
                if (!_isTransferring && !_isCompleted)
                  InkWell(
                    onTap: _clearQueue,
                    borderRadius: BorderRadius.circular(6),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      child: Text(
                        'Clear',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: BesideColors.textSecondary,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Container(
              constraints: const BoxConstraints(maxHeight: 160),
              decoration: BoxDecoration(
                color: BesideColors.surfaceInput,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: BesideColors.borderSubtle,
                ),
              ),
              child: ListView.separated(
                shrinkWrap: true,
                padding: const EdgeInsets.symmetric(vertical: 4),
                itemCount: _queue.length,
                separatorBuilder: (context, index) => Divider(height: 1, color: BesideColors.borderSubtle),
                itemBuilder: (context, idx) {
                  final item = _queue[idx];
                  return ListTile(
                    dense: true,
                    visualDensity: VisualDensity.compact,
                    leading: Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        color: BesideColors.surfaceRaised,
                        borderRadius: BorderRadius.circular(7),
                        border: Border.all(color: BesideColors.borderSubtle, width: 1),
                      ),
                      child: Icon(_getFileIcon(item.relpath), size: 15, color: BesideColors.textSecondary),
                    ),
                    title: Text(
                      item.relpath,
                      style: TextStyle(fontSize: 12.5, color: BesideColors.textPrimary, fontWeight: FontWeight.w500),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _buildItemStatusIcon(item.status),
                        const SizedBox(width: 8),
                        Text(
                          _formatBytes(item.size),
                          style: TextStyle(fontSize: 11, color: BesideColors.textSecondary),
                        ),
                        if (!_isTransferring && !_isCompleted) ...[
                          const SizedBox(width: 6),
                          InkWell(
                            borderRadius: BorderRadius.circular(10),
                            onTap: () {
                              setState(() {
                                _queue.removeAt(idx);
                              });
                            },
                            child: Padding(
                              padding: EdgeInsets.all(3),
                              child: Icon(Icons.close_rounded, size: 13, color: BesideColors.textMuted),
                            ),
                          ),
                        ],
                      ],
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 14),
          ],

          // Progress Area
          if (_isTransferring || _isCompleted) ...[
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: BesideColors.surfaceInput,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: BesideColors.border,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          _statusMessage,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: _errorMessage != null
                                ? BesideColors.danger
                                : (_isSluggish ? BesideColors.amber : BesideColors.textPrimary),
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (_isTransferring)
                        Text(
                          '${(_batchProgress * 100).toStringAsFixed(0)}%',
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontWeight: FontWeight.bold,
                            color: BesideColors.textPrimary,
                          ),
                        ),
                    ],
                  ),
                  if (_isTransferring && _currentFileName.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      _currentFileName,
                      style: TextStyle(
                        fontSize: 11,
                        color: BesideColors.textSecondary,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                  const SizedBox(height: 10),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: LinearProgressIndicator(
                      value: _batchProgress > 0 ? _batchProgress : null,
                      minHeight: 8,
                      backgroundColor: BesideColors.border,
                      color: _errorMessage != null
                          ? BesideColors.danger
                          : BesideColors.verified,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        '${_formatBytes(_batchBytesTransferred)} / ${_formatBytes(_batchTotalBytes)}',
                        style:
                            const TextStyle(fontSize: 12, color: Colors.grey),
                      ),
                      if (_speedMbps > 0)
                        Text(
                          '${_speedMbps.toStringAsFixed(2)} MB/s',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: BesideColors.verified,
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
          ],

          if (_failedFiles.isNotEmpty) ...[
            Text(
              'Failed files: ${_failedFiles.join(", ")}',
              style: const TextStyle(color: Colors.redAccent, fontSize: 12),
            ),
            const SizedBox(height: 10),
          ],

          if (_errorMessage != null) ...[
            if (_errorMessage!.contains('PEER_TRUST_REJECTED')) ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: BesideColors.dangerBg,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: BesideColors.danger.withValues(alpha: 0.4)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.lock_reset_rounded, size: 18, color: BesideColors.danger),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '${widget.peer.deviceName} may have removed you',
                            style: TextStyle(
                              color: BesideColors.danger,
                              fontWeight: FontWeight.bold,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'The remote device rejected your certificate. You must re-pair with ${widget.peer.deviceName} to restore trust and transfer files.',
                      style: TextStyle(
                        color: BesideColors.textSecondary,
                        fontSize: 12,
                        height: 1.3,
                      ),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: () {
                          widget.state.dismissActiveJob();
                          safePopRoute(context);
                          PairingSheet.showOutgoing(context, widget.state, widget.peer);
                        },
                        icon: const Icon(Icons.sync_lock_rounded, size: 16),
                        label: Text('Re-Pair with ${widget.peer.deviceName}'),
                        style: FilledButton.styleFrom(
                          backgroundColor: BesideColors.buttonPrimary,
                          foregroundColor: BesideColors.buttonPrimaryForeground,
                          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 16),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ] else ...[
              Text(
                _errorMessage!,
                style: const TextStyle(color: Colors.redAccent, fontSize: 12),
              ),
            ],
            const SizedBox(height: 10),
          ],

          // Footer Actions with SafeArea & Refined Contrast
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Builder(
                builder: (context) {
                  if (!_isTransferring && !_isCompleted) {
                    final hasItems = _queue.isNotEmpty;
                    final totalBytes = _totalQueueBytes();
                    final count = _queue.length;

                    return SizedBox(
                      width: double.infinity,
                      height: 50,
                      child: FilledButton(
                        onPressed: hasItems ? _startSend : null,
                        style: FilledButton.styleFrom(
                          backgroundColor: hasItems ? BesideColors.buttonPrimary : BesideColors.surfaceRaised,
                          foregroundColor: hasItems ? BesideColors.buttonPrimaryFg : BesideColors.textMuted,
                          disabledBackgroundColor: BesideColors.surfaceRaised,
                          disabledForegroundColor: BesideColors.textMuted,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                            side: BorderSide(
                              color: hasItems ? Colors.transparent : BesideColors.borderSubtle,
                              width: 1,
                            ),
                          ),
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.arrow_upward_rounded,
                              size: 18,
                              color: hasItems ? BesideColors.buttonPrimaryFg : BesideColors.textMuted,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              !hasItems
                                  ? 'Select Files or Folder'
                                  : (count == 1
                                      ? 'Send File'
                                      : 'Send $count Files'),
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.bold,
                                letterSpacing: 0.2,
                                color: hasItems ? BesideColors.buttonPrimaryFg : BesideColors.textMuted,
                              ),
                            ),
                            if (hasItems) ...[
                              const SizedBox(width: 8),
                              Container(
                                width: 3.5,
                                height: 3.5,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: BesideColors.buttonPrimaryFg.withValues(alpha: 0.6),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                _formatBytes(totalBytes),
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: BesideColors.buttonPrimaryFg.withValues(alpha: 0.85),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    );
                  } else if (_isTransferring) {
                    return SizedBox(
                      width: double.infinity,
                      height: 50,
                      child: OutlinedButton.icon(
                        onPressed: _cancelTransfer,
                        icon: Icon(Icons.close_rounded, size: 18, color: BesideColors.danger),
                        label: Text(
                          'Cancel Transfer',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                            color: BesideColors.danger,
                          ),
                        ),
                        style: OutlinedButton.styleFrom(
                          side: BorderSide(color: BesideColors.danger, width: 1.2),
                          backgroundColor: BesideColors.dangerBg,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                      ),
                    );
                  } else {
                    return Row(
                      children: [
                        Expanded(
                          child: SizedBox(
                            height: 50,
                            child: OutlinedButton.icon(
                              onPressed: () {
                                widget.state.dismissActiveJob();
                                setState(() {
                                  _isCompleted = false;
                                  _isTransferring = false;
                                  _errorMessage = null;
                                  _statusMessage = 'Select files or folder to send';
                                  _queue.clear();
                                });
                                _pickFiles();
                              },
                              icon: const Icon(Icons.add_rounded, size: 18),
                              label: const Text(
                                'Send More',
                                style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                              ),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: BesideColors.textPrimary,
                                side: BorderSide(color: BesideColors.border, width: 1.2),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: SizedBox(
                            height: 50,
                            child: FilledButton.icon(
                              onPressed: () {
                                widget.state.dismissActiveJob();
                                safePopRoute(context);
                              },
                              icon: const Icon(Icons.check_circle_rounded, size: 18),
                              label: const Text(
                                'Done',
                                style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                              ),
                              style: FilledButton.styleFrom(
                                backgroundColor: BesideColors.surfaceRaised,
                                foregroundColor: BesideColors.textPrimary,
                                side: BorderSide(color: BesideColors.border, width: 1.2),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    );
                  }
                },
              ),
            ),
          ),
        ],
      ),
    ),
  ),
);
  }

  IconData _getFileIcon(String relpath) {
    final lower = relpath.toLowerCase();
    if (lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.png') ||
        lower.endsWith('.webp') ||
        lower.endsWith('.gif') ||
        lower.endsWith('.svg')) {
      return Icons.image_rounded;
    }
    if (lower.endsWith('.mp4') ||
        lower.endsWith('.mkv') ||
        lower.endsWith('.mov') ||
        lower.endsWith('.webm') ||
        lower.endsWith('.avi')) {
      return Icons.video_file_rounded;
    }
    if (lower.endsWith('.mp3') ||
        lower.endsWith('.wav') ||
        lower.endsWith('.m4a') ||
        lower.endsWith('.aac') ||
        lower.endsWith('.flac')) {
      return Icons.audio_file_rounded;
    }
    if (lower.endsWith('.zip') ||
        lower.endsWith('.tar') ||
        lower.endsWith('.gz') ||
        lower.endsWith('.rar') ||
        lower.endsWith('.7z')) {
      return Icons.folder_zip_rounded;
    }
    if (lower.endsWith('.pdf') ||
        lower.endsWith('.doc') ||
        lower.endsWith('.docx') ||
        lower.endsWith('.txt') ||
        lower.endsWith('.md')) {
      return Icons.description_rounded;
    }
    return Icons.insert_drive_file_rounded;
  }

  Widget _buildItemStatusIcon(FileTransferStatus status) {
    switch (status) {
      case FileTransferStatus.pending:
        return Icon(Icons.schedule_rounded, size: 16, color: BesideColors.textMuted);
      case FileTransferStatus.streaming:
        return SizedBox(
          width: 14,
          height: 14,
          child: CircularProgressIndicator(strokeWidth: 2, color: BesideColors.accent),
        );
      case FileTransferStatus.completed:
        return Icon(Icons.check_circle_rounded,
            size: 16, color: BesideColors.verified);
      case FileTransferStatus.failed:
        return Icon(Icons.error_outline_rounded,
            size: 16, color: BesideColors.danger);
      case FileTransferStatus.skipped:
        return Icon(Icons.skip_next_rounded,
            size: 16, color: BesideColors.amber);
    }
  }
}
