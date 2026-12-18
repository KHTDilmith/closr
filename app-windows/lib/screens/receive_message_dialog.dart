import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../src/rust/api/app_api.dart';
import '../state/beside_state.dart';
import '../theme/beside_theme.dart';
import 'chat_screen.dart';

class ReceiveMessageDialog extends StatefulWidget {
  final BesideState state;
  final ListenerEvent? incomingEvent;
  final ReceivedTextMessage? initialMessage;

  const ReceiveMessageDialog({
    super.key,
    required this.state,
    this.incomingEvent,
    this.initialMessage,
  });

  static Future<void> show(
    BuildContext context,
    BesideState state,
    ListenerEvent event,
  ) {
    return showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => ReceiveMessageDialog(
        state: state,
        incomingEvent: event,
      ),
    );
  }

  static Future<void> showReceived(
    BuildContext context,
    BesideState state,
    ReceivedTextMessage message,
  ) {
    return showDialog(
      context: context,
      barrierDismissible: true,
      builder: (_) => ReceiveMessageDialog(
        state: state,
        initialMessage: message,
      ),
    );
  }

  @override
  State<ReceiveMessageDialog> createState() => _ReceiveMessageDialogState();
}

class _ReceiveMessageDialogState extends State<ReceiveMessageDialog> {
  bool _hasAnswered = false;
  bool _isReceiving = false;
  String? _messageText;
  bool _copied = false;
  bool _answeredInDialog = false;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    widget.state.addListener(_onStateUpdated);
    if (widget.initialMessage != null) {
      _messageText = widget.initialMessage!.content;
      _isReceiving = false;
      _hasAnswered = true;
      if (widget.state.autoCopyReceivedText) {
        _copyToClipboard(silent: true);
      }
    }
    _syncWithState();
  }

  @override
  void dispose() {
    widget.state.removeListener(_onStateUpdated);
    super.dispose();
  }

  void _onStateUpdated() {
    if (!mounted) return;
    final wasClosing = _closing;
    _syncWithState();
    if (wasClosing != _closing) setState(() {});
  }

  /// If the request was answered outside this dialog (toast Accept/Decline,
  /// toast Copy, pending card) or expired before the user saw it, close the
  /// stale prompt. An accepted message is surfaced via the received-message dialog.
  void _syncWithState() {
    if (_closing) return;
    final tid =
        widget.incomingEvent?.transferId ?? widget.initialMessage?.transferId;
    if (tid != null && widget.state.isCompletionDialogDismissed(tid)) {
      _closeDialog();
      return;
    }
    if (_answeredInDialog || widget.incomingEvent == null) return;
    if (tid == null ||
        widget.state.isIncomingTransferPending(tid) ||
        !widget.state.wasIncomingTransferResolved(tid)) {
      return;
    }

    // If the transfer was accepted and completed, show the received message rather than closing abruptly.
    final lastMsg = widget.state.lastReceivedMessage;
    final activeJob = widget.state.activeJob;
    final receivedContent = (lastMsg != null && lastMsg.transferId == tid)
        ? lastMsg.content
        : (activeJob != null && activeJob.id == tid ? activeJob.textMessageContent : null);

    if (receivedContent != null && receivedContent.isNotEmpty) {
      _hasAnswered = true;
      _isReceiving = false;
      _messageText = receivedContent;
      if (widget.state.autoCopyReceivedText) {
        _copyToClipboard(silent: true);
      }
      return;
    }

    _closeDialog();
  }

  void _closeDialog() {
    if (_closing) return;
    _hasAnswered = true;
    _closing = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        safePopRoute(context);
      }
    });
  }

  bool _dismissNow() {
    if (_closing) return false;
    _hasAnswered = true;
    _closing = true;
    return safePopRoute(context);
  }

  void _respond(bool accept) {
    if (_hasAnswered) return;
    _answeredInDialog = true;
    final transferId = widget.incomingEvent?.transferId;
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

  Future<void> _copyToClipboard({bool silent = false}) async {
    final text = _messageText;
    if (text == null || text.isEmpty) return;

    await Clipboard.setData(ClipboardData(text: text));
    HapticFeedback.lightImpact();

    if (mounted) {
      setState(() {
        _copied = true;
      });

      if (!silent) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                Icon(Icons.check_circle_rounded, color: BesideColors.verified, size: 18),
                const SizedBox(width: 8),
                const Expanded(child: Text('Message copied to clipboard!')),
              ],
            ),
            duration: const Duration(seconds: 2),
            backgroundColor: BesideColors.surfaceRaised,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_closing) {
      return const SizedBox.shrink();
    }
    return ListenableBuilder(
      listenable: widget.state,
      builder: (context, _) {
        final job = widget.state.activeJob;
        final senderName = widget.incomingEvent?.peerDeviceName ??
            widget.initialMessage?.senderName ??
            job?.peerName ??
            'Closr Device';
        final senderFp = widget.incomingEvent?.peerFingerprint ??
            widget.initialMessage?.senderFingerprint ??
            job?.peerFingerprint ??
            '';
        final isTrusted = widget.incomingEvent?.isTrusted ??
            widget.initialMessage?.isTrusted ??
            false;

        // Check if message arrived in state or job
        if (_messageText == null) {
          if (widget.state.lastReceivedMessage != null) {
            _messageText = widget.state.lastReceivedMessage!.content;
            if (widget.state.autoCopyReceivedText) {
              _copyToClipboard(silent: true);
            }
          } else if (job?.textMessageContent != null) {
            _messageText = job!.textMessageContent;
            if (widget.state.autoCopyReceivedText) {
              _copyToClipboard(silent: true);
            }
          }
        }

        final isComplete = _messageText != null && _messageText!.isNotEmpty;

        return Dialog(
          backgroundColor: Colors.transparent,
          elevation: 0,
          insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
          child: Container(
            constraints: const BoxConstraints(maxWidth: 460),
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: BesideColors.surface,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: BesideColors.border, width: 1.5),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.14),
                  blurRadius: 30,
                  offset: const Offset(0, 10),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Header Row
                Padding(
                  padding: const EdgeInsets.fromLTRB(22, 20, 14, 14),
                  child: Row(
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: isComplete
                              ? BesideColors.verifiedBg
                              : BesideColors.surfaceRaised,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: isComplete
                                ? BesideColors.verified.withValues(alpha: 0.3)
                                : BesideColors.border,
                            width: 1,
                          ),
                        ),
                        child: Icon(
                          isComplete
                              ? Icons.chat_bubble_rounded
                              : Icons.chat_bubble_outline_rounded,
                          color: isComplete ? BesideColors.verified : BesideColors.textPrimary,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              isComplete ? 'Direct Message' : 'Incoming Message',
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.bold,
                                color: BesideColors.textPrimary,
                                letterSpacing: -0.2,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'From $senderName',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: BesideColors.textSecondary,
                                fontWeight: FontWeight.w500,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        icon: Icon(Icons.close_rounded, size: 20, color: BesideColors.textSecondary),
                        tooltip: 'Close',
                        splashRadius: 18,
                        onPressed: () {
                          if (!_hasAnswered && widget.incomingEvent != null) {
                            _respond(false);
                          } else {
                            _dismissNow();
                          }
                        },
                      ),
                    ],
                  ),
                ),

                // Content
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(horizontal: 22),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Trust Badge
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                          decoration: BoxDecoration(
                            color: isTrusted ? BesideColors.verifiedBg : BesideColors.amberBg,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: (isTrusted ? BesideColors.verified : BesideColors.amber)
                                  .withValues(alpha: 0.3),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                isTrusted ? Icons.verified_user_rounded : Icons.shield_outlined,
                                size: 14,
                                color: isTrusted ? BesideColors.verified : BesideColors.amber,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                isTrusted ? 'VERIFIED DEVICE (Paired)' : 'UNPAIRED SENDER',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.bold,
                                  letterSpacing: 0.4,
                                  color: isTrusted ? BesideColors.verified : BesideColors.amber,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),

                        if (!isComplete && !_isReceiving) ...[
                          // Pre-Accept Prompt
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: BesideColors.surfaceInput,
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(color: BesideColors.borderSubtle, width: 1),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Icon(Icons.textsms_outlined, size: 20, color: BesideColors.accent),
                                    const SizedBox(width: 8),
                                    Text(
                                      'Direct Text Note',
                                      style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 14,
                                        color: BesideColors.textPrimary,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  '$senderName wants to send you a text message / clipboard snippet directly.',
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: BesideColors.textSecondary,
                                    height: 1.4,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  'Accepting will display the message here and automatically copy it to your clipboard for instant pasting.',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: BesideColors.textMuted,
                                    height: 1.35,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ] else if (_isReceiving && !isComplete) ...[
                          // Receiving in progress
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 16),
                            decoration: BoxDecoration(
                              color: BesideColors.surfaceInput,
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(color: BesideColors.borderSubtle, width: 1),
                            ),
                            child: Column(
                              children: [
                                SizedBox(
                                  width: 24,
                                  height: 24,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.5,
                                    color: BesideColors.accent,
                                  ),
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  'Receiving message from $senderName...',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: BesideColors.textPrimary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ] else ...[
                          // Message Received Display
                          // Auto-copied toast banner
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            decoration: BoxDecoration(
                              color: BesideColors.verifiedBg,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: BesideColors.verified.withValues(alpha: 0.3),
                                width: 1,
                              ),
                            ),
                            child: Row(
                              children: [
                                Icon(Icons.check_circle_rounded, color: BesideColors.verified, size: 16),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    _copied
                                        ? 'Copied to clipboard! Ready to paste'
                                        : 'Message received',
                                    style: TextStyle(
                                      color: BesideColors.verified,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),

                          // High-contrast, selectable text content bubble
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: BesideColors.surfaceInput,
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(color: BesideColors.border, width: 1.2),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                SelectableText(
                                  _messageText!,
                                  style: TextStyle(
                                    fontSize: 14.5,
                                    height: 1.45,
                                    color: BesideColors.textPrimary,
                                    letterSpacing: 0.1,
                                  ),
                                ),
                                const SizedBox(height: 12),
                                Align(
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    '${_messageText!.length} ${_messageText!.length == 1 ? 'character' : 'characters'}',
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: BesideColors.textMuted,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],

                        if (senderFp.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          Text(
                            'Device SPKI: ${senderFp.length > 24 ? "${senderFp.substring(0, 20)}..." : senderFp}',
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 10,
                              color: BesideColors.textMuted,
                            ),
                          ),
                        ],
                        const SizedBox(height: 4),
                      ],
                    ),
                  ),
                ),

                // Actions Footer
                Padding(
                  padding: const EdgeInsets.fromLTRB(22, 16, 22, 22),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (!isComplete && !_isReceiving) ...[
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton(
                                onPressed: () => _respond(false),
                                style: OutlinedButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(vertical: 12),
                                  side: BorderSide(color: BesideColors.border, width: 1.2),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                ),
                                child: Text(
                                  'Decline',
                                  style: TextStyle(
                                    color: BesideColors.textSecondary,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              flex: 2,
                              child: FilledButton.icon(
                                onPressed: () => _respond(true),
                                icon: const Icon(Icons.mark_chat_read_rounded, size: 16),
                                label: const Text('View & Copy Message'),
                                style: FilledButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(vertical: 12),
                                  backgroundColor: BesideColors.buttonPrimary,
                                  foregroundColor: BesideColors.buttonPrimaryForeground,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ] else if (isComplete) ...[
                        Row(
                          children: [
                            // Reply button
                            Builder(
                              builder: (ctx) {
                                final replyPeer = widget.state.discoveredPeers.where(
                                  (p) => p.deviceName == senderName || (senderFp.isNotEmpty && p.fingerprint == senderFp),
                                ).firstOrNull;

                                if (replyPeer == null) return const SizedBox.shrink();

                                return Expanded(
                                  child: Padding(
                                    padding: const EdgeInsets.only(right: 8),
                                    child: OutlinedButton.icon(
                                      onPressed: () {
                                        if (!_dismissNow()) return;
                                        ChatScreen.show(context, widget.state, replyPeer);
                                      },
                                      icon: const Icon(Icons.chat_bubble_outline_rounded, size: 15),
                                      label: const Text('Chat'),
                                      style: OutlinedButton.styleFrom(
                                        padding: const EdgeInsets.symmetric(vertical: 12),
                                        side: BorderSide(color: BesideColors.border, width: 1.2),
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(12),
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: _copyToClipboard,
                                icon: const Icon(Icons.copy_rounded, size: 15),
                                label: const Text('Copy'),
                                style: OutlinedButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(vertical: 12),
                                  side: BorderSide(color: BesideColors.border, width: 1.2),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: FilledButton(
                                onPressed: _dismissNow,
                                style: FilledButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(vertical: 12),
                                  backgroundColor: BesideColors.buttonPrimary,
                                  foregroundColor: BesideColors.buttonPrimaryForeground,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                ),
                                child: const Text('Done', style: TextStyle(fontWeight: FontWeight.bold)),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
