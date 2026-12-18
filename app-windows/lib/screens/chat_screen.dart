import 'dart:async';
import 'dart:io';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/chat_message.dart';
import '../platform/platform_service.dart';
import '../src/rust/api/app_api.dart' as rust_api;
import '../state/beside_state.dart';
import '../theme/beside_theme.dart';
import '../theme/device_svgs.dart';
import 'call_screen.dart';
import 'group_chat_screen.dart';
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

class StagedAttachment {
  final String localPath;
  final String name;
  final int sizeBytes;
  final bool isDirectory;
  final String? extension;

  StagedAttachment({
    required this.localPath,
    required this.name,
    required this.sizeBytes,
    required this.isDirectory,
    this.extension,
  });

  bool get isImage {
    final ext = (extension ?? (name.contains('.') ? name.split('.').last : '')).toLowerCase();
    return ['jpg', 'jpeg', 'png', 'webp', 'gif', 'bmp', 'heic', 'svg'].contains(ext);
  }

  String get formattedSize => ChatMessage.formatBytes(sizeBytes);
}

class _ChatScreenState extends State<ChatScreen> {
  late rust_api.DiscoveredPeerCard _selectedPeerFallback;
  rust_api.DiscoveredPeerCard get _currentPeer =>
      _resolvePeerCard(_selectedPeerFallback.fingerprint);
  Timer? _livenessTimer;
  bool _showSharedFilesDesktopPanel = false;

  final TextEditingController _textController = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  final ScrollController _scrollController = ScrollController();

  final TextEditingController _sidebarSearchController = TextEditingController();
  String _sidebarSearchQuery = '';

  bool _isSearching = false;
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  int _searchMatchIndex = 0;
  List<int> _matchedIndices = [];
  final Map<int, GlobalKey> _itemKeys = {};

  int _pagedLimit = 50;
  bool _isLoadingMore = false;
  int _lastKnownTotalMessages = 0;

  bool _isDraggingOver = false;
  final List<StagedAttachment> _stagedAttachments = [];

  @override
  void initState() {
    super.initState();
    _selectedPeerFallback = widget.peer;
    _lastKnownTotalMessages = widget.state.getChatMessages(_currentPeer.fingerprint).length;
    widget.state.addListener(_onStateUpdated);
    widget.state.markChatAsRead(_currentPeer.fingerprint);

    _scrollController.addListener(_onScroll);

    // Actively verify whether the open chat peer is truly reachable right now and every 5s.
    unawaited(widget.state.probePeerLiveness(_currentPeer.fingerprint));
    _livenessTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (mounted) {
        unawaited(widget.state.probePeerLiveness(_currentPeer.fingerprint));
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
    _sidebarSearchController.dispose();
    super.dispose();
  }

  void _onStateUpdated() {
    if (mounted) {
      final total = widget.state.getChatMessages(_currentPeer.fingerprint).length;
      if (_lastKnownTotalMessages > 0 && total > _lastKnownTotalMessages) {
        // Expand limit so incoming message appears at the bottom without dropping older loaded messages
        _pagedLimit = (_pagedLimit + (total - _lastKnownTotalMessages)).clamp(50, total);
      }
      _lastKnownTotalMessages = total;
      widget.state.markChatAsRead(_currentPeer.fingerprint);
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

  void _selectPeer(rust_api.DiscoveredPeerCard peer) {
    setState(() {
      _selectedPeerFallback = peer;
      _pagedLimit = 50;
      _lastKnownTotalMessages = widget.state.getChatMessages(peer.fingerprint).length;
      _isSearching = false;
      _searchQuery = '';
      _matchedIndices.clear();
      _itemKeys.clear();
      _textController.clear();
    });
    widget.state.markChatAsRead(peer.fingerprint);
    unawaited(widget.state.probePeerLiveness(peer.fingerprint));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollToBottom(animated: false);
    });
  }

  rust_api.DiscoveredPeerCard _resolvePeerCard(String fp) {
    final norm = fp.trim().toLowerCase();
    final discovered = widget.state.discoveredPeers.firstWhere(
      (p) => p.fingerprint.trim().toLowerCase() == norm,
      orElse: () {
        final cached = widget.state.peerEndpointCacheEntry(norm);
        final lastMsg = widget.state.getLastMessageForPeer(norm);
        final name = cached?.deviceName ??
            (lastMsg != null && lastMsg.senderName.isNotEmpty ? lastMsg.senderName : 'Closr Device');
        return rust_api.DiscoveredPeerCard(
          instanceName: name,
          deviceName: name,
          fingerprint: norm,
          addresses: cached?.addresses ?? const [],
          port: cached?.port ?? 61734,
          pairingOpen: false,
          isTrusted: widget.state.trustedPeers.any((t) => t.fingerprint.trim().toLowerCase() == norm),
          deviceType: cached?.deviceType ?? 'unknown',
          endpoints: cached?.endpoints ?? const [],
        );
      },
    );
    return discovered;
  }

  void _onScroll() {
    if (!_scrollController.hasClients || _isLoadingMore) return;
    // With reverse: true, scrolling up toward older messages approaches maxScrollExtent.
    if (_scrollController.position.pixels >= _scrollController.position.maxScrollExtent - 60) {
      final total = widget.state.getChatMessages(_currentPeer.fingerprint).length;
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
        curve: Curves.easeOutCubic,
      );
    } else {
      _scrollController.jumpTo(0.0);
    }
  }

  bool get _isPeerOnline {
    final norm = _currentPeer.fingerprint.trim().toLowerCase();
    return widget.state.discoveredPeers.any((p) => p.fingerprint.trim().toLowerCase() == norm);
  }

  String get _connectionStatusLabel {
    if (_isPeerOnline) return 'Online';
    return 'Offline';
  }

  Color get _connectionStatusColor {
    if (_isPeerOnline) return BesideColors.emerald;
    return BesideColors.textMuted;
  }

  Future<void> _sendMessage() async {
    final text = _textController.text.trim();
    if (text.isEmpty) return;

    if (!widget.state.isPro && text.runes.length > BesideState.freeMaxTextChars) {
      await showProUpgradeSheet(
        context,
        widget.state,
        reason: 'Text notes longer than ${BesideState.freeMaxTextChars} characters require Closr Pro.',
      );
      return;
    }

    _textController.clear();
    setState(() {});

    try {
      await widget.state.sendChatTextMessage(
        peer: _currentPeer,
        text: text,
      );
      _scrollToBottom();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to send message: $e'),
            backgroundColor: BesideColors.coral,
          ),
        );
      }
    }
  }

  void _showFeedbackToast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.check_circle_outline_rounded, size: 15, color: BesideColors.emerald),
            const SizedBox(width: 8),
            Text(message, style: TextStyle(color: BesideColors.textPrimary, fontSize: 12.5)),
          ],
        ),
        backgroundColor: BesideColors.surfaceRaised,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
        width: 260,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: BesideColors.border, width: 1),
        ),
      ),
    );
  }

  void _stageItems(List<rust_api.AppBatchSendItem> items, {bool isFolder = false}) {
    if (items.isEmpty) return;
    if (!widget.state.isPro && (_stagedAttachments.length + items.length) > BesideState.freeMaxFilesPerTransfer) {
      showProUpgradeSheet(
        context,
        widget.state,
        reason: 'Sending more than ${BesideState.freeMaxFilesPerTransfer} files requires Closr Pro.',
      );
      return;
    }
    setState(() {
      for (final item in items) {
        if (!_stagedAttachments.any((s) => s.localPath == item.localPath)) {
          int size = 0;
          try {
            final f = File(item.localPath);
            if (f.existsSync()) size = f.lengthSync();
          } catch (_) {}
          _stagedAttachments.add(StagedAttachment(
            localPath: item.localPath,
            name: item.relpath,
            sizeBytes: size,
            isDirectory: isFolder,
            extension: item.relpath.contains('.') ? item.relpath.split('.').last : null,
          ));
        }
      }
    });
  }

  void _stageFilesFromPaths(List<String> paths) {
    if (paths.isEmpty) return;
    final resolution = PlatformService.resolvePathsForQuickSend(paths);
    if (resolution.items.isEmpty) return;

    if (!widget.state.isPro && (_stagedAttachments.length + resolution.items.length) > BesideState.freeMaxFilesPerTransfer) {
      showProUpgradeSheet(
        context,
        widget.state,
        reason: 'Sending more than ${BesideState.freeMaxFilesPerTransfer} files requires Closr Pro.',
      );
      return;
    }

    setState(() {
      for (final item in resolution.items) {
        if (!_stagedAttachments.any((s) => s.localPath == item.localPath)) {
          _stagedAttachments.add(StagedAttachment(
            localPath: item.localPath,
            name: item.relpath,
            sizeBytes: item.sizeBytes,
            isDirectory: item.fromDirectory,
            extension: item.relpath.contains('.') ? item.relpath.split('.').last : null,
          ));
        }
      }
    });
  }

  Future<void> _pickPhotosToStage() async {
    try {
      final items = await PlatformService.pickPhotos();
      _stageItems(items);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error picking photos: $e'), backgroundColor: BesideColors.coral),
        );
      }
    }
  }

  Future<void> _pickVideosToStage() async {
    try {
      final items = await PlatformService.pickVideos();
      _stageItems(items);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error picking videos: $e'), backgroundColor: BesideColors.coral),
        );
      }
    }
  }

  Future<void> _pickAudioToStage() async {
    try {
      final items = await PlatformService.pickAudio();
      _stageItems(items);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error picking audio: $e'), backgroundColor: BesideColors.coral),
        );
      }
    }
  }

  Future<void> _pickDocumentsToStage() async {
    try {
      final items = await PlatformService.pickDocuments();
      _stageItems(items);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error picking documents: $e'), backgroundColor: BesideColors.coral),
        );
      }
    }
  }

  Future<void> _pickArchivesToStage() async {
    try {
      final items = await PlatformService.pickArchives();
      _stageItems(items);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error picking archives: $e'), backgroundColor: BesideColors.coral),
        );
      }
    }
  }

  Future<void> _pickFilesToStage() async {
    try {
      final items = await PlatformService.pickFiles();
      _stageItems(items);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error picking files: $e'), backgroundColor: BesideColors.coral),
        );
      }
    }
  }

  Future<void> _pickFolderToStage() async {
    try {
      final items = await PlatformService.pickFolder();
      _stageItems(items, isFolder: true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error picking folder: $e'), backgroundColor: BesideColors.coral),
        );
      }
    }
  }

  Future<void> _handleSend() async {
    final text = _textController.text.trim();
    final staged = List<StagedAttachment>.from(_stagedAttachments);

    if (text.isEmpty && staged.isEmpty) return;

    if (staged.isNotEmpty) {
      if (!widget.state.isPro && staged.length > BesideState.freeMaxFilesPerTransfer) {
        await showProUpgradeSheet(
          context,
          widget.state,
          reason: 'Sending more than ${BesideState.freeMaxFilesPerTransfer} files at once requires Closr Pro.',
        );
        return;
      }

      setState(() {
        _stagedAttachments.clear();
      });

      try {
        final items = staged.map((s) => rust_api.AppBatchSendItem(
          localPath: s.localPath,
          relpath: s.name,
        )).toList();

        final hasFolder = staged.any((s) => s.isDirectory);

        await widget.state.sendChatFiles(
          peer: _currentPeer,
          items: items,
          isFolder: hasFolder,
        );
        _scrollToBottom();
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Failed to send attachments: $e'),
              backgroundColor: BesideColors.coral,
            ),
          );
        }
      }
    }

    if (text.isNotEmpty) {
      await _sendMessage();
    }
  }

  Future<void> _pickAndSendPhotos() async {
    await _pickPhotosToStage();
    if (_stagedAttachments.isNotEmpty) {
      await _handleSend();
    }
  }

  Future<void> _pickAndSendFiles() async {
    await _pickFilesToStage();
    if (_stagedAttachments.isNotEmpty) {
      await _handleSend();
    }
  }

  Future<void> _pickAndSendFolder() async {
    await _pickFolderToStage();
    if (_stagedAttachments.isNotEmpty) {
      await _handleSend();
    }
  }

  void _showSharedFilesSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => ChatSharedFilesSheet(
        state: widget.state,
        peer: _currentPeer,
      ),
    );
  }

  void _closeSearch() {
    final all = widget.state.getChatMessages(_currentPeer.fingerprint);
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

  void _onSearchChanged(String query) {
    setState(() {
      _searchQuery = query.trim().toLowerCase();
      _matchedIndices.clear();
      _searchMatchIndex = 0;
      _itemKeys.clear();

      if (_searchQuery.isNotEmpty) {
        final messages = widget.state.getChatMessages(_currentPeer.fingerprint);
        for (int i = 0; i < messages.length; i++) {
          final m = messages[i];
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

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isWideLayout = constraints.maxWidth >= 860;
        final state = widget.state;
        final peer = _currentPeer;
        final allMessages = state.getChatMessages(peer.fingerprint);
        final pagedMessages = (_isSearching && _searchQuery.isNotEmpty) || allMessages.length <= _pagedLimit
            ? allMessages
            : allMessages.sublist(allMessages.length - _pagedLimit);
        final sharedFiles = state.getSharedFilesForPeer(peer.fingerprint);

        if (isWideLayout) {
          return Scaffold(
            backgroundColor: BesideColors.canvas,
            body: SafeArea(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Left Pane: Desktop Conversations & Nearby Devices Sidebar
                  _buildConversationsSidebar(),
                  VerticalDivider(width: 1, thickness: 1, color: BesideColors.border),
                  // Center Pane: Active Conversation
                  Expanded(
                    child: DropTarget(
                      onDragEntered: (_) => setState(() => _isDraggingOver = true),
                      onDragExited: (_) => setState(() => _isDraggingOver = false),
                      onDragDone: (details) async {
                        setState(() => _isDraggingOver = false);
                        if (details.files.isEmpty) return;
                        final paths = details.files.map((f) => f.path).toList();
                        _stageFilesFromPaths(paths);
                      },
                      child: Stack(
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _buildChatHeader(peer, sharedFiles.length, isWide: true),
                              if (widget.state.isPeerBlocked(peer.fingerprint))
                                _buildBlockedPeerBanner(peer),
                              if (_isSearching) _buildSearchBar(),
                              Expanded(
                                child: Center(
                                  child: ConstrainedBox(
                                    constraints: const BoxConstraints(maxWidth: 900),
                                    child: _buildChatBody(pagedMessages),
                                  ),
                                ),
                              ),
                              _buildComposer(),
                            ],
                          ),
                          if (_isDraggingOver) _buildDragOverOverlay(),
                        ],
                      ),
                    ),
                  ),
                  // Optional Right Slide-out Drawer: Shared Files
                  if (_showSharedFilesDesktopPanel) ...[
                    VerticalDivider(width: 1, thickness: 1, color: BesideColors.border),
                    SizedBox(
                      width: 330,
                      child: ChatSharedFilesSheet(
                        state: widget.state,
                        peer: _currentPeer,
                        isInline: true,
                        onClose: () => setState(() => _showSharedFilesDesktopPanel = false),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
        }

        // Compact Single-Pane Layout (< 860px)
        return Scaffold(
          backgroundColor: BesideColors.canvas,
          appBar: _buildAppBar(peer, sharedFiles.length),
          body: SafeArea(
            child: DropTarget(
              onDragEntered: (_) => setState(() => _isDraggingOver = true),
              onDragExited: (_) => setState(() => _isDraggingOver = false),
              onDragDone: (details) async {
                setState(() => _isDraggingOver = false);
                if (details.files.isEmpty) return;
                final paths = details.files.map((f) => f.path).toList();
                _stageFilesFromPaths(paths);
              },
              child: Stack(
                children: [
                  Column(
                    children: [
                      if (widget.state.isPeerBlocked(peer.fingerprint))
                        _buildBlockedPeerBanner(peer),
                      if (_isSearching) _buildSearchBar(),
                      Expanded(
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 880),
                            child: _buildChatBody(pagedMessages),
                          ),
                        ),
                      ),
                      _buildComposer(),
                    ],
                  ),
                  if (_isDraggingOver) _buildDragOverOverlay(),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildDragOverOverlay() {
    return Positioned.fill(
      child: Container(
        color: BesideColors.background.withValues(alpha: 0.90),
        padding: const EdgeInsets.all(28),
        child: Center(
          child: Container(
            constraints: const BoxConstraints(maxWidth: 480),
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 36),
            decoration: BoxDecoration(
              color: BesideColors.card,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: BesideColors.accent, width: 2),
              boxShadow: [
                BoxShadow(
                  color: BesideColors.accent.withValues(alpha: 0.15),
                  blurRadius: 28,
                  spreadRadius: 2,
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 60,
                  height: 60,
                  decoration: BoxDecoration(
                    color: BesideColors.accent.withValues(alpha: 0.12),
                    shape: BoxShape.circle,
                  ),
                  child: Center(
                    child: Icon(
                      Icons.file_download_outlined,
                      size: 32,
                      color: BesideColors.accent,
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  'Drop files or folders to attach',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: BesideColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Supports photos, videos, audio, documents, archives, or folders',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: BesideColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ==========================================
  // DESKTOP TWO-PANE SIDEBAR
  // ==========================================
  Widget _buildConversationsSidebar() {
    final state = widget.state;
    final convFps = state.conversationFingerprints.where((fp) => !fp.startsWith('grp-')).toList();

    final query = _sidebarSearchQuery.trim().toLowerCase();

    final filteredGroups = state.deviceGroups.where((g) {
      if (query.isEmpty) return true;
      final lastMsg = state.getLastMessageForGroup(g.id)?.text?.toLowerCase() ?? '';
      return g.name.toLowerCase().contains(query) || lastMsg.contains(query);
    }).toList();

    final filteredConvFps = convFps.where((fp) {
      if (query.isEmpty) return true;
      final p = _resolvePeerCard(fp);
      final name = p.deviceName.toLowerCase();
      final lastMsg = state.getLastMessageForPeer(fp)?.text?.toLowerCase() ?? '';
      return name.contains(query) || lastMsg.contains(query);
    }).toList();

    final nearbyPeers = state.discoveredPeers.where((p) {
      final norm = p.fingerprint.trim().toLowerCase();
      if (convFps.contains(norm)) return false;
      if (query.isEmpty) return true;
      return p.deviceName.toLowerCase().contains(query);
    }).toList();

    return Container(
      width: 310,
      color: BesideColors.sidebar,
      child: Column(
        children: [
          // Header
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
            child: Row(
              children: [
                IconButton(
                  icon: Icon(Icons.arrow_back_rounded, color: BesideColors.textPrimary, size: 20),
                  tooltip: 'Back to Dashboard',
                  onPressed: () => Navigator.of(context).pop(),
                ),
                const SizedBox(width: 4),
                Text(
                  'Conversations',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    color: BesideColors.textPrimary,
                  ),
                ),
                const Spacer(),
                if (state.totalUnreadChatCount > 0)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: BesideColors.teal,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      '${state.totalUnreadChatCount}',
                      style: const TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          // Sidebar Search
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
            child: Container(
              decoration: BoxDecoration(
                color: BesideColors.surfaceRaised,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: BesideColors.border, width: 1),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(
                children: [
                  Icon(Icons.search_rounded, size: 16, color: BesideColors.textMuted),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _sidebarSearchController,
                      style: TextStyle(fontSize: 13, color: BesideColors.textPrimary),
                      decoration: BesideStyles.borderlessInputDecoration(
                        hintText: 'Search chats & devices...',
                        hintStyle: TextStyle(fontSize: 12.5, color: BesideColors.textMuted),
                        contentPadding: const EdgeInsets.symmetric(vertical: 8),
                      ),
                      onChanged: (val) => setState(() => _sidebarSearchQuery = val),
                    ),
                  ),
                  if (_sidebarSearchQuery.isNotEmpty)
                    IconButton(
                      icon: const Icon(Icons.close_rounded, size: 14),
                      color: BesideColors.textMuted,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(minWidth: 20, minHeight: 20),
                      onPressed: () {
                        _sidebarSearchController.clear();
                        setState(() => _sidebarSearchQuery = '');
                      },
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),
          Divider(color: BesideColors.border, height: 1),
          // Scrollable area for conversations & nearby peers
          Expanded(
            child: (filteredGroups.isEmpty && filteredConvFps.isEmpty && nearbyPeers.isEmpty)
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.devices_other_rounded, size: 36, color: BesideColors.textMuted),
                          const SizedBox(height: 8),
                          Text(
                            'No devices found',
                            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: BesideColors.textSecondary),
                          ),
                        ],
                      ),
                    ),
                  )
                : ListView(
                    padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 8),
                    children: [
                      if (filteredGroups.isNotEmpty) ...[
                        Padding(
                          padding: const EdgeInsets.fromLTRB(10, 6, 10, 4),
                          child: Text(
                            'DEVICE GROUPS (${filteredGroups.length})',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.7,
                              color: BesideColors.textMuted,
                            ),
                          ),
                        ),
                        for (final g in filteredGroups)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            child: Material(
                              color: Colors.transparent,
                              borderRadius: BorderRadius.circular(12),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(12),
                                hoverColor: BesideColors.hoverFill,
                                onTap: () {
                                  Navigator.of(context).pushReplacement(
                                    MaterialPageRoute(
                                      builder: (_) => GroupChatScreen(
                                        state: state,
                                        group: g,
                                      ),
                                    ),
                                  );
                                },
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                  child: Row(
                                    children: [
                                      Container(
                                        width: 38,
                                        height: 38,
                                        decoration: BoxDecoration(
                                          color: BesideColors.surfaceRaised,
                                          borderRadius: BorderRadius.circular(11),
                                          border: Border.all(color: BesideColors.borderSubtle),
                                        ),
                                        child: Icon(
                                          Icons.groups_rounded,
                                          size: 19,
                                          color: BesideColors.teal,
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                              children: [
                                                Expanded(
                                                  child: Text(
                                                    g.name,
                                                    style: TextStyle(
                                                      fontSize: 13,
                                                      fontWeight: FontWeight.w700,
                                                      color: BesideColors.textPrimary,
                                                    ),
                                                    maxLines: 1,
                                                    overflow: TextOverflow.ellipsis,
                                                  ),
                                                ),
                                                if (state.getLastMessageForGroup(g.id) != null)
                                                  Text(
                                                    _formatTime(state.getLastMessageForGroup(g.id)!.timestamp),
                                                    style: TextStyle(
                                                      fontSize: 10,
                                                      color: state.unreadCountForPeer(g.id) > 0
                                                          ? BesideColors.accent
                                                          : BesideColors.textMuted,
                                                      fontWeight: state.unreadCountForPeer(g.id) > 0
                                                          ? FontWeight.w700
                                                          : FontWeight.w400,
                                                    ),
                                                  ),
                                              ],
                                            ),
                                            const SizedBox(height: 2),
                                            Row(
                                              children: [
                                                Expanded(
                                                  child: Text(
                                                    state.getLastMessageForGroup(g.id) != null
                                                        ? (state.getLastMessageForGroup(g.id)!.isTextMessage
                                                            ? (state.getLastMessageForGroup(g.id)!.text ?? '')
                                                            : '📎 ${state.getLastMessageForGroup(g.id)!.fileName ?? "Shared file"}')
                                                        : '${g.peerFingerprints.length} devices · ${state.getGroupOnlineCount(g)} online',
                                                    style: TextStyle(
                                                      fontSize: 11,
                                                      color: state.getGroupOnlineCount(g) > 0
                                                          ? BesideColors.teal
                                                          : BesideColors.textMuted,
                                                    ),
                                                    maxLines: 1,
                                                    overflow: TextOverflow.ellipsis,
                                                  ),
                                                ),
                                                if (state.unreadCountForPeer(g.id) > 0) ...[
                                                  const SizedBox(width: 6),
                                                  Container(
                                                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                                    decoration: BoxDecoration(
                                                      color: BesideColors.teal,
                                                      borderRadius: BorderRadius.circular(6),
                                                    ),
                                                    child: Text(
                                                      '${state.unreadCountForPeer(g.id)}',
                                                      style: const TextStyle(
                                                        fontSize: 9.5,
                                                        fontWeight: FontWeight.bold,
                                                        color: Colors.white,
                                                      ),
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
                              ),
                            ),
                          ),
                      ],
                      if (filteredConvFps.isNotEmpty) ...[
                        Padding(
                          padding: const EdgeInsets.fromLTRB(10, 6, 6, 2),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                'ACTIVE CONVERSATIONS',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 0.7,
                                  color: BesideColors.textMuted,
                                ),
                              ),
                              IconButton(
                                key: const Key('sidebar_clear_all_chats_button'),
                                tooltip: 'Clear all chats',
                                icon: Icon(
                                  Icons.delete_sweep_rounded,
                                  size: 15,
                                  color: BesideColors.textMuted,
                                ),
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
                                onPressed: _confirmAndClearAllChats,
                              ),
                            ],
                          ),
                        ),
                        for (final fp in filteredConvFps)
                          _buildConversationSidebarTile(fp),
                      ],
                      if (nearbyPeers.isNotEmpty) ...[
                        Padding(
                          padding: const EdgeInsets.fromLTRB(10, 14, 10, 4),
                          child: Row(
                            children: [
                              Container(
                                width: 6,
                                height: 6,
                                decoration: BoxDecoration(
                                  color: BesideColors.emerald,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                'NEARBY ON WI-FI (${nearbyPeers.length})',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 0.7,
                                  color: BesideColors.textMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        for (final p in nearbyPeers)
                          _buildNearbyPeerSidebarTile(p),
                      ],
                    ],
                  ),
          ),
          // Sidebar Local Device Identity Footer
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            decoration: BoxDecoration(
              color: BesideColors.sidebar,
              border: Border(top: BorderSide(color: BesideColors.border, width: 1)),
            ),
            child: Row(
              children: [
                BesideDeviceAvatar(
                  category: state.deviceType,
                  fallbackName: state.deviceInfo?.deviceName ?? 'This PC',
                  size: 32,
                  isOnline: true,
                  isTrusted: true,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        state.deviceInfo?.deviceName ?? 'This Device',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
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
                              color: BesideColors.emerald,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 5),
                          Text(
                            'Ready on Wi-Fi',
                            style: TextStyle(
                              fontSize: 10.5,
                              color: BesideColors.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildConversationSidebarTile(String fp) {
    final state = widget.state;
    final p = _resolvePeerCard(fp);
    final isSelected = p.fingerprint.trim().toLowerCase() ==
        _currentPeer.fingerprint.trim().toLowerCase();
    final lastMsg = state.getLastMessageForPeer(fp);
    final unreadCount = state.unreadCountForPeer(fp);
    final isOnline = state.discoveredPeers.any(
      (item) => item.fingerprint.trim().toLowerCase() == fp,
    );

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Material(
        color: isSelected ? BesideColors.hoverFill : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          hoverColor: BesideColors.hoverFill,
          onTap: () => _selectPeer(p),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: isSelected
                  ? Border.all(color: BesideColors.accent.withValues(alpha: 0.45), width: 1)
                  : null,
            ),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              children: [
                BesideDeviceAvatar(
                  category: p.deviceType,
                  fallbackName: p.deviceName,
                  size: 38,
                  isOnline: isOnline,
                  isTrusted: p.isTrusted,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Text(
                              p.deviceName,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: isSelected || unreadCount > 0
                                    ? FontWeight.w700
                                    : FontWeight.w600,
                                color: BesideColors.textPrimary,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (lastMsg != null)
                            Text(
                              _formatTime(lastMsg.timestamp),
                              style: TextStyle(
                                fontSize: 10,
                                color: unreadCount > 0 ? BesideColors.accent : BesideColors.textMuted,
                                fontWeight: unreadCount > 0 ? FontWeight.w700 : FontWeight.w400,
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              lastMsg != null
                                  ? lastMsg.previewText
                                  : (isOnline ? 'Online • Ready to chat' : 'Offline'),
                              style: TextStyle(
                                fontSize: 11.5,
                                color: unreadCount > 0
                                    ? BesideColors.textPrimary
                                    : BesideColors.textSecondary,
                                fontWeight: unreadCount > 0 ? FontWeight.w600 : FontWeight.w400,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (unreadCount > 0) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                              decoration: BoxDecoration(
                                color: BesideColors.teal,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                '$unreadCount',
                                style: const TextStyle(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 4),
                IconButton(
                  key: Key('sidebar_delete_chat_${fp.trim().toLowerCase()}'),
                  tooltip: 'Delete chat',
                  icon: Icon(
                    Icons.delete_outline_rounded,
                    size: 15,
                    color: BesideColors.textMuted,
                  ),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
                  onPressed: () => _confirmAndClearChat(p),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildNearbyPeerSidebarTile(rust_api.DiscoveredPeerCard p) {
    final isSelected = p.fingerprint.trim().toLowerCase() ==
        _currentPeer.fingerprint.trim().toLowerCase();

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Material(
        color: isSelected ? BesideColors.hoverFill : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          hoverColor: BesideColors.hoverFill,
          onTap: () => _selectPeer(p),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: isSelected
                  ? Border.all(color: BesideColors.accent.withValues(alpha: 0.45), width: 1)
                  : null,
            ),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              children: [
                BesideDeviceAvatar(
                  category: p.deviceType,
                  fallbackName: p.deviceName,
                  size: 38,
                  isOnline: true,
                  isTrusted: p.isTrusted,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        p.deviceName,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
                          color: BesideColors.textPrimary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Ready on Wi-Fi • Tap to chat',
                        style: TextStyle(
                          fontSize: 11,
                          color: BesideColors.emerald,
                          fontWeight: FontWeight.w500,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ==========================================
  // CHAT HEADER (DESKTOP & COMPACT)
  // ==========================================
  Widget _buildChatHeader(rust_api.DiscoveredPeerCard peer, int sharedFilesCount, {required bool isWide}) {
    return Container(
      height: 60,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(
        color: BesideColors.canvas,
        border: Border(bottom: BorderSide(color: BesideColors.border, width: 1)),
      ),
      child: Row(
        children: [
          BesideDeviceAvatar(
            category: peer.deviceType,
            fallbackName: peer.deviceName,
            size: 38,
            isOnline: _isPeerOnline,
            isTrusted: peer.isTrusted,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        peer.deviceName,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: BesideColors.textPrimary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (peer.isTrusted) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                        decoration: BoxDecoration(
                          color: BesideColors.verifiedBg,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.verified_rounded, size: 10, color: BesideColors.verified),
                            const SizedBox(width: 3),
                            Text(
                              'Paired',
                              style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: BesideColors.verified),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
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
                        boxShadow: _isPeerOnline
                            ? [
                                BoxShadow(
                                  color: _connectionStatusColor.withValues(alpha: 0.5),
                                  blurRadius: 4,
                                  spreadRadius: 1,
                                )
                              ]
                            : null,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      _connectionStatusLabel,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: BesideColors.textSecondary,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          // Actions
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
          const SizedBox(width: 4),
          TextButton.icon(
            key: const Key('chat_shared_files_button'),
            onPressed: () {
              if (isWide) {
                setState(() => _showSharedFilesDesktopPanel = !_showSharedFilesDesktopPanel);
              } else {
                _showSharedFilesSheet();
              }
            },
            style: TextButton.styleFrom(
              foregroundColor: BesideColors.textPrimary,
              backgroundColor: _showSharedFilesDesktopPanel && isWide ? BesideColors.hoverFill : null,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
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
          const SizedBox(width: 4),
          _buildMoreOptionsMenu(peer),
        ],
      ),
    );
  }

  PreferredSizeWidget _buildAppBar(rust_api.DiscoveredPeerCard peer, int sharedFilesCount) {
    return AppBar(
      backgroundColor: BesideColors.canvas,
      elevation: 0,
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
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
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
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: BesideColors.textPrimary,
              ),
            ),
          ),
          const SizedBox(width: 8),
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
      child: Container(
        height: 38,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: BesideColors.surfaceInput,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: BesideColors.border, width: 1),
        ),
        child: Row(
          children: [
            Icon(Icons.search_rounded, size: 16, color: BesideColors.textSecondary),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: _searchController,
                autofocus: true,
                style: TextStyle(fontSize: 13, color: BesideColors.textPrimary),
                decoration: BesideStyles.borderlessInputDecoration(
                  hintText: 'Search messages and files...',
                  hintStyle: TextStyle(fontSize: 13, color: BesideColors.textMuted),
                  contentPadding: const EdgeInsets.symmetric(vertical: 8),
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
                icon: const Icon(Icons.keyboard_arrow_up_rounded, size: 18),
                color: BesideColors.textSecondary,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                onPressed: _prevSearchMatch,
              ),
              IconButton(
                icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 18),
                color: BesideColors.textSecondary,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                onPressed: _nextSearchMatch,
              ),
            ],
            IconButton(
              icon: const Icon(Icons.close_rounded, size: 16),
              color: BesideColors.textMuted,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
              onPressed: _closeSearch,
            ),
          ],
        ),
      ),
    );
  }

  // ==========================================
  // CHAT BODY & RICH EMPTY STATE
  // ==========================================
  Widget _buildChatBody(List<ChatMessage> messages) {
    if (messages.isEmpty) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Container(
              padding: const EdgeInsets.all(28),
              decoration: BoxDecoration(
                color: BesideColors.card,
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: BesideColors.border, width: 1.5),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.16),
                    blurRadius: 24,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Prominent device avatar
                  BesideDeviceAvatar(
                    category: _currentPeer.deviceType,
                    fallbackName: _currentPeer.deviceName,
                    size: 68,
                    isOnline: _isPeerOnline,
                    isTrusted: _currentPeer.isTrusted,
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'No messages yet',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: BesideColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Send a message, photo, or file to start sharing with ${_currentPeer.deviceName}.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.45,
                      color: BesideColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 16),
                  // Privacy reassurance badge
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: BesideColors.surfaceRaised,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: BesideColors.borderSubtle, width: 1),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.lock_outline_rounded, size: 14, color: BesideColors.accent),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            'Direct TLS 1.3 P2P • No Cloud • Zero Server Storage',
                            style: TextStyle(
                              fontSize: 11,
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
                  const SizedBox(height: 22),
                  // Quick starter suggestions
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'QUICK ACTIONS',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.8,
                        color: BesideColors.textMuted,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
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
                  const SizedBox(height: 18),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.keyboard_return_rounded, size: 13, color: BesideColors.textMuted),
                      const SizedBox(width: 5),
                      Flexible(
                        child: Text(
                          'Press Enter to send • Shift+Enter for new line',
                          style: TextStyle(fontSize: 11, color: BesideColors.textMuted),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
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
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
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

    return Center(
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 12),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        decoration: BoxDecoration(
          color: BesideColors.surfaceRaised,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: BesideColors.borderSubtle, width: 1),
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
    );
  }

  // ==========================================
  // MESSAGE ROW & BUBBLES
  // ==========================================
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
        mainAxisAlignment: isOutgoing ? MainAxisAlignment.end : MainAxisAlignment.start,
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
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 580),
              child: Column(
                crossAxisAlignment: isOutgoing ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (message.isTextMessage)
                    _buildTextMessage(message, isOutgoing)
                  else
                    _buildFileCard(message, isOutgoing),
                  if (isOutgoing &&
                      (message.status == ChatMessageStatus.failed ||
                          (message.status == ChatMessageStatus.pending && message.isFileTransfer)))
                    Padding(
                      padding: const EdgeInsets.only(top: 6, right: 2),
                      child: _ChatRetryButton(
                        label: message.status == ChatMessageStatus.pending
                            ? 'Not sent • Retry'
                            : 'Failed • Tap to retry',
                        onTap: () => widget.state.retryChatMessage(message, _currentPeer),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatusIcon(ChatMessageStatus status) {
    switch (status) {
      case ChatMessageStatus.pending:
      case ChatMessageStatus.sending:
        return Icon(Icons.schedule_rounded, size: 12, color: BesideColors.textMuted);
      case ChatMessageStatus.waitingApproval:
      case ChatMessageStatus.transferring:
        return SizedBox(
          width: 10,
          height: 10,
          child: CircularProgressIndicator(strokeWidth: 1.5, color: BesideColors.accent),
        );
      case ChatMessageStatus.delivered:
      case ChatMessageStatus.saved:
        return Icon(Icons.done_all_rounded, size: 12, color: BesideColors.emerald);
      case ChatMessageStatus.failed:
        return Icon(Icons.error_outline_rounded, size: 12, color: BesideColors.coral);
      case ChatMessageStatus.cancelled:
        return Icon(Icons.block_rounded, size: 12, color: BesideColors.textMuted);
      case ChatMessageStatus.declined:
        return Icon(Icons.cancel_outlined, size: 12, color: BesideColors.coral);
    }
  }

  void _copyMessageText(String text) {
    Clipboard.setData(ClipboardData(text: text));
    _showFeedbackToast('Message copied to clipboard');
  }

  bool _isVideoFile(String name) {
    final l = name.toLowerCase();
    return l.endsWith('.mp4') ||
        l.endsWith('.mkv') ||
        l.endsWith('.mov') ||
        l.endsWith('.avi') ||
        l.endsWith('.webm') ||
        l.endsWith('.wmv') ||
        l.endsWith('.flv') ||
        l.endsWith('.m4v');
  }

  bool _isAudioFile(String name) {
    final l = name.toLowerCase();
    return l.endsWith('.mp3') ||
        l.endsWith('.wav') ||
        l.endsWith('.flac') ||
        l.endsWith('.aac') ||
        l.endsWith('.ogg') ||
        l.endsWith('.m4a') ||
        l.endsWith('.wma') ||
        l.endsWith('.opus');
  }

  bool _isPdfFile(String name) {
    return name.toLowerCase().endsWith('.pdf');
  }

  bool _isArchiveFile(String name) {
    final l = name.toLowerCase();
    return l.endsWith('.zip') ||
        l.endsWith('.rar') ||
        l.endsWith('.7z') ||
        l.endsWith('.tar') ||
        l.endsWith('.gz') ||
        l.endsWith('.bz2') ||
        l.endsWith('.xz');
  }

  bool _isDocumentFile(String name) {
    final l = name.toLowerCase();
    return l.endsWith('.doc') ||
        l.endsWith('.docx') ||
        l.endsWith('.txt') ||
        l.endsWith('.rtf') ||
        l.endsWith('.xlsx') ||
        l.endsWith('.xls') ||
        l.endsWith('.pptx') ||
        l.endsWith('.ppt') ||
        l.endsWith('.csv') ||
        l.endsWith('.md');
  }

  IconData _getIconForFile(String name) {
    final l = name.toLowerCase();
    if (_isVideoFile(l)) return Icons.movie_outlined;
    if (_isAudioFile(l)) return Icons.headphones_outlined;
    if (_isPdfFile(l)) return Icons.picture_as_pdf_outlined;
    if (_isArchiveFile(l)) return Icons.inventory_2_outlined;
    if (_isDocumentFile(l)) return Icons.description_outlined;
    if (l.endsWith('.jpg') ||
        l.endsWith('.jpeg') ||
        l.endsWith('.png') ||
        l.endsWith('.webp') ||
        l.endsWith('.gif') ||
        l.endsWith('.bmp') ||
        l.endsWith('.heic')) {
      return Icons.photo_outlined;
    }
    return Icons.insert_drive_file_outlined;
  }

  Color _getColorForFile(String name) {
    final l = name.toLowerCase();
    if (_isVideoFile(l)) return const Color(0xFF818CF8);
    if (_isAudioFile(l)) return const Color(0xFFF97316);
    if (_isPdfFile(l)) return BesideColors.coral;
    if (_isArchiveFile(l)) return const Color(0xFFEAB308);
    if (_isDocumentFile(l)) return const Color(0xFF38BDF8);
    if (l.endsWith('.jpg') ||
        l.endsWith('.jpeg') ||
        l.endsWith('.png') ||
        l.endsWith('.webp') ||
        l.endsWith('.gif') ||
        l.endsWith('.bmp') ||
        l.endsWith('.heic')) {
      return BesideColors.emerald;
    }
    return BesideColors.accent;
  }

  Widget _buildFileTypeBadge(ChatMessage message) {
    final fileName = message.fileName ?? '';

    Color badgeColor;
    IconData iconData;

    if (message.isActuallyFolder || (message.isFolder && !message.isImage)) {
      badgeColor = BesideColors.amber;
      iconData = Icons.folder_rounded;
    } else if (message.isImage) {
      badgeColor = BesideColors.emerald;
      iconData = Icons.photo_rounded;
    } else if (_isVideoFile(fileName)) {
      badgeColor = const Color(0xFF818CF8);
      iconData = Icons.movie_rounded;
    } else if (_isAudioFile(fileName)) {
      badgeColor = const Color(0xFFF97316);
      iconData = Icons.audiotrack_rounded;
    } else if (_isPdfFile(fileName)) {
      badgeColor = BesideColors.coral;
      iconData = Icons.picture_as_pdf_rounded;
    } else if (_isArchiveFile(fileName)) {
      badgeColor = const Color(0xFFEAB308);
      iconData = Icons.inventory_2_rounded;
    } else if (_isDocumentFile(fileName)) {
      badgeColor = const Color(0xFF38BDF8);
      iconData = Icons.description_rounded;
    } else {
      badgeColor = BesideColors.accent;
      iconData = Icons.insert_drive_file_rounded;
    }

    return Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        color: badgeColor.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: badgeColor.withValues(alpha: 0.3), width: 1),
      ),
      child: Center(
        child: Icon(iconData, color: badgeColor, size: 22),
      ),
    );
  }

  Widget _buildTextMessage(ChatMessage message, bool isOutgoing) {
    final text = message.text ?? '';
    final timeStr = _formatTime(message.timestamp);

    return _HoverableMessageWrapper(
      onCopy: () => _copyMessageText(text),
      isOutgoing: isOutgoing,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 520),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: isOutgoing ? BesideColors.accent.withValues(alpha: 0.16) : BesideColors.card,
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
        ),
        child: Column(
          crossAxisAlignment: isOutgoing ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            SelectableText(
              text,
              style: TextStyle(
                fontSize: 13.5,
                color: BesideColors.textPrimary,
                height: 1.35,
              ),
            ),
            const SizedBox(height: 3),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  timeStr,
                  style: TextStyle(fontSize: 10, color: BesideColors.textMuted),
                ),
                if (isOutgoing) ...[
                  const SizedBox(width: 4),
                  _buildStatusIcon(message.status),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFileCard(ChatMessage message, bool isOutgoing) {
    final isFolder = (message.isFolder || message.isActuallyFolder) && !message.isImage;
    final showThumbnail = message.hasLocalThumbnail;

    return Container(
      width: 320,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: BesideColors.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: message.status == ChatMessageStatus.transferring
              ? BesideColors.accent.withValues(alpha: 0.6)
              : BesideColors.border,
          width: 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.08),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Image Preview Thumbnail
          if (showThumbnail)
            GestureDetector(
              onTap: () {
                if (message.filePath != null) {
                  PlatformService.openFile(message.filePath!);
                }
              },
              child: Container(
                constraints: const BoxConstraints(maxHeight: 220),
                width: double.infinity,
                margin: const EdgeInsets.only(bottom: 10),
                decoration: BoxDecoration(
                  color: Colors.black26,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: BesideColors.borderSubtle, width: 1),
                ),
                clipBehavior: Clip.antiAlias,
                child: Stack(
                  children: [
                    Center(
                      child: Image.file(
                        File(message.filePath!),
                        cacheWidth: 800,
                        fit: BoxFit.cover,
                        width: double.infinity,
                        errorBuilder: (context, error, stackTrace) => const SizedBox.shrink(),
                      ),
                    ),
                    Positioned(
                      bottom: 6,
                      right: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.65),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.fullscreen_rounded, size: 12, color: Colors.white),
                            SizedBox(width: 3),
                            Text(
                              'Open',
                              style: TextStyle(fontSize: 10, color: Colors.white, fontWeight: FontWeight.bold),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),

          // Header: Icon + Info
          Row(
            children: [
              _buildFileTypeBadge(message),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      message.middleTruncatedName,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: BesideColors.textPrimary,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 3),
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
          const SizedBox(height: 10),

          // Progress or Status
          if (message.status == ChatMessageStatus.transferring) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: message.progress,
                minHeight: 6,
                backgroundColor: BesideColors.tile,
                valueColor: AlwaysStoppedAnimation<Color>(BesideColors.accent),
              ),
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  '${(message.progress * 100).toInt()}% • ${ChatMessage.formatSpeed(message.speedMbps)}',
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: BesideColors.accent),
                ),
                if (message.transferId != null)
                  _ChatCancelButton(
                    onTap: () => widget.state.cancelActiveTransfer(message.transferId!),
                  ),
              ],
            ),
          ] else if (message.status == ChatMessageStatus.waitingApproval && !isOutgoing) ...[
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
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.check_circle_outline_rounded, size: 13, color: BesideColors.emerald),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          message.status == ChatMessageStatus.saved ? 'Saved' : 'Delivered',
                          style: TextStyle(fontSize: 11, color: BesideColors.emerald, fontWeight: FontWeight.w600),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '• ${_formatTime(message.timestamp)}',
                        style: TextStyle(fontSize: 10, color: BesideColors.textMuted),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (message.filePath != null) ...[
              const SizedBox(height: 6),
              if (message.localFileExists) ...[
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    _buildActionPillButton(
                      label: 'Open',
                      icon: Icons.open_in_new_rounded,
                      onTap: () => PlatformService.openFile(message.filePath!),
                      tooltip: 'Open with default application',
                      isPrimary: true,
                    ),
                    const SizedBox(width: 6),
                    _buildActionPillButton(
                      label: 'Folder',
                      icon: Icons.folder_open_outlined,
                      onTap: () => PlatformService.revealFileInFolder(message.filePath!),
                      tooltip: 'Show in Windows File Explorer',
                    ),
                    const SizedBox(width: 4),
                    IconButton(
                      icon: const Icon(Icons.content_copy_outlined, size: 13),
                      color: BesideColors.textMuted,
                      tooltip: isFolder ? 'Copy folder path' : 'Copy file path',
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: message.filePath!));
                        _showFeedbackToast(isFolder ? 'Folder path copied' : 'File path copied');
                      },
                    ),
                  ],
                ),
              ] else ...[
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Text(
                      'Moved or missing',
                      style: TextStyle(fontSize: 10.5, color: BesideColors.textMuted, fontStyle: FontStyle.italic),
                    ),
                    const SizedBox(width: 4),
                    IconButton(
                      icon: const Icon(Icons.content_copy_outlined, size: 13),
                      color: BesideColors.textMuted,
                      tooltip: 'Copy original path',
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: message.filePath!));
                        _showFeedbackToast('Original path copied');
                      },
                    ),
                  ],
                ),
              ],
            ],
          ] else if (message.status == ChatMessageStatus.failed) ...[
            Row(
              children: [
                Icon(Icons.error_outline_rounded, size: 13, color: BesideColors.coral),
                const SizedBox(width: 4),
                Expanded(
                  child: Tooltip(
                    message: message.errorMessage ?? 'Transfer failed',
                    child: Text(
                      _formatConciseTransferError(message.errorMessage),
                      style: TextStyle(
                        fontSize: 11,
                        color: BesideColors.coral,
                        fontWeight: FontWeight.w500,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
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
                  style: TextStyle(fontSize: 11, color: BesideColors.textMuted, fontWeight: FontWeight.w500),
                ),
                const SizedBox(width: 6),
                Text(
                  '• ${_formatTime(message.timestamp)}',
                  style: TextStyle(fontSize: 10, color: BesideColors.textMuted),
                ),
              ],
            ),
          ] else if (message.status == ChatMessageStatus.declined) ...[
            Text('Declined by recipient', style: TextStyle(fontSize: 11, color: BesideColors.coral)),
          ],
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

  Widget _buildActionPillButton({
    required String label,
    required IconData icon,
    required VoidCallback onTap,
    String? tooltip,
    bool isPrimary = false,
  }) {
    return _ChatActionButton(
      label: label,
      icon: icon,
      onTap: onTap,
      tooltip: tooltip,
      isPrimary: isPrimary,
    );
  }

  // ==========================================
  // STAGED ATTACHMENTS REVIEW TRAY
  // ==========================================
  Widget _buildStagedAttachmentsTray() {
    if (_stagedAttachments.isEmpty) return const SizedBox.shrink();

    final totalBytes = _stagedAttachments.fold<int>(0, (sum, item) => sum + item.sizeBytes);

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: BesideColors.surfaceRaised,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: BesideColors.borderSubtle, width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.attach_file_rounded, size: 14, color: BesideColors.accent),
                  const SizedBox(width: 6),
                  Text(
                    '${_stagedAttachments.length} ${_stagedAttachments.length == 1 ? "item" : "items"} staged • ${ChatMessage.formatBytes(totalBytes)}',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: BesideColors.textSecondary,
                    ),
                  ),
                ],
              ),
              InkWell(
                onTap: () => setState(() => _stagedAttachments.clear()),
                borderRadius: BorderRadius.circular(4),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  child: Text(
                    'Clear all',
                    style: TextStyle(
                      fontSize: 11,
                      color: BesideColors.coral,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 60,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: _stagedAttachments.length,
              separatorBuilder: (context, index) => const SizedBox(width: 8),
              itemBuilder: (context, index) {
                final item = _stagedAttachments[index];
                return _buildStagedAttachmentChip(item, index);
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStagedAttachmentChip(StagedAttachment item, int index) {
    final isImage = item.isImage;
    return Container(
      width: 175,
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: BesideColors.card,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: BesideColors.border, width: 1),
      ),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: Container(
              width: 42,
              height: 42,
              color: BesideColors.tile,
              child: (isImage && File(item.localPath).existsSync())
                  ? Image.file(
                      File(item.localPath),
                      cacheWidth: 200,
                      fit: BoxFit.cover,
                      errorBuilder: (context, error, stackTrace) => Icon(
                        Icons.photo_outlined,
                        color: BesideColors.emerald,
                        size: 20,
                      ),
                    )
                  : Center(
                      child: Icon(
                        item.isDirectory ? Icons.folder_rounded : _getIconForFile(item.name),
                        color: item.isDirectory ? BesideColors.amber : _getColorForFile(item.name),
                        size: 20,
                      ),
                    ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  ChatMessage.truncateMiddle(item.name, 16),
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: BesideColors.textPrimary,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  item.formattedSize,
                  style: TextStyle(
                    fontSize: 10,
                    color: BesideColors.textMuted,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close_rounded, size: 14),
            color: BesideColors.textMuted,
            hoverColor: BesideColors.coral.withValues(alpha: 0.15),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 22, minHeight: 22),
            tooltip: 'Remove',
            onPressed: () {
              setState(() {
                _stagedAttachments.removeAt(index);
              });
            },
          ),
        ],
      ),
    );
  }

  void _showAttachmentMenu() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) {
        return Container(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.85,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
          decoration: BoxDecoration(
            color: BesideColors.card,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
            border: Border.all(color: BesideColors.border, width: 1),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.25),
                blurRadius: 20,
                offset: const Offset(0, -4),
              ),
            ],
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Attach & Share Content',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: BesideColors.textPrimary,
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close_rounded, size: 18),
                      color: BesideColors.textMuted,
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    _buildAttachmentMenuTile(
                      title: 'Photos & Images',
                      subtitle: 'JPG, PNG, GIF, SVG, WEBP',
                      icon: Icons.photo_outlined,
                      color: BesideColors.emerald,
                      onTap: () {
                        Navigator.of(context).pop();
                        _pickPhotosToStage();
                      },
                    ),
                    _buildAttachmentMenuTile(
                      title: 'Videos',
                      subtitle: 'MP4, MKV, MOV, WEBM',
                      icon: Icons.movie_outlined,
                      color: const Color(0xFF818CF8),
                      onTap: () {
                        Navigator.of(context).pop();
                        _pickVideosToStage();
                      },
                    ),
                    _buildAttachmentMenuTile(
                      title: 'Audio & Music',
                      subtitle: 'MP3, WAV, FLAC, AAC',
                      icon: Icons.headphones_outlined,
                      color: const Color(0xFFF97316),
                      onTap: () {
                        Navigator.of(context).pop();
                        _pickAudioToStage();
                      },
                    ),
                    _buildAttachmentMenuTile(
                      title: 'Documents & PDFs',
                      subtitle: 'PDF, DOCX, XLSX, TXT',
                      icon: Icons.description_outlined,
                      color: const Color(0xFF38BDF8),
                      onTap: () {
                        Navigator.of(context).pop();
                        _pickDocumentsToStage();
                      },
                    ),
                    _buildAttachmentMenuTile(
                      title: 'Archives & ZIPs',
                      subtitle: 'ZIP, RAR, 7Z, TAR',
                      icon: Icons.inventory_2_outlined,
                      color: const Color(0xFFEAB308),
                      onTap: () {
                        Navigator.of(context).pop();
                        _pickArchivesToStage();
                      },
                    ),
                    _buildAttachmentMenuTile(
                      title: 'Any Files',
                      subtitle: 'Select any file formats',
                      icon: Icons.attach_file_rounded,
                      color: BesideColors.accent,
                      onTap: () {
                        Navigator.of(context).pop();
                        _pickFilesToStage();
                      },
                    ),
                    _buildAttachmentMenuTile(
                      title: 'Entire Folder',
                      subtitle: 'Transfer entire directory tree',
                      icon: Icons.folder_outlined,
                      color: BesideColors.amber,
                      onTap: () {
                        Navigator.of(context).pop();
                        _pickFolderToStage();
                      },
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildAttachmentMenuTile({
    required String title,
    required String subtitle,
    required IconData icon,
    required Color color,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        width: 195,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: BoxDecoration(
          color: BesideColors.tile,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: BesideColors.border, width: 1),
        ),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(icon, color: color, size: 18),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: BesideColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 10,
                      color: BesideColors.textMuted,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ==========================================
  // COMPOSER
  // ==========================================
  Widget _buildComposer() {
    final canSend = _textController.text.trim().isNotEmpty || _stagedAttachments.isNotEmpty;

    return Container(
      decoration: BoxDecoration(
        color: BesideColors.card,
        border: Border(top: BorderSide(color: BesideColors.border, width: 1)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 880),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Pre-Send Staged Attachments Review Tray
              if (_stagedAttachments.isNotEmpty)
                _buildStagedAttachmentsTray(),

              // Quick action buttons
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _buildQuickPill(
                            'Photos',
                            Icons.photo_outlined,
                            _pickPhotosToStage,
                            key: const Key('chat_quick_photos'),
                            tooltip: 'Attach photos & images',
                          ),
                          const SizedBox(width: 8),
                          _buildQuickPill(
                            'Files',
                            Icons.attach_file_rounded,
                            _pickFilesToStage,
                            key: const Key('chat_quick_files'),
                            tooltip: 'Attach any files',
                          ),
                          const SizedBox(width: 8),
                          _buildQuickPill(
                            'Folder',
                            Icons.folder_outlined,
                            _pickFolderToStage,
                            key: const Key('chat_quick_folder'),
                            tooltip: 'Attach entire folder',
                          ),
                          const SizedBox(width: 8),
                          _buildQuickPill(
                            'More',
                            Icons.add_circle_outline_rounded,
                            _showAttachmentMenu,
                            key: const Key('chat_quick_more'),
                            tooltip: 'More attachment options (Videos, Audio, Docs, Archives)',
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (!widget.state.isPro) ...[
                    const SizedBox(width: 8),
                    Text(
                      '${BesideState.freeMaxTextChars - _textController.text.runes.length} chars left',
                      style: TextStyle(
                        fontSize: 11,
                        color: _textController.text.runes.length > BesideState.freeMaxTextChars
                            ? BesideColors.coral
                            : BesideColors.textMuted,
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 8),
              // Input pill row
              Container(
                decoration: BoxDecoration(
                  color: BesideColors.surfaceRaised,
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(
                    color: _focusNode.hasFocus ? BesideColors.accent : BesideColors.border,
                    width: 1,
                  ),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: Focus(
                        onKeyEvent: (node, event) {
                          if (event is KeyDownEvent &&
                              event.logicalKey == LogicalKeyboardKey.enter &&
                              !HardwareKeyboard.instance.isShiftPressed) {
                            _handleSend();
                            return KeyEventResult.handled;
                          }
                          return KeyEventResult.ignored;
                        },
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
                    const SizedBox(width: 8),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 3),
                      child: Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: canSend
                              ? BesideColors.accent
                              : BesideColors.tile,
                          shape: BoxShape.circle,
                        ),
                        child: IconButton(
                          key: const Key('chat_send_button'),
                          tooltip: 'Send (Enter)',
                          padding: EdgeInsets.zero,
                          icon: Icon(
                            Icons.arrow_upward_rounded,
                            size: 18,
                            color: canSend
                                ? BesideColors.accentForeground
                                : BesideColors.textMuted,
                          ),
                          onPressed: canSend ? _handleSend : null,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildQuickPill(
    String label,
    IconData icon,
    VoidCallback onTap, {
    Key? key,
    String? tooltip,
  }) {
    return Tooltip(
      message: tooltip ?? label,
      waitDuration: const Duration(milliseconds: 350),
      child: _HoverPillButton(
        key: key,
        label: label,
        icon: icon,
        onTap: onTap,
      ),
    );
  }

  String _formatTime(DateTime time) {
    final hour = time.hour.toString().padLeft(2, '0');
    final min = time.minute.toString().padLeft(2, '0');
    return '$hour:$min';
  }
}

class _HoverPillButton extends StatefulWidget {
  final String label;
  final IconData icon;
  final VoidCallback onTap;

  const _HoverPillButton({
    super.key,
    required this.label,
    required this.icon,
    required this.onTap,
  });

  @override
  State<_HoverPillButton> createState() => _HoverPillButtonState();
}

class _HoverPillButtonState extends State<_HoverPillButton> {
  bool _isHovered = false;
  bool _isPressed = false;

  @override
  Widget build(BuildContext context) {
    Color bg = BesideColors.tile;
    Color border = BesideColors.border;
    if (_isPressed) {
      bg = BesideColors.accent.withValues(alpha: 0.18);
      border = BesideColors.accent;
    } else if (_isHovered) {
      bg = BesideColors.surfaceRaised;
      border = BesideColors.borderSubtle;
    }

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
          duration: const Duration(milliseconds: 150),
          curve: Curves.easeOutCubic,
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 11),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: border, width: 1),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                widget.icon,
                size: 14,
                color: _isHovered || _isPressed ? BesideColors.accent : BesideColors.textSecondary,
              ),
              const SizedBox(width: 6),
              Text(
                widget.label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: _isHovered || _isPressed ? BesideColors.textPrimary : BesideColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HoverableMessageWrapper extends StatefulWidget {
  final Widget child;
  final VoidCallback onCopy;
  final bool isOutgoing;

  const _HoverableMessageWrapper({
    required this.child,
    required this.onCopy,
    required this.isOutgoing,
  });

  @override
  State<_HoverableMessageWrapper> createState() => _HoverableMessageWrapperState();
}

class _HoverableMessageWrapperState extends State<_HoverableMessageWrapper> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          widget.child,
          if (_isHovered)
            Positioned(
              top: -8,
              right: widget.isOutgoing ? null : -8,
              left: widget.isOutgoing ? -8 : null,
              child: Tooltip(
                message: 'Copy text',
                waitDuration: const Duration(milliseconds: 250),
                child: InkWell(
                  onTap: widget.onCopy,
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: BesideColors.surfaceRaised,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: BesideColors.borderSubtle, width: 1),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.2),
                          blurRadius: 4,
                          offset: const Offset(0, 1),
                        ),
                      ],
                    ),
                    child: Icon(
                      Icons.copy_rounded,
                      size: 13,
                      color: BesideColors.textSecondary,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// ==========================================
// SHARED FILES HISTORY (SHEET & DESKTOP PANEL)
// ==========================================
class ChatSharedFilesSheet extends StatefulWidget {
  final BesideState state;
  final rust_api.DiscoveredPeerCard peer;
  final bool isInline;
  final VoidCallback? onClose;

  const ChatSharedFilesSheet({
    super.key,
    required this.state,
    required this.peer,
    this.isInline = false,
    this.onClose,
  });

  @override
  State<ChatSharedFilesSheet> createState() => _ChatSharedFilesSheetState();
}

class _ChatSharedFilesSheetState extends State<ChatSharedFilesSheet> {
  String _activeFilter = 'all';

  @override
  Widget build(BuildContext context) {
    final files = widget.state.getSharedFilesForPeer(widget.peer.fingerprint, filter: _activeFilter);

    if (widget.isInline) {
      return Container(
        color: BesideColors.sidebar,
        child: Column(
          children: [
            // Panel Header
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 12, 10),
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
                  if (widget.onClose != null)
                    IconButton(
                      icon: const Icon(Icons.close_rounded, size: 18),
                      color: BesideColors.textSecondary,
                      tooltip: 'Close panel',
                      onPressed: widget.onClose,
                    ),
                ],
              ),
            ),
            // Filter chips
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
              child: Row(
                children: [
                  _buildFilterChip('All', 'all'),
                  _buildFilterChip('Sent', 'sent'),
                  _buildFilterChip('Received', 'received'),
                  _buildFilterChip('Photos', 'photos'),
                  _buildFilterChip('Documents', 'documents'),
                  _buildFilterChip('Folders', 'folders'),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Divider(color: BesideColors.border, height: 1),
            // File list
            Expanded(
              child: files.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.folder_open_rounded, size: 40, color: BesideColors.textMuted),
                            const SizedBox(height: 10),
                            Text(
                              'No shared files yet',
                              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: BesideColors.textSecondary),
                            ),
                          ],
                        ),
                      ),
                    )
                  : ListView.builder(
                      itemCount: files.length,
                      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 8),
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

    // Modal Bottom Sheet Layout for Compact Windows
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
          // Drag handle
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
          // Filter chips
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

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: ListTile(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        tileColor: BesideColors.surfaceRaised,
        leading: Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            color: BesideColors.tile,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: BesideColors.borderSubtle, width: 1),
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
            ? Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    icon: Icon(Icons.open_in_new_rounded, size: 16, color: BesideColors.accent),
                    tooltip: 'Open file',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                    onPressed: () => PlatformService.openFile(item.filePath!),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    icon: Icon(Icons.folder_open_rounded, size: 16, color: BesideColors.textSecondary),
                    tooltip: 'Show in folder',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                    onPressed: () => PlatformService.revealFileInFolder(item.filePath!),
                  ),
                ],
              )
            : null,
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
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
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
                  AnimatedRotation(
                    turns: _isHovered ? -0.25 : 0,
                    duration: const Duration(milliseconds: 200),
                    child: Icon(Icons.refresh_rounded, size: 13, color: BesideColors.coral),
                  ),
                const SizedBox(width: 5),
                Text(
                  widget.label,
                  style: TextStyle(
                    fontSize: 11,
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
