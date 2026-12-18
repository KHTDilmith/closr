import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../src/rust/api/app_api.dart' as rust_api;
import '../state/beside_state.dart';
import '../theme/beside_theme.dart';
import 'pairing_sheet.dart';
import 'pro_upgrade_sheet.dart';

class SendMessageSheet extends StatefulWidget {
  final BesideState state;
  final rust_api.DiscoveredPeerCard peer;

  const SendMessageSheet({
    super.key,
    required this.state,
    required this.peer,
  });

  static Future<void> show(
    BuildContext context,
    BesideState state,
    rust_api.DiscoveredPeerCard peer,
  ) {
    return showModalBottomSheet(
      context: context,
      isDismissible: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => SendMessageSheet(state: state, peer: peer),
    );
  }

  @override
  State<SendMessageSheet> createState() => _SendMessageSheetState();
}

class _SendMessageSheetState extends State<SendMessageSheet> {
  final TextEditingController _textController = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  bool _isSending = false;

  @override
  void initState() {
    super.initState();
    // Auto focus text input after sheet animation completes
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _focusNode.requestFocus();
      }
    });
  }

  @override
  void dispose() {
    _textController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (data?.text != null && data!.text!.isNotEmpty) {
      setState(() {
        _textController.text = data.text!;
        _textController.selection = TextSelection.fromPosition(
          TextPosition(offset: _textController.text.length),
        );
      });
      HapticFeedback.lightImpact();
    } else {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Clipboard is empty'),
            duration: Duration(seconds: 2),
          ),
        );
      }
    }
  }

  Future<void> _sendMessage() async {
    final text = _textController.text.trim();
    if (text.isEmpty) return;

    if (!widget.state.isPro &&
        text.runes.length > BesideState.freeMaxTextChars) {
      await showProUpgradeSheet(
        context,
        widget.state,
        reason:
            'Closr Free limits outgoing text messages to ${BesideState.freeMaxTextChars} characters (yours is ${text.runes.length}). Unlock Closr Pro for unlimited text & code snippets.',
      );
      return;
    }

    if (widget.peer.addresses.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Error: Peer has no reachable network address')),
      );
      return;
    }

    setState(() {
      _isSending = true;
    });

    final addr = '${widget.peer.addresses.first}:${widget.peer.port}';

    try {
      await widget.state.sendTextMessage(
        peerAddr: addr,
        peer: widget.peer,
        text: text,
      );
      if (mounted) {
        safePopRoute(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                Icon(Icons.check_circle_rounded, color: BesideColors.verified, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('Message sent to ${widget.peer.deviceName}'),
                ),
              ],
            ),
            duration: const Duration(seconds: 2),
            backgroundColor: BesideColors.surfaceRaised,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isSending = false;
        });
        if (e.toString().contains('PEER_TRUST_REJECTED')) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('${widget.peer.deviceName} may have removed you. Re-pairing is required.'),
              duration: const Duration(seconds: 8),
              action: SnackBarAction(
                label: 'Re-Pair',
                textColor: BesideColors.accent,
                onPressed: () {
                  safePopRoute(context);
                  PairingSheet.showOutgoing(context, widget.state, widget.peer);
                },
              ),
            ),
          );
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Failed to send message: $e')),
          );
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final mediaQuery = MediaQuery.of(context);
    final bottomSafe = mediaQuery.padding.bottom;
    final bottomInsets = mediaQuery.viewInsets.bottom;
    final hasText = _textController.text.trim().isNotEmpty;

    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 580,
          maxHeight: mediaQuery.size.height * 0.85,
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
                      color: BesideColors.border,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
              ],

          // Header
          Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: BesideColors.surfaceRaised,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: BesideColors.border, width: 1),
                ),
                child: Icon(
                  Icons.chat_bubble_outline_rounded,
                  color: BesideColors.textPrimary,
                  size: 20,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Send Message to ${widget.peer.deviceName}',
                      style: TextStyle(
                        fontSize: 16,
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
                          widget.peer.isTrusted ? 'Verified Peer (TLS 1.3)' : 'Nearby Peer',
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
              IconButton(
                icon: Icon(Icons.close_rounded, size: 20, color: BesideColors.textSecondary),
                onPressed: () => safePopRoute(context),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // Quick actions toolbar (Paste from clipboard / Clear)
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              OutlinedButton.icon(
                onPressed: _pasteFromClipboard,
                icon: const Icon(Icons.content_paste_rounded, size: 15),
                label: const Text('Paste from Clipboard', style: TextStyle(fontSize: 12)),
                style: OutlinedButton.styleFrom(
                  foregroundColor: BesideColors.textPrimary,
                  side: BorderSide(color: BesideColors.border, width: 1),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
              if (hasText)
                TextButton(
                  onPressed: () {
                    setState(() {
                      _textController.clear();
                    });
                  },
                  child: Text(
                    'Clear',
                    style: TextStyle(fontSize: 12, color: BesideColors.textSecondary),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),

          // Text Input Area
          Container(
            decoration: BoxDecoration(
              color: BesideColors.surfaceInput,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: _focusNode.hasFocus ? BesideColors.accent : BesideColors.border,
                width: 1.2,
              ),
            ),
            child: TextField(
              controller: _textController,
              focusNode: _focusNode,
              maxLines: 5,
              minLines: 3,
              style: TextStyle(
                fontSize: 14,
                color: BesideColors.textPrimary,
                height: 1.4,
              ),
              onChanged: (_) => setState(() {}),
              decoration: BesideStyles.borderlessInputDecoration(
                hintText: 'Type a message or paste a link/code snippet...',
                hintStyle: TextStyle(
                  color: BesideColors.textMuted,
                  fontSize: 14,
                ),
                contentPadding: const EdgeInsets.all(14),
              ),
            ),
          ),
          const SizedBox(height: 8),

          // Character count & Pro indicator
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 4,
              children: [
                if (!widget.state.isPro)
                  InkWell(
                    key: const Key('unlock_unlimited_text_chip'),
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => showProUpgradeSheet(
                      context,
                      widget.state,
                      reason:
                          'Unlock unlimited direct text & code snippets with Closr Pro.',
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.lock_outline_rounded,
                            size: 12,
                            color: BesideColors.coral,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            'Unlock unlimited text (PRO)',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: BesideColors.coral,
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                else
                  const SizedBox.shrink(),
                Text(
                  widget.state.isPro
                      ? '${_textController.text.runes.length} characters (Unlimited Pro)'
                      : '${_textController.text.runes.length} / ${BesideState.freeMaxTextChars} chars (Free limit)',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: (!widget.state.isPro &&
                            _textController.text.runes.length >
                                BesideState.freeMaxTextChars)
                        ? FontWeight.w700
                        : FontWeight.normal,
                    color: (!widget.state.isPro &&
                            _textController.text.runes.length >
                                BesideState.freeMaxTextChars)
                        ? BesideColors.coral
                        : BesideColors.textMuted,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // Send Action Button
          SizedBox(
            width: double.infinity,
            height: 50,
            child: FilledButton.icon(
              onPressed: hasText && !_isSending ? _sendMessage : null,
              icon: _isSending
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : const Icon(Icons.send_rounded, size: 18),
              label: Text(
                _isSending ? 'Sending...' : 'Send Message',
                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
              ),
              style: FilledButton.styleFrom(
                backgroundColor: BesideColors.accent,
                foregroundColor: BesideColors.accentForeground,
                disabledBackgroundColor: BesideColors.surfaceRaised,
                disabledForegroundColor: BesideColors.textMuted,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  ),
);
  }
}
