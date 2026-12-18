import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/chat_message.dart';
import '../platform/platform_service.dart';
import '../src/rust/api/app_api.dart' as rust_api;
import '../state/beside_state.dart';
import '../theme/beside_theme.dart';
import '../theme/device_svgs.dart';
import 'call_screen.dart';
import 'pro_upgrade_sheet.dart';

class ChatScreen extends StatefulWidget {
  final BesideState state;
  final rust_api.DiscoveredPeerCard peer;

  const ChatScreen({
    super.key,
    required this.state,
    required this.peer,
  });

  static Future<void> show(
    BuildContext context,
    BesideState state,
    rust_api.DiscoveredPeerCard peer,
  ) {
    return Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ChatScreen(state: state, peer: peer),
      ),
    );
  }

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final TextEditingController _textController = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  final ScrollController _scrollController = ScrollController();

  bool _isSearching = false;
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  int _searchMatchIndex = 0;
  List<int> _matchedIndices = [];
  final Map<int, GlobalKey> _itemKeys = {};

  int _pagedLimit = 50;
  bool _isLoadingMore = false;
  int _lastKnownTotalMessages = 0;
  Timer? _livenessTimer;

  @override
  void initState() {
    super.initState();
    _lastKnownTotalMessages = widget.state.getChatMessages(widget.peer.fingerprint).length;
    widget.state.addListener(_onStateUpdated);
    widget.state.markChatAsRead(widget.peer.fingerprint);

    _scrollController.addListener(_onScroll);

    unawaited(widget.state.probePeerLiveness(widget.peer.fingerprint));
    _livenessTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (mounted) {
        unawaited(widget.state.probePeerLiveness(widget.peer.fingerprint));
      }
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollToBottom(animated: false);
    });
  }

  @override
  void dispose() {
    _livenessTimer?.cancel();
    _scrollController.removeListener(_onScroll);
    widget.state.removeListener(_onStateUpdated);
    _textController.dispose();
    _focusNode.dispose();
    _scrollController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _onStateUpdated() {
    if (mounted) {
      final total = widget.state.getChatMessages(widget.peer.fingerprint).length;
      if (_lastKnownTotalMessages > 0 && total > _lastKnownTotalMessages) {
        // Expand limit so incoming message appears at bottom without dropping older loaded messages
        _pagedLimit = (_pagedLimit + (total - _lastKnownTotalMessages)).clamp(50, total);
      }
      _lastKnownTotalMessages = total;
      widget.state.markChatAsRead(widget.peer.fingerprint);
      setState(() {});
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scrollController.hasClients) {
          final pos = _scrollController.position;
          // With reverse: true, offset 0.0 is the bottom (latest message).
          if (pos.pixels <= 80) {
            _scrollToBottom(animated: true);
          }
        }
      });
    }
  }

  void _onScroll() {
    if (!_scrollController.hasClients || _isLoadingMore) return;
    if (_scrollController.position.pixels >= _scrollController.position.maxScrollExtent - 60) {
      final total = widget.state.getChatMessages(widget.peer.fingerprint).length;
      if (_pagedLimit < total) {
        _isLoadingMore = true;
        setState(() {
          _pagedLimit = (_pagedLimit + 50).clamp(0, total);
        });
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _isLoadingMore = false;
        });
      }
    }
  }

  void _scrollToBottom({bool animated = true}) {
    if (!_scrollController.hasClients) return;
    if (animated) {
      _scrollController.animateTo(
        0.0,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    } else {
      _scrollController.jumpTo(0.0);
    }
  }

  rust_api.DiscoveredPeerCard get _currentPeer {
    final norm = widget.peer.fingerprint.trim().toLowerCase();
    return widget.state.discoveredPeers.firstWhere(
      (p) => p.fingerprint.trim().toLowerCase() == norm,
      orElse: () => widget.peer,
    );
  }

  bool get _isPeerOnline {
    final norm = widget.peer.fingerprint.trim().toLowerCase();
    return widget.state.discoveredPeers.any(
      (p) => p.fingerprint.trim().toLowerCase() == norm,
    );
  }

  String get _connectionStatusLabel {
    if (_isPeerOnline) {
      return 'Online';
    }
    return 'Offline';
  }

  Color get _connectionStatusColor {
    if (_isPeerOnline) {
      return BesideColors.emerald;
    }
    return BesideColors.textMuted;
  }

  Future<void> _sendMessage() async {
    final text = _textController.text.trim();
    if (text.isEmpty) return;

    if (!widget.state.isPro && text.runes.length > BesideState.freeMaxTextChars) {
      await showProUpgradeSheet(
        context,
        widget.state,
        reason:
            'Closr Free limits outgoing text messages to ${BesideState.freeMaxTextChars} characters (yours is ${text.runes.length}). Unlock Closr Pro for unlimited text & code snippets.',
      );
      return;
    }

    _textController.clear();
    HapticFeedback.lightImpact();

    await widget.state.sendChatTextMessage(
      peer: _currentPeer,
      text: text,
    );

    _scrollToBottom(animated: true);
  }

  Future<void> _pickAndSendPhotos() async {
    final items = await PlatformService.pickFiles();
    if (items.isEmpty) return;

    final imageItems = items.where((i) {
      final name = i.relpath.toLowerCase();
      return name.endsWith('.jpg') ||
          name.endsWith('.jpeg') ||
          name.endsWith('.png') ||
          name.endsWith('.webp') ||
          name.endsWith('.gif') ||
          name.endsWith('.heic') ||
          name.endsWith('.bmp');
    }).toList();

    final toSend = imageItems.isNotEmpty ? imageItems : items;

    if (!widget.state.isPro && toSend.length > BesideState.freeMaxFilesPerTransfer) {
      if (mounted) {
        await showProUpgradeSheet(
          context,
          widget.state,
          reason:
              'Closr Free allows sending up to ${BesideState.freeMaxFilesPerTransfer} file per transfer. Unlock Closr Pro for unlimited batch sharing.',
        );
      }
      return;
    }

    await widget.state.sendChatFiles(
      peer: _currentPeer,
      items: toSend,
      isFolder: false,
    );
    _scrollToBottom(animated: true);
  }

  Future<void> _pickAndSendFiles() async {
    final items = await PlatformService.pickFiles();
    if (items.isEmpty) return;

    if (!widget.state.isPro && items.length > BesideState.freeMaxFilesPerTransfer) {
      if (mounted) {
        await showProUpgradeSheet(
          context,
          widget.state,
          reason:
              'Closr Free allows sending up to ${BesideState.freeMaxFilesPerTransfer} file per transfer. Unlock Closr Pro for unlimited batch sharing.',
        );
      }
      return;
    }

    await widget.state.sendChatFiles(
      peer: _currentPeer,
      items: items,
      isFolder: false,
    );
    _scrollToBottom(animated: true);
  }

  Future<void> _pickAndSendFolder() async {
    final items = await PlatformService.pickFolder();
    if (items.isEmpty) return;

    if (!widget.state.isPro) {
      if (mounted) {
        await showProUpgradeSheet(
          context,
          widget.state,
          reason: 'Folder sharing requires Closr Pro.',
        );
      }
      return;
    }

    await widget.state.sendChatFiles(
      peer: _currentPeer,
      items: items,
      isFolder: true,
    );
    _scrollToBottom(animated: true);
  }

  Future<void> _pickAndSendAudio() async {
    final items = await PlatformService.pickFiles();
    if (items.isEmpty) return;

    final audioItems = items.where((i) {
      final name = i.relpath.toLowerCase();
      return name.endsWith('.mp3') ||
          name.endsWith('.m4a') ||
          name.endsWith('.wav') ||
          name.endsWith('.flac') ||
          name.endsWith('.aac') ||
          name.endsWith('.ogg') ||
          name.endsWith('.opus');
    }).toList();

    final toSend = audioItems.isNotEmpty ? audioItems : items;

    if (!widget.state.isPro && toSend.length > BesideState.freeMaxFilesPerTransfer) {
      if (mounted) {
        await showProUpgradeSheet(
          context,
          widget.state,
          reason:
              'Closr Free allows sending up to ${BesideState.freeMaxFilesPerTransfer} file per transfer. Unlock Closr Pro for unlimited batch sharing.',
        );
      }
      return;
    }

    await widget.state.sendChatFiles(
      peer: _currentPeer,
      items: toSend,
      isFolder: false,
    );
    _scrollToBottom(animated: true);
  }

  void _showAttachmentBottomSheet(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => _ChatAttachmentSheet(
        peer: _currentPeer,
        isPro: widget.state.isPro,
        onPickPhotos: () {
          Navigator.of(ctx).pop();
          _pickAndSendPhotos();
        },
        onPickFiles: () {
          Navigator.of(ctx).pop();
          _pickAndSendFiles();
        },
        onPickFolder: () {
          Navigator.of(ctx).pop();
          _pickAndSendFolder();
        },
        onPickAudio: () {
          Navigator.of(ctx).pop();
          _pickAndSendAudio();
        },
      ),
    );
  }

  void _onSearchChanged(String query) {
    setState(() {
      _searchQuery = query.trim().toLowerCase();
      _matchedIndices.clear();
      _searchMatchIndex = 0;
      _itemKeys.clear();

      if (_searchQuery.isNotEmpty) {
        final all = widget.state.getChatMessages(_currentPeer.fingerprint);
        for (var i = 0; i < all.length; i++) {
          final m = all[i];
          final textMatch = m.text?.toLowerCase().contains(_searchQuery) ?? false;
          final fileMatch = m.fileName?.toLowerCase().contains(_searchQuery) ?? false;
          if (textMatch || fileMatch) {
            _matchedIndices.add(i);
          }
        }
      }
    });

    if (_matchedIndices.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _jumpToSearchMatch(_searchMatchIndex);
      });
    }
  }

  void _jumpToSearchMatch(int matchIdx) {
    if (_matchedIndices.isEmpty || matchIdx < 0 || matchIdx >= _matchedIndices.length) return;
    final itemIndex = _matchedIndices[matchIdx];
    final all = widget.state.getChatMessages(_currentPeer.fingerprint);
    if (all.isEmpty || !_scrollController.hasClients) return;

    void ensureVisible([int retryCount = 0]) {
      if (!mounted) return;
      final key = _itemKeys[itemIndex];
      final ctx = key?.currentContext;
      if (ctx != null && ctx.mounted) {
        Scrollable.ensureVisible(
          ctx,
          alignment: 0.5,
          duration: const Duration(milliseconds: 150),
          curve: Curves.easeOutCubic,
        );
      } else if (retryCount < 2 && _scrollController.hasClients) {
        int? nearestIndex;
        int nearestDist = 999999;
        for (final entry in _itemKeys.entries) {
          if (entry.value.currentContext != null) {
            final dist = (entry.key - itemIndex).abs();
            if (dist < nearestDist) {
              nearestDist = dist;
              nearestIndex = entry.key;
            }
          }
        }
        if (nearestIndex != null) {
          final nudge = (itemIndex > nearestIndex ? 250.0 : -250.0);
          final newTarget = (_scrollController.offset + nudge).clamp(
            0.0,
            _scrollController.position.maxScrollExtent,
          );
          _scrollController.jumpTo(newTarget);
          WidgetsBinding.instance.addPostFrameCallback((_) => ensureVisible(retryCount + 1));
        }
      }
    }

    final key = _itemKeys[itemIndex];
    final ctx = key?.currentContext;
    if (ctx != null && ctx.mounted) {
      ensureVisible();
      return;
    }

    final maxScroll = _scrollController.position.maxScrollExtent;
    if (maxScroll > 0) {
      final fraction = all.length > 1 ? (itemIndex / (all.length - 1)).clamp(0.0, 1.0) : 0.0;
      final targetScroll = fraction * maxScroll;
      _scrollController.animateTo(
        targetScroll,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeInOut,
      ).then((_) {
        if (!mounted) return;
        WidgetsBinding.instance.addPostFrameCallback((_) => ensureVisible());
      });
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) => ensureVisible());
    }
  }

  void _nextSearchMatch() {
    if (_matchedIndices.isEmpty) return;
    setState(() {
      _searchMatchIndex = (_searchMatchIndex + 1) % _matchedIndices.length;
    });
    _jumpToSearchMatch(_searchMatchIndex);
  }

  void _prevSearchMatch() {
    if (_matchedIndices.isEmpty) return;
    setState(() {
      _searchMatchIndex = (_searchMatchIndex - 1 + _matchedIndices.length) % _matchedIndices.length;
    });
    _jumpToSearchMatch(_searchMatchIndex);
  }

  void _closeSearch() {
    final all = widget.state.getChatMessages(widget.peer.fingerprint);
    setState(() {
      _isSearching = false;
      if (_matchedIndices.isNotEmpty && _searchMatchIndex >= 0 && _searchMatchIndex < _matchedIndices.length) {
        final matchIndex = _matchedIndices[_searchMatchIndex];
        final needed = all.length - matchIndex;
        if (needed > _pagedLimit) {
          _pagedLimit = needed.clamp(50, all.length);
        }
      }
      _searchQuery = '';
      _searchController.clear();
      _matchedIndices = [];
      _itemKeys.clear();
    });
  }

  void _toggleSearch() {
    if (_isSearching) {
      _closeSearch();
    } else {
      setState(() {
        _isSearching = true;
      });
    }
  }

  void _showSharedFilesSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => ChatSharedFilesSheet(
        state: widget.state,
        peer: _currentPeer,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final peer = _currentPeer;
    final allMessages = state.getChatMessages(peer.fingerprint);
    final pagedMessages = (_isSearching && _searchQuery.isNotEmpty) || allMessages.length <= _pagedLimit
        ? allMessages
        : allMessages.sublist(allMessages.length - _pagedLimit);
    final sharedFiles = state.getSharedFilesForPeer(peer.fingerprint);

    return Scaffold(
      backgroundColor: BesideColors.canvas,
      appBar: _buildAppBar(peer, sharedFiles.length),
      body: SafeArea(
        child: Column(
          children: [
            if (widget.state.isPeerBlocked(peer.fingerprint))
              _buildBlockedPeerBanner(peer),
            if (_isSearching) _buildSearchBar(),
            Expanded(
              child: _buildChatBody(pagedMessages),
            ),
            _buildComposer(),
          ],
        ),
      ),
    );
  }

  PreferredSizeWidget _buildAppBar(rust_api.DiscoveredPeerCard peer, int sharedFilesCount) {
    return AppBar(
      backgroundColor: BesideColors.header,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      shape: Border(
        bottom: BorderSide(color: BesideColors.border, width: 1),
      ),
      leading: IconButton(
        icon: Icon(Icons.arrow_back_rounded, color: BesideColors.textPrimary),
        tooltip: 'Back',
        onPressed: () => Navigator.of(context).pop(),
      ),
      titleSpacing: 0,
      title: Row(
        children: [
          BesideDeviceAvatar(
            category: peer.deviceType,
            fallbackName: peer.deviceName,
            size: 38,
            isOnline: _isPeerOnline,
            isTrusted: peer.isTrusted,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  peer.deviceName,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: BesideColors.textPrimary,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: _connectionStatusColor,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        _connectionStatusLabel,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: BesideColors.textSecondary,
                          fontWeight: FontWeight.w500,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
      actions: [
        IconButton(
          tooltip: _isPeerOnline ? 'Voice call' : 'Peer offline',
          icon: Icon(
            Icons.call_rounded,
            color: _isPeerOnline ? BesideColors.emerald : BesideColors.textMuted,
            size: 20,
          ),
          onPressed: _isPeerOnline
              ? () {
                  final nav = Navigator.of(context);
                  unawaited(widget.state.callController.startCall(_currentPeer, video: false));
                  nav.push(
                    MaterialPageRoute(
                      builder: (_) => CallScreen(controller: widget.state.callController),
                    ),
                  );
                }
              : null,
        ),
        IconButton(
          tooltip: _isPeerOnline ? 'Video call' : 'Peer offline',
          icon: Icon(
            Icons.videocam_rounded,
            color: _isPeerOnline ? BesideColors.accent : BesideColors.textMuted,
            size: 21,
          ),
          onPressed: _isPeerOnline
              ? () {
                  final nav = Navigator.of(context);
                  unawaited(widget.state.callController.startCall(_currentPeer, video: true));
                  nav.push(
                    MaterialPageRoute(
                      builder: (_) => CallScreen(controller: widget.state.callController),
                    ),
                  );
                }
              : null,
        ),
        IconButton(
          tooltip: 'Search conversation',
          icon: Icon(
            _isSearching ? Icons.search_off_rounded : Icons.search_rounded,
            color: _isSearching ? BesideColors.accent : BesideColors.textSecondary,
            size: 20,
          ),
          onPressed: _toggleSearch,
        ),
        TextButton.icon(
          key: const Key('chat_shared_files_button'),
          onPressed: _showSharedFilesSheet,
          style: TextButton.styleFrom(
            foregroundColor: BesideColors.textPrimary,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          ),
          icon: Icon(Icons.folder_shared_outlined, size: 18, color: BesideColors.textSecondary),
          label: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: BesideColors.surfaceRaised,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: BesideColors.border, width: 1),
            ),
            child: Text(
              '$sharedFilesCount',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: BesideColors.accent,
              ),
            ),
          ),
        ),
        _buildMoreOptionsMenu(peer),
        const SizedBox(width: 4),
      ],
    );
  }

  Widget _buildBlockedPeerBanner(rust_api.DiscoveredPeerCard peer) {
    return Container(
      key: const Key('chat_blocked_peer_banner'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: BesideColors.danger.withValues(alpha: 0.12),
        border: Border(bottom: BorderSide(color: BesideColors.danger.withValues(alpha: 0.3), width: 1)),
      ),
      child: Row(
        children: [
          Icon(Icons.block_rounded, size: 16, color: BesideColors.danger),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'This device is blocked. Incoming transfers and pairing requests are automatically declined.',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
                color: BesideColors.textPrimary,
              ),
            ),
          ),
          const SizedBox(width: 6),
          TextButton(
            key: const Key('chat_unblock_peer_button'),
            onPressed: () async {
              await widget.state.unblockPeer(peer.fingerprint);
              if (mounted) setState(() {});
            },
            style: TextButton.styleFrom(
              foregroundColor: BesideColors.accent,
              visualDensity: VisualDensity.compact,
            ),
            child: const Text(
              'Unblock',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMoreOptionsMenu(rust_api.DiscoveredPeerCard peer) {
    final isBlocked = widget.state.isPeerBlocked(peer.fingerprint);
    final hasAnyChats = widget.state.conversationFingerprints.isNotEmpty;
    return PopupMenuButton<String>(
      key: const Key('chat_more_options_button'),
      tooltip: 'More options',
      icon: Icon(Icons.more_vert_rounded, color: BesideColors.textSecondary, size: 20),
      color: BesideColors.surfaceRaised,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: BesideColors.border, width: 1),
      ),
      onSelected: (value) async {
        if (value == 'clear_chat') {
          await _confirmAndClearChat(peer);
        } else if (value == 'clear_all_chats') {
          await _confirmAndClearAllChats();
        } else if (value == 'block') {
          await _confirmAndBlockPeer(peer);
        } else if (value == 'unblock') {
          await widget.state.unblockPeer(peer.fingerprint);
          if (mounted) setState(() {});
        }
      },
      itemBuilder: (context) => [
        PopupMenuItem<String>(
          value: 'clear_chat',
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.delete_outline_rounded,
                size: 18,
                color: BesideColors.textSecondary,
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Text(
                  'Clear Chat History',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: BesideColors.textPrimary,
                  ),
                ),
              ),
            ],
          ),
        ),
        if (hasAnyChats)
          PopupMenuItem<String>(
            value: 'clear_all_chats',
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.delete_sweep_rounded,
                  size: 18,
                  color: BesideColors.textSecondary,
                ),
                const SizedBox(width: 10),
                Flexible(
                  child: Text(
                    'Clear All Chats',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: BesideColors.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        PopupMenuItem<String>(
          value: isBlocked ? 'unblock' : 'block',
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                isBlocked ? Icons.check_circle_outline_rounded : Icons.block_rounded,
                size: 18,
                color: isBlocked ? BesideColors.accent : BesideColors.danger,
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Text(
                  isBlocked ? 'Unblock Device' : 'Block Device',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: isBlocked ? BesideColors.textPrimary : BesideColors.danger,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _confirmAndClearChat(rust_api.DiscoveredPeerCard peer) async {
    bool deleteFilesFromDisk = false;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: BesideColors.card,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: BesideColors.border, width: 1),
          ),
          title: Text(
            'Clear chat with ${peer.deviceName}?',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: BesideColors.textPrimary),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'This will remove all chat messages and transfer cards in your conversation with ${peer.deviceName}.',
                style: TextStyle(fontSize: 13, color: BesideColors.textSecondary, height: 1.4),
              ),
              const SizedBox(height: 12),
              InkWell(
                key: const Key('clear_chat_delete_files_checkbox'),
                borderRadius: BorderRadius.circular(8),
                onTap: () => setDialogState(() => deleteFilesFromDisk = !deleteFilesFromDisk),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 22,
                        height: 22,
                        child: Checkbox(
                          value: deleteFilesFromDisk,
                          activeColor: BesideColors.danger,
                          onChanged: (val) => setDialogState(() => deleteFilesFromDisk = val ?? false),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Also delete received files in this chat from disk (sent files are never deleted)',
                          style: TextStyle(fontSize: 12, color: BesideColors.textPrimary),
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
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text('Cancel', style: TextStyle(color: BesideColors.textSecondary)),
            ),
            FilledButton(
              key: const Key('confirm_clear_chat_button'),
              onPressed: () => Navigator.of(ctx).pop(true),
              style: FilledButton.styleFrom(backgroundColor: BesideColors.danger),
              child: const Text('Clear Chat', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      ),
    );
    if (confirmed == true) {
      await widget.state.clearChatForPeer(
        peer.fingerprint,
        deleteFilesFromDisk: deleteFilesFromDisk,
      );
      if (mounted) setState(() {});
    }
  }

  Future<void> _confirmAndClearAllChats() async {
    bool deleteFilesFromDisk = false;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: BesideColors.card,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: BesideColors.border, width: 1),
          ),
          title: Text(
            'Clear all device chats?',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: BesideColors.textPrimary),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'This will remove all chat conversations across every device.',
                style: TextStyle(fontSize: 13, color: BesideColors.textSecondary, height: 1.4),
              ),
              const SizedBox(height: 12),
              InkWell(
                key: const Key('clear_all_chats_delete_files_checkbox'),
                borderRadius: BorderRadius.circular(8),
                onTap: () => setDialogState(() => deleteFilesFromDisk = !deleteFilesFromDisk),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 22,
                        height: 22,
                        child: Checkbox(
                          value: deleteFilesFromDisk,
                          activeColor: BesideColors.danger,
                          onChanged: (val) => setDialogState(() => deleteFilesFromDisk = val ?? false),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Also delete received files from disk (sent files are never deleted)',
                          style: TextStyle(fontSize: 12, color: BesideColors.textPrimary),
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
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text('Cancel', style: TextStyle(color: BesideColors.textSecondary)),
            ),
            FilledButton(
              key: const Key('confirm_clear_all_chats_button'),
              onPressed: () => Navigator.of(ctx).pop(true),
              style: FilledButton.styleFrom(backgroundColor: BesideColors.danger),
              child: const Text('Clear All Chats', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      ),
    );
    if (confirmed == true) {
      await widget.state.clearAllChats(
        deleteFilesFromDisk: deleteFilesFromDisk,
      );
      if (mounted) setState(() {});
    }
  }

  Future<void> _confirmAndBlockPeer(rust_api.DiscoveredPeerCard peer) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: BesideColors.card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: BesideColors.border, width: 1),
        ),
        title: Text(
          'Block ${peer.deviceName}?',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: BesideColors.textPrimary),
        ),
        content: Text(
          'Blocked devices will be hidden from discovery and any incoming transfer or pairing requests from them will be declined automatically.\n\nYou can unblock this device anytime in Settings or from this chat.',
          style: TextStyle(fontSize: 13, color: BesideColors.textSecondary, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text('Cancel', style: TextStyle(color: BesideColors.textSecondary)),
          ),
          FilledButton(
            key: const Key('confirm_block_peer_button'),
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(backgroundColor: BesideColors.danger),
            child: const Text('Block Device', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await widget.state.blockPeer(peer.fingerprint, deviceName: peer.deviceName);
      if (mounted) setState(() {});
    }
  }

  Widget _buildSearchBar() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: BesideColors.surfaceRaised,
        border: Border(bottom: BorderSide(color: BesideColors.border, width: 1)),
      ),
      child: Row(
        children: [
          Icon(Icons.search_rounded, size: 18, color: BesideColors.textSecondary),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: _searchController,
              autofocus: true,
              style: TextStyle(fontSize: 13, color: BesideColors.textPrimary),
              decoration: BesideStyles.borderlessInputDecoration(
                hintText: 'Search messages and files...',
                hintStyle: TextStyle(fontSize: 13, color: BesideColors.textMuted),
                contentPadding: EdgeInsets.zero,
              ),
              onChanged: _onSearchChanged,
            ),
          ),
          if (_matchedIndices.isNotEmpty) ...[
            Text(
              '${_searchMatchIndex + 1} of ${_matchedIndices.length}',
              style: TextStyle(fontSize: 11.5, color: BesideColors.textSecondary),
            ),
            IconButton(
              icon: const Icon(Icons.keyboard_arrow_up_rounded, size: 20),
              color: BesideColors.textSecondary,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
              onPressed: _prevSearchMatch,
            ),
            IconButton(
              icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 20),
              color: BesideColors.textSecondary,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
              onPressed: _nextSearchMatch,
            ),
          ],
          IconButton(
            icon: const Icon(Icons.close_rounded, size: 18),
            color: BesideColors.textMuted,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
            onPressed: _closeSearch,
          ),
        ],
      ),
    );
  }

  Widget _buildChatBody(List<ChatMessage> messages) {
    if (messages.isEmpty) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Container(
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                color: BesideColors.card,
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: BesideColors.border, width: 1.5),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.16),
                    blurRadius: 20,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  BesideDeviceAvatar(
                    category: _currentPeer.deviceType,
                    fallbackName: _currentPeer.deviceName,
                    size: 64,
                    isOnline: _isPeerOnline,
                    isTrusted: _currentPeer.isTrusted,
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'No messages yet',
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: BesideColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Send a message, photo, or file to start sharing with ${_currentPeer.deviceName}.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.4,
                      color: BesideColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: BesideColors.surfaceRaised,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: BesideColors.borderSubtle, width: 1),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.lock_outline_rounded, size: 13, color: BesideColors.accent),
                        const SizedBox(width: 5),
                        Flexible(
                          child: Text(
                            'Direct TLS 1.3 P2P • No Cloud • Zero Server Storage',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w500,
                              color: BesideColors.textSecondary,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'QUICK ACTIONS',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.8,
                        color: BesideColors.textMuted,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      _buildStarterChip(
                        icon: Icons.waving_hand_rounded,
                        label: 'Say "Hello!"',
                        onTap: () {
                          _textController.text = 'Hello! Ready to share files.';
                          _focusNode.requestFocus();
                          setState(() {});
                        },
                      ),
                      _buildStarterChip(
                        icon: Icons.photo_library_outlined,
                        label: 'Share Photos',
                        onTap: _pickAndSendPhotos,
                      ),
                      _buildStarterChip(
                        icon: Icons.attach_file_rounded,
                        label: 'Share Files',
                        onTap: _pickAndSendFiles,
                      ),
                      _buildStarterChip(
                        icon: Icons.folder_open_rounded,
                        label: 'Share Folder',
                        onTap: _pickAndSendFolder,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return ListView.builder(
      controller: _scrollController,
      reverse: true,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      itemCount: messages.length,
      itemBuilder: (context, reversedIndex) {
        final index = messages.length - 1 - reversedIndex;
        final message = messages[index];
        final showDateHeader = index == 0 ||
            !_isSameDay(messages[index - 1].timestamp, message.timestamp);

        final isMatched = _searchQuery.isNotEmpty &&
            ((message.text?.toLowerCase().contains(_searchQuery) ?? false) ||
                (message.fileName?.toLowerCase().contains(_searchQuery) ?? false));

        final isCurrentMatch = isMatched &&
            _matchedIndices.isNotEmpty &&
            _searchMatchIndex >= 0 &&
            _searchMatchIndex < _matchedIndices.length &&
            _matchedIndices[_searchMatchIndex] == index;

        final isPrevSameSender = index > 0 &&
            messages[index - 1].isOutgoing == message.isOutgoing &&
            message.timestamp.difference(messages[index - 1].timestamp).inMinutes < 2 &&
            _isSameDay(messages[index - 1].timestamp, message.timestamp);

        final isNextSameSender = index < messages.length - 1 &&
            messages[index + 1].isOutgoing == message.isOutgoing &&
            messages[index + 1].timestamp.difference(message.timestamp).inMinutes < 2 &&
            _isSameDay(messages[index + 1].timestamp, message.timestamp);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (showDateHeader) _buildDateSeparator(message.timestamp),
            Container(
              key: _itemKeys.putIfAbsent(index, () => GlobalKey()),
              decoration: isCurrentMatch
                  ? BoxDecoration(
                      color: BesideColors.accent.withValues(alpha: 0.35),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: BesideColors.accent, width: 2),
                    )
                  : (isMatched
                      ? BoxDecoration(
                          color: BesideColors.accent.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(12),
                        )
                      : null),
              padding: isMatched ? const EdgeInsets.all(4) : EdgeInsets.zero,
              child: _buildMessageRow(
                message,
                isPrevSameSender: isPrevSameSender,
                isNextSameSender: isNextSameSender,
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildStarterChip({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: BesideColors.tile,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: BesideColors.border, width: 1),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: BesideColors.accent),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: BesideColors.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  bool _isSameDay(DateTime a, DateTime b) {
    return a.year == b.year && a.month == b.month && a.day == b.day;
  }

  Widget _buildDateSeparator(DateTime timestamp) {
    final now = DateTime.now();
    String label;
    if (_isSameDay(timestamp, now)) {
      label = 'Today';
    } else if (_isSameDay(timestamp, now.subtract(const Duration(days: 1)))) {
      label = 'Yesterday';
    } else {
      label = '${timestamp.year}-${timestamp.month.toString().padLeft(2, '0')}-${timestamp.day.toString().padLeft(2, '0')}';
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          decoration: BoxDecoration(
            color: BesideColors.surfaceRaised,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: BesideColors.border, width: 1),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: BesideColors.textSecondary,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMessageRow(
    ChatMessage message, {
    required bool isPrevSameSender,
    required bool isNextSameSender,
  }) {
    final isOutgoing = message.isOutgoing;
    final topPadding = isPrevSameSender ? 2.0 : 8.0;

    return Padding(
      padding: EdgeInsets.only(top: topPadding, bottom: 2),
      child: Row(
        mainAxisAlignment:
            isOutgoing ? MainAxisAlignment.end : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (!isOutgoing) ...[
            if (!isNextSameSender)
              BesideDeviceAvatar(
                category: _currentPeer.deviceType,
                fallbackName: message.senderName,
                size: 28,
                isOnline: _isPeerOnline,
                isTrusted: _currentPeer.isTrusted,
              )
            else
              const SizedBox(width: 28),
            const SizedBox(width: 8),
          ],
          Flexible(
            child: message.isTextMessage
                ? _buildTextBubble(message)
                : _buildFileCard(message),
          ),
          if (isOutgoing) const SizedBox(width: 4),
        ],
      ),
    );
  }

  Widget _buildTextBubble(ChatMessage message) {
    final isOutgoing = message.isOutgoing;
    final timeStr =
        '${message.timestamp.hour.toString().padLeft(2, '0')}:${message.timestamp.minute.toString().padLeft(2, '0')}';
    final screenWidth = MediaQuery.of(context).size.width;
    final maxBubbleWidth = math.min(300.0, screenWidth * 0.78);
    final textContent = message.text ?? '';

    return Container(
      constraints: BoxConstraints(maxWidth: maxBubbleWidth),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: isOutgoing
            ? BesideColors.accent.withValues(alpha: 0.18)
            : BesideColors.surfaceRaised,
        borderRadius: BorderRadius.only(
          topLeft: const Radius.circular(16),
          topRight: const Radius.circular(16),
          bottomLeft: Radius.circular(isOutgoing ? 16 : 4),
          bottomRight: Radius.circular(isOutgoing ? 4 : 16),
        ),
        border: Border.all(
          color: isOutgoing
              ? BesideColors.accent.withValues(alpha: 0.4)
              : BesideColors.border,
          width: 1,
        ),
      ),
      child: Column(
        crossAxisAlignment:
            isOutgoing ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          SelectableText(
            textContent,
            style: TextStyle(
              fontSize: 14,
              color: BesideColors.textPrimary,
              height: 1.35,
            ),
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (textContent.isNotEmpty) ...[
                Material(
                  color: Colors.transparent,
                  child: InkWell(
                    key: Key('copy_chat_message_${message.id}'),
                    onTap: () => _copyMessageText(textContent),
                    borderRadius: BorderRadius.circular(6),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.copy_rounded,
                            size: 12,
                            color: BesideColors.accent,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            'Copy',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: BesideColors.accent,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Text(
                timeStr,
                style: TextStyle(
                  fontSize: 10,
                  color: BesideColors.textMuted,
                ),
              ),
              if (isOutgoing) ...[
                const SizedBox(width: 4),
                _buildStatusTick(message),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _copyMessageText(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    HapticFeedback.lightImpact();
    if (!mounted) return;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            Icon(Icons.check_circle_rounded, size: 16, color: BesideColors.teal),
            const SizedBox(width: 8),
            const Text('Message copied to clipboard'),
          ],
        ),
        backgroundColor: BesideColors.surfaceRaised,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Widget _buildStatusTick(ChatMessage message) {
    switch (message.status) {
      case ChatMessageStatus.pending:
        return Tooltip(
          message: 'Pending (offline)',
          child: Icon(Icons.schedule_rounded, size: 12, color: BesideColors.amber),
        );
      case ChatMessageStatus.sending:
      case ChatMessageStatus.waitingApproval:
      case ChatMessageStatus.transferring:
        return SizedBox(
          width: 10,
          height: 10,
          child: CircularProgressIndicator(
            strokeWidth: 1.5,
            color: BesideColors.accent,
          ),
        );
      case ChatMessageStatus.delivered:
      case ChatMessageStatus.saved:
        return Icon(Icons.done_all_rounded, size: 13, color: BesideColors.accent);
      case ChatMessageStatus.failed:
        return InkWell(
          onTap: () => widget.state.retryChatMessage(message, _currentPeer),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.error_outline_rounded, size: 12, color: BesideColors.coral),
              const SizedBox(width: 2),
              Text(
                'Retry',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  color: BesideColors.coral,
                ),
              ),
            ],
          ),
        );
      case ChatMessageStatus.cancelled:
        return Icon(Icons.block_rounded, size: 12, color: BesideColors.textMuted);
      case ChatMessageStatus.declined:
        return Icon(Icons.cancel_outlined, size: 12, color: BesideColors.coral);
    }
  }

  Widget _buildFileCard(ChatMessage message) {
    final isOutgoing = message.isOutgoing;
    final isFolder = message.isFolder;
    final fileName = message.fileName ?? (isFolder ? 'Folder' : 'File');
    final iconColor = BesideColors.getFileIconColor(fileName, isDirectory: isFolder);

    final showThumbnail = message.isImage && message.localFileExists;
    final screenWidth = MediaQuery.of(context).size.width;
    final maxCardWidth = math.min(300.0, screenWidth * 0.78);

    return Container(
      constraints: BoxConstraints(maxWidth: maxCardWidth),
      decoration: BoxDecoration(
        color: isOutgoing
            ? BesideColors.accent.withValues(alpha: 0.12)
            : BesideColors.surfaceRaised,
        borderRadius: BorderRadius.only(
          topLeft: const Radius.circular(16),
          topRight: const Radius.circular(16),
          bottomLeft: Radius.circular(isOutgoing ? 16 : 4),
          bottomRight: Radius.circular(isOutgoing ? 4 : 16),
        ),
        border: Border.all(
          color: isOutgoing
              ? BesideColors.accent.withValues(alpha: 0.35)
              : BesideColors.border,
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: BesideColors.shadowLight,
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (showThumbnail)
            GestureDetector(
              onTap: () {
                if (message.filePath != null) {
                  PlatformService.openFile(message.filePath!);
                }
              },
              child: Container(
                constraints: const BoxConstraints(
                  minHeight: 120,
                  maxHeight: 220,
                ),
                width: double.infinity,
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.25),
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(15)),
                ),
                child: ClipRRect(
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(15)),
                  child: Image.file(
                    File(message.filePath!),
                    cacheWidth: 800,
                    fit: BoxFit.contain,
                    alignment: Alignment.center,
                    errorBuilder: (context, error, stackTrace) => const SizedBox.shrink(),
                  ),
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: BesideColors.tile,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Center(
                        child: Icon(
                          isFolder
                              ? Icons.folder_rounded
                              : (message.isImage
                                  ? Icons.image_rounded
                                  : Icons.insert_drive_file_rounded),
                          color: iconColor,
                          size: 22,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            message.middleTruncatedName,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: BesideColors.textPrimary,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            message.fileDetailsText,
                            style: TextStyle(
                              fontSize: 11,
                              color: BesideColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 8),

                // Live progress bar if transferring
                if (message.status == ChatMessageStatus.transferring) ...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: message.progress > 0 ? message.progress : null,
                      backgroundColor: BesideColors.tile,
                      valueColor: AlwaysStoppedAnimation<Color>(BesideColors.accent),
                      minHeight: 6,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        '${(message.progress * 100).toInt()}% • ${message.speedMbps > 0 ? message.speedMbps.toStringAsFixed(1) : "0.0"} MB/s',
                        style: TextStyle(fontSize: 11, color: BesideColors.textSecondary),
                      ),
                      if (message.transferId != null)
                        _ChatCancelButton(
                          onTap: () => widget.state.cancelActiveTransfer(message.transferId!),
                        ),
                    ],
                  ),
                ],

                // Action buttons / status indicators based on state
                if (message.status == ChatMessageStatus.waitingApproval && !isOutgoing) ...[
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: ElevatedButton(
                          onPressed: () {
                            if (message.transferId != null) {
                              widget.state.respondToTransfer(message.transferId!, true);
                            }
                          },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: BesideColors.accent,
                            foregroundColor: BesideColors.accentForeground,
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                          child: const Text('Accept', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () {
                            if (message.transferId != null) {
                              widget.state.respondToTransfer(message.transferId!, false);
                            }
                          },
                          style: OutlinedButton.styleFrom(
                            foregroundColor: BesideColors.coral,
                            side: BorderSide(color: BesideColors.coral.withValues(alpha: 0.5)),
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                          child: const Text('Decline', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                        ),
                      ),
                    ],
                  ),
                ] else if (message.status == ChatMessageStatus.waitingApproval && isOutgoing) ...[
                  Text(
                    'Waiting for ${message.senderName} to accept...',
                    style: TextStyle(fontSize: 11, color: BesideColors.amber, fontWeight: FontWeight.w500),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ] else if (message.status == ChatMessageStatus.saved || message.status == ChatMessageStatus.delivered) ...[
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            isOutgoing ? Icons.done_all_rounded : Icons.check_circle_outline_rounded,
                            size: 13,
                            color: isOutgoing ? BesideColors.accent : BesideColors.emerald,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            message.status == ChatMessageStatus.saved ? 'Saved' : 'Delivered',
                            style: TextStyle(
                              fontSize: 11,
                              color: isOutgoing ? BesideColors.accent : BesideColors.emerald,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                      if (message.filePath != null && message.localFileExists) ...[
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _ChatActionButton(
                              label: 'Open',
                              icon: Icons.open_in_new_rounded,
                              isPrimary: true,
                              tooltip: 'Open file',
                              onTap: () => PlatformService.openFile(message.filePath!),
                            ),
                            const SizedBox(width: 6),
                            _ChatActionButton(
                              label: 'Folder',
                              icon: Icons.folder_open_outlined,
                              tooltip: 'Show in folder',
                              onTap: () => PlatformService.openFolder(message.filePath!),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ] else if (message.status == ChatMessageStatus.failed ||
                    (message.status == ChatMessageStatus.pending && isOutgoing)) ...[
                  Row(
                    children: [
                      Icon(
                        message.status == ChatMessageStatus.pending
                            ? Icons.schedule_rounded
                            : Icons.error_outline_rounded,
                        size: 13,
                        color: message.status == ChatMessageStatus.pending
                            ? BesideColors.amber
                            : BesideColors.coral,
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Tooltip(
                          message: message.errorMessage ?? 'Transfer failed',
                          child: Text(
                            message.status == ChatMessageStatus.pending
                                ? 'Not sent • device unreachable'
                                : _formatConciseTransferError(message.errorMessage),
                            style: TextStyle(
                              fontSize: 11,
                              color: message.status == ChatMessageStatus.pending
                                  ? BesideColors.amber
                                  : BesideColors.coral,
                              fontWeight: FontWeight.w500,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                      if (isOutgoing) ...[
                        const SizedBox(width: 8),
                        _ChatRetryButton(
                          label: 'Retry',
                          onTap: () => widget.state.retryChatMessage(message, _currentPeer),
                        ),
                      ],
                    ],
                  ),
                ] else if (message.status == ChatMessageStatus.cancelled) ...[
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.block_rounded, size: 13, color: BesideColors.textMuted),
                      const SizedBox(width: 4),
                      Text(
                        'Transfer cancelled',
                        style: TextStyle(
                          fontSize: 11,
                          color: BesideColors.textMuted,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '• ${message.timestamp.hour.toString().padLeft(2, '0')}:${message.timestamp.minute.toString().padLeft(2, '0')}',
                        style: TextStyle(fontSize: 10, color: BesideColors.textMuted),
                      ),
                    ],
                  ),
                ] else if (message.status == ChatMessageStatus.declined) ...[
                  Text('Declined by recipient', style: TextStyle(fontSize: 11, color: BesideColors.coral)),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _formatConciseTransferError(String? raw) {
    if (raw == null || raw.trim().isEmpty) return 'Transfer failed';
    var cleaned = raw.trim();
    final lower = cleaned.toLowerCase();
    if (lower.contains('timed out waiting for') || lower.contains('approval timed out')) {
      return 'Transfer timed out (no response)';
    }
    if (lower.contains('timed out') || lower.contains('timeout')) {
      return 'Connection timed out';
    }
    if (lower.contains('declined') || lower.contains('rejected')) {
      return 'Declined by recipient';
    }
    if (lower.contains('cancelled') || lower.contains('canceled')) {
      return 'Transfer cancelled';
    }
    if (lower.contains('connection refused') ||
        lower.contains('unreachable') ||
        lower.contains('offline')) {
      return 'Device unreachable';
    }
    if (lower.contains('reset by peer') ||
        lower.contains('broken pipe') ||
        lower.contains('eof')) {
      return 'Connection interrupted';
    }
    const prefixes = [
      'batch transfer failed:',
      'transfer failed:',
      'protocol error:',
      'io error:',
      'network error:',
      'error:',
    ];
    var stripped = true;
    while (stripped) {
      stripped = false;
      final currentLower = cleaned.toLowerCase();
      for (final prefix in prefixes) {
        if (currentLower.startsWith(prefix)) {
          cleaned = cleaned.substring(prefix.length).trim();
          stripped = true;
          break;
        }
      }
    }
    if (cleaned.isEmpty) return 'Transfer failed';
    return cleaned[0].toUpperCase() + cleaned.substring(1);
  }

  Widget _buildComposer() {
    final hasText = _textController.text.trim().isNotEmpty;

    return Container(
      decoration: BoxDecoration(
        color: BesideColors.card,
        border: Border(top: BorderSide(color: BesideColors.border, width: 1)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Streamlined Micro Action Bar (clean 30dp height capsules, non-intrusive)
          SizedBox(
            height: 30,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                _buildQuickPill('Photos', Icons.photo_library_outlined, _pickAndSendPhotos, key: const Key('chat_quick_photos')),
                const SizedBox(width: 6),
                _buildQuickPill('Files', Icons.attach_file_rounded, _pickAndSendFiles, key: const Key('chat_quick_files')),
                const SizedBox(width: 6),
                _buildQuickPill('Folder', Icons.folder_outlined, _pickAndSendFolder, key: const Key('chat_quick_folder')),
                const SizedBox(width: 6),
                _buildQuickPill('Audio', Icons.music_note_outlined, _pickAndSendAudio, key: const Key('chat_quick_audio')),
              ],
            ),
          ),
          const SizedBox(height: 8),

          // Main Composer Row: Attachment '+' Button, Modern Text Field, Send Button
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              // Attachment Action Button '+' (opens bottom sheet with full categories)
              Container(
                width: 42,
                height: 42,
                margin: const EdgeInsets.only(bottom: 1),
                decoration: BoxDecoration(
                  color: BesideColors.surfaceRaised,
                  shape: BoxShape.circle,
                  border: Border.all(color: BesideColors.border, width: 1),
                ),
                child: IconButton(
                  key: const Key('chat_attachment_button'),
                  tooltip: 'Share files or photos',
                  icon: Icon(
                    Icons.add_rounded,
                    size: 22,
                    color: BesideColors.accent,
                  ),
                  onPressed: () {
                    HapticFeedback.lightImpact();
                    _showAttachmentBottomSheet(context);
                  },
                ),
              ),
              const SizedBox(width: 8),

              // Text Field Container
              Expanded(
                child: Container(
                  constraints: const BoxConstraints(minHeight: 44),
                  decoration: BoxDecoration(
                    color: BesideColors.surfaceRaised,
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(
                      color: _focusNode.hasFocus ? BesideColors.accent : BesideColors.border,
                      width: 1,
                    ),
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                  child: Center(
                    child: TextField(
                      key: const Key('chat_text_input'),
                      controller: _textController,
                      focusNode: _focusNode,
                      minLines: 1,
                      maxLines: 4,
                      style: TextStyle(fontSize: 14, color: BesideColors.textPrimary),
                      decoration: BesideStyles.borderlessInputDecoration(
                        hintText: 'Message ${_currentPeer.deviceName}...',
                        hintStyle: TextStyle(fontSize: 14, color: BesideColors.textMuted),
                        contentPadding: const EdgeInsets.symmetric(vertical: 8),
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),

              // Send Action Button
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: hasText
                      ? BesideColors.accent
                      : BesideColors.tile,
                  shape: BoxShape.circle,
                ),
                child: IconButton(
                  key: const Key('chat_send_button'),
                  tooltip: 'Send',
                  icon: Icon(
                    Icons.arrow_upward_rounded,
                    size: 20,
                    color: hasText
                        ? BesideColors.accentForeground
                        : BesideColors.textMuted,
                  ),
                  onPressed: hasText ? _sendMessage : null,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildQuickPill(String label, IconData icon, VoidCallback onTap, {Key? key}) {
    return InkWell(
      key: key,
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      borderRadius: BorderRadius.circular(15),
      child: Container(
        height: 30,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: BesideColors.tile,
          borderRadius: BorderRadius.circular(15),
          border: Border.all(color: BesideColors.border, width: 1),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: BesideColors.accent),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: BesideColors.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class ChatSharedFilesSheet extends StatefulWidget {
  final BesideState state;
  final rust_api.DiscoveredPeerCard peer;

  const ChatSharedFilesSheet({
    super.key,
    required this.state,
    required this.peer,
  });

  @override
  State<ChatSharedFilesSheet> createState() => _ChatSharedFilesSheetState();
}

class _ChatSharedFilesSheetState extends State<ChatSharedFilesSheet> {
  String _activeFilter = 'all';

  @override
  Widget build(BuildContext context) {
    final files = widget.state.getSharedFilesForPeer(widget.peer.fingerprint, filter: _activeFilter);

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.75,
      ),
      decoration: BoxDecoration(
        color: BesideColors.card,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        border: Border.all(color: BesideColors.border, width: 1),
      ),
      child: Column(
        children: [
          Center(
            child: Container(
              margin: const EdgeInsets.symmetric(vertical: 10),
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: BesideColors.textMuted.withValues(alpha: 0.4),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Shared Files (${files.length})',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: BesideColors.textPrimary,
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close_rounded, size: 20),
                  color: BesideColors.textSecondary,
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            child: Row(
              children: [
                _buildFilterChip('All', 'all'),
                _buildFilterChip('Sent', 'sent'),
                _buildFilterChip('Received', 'received'),
                _buildFilterChip('Photos', 'photos'),
                _buildFilterChip('Documents', 'documents'),
                _buildFilterChip('Folders', 'folders'),
                _buildFilterChip('Other', 'other'),
              ],
            ),
          ),
          Divider(color: BesideColors.border, height: 1),
          Expanded(
            child: files.isEmpty
                ? Center(
                    child: Text(
                      'No files found for this filter',
                      style: TextStyle(color: BesideColors.textMuted, fontSize: 13),
                    ),
                  )
                : ListView.builder(
                    itemCount: files.length,
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    itemBuilder: (context, index) {
                      final item = files[index];
                      return _buildSharedFileTile(item);
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterChip(String label, String key) {
    final isSelected = _activeFilter == key;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: ChoiceChip(
        label: Text(label),
        selected: isSelected,
        onSelected: (val) {
          if (val) setState(() => _activeFilter = key);
        },
        selectedColor: BesideColors.accent,
        backgroundColor: BesideColors.tile,
        labelStyle: TextStyle(
          fontSize: 12,
          fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
          color: isSelected ? BesideColors.accentForeground : BesideColors.textSecondary,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    );
  }

  Widget _buildSharedFileTile(ChatMessage item) {
    final fileName = item.fileName ?? (item.isFolder ? 'Folder' : 'File');
    final iconColor = BesideColors.getFileIconColor(fileName, isDirectory: item.isFolder);

    return ListTile(
      leading: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: BesideColors.tile,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Icon(
          item.isFolder
              ? Icons.folder_rounded
              : (item.isImage ? Icons.image_rounded : Icons.insert_drive_file_rounded),
          color: iconColor,
          size: 20,
        ),
      ),
      title: Text(
        item.middleTruncatedName,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: BesideColors.textPrimary,
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Row(
        children: [
          Icon(
            item.isOutgoing ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded,
            size: 11,
            color: BesideColors.textMuted,
          ),
          const SizedBox(width: 4),
          Text(
            '${item.formattedSize} • ${item.timestamp.month}/${item.timestamp.day}',
            style: TextStyle(fontSize: 11, color: BesideColors.textSecondary),
          ),
        ],
      ),
      trailing: item.filePath != null && item.localFileExists
          ? IconButton(
              icon: Icon(Icons.open_in_new_rounded, size: 18, color: BesideColors.accent),
              tooltip: 'Open file',
              onPressed: () => PlatformService.openFile(item.filePath!),
            )
          : null,
    );
  }
}

class _ChatAttachmentSheet extends StatelessWidget {
  final rust_api.DiscoveredPeerCard peer;
  final bool isPro;
  final VoidCallback onPickPhotos;
  final VoidCallback onPickFiles;
  final VoidCallback onPickFolder;
  final VoidCallback onPickAudio;

  const _ChatAttachmentSheet({
    required this.peer,
    required this.isPro,
    required this.onPickPhotos,
    required this.onPickFiles,
    required this.onPickFolder,
    required this.onPickAudio,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: BesideColors.surfaceRaised,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(
          top: BorderSide(color: BesideColors.border, width: 1),
        ),
      ),
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Center drag handle
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: BesideColors.border,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 14),

            // Header: Title & Subtitle
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Share with ${peer.deviceName}',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: BesideColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Direct local transfer · Fast & uncompressed',
                        style: TextStyle(
                          fontSize: 12,
                          color: BesideColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: Icon(Icons.close_rounded, size: 20, color: BesideColors.textSecondary),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: 16),

            // 4 Attachment options in a 2x2 grid
            Row(
              children: [
                Expanded(
                  child: _buildActionCard(
                    key: const Key('chat_sheet_photos'),
                    title: 'Photos & Videos',
                    subtitle: 'Full quality media',
                    icon: Icons.photo_library_rounded,
                    iconBg: BesideColors.accent.withValues(alpha: 0.15),
                    iconColor: BesideColors.accent,
                    onTap: onPickPhotos,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _buildActionCard(
                    key: const Key('chat_sheet_files'),
                    title: 'Files & Documents',
                    subtitle: 'Any file format',
                    icon: Icons.insert_drive_file_rounded,
                    iconBg: BesideColors.teal.withValues(alpha: 0.15),
                    iconColor: BesideColors.teal,
                    onTap: onPickFiles,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _buildActionCard(
                    key: const Key('chat_sheet_folder'),
                    title: 'Entire Folder',
                    subtitle: isPro ? 'Recursive directory' : 'Closr Pro feature',
                    icon: Icons.folder_rounded,
                    iconBg: BesideColors.amber.withValues(alpha: 0.15),
                    iconColor: BesideColors.amber,
                    badge: !isPro ? 'PRO' : null,
                    onTap: onPickFolder,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _buildActionCard(
                    key: const Key('chat_sheet_audio'),
                    title: 'Audio & Music',
                    subtitle: 'Audio recordings & tracks',
                    icon: Icons.music_note_rounded,
                    iconBg: const Color(0xFF06B6D4).withValues(alpha: 0.15),
                    iconColor: const Color(0xFF06B6D4),
                    onTap: onPickAudio,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildActionCard({
    required Key key,
    required String title,
    required String subtitle,
    required IconData icon,
    required Color iconBg,
    required Color iconColor,
    String? badge,
    required VoidCallback onTap,
  }) {
    return InkWell(
      key: key,
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: BesideColors.tile,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: BesideColors.border, width: 1),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: iconBg,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Center(child: Icon(icon, color: iconColor, size: 20)),
                ),
                const Spacer(),
                if (badge != null)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: BesideColors.amber.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: BesideColors.amber.withValues(alpha: 0.4), width: 0.8),
                    ),
                    child: Text(
                      badge,
                      style: TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w800,
                        color: BesideColors.amber,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              title,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: BesideColors.textPrimary,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 2),
            Text(
              subtitle,
              style: TextStyle(
                fontSize: 10.5,
                color: BesideColors.textSecondary,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }
}

/// Token-driven action button for chat message files with hover and press feedback.
class _ChatActionButton extends StatefulWidget {
  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final String? tooltip;
  final bool isPrimary;

  const _ChatActionButton({
    required this.label,
    required this.icon,
    required this.onTap,
    this.tooltip,
    this.isPrimary = false,
  });

  @override
  State<_ChatActionButton> createState() => _ChatActionButtonState();
}

class _ChatActionButtonState extends State<_ChatActionButton> {
  bool _isHovered = false;
  bool _isPressed = false;

  @override
  Widget build(BuildContext context) {
    final bgColor = _isPressed
        ? (widget.isPrimary
            ? BesideColors.accent.withValues(alpha: 0.28)
            : BesideColors.hoverFill.withValues(alpha: 0.35))
        : _isHovered
            ? (widget.isPrimary
                ? BesideColors.accent.withValues(alpha: 0.18)
                : BesideColors.hoverFill)
            : (widget.isPrimary
                ? BesideColors.accent.withValues(alpha: 0.08)
                : BesideColors.tile);

    final borderColor = _isHovered
        ? (widget.isPrimary
            ? BesideColors.accent.withValues(alpha: 0.6)
            : BesideColors.border)
        : (widget.isPrimary
            ? BesideColors.accent.withValues(alpha: 0.3)
            : BesideColors.borderSubtle);

    final iconColor = widget.isPrimary ? BesideColors.accent : BesideColors.textSecondary;
    final textColor = widget.isPrimary ? BesideColors.accent : BesideColors.textPrimary;

    Widget button = MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() {
        _isHovered = false;
        _isPressed = false;
      }),
      child: GestureDetector(
        onTapDown: (_) => setState(() => _isPressed = true),
        onTapUp: (_) => setState(() => _isPressed = false),
        onTapCancel: () => setState(() => _isPressed = false),
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          curve: Curves.easeOut,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: borderColor, width: 1),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(widget.icon, size: 12, color: iconColor),
              const SizedBox(width: 4),
              Text(
                widget.label,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: textColor,
                ),
              ),
            ],
          ),
        ),
      ),
    );

    if (widget.tooltip != null) {
      return Tooltip(
        message: widget.tooltip!,
        child: button,
      );
    }
    return button;
  }
}

/// Token-driven cancel button for chat transfers with hover and press feedback.
class _ChatCancelButton extends StatefulWidget {
  final VoidCallback onTap;

  const _ChatCancelButton({required this.onTap});

  @override
  State<_ChatCancelButton> createState() => _ChatCancelButtonState();
}

class _ChatCancelButtonState extends State<_ChatCancelButton> {
  bool _isHovered = false;
  bool _isPressed = false;

  @override
  Widget build(BuildContext context) {
    final bgColor = _isPressed
        ? BesideColors.coral.withValues(alpha: 0.26)
        : _isHovered
            ? BesideColors.coral.withValues(alpha: 0.16)
            : BesideColors.coral.withValues(alpha: 0.08);

    final borderColor = _isHovered
        ? BesideColors.coral.withValues(alpha: 0.55)
        : BesideColors.coral.withValues(alpha: 0.22);

    final contentColor =
        _isHovered ? BesideColors.coral : BesideColors.coral.withValues(alpha: 0.95);

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() {
        _isHovered = false;
        _isPressed = false;
      }),
      child: GestureDetector(
        onTapDown: (_) => setState(() => _isPressed = true),
        onTapUp: (_) => setState(() => _isPressed = false),
        onTapCancel: () => setState(() => _isPressed = false),
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: borderColor, width: 1),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.close_rounded, size: 12, color: contentColor),
              const SizedBox(width: 4),
              Text(
                'Cancel',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: contentColor,
                  letterSpacing: 0.2,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Token-driven retry button for failed/unsent outgoing chat messages, with hover,
/// press and in-flight feedback. Guards against double taps while the retry starts.
class _ChatRetryButton extends StatefulWidget {
  final String label;
  final Future<void> Function() onTap;

  const _ChatRetryButton({required this.label, required this.onTap});

  @override
  State<_ChatRetryButton> createState() => _ChatRetryButtonState();
}

class _ChatRetryButtonState extends State<_ChatRetryButton> {
  bool _isHovered = false;
  bool _isPressed = false;
  bool _isBusy = false;

  Future<void> _handleTap() async {
    if (_isBusy) return;
    setState(() => _isBusy = true);
    try {
      await widget.onTap();
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bgColor = _isPressed
        ? BesideColors.coral.withValues(alpha: 0.26)
        : _isHovered
            ? BesideColors.coral.withValues(alpha: 0.16)
            : BesideColors.coral.withValues(alpha: 0.08);
    final borderColor = _isHovered
        ? BesideColors.coral.withValues(alpha: 0.55)
        : BesideColors.coral.withValues(alpha: 0.22);

    return Semantics(
      button: true,
      label: 'Retry sending',
      child: MouseRegion(
        cursor: _isBusy ? SystemMouseCursors.basic : SystemMouseCursors.click,
        onEnter: (_) => setState(() => _isHovered = true),
        onExit: (_) => setState(() {
          _isHovered = false;
          _isPressed = false;
        }),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => setState(() => _isPressed = true),
          onTapUp: (_) => setState(() => _isPressed = false),
          onTapCancel: () => setState(() => _isPressed = false),
          onTap: _handleTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            curve: Curves.easeOutCubic,
            constraints: const BoxConstraints(minHeight: 32),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: bgColor,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: borderColor, width: 1),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_isBusy)
                  SizedBox(
                    width: 12,
                    height: 12,
                    child: CircularProgressIndicator(strokeWidth: 1.5, color: BesideColors.coral),
                  )
                else
                  Icon(Icons.refresh_rounded, size: 14, color: BesideColors.coral),
                const SizedBox(width: 5),
                Text(
                  widget.label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: BesideColors.coral,
                    letterSpacing: 0.2,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
