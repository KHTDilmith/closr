import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../platform/platform_service.dart';
import '../state/beside_state.dart';
import '../theme/beside_theme.dart';
import '../constants.dart';
import '../version.dart';
import '../widgets/closr_logo.dart';
import 'pro_upgrade_sheet.dart';
import 'release_notes_sheet.dart';
import 'update_dialog.dart';

class SettingsSheet extends StatefulWidget {
  final BesideState state;
  final int initialTab;
  final bool isInline;

  const SettingsSheet({
    super.key,
    required this.state,
    this.initialTab = 0,
    this.isInline = false,
  });

  static Future<void> show(
    BuildContext context,
    BesideState state, {
    int initialTab = 0,
  }) {
    return showModalBottomSheet(
      context: context,
      isDismissible: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => SettingsSheet(state: state, initialTab: initialTab),
    );
  }

  @override
  State<SettingsSheet> createState() => _SettingsSheetState();
}

class _SettingsSheetState extends State<SettingsSheet> {
  late int _selectedTab;
  late TextEditingController _nameController;
  late TextEditingController _dirController;
  late String _selectedType;
  bool _isSavingName = false;
  bool _isSyncingLicense = false;

  final List<String> _tabs = [
    'Profile',
    'Transfers',
    'Trusted Devices',
    'About & Support',
  ];

  @override
  void initState() {
    super.initState();
    _selectedTab = widget.initialTab;
    _nameController = TextEditingController(
      text: widget.state.customDeviceName ??
          widget.state.deviceInfo?.deviceName ??
          'Closr Device',
    );
    _dirController = TextEditingController(
      text: widget.state.saveDirectory ?? '',
    );
    _selectedType = widget.state.deviceType;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _dirController.dispose();
    super.dispose();
  }

  Future<void> _saveProfile() async {
    final name = _nameController.text.trim();
    if (name.isEmpty) return;

    setState(() => _isSavingName = true);
    try {
      await widget.state
          .updateDeviceProfile(
            name: name,
            type: _selectedType,
          )
          .timeout(const Duration(seconds: 3));
    } catch (e) {
      debugPrint('Error updating profile: $e');
    } finally {
      if (mounted) {
        setState(() => _isSavingName = false);
      }
    }

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Device profile updated: "$name" ($_selectedType)'),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  void _saveDirectory() {
    final text = _dirController.text.trim();
    if (text.isNotEmpty) {
      widget.state.setSaveDirectory(text);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Save location updated to: $text'),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  Future<void> _confirmRevokeAll() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: BesideColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: BesideColors.danger, width: 1.5),
        ),
        title: Row(
          children: [
            Icon(Icons.warning_amber_rounded, color: BesideColors.danger),
            SizedBox(width: 8),
            Text(
              'Revoke All Devices?',
              style: TextStyle(
                color: BesideColors.textPrimary,
                fontWeight: FontWeight.bold,
                fontSize: 16,
              ),
            ),
          ],
        ),
        content: Text(
          'This will permanently remove all paired devices from your local TrustStore. Future transfers from these devices will require manual approval.',
          style: TextStyle(color: BesideColors.textSecondary, fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => safePopRoute(ctx, false),
            child: Text('Cancel', style: TextStyle(color: BesideColors.textSecondary)),
          ),
          FilledButton(
            onPressed: () => safePopRoute(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: BesideColors.danger),
            child: Text('Revoke All', style: TextStyle(color: BesideColors.accentForeground, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      await widget.state.revokeAllTrustedDevices();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('All trusted devices have been revoked.'),
            duration: Duration(seconds: 2),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final mediaQuery = MediaQuery.of(context);

    return ListenableBuilder(
      listenable: widget.state,
      builder: (context, _) {
        if (widget.isInline) {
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
                          Icons.settings_rounded,
                          color: BesideColors.textPrimary,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Settings & Preferences',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 18,
                              color: BesideColors.textPrimary,
                            ),
                          ),
                          Text(
                            'Configure device profile, storage, and security',
                            style: TextStyle(
                              fontSize: 11,
                              color: BesideColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                // Tabs
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: List.generate(_tabs.length, (index) {
                        final isSelected = _selectedTab == index;
                        String label = _tabs[index];
                        if (index == 2) {
                          label = 'Trusted (${widget.state.trustedPeers.length})';
                        }
                        return Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(20),
                            onTap: () => setState(() => _selectedTab = index),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 180),
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                              decoration: BoxDecoration(
                                color: isSelected
                                    ? BesideColors.selectedItem
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(
                                  color: isSelected
                                      ? BesideColors.selectedItemBorder
                                      : BesideColors.border,
                                  width: 1,
                                ),
                              ),
                              child: Text(
                                label,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                                  color: isSelected
                                      ? BesideColors.selectedItemText
                                      : BesideColors.textSecondary,
                                ),
                              ),
                            ),
                          ),
                        );
                      }),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Divider(height: 1, color: BesideColors.border),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.only(bottom: 24),
                    child: _buildTabContent(),
                  ),
                ),
              ],
            ),
          );
        }

        return Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 680,
              maxHeight: mediaQuery.size.height * 0.90,
            ),
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 24, vertical: 36),
              padding: const EdgeInsets.all(24),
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
              // Header Row
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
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
                            Icons.settings_rounded,
                            color: BesideColors.textPrimary,
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Flexible(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Settings & Preferences',
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 16,
                                  color: BesideColors.textPrimary,
                                ),
                              ),
                              Text(
                                'Configure device profile, storage, and security',
                                overflow: TextOverflow.ellipsis,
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
                  ),
                  IconButton(
                    icon: Icon(Icons.close_rounded, color: BesideColors.textSecondary, size: 20),
                    onPressed: () => safePopRoute(context),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // Segmented Tab Selector
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: List.generate(_tabs.length, (index) {
                    final isSelected = _selectedTab == index;
                    String label = _tabs[index];
                    if (index == 2) {
                      label = 'Trusted (${widget.state.trustedPeers.length})';
                    }
                    return Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(20),
                        onTap: () => setState(() => _selectedTab = index),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                          decoration: BoxDecoration(
                            color: isSelected
                                ? BesideColors.selectedItem
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                              color: isSelected
                                  ? BesideColors.selectedItemBorder
                                  : BesideColors.border,
                              width: 1,
                            ),
                          ),
                          child: Text(
                            label,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                              color: isSelected
                                  ? BesideColors.selectedItemText
                                  : BesideColors.textSecondary,
                            ),
                          ),
                        ),
                      ),
                    );
                  }),
                ),
              ),
              const SizedBox(height: 16),
              Divider(height: 1, color: BesideColors.border),
              const SizedBox(height: 16),

              // Scrollable Tab Content
              Flexible(
                child: SingleChildScrollView(
                  child: _buildTabContent(),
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

  Widget _buildTabContent() {
    switch (_selectedTab) {
      case 0:
        return _buildProfileTab();
      case 1:
        return _buildTransfersTab();
      case 2:
        return _buildTrustedDevicesTab();
      case 3:
        return _buildAboutTab();
      default:
        return const SizedBox.shrink();
    }
  }

  Widget _buildProBadge() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: BesideColors.coralSubtle,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: BesideColors.coral.withValues(alpha: 0.45),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.lock_rounded, size: 10, color: BesideColors.coral),
          const SizedBox(width: 3),
          Text(
            'PRO',
            style: TextStyle(
              fontSize: 9,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.6,
              color: BesideColors.coral,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _handleSyncLicense() async {
    if (_isSyncingLicense) return;
    setState(() => _isSyncingLicense = true);
    try {
      final result = await widget.state.checkLicenseWithServer();
      if (!mounted) return;
      final isStore = widget.state.isStoreDistribution;
      switch (result) {
        case LicenseSyncResult.valid:
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Row(
                children: [
                  Icon(Icons.check_circle_rounded, color: BesideColors.emerald, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      isStore
                          ? 'Closr Pro entitlement verified with Microsoft Store.'
                          : 'Closr Pro license verified and active.',
                    ),
                  ),
                ],
              ),
              duration: const Duration(seconds: 3),
              behavior: SnackBarBehavior.floating,
            ),
          );
          break;
        case LicenseSyncResult.deactivated:
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Row(
                children: [
                  Icon(Icons.info_outline_rounded, color: BesideColors.coral, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      isStore
                          ? 'No Closr Pro entitlement found for this Microsoft account. Reverted to Free edition.'
                          : 'This device was deactivated from the device manager. Reverted to Free edition.',
                    ),
                  ),
                ],
              ),
              backgroundColor: BesideColors.surfaceRaised,
              duration: const Duration(seconds: 5),
              behavior: SnackBarBehavior.floating,
            ),
          );
          break;
        case LicenseSyncResult.networkError:
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Row(
                children: [
                  Icon(Icons.cloud_off_rounded, color: BesideColors.amber, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      isStore
                          ? 'Microsoft Store is offline. Your active Pro entitlement remains enabled.'
                          : 'Could not reach license server. Offline Pro certificate remains valid.',
                    ),
                  ),
                ],
              ),
              duration: const Duration(seconds: 3),
              behavior: SnackBarBehavior.floating,
            ),
          );
          break;
        case LicenseSyncResult.offlineCertOnly:
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Offline license certificate is active.'),
              duration: Duration(seconds: 3),
              behavior: SnackBarBehavior.floating,
            ),
          );
          break;
      }
    } finally {
      if (mounted) {
        setState(() => _isSyncingLicense = false);
      }
    }
  }

  Widget _buildLicenseBannerCard() {
    final isPro = widget.state.isPro;
    final licenseId = widget.state.proLicenseId;
    final maskedId = (licenseId != null && licenseId.length > 8)
        ? '${licenseId.substring(0, 4)}••••${licenseId.substring(licenseId.length - 4)}'
        : (licenseId ?? 'Active');

    return Container(
      margin: const EdgeInsets.only(bottom: 18),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: BesideColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isPro
              ? BesideColors.emerald.withValues(alpha: 0.35)
              : BesideColors.coral.withValues(alpha: 0.35),
          width: 1,
        ),
        boxShadow: BesideColors.cardShadow,
      ),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: isPro
                  ? BesideColors.emerald.withValues(alpha: 0.15)
                  : BesideColors.coralSubtle,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              isPro ? Icons.verified_rounded : Icons.workspace_premium_rounded,
              color: isPro ? BesideColors.emerald : BesideColors.coral,
              size: 19,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  isPro
                      ? 'Closr Pro Unlocked'
                      : 'Closr Free Edition',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                    color: BesideColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  isPro
                      ? (widget.state.isStoreDistribution
                          ? 'Unlimited transfers · Microsoft Store (Windows)'
                          : 'Unlimited transfers · ID: $maskedId')
                      : '1 MB max send · 1 file/batch · 40-char text',
                  style: TextStyle(
                    fontSize: 11,
                    color: BesideColors.textSecondary,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (isPro) ...[
                OutlinedButton.icon(
                  key: const Key('settings_sync_license_button'),
                  onPressed: _isSyncingLicense ? null : _handleSyncLicense,
                  icon: _isSyncingLicense
                      ? const SizedBox(
                          width: 12,
                          height: 12,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.sync_rounded, size: 13),
                  label: const Text(
                    'Check Status',
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
                  ),
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    foregroundColor: BesideColors.emerald,
                    side: BorderSide(
                      color: BesideColors.emerald.withValues(alpha: 0.45),
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                  ),
                ),
                const SizedBox(width: 6),
              ],
              FilledButton(
                key: const Key('settings_pro_upgrade_button'),
                onPressed: () => showProUpgradeSheet(context, widget.state),
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  backgroundColor:
                      isPro ? BesideColors.surfaceRaised : BesideColors.coral,
                  foregroundColor:
                      isPro ? BesideColors.textPrimary : BesideColors.accentForeground,
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                ),
                child: Text(
                  isPro ? 'License' : 'Unlock Pro',
                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ==========================================
  // TAB 1: DEVICE PROFILE & IDENTITY
  // ==========================================
  Widget _buildProfileTab() {
    final devInfo = widget.state.deviceInfo;
    final fingerprint = devInfo?.fingerprint ?? '';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildLicenseBannerCard(),
        Text(
          'DEVICE PROFILE',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.bold,
            letterSpacing: 0.9,
            color: BesideColors.textMuted,
          ),
        ),
        const SizedBox(height: 10),

        // Device Name Input Card
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: BesideColors.surfaceInput,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: BesideColors.borderSubtle, width: 1),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Broadcast Name',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: BesideColors.textPrimary),
              ),
              const SizedBox(height: 4),
              Text(
                'This name is visible to other devices on the same Wi-Fi network.',
                style: TextStyle(fontSize: 11, color: BesideColors.textSecondary),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _nameController,
                      style: TextStyle(fontSize: 14, color: BesideColors.textPrimary, fontWeight: FontWeight.w500),
                      decoration: const InputDecoration(
                        isDense: true,
                        contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        border: OutlineInputBorder(),
                        hintText: 'e.g. My Laptop, Living Room PC',
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  FilledButton(
                    onPressed: _isSavingName ? null : _saveProfile,
                    style: FilledButton.styleFrom(
                      backgroundColor: BesideColors.buttonPrimary,
                      foregroundColor: BesideColors.buttonPrimaryForeground,
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(BesideStyles.buttonRadius)),
                    ),
                    child: _isSavingName
                        ? SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2, color: BesideColors.accentForeground),
                          )
                        : const Text('Save'),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // Device Type Selector
        Text(
          'DEVICE TYPE',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.bold,
            letterSpacing: 0.9,
            color: BesideColors.textMuted,
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            _buildTypeCard('desktop', 'Desktop', Icons.desktop_windows_rounded),
            const SizedBox(width: 8),
            _buildTypeCard('laptop', 'Laptop', Icons.laptop_chromebook_rounded),
            const SizedBox(width: 8),
            _buildTypeCard('phone', 'Phone', Icons.phone_android_rounded),
            const SizedBox(width: 8),
            _buildTypeCard('tablet', 'Tablet', Icons.tablet_android_rounded),
          ],
        ),
        const SizedBox(height: 18),

        // Theme & Appearance
        Text(
          'APPEARANCE & THEME',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.bold,
            letterSpacing: 0.9,
            color: BesideColors.textMuted,
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            _buildThemeOptionCard(ThemeMode.dark, 'Dark Ash', Icons.dark_mode_outlined),
            const SizedBox(width: 8),
            _buildThemeOptionCard(ThemeMode.light, 'Light Alabaster', Icons.light_mode_outlined),
            const SizedBox(width: 8),
            _buildThemeOptionCard(ThemeMode.system, 'System Match', Icons.brightness_auto_outlined),
          ],
        ),
        const SizedBox(height: 20),

        // Cryptographic Fingerprint
        Text(
          'CRYPTOGRAPHIC IDENTITY (SPKI)',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.bold,
            letterSpacing: 0.9,
            color: BesideColors.textMuted,
          ),
        ),
        const SizedBox(height: 10),
        Container(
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
                children: [
                  Icon(Icons.fingerprint_rounded, size: 16, color: BesideColors.verified),
                  const SizedBox(width: 8),
                  Text(
                    'SHA-256 Public Key Pinning',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: BesideColors.verified.withValues(alpha: 0.9),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              SelectableText(
                fingerprint.isNotEmpty ? fingerprint : 'Generating identity...',
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 11,
                  height: 1.4,
                  color: BesideColors.textSecondary,
                ),
              ),
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: fingerprint.isNotEmpty
                      ? () {
                          Clipboard.setData(ClipboardData(text: fingerprint));
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('SPKI Fingerprint copied to clipboard'),
                              duration: Duration(seconds: 2),
                            ),
                          );
                        }
                      : null,
                  icon: const Icon(Icons.copy_rounded, size: 13),
                  label: const Text('Copy Fingerprint', style: TextStyle(fontSize: 12)),
                  style: TextButton.styleFrom(
                    foregroundColor: BesideColors.textPrimary,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        _buildUpdatesSection(),
      ],
    );
  }

  Widget _buildTypeCard(String typeKey, String label, IconData icon) {
    final isSelected = _selectedType.toLowerCase() == typeKey.toLowerCase();

    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () {
          setState(() => _selectedType = typeKey);
          _saveProfile();
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: BoxDecoration(
            color: isSelected ? BesideColors.surfaceRaised : BesideColors.surfaceInput,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isSelected ? BesideColors.verified : BesideColors.borderSubtle,
              width: isSelected ? 1.5 : 1.0,
            ),
          ),
          child: Column(
            children: [
              Icon(
                icon,
                size: 22,
                color: isSelected ? BesideColors.textPrimary : BesideColors.textSecondary,
              ),
              const SizedBox(height: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                  color: isSelected ? BesideColors.textPrimary : BesideColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildThemeOptionCard(ThemeMode mode, String label, IconData icon) {
    final isSelected = widget.state.themeMode == mode;
    final isLocked = !widget.state.isPro && mode != ThemeMode.dark;

    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () async {
          if (isLocked) {
            await showProUpgradeSheet(
              context,
              widget.state,
              reason:
                  'Custom themes ($label) require Closr Pro.',
            );
            return;
          }
          await widget.state.setThemeMode(mode);
          setState(() {});
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: BoxDecoration(
            color: isSelected ? BesideColors.surfaceRaised : BesideColors.surfaceInput,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isSelected ? BesideColors.verified : BesideColors.borderSubtle,
              width: isSelected ? 1.5 : 1.0,
            ),
          ),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    icon,
                    size: 20,
                    color: isSelected ? BesideColors.textPrimary : BesideColors.textSecondary,
                  ),
                  if (isLocked) ...[
                    const SizedBox(width: 4),
                    _buildProBadge(),
                  ],
                ],
              ),
              const SizedBox(height: 6),
              Text(
                label,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                  color: isSelected ? BesideColors.textPrimary : BesideColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ==========================================
  // TAB 2: TRANSFERS & STORAGE
  // ==========================================
  Widget _buildTransfersTab() {
    final isPro = widget.state.isPro;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildLicenseBannerCard(),
        Text(
          'STORAGE DESTINATION',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.bold,
            letterSpacing: 0.9,
            color: BesideColors.textMuted,
          ),
        ),
        const SizedBox(height: 10),
        Container(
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
                children: [
                  Text(
                    'Incoming Transfers Folder',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: BesideColors.textPrimary),
                  ),
                  if (!isPro) ...[
                    const SizedBox(width: 8),
                    _buildProBadge(),
                  ],
                ],
              ),
              const SizedBox(height: 4),
              Text(
                isPro
                    ? 'Files received from other devices are saved here.'
                    : 'Default downloads folder active. Unlock Closr Pro to choose a custom folder.',
                style: TextStyle(fontSize: 11, color: BesideColors.textSecondary),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _dirController,
                      readOnly: !isPro,
                      onTap: !isPro
                          ? () => showProUpgradeSheet(
                                context,
                                widget.state,
                                reason:
                                    'Custom incoming transfer save folders require Closr Pro.',
                              )
                          : null,
                      style: TextStyle(fontSize: 12, color: BesideColors.textPrimary),
                      decoration: const InputDecoration(
                        isDense: true,
                        contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                        border: OutlineInputBorder(),
                        hintText: 'Save location path',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: isPro ? 'Browse Folder' : 'Browse Folder (Pro)',
                    icon: Icon(Icons.folder_open_rounded, color: BesideColors.textSecondary),
                    onPressed: () async {
                      if (!isPro) {
                        await showProUpgradeSheet(
                          context,
                          widget.state,
                          reason:
                              'Custom incoming transfer save folders require Closr Pro.',
                        );
                        return;
                      }
                      final path = await PlatformService.pickSaveDirectory();
                      if (path != null && path.isNotEmpty) {
                        setState(() => _dirController.text = path);
                        _saveDirectory();
                      }
                    },
                  ),
                  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows)
                    IconButton(
                      tooltip: 'Open in Explorer',
                      icon: Icon(Icons.launch_rounded, color: BesideColors.textSecondary),
                      onPressed: () {
                        PlatformService.openExplorer(_dirController.text);
                      },
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: OutlinedButton(
                  onPressed: () {
                    if (!isPro) {
                      showProUpgradeSheet(
                        context,
                        widget.state,
                        reason:
                            'Custom incoming transfer save folders require Closr Pro.',
                      );
                      return;
                    }
                    _saveDirectory();
                  },
                  style: OutlinedButton.styleFrom(
                    side: BorderSide(color: BesideColors.border, width: 1),
                  ),
                  child: Text(
                    isPro ? 'Update Path' : 'Unlock Custom Folder (Pro)',
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),

        // Automation Toggles
        Text(
          'AUTOMATION & SECURITY',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.bold,
            letterSpacing: 0.9,
            color: BesideColors.textMuted,
          ),
        ),
        const SizedBox(height: 10),
        Container(
          decoration: BoxDecoration(
            color: BesideColors.surfaceInput,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: BesideColors.borderSubtle, width: 1),
          ),
          child: Material(
            color: Colors.transparent,
            child: Column(
              children: [
                SwitchListTile(
                  key: const Key('auto_accept_trusted_switch'),
                  activeThumbColor: BesideColors.verified,
                  value: widget.state.autoAcceptTrusted,
                  onChanged: (val) {
                    if (!isPro) {
                      showProUpgradeSheet(
                        context,
                        widget.state,
                        reason:
                            'Auto-accepting transfers from paired devices requires Closr Pro.',
                      );
                      return;
                    }
                    widget.state.setAutoAcceptTrusted(val);
                    setState(() {});
                  },
                  title: Row(
                    children: [
                      Flexible(
                        child: Text(
                          'Auto-accept from paired devices',
                          style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13, color: BesideColors.textPrimary),
                        ),
                      ),
                      if (!isPro) ...[
                        const SizedBox(width: 8),
                        _buildProBadge(),
                      ],
                    ],
                  ),
                  subtitle: Text(
                    'Transfers from verified trusted peers complete automatically without confirmation prompts.',
                    style: TextStyle(fontSize: 11, color: BesideColors.textSecondary),
                  ),
                ),
                Divider(height: 1, color: BesideColors.borderSubtle),
                SwitchListTile(
                  key: const Key('background_visibility_switch'),
                  activeThumbColor: BesideColors.verified,
                  value: widget.state.backgroundVisibility,
                  onChanged: (val) {
                    if (!isPro) {
                      showProUpgradeSheet(
                        context,
                        widget.state,
                        reason:
                            'Background listening when minimized requires Closr Pro.',
                      );
                      return;
                    }
                    widget.state.setBackgroundVisibility(val);
                    setState(() {});
                  },
                  title: Row(
                    children: [
                      Flexible(
                        child: Text(
                          'Keep listening when minimized',
                          style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13, color: BesideColors.textPrimary),
                        ),
                      ),
                      if (!isPro) ...[
                        const SizedBox(width: 8),
                        _buildProBadge(),
                      ],
                    ],
                  ),
                  subtitle: Text(
                    'Maintains local Wi-Fi listener active in background so other devices can send files.',
                    style: TextStyle(fontSize: 11, color: BesideColors.textSecondary),
                  ),
                ),
                if (widget.state.backgroundVisibility &&
                    !kIsWeb &&
                    defaultTargetPlatform == TargetPlatform.android) ...[
                  Container(
                    key: const Key('battery_optimization_helper_card'),
                    margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: BesideColors.surfaceRaised,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: BesideColors.border,
                        width: 1,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.battery_saver_rounded,
                              size: 16,
                              color: BesideColors.amber,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Keep Background Listener Alive (Android / OEM)',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                  color: BesideColors.textPrimary,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Some Android manufacturers (Xiaomi HyperOS/MIUI, Samsung One UI, OnePlus/Oppo) restrict background Wi-Fi sockets even with a foreground service. Set Closr battery usage to "Unrestricted" / "No restrictions" for uninterrupted background receiving.',
                          style: TextStyle(
                            fontSize: 11,
                            height: 1.4,
                            color: BesideColors.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton.icon(
                            key: const Key('battery_optimization_helper_button'),
                            onPressed: () async {
                              await PlatformService
                                  .requestIgnoreBatteryOptimizations();
                            },
                            icon: Icon(
                              Icons.open_in_new_rounded,
                              size: 14,
                              color: BesideColors.teal,
                            ),
                            label: Text(
                              'Configure Battery Optimization',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.bold,
                                color: BesideColors.teal,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                Divider(height: 1, color: BesideColors.borderSubtle),
                SwitchListTile(
                  key: const Key('pause_receiving_switch'),
                  activeThumbColor: BesideColors.amber,
                  value: widget.state.isReceivingPaused,
                  onChanged: (val) async {
                    await widget.state.setReceivingPaused(val);
                    if (mounted) {
                      setState(() {});
                    }
                  },
                  title: Text(
                    'Pause receiving',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                      color: BesideColors.textPrimary,
                    ),
                  ),
                  subtitle: Text(
                    'Temporarily stop accepting incoming transfer requests on this device.',
                    style: TextStyle(fontSize: 11, color: BesideColors.textSecondary),
                  ),
                ),
                Divider(height: 1, color: BesideColors.borderSubtle),
                SwitchListTile(
                  key: const Key('auto_copy_text_switch'),
                  activeThumbColor: BesideColors.verified,
                  value: widget.state.autoCopyReceivedText,
                  onChanged: (val) async {
                    await widget.state.setAutoCopyReceivedText(val);
                    if (mounted) {
                      setState(() {});
                    }
                  },
                  title: Text(
                    'Copy received text automatically',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                      color: BesideColors.textPrimary,
                    ),
                  ),
                  subtitle: Text(
                    'Automatically copy incoming text messages to your clipboard after acceptance.',
                    style: TextStyle(fontSize: 11, color: BesideColors.textSecondary),
                  ),
                ),
                Divider(height: 1, color: BesideColors.borderSubtle),
                SwitchListTile(
                  key: const Key('hide_message_previews_switch'),
                  activeThumbColor: BesideColors.verified,
                  value: widget.state.hideMessagePreviews,
                  onChanged: (val) async {
                    await widget.state.setHideMessagePreviews(val);
                    if (mounted) {
                      setState(() {});
                    }
                  },
                  title: Text(
                    'Hide message previews',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                      color: BesideColors.textPrimary,
                    ),
                  ),
                  subtitle: Text(
                    'Show only character count in notifications so sensitive text never appears on lock screens.',
                    style: TextStyle(fontSize: 11, color: BesideColors.textSecondary),
                  ),
                ),
                if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows) ...[
                  Divider(height: 1, color: BesideColors.borderSubtle),
                  SwitchListTile(
                    key: const Key('start_with_windows_switch'),
                    activeThumbColor: BesideColors.verified,
                    value: widget.state.startWithWindows,
                    onChanged: (val) async {
                      await widget.state.setStartWithWindows(val);
                      if (mounted) {
                        setState(() {});
                      }
                    },
                    title: Text(
                      'Start with Windows',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                        color: BesideColors.textPrimary,
                      ),
                    ),
                    subtitle: Text(
                      'Launch Closr minimized in the system tray when you sign in to Windows.',
                      style: TextStyle(fontSize: 11, color: BesideColors.textSecondary),
                    ),
                  ),
                  if (!widget.state.isStoreDistribution) ...[
                    Divider(height: 1, color: BesideColors.borderSubtle),
                    SwitchListTile(
                      key: const Key('explorer_context_menu_switch'),
                      activeThumbColor: BesideColors.verified,
                      value: widget.state.explorerContextMenu,
                      onChanged: (val) async {
                        await widget.state.setExplorerContextMenu(val);
                        if (mounted) {
                          setState(() {});
                        }
                      },
                      title: Text(
                        'Show "Send with Closr" in Explorer context menu',
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                          color: BesideColors.textPrimary,
                        ),
                      ),
                      subtitle: Text(
                        'Right-click any file, multiple files, or folder in Windows Explorer (or Send to) to send with Closr.',
                        style: TextStyle(fontSize: 11, color: BesideColors.textSecondary),
                      ),
                    ),
                  ],
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  // ==========================================
  // TAB 3: TRUSTED DEVICES MANAGEMENT
  // ==========================================
  Widget _buildTrustedDevicesTab() {
    final trusted = widget.state.trustedPeers;
    final isPro = widget.state.isPro;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildLicenseBannerCard(),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'PAIRED DEVICES',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 0.9,
                    color: BesideColors.textMuted,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  isPro
                      ? '${trusted.length} ${trusted.length == 1 ? "device" : "devices"} verified via SAS code (Unlimited Pro)'
                      : '${trusted.length} / ${BesideState.freeMaxTrustedDevices} device verified (Closr Free limit)',
                  style: TextStyle(fontSize: 11, color: BesideColors.textSecondary),
                ),
              ],
            ),
            if (trusted.isNotEmpty)
              OutlinedButton.icon(
                onPressed: _confirmRevokeAll,
                icon: Icon(Icons.delete_sweep_rounded, size: 15, color: BesideColors.danger),
                label: Text('Delete All', style: TextStyle(color: BesideColors.danger, fontSize: 12, fontWeight: FontWeight.bold)),
                style: OutlinedButton.styleFrom(
                  side: BorderSide(color: BesideColors.danger, width: 1),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),

        if (trusted.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 20),
            decoration: BoxDecoration(
              color: BesideColors.surfaceInput,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: BesideColors.borderSubtle, width: 1),
            ),
            child: Column(
              children: [
                Icon(Icons.shield_outlined, size: 36, color: BesideColors.textMuted.withValues(alpha: 0.5)),
                const SizedBox(height: 10),
                Text(
                  'No Trusted Devices Yet',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: BesideColors.textPrimary),
                ),
                const SizedBox(height: 4),
                Text(
                  'Pair with nearby devices using the 8-digit verification code to remember them here.',
                  style: TextStyle(fontSize: 11, color: BesideColors.textSecondary),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          )
        else
          ...trusted.map((peer) {
            final pairedSeconds = peer.pairedAt.toInt();
            final dateStr = pairedSeconds > 0
                ? DateTime.fromMillisecondsSinceEpoch(pairedSeconds * 1000).toLocal().toString().substring(0, 16)
                : 'Verified';

            return Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: BesideColors.surfaceInput,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: BesideColors.borderSubtle, width: 1),
              ),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: BesideColors.surfaceRaised,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: BesideColors.border, width: 1),
                    ),
                    child: Icon(Icons.devices_rounded, size: 18, color: BesideColors.verified),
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
                                  fontSize: 13,
                                  fontWeight: FontWeight.bold,
                                  color: BesideColors.textPrimary,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                              decoration: BoxDecoration(
                                color: BesideColors.verifiedBg,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                'TRUSTED',
                                style: TextStyle(
                                  fontSize: 8.5,
                                  fontWeight: FontWeight.bold,
                                  color: BesideColors.verified,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          'SPKI: ${peer.fingerprint.substring(0, 12)}...${peer.fingerprint.substring(peer.fingerprint.length - 6)} · $dateStr',
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 10,
                            color: BesideColors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Revoke Device',
                    icon: Icon(Icons.delete_outline_rounded, color: BesideColors.danger, size: 19),
                    onPressed: () async {
                      await widget.state.revokeDevice(peer.fingerprint);
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text('Revoked trust for ${peer.deviceName}'),
                            duration: const Duration(seconds: 2),
                          ),
                        );
                      }
                    },
                  ),
                ],
              ),
            );
          }),

        const SizedBox(height: 22),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'BLOCKED DEVICES',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 0.9,
                      color: BesideColors.textMuted,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Blocked devices are hidden from discovery and their requests are automatically declined.',
                    style: TextStyle(fontSize: 11, color: BesideColors.textSecondary),
                  ),
                ],
              ),
            ),
            if (widget.state.blockedPeers.isNotEmpty) ...[
              const SizedBox(width: 8),
              OutlinedButton.icon(
                key: const Key('settings_unblock_all_button'),
                onPressed: () async {
                  await widget.state.clearAllBlockedPeers();
                  if (mounted) setState(() {});
                },
                icon: Icon(Icons.check_circle_outline_rounded, size: 15, color: BesideColors.accent),
                label: Text('Unblock All', style: TextStyle(color: BesideColors.accent, fontSize: 12, fontWeight: FontWeight.bold)),
                style: OutlinedButton.styleFrom(
                  side: BorderSide(color: BesideColors.accent, width: 1),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 12),
        if (widget.state.blockedPeers.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 20),
            decoration: BoxDecoration(
              color: BesideColors.surfaceInput,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: BesideColors.borderSubtle, width: 1),
            ),
            child: Column(
              children: [
                Icon(Icons.block_rounded, size: 28, color: BesideColors.textMuted.withValues(alpha: 0.45)),
                const SizedBox(height: 8),
                Text(
                  'No Blocked Devices',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: BesideColors.textPrimary),
                ),
                const SizedBox(height: 3),
                Text(
                  'You can block unwanted devices from any conversation menu.',
                  style: TextStyle(fontSize: 11, color: BesideColors.textSecondary),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          )
        else
          ...widget.state.blockedPeers.map((blocked) {
            final fp = blocked.fingerprint;
            final shortFp = fp.length > 18
                ? '${fp.substring(0, 12)}...${fp.substring(fp.length - 6)}'
                : fp;
            final dateStr = blocked.blockedAt.toLocal().toString().substring(0, 16);
            return Container(
              key: Key('blocked_peer_card_$fp'),
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: BesideColors.surfaceInput,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: BesideColors.borderSubtle, width: 1),
              ),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: BesideColors.surfaceRaised,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: BesideColors.border, width: 1),
                    ),
                    child: Icon(Icons.block_rounded, size: 18, color: BesideColors.danger),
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
                                blocked.deviceName,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.bold,
                                  color: BesideColors.textPrimary,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                              decoration: BoxDecoration(
                                color: BesideColors.danger.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                'BLOCKED',
                                style: TextStyle(
                                  fontSize: 8.5,
                                  fontWeight: FontWeight.bold,
                                  color: BesideColors.danger,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          'SPKI: $shortFp · $dateStr',
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 10,
                            color: BesideColors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  TextButton(
                    key: Key('unblock_peer_$fp'),
                    onPressed: () async {
                      await widget.state.unblockPeer(fp);
                      if (mounted) {
                        setState(() {});
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text('Unblocked ${blocked.deviceName}'),
                            duration: const Duration(seconds: 2),
                          ),
                        );
                      }
                    },
                    child: Text(
                      'Unblock',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: BesideColors.accent,
                      ),
                    ),
                  ),
                ],
              ),
            );
          }),
      ],
    );
  }

  // ==========================================
  // SOFTWARE UPDATES SECTION
  // ==========================================
  Widget _buildUpdatesSection() {
    final state = widget.state;
    final latest = state.latestReleaseInfo;
    final isChecking = state.isCheckingForUpdates;
    final hasUpdate = state.isUpdateAvailable && latest != null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'SOFTWARE UPDATES',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.bold,
            letterSpacing: 0.9,
            color: BesideColors.textMuted,
          ),
        ),
        const SizedBox(height: 10),
        Container(
          key: const Key('settings_updates_card'),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: BesideColors.surfaceInput,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: hasUpdate
                  ? BesideColors.verified.withValues(alpha: 0.6)
                  : BesideColors.borderSubtle,
              width: 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        hasUpdate
                            ? Icons.system_update_alt_rounded
                            : Icons.verified_outlined,
                        size: 18,
                        color: hasUpdate
                            ? BesideColors.verified
                            : BesideColors.textPrimary,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'Current version: v${state.currentAppVersion}',
                        key: const Key('settings_current_version_text'),
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                          color: BesideColors.textPrimary,
                        ),
                      ),
                    ],
                  ),
                  Text(
                    'Last checked: ${state.formattedLastUpdateCheck}',
                    key: const Key('settings_last_checked_text'),
                    style: TextStyle(
                      fontSize: 11,
                      color: BesideColors.textSecondary,
                    ),
                  ),
                ],
              ),
              if (state.updateStatusMessage.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  state.updateStatusMessage,
                  key: const Key('settings_update_status_text'),
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight:
                        hasUpdate ? FontWeight.w700 : FontWeight.normal,
                    color: hasUpdate
                        ? BesideColors.verified
                        : BesideColors.textSecondary,
                  ),
                ),
              ],
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    key: const Key('settings_check_updates_now_button'),
                    onPressed: isChecking
                        ? null
                        : () async {
                            final res = await state.checkForUpdatesNow();
                            if (!mounted) return;
                            setState(() {});
                            if (res.isUpdateAvailable &&
                                res.latestRelease != null) {
                              state.consumeManualUpdatePrompt();
                              await showUpdateAvailableDialog(
                                context,
                                state,
                                res.latestRelease!,
                              );
                            }
                          },
                    icon: isChecking
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.refresh_rounded, size: 16),
                    label: Text(isChecking ? 'Checking...' : 'Check now'),
                  ),
                  OutlinedButton.icon(
                    key: const Key('settings_release_notes_button'),
                    onPressed: () => showReleaseNotesSheet(context, state),
                    icon: const Icon(Icons.article_outlined, size: 16),
                    label: const Text("What's new / Release notes"),
                  ),
                  if (hasUpdate)
                    FilledButton.icon(
                      key: const Key('settings_open_update_dialog_button'),
                      onPressed: () => showUpdateAvailableDialog(
                        context,
                        state,
                        latest,
                      ),
                      icon: const Icon(Icons.download_rounded, size: 16),
                      label: Text('Update available (v${latest.version})'),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Divider(height: 16, color: BesideColors.borderSubtle),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Check for updates automatically',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: BesideColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Contacts GitHub only; sends no personal data',
                          style: TextStyle(
                            fontSize: 11,
                            color: BesideColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Switch(
                    key: const Key('settings_auto_update_switch'),
                    value: state.checkUpdatesAutomatically,
                    onChanged: (val) async {
                      await state.setCheckUpdatesAutomatically(val);
                      if (mounted) setState(() {});
                    },
                  ),
                ],
              ),
              Divider(height: 16, color: BesideColors.borderSubtle),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Include pre-releases',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: BesideColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Offer beta and release-candidate builds when checking for updates',
                          style: TextStyle(
                            fontSize: 11,
                            color: BesideColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Switch(
                    key: const Key('settings_include_prereleases_switch'),
                    value: state.includePreReleases,
                    onChanged: (val) async {
                      await state.setIncludePreReleases(val);
                      if (mounted) setState(() {});
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ==========================================
  // TAB 4: ABOUT & COMPANY SUPPORT (THISMA LABS)
  // ==========================================
  Widget _buildAboutTab() {
    const websiteUrl = BesideConstants.websiteUrl;
    const supportUrl = BesideConstants.githubRepoUrl;
    const companyUrl = BesideConstants.githubOrgUrl;
    const gumroadStoreUrl = BesideConstants.gumroadUrl;
    const itchioStoreUrl = BesideConstants.itchUrl;
    const sourceforgeUrl = BesideConstants.sourceforgeUrl;

    final isStore = widget.state.isStoreDistribution;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!isStore) ...[
          _buildUpdatesSection(),
          const SizedBox(height: 16),
        ],
        // Beside App Branding Card
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: BesideColors.surfaceInput,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: BesideColors.borderSubtle, width: 1),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              // Beside App Vector Emblem
              Container(
                width: 58,
                height: 58,
                decoration: BoxDecoration(
                  color: BesideColors.surfaceRaised,
                  border: Border.all(color: BesideColors.border, width: 1.5),
                  borderRadius: BorderRadius.circular(16),
                  boxShadow: [
                    BoxShadow(
                      color: BesideColors.shadowHeavy,
                      blurRadius: 14,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Center(
                  child: ClosrAppLogo(
                    size: 42,
                  ),
                ),
              ),
              const SizedBox(height: 12),

              Text(
                'Closr',
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 0.5,
                  color: BesideColors.textPrimary,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                'Fast. Private. Together.',
                style: TextStyle(
                  fontSize: 12,
                  color: BesideColors.textSecondary,
                  letterSpacing: 0.3,
                ),
              ),
              const SizedBox(height: 8),
              // Organization attribution badge
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: BesideColors.surfaceRaised,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: BesideColors.borderSubtle),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Image.asset(
                      'assets/brand/tyranox-mark-transparent.png',
                      height: 18,
                      width: 18,
                      fit: BoxFit.contain,
                      filterQuality: FilterQuality.high,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'A product of Tyranox',
                      style: TextStyle(
                        fontSize: 11,
                        color: BesideColors.textSecondary,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: BesideColors.surfaceRaised,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: BesideColors.border, width: 0.8),
                ),
                child: Text(
                  BesideVersion.displayVersion,
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 10,
                    color: BesideColors.textMuted,
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                'Local-first peer-to-peer file transfer engine. Zero cloud servers, authenticated with TLS 1.3, mutual SPKI certificate pinning, and Short Authentication String (SAS) out-of-band verification.',
                style: TextStyle(fontSize: 11.5, color: BesideColors.textSecondary, height: 1.4),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // User Reviews & Feedback
        Text(
          'USER REVIEWS & FEEDBACK',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.bold,
            letterSpacing: 0.9,
            color: BesideColors.textMuted,
          ),
        ),
        const SizedBox(height: 10),

        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: BesideColors.surfaceInput,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: BesideColors.borderSubtle, width: 1),
          ),
          child: Column(
            children: [
              // Rate & Review on Microsoft Store (Store) or SourceForge (Direct)
              Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    padding: const EdgeInsets.all(5),
                    decoration: BoxDecoration(
                      color: BesideColors.surfaceRaised,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: BesideColors.border, width: 1),
                    ),
                    child: isStore
                        ? const Icon(Icons.star_rounded, size: 18, color: Color(0xfffbbf24))
                        : Image.asset(
                            'assets/platforms/sourceforge.png',
                            fit: BoxFit.contain,
                            errorBuilder: (ctx, err, stack) => const Icon(Icons.star_rounded, size: 18, color: Color(0xfffbbf24)),
                          ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Rate & Review Closr',
                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: BesideColors.textPrimary),
                        ),
                        Text(
                          isStore
                              ? 'Leave a rating or review on the Microsoft Store'
                              : 'Leave a public review on SourceForge to support the project',
                          style: TextStyle(fontSize: 11, color: BesideColors.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  FilledButton.tonal(
                    key: const Key('settings_write_review_button'),
                    onPressed: () => PlatformService.openUrl(
                      (BesideConstants.isStoreDistribution || isStore)
                          ? BesideConstants.storeReviewUrl
                          : '${BesideConstants.sourceforgeUrl}/reviews/new',
                    ),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                    child: const Text('Review', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                  ),
                ],
              ),
              if (!BesideConstants.isStoreDistribution && !isStore) ...[
                Divider(height: 18, color: BesideColors.borderSubtle),

                // Send Direct Feedback / Bug Report
                Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: BesideColors.surfaceRaised,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: BesideColors.border, width: 1),
                      ),
                      child: Center(
                        child: Icon(Icons.chat_bubble_outline_rounded, size: 18, color: BesideColors.teal),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Send Feedback or Suggestions',
                            style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: BesideColors.textPrimary),
                          ),
                          Text(
                            'Share thoughts or issues directly with the development team',
                            style: TextStyle(fontSize: 11, color: BesideColors.textSecondary),
                          ),
                        ],
                      ),
                    ),
                    FilledButton.tonal(
                      key: const Key('settings_send_feedback_button'),
                      onPressed: () => _showFeedbackDialog(context),
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                      child: const Text('Feedback', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),

        // Company & Support Links
        Text(
          'SUPPORT & COMMUNITY',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.bold,
            letterSpacing: 0.9,
            color: BesideColors.textMuted,
          ),
        ),
        const SizedBox(height: 10),

        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: BesideColors.surfaceInput,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: BesideColors.borderSubtle, width: 1),
          ),
          child: Column(
            children: [
              if (!BesideConstants.isStoreDistribution && !isStore) ...[
                // Beside Official Website Tile
                Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: BesideColors.surfaceRaised,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: BesideColors.border, width: 1),
                      ),
                      child: Center(
                        child: ClosrAppLogo(size: 20),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Closr Official Website',
                            style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: BesideColors.textPrimary),
                          ),
                          Text(
                            'Official Product Hub & Direct Downloads',
                            style: TextStyle(fontSize: 11, color: BesideColors.textSecondary),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Open Website',
                      icon: Icon(Icons.open_in_new_rounded, size: 18, color: BesideColors.verified),
                      onPressed: () => PlatformService.openUrl(websiteUrl),
                    ),
                    IconButton(
                      tooltip: 'Copy Link',
                      icon: Icon(Icons.copy_rounded, size: 16, color: BesideColors.textSecondary),
                      onPressed: () {
                        Clipboard.setData(const ClipboardData(text: websiteUrl));
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Website URL copied to clipboard')),
                        );
                      },
                    ),
                  ],
                ),
                Divider(height: 18, color: BesideColors.borderSubtle),

                // Gumroad Official Store
                Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      padding: const EdgeInsets.all(5),
                      decoration: BoxDecoration(
                        color: BesideColors.surfaceRaised,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: BesideColors.border, width: 1),
                      ),
                      child: Image.asset(
                        'assets/platforms/gumroad.png',
                        fit: BoxFit.contain,
                        errorBuilder: (ctx, err, stack) => Icon(Icons.storefront_rounded, size: 18, color: BesideColors.coral),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Gumroad Store (Tyranox)',
                            style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: BesideColors.textPrimary),
                          ),
                          Text(
                            'thismalabs.gumroad.com',
                            style: TextStyle(fontSize: 11, color: BesideColors.textSecondary),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Open Gumroad Store',
                      icon: Icon(Icons.open_in_new_rounded, size: 18, color: BesideColors.verified),
                      onPressed: () => PlatformService.openUrl(gumroadStoreUrl),
                    ),
                    IconButton(
                      tooltip: 'Copy Link',
                      icon: Icon(Icons.copy_rounded, size: 16, color: BesideColors.textSecondary),
                      onPressed: () {
                        Clipboard.setData(const ClipboardData(text: gumroadStoreUrl));
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Gumroad URL copied to clipboard')),
                        );
                      },
                    ),
                  ],
                ),
                Divider(height: 18, color: BesideColors.borderSubtle),

                // itch.io Official Studio
                Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      padding: const EdgeInsets.all(5),
                      decoration: BoxDecoration(
                        color: BesideColors.surfaceRaised,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: BesideColors.border, width: 1),
                      ),
                      child: Image.asset(
                        'assets/platforms/itchio.png',
                        fit: BoxFit.contain,
                        errorBuilder: (ctx, err, stack) => Icon(Icons.gamepad_rounded, size: 18, color: BesideColors.coral),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'itch.io Studio (Tyranox)',
                            style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: BesideColors.textPrimary),
                          ),
                          Text(
                            'thisma-labs.itch.io',
                            style: TextStyle(fontSize: 11, color: BesideColors.textSecondary),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Open itch.io Studio',
                      icon: Icon(Icons.open_in_new_rounded, size: 18, color: BesideColors.verified),
                      onPressed: () => PlatformService.openUrl(itchioStoreUrl),
                    ),
                    IconButton(
                      tooltip: 'Copy Link',
                      icon: Icon(Icons.copy_rounded, size: 16, color: BesideColors.textSecondary),
                      onPressed: () {
                        Clipboard.setData(const ClipboardData(text: itchioStoreUrl));
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('itch.io URL copied to clipboard')),
                        );
                      },
                    ),
                  ],
                ),
                Divider(height: 18, color: BesideColors.borderSubtle),

                // SourceForge Project
                Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      padding: const EdgeInsets.all(5),
                      decoration: BoxDecoration(
                        color: BesideColors.surfaceRaised,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: BesideColors.border, width: 1),
                      ),
                      child: Image.asset(
                        'assets/platforms/sourceforge.png',
                        fit: BoxFit.contain,
                        errorBuilder: (ctx, err, stack) => Icon(Icons.cloud_download_rounded, size: 18, color: BesideColors.teal),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'SourceForge Project',
                            style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: BesideColors.textPrimary),
                          ),
                          Text(
                            'sourceforge.net/projects/beside-windows',
                            style: TextStyle(fontSize: 11, color: BesideColors.textSecondary),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Open SourceForge',
                      icon: Icon(Icons.open_in_new_rounded, size: 18, color: BesideColors.verified),
                      onPressed: () => PlatformService.openUrl(sourceforgeUrl),
                    ),
                    IconButton(
                      tooltip: 'Copy Link',
                      icon: Icon(Icons.copy_rounded, size: 16, color: BesideColors.textSecondary),
                      onPressed: () {
                        Clipboard.setData(const ClipboardData(text: sourceforgeUrl));
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('SourceForge URL copied to clipboard')),
                        );
                      },
                    ),
                  ],
                ),
                Divider(height: 18, color: BesideColors.borderSubtle),
              ],

              // Organization Tile (Thisma Labs)
              Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: BesideColors.surfaceRaised,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: BesideColors.border, width: 1),
                    ),
                    child: Image.asset(
                      'assets/brand/tyranox-mark-transparent.png',
                      fit: BoxFit.contain,
                      errorBuilder: (context, error, stackTrace) => Icon(
                        Icons.business_rounded,
                        size: 18,
                        color: BesideColors.textPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Tyranox',
                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: BesideColors.textPrimary),
                        ),
                        Text(
                          'github.com/TyranoxHQ',
                          style: TextStyle(fontSize: 11, color: BesideColors.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Open Company Page',
                    icon: Icon(Icons.open_in_new_rounded, size: 18, color: BesideColors.verified),
                    onPressed: () => PlatformService.openUrl(companyUrl),
                  ),
                  IconButton(
                    tooltip: 'Copy Link',
                    icon: Icon(Icons.copy_rounded, size: 16, color: BesideColors.textSecondary),
                    onPressed: () {
                      Clipboard.setData(const ClipboardData(text: companyUrl));
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Company URL copied to clipboard')),
                      );
                    },
                  ),
                ],
              ),
              Divider(height: 18, color: BesideColors.borderSubtle),

              // Public Repo & Support Tile
              Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: BesideColors.surfaceRaised,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: BesideColors.border, width: 1),
                    ),
                    child: Icon(Icons.code_rounded, size: 18, color: BesideColors.textPrimary),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Closr Public Repository & Issues',
                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: BesideColors.textPrimary),
                        ),
                        Text(
                          'github.com/TyranoxHQ/closr',
                          style: TextStyle(fontSize: 11, color: BesideColors.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Open in Browser',
                    icon: Icon(Icons.open_in_new_rounded, size: 18, color: BesideColors.verified),
                    onPressed: () => PlatformService.openUrl(supportUrl),
                  ),
                  IconButton(
                    tooltip: 'Copy Link',
                    icon: Icon(Icons.copy_rounded, size: 16, color: BesideColors.textSecondary),
                    onPressed: () {
                      Clipboard.setData(const ClipboardData(text: supportUrl));
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Repository URL copied to clipboard')),
                      );
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // Diagnostics & Long-Run Reliability Guards
        Text(
          'DIAGNOSTICS & RELIABILITY',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.bold,
            letterSpacing: 0.9,
            color: BesideColors.textMuted,
          ),
        ),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: BesideColors.surfaceInput,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: BesideColors.borderSubtle, width: 1),
          ),
          child: Column(
            children: [
              Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: BesideColors.surfaceRaised,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: BesideColors.border, width: 1),
                    ),
                    child: Icon(Icons.assignment_outlined, size: 18, color: BesideColors.accent),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Copy Diagnostics Summary',
                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: BesideColors.textPrimary),
                        ),
                        Text(
                          'Copies a privacy-safe status report (no IPs, keys, or file names)',
                          style: TextStyle(fontSize: 11, color: BesideColors.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.tonal(
                    key: const Key('settings_copy_diagnostics_button'),
                    onPressed: () {
                      final report = widget.state.buildSanitizedDiagnosticsReport();
                      Clipboard.setData(ClipboardData(text: report));
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Sanitized diagnostics copied to clipboard')),
                      );
                    },
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                    child: const Text('Copy Report', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                  ),
                ],
              ),
              Divider(height: 18, color: BesideColors.borderSubtle),
              Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: BesideColors.surfaceRaised,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: BesideColors.border, width: 1),
                    ),
                    child: Icon(Icons.sync_rounded, size: 18, color: BesideColors.emerald),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Reset Network & Discovery',
                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: BesideColors.textPrimary),
                        ),
                        Text(
                          'Prunes stale caches and restarts mDNS & listener sockets',
                          style: TextStyle(fontSize: 11, color: BesideColors.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.tonal(
                    key: const Key('settings_reset_network_button'),
                    onPressed: () async {
                      await widget.state.resetNetworkStackAndCaches();
                      if (!mounted) return;
                      setState(() {});
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Network discovery and listener refreshed')),
                      );
                    },
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                    child: const Text('Reset', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // Security Specifications Pill
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: BesideColors.surfaceRaised.withValues(alpha: 0.4),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: BesideColors.borderSubtle, width: 1),
          ),
          child: Row(
            children: [
              Icon(Icons.lock_rounded, size: 15, color: BesideColors.verified),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'End-to-End Encrypted via Mutual TLS 1.3 · ChaCha20-Poly1305 · Rust FFI',
                  style: TextStyle(fontSize: 10.5, color: BesideColors.textMuted),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _showFeedbackDialog(BuildContext context) async {
    int rating = 5;
    final textController = TextEditingController();
    final nameController = TextEditingController();
    bool allowWebsite = true;
    bool isSubmitting = false;

    await showDialog<void>(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            return AlertDialog(
              backgroundColor: BesideColors.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(color: BesideColors.border, width: 1.5),
              ),
              title: Row(
                children: [
                  Icon(Icons.feedback_outlined, color: BesideColors.teal, size: 22),
                  const SizedBox(width: 8),
                  Text(
                    'Send Feedback',
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.bold,
                      color: BesideColors.textPrimary,
                    ),
                  ),
                ],
              ),
              content: SizedBox(
                width: 440,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Your overall rating:',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: BesideColors.textSecondary),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: List.generate(5, (index) {
                          final star = index + 1;
                          final isFilled = star <= rating;
                          return InkWell(
                            key: Key('dialog_star_$star'),
                            borderRadius: BorderRadius.circular(20),
                            onTap: () => setDialogState(() => rating = star),
                            child: Padding(
                              padding: const EdgeInsets.all(4.0),
                              child: Icon(
                                isFilled ? Icons.star_rounded : Icons.star_outline_rounded,
                                color: isFilled ? const Color(0xfffbbf24) : BesideColors.textSecondary,
                                size: 30,
                              ),
                            ),
                          );
                        }),
                      ),
                      const SizedBox(height: 14),
                      Text(
                        'Feedback or suggestions:',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: BesideColors.textSecondary),
                      ),
                      const SizedBox(height: 6),
                      TextField(
                        key: const Key('dialog_feedback_text_field'),
                        controller: textController,
                        maxLines: 4,
                        maxLength: 500,
                        style: TextStyle(fontSize: 13, color: BesideColors.textPrimary),
                        decoration: InputDecoration(
                          hintText: 'What do you think? Any features you would like or issues you noticed?',
                          hintStyle: TextStyle(fontSize: 12, color: BesideColors.textSecondary),
                          filled: true,
                          fillColor: BesideColors.surfaceInput,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                            borderSide: BorderSide(color: BesideColors.borderSubtle),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Your name or handle (optional):',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: BesideColors.textSecondary),
                      ),
                      const SizedBox(height: 6),
                      TextField(
                        key: const Key('dialog_feedback_name_field'),
                        controller: nameController,
                        maxLength: 40,
                        style: TextStyle(fontSize: 13, color: BesideColors.textPrimary),
                        decoration: InputDecoration(
                          hintText: 'e.g. Alex M.',
                          hintStyle: TextStyle(fontSize: 12, color: BesideColors.textSecondary),
                          counterText: '',
                          filled: true,
                          fillColor: BesideColors.surfaceInput,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                            borderSide: BorderSide(color: BesideColors.borderSubtle),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        activeColor: BesideColors.teal,
                        title: Text(
                          'Allow displaying review on the Closr website',
                          style: TextStyle(fontSize: 11.5, color: BesideColors.textPrimary),
                        ),
                        value: allowWebsite,
                        onChanged: (val) => setDialogState(() => allowWebsite = val ?? true),
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: isSubmitting ? null : () => safePopRoute(dialogCtx),
                  child: Text('Cancel', style: TextStyle(color: BesideColors.textSecondary)),
                ),
                FilledButton(
                  key: const Key('dialog_feedback_submit_button'),
                  onPressed: isSubmitting
                      ? null
                      : () async {
                          setDialogState(() => isSubmitting = true);
                          final ok = await widget.state.submitFeedback(
                            rating: rating,
                            reviewText: textController.text,
                            authorName: nameController.text,
                            allowWebsiteDisplay: allowWebsite,
                          );
                          if (dialogCtx.mounted) {
                            safePopRoute(dialogCtx);
                          }
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  ok
                                      ? 'Thank you! Your feedback has been sent.'
                                      : 'Feedback saved. Thank you!',
                                ),
                              ),
                            );
                          }
                        },
                  style: FilledButton.styleFrom(
                    backgroundColor: BesideColors.buttonPrimary,
                    foregroundColor: BesideColors.buttonPrimaryForeground,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(BesideStyles.buttonRadius)),
                  ),
                  child: isSubmitting
                      ? SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: BesideColors.accentForeground))
                      : const Text('Send Feedback'),
                ),
              ],
            );
          },
        );
      },
    );
  }
}
