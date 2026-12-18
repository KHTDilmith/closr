import 'package:flutter/material.dart';
import '../src/rust/api/app_api.dart';
import '../state/beside_state.dart';
import '../theme/beside_theme.dart';
import 'receive_message_dialog.dart';

class ReceiveDialog extends StatefulWidget {
  final BesideState state;
  final ListenerEvent incomingEvent;

  const ReceiveDialog({
    super.key,
    required this.state,
    required this.incomingEvent,
  });

  static Future<void> show(
      BuildContext context, BesideState state, ListenerEvent event) {
    return showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => ReceiveDialog(state: state, incomingEvent: event),
    );
  }

  @override
  State<ReceiveDialog> createState() => _ReceiveDialogState();
}

class _ReceiveDialogState extends State<ReceiveDialog> {
  bool _hasAnswered = false;
  bool _isReceiving = false;
  bool _answeredInDialog = false;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    widget.state.addListener(_onStateUpdated);
    // The dialog may be built long after the request was pushed (e.g. the window
    // was hidden in the tray and the user already answered from the toast), so
    // reconcile with the current state immediately, not only on later changes.
    _syncWithState();
  }

  @override
  void dispose() {
    widget.state.removeListener(_onStateUpdated);
    super.dispose();
  }

  void _onStateUpdated() {
    if (!mounted) return;
    final before = (_hasAnswered, _isReceiving, _closing);
    _syncWithState();
    if (before != (_hasAnswered, _isReceiving, _closing)) {
      setState(() {});
    }
  }

  /// Reconciles this dialog with transfers answered outside it (toast Accept /
  /// Decline, completion toast Open / Open folder, pending card, expiry).
  void _syncWithState() {
    if (_closing) return;
    final evt = widget.incomingEvent;
    final evtName = evt.fileName ?? '';
    final delegatesToText = evtName == 'Direct Message' ||
        evtName.contains('beside_text_') ||
        (evt.filesPreview ?? const <String>[]).any((p) => p.contains('beside_text_'));
    if (delegatesToText) return; // ReceiveMessageDialog reconciles itself.
    final tid = widget.incomingEvent.transferId;
    if (tid == null) return;

    // If the user clicked "Open" or "Open folder" on the Windows completion
    // toast, close this dialog automatically even if it was accepted in-app.
    if (widget.state.isCompletionDialogDismissed(tid)) {
      _hasAnswered = true;
      _closeDialog();
      return;
    }

    if (_answeredInDialog) return;

    if (widget.state.isIncomingTransferPending(tid) ||
        !widget.state.wasIncomingTransferResolved(tid)) {
      return;
    }

    final job = widget.state.activeJob;
    final isLiveJob = job != null && job.id == tid && job.isActive;
    if (isLiveJob) {
      // Accepted elsewhere and still actively transferring: show live progress.
      _hasAnswered = true;
      _isReceiving = true;
      return;
    }
    // Answered elsewhere and already finished (completion toast already shown),
    // declined, or expired: close quietly instead of staying open or re-prompting.
    _hasAnswered = true;
    _closeDialog();
  }

  void _closeDialog() {
    if (_closing) return;
    _closing = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        safePopRoute(context);
      }
    });
  }

  bool _dismissNow() {
    if (_closing) return false;
    _closing = true;
    return safePopRoute(context);
  }

  void _respond(bool accept) {
    if (_hasAnswered) return;
    _answeredInDialog = true;
    final transferId = widget.incomingEvent.transferId;
    if (transferId != null) {
      widget.state.confirmIncomingTransfer(transferId, accept);
    }
    _hasAnswered = true;
    if (!accept) {
      _dismissNow();
    } else {
      setState(() {
        _isReceiving = true;
      });
    }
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
    final isBatch = widget.incomingEvent.isBatch ?? false;
    final batchCount = widget.incomingEvent.batchTotalFiles ?? 1;
    final fileName = widget.incomingEvent.fileName ?? (isBatch ? 'Batch Transfer' : 'File');
    final fileSize = widget.incomingEvent.fileSize?.toInt() ?? 0;
    final isTrusted = widget.incomingEvent.isTrusted ?? false;
    final senderName = widget.incomingEvent.peerDeviceName ?? 'Closr Device';
    final senderFp = widget.incomingEvent.peerFingerprint ?? '';
    final preview = widget.incomingEvent.filesPreview ?? [];

    final isText = (fileName == 'Direct Message' || fileName.contains('beside_text_')) ||
        preview.any((p) => p.contains('beside_text_'));
    if (isText) {
      return ReceiveMessageDialog(
        state: widget.state,
        incomingEvent: widget.incomingEvent,
      );
    }

    if (_closing) {
      return const SizedBox.shrink();
    }

    if (_isReceiving) {
      return ListenableBuilder(
        listenable: widget.state,
        builder: (context, _) {
          // Only use the live job if it belongs to THIS transfer. Once it is
          // auto-dismissed (or replaced by another transfer), fall back to the
          // recorded final outcome instead of showing a stale 0% progress bar.
          final tid = widget.incomingEvent.transferId;
          final liveJob = widget.state.activeJob;
          final job = (liveJob != null && liveJob.id == tid) ? liveJob : null;
          final outcome = job == null ? widget.state.receiveOutcomeFor(tid) : null;
          final status = job?.status ?? outcome?.status;
          final outcomeBytes = (outcome?.totalBytes ?? 0) > 0 ? outcome!.totalBytes : fileSize;
          final total = (job?.totalBytes ?? 0) > 0 ? job!.totalBytes : outcomeBytes;
          final transferred = job?.bytesTransferred ??
              (status == TransferJobStatus.completed ? total : 0);
          final speed = job?.speedMbps ?? 0.0;
          final progress = total > 0 ? (transferred / total).clamp(0.0, 1.0) : 0.0;
          final isDone = status == TransferJobStatus.completed;
          final isFailed = status == TransferJobStatus.failed ||
              status == TransferJobStatus.declined;
          final isCancelled = status == TransferJobStatus.cancelled;
          final doneMessage = job?.message ?? outcome?.message;
          final failMessage = job?.error ?? outcome?.error ?? outcome?.message;

          return AlertDialog(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
              side: BorderSide(color: BesideColors.border, width: 1),
            ),
            backgroundColor: BesideColors.surface,
            titlePadding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
            contentPadding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
            actionsPadding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
            title: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: isDone
                        ? BesideColors.verifiedBg
                        : (isFailed
                            ? BesideColors.dangerBg
                            : BesideColors.surfaceRaised),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    isDone
                        ? Icons.check_circle_rounded
                        : (isFailed
                            ? Icons.error_outline_rounded
                            : Icons.downloading_rounded),
                    color: isDone
                        ? BesideColors.verified
                        : (isFailed ? BesideColors.danger : BesideColors.accent),
                    size: 24,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    isDone
                        ? 'Transfer Complete'
                        : (isFailed ? 'Transfer Failed' : 'Receiving Files'),
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: BesideColors.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: BesideColors.surfaceInput,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: BesideColors.borderSubtle, width: 1),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Text(
                                isDone
                                    ? (doneMessage ?? 'All files received')
                                    : (isFailed
                                        ? (failMessage ?? 'Transfer failed')
                                        : 'Receiving from $senderName'),
                                style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 13,
                                  color: isFailed ? BesideColors.danger : BesideColors.textPrimary,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (!isDone && !isFailed)
                              Text(
                                '${(progress * 100).toStringAsFixed(0)}%',
                                style: TextStyle(
                                  fontFamily: 'monospace',
                                  fontWeight: FontWeight.bold,
                                  color: BesideColors.textPrimary,
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: LinearProgressIndicator(
                            value: isDone ? 1.0 : progress.clamp(0.0, 1.0),
                            minHeight: 8,
                            backgroundColor: BesideColors.border,
                            color: isFailed
                                ? BesideColors.danger
                                : BesideColors.verified,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              '${_formatBytes(transferred)} / ${_formatBytes(total)}',
                              style: TextStyle(fontSize: 12, color: BesideColors.textSecondary),
                            ),
                            if (speed > 0 && !isDone)
                              Text(
                                '${speed.toStringAsFixed(2)} MB/s',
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
                  const SizedBox(height: 12),
                  Text(
                    isDone
                        ? 'Files saved to: "${widget.state.saveDirectory ?? 'Downloads/Closr'}"'
                        : 'Transfer will continue in the background if minimized.',
                    style: TextStyle(fontSize: 12, color: BesideColors.textMuted),
                  ),
                ],
              ),
            ),
            actions: [
              if (!isDone && !isFailed && !isCancelled) ...[
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () {
                          final tid = widget.incomingEvent.transferId;
                          if (tid != null) {
                            widget.state.cancelActiveTransfer(tid);
                          }
                          _dismissNow();
                        },
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          side: BorderSide(color: BesideColors.danger, width: 1.5),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: Text(
                          'Cancel',
                          style: TextStyle(
                            color: BesideColors.danger,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton(
                        onPressed: _dismissNow,
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          backgroundColor: BesideColors.surfaceRaised,
                          foregroundColor: BesideColors.textPrimary,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: const Text('Minimize', style: TextStyle(fontWeight: FontWeight.bold)),
                      ),
                    ),
                  ],
                ),
              ] else ...[
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: () {
                      // Only dismiss the dock job if it is this transfer, never another one.
                      if (widget.state.activeJob?.id == widget.incomingEvent.transferId) {
                        widget.state.dismissActiveJob();
                      }
                      _dismissNow();
                    },
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      backgroundColor: BesideColors.buttonPrimary,
                      foregroundColor: BesideColors.buttonPrimaryForeground,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: Text(isDone ? 'Done' : 'Close', style: const TextStyle(fontWeight: FontWeight.bold)),
                  ),
                ),
              ],
            ],
          );
        },
      );
    }

    return AlertDialog(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: BesideColors.border, width: 1),
      ),
      backgroundColor: BesideColors.surface,
      titlePadding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
      contentPadding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
      actionsPadding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: (isTrusted ? BesideColors.verifiedBg : BesideColors.amberBg),
              shape: BoxShape.circle,
            ),
            child: Icon(
              isBatch
                  ? Icons.folder_zip_rounded
                  : (isTrusted ? Icons.download_rounded : Icons.shield_outlined),
              color: isTrusted ? BesideColors.verified : BesideColors.amber,
              size: 24,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              isBatch ? 'Incoming Batch Transfer' : 'Incoming File Transfer',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: BesideColors.textPrimary,
              ),
            ),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Trust badge
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: (isTrusted ? BesideColors.verifiedBg : BesideColors.amberBg),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: (isTrusted ? BesideColors.verified : BesideColors.amber).withValues(alpha: 0.3),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    isTrusted
                        ? Icons.verified_user_rounded
                        : Icons.warning_amber_rounded,
                    size: 16,
                    color: isTrusted ? BesideColors.verified : BesideColors.amber,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    isTrusted
                        ? 'VERIFIED DEVICE (Paired)'
                        : 'UNTRUSTED SENDER (Explicit Accept Required)',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 0.5,
                      color: isTrusted ? BesideColors.verified : BesideColors.amber,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),

            // Summary Box
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: BesideColors.surfaceInput,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: BesideColors.borderSubtle, width: 1),
              ),
              child: Row(
                children: [
                  Icon(
                    isBatch ? Icons.folder_copy_rounded : Icons.insert_drive_file_rounded,
                    size: 36,
                    color: BesideColors.textPrimary,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isBatch ? '$batchCount files' : fileName,
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 15,
                            color: BesideColors.textPrimary,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          isBatch
                              ? 'Total size: ${_formatBytes(fileSize)}'
                              : _formatBytes(fileSize),
                          style: TextStyle(
                            color: BesideColors.textSecondary,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),

            // Batch preview list
            if (isBatch && preview.isNotEmpty) ...[
              Text(
                'Files in this batch:',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: BesideColors.textSecondary,
                ),
              ),
              const SizedBox(height: 6),
              Container(
                constraints: const BoxConstraints(maxHeight: 120),
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: BesideColors.surfaceInput,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: BesideColors.borderSubtle,
                  ),
                ),
                child: SingleChildScrollView(
                  child: Column(
                    children: [
                      for (int idx = 0; idx < preview.length; idx++) ...[
                        if (idx > 0)
                          Divider(height: 8, color: BesideColors.borderSubtle),
                        Row(
                          children: [
                            Icon(Icons.insert_drive_file_outlined,
                                size: 14, color: BesideColors.textMuted),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                preview[idx].toString(),
                                style: TextStyle(
                                    fontSize: 12,
                                    color: BesideColors.textPrimary),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
            ],

            Text(
              'Sender: $senderName',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: BesideColors.textPrimary),
            ),
            if (senderFp.isNotEmpty) ...[
              Text(
                'Fingerprint: ${senderFp.length > 20 ? '${senderFp.substring(0, 16)}...' : senderFp}',
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 10,
                  color: BesideColors.textMuted,
                ),
              ),
              const SizedBox(height: 8),
            ],
            Text(
              isBatch
                  ? 'Accept all $batchCount files into "${widget.state.saveDirectory ?? 'Downloads/Closr'}"?'
                  : 'Do you want to accept this file to your device?',
              style: TextStyle(fontSize: 13, color: BesideColors.textSecondary),
            ),
          ],
        ),
      ),
      actions: [
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: () => _respond(false),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  side: BorderSide(color: BesideColors.border, width: 1.5),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: Text(
                  'Decline',
                  style: TextStyle(
                      color: BesideColors.textSecondary, fontWeight: FontWeight.bold),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: FilledButton(
                onPressed: () => _respond(true),
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  backgroundColor: BesideColors.buttonPrimary,
                  foregroundColor: BesideColors.buttonPrimaryForeground,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: Text(
                  isBatch ? 'Accept Batch' : 'Accept File',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
