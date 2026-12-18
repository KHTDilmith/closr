import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../state/beside_state.dart';
import '../theme/beside_theme.dart';
import '../widgets/closr_logo.dart';

/// First-launch onboarding screen for configuring device identity.
/// Asks:
/// 1. "What should we call this device?" (with auto-detected sensible default)
/// 2. "What type of device is this?" (Desktop, Laptop, Mobile, Tablet)
///
/// Automatically detects Windows vs Android (and phone vs tablet), allows
/// the user to confirm or change, and stores the identity persistently.
class OnboardingScreen extends StatefulWidget {
  final BesideState state;
  final VoidCallback onComplete;

  const OnboardingScreen({
    super.key,
    required this.state,
    required this.onComplete,
  });

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  late final TextEditingController _nameController;
  late String _selectedType;
  late final String _detectedType;
  String? _errorText;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    final defaultName = _detectDefaultName();
    _detectedType = _detectDefaultType();
    _selectedType = _detectedType;
    _nameController = TextEditingController(text: defaultName);
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  String _detectDefaultName() {
    if (widget.state.customDeviceName != null &&
        widget.state.customDeviceName!.isNotEmpty &&
        widget.state.customDeviceName != 'Closr Device') {
      return widget.state.customDeviceName!;
    }
    if (widget.state.deviceInfo?.deviceName != null &&
        widget.state.deviceInfo!.deviceName.isNotEmpty &&
        widget.state.deviceInfo!.deviceName != 'Closr Device') {
      return widget.state.deviceInfo!.deviceName;
    }
    if (!kIsWeb) {
      if (Platform.isWindows) {
        final comp = Platform.environment['COMPUTERNAME'];
        if (comp != null && comp.trim().isNotEmpty) return comp.trim();
        return 'Windows PC';
      }
      if (Platform.isAndroid) return 'Android Phone';
      if (Platform.isMacOS) return 'MacBook';
      if (Platform.isIOS) return 'iPhone';
      if (Platform.isLinux) return 'Linux PC';
    }
    return 'Closr Device';
  }

  String _detectDefaultType() {
    if (!kIsWeb) {
      if (Platform.isAndroid) {
        // Standard Android tablet threshold: shortest side >= 600dp
        final media = WidgetsBinding.instance.platformDispatcher.views.firstOrNull;
        if (media != null) {
          final physicalSize = media.physicalSize;
          final pixelRatio = media.devicePixelRatio;
          final shortest = (physicalSize.shortestSide / pixelRatio);
          if (shortest >= 600) return 'tablet';
        }
        return 'phone';
      }
      if (Platform.isIOS) {
        return 'phone';
      }
      if (Platform.isWindows) {
        return 'laptop';
      }
      if (Platform.isMacOS) {
        return 'laptop';
      }
      if (Platform.isLinux) {
        return 'desktop';
      }
    }
    return 'laptop';
  }

  Future<void> _handleFinish() async {
    final rawName = _nameController.text.trim();
    if (rawName.isEmpty) {
      setState(() {
        _errorText = 'Please enter a name for this device.';
      });
      return;
    }
    if (rawName.length > 32) {
      setState(() {
        _errorText = 'Device name must be 32 characters or fewer.';
      });
      return;
    }

    setState(() {
      _isSaving = true;
      _errorText = null;
    });

    await widget.state.completeSetup(
      deviceName: rawName,
      deviceType: _selectedType,
    );

    if (mounted) {
      setState(() {
        _isSaving = false;
      });
      widget.onComplete();
    }
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final isCompact = screenWidth < 600;

    return Scaffold(
      backgroundColor: BesideColors.canvas,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: EdgeInsets.symmetric(
              horizontal: isCompact ? 20 : 36,
              vertical: 24,
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 580),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // App Emblem & Organization Header
                  Center(
                    child: Container(
                      width: 58,
                      height: 58,
                      decoration: BoxDecoration(
                        color: BesideColors.surfaceRaised,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: BesideColors.border, width: 1.2),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(
                              alpha: BesideColors.isDark ? 0.35 : 0.08,
                            ),
                            blurRadius: 16,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: Center(
                        child: ClosrAppLogo(
                          size: 38,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Welcome to Closr',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: isCompact ? 24 : 28,
                      fontWeight: FontWeight.bold,
                      letterSpacing: -0.5,
                      color: BesideColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Local-first, wire-speed sharing between nearby devices.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13.5,
                      color: BesideColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: BesideColors.surfaceRaised,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: BesideColors.borderSubtle, width: 0.8),
                      ),
                      child: Text(
                        'A Tyranox product',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.4,
                          color: BesideColors.textMuted,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 28),

                  // Card 1: What should we call this device?
                  Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: BesideColors.surface,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: BesideColors.border, width: 1),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(
                            alpha: BesideColors.isDark ? 0.25 : 0.04,
                          ),
                          blurRadius: 12,
                          offset: const Offset(0, 3),
                        ),
                      ],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.badge_rounded, size: 18, color: BesideColors.teal),
                            const SizedBox(width: 8),
                            Text(
                              'What should we call this device?',
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.bold,
                                color: BesideColors.textPrimary,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Nearby devices on your Wi-Fi network will see this name.',
                          style: TextStyle(
                            fontSize: 12,
                            color: BesideColors.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 14),
                        TextField(
                          key: const Key('onboarding_device_name_field'),
                          controller: _nameController,
                          maxLength: 32,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: BesideColors.textPrimary,
                          ),
                          decoration: InputDecoration(
                            hintText: 'Enter device name (e.g. Living Room PC)',
                            hintStyle: TextStyle(
                              fontSize: 13,
                              color: BesideColors.textMuted,
                            ),
                            filled: true,
                            fillColor: BesideColors.surfaceInput,
                            errorText: _errorText,
                            prefixIcon: Icon(
                              Icons.devices_rounded,
                              size: 18,
                              color: BesideColors.textSecondary,
                            ),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 12,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide(color: BesideColors.borderSubtle),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide(color: BesideColors.teal, width: 1.5),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 18),

                  // Card 2: What type of device is this?
                  Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: BesideColors.surface,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: BesideColors.border, width: 1),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(
                            alpha: BesideColors.isDark ? 0.25 : 0.04,
                          ),
                          blurRadius: 12,
                          offset: const Offset(0, 3),
                        ),
                      ],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.category_rounded, size: 18, color: BesideColors.teal),
                            const SizedBox(width: 8),
                            Text(
                              'What type of device is this?',
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.bold,
                                color: BesideColors.textPrimary,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Helps nearby peers recognize this device with the right icon.',
                          style: TextStyle(
                            fontSize: 12,
                            color: BesideColors.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 16),

                        // Responsive grid / row of 4 device options
                        if (isCompact)
                          Column(
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: _buildDeviceTypeCard(
                                      type: 'desktop',
                                      label: 'Desktop',
                                      icon: Icons.desktop_windows_rounded,
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: _buildDeviceTypeCard(
                                      type: 'laptop',
                                      label: 'Laptop',
                                      icon: Icons.laptop_chromebook_rounded,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  Expanded(
                                    child: _buildDeviceTypeCard(
                                      type: 'phone',
                                      label: 'Mobile',
                                      icon: Icons.phone_android_rounded,
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: _buildDeviceTypeCard(
                                      type: 'tablet',
                                      label: 'Tablet',
                                      icon: Icons.tablet_android_rounded,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          )
                        else
                          Row(
                            children: [
                              Expanded(
                                child: _buildDeviceTypeCard(
                                  type: 'desktop',
                                  label: 'Desktop',
                                  icon: Icons.desktop_windows_rounded,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: _buildDeviceTypeCard(
                                  type: 'laptop',
                                  label: 'Laptop',
                                  icon: Icons.laptop_chromebook_rounded,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: _buildDeviceTypeCard(
                                  type: 'phone',
                                  label: 'Mobile',
                                  icon: Icons.phone_android_rounded,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: _buildDeviceTypeCard(
                                  type: 'tablet',
                                  label: 'Tablet',
                                  icon: Icons.tablet_android_rounded,
                                ),
                              ),
                            ],
                          ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 24),

                  // Continue Button
                  FilledButton.icon(
                    key: const Key('onboarding_continue_button'),
                    onPressed: _isSaving ? null : _handleFinish,
                    style: FilledButton.styleFrom(
                      backgroundColor: BesideColors.teal,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 15),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    icon: _isSaving
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.arrow_forward_rounded, size: 18),
                    label: Text(
                      _isSaving ? 'Setting up Closr...' : 'Continue to Closr',
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),

                  const SizedBox(height: 16),
                  Center(
                    child: Text(
                      'Zero cloud · Mutual TLS 1.3 · No account required',
                      style: TextStyle(
                        fontSize: 11,
                        color: BesideColors.textMuted,
                        letterSpacing: 0.3,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDeviceTypeCard({
    required String type,
    required String label,
    required IconData icon,
  }) {
    final isSelected = _selectedType == type;
    final isDetected = _detectedType == type;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: Key('onboarding_type_$type'),
        borderRadius: BorderRadius.circular(14),
        onTap: () {
          setState(() {
            _selectedType = type;
          });
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
          decoration: BoxDecoration(
            color: isSelected
                ? BesideColors.teal.withValues(alpha: 0.16)
                : BesideColors.surfaceRaised,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isSelected ? BesideColors.teal : BesideColors.borderSubtle,
              width: isSelected ? 1.8 : 1.0,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 26,
                color: isSelected ? BesideColors.teal : BesideColors.textSecondary,
              ),
              const SizedBox(height: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: isSelected ? FontWeight.bold : FontWeight.w600,
                  color: isSelected ? BesideColors.textPrimary : BesideColors.textSecondary,
                ),
              ),
              const SizedBox(height: 4),
              if (isDetected)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                  decoration: BoxDecoration(
                    color: BesideColors.teal.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    'Detected',
                    style: TextStyle(
                      fontSize: 8.5,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 0.3,
                      color: BesideColors.teal,
                    ),
                  ),
                )
              else
                const SizedBox(height: 14),
            ],
          ),
        ),
      ),
    );
  }
}
