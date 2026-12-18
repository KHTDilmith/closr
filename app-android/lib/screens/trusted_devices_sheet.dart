import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../state/beside_state.dart';
import '../theme/beside_theme.dart';
import 'pro_upgrade_sheet.dart';

class TrustedDevicesSheet extends StatelessWidget {
  final BesideState state;
  final bool isInline;

  const TrustedDevicesSheet({
    super.key,
    required this.state,
    this.isInline = false,
  });

  static Future<void> show(BuildContext context, BesideState state) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => TrustedDevicesSheet(state: state),
    );
  }

  String _formatDate(int secs) {
    if (secs == 0) return 'Just now';
    final dt = DateTime.fromMillisecondsSinceEpoch(secs * 1000);
    return '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')} ${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
  }

  Future<void> _confirmDeleteAll(BuildContext context) async {
    final count = state.trustedPeers.length;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: BesideColors.surfaceRaised,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: BesideColors.borderSubtle),
        ),
        title: Row(
          children: [
            Icon(Icons.delete_sweep_rounded, color: BesideColors.danger, size: 24),
            const SizedBox(width: 10),
            Text(
              'Delete All Trusted Devices?',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: BesideColors.textPrimary,
              ),
            ),
          ],
        ),
        content: Text(
          'Are you sure you want to revoke trust for all $count paired devices? This will immediately terminate trust sessions and prevent automatic connections until devices are re-paired.',
          style: TextStyle(
            fontSize: 14,
            color: BesideColors.textSecondary,
            height: 1.4,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => safePopRoute(ctx, false),
            child: Text('Cancel', style: TextStyle(color: BesideColors.textSecondary)),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: BesideColors.danger,
              foregroundColor: Colors.white,
            ),
            onPressed: () => safePopRoute(ctx, true),
            child: const Text('Delete All', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );

    if (confirmed == true && context.mounted) {
      await state.revokeAllTrustedDevices();
      HapticFeedback.lightImpact();
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                Icon(Icons.check_circle_rounded, color: BesideColors.verified, size: 18),
                const SizedBox(width: 8),
                const Expanded(child: Text('All trusted devices have been deleted.')),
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
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final trusted = state.trustedPeers;
        final mediaQuery = MediaQuery.of(context);
        final bottomSafe = mediaQuery.padding.bottom;
        final bottomInsets = mediaQuery.viewInsets.bottom;

        if (isInline) {
          return Container(
            color: BesideColors.canvas,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: BesideColors.surfaceRaised,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: BesideColors.border, width: 1),
                        ),
                        child: Icon(
                          Icons.verified_user_rounded,
                          color: BesideColors.verified,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Trusted Devices (${trusted.length})',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 18,
                                color: BesideColors.textPrimary,
                              ),
                            ),
                            Text(
                              state.isPro
                                  ? 'Paired cryptographic identities (Unlimited Pro)'
                                  : 'Paired cryptographic identities (${trusted.length}/${BesideState.freeMaxTrustedDevices} Free limit)',
                              style: TextStyle(
                                fontSize: 12,
                                color: BesideColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (trusted.isNotEmpty) ...[
                        const SizedBox(width: 8),
                        OutlinedButton.icon(
                          onPressed: () => _confirmDeleteAll(context),
                          icon: Icon(Icons.delete_sweep_rounded, size: 16, color: BesideColors.danger),
                          label: Text(
                            'Delete All',
                            style: TextStyle(
                              color: BesideColors.danger,
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          style: OutlinedButton.styleFrom(
                            side: BorderSide(color: BesideColors.danger.withValues(alpha: 0.5), width: 1.2),
                            backgroundColor: BesideColors.dangerBg.withValues(alpha: 0.3),
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Text(
                    'Revoking trust takes effect immediately. Subsequent transfers will be blocked until re-paired.',
                    style: TextStyle(fontSize: 12, color: BesideColors.textSecondary),
                  ),
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: trusted.isEmpty
                      ? Padding(
                          padding: const EdgeInsets.symmetric(vertical: 40),
                          child: Center(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  Icons.devices_other_rounded,
                                  size: 48,
                                  color: BesideColors.textMuted.withValues(alpha: 0.4),
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  'No trusted devices yet',
                                  style: TextStyle(color: BesideColors.textSecondary, fontWeight: FontWeight.bold),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'Pair with a nearby device to establish trust',
                                  style: TextStyle(fontSize: 12, color: BesideColors.textMuted),
                                ),
                              ],
                            ),
                          ),
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                          itemCount: trusted.length,
                          separatorBuilder: (_, index) => const SizedBox(height: 10),
                          itemBuilder: (context, index) => _buildPeerTile(context, trusted[index]),
                        ),
                ),
              ],
            ),
          );
        }

        return Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 580,
              maxHeight: mediaQuery.size.height * 0.75,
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
                          color: BesideColors.textMuted.withValues(alpha: 0.4),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],
          const SizedBox(height: 16),

          // Title
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Row(
                  children: [
                    Icon(
                      Icons.verified_user_rounded,
                      color: BesideColors.verified,
                      size: 24,
                    ),
                    const SizedBox(width: 10),
                    Flexible(
                      child: Text(
                        'Trusted Devices (${trusted.length})',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                          color: BesideColors.textPrimary,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (!state.isPro) ...[
                      const SizedBox(width: 8),
                      TextButton(
                        onPressed: () => showProUpgradeSheet(
                          context,
                          state,
                          reason:
                              'Closr Free pairs up to 1 trusted device. Unlock Closr Pro for unlimited trusted devices.',
                        ),
                        child: Text(
                          'Unlock Unlimited (PRO)',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: BesideColors.coral,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (trusted.isNotEmpty) ...[
                OutlinedButton.icon(
                  onPressed: () => _confirmDeleteAll(context),
                  icon: Icon(Icons.delete_sweep_rounded, size: 15, color: BesideColors.danger),
                  label: Text(
                    'Delete All',
                    style: TextStyle(
                      color: BesideColors.danger,
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    side: BorderSide(color: BesideColors.danger.withValues(alpha: 0.5), width: 1.2),
                    backgroundColor: BesideColors.dangerBg.withValues(alpha: 0.3),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              IconButton(
                icon: Icon(Icons.close_rounded, color: BesideColors.textSecondary),
                onPressed: () => safePopRoute(context),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Revoking trust takes effect immediately. Subsequent transfers will be blocked until re-paired.',
            style: TextStyle(fontSize: 12, color: BesideColors.textSecondary),
          ),
          const SizedBox(height: 16),

          // List
          if (trusted.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 40),
              child: Center(
                child: Column(
                  children: [
                    Icon(
                      Icons.devices_other_rounded,
                      size: 48,
                      color: BesideColors.textMuted.withValues(alpha: 0.4),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'No trusted devices yet',
                      style: TextStyle(color: BesideColors.textSecondary, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Pair with a nearby device to establish trust',
                      style: TextStyle(fontSize: 12, color: BesideColors.textMuted),
                    ),
                  ],
                ),
              ),
            )
          else
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: trusted.length,
                separatorBuilder: (_, index) => const SizedBox(height: 10),
                itemBuilder: (context, index) => _buildPeerTile(context, trusted[index]),
              ),
            ),
        ],
      ),
    ),
  ),
);
      },
    );
  }

  Widget _buildPeerTile(BuildContext context, dynamic peer) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: BesideColors.surfaceInput,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: BesideColors.borderSubtle, width: 1),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: BesideColors.verifiedBg,
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.check_rounded,
              color: BesideColors.verified,
              size: 20,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  peer.deviceName,
                  style: TextStyle(fontWeight: FontWeight.bold, color: BesideColors.textPrimary),
                ),
                const SizedBox(height: 2),
                Text(
                  'FP: ${peer.fingerprint.substring(0, 16)}...',
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 11,
                    color: BesideColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Paired: ${_formatDate(peer.pairedAt.toInt())}',
                  style: TextStyle(
                    fontSize: 10,
                    color: BesideColors.textMuted,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Revoke Trust',
            icon: Icon(Icons.delete_outline_rounded, color: BesideColors.danger),
            onPressed: () async {
              final confirm = await showDialog<bool>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: const Text('Revoke Trust?'),
                  content: Text(
                    'Are you sure you want to revoke trust for "${peer.deviceName}"? This will immediately terminate existing sessions and prevent future transfers.',
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => safePopRoute(ctx, false),
                      child: Text('Cancel', style: TextStyle(color: BesideColors.textSecondary)),
                    ),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: BesideColors.danger,
                      ),
                      onPressed: () => safePopRoute(ctx, true),
                      child: const Text('Revoke'),
                    ),
                  ],
                ),
              );

              if (confirm == true) {
                await state.revokeDevice(peer.fingerprint);
              }
            },
          ),
        ],
      ),
    );
  }
}
