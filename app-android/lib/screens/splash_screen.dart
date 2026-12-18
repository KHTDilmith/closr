import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../state/beside_state.dart';
import '../theme/beside_theme.dart';
import '../version.dart';

/// Animated loading & splash screen displayed when Beside opens.
/// Displays the official Beside squircle logo with gentle breathing pulse,
/// aligned version indicator, progress capsule, dynamic status updates,
/// and "A Tyranox product" footer attribution.
///
/// If initialization fails or takes longer than [startupTimeout], displays
/// a clear error recovery screen with options to retry, generate a new identity,
/// or copy error diagnostics.
class SplashScreen extends StatefulWidget {
  final BesideState state;
  final VoidCallback onLoaded;
  final Duration minimumDuration;
  final Duration startupTimeout;

  const SplashScreen({
    super.key,
    required this.state,
    required this.onLoaded,
    this.minimumDuration = const Duration(milliseconds: 1400),
    this.startupTimeout = const Duration(seconds: 15),
  });

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _animController;
  late final Animation<double> _pulseAnimation;
  late final Animation<double> _glowAnimation;

  Timer? _statusTimer;
  Timer? _minDurationTimer;
  Timer? _timeoutTimer;
  String _statusText = 'Starting cryptographic engine...';
  bool _minDurationMet = false;
  bool _isTimedOut = false;
  bool _isRetrying = false;
  bool _isResetting = false;

  @override
  void initState() {
    super.initState();

    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    )..repeat(reverse: true);

    _pulseAnimation = Tween<double>(begin: 0.96, end: 1.04).animate(
      CurvedAnimation(parent: _animController, curve: Curves.easeInOutSine),
    );

    _glowAnimation = Tween<double>(begin: 0.20, end: 0.50).animate(
      CurvedAnimation(parent: _animController, curve: Curves.easeInOutSine),
    );

    // Update status text over time to show live startup progress
    _statusTimer = Timer(const Duration(milliseconds: 650), () {
      if (mounted) {
        setState(() {
          _statusText = 'Scanning local peer network...';
        });
      }
    });

    // Ensure minimum duration for smooth visual presentation
    _minDurationTimer = Timer(widget.minimumDuration, () {
      _minDurationMet = true;
      _checkCompletion();
    });

    _startTimeoutTimer();
    widget.state.addListener(_onStateChanged);
  }

  void _startTimeoutTimer() {
    _timeoutTimer?.cancel();
    _timeoutTimer = Timer(widget.startupTimeout, () {
      if (mounted && widget.state.deviceInfo == null) {
        setState(() {
          _isTimedOut = true;
        });
      }
    });
  }

  void _onStateChanged() {
    if (widget.state.deviceInfo != null) {
      _timeoutTimer?.cancel();
      _isTimedOut = false;
    }
    _checkCompletion();
    if (mounted) setState(() {});
  }

  void _checkCompletion() {
    if (!mounted) return;
    // When state has completed identity initialization and minimum duration elapsed
    if (_minDurationMet && widget.state.deviceInfo != null) {
      widget.onLoaded();
    }
  }

  @override
  void dispose() {
    widget.state.removeListener(_onStateChanged);
    _statusTimer?.cancel();
    _minDurationTimer?.cancel();
    _timeoutTimer?.cancel();
    _animController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hasError = widget.state.initError != null || _isTimedOut;
    if (hasError && _animController.isAnimating) {
      _animController.stop();
    } else if (!hasError && !_animController.isAnimating) {
      _animController.repeat(reverse: true);
    }

    return Scaffold(
      backgroundColor: BesideColors.canvas,
      body: AnimatedSwitcher(
        duration: const Duration(milliseconds: 300),
        child: hasError
            ? _buildErrorView(context)
            : _buildLoadingView(context),
      ),
    );
  }

  Widget _buildLoadingView(BuildContext context) {
    return Stack(
      key: const ValueKey('splash_loading_view'),
      children: [
        // Center content: Official logo, title, progress indicator
        Center(
          child: AnimatedBuilder(
            animation: _animController,
            builder: (context, child) {
              return Column(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  // Official Beside Squircle Logo with breathing emerald halo
                  Stack(
                    alignment: Alignment.center,
                    children: [
                      // Soft ambient glow halo
                      Container(
                        width: 120 * _pulseAnimation.value,
                        height: 120 * _pulseAnimation.value,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(32),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.white.withValues(
                                alpha: _glowAnimation.value * 0.18,
                              ),
                              blurRadius: 36,
                              spreadRadius: 4,
                            ),
                          ],
                        ),
                      ),
                      // Official squircle app icon
                      Transform.scale(
                        scale: _pulseAnimation.value,
                        child: Container(
                          width: 96,
                          height: 96,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(24),
                            border: Border.all(
                              color: BesideColors.borderGlow.withValues(
                                alpha: 0.5 + (_glowAnimation.value * 0.3),
                              ),
                              width: 1.5,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: BesideColors.shadowHeavy,
                                blurRadius: 24,
                                offset: const Offset(0, 10),
                              ),
                            ],
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(22),
                            child: Image.asset(
                              'assets/brand/closr-app-icon.png',
                              width: 96,
                              height: 96,
                              fit: BoxFit.cover,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 28),

                  // Beside Brand Title & Centered Version Pill
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Text(
                        'Closr',
                        style: TextStyle(
                          fontSize: 28,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.0,
                          color: BesideColors.textPrimary,
                          height: 1.1,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: BesideColors.teal.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: BesideColors.teal.withValues(alpha: 0.35),
                            width: 1,
                          ),
                        ),
                        child: Text(
                          'v${BesideVersion.version}',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: BesideColors.teal,
                            height: 1.0,
                            letterSpacing: 0.4,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),

                  // Tagline
                  Text(
                    'Wire-Speed Local Peer Sharing',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: BesideColors.textSecondary,
                      letterSpacing: 0.4,
                    ),
                  ),
                  const SizedBox(height: 36),

                  // Sleek Animated Progress Capsule
                  SizedBox(
                    width: 160,
                    height: 3,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(2),
                      child: LinearProgressIndicator(
                        backgroundColor: BesideColors.surfaceRaised,
                        valueColor: AlwaysStoppedAnimation<Color>(BesideColors.teal),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),

                  // Dynamic Status Text
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 250),
                    child: Text(
                      _statusText,
                      key: ValueKey<String>(_statusText),
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                        color: BesideColors.textMuted,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),

        // Bottom pinned Thisma Labs attribution
        Align(
          alignment: Alignment.bottomCenter,
          child: SafeArea(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 24),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: BesideColors.surfaceRaised.withValues(alpha: 0.65),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: BesideColors.borderSubtle,
                    width: 1,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Image.asset(
                      'assets/brand/tyranox-mark-transparent.png',
                      width: 18,
                      height: 18,
                      fit: BoxFit.contain,
                      filterQuality: FilterQuality.high,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'A TYRANOX PRODUCT',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 1.1,
                        color: BesideColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  String _formatErrorMessage(String raw) {
    if (raw.contains('flutter_rust_bridge') ||
        raw.contains('Bad state') ||
        raw.contains('MissingPluginException') ||
        raw.contains('NoSuchMethodError')) {
      return 'The background engine could not load its native components. Please restart the app.';
    }
    return raw;
  }

  Widget _buildErrorView(BuildContext context) {
    final errorText = widget.state.initError ??
        'Initialization timed out after 15 seconds without completing.';
    final displayError = _formatErrorMessage(errorText);

    return Center(
      key: const ValueKey('splash_error_view'),
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: BesideColors.dangerBg,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: BesideColors.danger.withValues(alpha: 0.35),
                    width: 1.5,
                  ),
                ),
                child: Icon(
                  Icons.warning_amber_rounded,
                  color: BesideColors.danger,
                  size: 32,
                ),
              ),
              const SizedBox(height: 20),
              Text(
                "Closr couldn't start",
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  color: BesideColors.textPrimary,
                  letterSpacing: -0.3,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 10),
              Text(
                _isTimedOut && widget.state.initError == null
                    ? "Starting Closr took longer than 15 seconds. Your chats, transfer history, and settings are safe."
                    : "The cryptographic engine failed to initialize. Your chats, transfer history, and settings are safe.",
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w400,
                  color: BesideColors.textSecondary,
                  height: 1.45,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 18),
              if (_isRetrying || _isResetting) ...[
                const SizedBox(height: 16),
                SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.5,
                    valueColor: AlwaysStoppedAnimation<Color>(BesideColors.teal),
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  _isResetting
                      ? 'Creating new identity...'
                      : 'Restarting engine...',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: BesideColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 20),
              ] else ...[
                if (widget.state.initError != null) ...[
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: BesideColors.surfaceRaised,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: BesideColors.borderSubtle,
                        width: 1,
                      ),
                    ),
                    child: Text(
                      displayError,
                      style: TextStyle(
                        fontSize: 12,
                        color: BesideColors.textSecondary,
                        height: 1.35,
                      ),
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(height: 18),
                ] else
                  const SizedBox(height: 12),
                // Action buttons
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: () async {
                      setState(() {
                        _isRetrying = true;
                        _isTimedOut = false;
                        _startTimeoutTimer();
                      });
                      try {
                        await widget.state.retryInitialize();
                      } finally {
                        if (mounted) {
                          setState(() {
                            _isRetrying = false;
                          });
                        }
                      }
                    },
                    style: FilledButton.styleFrom(
                      backgroundColor: BesideColors.teal,
                      foregroundColor: BesideColors.accentForeground,
                      padding: const EdgeInsets.symmetric(vertical: 13),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    child: const Text(
                      'Try again',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton(
                    onPressed: () => _confirmResetIdentity(context),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: BesideColors.textPrimary,
                      side: BorderSide(
                        color: BesideColors.borderSubtle,
                        width: 1,
                      ),
                      padding: const EdgeInsets.symmetric(vertical: 13),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    child: const Text(
                      'Create new identity',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                TextButton.icon(
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(
                      text: 'Closr Startup Error:\n$errorText',
                    ));
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: const Text('Error details copied to clipboard'),
                          backgroundColor: BesideColors.surfaceRaised,
                          behavior: SnackBarBehavior.floating,
                          duration: const Duration(seconds: 2),
                        ),
                      );
                    }
                  },
                  icon: const Icon(Icons.copy_rounded, size: 15),
                  label: const Text(
                    'Copy error details',
                    style: TextStyle(fontSize: 13),
                  ),
                  style: TextButton.styleFrom(
                    foregroundColor: BesideColors.textSecondary,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _confirmResetIdentity(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: BesideColors.surfaceRaised,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: BesideColors.borderSubtle),
        ),
        title: Text(
          'Create New Identity?',
          style: TextStyle(
            color: BesideColors.textPrimary,
            fontSize: 18,
            fontWeight: FontWeight.w700,
          ),
        ),
        content: Text(
          'All previously paired devices must be paired again because your cryptographic fingerprint will change.\n\nYour chats, transfer history, and settings will NOT be deleted.',
          style: TextStyle(
            color: BesideColors.textSecondary,
            fontSize: 13,
            height: 1.45,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: Text(
              'Cancel',
              style: TextStyle(color: BesideColors.textSecondary),
            ),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: BesideColors.teal,
              foregroundColor: BesideColors.accentForeground,
            ),
            child: const Text('Create New Identity'),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      setState(() {
        _isResetting = true;
        _isTimedOut = false;
        _startTimeoutTimer();
      });
      try {
        await widget.state.resetIdentityAndReinitialize();
      } finally {
        if (mounted) {
          setState(() {
            _isResetting = false;
          });
        }
      }
    }
  }
}
