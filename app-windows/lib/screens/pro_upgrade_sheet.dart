import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../constants.dart';
import '../platform/platform_service.dart';
import '../platform/store_license_service.dart';
import '../state/beside_state.dart';
import '../theme/beside_theme.dart';

Future<void> showProUpgradeSheet(
  BuildContext context,
  BesideState state, {
  String? reason,
}) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    constraints: const BoxConstraints(maxWidth: double.infinity),
    builder: (ctx) => ProUpgradeSheet(
      state: state,
      reason: reason,
    ),
  );
}

class ProUpgradeSheet extends StatefulWidget {
  final BesideState state;
  final String? reason;
  final String? initialErrorMessage;

  const ProUpgradeSheet({
    super.key,
    required this.state,
    this.reason,
    this.initialErrorMessage,
  });

  static String formatActivationError(dynamic error) {
    final raw = error.toString().replaceFirst('Exception: ', '').trim();
    final lower = raw.toLowerCase();

    if (lower.contains('internal server error') || lower.contains('http 500')) {
      return 'The license activation server encountered a temporary internal error. Please try again shortly or contact support.';
    }
    if (lower.contains('socketexception') ||
        lower.contains('connection refused') ||
        lower.contains('failed host lookup') ||
        lower.contains('timed out') ||
        lower.contains('network is unreachable') ||
        lower.contains('clientexception')) {
      return 'Unable to reach the Closr activation server. Please check your internet connection and try again.';
    }
    if (lower.contains('activation limit reached')) {
      return 'Activation limit reached (all 3 device slots are currently in use). Please deactivate an unused device in the Closr Device Manager to free up a slot.';
    }
    if (lower.contains('reclaim limit reached')) {
      return 'Device reclaim limit reached for this 30-day period. Please manage your active devices in the Closr Device Manager.';
    }
    if (lower.contains('invalid or unrecognized') || lower.contains('http 404')) {
      return 'Unrecognized license key. Please check for typos and verify the key provided in your purchase receipt.';
    }
    if (lower.contains('revoked')) {
      return 'This license key has been revoked or refunded. If you believe this is an error, please contact support.';
    }
    if (lower.contains('expired')) {
      return 'This Closr Pro license has expired.';
    }
    if (lower.contains('rate limit')) {
      return 'Too many activation attempts. Please wait a minute and try again.';
    }
    return raw;
  }

  static void showDeviceLimitDialog(BuildContext context, {String? portalUrl}) {
    final targetUrl = portalUrl ?? BesideConstants.devicesPortalUrl;
    showDialog<void>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: BesideColors.border, width: 1),
        ),
        backgroundColor: BesideColors.surface,
        title: Row(
          children: [
            Icon(Icons.devices_rounded, color: BesideColors.teal, size: 22),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Activation Limit Reached',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: BesideColors.textPrimary,
                ),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'All 3 device slots for this Closr Pro license are currently registered on other devices.',
              style: TextStyle(
                fontSize: 13,
                color: BesideColors.textPrimary,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'To activate Closr Pro on this device, open the Closr Device Manager to deactivate an old or unused device and free up a slot.',
              style: TextStyle(
                fontSize: 12.5,
                color: BesideColors.textSecondary,
                height: 1.4,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => safePopRoute(dialogCtx),
            child: Text(
              'Close',
              style: TextStyle(color: BesideColors.textSecondary),
            ),
          ),
          FilledButton.icon(
            key: const Key('dialog_open_device_portal_button'),
            style: FilledButton.styleFrom(
              backgroundColor: BesideColors.buttonPrimary,
              foregroundColor: BesideColors.buttonPrimaryForeground,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(BesideStyles.buttonRadius)),
            ),
            onPressed: () {
              if (!safePopRoute(dialogCtx)) return;
              PlatformService.openUrl(targetUrl);
            },
            icon: const Icon(Icons.open_in_new_rounded, size: 15),
            label: const Text('Open Device Manager'),
          ),
        ],
      ),
    );
  }

  @override
  State<ProUpgradeSheet> createState() => _ProUpgradeSheetState();
}

class _ProUpgradeSheetState extends State<ProUpgradeSheet> {
  final TextEditingController _keyController = TextEditingController();
  bool _isActivating = false;
  String? _errorMessage;
  String? _successMessage;

  static const String gumroadBuyUrl = BesideConstants.gumroadUrl;
  static const String manageDevicesUrl = BesideConstants.devicesPortalUrl;

  @override
  void initState() {
    super.initState();
    if (widget.initialErrorMessage != null) {
      _errorMessage = widget.initialErrorMessage;
    }
    if (!widget.state.isPro) {
      final savedKey = widget.state.getSavedPersistentLicenseKey();
      if (savedKey != null && savedKey.isNotEmpty && !savedKey.startsWith('{')) {
        _keyController.text = savedKey;
      }
    }
  }

  @override
  void didUpdateWidget(covariant ProUpgradeSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialErrorMessage != oldWidget.initialErrorMessage) {
      _errorMessage = widget.initialErrorMessage;
    }
  }

  @override
  void dispose() {
    _keyController.dispose();
    super.dispose();
  }

  Future<void> _handleActivate() async {
    final input = _keyController.text.trim();
    if (input.isEmpty) {
      setState(() {
        _errorMessage = 'Please enter or paste your Closr Pro license key.';
        _successMessage = null;
      });
      return;
    }

    setState(() {
      _isActivating = true;
      _errorMessage = null;
      _successMessage = null;
    });

    try {
      final info = await widget.state.activateProLicense(input);
      if (!mounted) return;
      setState(() {
        _isActivating = false;
        _successMessage =
            'Closr Pro unlocked! License ID: ${info.licenseId ?? "Verified"}';
        _keyController.clear();
      });
    } catch (e) {
      if (!mounted) return;
      final formatted = _formatActivationError(e);
      setState(() {
        _isActivating = false;
        _errorMessage = formatted;
      });
      if (_isDeviceLimitError) {
        _showDeviceLimitDialog(context);
      }
    }
  }

  void _showDeviceLimitDialog(BuildContext context) {
    ProUpgradeSheet.showDeviceLimitDialog(
      context,
      portalUrl: '${widget.state.licenseServerUrl}/devices',
    );
  }

  bool get _isDeviceLimitError {
    if (_errorMessage == null) return false;
    final lower = _errorMessage!.toLowerCase();
    return lower.contains('device') ||
        lower.contains('limit') ||
        lower.contains('reclaim') ||
        lower.contains('slot');
  }

  String _formatActivationError(dynamic error) =>
      ProUpgradeSheet.formatActivationError(error);

  Future<void> _handleDeactivate() async {
    setState(() {
      _isActivating = true;
      _errorMessage = null;
      _successMessage = null;
    });
    try {
      await widget.state.deactivateProLicense();
      if (!mounted) return;
      setState(() {
        _isActivating = false;
        _successMessage = 'Pro license deactivated on this device.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isActivating = false;
        _errorMessage = _formatActivationError(e);
      });
    }
  }

  Future<void> _handleStorePurchase() async {
    setState(() {
      _isActivating = true;
      _errorMessage = null;
      _successMessage = null;
    });
    final result = await widget.state.purchaseStorePro();
    if (!mounted) return;
    setState(() {
      _isActivating = false;
      switch (result.state) {
        case StoreEntitlementState.owned:
          _successMessage = 'Closr Pro is now unlocked on this PC.';
          break;
        case StoreEntitlementState.cancelled:
          _errorMessage = result.errorMessage.isNotEmpty
              ? result.errorMessage
              : 'Purchase was cancelled.';
          break;
        case StoreEntitlementState.offline:
          _errorMessage =
              'Microsoft Store could not be reached. Connect to the internet and try again.';
          break;
        case StoreEntitlementState.notOwned:
        case StoreEntitlementState.checking:
        case StoreEntitlementState.unknown:
        case StoreEntitlementState.error:
          _errorMessage = result.errorMessage.isNotEmpty
              ? result.errorMessage
              : 'Unable to complete purchase via Microsoft Store.';
          break;
      }
    });
  }

  Future<void> _handleStoreRestore() async {
    setState(() {
      _isActivating = true;
      _errorMessage = null;
      _successMessage = null;
    });
    final result = await widget.state.restoreStoreProPurchase();
    if (!mounted) return;
    setState(() {
      _isActivating = false;
      switch (result.state) {
        case StoreEntitlementState.owned:
          _successMessage =
              'Closr Pro entitlement verified with Microsoft Store.';
          break;
        case StoreEntitlementState.notOwned:
          _errorMessage =
              'No Closr Pro entitlement found for this Microsoft account.';
          break;
        case StoreEntitlementState.offline:
          _errorMessage = widget.state.isPro
              ? 'Microsoft Store is offline. Your active Pro entitlement remains enabled.'
              : 'Microsoft Store is unreachable. Check your internet connection and try again.';
          break;
        case StoreEntitlementState.cancelled:
        case StoreEntitlementState.checking:
        case StoreEntitlementState.unknown:
        case StoreEntitlementState.error:
          _errorMessage = result.errorMessage.isNotEmpty
              ? result.errorMessage
              : 'Could not verify Microsoft Store license.';
          break;
      }
    });
  }

  Future<void> _handleSyncLicense() async {
    setState(() {
      _isActivating = true;
      _errorMessage = null;
      _successMessage = null;
    });
    try {
      final result = await widget.state.checkLicenseWithServer();
      if (!mounted) return;
      setState(() {
        _isActivating = false;
        switch (result) {
          case LicenseSyncResult.valid:
            _successMessage = 'Closr Pro license is verified and active.';
            break;
          case LicenseSyncResult.deactivated:
            _errorMessage =
                'This device was deactivated from the device manager. Closr is now in Free edition.';
            break;
          case LicenseSyncResult.networkError:
            _errorMessage =
                'Could not reach license server. Offline Pro certificate remains valid.';
            break;
          case LicenseSyncResult.offlineCertOnly:
            _successMessage = 'Offline license certificate is active.';
            break;
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isActivating = false;
        _errorMessage = _formatActivationError(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final mediaQuery = MediaQuery.of(context);
    final bottomInsets = mediaQuery.viewInsets.bottom;

    return ListenableBuilder(
      listenable: widget.state,
      builder: (context, _) {
        final isPro = widget.state.isPro;
        final fp = widget.state.deviceInfo?.fingerprint ?? 'Initializing...';
        final shortFp = fp.length > 16
            ? '${fp.substring(0, 8)}...${fp.substring(fp.length - 8)}'
            : fp;

        final sheetContent = Container(
          width: double.infinity,
          constraints: BoxConstraints(
            maxWidth: 540,
            maxHeight: mediaQuery.size.height * 0.92,
          ),
          margin: const EdgeInsets.all(20),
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
                color: Colors.black.withValues(alpha: 0.4),
                blurRadius: 32,
                offset: const Offset(0, 12),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Clean Header Row
              Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: isPro
                          ? BesideColors.emerald.withValues(alpha: 0.15)
                          : BesideColors.coralSubtle,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: isPro
                            ? BesideColors.emerald.withValues(alpha: 0.4)
                            : BesideColors.coral.withValues(alpha: 0.4),
                      ),
                    ),
                    child: Icon(
                      isPro
                          ? Icons.verified_rounded
                          : Icons.workspace_premium_rounded,
                      color: isPro ? BesideColors.emerald : BesideColors.coral,
                      size: 22,
                    ),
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
                                isPro ? 'Closr Pro' : 'Upgrade to Closr Pro',
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w800,
                                  color: BesideColors.textPrimary,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: isPro
                                    ? BesideColors.emeraldSubtle
                                    : BesideColors.coralSubtle,
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(
                                  color: isPro
                                      ? BesideColors.emerald
                                          .withValues(alpha: 0.4)
                                      : BesideColors.coral
                                          .withValues(alpha: 0.4),
                                ),
                              ),
                              child: Text(
                                isPro ? 'PRO ACTIVE' : 'FREE EDITION',
                                style: TextStyle(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.6,
                                  color: isPro
                                      ? BesideColors.emerald
                                      : BesideColors.coral,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          widget.state.isStoreDistribution
                              ? (isPro
                                  ? 'Unlocked via Microsoft Store • Windows-only license'
                                  : 'One-time purchase via Microsoft Store • Windows-only license')
                              : (isPro
                                  ? 'All transfer limits and pro features unlocked.'
                                  : '\$14.99 Lifetime • Up to 3 devices (Windows & Android)'),
                          style: TextStyle(
                            fontSize: 11.5,
                            color: BesideColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    onPressed: () => safePopRoute(context),
                    icon: Icon(
                      Icons.close_rounded,
                      color: BesideColors.textSecondary,
                      size: 20,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Divider(height: 1, color: BesideColors.border),

              // Scrollable Content
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.only(top: 16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Optional Contextual Reason Banner
                      if (widget.reason != null && !isPro) ...[
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          margin: const EdgeInsets.only(bottom: 14),
                          decoration: BoxDecoration(
                            color: BesideColors.amberSubtle,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: BesideColors.amber.withValues(alpha: 0.35),
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.lock_outline_rounded,
                                color: BesideColors.amber,
                                size: 16,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  widget.reason!,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: BesideColors.textPrimary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],

                      if (widget.state.isStoreDistribution) ...[
                        if (isPro) ...[
                          _buildStoreActiveProDetailsCard(),
                          const SizedBox(height: 14),
                          _buildCompactComparisonCard(),
                          const SizedBox(height: 12),
                          _buildCompactDeviceFooter(fp, shortFp),
                        ] else ...[
                          _buildStorePurchaseSection(),
                          const SizedBox(height: 16),
                          _buildCompactComparisonCard(),
                          const SizedBox(height: 12),
                          _buildCompactDeviceFooter(fp, shortFp),
                        ],
                      ] else if (isPro) ...[
                        _buildActiveProDetailsCard(),
                        const SizedBox(height: 14),
                        _buildCompactComparisonCard(),
                        const SizedBox(height: 12),
                        _buildCompactDeviceFooter(fp, shortFp),
                      ] else ...[
                        // 1. Primary Action: Enter Key & Activate
                        _buildCleanActivationSection(),
                        const SizedBox(height: 16),

                        // 2. Storefront Row: Side-by-Side Gumroad & itch.io
                        _buildCleanStoreRow(),
                        const SizedBox(height: 16),

                        // 3. Compact 4-Row Free vs Pro Highlights
                        _buildCompactComparisonCard(),
                        const SizedBox(height: 12),

                        // 4. Subtle 1-Line Device ID Footer
                        _buildCompactDeviceFooter(fp, shortFp),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        );

        return Center(child: sheetContent);
      },
    );
  }

  /// 1. Clean, flat License Activation section (no heavy nested boxes)
  Widget _buildCleanActivationSection() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: BesideColors.surfaceInput,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: BesideColors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.vpn_key_rounded, size: 15, color: BesideColors.teal),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Enter License Key',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: BesideColors.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            key: const Key('pro_license_key_input'),
            controller: _keyController,
            maxLines: 1,
            style: TextStyle(
              fontFamily: 'JetBrainsMono',
              fontSize: 12.5,
              color: BesideColors.textPrimary,
            ),
            decoration: InputDecoration(
              hintText: 'BESIDE-PRO-XXXX-XXXX-XXXX',
              hintStyle: TextStyle(
                fontFamily: 'JetBrainsMono',
                fontSize: 12,
                color: BesideColors.textMuted,
              ),
              isDense: true,
              filled: true,
              fillColor: BesideColors.surface,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 12,
              ),
              suffixIcon: IconButton(
                tooltip: 'Paste key',
                icon: const Icon(Icons.content_paste_rounded, size: 17),
                color: BesideColors.textSecondary,
                onPressed: () async {
                  final data = await Clipboard.getData(Clipboard.kTextPlain);
                  if (data?.text != null && data!.text!.trim().isNotEmpty) {
                    _keyController.text = data.text!.trim();
                  }
                },
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(color: BesideColors.border),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(color: BesideColors.border),
              ),
            ),
          ),
          if (_errorMessage != null) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: BesideColors.danger.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: BesideColors.danger.withValues(alpha: 0.35),
                  width: 1,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.error_outline_rounded,
                        size: 16,
                        color: BesideColors.danger,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _errorMessage!,
                          style: TextStyle(
                            fontSize: 12,
                            color: BesideColors.textPrimary,
                            fontWeight: FontWeight.w500,
                            height: 1.35,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (_isDeviceLimitError) ...[
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton.icon(
                        key: const Key('manage_devices_action_button'),
                        onPressed: () => PlatformService.openUrl(manageDevicesUrl),
                        icon: const Icon(Icons.open_in_new_rounded, size: 14),
                        label: const Text(
                          'Open Device Manager',
                          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                        ),
                        style: TextButton.styleFrom(
                          foregroundColor: BesideColors.teal,
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          visualDensity: VisualDensity.compact,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
          if (_successMessage != null) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: BesideColors.emerald.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: BesideColors.emerald.withValues(alpha: 0.35),
                  width: 1,
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.check_circle_outline_rounded,
                    size: 16,
                    color: BesideColors.emerald,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _successMessage!,
                      style: TextStyle(
                        fontSize: 12,
                        color: BesideColors.textPrimary,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            height: 44,
            child: ElevatedButton.icon(
              key: const Key('activate_pro_button'),
              onPressed: _isActivating ? null : _handleActivate,
              icon: _isActivating
                  ? SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: BesideColors.accentForeground,
                      ),
                    )
                  : const Icon(Icons.bolt_rounded, size: 18),
              label: Text(
                _isActivating ? 'Verifying...' : 'Activate Closr Pro',
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: BesideColors.buttonPrimary,
                foregroundColor: BesideColors.buttonPrimaryForeground,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(BesideStyles.buttonRadius),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 2. Side-by-side Storefront Buttons (Compact 1-row layout on both Mobile & Desktop)
  Widget _buildCleanStoreRow() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'BUY LIFETIME LICENSE (\$14.99 • 3 DEVICES)',
          style: TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.7,
            color: BesideColors.textMuted,
          ),
        ),
        const SizedBox(height: 8),
        _buildStorePillButton(
          name: 'Gumroad',
          url: gumroadBuyUrl,
          logoAsset: 'assets/platforms/gumroad.png',
          borderColor: BesideColors.storeBorder,
        ),
        const SizedBox(height: 12),
        Center(
          child: InkWell(
            onTap: () => PlatformService.openUrl(manageDevicesUrl),
            borderRadius: BorderRadius.circular(6),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Text(
                'Already have Pro? Manage your devices online →',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: BesideColors.accent,
                  decoration: TextDecoration.underline,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildStorePillButton({
    required String name,
    required String url,
    required String logoAsset,
    required Color borderColor,
  }) {
    return InkWell(
      onTap: () async {
        final opened = await PlatformService.openUrl(url);
        if (!opened && mounted) {
          Clipboard.setData(ClipboardData(text: url));
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('$name link copied: $url')),
          );
        }
      },
      borderRadius: BorderRadius.circular(12),
      child: Container(
        height: 46,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: BesideColors.surfaceRaised,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: borderColor, width: 1.2),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(5),
              child: Image.asset(
                logoAsset,
                width: 20,
                height: 20,
                fit: BoxFit.contain,
                errorBuilder: (ctx, err, stack) => Icon(
                  Icons.storefront_rounded,
                  size: 16,
                  color: BesideColors.textPrimary,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                'Buy on $name',
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: BesideColors.textPrimary,
                ),
              ),
            ),
            const SizedBox(width: 4),
            Icon(
              Icons.open_in_new_rounded,
              size: 13,
              color: BesideColors.textSecondary,
            ),
          ],
        ),
      ),
    );
  }

  /// 3. Streamlined 4-Row Free vs. Pro Comparison Card
  Widget _buildCompactComparisonCard() {
    final rows = [
      ('Max Outgoing File Size', '1 MB max', 'Unlimited'),
      ('Clipboard & Text Send', '40 chars max', 'Unlimited'),
      ('Folders & Multi-File Batch', '1 file max', 'Unlimited'),
      ('Multi-Device & Device Groups', '1 device max', 'Unlocked'),
      ('Auto-Accept, Save Dir & Themes', 'Locked', 'Unlocked'),
    ];

    return Container(
      decoration: BoxDecoration(
        color: BesideColors.surfaceInput,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: BesideColors.borderSubtle),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                Expanded(
                  flex: 5,
                  child: Text(
                    'WHAT PRO UNLOCKS',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      color: BesideColors.textMuted,
                      letterSpacing: 0.6,
                    ),
                  ),
                ),
                Expanded(
                  flex: 3,
                  child: Text(
                    'FREE',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      color: BesideColors.textMuted,
                    ),
                  ),
                ),
                Expanded(
                  flex: 3,
                  child: Text(
                    'PRO',
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      color: BesideColors.emerald,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: BesideColors.borderSubtle),
          ...rows.map((r) {
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              child: Row(
                children: [
                  Expanded(
                    flex: 5,
                    child: Text(
                      r.$1,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: BesideColors.textPrimary,
                      ),
                    ),
                  ),
                  Expanded(
                    flex: 3,
                    child: Text(
                      r.$2,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 11,
                        color: BesideColors.textMuted,
                      ),
                    ),
                  ),
                  Expanded(
                    flex: 3,
                    child: Text(
                      r.$3,
                      textAlign: TextAlign.right,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: BesideColors.emerald,
                      ),
                    ),
                  ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }

  /// 4. Subtle 1-Line Device ID Footer
  Widget _buildCompactDeviceFooter(String fullFp, String shortFp) {
    return Row(
      children: [
        Icon(
          Icons.fingerprint_rounded,
          size: 14,
          color: BesideColors.textMuted,
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            'Device ID: $shortFp',
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: 'JetBrainsMono',
              fontSize: 10.5,
              color: BesideColors.textMuted,
            ),
          ),
        ),
        InkWell(
          onTap: () {
            Clipboard.setData(ClipboardData(text: fullFp));
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('Device ID copied to clipboard'),
              ),
            );
          },
          borderRadius: BorderRadius.circular(6),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            child: Row(
              children: [
                Icon(
                  Icons.copy_rounded,
                  size: 12,
                  color: BesideColors.textSecondary,
                ),
                const SizedBox(width: 4),
                Text(
                  'Copy ID',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: BesideColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildActiveProDetailsCard() {
    final info = widget.state.licenseInfo;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: BesideColors.emeraldSubtle,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: BesideColors.emerald.withValues(alpha: 0.4),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.verified_user_rounded,
                color: BesideColors.emerald,
                size: 18,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Cryptographic Pro Certificate Verified',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: BesideColors.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'License ID: ${info?.licenseId ?? "PRO-VERIFIED"}',
            style: TextStyle(
              fontFamily: 'JetBrainsMono',
              fontSize: 11.5,
              color: BesideColors.textPrimary,
            ),
          ),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerRight,
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              alignment: WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                OutlinedButton.icon(
                  key: const Key('pro_sync_license_button'),
                  onPressed: _isActivating ? null : _handleSyncLicense,
                  icon: _isActivating
                      ? const SizedBox(
                          width: 12,
                          height: 12,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Icon(
                          Icons.sync_rounded,
                          size: 14,
                          color: BesideColors.emerald,
                        ),
                  label: Text(
                    'Check Status',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: BesideColors.emerald,
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    side: BorderSide(
                      color: BesideColors.emerald.withValues(alpha: 0.4),
                    ),
                  ),
                ),
                OutlinedButton.icon(
                  key: const Key('deactivate_pro_button'),
                  onPressed: _isActivating ? null : _handleDeactivate,
                  icon: Icon(
                    Icons.logout_rounded,
                    size: 14,
                    color: BesideColors.danger,
                  ),
                  label: Text(
                    'Deactivate on This Device',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: BesideColors.danger,
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    side: BorderSide(
                      color: BesideColors.danger.withValues(alpha: 0.4),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStorePurchaseSection() {
    final bool busy = _isActivating || widget.state.storePurchaseInProgress;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: BesideColors.surfaceInput,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: BesideColors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.storefront_rounded, size: 16, color: BesideColors.teal),
              const SizedBox(width: 6),
              Text(
                'Microsoft Store Add-On',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: BesideColors.textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Available only on Windows PCs signed in with your Microsoft account. Android Pro is licensed separately.',
            style: TextStyle(
              fontSize: 12,
              height: 1.4,
              color: BesideColors.textSecondary,
            ),
          ),
          if (_errorMessage != null) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: BesideColors.danger.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: BesideColors.danger.withValues(alpha: 0.4),
                ),
              ),
              child: Text(
                _errorMessage!,
                style: TextStyle(
                  fontSize: 12,
                  color: BesideColors.textPrimary,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
          if (_successMessage != null) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: BesideColors.emeraldSubtle,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: BesideColors.emerald.withValues(alpha: 0.4),
                ),
              ),
              child: Text(
                _successMessage!,
                style: TextStyle(
                  fontSize: 12,
                  color: BesideColors.textPrimary,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            height: 44,
            child: ElevatedButton.icon(
              key: const Key('store_buy_pro_button'),
              onPressed: busy ? null : _handleStorePurchase,
              icon: busy
                  ? SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: BesideColors.accentForeground,
                      ),
                    )
                  : const Icon(Icons.shopping_bag_outlined, size: 18),
              label: Text(
                busy ? 'Connecting to Microsoft Store...' : 'Buy Closr Pro (Windows)',
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: BesideColors.buttonPrimary,
                foregroundColor: BesideColors.buttonPrimaryForeground,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(BesideStyles.buttonRadius),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            height: 38,
            child: OutlinedButton.icon(
              key: const Key('store_restore_purchase_button'),
              onPressed: busy ? null : _handleStoreRestore,
              icon: Icon(
                Icons.refresh_rounded,
                size: 16,
                color: BesideColors.textPrimary,
              ),
              label: Text(
                'Restore purchase',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: BesideColors.textPrimary,
                ),
              ),
              style: OutlinedButton.styleFrom(
                side: BorderSide(color: BesideColors.border),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(BesideStyles.buttonRadius),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStoreActiveProDetailsCard() {
    final bool busy = _isActivating || widget.state.storePurchaseInProgress;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: BesideColors.emeraldSubtle,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: BesideColors.emerald.withValues(alpha: 0.4),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.verified_user_rounded,
                color: BesideColors.emerald,
                size: 18,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Microsoft Store Pro License Active',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: BesideColors.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Unlocked via Microsoft Store on Windows. Managed through your Microsoft account on Windows PCs only.',
            style: TextStyle(
              fontSize: 12,
              height: 1.4,
              color: BesideColors.textSecondary,
            ),
          ),
          if (_errorMessage != null) ...[
            const SizedBox(height: 8),
            Text(
              _errorMessage!,
              style: TextStyle(
                fontSize: 11.5,
                color: BesideColors.amber,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          if (_successMessage != null) ...[
            const SizedBox(height: 8),
            Text(
              _successMessage!,
              style: TextStyle(
                fontSize: 11.5,
                color: BesideColors.emerald,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          const SizedBox(height: 10),
          OutlinedButton.icon(
            key: const Key('store_refresh_license_button'),
            onPressed: busy ? null : _handleStoreRestore,
            icon: Icon(
              Icons.sync_rounded,
              size: 14,
              color: BesideColors.textPrimary,
            ),
            label: Text(
              busy ? 'Checking...' : 'Refresh license',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: BesideColors.textPrimary,
              ),
            ),
            style: OutlinedButton.styleFrom(
              visualDensity: VisualDensity.compact,
              side: BorderSide(color: BesideColors.border),
            ),
          ),
        ],
      ),
    );
  }
}
