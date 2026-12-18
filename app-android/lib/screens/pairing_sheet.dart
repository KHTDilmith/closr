import 'dart:async';
import 'package:flutter/material.dart';
import '../src/rust/api/app_api.dart';
import '../state/beside_state.dart';
import '../theme/beside_theme.dart';
import 'pro_upgrade_sheet.dart';

class PairingSheet extends StatefulWidget {
  final BesideState state;
  final DiscoveredPeerCard? peer; // For outgoing pairing
  final ListenerEvent? incomingEvent; // For incoming pairing

  const PairingSheet({
    super.key,
    required this.state,
    this.peer,
    this.incomingEvent,
  });

  static Future<void> showIncoming(BuildContext context, BesideState state, ListenerEvent event) {
    return showModalBottomSheet(
      context: context,
      isDismissible: true,
      enableDrag: false,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => PairingSheet(state: state, incomingEvent: event),
    );
  }

  static Future<void> showOutgoing(BuildContext context, BesideState state, DiscoveredPeerCard peer) {
    final alreadyTrusted = state.trustedPeers.any((t) => t.fingerprint == peer.fingerprint);
    if (!state.isPro &&
        !alreadyTrusted &&
        state.trustedPeers.length >= BesideState.freeMaxTrustedDevices) {
      return showProUpgradeSheet(
        context,
        state,
        reason:
            'Closr Free supports up to ${BesideState.freeMaxTrustedDevices} trusted paired device. Revoke your existing device or unlock Closr Pro for unlimited trusted devices.',
      );
    }
    return showModalBottomSheet(
      context: context,
      isDismissible: true,
      enableDrag: false,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => PairingSheet(state: state, peer: peer),
    );
  }

  @override
  State<PairingSheet> createState() => _PairingSheetState();
}

class _PairingSheetState extends State<PairingSheet> {
  StreamSubscription<PairingEvent>? _pairingSub;
  String? _sessionId;
  String? _sasCode;
  String? _peerName;
  String? _peerFingerprint;
  bool _isIdentityChanged = false;
  String? _oldFingerprint;
  bool _sasMatchesChecked = false;
  String _status = 'Connecting...';
  bool _inProgress = true;
  bool _hasResponded = false;
  bool _pairingSucceeded = false;
  bool _isClosing = false;
  String? _errorMessage;
  Timer? _autoCloseTimer;

  void _closeSheet() {
    if (_isClosing) return;
    _isClosing = true;
    _autoCloseTimer?.cancel();
    _autoCloseTimer = null;
    if (mounted) {
      safePopRoute(context);
    }
  }

  void _onStateChanged() {
    if (!mounted || _hasResponded || widget.incomingEvent == null) return;
    if (widget.state.activeIncomingPairing == null && !_pairingSucceeded) {
      setState(() {
        _status = 'Pairing Cancelled';
        _errorMessage = 'The remote device cancelled or disconnected.';
        _inProgress = false;
      });
      _autoCloseTimer?.cancel();
      _autoCloseTimer = Timer(const Duration(seconds: 2), _closeSheet);
    }
  }

  @override
  void initState() {
    super.initState();
    if (widget.incomingEvent != null) {
      // Incoming pairing from listener
      _sessionId = widget.incomingEvent!.sessionId;
      _sasCode = widget.incomingEvent!.sasCode;
      _peerFingerprint = widget.incomingEvent!.peerFingerprint;
      _peerName = widget.incomingEvent!.peerDeviceName ?? 'Closr Peer';
      _isIdentityChanged = widget.incomingEvent!.isIdentityChanged ?? false;
      _oldFingerprint = widget.incomingEvent!.oldFingerprint;
      _status = 'Incoming Pairing Request';
      _inProgress = false;
      widget.state.addListener(_onStateChanged);
    } else if (widget.peer != null) {
      _peerName = widget.peer!.deviceName;
      _peerFingerprint = widget.peer!.fingerprint;
      _startOutgoingPairing();
    }
  }

  void _startOutgoingPairing() {
    final addr = widget.peer!.addresses.isNotEmpty
        ? '${widget.peer!.addresses.first}:${widget.peer!.port}'
        : '127.0.0.1:${widget.peer!.port}';

    try {
      final stream = initiatePairing(
        configDir: widget.state.configDir!,
        peerAddr: addr,
        peerFingerprint: widget.peer!.fingerprint,
      );

      _pairingSub = stream.listen(
        (event) {
          if (!mounted) return;
          switch (event.eventType) {
            case PairingEventType.sasReceived:
              setState(() {
                _sessionId = event.sessionId;
                _sasCode = event.sasCode;
                _peerName = event.peerDeviceName ?? _peerName;
                _isIdentityChanged = event.isIdentityChanged ?? false;
                _oldFingerprint = event.oldFingerprint;
                _status = 'Verify Security Code';
                _inProgress = false;
              });
              break;
            case PairingEventType.pairingSuccess:
              setState(() {
                _status = 'Pairing Successful!';
                _pairingSucceeded = true;
                _inProgress = false;
              });
              if (widget.peer != null &&
                  widget.state.isManualPeer(widget.peer!) &&
                  event.peerFingerprint != null) {
                widget.state.adoptPairedManualPeer(
                  widget.peer!,
                  fingerprint: event.peerFingerprint!,
                  deviceName: event.peerDeviceName ?? _peerName,
                );
              }
              widget.state.refreshTrustedPeers();
              widget.state.closePairing();
              _autoCloseTimer?.cancel();
              _autoCloseTimer = Timer(const Duration(seconds: 2), _closeSheet);
              break;
            case PairingEventType.pairingDeclined:
              setState(() {
                _status = 'Pairing Declined';
                _errorMessage = event.reason ?? 'Declined';
                _inProgress = false;
              });
              break;
            case PairingEventType.pairingFailed:
              setState(() {
                _status = 'Pairing Failed';
                _errorMessage = event.error ?? 'Unknown error';
                _inProgress = false;
              });
              break;
            case PairingEventType.pairingCancelled:
              setState(() {
                _status = 'Pairing Cancelled';
                _errorMessage = event.reason ?? 'The other device cancelled pairing';
                _inProgress = false;
              });
              _autoCloseTimer?.cancel();
              _autoCloseTimer = Timer(const Duration(seconds: 2), _closeSheet);
              break;
          }
        },
        onError: (e) {
          if (!mounted) return;
          setState(() {
            _status = 'Connection Error';
            _errorMessage = e.toString();
            _inProgress = false;
          });
        },
      );
    } catch (e) {
      setState(() {
        _status = 'Error';
        _errorMessage = e.toString();
        _inProgress = false;
      });
    }
  }

  Future<void> _respond(bool confirm) async {
    if (_hasResponded || _sessionId == null) return;
    _hasResponded = true;
    setState(() {
      _inProgress = true;
      _status = confirm ? 'Waiting for peer confirmation...' : 'Declining...';
    });

    try {
      if (widget.incomingEvent != null) {
        await widget.state.confirmIncomingPairing(
          _sessionId!,
          confirm,
          isIdentityReplacementDecline: !confirm && _isIdentityChanged,
        );
        if (confirm) {
          setState(() {
            _status = 'Pairing Confirmed';
            _pairingSucceeded = true;
            _inProgress = false;
          });
          await widget.state.refreshTrustedPeers();
          _autoCloseTimer?.cancel();
          _autoCloseTimer = Timer(const Duration(seconds: 2), _closeSheet);
        } else {
          _closeSheet();
        }
      } else {
        await respondToPairing(sessionId: _sessionId!, confirmed: confirm);
        if (!confirm) {
          _closeSheet();
        }
      }
    } catch (e) {
      setState(() {
        _errorMessage = e.toString();
        _inProgress = false;
      });
    }
  }

  @override
  void dispose() {
    _isClosing = true;
    _autoCloseTimer?.cancel();
    _autoCloseTimer = null;
    if (widget.incomingEvent != null) {
      widget.state.removeListener(_onStateChanged);
    }
    // If dismissed without answering, decline to ensure nothing is written to trust store
    if (!_hasResponded && _sessionId != null) {
      _hasResponded = true;
      if (widget.incomingEvent != null) {
        widget.state.confirmIncomingPairing(
          _sessionId!,
          false,
          isIdentityReplacementDecline: _isIdentityChanged,
        );
      } else {
        respondToPairing(sessionId: _sessionId!, confirmed: false);
      }
    }
    _pairingSub?.cancel();
    super.dispose();
  }

  String _formatSas(String? code) {
    if (code == null || code.length < 8) return '--------';
    return '${code.substring(0, 4)}  ${code.substring(4, 8)}';
  }

  @override
  Widget build(BuildContext context) {
    final mediaQuery = MediaQuery.of(context);
    final bottomSafe = mediaQuery.padding.bottom;
    final bottomInsets = mediaQuery.viewInsets.bottom;

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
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
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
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

              // Header
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: BesideColors.surfaceRaised,
                      shape: BoxShape.circle,
                      border: Border.all(color: BesideColors.border, width: 1),
                    ),
                    child: Icon(
                      Icons.security_rounded,
                      color: BesideColors.textPrimary,
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.incomingEvent != null ? 'Incoming Pairing' : 'Pair with Device',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                            color: BesideColors.textPrimary,
                          ),
                        ),
                        Text(
                          _peerName ?? 'Unknown Device',
                          style: TextStyle(
                            fontSize: 13,
                            color: BesideColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_pairingSucceeded)
                    Icon(Icons.check_circle_rounded, color: BesideColors.verified, size: 28)
                  else
                    IconButton(
                      icon: Icon(Icons.close_rounded, size: 20, color: BesideColors.textSecondary),
                      onPressed: _closeSheet,
                    ),
                ],
              ),
          const SizedBox(height: 16),

          // Fingerprint preview
          if (_peerFingerprint != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: BesideColors.surfaceRaised,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: BesideColors.borderSubtle, width: 1),
              ),
              child: Row(
                children: [
                  Icon(Icons.fingerprint_rounded, size: 16, color: BesideColors.textMuted),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'SPKI: ${_peerFingerprint!.substring(0, 16)}...',
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 12,
                        color: BesideColors.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 20),

          // Identity Change Warning Card
          if (_isIdentityChanged) ...[
            Container(
              margin: const EdgeInsets.only(bottom: 20),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: BesideColors.amberBg.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: BesideColors.amber, width: 1.5),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.warning_amber_rounded, color: BesideColors.amber, size: 20),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Security Warning: Identity Changed',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                            color: BesideColors.amber,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'The device "$_peerName" has a different cryptographic identity than previously trusted. This could mean the app was reinstalled, or an attacker may be intercepting your connection.',
                    style: TextStyle(
                      fontSize: 12,
                      color: BesideColors.textPrimary,
                      height: 1.4,
                    ),
                  ),
                  if (_oldFingerprint != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      'Previous key: ${_oldFingerprint!.length > 16 ? _oldFingerprint!.substring(0, 16) : _oldFingerprint}...',
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 11,
                        color: BesideColors.textSecondary,
                      ),
                    ),
                  ],
                  if (_peerFingerprint != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      'New key: ${_peerFingerprint!.length > 16 ? _peerFingerprint!.substring(0, 16) : _peerFingerprint}...',
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 11,
                        color: BesideColors.textSecondary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],

          // Status & 8-Digit SAS Display
          if (_errorMessage != null) ...[
            Icon(Icons.error_outline_rounded, color: BesideColors.danger, size: 48),
            const SizedBox(height: 12),
            Text(
              _status,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: BesideColors.textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              _errorMessage!,
              textAlign: TextAlign.center,
              style: TextStyle(color: BesideColors.danger),
            ),
          ] else if (_sasCode != null) ...[
            Text(
              'COMPARE 8-DIGIT SECURITY CODE',
              style: TextStyle(
                fontSize: 12,
                letterSpacing: 1.5,
                fontWeight: FontWeight.w600,
                color: BesideColors.textSecondary,
              ),
            ),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 22),
              decoration: BoxDecoration(
                color: BesideColors.surfaceInput,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: BesideColors.borderGlow,
                  width: 1.5,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.white.withValues(alpha: 0.03),
                    blurRadius: 15,
                    spreadRadius: 1,
                  ),
                ],
              ),
              child: Center(
                child: Text(
                  _formatSas(_sasCode),
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontWeight: FontWeight.bold,
                    fontSize: 32,
                    letterSpacing: 6,
                    color: BesideColors.textPrimary,
                    shadows: [
                      Shadow(
                        color: Colors.white24,
                        blurRadius: 12,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Ensure this code matches EXACTLY on the other device screen before confirming.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: BesideColors.textSecondary),
            ),
            const SizedBox(height: 16),
            InkWell(
              onTap: _inProgress
                  ? null
                  : () {
                      setState(() {
                        _sasMatchesChecked = !_sasMatchesChecked;
                      });
                    },
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 4),
                child: Row(
                  children: [
                    SizedBox(
                      width: 24,
                      height: 24,
                      child: Checkbox(
                        value: _sasMatchesChecked,
                        onChanged: _inProgress
                            ? null
                            : (val) {
                                setState(() {
                                  _sasMatchesChecked = val ?? false;
                                });
                              },
                        activeColor: BesideColors.accent,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'I compared the codes on both screens and they match.',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: BesideColors.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ] else if (_inProgress) ...[
            CircularProgressIndicator(color: BesideColors.textPrimary),
            const SizedBox(height: 16),
            Text(_status, style: TextStyle(color: BesideColors.textSecondary)),
          ],
          const SizedBox(height: 28),

          // Action buttons
          if (_pairingSucceeded || _errorMessage != null)
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _closeSheet,
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  backgroundColor: BesideColors.accent,
                  foregroundColor: BesideColors.accentForeground,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: const Text('Close'),
              ),
            )
          else if (_sasCode != null)
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: _inProgress ? null : () => _respond(false),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      side: BorderSide(color: BesideColors.border, width: 1.5),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: Text(
                      'Decline',
                      style: TextStyle(color: BesideColors.textSecondary, fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: FilledButton(
                    onPressed: (_inProgress || !_sasMatchesChecked) ? null : () => _respond(true),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      backgroundColor: BesideColors.accent,
                      foregroundColor: BesideColors.accentForeground,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: const Text(
                      'Confirm Match',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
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
}
