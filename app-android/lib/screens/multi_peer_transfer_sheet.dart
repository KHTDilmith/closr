import 'package:flutter/material.dart';
import '../models/history_item.dart';
import '../state/beside_state.dart';
import '../theme/beside_theme.dart';
import '../theme/device_svgs.dart';

/// Modal sheet showing aggregated live status across multiple peer transfer jobs in a session.
class MultiPeerTransferSheet extends StatefulWidget {
  final BesideState state;
  final String? sessionId;

  const MultiPeerTransferSheet({
    super.key,
    required this.state,
    this.sessionId,
  });

  static Future<void> show(
    BuildContext context,
    BesideState state, {
    String? sessionId,
  }) {
    return showModalBottomSheet(
      context: context,
      isDismissible: true,
      enableDrag: false,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => MultiPeerTransferSheet(
        state: state,
        sessionId: sessionId,
      ),
    );
  }

  @override
  State<MultiPeerTransferSheet> createState() => _MultiPeerTransferSheetState();
}

class _MultiPeerTransferSheetState extends State<MultiPeerTransferSheet> {
  List<ActiveTransferJob> _getJobs() {
    final all = widget.state.activeJobsList;
    if (widget.sessionId != null) {
      final sessionJobs = all.where((j) => j.sessionId == widget.sessionId).toList();
      if (sessionJobs.isNotEmpty) return sessionJobs;
      final recent = widget.state.getRecentSessionJobs(widget.sessionId!);
      if (recent.isNotEmpty) return recent;
    }
    final activeMulti = all.where((j) => j.sessionId != null).toList();
    if (activeMulti.isNotEmpty) return activeMulti;
    if (all.isNotEmpty) return all;
    return widget.state.lastCompletedSessionJobs;
  }

  Future<void> _handleRetryPeer(BuildContext context, ActiveTransferJob job) async {
    // Check if files changed on disk
    if (job.modifiedFilesWarning.isNotEmpty) {
      final proceed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: BesideColors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: BesideColors.borderSubtle, width: 1.5),
          ),
          title: Row(
            children: [
              Icon(Icons.warning_amber_rounded, color: BesideColors.amber, size: 22),
              const SizedBox(width: 8),
              const Text('Files Modified on Disk', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'The following files changed since the initial transfer attempt:',
                style: TextStyle(fontSize: 13, color: BesideColors.textSecondary),
              ),
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: BesideColors.surfaceRaised,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  job.modifiedFilesWarning.join('\n'),
                  style: TextStyle(fontSize: 11.5, fontFamily: 'monospace', color: BesideColors.textPrimary),
                  maxLines: 5,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                'Do you want to retry sending with the updated files?',
                style: TextStyle(fontSize: 13, color: BesideColors.textSecondary),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text('Cancel', style: TextStyle(color: BesideColors.textSecondary)),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              style: FilledButton.styleFrom(
                backgroundColor: BesideColors.buttonPrimary,
                foregroundColor: BesideColors.buttonPrimaryForeground,
              ),
              child: const Text('Send Updated Files'),
            ),
          ],
        ),
      );
      if (proceed != true) return;
    }

    await widget.state.retryFailedSendJob(job.id);
  }

  Future<void> _cancelAllJobs(List<ActiveTransferJob> jobs) async {
    for (final j in jobs) {
      if (j.isActive) {
        await widget.state.cancelActiveTransfer(j.id);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final mediaQuery = MediaQuery.of(context);

    return ListenableBuilder(
      listenable: widget.state,
      builder: (context, _) {
        final jobs = _getJobs();
        final activeJobs = jobs.where((j) => j.isActive).toList();
        final hasActive = activeJobs.isNotEmpty;

        final totalBytes = jobs.fold<int>(0, (sum, j) => sum + j.totalBytes);
        final bytesTransferred = jobs.fold<int>(0, (sum, j) => sum + j.bytesTransferred);
        final aggregateSpeed = activeJobs.fold<double>(0.0, (sum, j) => sum + j.speedMbps);
        final completedCount = jobs.where((j) => j.status == TransferJobStatus.completed).length;
        final failedCount = jobs.where((j) =>
            j.status == TransferJobStatus.failed ||
            j.status == TransferJobStatus.declined ||
            j.status == TransferJobStatus.cancelled).length;

        final overallProgress = totalBytes > 0 ? (bytesTransferred / totalBytes).clamp(0.0, 1.0) : 0.0;

        return Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 580,
              maxHeight: mediaQuery.size.height * 0.88,
            ),
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 24, vertical: 36),
              padding: const EdgeInsets.all(20),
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
                  // Header
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(9),
                        decoration: BoxDecoration(
                          color: BesideColors.surfaceRaised,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: BesideColors.borderSubtle, width: 1),
                        ),
                        child: Icon(
                          Icons.hub_rounded,
                          color: BesideColors.textPrimary,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Multi-Device Transfer',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                                color: BesideColors.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              () {
                                if (hasActive) {
                                  return 'Sharing with ${jobs.length} devices • ${BesideState.formatByteSize(bytesTransferred)} / ${BesideState.formatByteSize(totalBytes)} • ${aggregateSpeed.toStringAsFixed(1)} MB/s';
                                }
                                if (jobs.isNotEmpty) {
                                  if (failedCount > 0) {
                                    if (completedCount > 0) {
                                      return '$completedCount of ${jobs.length} delivered • $failedCount failed';
                                    }
                                    return 'All transfers failed • $failedCount of ${jobs.length} failed';
                                  }
                                  return '$completedCount of ${jobs.length} delivered';
                                }
                                BesideHistoryItem? matchedHistory;
                                if (widget.sessionId != null) {
                                  for (final h in widget.state.history) {
                                    if (h.sessionId == widget.sessionId) {
                                      matchedHistory = h;
                                      break;
                                    }
                                  }
                                }
                                if (matchedHistory != null && matchedHistory.recipientNames.isNotEmpty) {
                                  final totalRecipients = matchedHistory.recipientNames.length;
                                  final delivered = matchedHistory.deliveredCount;
                                  final failed = matchedHistory.failedCount;
                                  if (failed > 0) {
                                    if (delivered > 0) {
                                      return '$delivered of $totalRecipients delivered • $failed failed';
                                    }
                                    return 'All transfers failed • $failed of $totalRecipients failed';
                                  }
                                  return '$delivered of $totalRecipients delivered';
                                }
                                return 'All transfers completed';
                              }(),
                              style: TextStyle(
                                fontSize: 12,
                                color: BesideColors.textSecondary,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        icon: Icon(Icons.close_rounded, size: 20, color: BesideColors.textSecondary),
                        onPressed: () => Navigator.of(context).pop(),
                        tooltip: 'Close',
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),

                  // Overall progress bar
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: hasActive ? overallProgress : 1.0,
                      backgroundColor: BesideColors.surfaceRaised,
                      valueColor: AlwaysStoppedAnimation<Color>(
                        hasActive
                            ? BesideColors.buttonPrimary
                            : (failedCount > 0 ? BesideColors.amber : BesideColors.verified),
                      ),
                      minHeight: 6,
                    ),
                  ),
                  const SizedBox(height: 16),

                  // Peer List
                  if (jobs.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 24),
                      child: Center(
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.check_circle_rounded, color: BesideColors.verified, size: 22),
                            const SizedBox(width: 8),
                            Text(
                              'All files delivered successfully',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: BesideColors.textPrimary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  else
                    Flexible(
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: jobs.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 10),
                        itemBuilder: (ctx, idx) {
                          final job = jobs[idx];
                          return _buildPeerJobTile(ctx, job);
                        },
                      ),
                    ),
                  const SizedBox(height: 16),

                  // Footer actions
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      if (hasActive)
                        OutlinedButton.icon(
                          onPressed: () => _cancelAllJobs(jobs),
                          icon: Icon(Icons.cancel_outlined, size: 16, color: BesideColors.danger),
                          label: Text('Cancel All', style: TextStyle(color: BesideColors.danger)),
                          style: OutlinedButton.styleFrom(
                            side: BorderSide(color: BesideColors.danger.withValues(alpha: 0.4)),
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                        )
                      else
                        const SizedBox.shrink(),
                      FilledButton(
                        onPressed: () {
                          if (widget.sessionId != null) {
                            widget.state.dismissSession(widget.sessionId!);
                          }
                          Navigator.of(context).pop();
                        },
                        style: FilledButton.styleFrom(
                          backgroundColor: BesideColors.buttonPrimary,
                          foregroundColor: BesideColors.buttonPrimaryForeground,
                          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 11),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                        child: Text(hasActive ? 'Hide' : 'Done'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildPeerJobTile(BuildContext context, ActiveTransferJob job) {
    Color badgeColor;
    Color badgeBg;
    String statusLabel;

    switch (job.status) {
      case TransferJobStatus.queued:
        badgeColor = BesideColors.textMuted;
        badgeBg = BesideColors.surfaceRaised;
        statusLabel = 'Queued';
        break;
      case TransferJobStatus.connecting:
        badgeColor = BesideColors.accent;
        badgeBg = BesideColors.accentSoft;
        statusLabel = 'Connecting...';
        break;
      case TransferJobStatus.waitingApproval:
        badgeColor = BesideColors.amber;
        badgeBg = BesideColors.amberBg;
        statusLabel = 'Waiting for approval';
        break;
      case TransferJobStatus.transferring:
        badgeColor = BesideColors.textPrimary;
        badgeBg = BesideColors.surfaceHighlight;
        final pct = (job.progress * 100).toInt();
        statusLabel = '$pct% • ${job.speedMbps.toStringAsFixed(1)} MB/s';
        break;
      case TransferJobStatus.completed:
        badgeColor = BesideColors.verified;
        badgeBg = BesideColors.verifiedBg;
        statusLabel = 'Delivered ✓';
        break;
      case TransferJobStatus.declined:
        badgeColor = BesideColors.danger;
        badgeBg = BesideColors.dangerBg;
        statusLabel = 'Declined';
        break;
      case TransferJobStatus.cancelled:
        badgeColor = BesideColors.amber;
        badgeBg = BesideColors.amberBg;
        statusLabel = 'Cancelled';
        break;
      case TransferJobStatus.failed:
        badgeColor = BesideColors.danger;
        badgeBg = BesideColors.dangerBg;
        statusLabel = 'Failed';
        break;
    }

    final isTerminal = job.status == TransferJobStatus.completed ||
        job.status == TransferJobStatus.failed ||
        job.status == TransferJobStatus.declined ||
        job.status == TransferJobStatus.cancelled;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: BesideColors.surfaceRaised,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: BesideColors.borderSubtle, width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              DeviceSvgImage(
                deviceType: job.peerCard?.deviceType ?? 'unknown',
                deviceName: job.peerName,
                width: 22,
                height: 22,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      job.peerName,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: BesideColors.textPrimary,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (job.peerAddr != null && job.peerAddr!.isNotEmpty)
                      Text(
                        job.peerAddr!,
                        style: TextStyle(fontSize: 11, color: BesideColors.textMuted),
                        maxLines: 1,
                      ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: badgeBg,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: badgeColor.withValues(alpha: 0.3), width: 1),
                ),
                child: Text(
                  statusLabel,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: badgeColor,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              if (job.isActive)
                IconButton(
                  icon: Icon(Icons.close_rounded, size: 16, color: BesideColors.textSecondary),
                  onPressed: () => widget.state.cancelActiveTransfer(job.id),
                  tooltip: 'Cancel this transfer',
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                )
              else if (job.status == TransferJobStatus.failed ||
                  job.status == TransferJobStatus.declined ||
                  job.status == TransferJobStatus.cancelled)
                IconButton(
                  icon: Icon(Icons.refresh_rounded, size: 16, color: BesideColors.textSecondary),
                  onPressed: () => _handleRetryPeer(context, job),
                  tooltip: 'Retry transfer',
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                ),
            ],
          ),
          if (job.status == TransferJobStatus.transferring) ...[
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(
                value: job.progress.clamp(0.0, 1.0),
                backgroundColor: BesideColors.surface,
                valueColor: AlwaysStoppedAnimation<Color>(BesideColors.buttonPrimary),
                minHeight: 4,
              ),
            ),
          ],
          if (job.error != null && job.error!.isNotEmpty && isTerminal) ...[
            const SizedBox(height: 4),
            Text(
              job.error!,
              style: TextStyle(fontSize: 11, color: BesideColors.danger),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ],
      ),
    );
  }
}
