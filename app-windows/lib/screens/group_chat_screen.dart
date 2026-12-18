import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/chat_message.dart';
import '../models/device_group.dart';
import '../platform/platform_service.dart';
import '../src/rust/api/app_api.dart' as rust_api;
import '../state/beside_state.dart';
import '../theme/beside_theme.dart';
import '../theme/device_svgs.dart';
import 'chat_screen.dart';
import 'pro_upgrade_sheet.dart';

/// Responsive desktop & mobile group chat screen for Beside Device Groups.
/// Allows messaging and sharing files/folders with all online members of the group,
/// managing group membership (add/remove devices), renaming, and live online tracking.
class GroupChatScreen extends StatefulWidget {
  final BesideState state;
  final DeviceGroup group;

  const GroupChatScreen({
    super.key,
    required this.state,
    required this.group,
  });

  static Future<void> show(
    BuildContext context,
    BesideState state,
    DeviceGroup group,
  ) {
    return Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => GroupChatScreen(state: state, group: group),
      ),
    );
  }

  @override
  State<GroupChatScreen> createState() => _GroupChatScreenState();
}

class _GroupChatScreenState extends State<GroupChatScreen> {
  late DeviceGroup _currentGroup;
  final TextEditingController _textController = TextEditingController();
  final TextEditingController _sidebarSearchController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final FocusNode _focusNode = FocusNode();
  String _sidebarSearchQuery = '';
  bool _isSending = false;
  bool _isDraggingOver = false;

  int _pagedLimit = 50;
  bool _isLoadingMore = false;
  int _lastKnownTotalMessages = 0;

  @override
  void initState() {
    super.initState();
    _currentGroup = widget.group;
    _lastKnownTotalMessages = widget.state.getChatMessages(_currentGroup.id).length;
    widget.state.addListener(_onStateUpdated);
    widget.state.markChatAsRead(_currentGroup.id);

    _scrollController.addListener(_onScroll);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollToBottom(animated: false);
    });
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    widget.state.removeListener(_onStateUpdated);
    _textController.dispose();
    _sidebarSearchController.dispose();
    _scrollController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _onStateUpdated() {
    if (!mounted) return;
    final updated = widget.state.deviceGroups.firstWhere(
      (g) => g.id == _currentGroup.id,
      orElse: () => _currentGroup,
    );
    if (!widget.state.deviceGroups.any((g) => g.id == _currentGroup.id)) {
      Navigator.of(context).pop();
      return;
    }
    final total = widget.state.getChatMessages(_currentGroup.id).length;
    if (_lastKnownTotalMessages > 0 && total > _lastKnownTotalMessages) {
      _pagedLimit = (_pagedLimit + (total - _lastKnownTotalMessages)).clamp(50, total);
    }
    _lastKnownTotalMessages = total;

    setState(() {
      _currentGroup = updated;
    });
    widget.state.markChatAsRead(_currentGroup.id);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scrollController.hasClients) {
        final pos = _scrollController.position;
        if (pos.maxScrollExtent - pos.pixels <= 80) {
          _scrollToBottom(animated: true);
        }
      }
    });
  }

  void _onScroll() {
    if (!_scrollController.hasClients || _isLoadingMore) return;
    if (_scrollController.position.pixels <= _scrollController.position.minScrollExtent + 60) {
      final total = widget.state.getChatMessages(_currentGroup.id).length;
      if (_pagedLimit < total) {
        _isLoadingMore = true;
        final oldMaxScroll = _scrollController.position.maxScrollExtent;
        final oldPixels = _scrollController.position.pixels;
        setState(() {
          _pagedLimit = (_pagedLimit + 50).clamp(0, total);
        });
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _scrollController.hasClients) {
            final delta = _scrollController.position.maxScrollExtent - oldMaxScroll;
            if (delta > 0) {
              _scrollController.jumpTo(oldPixels + delta);
            }
          }
          _isLoadingMore = false;
        });
      }
    }
  }

  void _scrollToBottom({bool animated = true}) {
    if (!_scrollController.hasClients) return;
    final target = _scrollController.position.maxScrollExtent;
    if (animated) {
      _scrollController.animateTo(
        target,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    } else {
      _scrollController.jumpTo(target);
    }
  }

  bool _isProRequiredError(Object e) {
    final msg = e.toString();
    return msg.contains('BESIDE_PRO_REQUIRED') ||
        msg.contains('PRO_FEATURE_REQUIRED');
  }

  Future<void> _handleSendText() async {
    final text = _textController.text.trim();
    if (text.isEmpty || _isSending) return;

    if (!widget.state.isPro) {
      await showProUpgradeSheet(context, widget.state);
      return;
    }

    final onlineCount = widget.state.getGroupOnlineCount(_currentGroup);
    if (onlineCount == 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('No devices in this group are currently online on Wi-Fi.'),
          backgroundColor: BesideColors.surfaceRaised,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    setState(() => _isSending = true);
    _textController.clear();

    try {
      await widget.state.sendGroupTextMessage(
        group: _currentGroup,
        text: text,
      );
      _scrollToBottom(animated: true);
    } catch (e) {
      if (mounted) {
        if (_isProRequiredError(e)) {
          _textController.text = text;
          await showProUpgradeSheet(context, widget.state);
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Could not send to group: $e'),
              backgroundColor: BesideColors.dangerBg,
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      }
    } finally {
      if (mounted) {
        setState(() => _isSending = false);
      }
    }
  }

  Future<void> _pickAndSendPhotos() async {
    final onlineCount = widget.state.getGroupOnlineCount(_currentGroup);
    if (onlineCount == 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('No devices in this group are currently online on Wi-Fi.'),
          backgroundColor: BesideColors.surfaceRaised,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final items = await PlatformService.pickPhotos();
    if (items.isEmpty) return;
    await _sendPickedItems(items, isFolder: false);
  }

  Future<void> _pickAndSendFiles() async {
    final onlineCount = widget.state.getGroupOnlineCount(_currentGroup);
    if (onlineCount == 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('No devices in this group are currently online on Wi-Fi.'),
          backgroundColor: BesideColors.surfaceRaised,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final items = await PlatformService.pickFiles();
    if (items.isEmpty) return;
    await _sendPickedItems(items, isFolder: false);
  }

  Future<void> _pickAndSendFolder() async {
    final onlineCount = widget.state.getGroupOnlineCount(_currentGroup);
    if (onlineCount == 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('No devices in this group are currently online on Wi-Fi.'),
          backgroundColor: BesideColors.surfaceRaised,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final items = await PlatformService.pickFolder();
    if (items.isEmpty) return;
    await _sendPickedItems(items, isFolder: true);
  }

  Future<void> _sendPickedItems(
    List<rust_api.AppBatchSendItem> items, {
    required bool isFolder,
  }) async {
    int totalBytes = 0;
    for (final it in items) {
      final f = File(it.localPath);
      if (f.existsSync()) {
        totalBytes += f.lengthSync();
      }
    }

    setState(() => _isSending = true);
    try {
      await widget.state.sendGroupFiles(
        group: _currentGroup,
        items: items,
        totalBytes: totalBytes,
        isFolder: isFolder,
      );
      _scrollToBottom(animated: true);
    } catch (e) {
      if (mounted) {
        if (_isProRequiredError(e)) {
          await showProUpgradeSheet(context, widget.state);
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                isFolder
                    ? 'Failed to share folder with group: $e'
                    : 'Failed to share files with group: $e',
              ),
              backgroundColor: BesideColors.dangerBg,
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      }
    } finally {
      if (mounted) {
        setState(() => _isSending = false);
      }
    }
  }

  Future<void> _handleDroppedPaths(List<String> paths) async {
    if (paths.isEmpty) return;
    final onlineCount = widget.state.getGroupOnlineCount(_currentGroup);
    if (onlineCount == 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('No devices in this group are currently online on Wi-Fi.'),
          backgroundColor: BesideColors.surfaceRaised,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final batchItems = <rust_api.AppBatchSendItem>[];
    bool anyFolder = false;
    for (final rawPath in paths) {
      final dir = Directory(rawPath);
      if (dir.existsSync()) {
        anyFolder = true;
        final folderName = rawPath.split(Platform.pathSeparator).last;
        for (final entity in dir.listSync(recursive: true, followLinks: false)) {
          if (entity is File) {
            final rel = entity.path
                .substring(dir.path.length)
                .replaceAll('\\', '/')
                .replaceFirst(RegExp(r'^/+'), '');
            batchItems.add(rust_api.AppBatchSendItem(
              localPath: entity.path,
              relpath: '$folderName/$rel',
            ));
          }
        }
      } else {
        final f = File(rawPath);
        if (f.existsSync()) {
          batchItems.add(rust_api.AppBatchSendItem(
            localPath: f.path,
            relpath: f.path.split(Platform.pathSeparator).last,
          ));
        }
      }
    }
    if (batchItems.isEmpty) return;
    await _sendPickedItems(batchItems, isFolder: anyFolder);
  }

  void _showGroupInfoModal(BuildContext context) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _GroupInfoSheet(
        state: widget.state,
        group: _currentGroup,
      ),
    );
  }

  String _formatTime(DateTime dt) {
    final hour = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
    final min = dt.minute.toString().padLeft(2, '0');
    final ampm = dt.hour >= 12 ? 'PM' : 'AM';
    return '$hour:$min $ampm';
  }

  String _formatSidebarTime(DateTime time) {
    final hour = time.hour.toString().padLeft(2, '0');
    final min = time.minute.toString().padLeft(2, '0');
    return '$hour:$min';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: BesideColors.canvas,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final isWide = constraints.maxWidth >= 860;
            return Row(
              children: [
                if (isWide) ...[
                  SizedBox(
                    width: 310,
                    child: _buildConversationsSidebar(),
                  ),
                  VerticalDivider(
                    width: 1,
                    thickness: 1,
                    color: BesideColors.borderSubtle,
                  ),
                ],
                Expanded(
                  child: _buildGroupChatColumn(isWide: isWide),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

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
      final p = state.resolvePeerCard(fp);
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
          // Sidebar Header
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
                        for (final g in filteredGroups) ...[
                          (() {
                            final isCurrent = g.id == _currentGroup.id;
                            final online = state.getGroupOnlineCount(g);
                            final lastMsg = state.getLastMessageForGroup(g.id);
                            final unread = state.unreadCountForPeer(g.id);
                            return Padding(
                              padding: const EdgeInsets.symmetric(vertical: 2),
                              child: Material(
                                color: isCurrent ? BesideColors.hoverFill : Colors.transparent,
                                borderRadius: BorderRadius.circular(12),
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(12),
                                  hoverColor: BesideColors.hoverFill,
                                  onTap: () {
                                    if (isCurrent) return;
                                    setState(() {
                                      _currentGroup = g;
                                      _pagedLimit = 50;
                                      _lastKnownTotalMessages = state.getChatMessages(g.id).length;
                                    });
                                    state.markChatAsRead(g.id);
                                    WidgetsBinding.instance.addPostFrameCallback((_) {
                                      _scrollToBottom(animated: false);
                                    });
                                  },
                                  child: Container(
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(12),
                                      border: isCurrent
                                          ? Border.all(color: BesideColors.accent.withValues(alpha: 0.45), width: 1)
                                          : null,
                                    ),
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                    child: Row(
                                      children: [
                                        Container(
                                          width: 38,
                                          height: 38,
                                          decoration: BoxDecoration(
                                            color: BesideColors.surfaceRaised,
                                            borderRadius: BorderRadius.circular(11),
                                            border: Border.all(
                                              color: isCurrent
                                                  ? BesideColors.teal.withValues(alpha: 0.45)
                                                  : BesideColors.borderSubtle,
                                            ),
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
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Row(
                                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                                children: [
                                                  Expanded(
                                                    child: Text(
                                                      g.name,
                                                      style: TextStyle(
                                                        fontSize: 13,
                                                        fontWeight: isCurrent || unread > 0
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
                                                      _formatSidebarTime(lastMsg.timestamp),
                                                      style: TextStyle(
                                                        fontSize: 10,
                                                        color: unread > 0 ? BesideColors.accent : BesideColors.textMuted,
                                                        fontWeight: unread > 0 ? FontWeight.w700 : FontWeight.w400,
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
                                                          ? (lastMsg.isTextMessage
                                                              ? (lastMsg.text ?? '')
                                                              : '📎 ${lastMsg.fileName ?? "Shared file"}')
                                                          : '${g.peerFingerprints.length} devices · $online online',
                                                      style: TextStyle(
                                                        fontSize: 11.5,
                                                        color: unread > 0
                                                            ? BesideColors.textPrimary
                                                            : BesideColors.textSecondary,
                                                        fontWeight: unread > 0 ? FontWeight.w600 : FontWeight.w400,
                                                      ),
                                                      maxLines: 1,
                                                      overflow: TextOverflow.ellipsis,
                                                    ),
                                                  ),
                                                  if (unread > 0 && !isCurrent) ...[
                                                    const SizedBox(width: 6),
                                                    Container(
                                                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                                      decoration: BoxDecoration(
                                                        color: BesideColors.teal,
                                                        borderRadius: BorderRadius.circular(6),
                                                      ),
                                                      child: Text(
                                                        '$unread',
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
                            );
                          })(),
                        ],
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
          _buildSidebarDeviceFooter(),
        ],
      ),
    );
  }

  Widget _buildConversationSidebarTile(String fp) {
    final state = widget.state;
    final p = state.resolvePeerCard(fp);
    final lastMsg = state.getLastMessageForPeer(fp);
    final unreadCount = state.unreadCountForPeer(fp);
    final isOnline = state.discoveredPeers.any(
      (item) => item.fingerprint.trim().toLowerCase() == fp,
    );

    return Padding(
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
                builder: (_) => ChatScreen(
                  state: state,
                  peer: p,
                ),
              ),
            );
          },
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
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
                                fontWeight: unreadCount > 0 ? FontWeight.w700 : FontWeight.w600,
                                color: BesideColors.textPrimary,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (lastMsg != null)
                            Text(
                              _formatSidebarTime(lastMsg.timestamp),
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
    return Padding(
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
                builder: (_) => ChatScreen(
                  state: widget.state,
                  peer: p,
                ),
              ),
            );
          },
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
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
                          fontWeight: FontWeight.w600,
                          color: BesideColors.textPrimary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Discovered on local network',
                        style: TextStyle(
                          fontSize: 11.5,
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
        ),
      ),
    );
  }

  Widget _buildSidebarDeviceFooter() {
    final state = widget.state;
    return Container(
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

  Widget _buildGroupChatColumn({required bool isWide}) {
    final onlineCount = widget.state.getGroupOnlineCount(_currentGroup);
    final totalMembers = _currentGroup.peerFingerprints.length;
    final allMessages = widget.state.getChatMessages(_currentGroup.id);
    final messages = allMessages.length <= _pagedLimit
        ? allMessages
        : allMessages.sublist(allMessages.length - _pagedLimit);

    return DropTarget(
      onDragEntered: (_) => setState(() => _isDraggingOver = true),
      onDragExited: (_) => setState(() => _isDraggingOver = false),
      onDragDone: (details) {
        setState(() => _isDraggingOver = false);
        final paths = details.files.map((x) => x.path).where((p) => p.isNotEmpty).toList();
        if (paths.isNotEmpty) {
          _handleDroppedPaths(paths);
        }
      },
      child: Stack(
        children: [
          Column(
            children: [
              // Group Header Bar (60px height matching ChatScreen)
              Container(
                height: 60,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                decoration: BoxDecoration(
                  color: BesideColors.sidebar,
                  border: Border(
                    bottom: BorderSide(color: BesideColors.borderSubtle),
                  ),
                ),
                child: Row(
                  children: [
                    if (!isWide) ...[
                      IconButton(
                        icon: Icon(Icons.arrow_back_rounded, color: BesideColors.textPrimary),
                        tooltip: 'Back',
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                      const SizedBox(width: 4),
                    ],
                    Expanded(
                      child: InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: () => _showGroupInfoModal(context),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
                          child: Row(
                            children: [
                              Stack(
                                children: [
                                  Container(
                                    width: 38,
                                    height: 38,
                                    decoration: BoxDecoration(
                                      color: BesideColors.surfaceRaised,
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.all(
                                        color: BesideColors.borderSubtle,
                                        width: 1,
                                      ),
                                    ),
                                    child: Center(
                                      child: Icon(
                                        Icons.groups_rounded,
                                        color: BesideColors.teal,
                                        size: 20,
                                      ),
                                    ),
                                  ),
                                  Positioned(
                                    right: 0,
                                    bottom: 0,
                                    child: Container(
                                      width: 10,
                                      height: 10,
                                      decoration: BoxDecoration(
                                        color: onlineCount > 0
                                            ? BesideColors.verified
                                            : BesideColors.textMuted,
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                          color: BesideColors.sidebar,
                                          width: 1.5,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Row(
                                      children: [
                                        Flexible(
                                          child: Text(
                                            _currentGroup.name,
                                            style: TextStyle(
                                              fontSize: 15,
                                              fontWeight: FontWeight.w700,
                                              color: BesideColors.textPrimary,
                                            ),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 7,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: BesideColors.surfaceRaised,
                                            borderRadius: BorderRadius.circular(999),
                                            border: Border.all(color: BesideColors.borderSubtle),
                                          ),
                                          child: Text(
                                            'Group',
                                            style: TextStyle(
                                              fontSize: 10,
                                              fontWeight: FontWeight.w700,
                                              color: BesideColors.teal,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '$totalMembers devices · $onlineCount online',
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        color: onlineCount > 0
                                            ? BesideColors.teal
                                            : BesideColors.textMuted,
                                        fontWeight: onlineCount > 0
                                            ? FontWeight.w600
                                            : FontWeight.w400,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      key: const Key('group_info_button'),
                      icon: Icon(Icons.info_outline_rounded, color: BesideColors.textPrimary),
                      tooltip: 'Group Info & Devices',
                      onPressed: () => _showGroupInfoModal(context),
                    ),
                  ],
                ),
              ),

              // Offline member alert banner if not all members online
              if (onlineCount < totalMembers)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  decoration: BoxDecoration(
                    color: onlineCount == 0
                        ? BesideColors.dangerBg.withValues(alpha: 0.65)
                        : BesideColors.surface,
                    border: Border(
                      bottom: BorderSide(color: BesideColors.borderSubtle),
                    ),
                  ),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 880),
                      child: Row(
                        children: [
                          Icon(
                            onlineCount == 0
                                ? Icons.cloud_off_rounded
                                : Icons.info_outline_rounded,
                            size: 15,
                            color: onlineCount == 0
                                ? BesideColors.danger
                                : BesideColors.textSecondary,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              onlineCount == 0
                                  ? 'All devices in this group are offline. Sending will resume once a device joins Wi-Fi.'
                                  : '${totalMembers - onlineCount} of $totalMembers devices offline. Messages deliver to the $onlineCount online device(s).',
                              style: TextStyle(
                                fontSize: 12,
                                color: onlineCount == 0
                                    ? BesideColors.danger
                                    : BesideColors.textSecondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),

              // Message list area constrained to maxWidth 900 like ChatScreen
              Expanded(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 900),
                    child: messages.isEmpty
                        ? _buildEmptyGroupChatState()
                        : ListView.builder(
                            controller: _scrollController,
                            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                            itemCount: messages.length,
                            itemBuilder: (context, index) {
                              final msg = messages[index];
                              return _buildChatBubble(msg);
                            },
                          ),
                  ),
                ),
              ),

              // Bottom Composer Bar matching ChatScreen
              _buildGroupComposerBar(),
            ],
          ),

          if (_isDraggingOver)
            Positioned.fill(
              child: Container(
                color: BesideColors.canvas.withValues(alpha: 0.84),
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
                    decoration: BoxDecoration(
                      color: BesideColors.surface,
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(color: BesideColors.teal, width: 2),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.cloud_upload_rounded, size: 42, color: BesideColors.teal),
                        const SizedBox(height: 10),
                        Text(
                          'Drop files or folders to share with ${_currentGroup.name}',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: BesideColors.textPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildEmptyGroupChatState() {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(28),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Container(
            padding: const EdgeInsets.all(26),
            decoration: BoxDecoration(
              color: BesideColors.surface,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: BesideColors.borderSubtle),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 60,
                  height: 60,
                  decoration: BoxDecoration(
                    color: BesideColors.surfaceRaised,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: BesideColors.borderSubtle),
                  ),
                  child: Icon(
                    Icons.groups_rounded,
                    size: 30,
                    color: BesideColors.teal,
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'Group Chat • ${_currentGroup.name}',
                  style: TextStyle(
                    fontSize: 16.5,
                    fontWeight: FontWeight.w800,
                    color: BesideColors.textPrimary,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(
                  'Messages and shared files are delivered to all online group members directly via local Wi-Fi.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: BesideColors.textSecondary,
                    height: 1.45,
                  ),
                ),
                const SizedBox(height: 18),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: _currentGroup.peerFingerprints.map((fp) {
                    final peer = widget.state.resolvePeerCard(fp);
                    final isOnline = widget.state.discoveredPeers.any(
                      (d) => d.fingerprint.trim().toLowerCase() == fp.trim().toLowerCase(),
                    );
                    return Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: BesideColors.surfaceRaised,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: isOnline ? BesideColors.teal.withValues(alpha: 0.35) : BesideColors.borderSubtle,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 7,
                            height: 7,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: isOnline ? BesideColors.verified : BesideColors.textMuted,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            peer.deviceName,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: BesideColors.textPrimary,
                            ),
                          ),
                        ],
                      ),
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildGroupComposerBar() {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
      decoration: BoxDecoration(
        color: BesideColors.sidebar,
        border: Border(
          top: BorderSide(color: BesideColors.borderSubtle),
        ),
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 880),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Quick attachment pills row matching ChatScreen
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    _QuickAttachChip(
                      icon: Icons.photo_library_outlined,
                      label: 'Photos',
                      onTap: _pickAndSendPhotos,
                    ),
                    const SizedBox(width: 8),
                    _QuickAttachChip(
                      icon: Icons.insert_drive_file_outlined,
                      label: 'Files',
                      onTap: _pickAndSendFiles,
                    ),
                    const SizedBox(width: 8),
                    _QuickAttachChip(
                      icon: Icons.create_new_folder_outlined,
                      label: 'Folder',
                      onTap: _pickAndSendFolder,
                    ),
                    const Spacer(),
                    Text(
                      'Drag & drop files anywhere',
                      style: TextStyle(
                        fontSize: 11,
                        color: BesideColors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),

              // Input Row
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  PopupMenuButton<String>(
                    key: const Key('group_chat_attach_button'),
                    icon: Icon(Icons.attach_file_rounded, color: BesideColors.textSecondary, size: 20),
                    tooltip: 'Share files with group',
                    color: BesideColors.surface,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: BorderSide(color: BesideColors.borderSubtle, width: 1),
                    ),
                    onSelected: (val) {
                      if (val == 'files') {
                        _pickAndSendFiles();
                      } else if (val == 'folder') {
                        _pickAndSendFolder();
                      } else if (val == 'photos') {
                        _pickAndSendPhotos();
                      }
                    },
                    itemBuilder: (context) => [
                      PopupMenuItem(
                        key: const Key('group_chat_attach_file'),
                        value: 'files',
                        child: Row(
                          children: [
                            Icon(Icons.insert_drive_file_rounded, size: 18, color: BesideColors.teal),
                            const SizedBox(width: 10),
                            Text(
                              'Send Files',
                              style: TextStyle(fontSize: 13, color: BesideColors.textPrimary),
                            ),
                          ],
                        ),
                      ),
                      PopupMenuItem(
                        key: const Key('group_chat_attach_folder'),
                        value: 'folder',
                        child: Row(
                          children: [
                            Icon(Icons.folder_rounded, size: 18, color: BesideColors.accent),
                            const SizedBox(width: 10),
                            Text(
                              'Send Folder',
                              style: TextStyle(fontSize: 13, color: BesideColors.textPrimary),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(width: 6),

                  Expanded(
                    child: Container(
                      decoration: BoxDecoration(
                        color: BesideColors.surfaceRaised,
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(color: BesideColors.borderSubtle, width: 1),
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: TextField(
                        key: const Key('group_chat_input'),
                        controller: _textController,
                        focusNode: _focusNode,
                        style: TextStyle(fontSize: 13.5, color: BesideColors.textPrimary),
                        minLines: 1,
                        maxLines: 4,
                        decoration: BesideStyles.borderlessInputDecoration(
                          hintText: 'Message ${_currentGroup.name}...',
                          hintStyle: TextStyle(fontSize: 13.5, color: BesideColors.textMuted),
                          contentPadding: const EdgeInsets.symmetric(vertical: 11),
                        ),
                        onSubmitted: (_) => _handleSendText(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),

                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: BesideColors.teal,
                      shape: BoxShape.circle,
                    ),
                    child: IconButton(
                      key: const Key('group_chat_send_button'),
                      icon: _isSending
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.black,
                              ),
                            )
                          : const Icon(Icons.send_rounded, size: 18, color: Colors.black),
                      tooltip: 'Send to group',
                      onPressed: _isSending ? null : _handleSendText,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildChatBubble(ChatMessage msg) {
    final isOutgoing = msg.isOutgoing;
    final maxBubbleWidth = math.min(520.0, MediaQuery.of(context).size.width * 0.75);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: isOutgoing ? MainAxisAlignment.end : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxBubbleWidth),
            child: msg.isTextMessage
                ? _buildTextMessageBubble(msg, isOutgoing)
                : _buildFileMessageCard(msg, isOutgoing),
          ),
        ],
      ),
    );
  }

  Widget _buildTextMessageBubble(ChatMessage msg, bool isOutgoing) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: isOutgoing
            ? BesideColors.teal.withValues(alpha: 0.16)
            : BesideColors.surfaceRaised,
        borderRadius: BorderRadius.only(
          topLeft: const Radius.circular(16),
          topRight: const Radius.circular(16),
          bottomLeft: Radius.circular(isOutgoing ? 16 : 4),
          bottomRight: Radius.circular(isOutgoing ? 4 : 16),
        ),
        border: Border.all(
          color: isOutgoing
              ? BesideColors.teal.withValues(alpha: 0.35)
              : BesideColors.borderSubtle,
          width: 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!isOutgoing) ...[
            Text(
              msg.senderName.isNotEmpty ? msg.senderName : 'Group Member',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: BesideColors.teal,
              ),
            ),
            const SizedBox(height: 4),
          ],
          SelectableText(
            msg.text ?? '',
            style: TextStyle(
              fontSize: 13.5,
              color: BesideColors.textPrimary,
              height: 1.35,
            ),
          ),
          const SizedBox(height: 5),
          Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              Text(
                _formatTime(msg.timestamp),
                style: TextStyle(
                  fontSize: 10.5,
                  color: BesideColors.textMuted,
                ),
              ),
              if (msg.text?.isNotEmpty ?? false) ...[
                const SizedBox(width: 8),
                InkWell(
                  borderRadius: BorderRadius.circular(4),
                  onTap: () {
                    Clipboard.setData(ClipboardData(text: msg.text ?? ''));
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: const Text('Copied message to clipboard'),
                        backgroundColor: BesideColors.surfaceRaised,
                        behavior: SnackBarBehavior.floating,
                        duration: const Duration(seconds: 1),
                      ),
                    );
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
                    child: Icon(
                      Icons.copy_rounded,
                      size: 12,
                      color: BesideColors.textMuted,
                    ),
                  ),
                ),
              ],
              if (isOutgoing) ...[
                const SizedBox(width: 5),
                Icon(
                  msg.status == ChatMessageStatus.failed
                      ? Icons.error_outline_rounded
                      : Icons.done_all_rounded,
                  size: 13.5,
                  color: msg.status == ChatMessageStatus.failed
                      ? BesideColors.danger
                      : BesideColors.teal,
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildFileMessageCard(ChatMessage msg, bool isOutgoing) {
    return Container(
      decoration: BoxDecoration(
        color: isOutgoing
            ? BesideColors.surfaceRaised
            : BesideColors.surface,
        borderRadius: BorderRadius.only(
          topLeft: const Radius.circular(16),
          topRight: const Radius.circular(16),
          bottomLeft: Radius.circular(isOutgoing ? 16 : 4),
          bottomRight: Radius.circular(isOutgoing ? 4 : 16),
        ),
        border: Border.all(
          color: isOutgoing
              ? BesideColors.teal.withValues(alpha: 0.35)
              : BesideColors.borderSubtle,
          width: 1,
        ),
        boxShadow: BesideColors.cardShadow,
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(16),
            topRight: const Radius.circular(16),
            bottomLeft: Radius.circular(isOutgoing ? 16 : 4),
            bottomRight: Radius.circular(isOutgoing ? 4 : 16),
          ),
          onTap: () {
            if (msg.filePath != null && msg.filePath!.isNotEmpty) {
              PlatformService.revealFileInFolder(msg.filePath!);
            }
          },
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (!isOutgoing) ...[
                  Text(
                    msg.senderName.isNotEmpty ? msg.senderName : 'Group Member',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: BesideColors.teal,
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: BesideColors.surfaceRaised,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: BesideColors.borderSubtle),
                      ),
                      child: Icon(
                        msg.isFolder
                            ? Icons.folder_rounded
                            : (msg.isImage
                                ? Icons.image_rounded
                                : Icons.insert_drive_file_rounded),
                        size: 20,
                        color: msg.isFolder ? BesideColors.accent : BesideColors.teal,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            msg.fileName ?? 'File',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: BesideColors.textPrimary,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${ChatMessage.formatBytes(msg.fileSize)}${msg.fileCount > 1 ? " · ${msg.fileCount} files" : ""}',
                            style: TextStyle(
                              fontSize: 11,
                              color: BesideColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (msg.filePath != null && msg.filePath!.isNotEmpty) ...[
                      const SizedBox(width: 8),
                      IconButton(
                        icon: Icon(Icons.folder_open_rounded, size: 17, color: BesideColors.teal),
                        tooltip: 'Show in Explorer',
                        visualDensity: VisualDensity.compact,
                        onPressed: () {
                          PlatformService.revealFileInFolder(msg.filePath!);
                        },
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Text(
                      _formatTime(msg.timestamp),
                      style: TextStyle(
                        fontSize: 10.5,
                        color: BesideColors.textMuted,
                      ),
                    ),
                    if (isOutgoing) ...[
                      const SizedBox(width: 5),
                      Icon(
                        msg.status == ChatMessageStatus.failed
                            ? Icons.error_outline_rounded
                            : Icons.done_all_rounded,
                        size: 13.5,
                        color: msg.status == ChatMessageStatus.failed
                            ? BesideColors.danger
                            : BesideColors.teal,
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _QuickAttachChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _QuickAttachChip({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: BesideColors.surfaceRaised,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: BesideColors.borderSubtle),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 14, color: BesideColors.teal),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: BesideColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Centered floating modal card for viewing group members, adding devices, removing devices,
/// renaming group, and deleting group.
class _GroupInfoSheet extends StatefulWidget {
  final BesideState state;
  final DeviceGroup group;

  const _GroupInfoSheet({
    required this.state,
    required this.group,
  });

  @override
  State<_GroupInfoSheet> createState() => _GroupInfoSheetState();
}

class _GroupInfoSheetState extends State<_GroupInfoSheet> {
  late DeviceGroup _group;

  @override
  void initState() {
    super.initState();
    _group = widget.group;
    widget.state.addListener(_onStateUpdated);
  }

  @override
  void dispose() {
    widget.state.removeListener(_onStateUpdated);
    super.dispose();
  }

  void _onStateUpdated() {
    if (!mounted) return;
    final updated = widget.state.deviceGroups.firstWhere(
      (g) => g.id == _group.id,
      orElse: () => _group,
    );
    if (!widget.state.deviceGroups.any((g) => g.id == _group.id)) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _group = updated;
    });
  }

  Future<void> _showRenameDialog() async {
    final nameCtrl = TextEditingController(text: _group.name);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: BesideColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: BesideColors.borderSubtle, width: 1),
        ),
        title: Text(
          'Rename Group',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: BesideColors.textPrimary,
          ),
        ),
        content: TextField(
          key: const Key('group_rename_input'),
          controller: nameCtrl,
          autofocus: false,
          style: TextStyle(color: BesideColors.textPrimary),
          decoration: BesideStyles.inputDecoration(hintText: 'Enter new group name'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Cancel', style: TextStyle(color: BesideColors.textSecondary)),
          ),
          FilledButton(
            key: const Key('group_rename_submit_button'),
            style: FilledButton.styleFrom(
              backgroundColor: BesideColors.buttonPrimary,
              foregroundColor: BesideColors.buttonPrimaryForeground,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Save', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );

    if (confirmed == true && nameCtrl.text.trim().isNotEmpty) {
      await widget.state.renameDeviceGroup(_group.id, nameCtrl.text.trim());
    }
  }

  Future<void> _showAddDevicesModal() async {
    final allTrusted = widget.state.trustedPeers;
    final existingFps = _group.peerFingerprints.map((f) => f.trim().toLowerCase()).toSet();
    final availablePeers = allTrusted
        .where((t) => !existingFps.contains(t.fingerprint.trim().toLowerCase()))
        .toList();

    if (availablePeers.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('All your paired devices are already members of this group.'),
          backgroundColor: BesideColors.surfaceRaised,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final selectedFps = <String>{};

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) => StatefulBuilder(
        builder: (ctx, setSheetState) => SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Container(
                margin: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: BesideColors.surface,
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: BesideColors.borderSubtle, width: 1),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.48),
                      blurRadius: 32,
                      offset: const Offset(0, 12),
                    ),
                  ],
                ),
                padding: const EdgeInsets.fromLTRB(22, 20, 22, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Add Devices to Group',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: BesideColors.textPrimary,
                          ),
                        ),
                        IconButton(
                          icon: Icon(Icons.close_rounded, color: BesideColors.textSecondary, size: 20),
                          onPressed: () => Navigator.pop(ctx),
                          style: IconButton.styleFrom(
                            backgroundColor: BesideColors.surfaceRaised,
                            padding: const EdgeInsets.all(6),
                            minimumSize: const Size(32, 32),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Select paired devices to add to ${_group.name}:',
                      style: TextStyle(fontSize: 12.5, color: BesideColors.textSecondary),
                    ),
                    const SizedBox(height: 14),
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: MediaQuery.of(context).size.height * 0.4,
                      ),
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: availablePeers.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (ctx, idx) {
                          final p = availablePeers[idx];
                          final normFp = p.fingerprint.trim().toLowerCase();
                          final isSelected = selectedFps.contains(normFp);
                          final resolved = widget.state.resolvePeerCard(normFp);
                          final isOnline = widget.state.discoveredPeers.any(
                            (d) => d.fingerprint.trim().toLowerCase() == normFp,
                          );

                          return Material(
                            color: isSelected
                                ? BesideColors.hoverFill
                                : BesideColors.surfaceRaised,
                            borderRadius: BorderRadius.circular(14),
                            child: InkWell(
                              key: Key('add_device_checkbox_$normFp'),
                              borderRadius: BorderRadius.circular(14),
                              onTap: () {
                                setSheetState(() {
                                  if (isSelected) {
                                    selectedFps.remove(normFp);
                                  } else {
                                    selectedFps.add(normFp);
                                  }
                                });
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: isSelected ? BesideColors.accent.withValues(alpha: 0.45) : BesideColors.borderSubtle,
                                    width: 1.0,
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    BesideDeviceAvatar(
                                      category: resolved.deviceType,
                                      fallbackName: p.deviceName,
                                      size: 38,
                                      isOnline: isOnline,
                                      isTrusted: true,
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            p.deviceName,
                                            style: TextStyle(
                                              fontSize: 13.5,
                                              color: BesideColors.textPrimary,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            isOnline ? 'Online on local Wi-Fi' : 'Offline',
                                            style: TextStyle(
                                              fontSize: 11.5,
                                              color: isOnline ? BesideColors.teal : BesideColors.textMuted,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    AnimatedContainer(
                                      duration: const Duration(milliseconds: 140),
                                      width: 22,
                                      height: 22,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: isSelected ? BesideColors.textPrimary : Colors.transparent,
                                        border: Border.all(
                                          color: isSelected ? BesideColors.textPrimary : BesideColors.textSecondary,
                                          width: 1.8,
                                        ),
                                      ),
                                      child: isSelected
                                          ? Icon(Icons.check_rounded, size: 14, color: BesideColors.buttonPrimaryForeground)
                                          : null,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      height: 44,
                      child: FilledButton(
                        key: const Key('add_device_confirm_button'),
                        style: FilledButton.styleFrom(
                          backgroundColor: BesideColors.buttonPrimary,
                          foregroundColor: BesideColors.buttonPrimaryForeground,
                          disabledBackgroundColor: BesideColors.surfaceRaised,
                          disabledForegroundColor: BesideColors.textMuted,
                          visualDensity: VisualDensity.standard,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                        onPressed: selectedFps.isEmpty
                            ? null
                            : () async {
                                Navigator.pop(ctx);
                                for (final fp in selectedFps) {
                                  await widget.state.addDeviceToGroup(_group.id, fp);
                                }
                              },
                        child: Text(
                          'Add Selected (${selectedFps.length})',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _confirmRemoveDevice(String fp, String deviceName) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: BesideColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: BesideColors.borderSubtle, width: 1),
        ),
        title: Text(
          'Remove $deviceName?',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: BesideColors.textPrimary,
          ),
        ),
        content: Text(
          '$deviceName will no longer receive messages or files sent to ${_group.name}.',
          style: TextStyle(fontSize: 13, color: BesideColors.textSecondary, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Cancel', style: TextStyle(color: BesideColors.textSecondary)),
          ),
          FilledButton(
            key: Key('confirm_remove_device_button_$fp'),
            style: FilledButton.styleFrom(backgroundColor: BesideColors.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      await widget.state.removeDeviceFromGroup(_group.id, fp);
    }
  }

  Future<void> _confirmDeleteGroup() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: BesideColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: BesideColors.borderSubtle, width: 1),
        ),
        title: Text(
          'Delete ${_group.name}?',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: BesideColors.danger,
          ),
        ),
        content: Text(
          'This device group will be removed across synced devices. Paired devices will remain paired.',
          style: TextStyle(fontSize: 13, color: BesideColors.textSecondary, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Cancel', style: TextStyle(color: BesideColors.textSecondary)),
          ),
          FilledButton(
            key: const Key('confirm_delete_group_button'),
            style: FilledButton.styleFrom(backgroundColor: BesideColors.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete Group', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      Navigator.of(context).pop();
      await widget.state.deleteDeviceGroup(_group.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final onlineCount = widget.state.getGroupOnlineCount(_group);
    final totalCount = _group.peerFingerprints.length;

    return SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Container(
            margin: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: BesideColors.surface,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: BesideColors.borderSubtle, width: 1),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.48),
                  blurRadius: 32,
                  offset: const Offset(0, 12),
                ),
              ],
            ),
            padding: const EdgeInsets.fromLTRB(22, 20, 22, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Group header row
                Row(
                  children: [
                    Container(
                      width: 46,
                      height: 46,
                      decoration: BoxDecoration(
                        color: BesideColors.surfaceRaised,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: BesideColors.borderSubtle,
                          width: 1,
                        ),
                      ),
                      child: Center(
                        child: Icon(Icons.groups_rounded, color: BesideColors.teal, size: 24),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  _group.name,
                                  style: TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w800,
                                    color: BesideColors.textPrimary,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              const SizedBox(width: 4),
                              IconButton(
                                key: const Key('group_rename_button'),
                                icon: Icon(Icons.edit_rounded, size: 17, color: BesideColors.textSecondary),
                                tooltip: 'Rename group',
                                visualDensity: VisualDensity.compact,
                                onPressed: _showRenameDialog,
                              ),
                            ],
                          ),
                          Text(
                            '$onlineCount of $totalCount devices online',
                            style: TextStyle(
                              fontSize: 12,
                              color: onlineCount > 0 ? BesideColors.teal : BesideColors.textMuted,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: Icon(Icons.close_rounded, color: BesideColors.textSecondary, size: 20),
                      style: IconButton.styleFrom(
                        backgroundColor: BesideColors.surfaceRaised,
                        padding: const EdgeInsets.all(6),
                        minimumSize: const Size(32, 32),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Divider(height: 1, color: BesideColors.borderSubtle),
                const SizedBox(height: 14),

                // Member list section header
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'GROUP DEVICES ($totalCount)',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.7,
                        color: BesideColors.textMuted,
                      ),
                    ),
                    OutlinedButton.icon(
                      key: const Key('group_add_device_button'),
                      icon: const Icon(Icons.add_rounded, size: 15),
                      label: const Text('Add Devices', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: BesideColors.teal,
                        backgroundColor: BesideColors.surfaceRaised,
                        visualDensity: VisualDensity.compact,
                        side: BorderSide(color: BesideColors.borderSubtle),
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      onPressed: _showAddDevicesModal,
                    ),
                  ],
                ),
                const SizedBox(height: 10),

                // Devices list
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.of(context).size.height * 0.34,
                  ),
                  child: _group.peerFingerprints.isEmpty
                      ? Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: BesideColors.surfaceRaised,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: BesideColors.borderSubtle),
                          ),
                          child: Text(
                            'No devices in this group. Tap Add Devices to add paired peers.',
                            style: TextStyle(fontSize: 12.5, color: BesideColors.textMuted),
                            textAlign: TextAlign.center,
                          ),
                        )
                      : ListView.separated(
                          shrinkWrap: true,
                          itemCount: _group.peerFingerprints.length,
                          separatorBuilder: (ctx, i) => const SizedBox(height: 8),
                          itemBuilder: (ctx, idx) {
                            final fp = _group.peerFingerprints[idx];
                            final peer = widget.state.resolvePeerCard(fp);
                            final isOnline = widget.state.discoveredPeers.any(
                              (d) => d.fingerprint.trim().toLowerCase() == fp.trim().toLowerCase(),
                            );

                            return Container(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                              decoration: BoxDecoration(
                                color: BesideColors.surfaceRaised,
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(color: BesideColors.borderSubtle),
                              ),
                              child: Row(
                                children: [
                                  BesideDeviceAvatar(
                                    category: peer.deviceType,
                                    fallbackName: peer.deviceName,
                                    size: 38,
                                    isOnline: isOnline,
                                    isTrusted: true,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          peer.deviceName,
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
                                          isOnline ? 'Online' : 'Offline',
                                          style: TextStyle(
                                            fontSize: 11.5,
                                            color: isOnline ? BesideColors.teal : BesideColors.textMuted,
                                            fontWeight: isOnline ? FontWeight.w600 : FontWeight.w400,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  IconButton(
                                    key: Key('group_remove_member_$fp'),
                                    icon: Icon(Icons.remove_circle_outline_rounded, size: 19, color: BesideColors.danger),
                                    tooltip: 'Remove device from group',
                                    visualDensity: VisualDensity.compact,
                                    onPressed: () => _confirmRemoveDevice(fp, peer.deviceName),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                ),
                const SizedBox(height: 16),

                // Delete group action
                SizedBox(
                  width: double.infinity,
                  height: 44,
                  child: OutlinedButton.icon(
                    key: const Key('group_delete_button'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: BesideColors.danger,
                      backgroundColor: BesideColors.dangerBg,
                      visualDensity: VisualDensity.standard,
                      side: BorderSide(color: BesideColors.danger.withValues(alpha: 0.45)),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    icon: Icon(Icons.delete_outline_rounded, size: 18, color: BesideColors.danger),
                    label: Text(
                      'Delete Group',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: BesideColors.danger,
                      ),
                    ),
                    onPressed: _confirmDeleteGroup,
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
