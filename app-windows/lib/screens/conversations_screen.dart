import 'package:flutter/material.dart';
import '../models/device_group.dart';
import '../src/rust/api/app_api.dart' as rust_api;
import '../state/beside_state.dart';
import '../theme/beside_theme.dart';
import '../theme/device_svgs.dart';
import 'chat_screen.dart';
import 'group_chat_screen.dart';
import 'pro_upgrade_sheet.dart';

class ConversationsScreen extends StatefulWidget {
  final BesideState state;

  const ConversationsScreen({super.key, required this.state});

  static Future<void> show(BuildContext context, BesideState state) {
    return Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ConversationsScreen(state: state),
      ),
    );
  }

  @override
  State<ConversationsScreen> createState() => _ConversationsScreenState();
}

class _ConversationsScreenState extends State<ConversationsScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    widget.state.addListener(_onStateUpdated);
  }

  @override
  void dispose() {
    widget.state.removeListener(_onStateUpdated);
    _searchController.dispose();
    super.dispose();
  }

  void _onStateUpdated() {
    if (mounted) setState(() {});
  }

  rust_api.DiscoveredPeerCard _resolvePeerCard(String fingerprint) {
    return widget.state.resolvePeerCard(fingerprint);
  }

  Future<void> _showCreateGroupModal(BuildContext context) async {
    if (!widget.state.isPro) {
      await showProUpgradeSheet(context, widget.state);
      return;
    }

    final nameController = TextEditingController();
    final allTrusted = widget.state.trustedPeers;
    final selectedFps = <String>{};

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final canSubmit = nameController.text.trim().isNotEmpty && selectedFps.isNotEmpty;
          return SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: Container(
                  margin: EdgeInsets.only(
                    left: 16,
                    right: 16,
                    top: 16,
                    bottom: MediaQuery.of(ctx).viewInsets.bottom + 16,
                  ),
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
                      // Header Row
                      Row(
                        children: [
                          Container(
                            width: 38,
                            height: 38,
                            decoration: BoxDecoration(
                              color: BesideColors.surfaceRaised,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: BesideColors.borderSubtle),
                            ),
                            child: Icon(
                              Icons.groups_rounded,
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
                                  'New Device Group',
                                  style: TextStyle(
                                    fontSize: 16.5,
                                    fontWeight: FontWeight.w800,
                                    color: BesideColors.textPrimary,
                                    letterSpacing: -0.3,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'Synced automatically across all member devices',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: BesideColors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            onPressed: () => Navigator.pop(ctx),
                            icon: Icon(
                              Icons.close_rounded,
                              color: BesideColors.textSecondary,
                              size: 20,
                            ),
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
                      const SizedBox(height: 16),
                      Text(
                        'GROUP NAME',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.7,
                          color: BesideColors.textMuted,
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        key: const Key('create_group_name_input'),
                        controller: nameController,
                        autofocus: false,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: BesideColors.textPrimary,
                        ),
                        decoration: InputDecoration(
                          hintText: 'e.g. Work Devices, Home Lab, Studio',
                          hintStyle: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w400,
                            color: BesideColors.textMuted,
                          ),
                          prefixIcon: Icon(
                            Icons.label_outline_rounded,
                            size: 18,
                            color: BesideColors.textSecondary,
                          ),
                          filled: true,
                          fillColor: BesideColors.surfaceRaised,
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide(color: BesideColors.borderSubtle),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide(color: BesideColors.borderSubtle),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide(color: BesideColors.textSecondary, width: 1.2),
                          ),
                        ),
                        onChanged: (_) => setSheetState(() {}),
                      ),
                      const SizedBox(height: 18),
                      Row(
                        children: [
                          Text(
                            'SELECT PAIRED DEVICES',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.7,
                              color: BesideColors.textMuted,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: BesideColors.surfaceRaised,
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: selectedFps.isNotEmpty
                                    ? BesideColors.border
                                    : BesideColors.borderSubtle,
                              ),
                            ),
                            child: Text(
                              '${selectedFps.length} selected',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: selectedFps.isNotEmpty
                                    ? BesideColors.textPrimary
                                    : BesideColors.textMuted,
                              ),
                            ),
                          ),
                          const Spacer(),
                          if (allTrusted.length > 1)
                            InkWell(
                              borderRadius: BorderRadius.circular(8),
                              onTap: () {
                                setSheetState(() {
                                  if (selectedFps.length == allTrusted.length) {
                                    selectedFps.clear();
                                  } else {
                                    for (final p in allTrusted) {
                                      selectedFps.add(p.fingerprint.trim().toLowerCase());
                                    }
                                  }
                                });
                              },
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                                child: Text(
                                  selectedFps.length == allTrusted.length
                                      ? 'Clear All'
                                      : 'Select All',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: BesideColors.textPrimary,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      if (allTrusted.isEmpty)
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: BesideColors.surfaceRaised,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: BesideColors.borderSubtle),
                          ),
                          child: Row(
                            children: [
                              Icon(Icons.devices_other_rounded, color: BesideColors.textMuted, size: 20),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  'No paired devices available yet. Pair with nearby devices on the Home screen first.',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: BesideColors.textSecondary,
                                    height: 1.35,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        )
                      else
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxHeight: MediaQuery.of(ctx).size.height * 0.36,
                          ),
                          child: ListView.separated(
                            shrinkWrap: true,
                            itemCount: allTrusted.length,
                            separatorBuilder: (_, _) => const SizedBox(height: 8),
                            itemBuilder: (ctx, idx) {
                              final peer = allTrusted[idx];
                              final normFp = peer.fingerprint.trim().toLowerCase();
                              final isSelected = selectedFps.contains(normFp);
                              final resolvedCard = _resolvePeerCard(normFp);
                              final isOnline = widget.state.discoveredPeers.any(
                                (d) => d.fingerprint.trim().toLowerCase() == normFp,
                              );

                              return Material(
                                color: isSelected
                                    ? BesideColors.hoverFill
                                    : BesideColors.surfaceRaised,
                                borderRadius: BorderRadius.circular(14),
                                child: InkWell(
                                  key: Key('create_group_peer_checkbox_$normFp'),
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
                                        color: isSelected
                                            ? BesideColors.accent.withValues(alpha: 0.45)
                                            : BesideColors.borderSubtle,
                                        width: 1.0,
                                      ),
                                    ),
                                    child: Row(
                                      children: [
                                        BesideDeviceAvatar(
                                          category: resolvedCard.deviceType,
                                          fallbackName: peer.deviceName,
                                          size: 40,
                                          isOnline: isOnline,
                                          isTrusted: true,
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
                                                      peer.deviceName,
                                                      style: TextStyle(
                                                        fontSize: 13.5,
                                                        fontWeight: FontWeight.w700,
                                                        color: BesideColors.textPrimary,
                                                      ),
                                                      maxLines: 1,
                                                      overflow: TextOverflow.ellipsis,
                                                    ),
                                                  ),
                                                  const SizedBox(width: 5),
                                                  Icon(
                                                    Icons.verified_rounded,
                                                    size: 13.5,
                                                    color: BesideColors.teal,
                                                  ),
                                                ],
                                              ),
                                              const SizedBox(height: 2),
                                              Text(
                                                isOnline
                                                    ? 'Online on local Wi-Fi'
                                                    : 'Offline · Syncs when online',
                                                style: TextStyle(
                                                  fontSize: 11.5,
                                                  color: isOnline
                                                      ? BesideColors.teal
                                                      : BesideColors.textMuted,
                                                  fontWeight: isOnline
                                                      ? FontWeight.w600
                                                      : FontWeight.w400,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 10),
                                        AnimatedContainer(
                                          duration: const Duration(milliseconds: 140),
                                          width: 22,
                                          height: 22,
                                          decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            color: isSelected
                                                ? BesideColors.textPrimary
                                                : Colors.transparent,
                                            border: Border.all(
                                              color: isSelected
                                                  ? BesideColors.textPrimary
                                                  : BesideColors.textSecondary,
                                              width: 1.8,
                                            ),
                                          ),
                                          child: isSelected
                                              ? Icon(
                                                  Icons.check_rounded,
                                                  size: 14,
                                                  color: BesideColors.buttonPrimaryForeground,
                                                )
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
                      const SizedBox(height: 18),
                      SizedBox(
                        width: double.infinity,
                        height: 46,
                        child: FilledButton.icon(
                          key: const Key('create_group_submit_button'),
                          style: FilledButton.styleFrom(
                            backgroundColor: BesideColors.buttonPrimary,
                            foregroundColor: BesideColors.buttonPrimaryForeground,
                            disabledBackgroundColor: BesideColors.surfaceRaised,
                            disabledForegroundColor: BesideColors.textMuted,
                            visualDensity: VisualDensity.standard,
                            padding: const EdgeInsets.symmetric(horizontal: 18),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                              side: BorderSide(
                                color: canSubmit
                                    ? BesideColors.buttonPrimary
                                    : BesideColors.borderSubtle,
                              ),
                            ),
                          ),
                          onPressed: !canSubmit
                              ? null
                              : () async {
                                  Navigator.pop(ctx);
                                  final groupName = nameController.text.trim();
                                  await widget.state.createDeviceGroup(
                                    name: groupName,
                                    peerFingerprints: selectedFps.toList(),
                                  );
                                  final createdGroup = widget.state.deviceGroups.firstWhere(
                                    (g) => g.name == groupName,
                                    orElse: () => widget.state.deviceGroups.last,
                                  );
                                  if (!mounted) return;
                                  GroupChatScreen.show(this.context, widget.state, createdGroup);
                                },
                          icon: const Icon(Icons.groups_rounded, size: 18),
                          label: const Text(
                            'Create Group & Open Chat',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final query = _searchQuery.trim().toLowerCase();

    // Filter Device Groups
    final filteredGroups = state.deviceGroups.where((g) {
      if (query.isEmpty) return true;
      final nameMatch = g.name.toLowerCase().contains(query);
      final lastMsg = state.getLastMessageForGroup(g.id);
      final msgMatch = lastMsg?.text?.toLowerCase().contains(query) ?? false;
      final fileMatch = lastMsg?.fileName?.toLowerCase().contains(query) ?? false;
      return nameMatch || msgMatch || fileMatch;
    }).toList();

    // Direct conversations with peers (excluding group IDs)
    final convFps = state.conversationFingerprints.where((fp) => !fp.startsWith('grp-')).toList();
    final allFps = <String>{...convFps};
    for (final peer in state.discoveredPeers) {
      final norm = peer.fingerprint.trim().toLowerCase();
      if (norm.isNotEmpty && !norm.startsWith('grp-')) {
        allFps.add(norm);
      }
    }

    final filteredFps = allFps.where((fp) {
      if (query.isEmpty) return true;
      final peer = _resolvePeerCard(fp);
      final nameMatch = peer.deviceName.toLowerCase().contains(query);
      final lastMsg = state.getLastMessageForPeer(fp);
      final msgMatch = lastMsg?.text?.toLowerCase().contains(query) ?? false;
      final fileMatch = lastMsg?.fileName?.toLowerCase().contains(query) ?? false;
      return nameMatch || msgMatch || fileMatch;
    }).toList();

    filteredFps.sort((a, b) {
      final lastA = state.getLastMessageForPeer(a)?.timestamp ?? DateTime.fromMillisecondsSinceEpoch(0);
      final lastB = state.getLastMessageForPeer(b)?.timestamp ?? DateTime.fromMillisecondsSinceEpoch(0);
      return lastB.compareTo(lastA);
    });

    final hasAnyContent = filteredGroups.isNotEmpty || filteredFps.isNotEmpty;

    return Scaffold(
      backgroundColor: BesideColors.canvas,
      appBar: AppBar(
        backgroundColor: BesideColors.canvas,
        elevation: 0,
        title: Text(
          'Chats & Messages',
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: BesideColors.textPrimary,
          ),
        ),
        leading: IconButton(
          icon: Icon(Icons.arrow_back_rounded, color: BesideColors.textPrimary),
          tooltip: 'Back',
          onPressed: () => Navigator.of(context).pop(),
        ),
        actions: [
          IconButton(
            key: const Key('conversations_new_group_button'),
            icon: Icon(Icons.group_add_rounded, color: BesideColors.teal),
            tooltip: 'New Group',
            onPressed: () => _showCreateGroupModal(context),
          ),
          if (convFps.isNotEmpty)
            IconButton(
              key: const Key('conversations_clear_all_button'),
              icon: Icon(Icons.delete_sweep_rounded, color: BesideColors.textSecondary),
              tooltip: 'Clear all chats',
              onPressed: _confirmClearAllChats,
            ),
          const SizedBox(width: 4),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            // Search field
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Container(
                decoration: BoxDecoration(
                  color: BesideColors.surfaceRaised,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: BesideColors.border, width: 1),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  children: [
                    Icon(Icons.search_rounded, size: 18, color: BesideColors.textSecondary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _searchController,
                        style: TextStyle(fontSize: 13, color: BesideColors.textPrimary),
                        decoration: BesideStyles.borderlessInputDecoration(
                          hintText: 'Search chats & groups...',
                          hintStyle: TextStyle(fontSize: 13, color: BesideColors.textMuted),
                          contentPadding: const EdgeInsets.symmetric(vertical: 10),
                        ),
                        onChanged: (val) => setState(() => _searchQuery = val),
                      ),
                    ),
                    if (_searchQuery.isNotEmpty)
                      IconButton(
                        icon: const Icon(Icons.close_rounded, size: 16),
                        color: BesideColors.textMuted,
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _searchQuery = '');
                        },
                      ),
                  ],
                ),
              ),
            ),

            Expanded(
              child: !hasAnyContent
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(32),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.forum_outlined, size: 48, color: BesideColors.textMuted),
                            const SizedBox(height: 12),
                            Text(
                              'No conversations found',
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                                color: BesideColors.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Tap New Group or select a nearby device to start chatting.',
                              style: TextStyle(fontSize: 12, color: BesideColors.textSecondary),
                              textAlign: TextAlign.center,
                            ),
                          ],
                        ),
                      ),
                    )
                  : ListView(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      children: [
                        // Device Groups section
                        if (filteredGroups.isNotEmpty) ...[
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  'DEVICE GROUPS (${filteredGroups.length})',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 0.5,
                                    color: BesideColors.textSecondary,
                                  ),
                                ),
                                TextButton.icon(
                                  icon: const Icon(Icons.add_rounded, size: 15),
                                  label: const Text('New Group', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold)),
                                  style: TextButton.styleFrom(
                                    foregroundColor: BesideColors.teal,
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                  ),
                                  onPressed: () => _showCreateGroupModal(context),
                                ),
                              ],
                            ),
                          ),
                          ...filteredGroups.map((group) => _buildGroupTile(group)),
                          if (filteredFps.isNotEmpty)
                            Divider(color: BesideColors.border, height: 24, thickness: 1),
                        ],

                        // Direct 1:1 Chats section
                        if (filteredFps.isNotEmpty) ...[
                          if (filteredGroups.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                              child: Text(
                                'DIRECT MESSAGES (${filteredFps.length})',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 0.5,
                                  color: BesideColors.textSecondary,
                                ),
                              ),
                            ),
                          ...filteredFps.map((fp) => _buildPeerTile(fp)),
                        ],
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGroupTile(DeviceGroup group) {
    final state = widget.state;
    final lastMsg = state.getLastMessageForGroup(group.id);
    final unreadCount = state.unreadCountForPeer(group.id);
    final onlineCount = state.getGroupOnlineCount(group);
    final totalCount = group.peerFingerprints.length;

    return ListTile(
      key: Key('conversation_group_item_${group.id}'),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      leading: Stack(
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
              child: Icon(
                Icons.groups_rounded,
                color: BesideColors.textPrimary,
                size: 24,
              ),
            ),
          ),
          if (onlineCount > 0)
            Positioned(
              right: 0,
              bottom: 0,
              child: Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(
                  color: BesideColors.teal,
                  shape: BoxShape.circle,
                  border: Border.all(color: BesideColors.canvas, width: 2),
                ),
              ),
            ),
        ],
      ),
      title: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    group.name,
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: unreadCount > 0 ? FontWeight.w700 : FontWeight.w600,
                      color: BesideColors.textPrimary,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: BesideColors.surfaceRaised,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(
                      color: BesideColors.borderSubtle,
                      width: 1,
                    ),
                  ),
                  child: Text(
                    '$onlineCount/$totalCount online',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: onlineCount > 0 ? BesideColors.textPrimary : BesideColors.textMuted,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (lastMsg != null)
            Text(
              _formatTime(lastMsg.timestamp),
              style: TextStyle(
                fontSize: 11,
                color: unreadCount > 0 ? BesideColors.accent : BesideColors.textMuted,
                fontWeight: unreadCount > 0 ? FontWeight.w700 : FontWeight.w400,
              ),
            ),
        ],
      ),
      subtitle: Row(
        children: [
          Expanded(
            child: Text(
              lastMsg != null
                  ? (lastMsg.isOutgoing ? 'You: ${lastMsg.previewText}' : '${lastMsg.senderName}: ${lastMsg.previewText}')
                  : '$totalCount devices · Tap to chat',
              style: TextStyle(
                fontSize: 12.5,
                color: unreadCount > 0 ? BesideColors.textPrimary : BesideColors.textSecondary,
                fontWeight: unreadCount > 0 ? FontWeight.w600 : FontWeight.w400,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (unreadCount > 0)
            Container(
              margin: const EdgeInsets.only(left: 6),
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: BesideColors.accent,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                '$unreadCount',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: BesideColors.accentForeground,
                ),
              ),
            ),
        ],
      ),
      onTap: () {
        GroupChatScreen.show(context, widget.state, group);
      },
    );
  }

  Widget _buildPeerTile(String fp) {
    final state = widget.state;
    final peer = _resolvePeerCard(fp);
    final lastMsg = state.getLastMessageForPeer(fp);
    final unreadCount = state.unreadCountForPeer(fp);
    final isOnline = state.discoveredPeers.any(
      (p) => p.fingerprint.trim().toLowerCase() == fp,
    );

    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      leading: BesideDeviceAvatar(
        category: peer.deviceType,
        fallbackName: peer.deviceName,
        size: 46,
        isOnline: isOnline,
        isTrusted: peer.isTrusted,
      ),
      title: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Text(
              peer.deviceName,
              style: TextStyle(
                fontSize: 14.5,
                fontWeight: unreadCount > 0 ? FontWeight.w700 : FontWeight.w600,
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
                fontSize: 11,
                color: unreadCount > 0 ? BesideColors.accent : BesideColors.textMuted,
                fontWeight: unreadCount > 0 ? FontWeight.w700 : FontWeight.w400,
              ),
            ),
        ],
      ),
      subtitle: Row(
        children: [
          Expanded(
            child: Text(
              lastMsg != null
                  ? lastMsg.previewText
                  : (isOnline ? 'Online • Ready to chat' : 'Offline'),
              style: TextStyle(
                fontSize: 12.5,
                color: unreadCount > 0 ? BesideColors.textPrimary : BesideColors.textSecondary,
                fontWeight: unreadCount > 0 ? FontWeight.w600 : FontWeight.w400,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (unreadCount > 0)
            Container(
              margin: const EdgeInsets.only(left: 6),
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: BesideColors.accent,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                '$unreadCount',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: BesideColors.accentForeground,
                ),
              ),
            ),
        ],
      ),
      trailing: lastMsg != null
          ? IconButton(
              key: Key('conversation_delete_button_$fp'),
              icon: Icon(
                Icons.delete_outline_rounded,
                size: 20,
                color: BesideColors.textMuted,
              ),
              tooltip: 'Delete chat',
              onPressed: () => _confirmClearChatForPeer(peer),
            )
          : null,
      onTap: () {
        ChatScreen.show(context, widget.state, peer);
      },
    );
  }

  Future<void> _confirmClearChatForPeer(rust_api.DiscoveredPeerCard peer) async {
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

  Future<void> _confirmClearAllChats() async {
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

  String _formatTime(DateTime time) {
    final now = DateTime.now();
    if (now.difference(time).inDays == 0 && now.day == time.day) {
      return '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
    }
    if (now.difference(time).inDays < 7) {
      const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
      return days[time.weekday - 1];
    }
    return '${time.month}/${time.day}';
  }
}
