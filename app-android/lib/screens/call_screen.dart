import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import '../services/call_controller.dart';
import '../theme/beside_theme.dart';

/// Sleek full-screen local LAN Voice & Video Call overlay screen.
class CallScreen extends StatefulWidget {
  final CallController controller;

  const CallScreen({super.key, required this.controller});

  @override
  State<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends State<CallScreen> {
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onCallChanged);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onCallChanged);
    super.dispose();
  }

  void _onCallChanged() {
    if (!mounted) return;
    if (widget.controller.phase == CallPhase.idle) {
      if (Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
      return;
    }
    setState(() {});
  }

  String _formatDuration(Duration d) {
    final mins = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final secs = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    if (d.inHours > 0) {
      return '${d.inHours}:$mins:$secs';
    }
    return '$mins:$secs';
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final peerName = c.remotePeer?.deviceName ?? 'Closr Device';
    final isIncoming = c.phase == CallPhase.ringingIncoming;
    final showVideo = c.isVideo && (c.phase == CallPhase.connected || c.phase == CallPhase.connecting || c.phase == CallPhase.ringingOutgoing);

    return Scaffold(
      backgroundColor: const Color(0xFF0A0E14),
      body: Stack(
        fit: StackFit.expand,
        children: [
          // Background: remote video or glowing gradient
          if (showVideo)
            RTCVideoView(
              c.remoteRenderer,
              objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
            )
          else
            Container(
              decoration: const BoxDecoration(
                gradient: RadialGradient(
                  center: Alignment(0, -0.25),
                  radius: 1.1,
                  colors: [
                    Color(0xFF132A24),
                    Color(0xFF0A0E14),
                  ],
                ),
              ),
            ),

          // Subtle dark scrim for legibility over video
          if (showVideo)
            Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.black.withValues(alpha: 0.55),
                    Colors.transparent,
                    Colors.black.withValues(alpha: 0.72),
                  ],
                ),
              ),
            ),

          // Local camera PiP preview
          if (showVideo && !c.isCameraOff)
            Positioned(
              right: 20,
              top: 56,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: Container(
                  width: 132,
                  height: 184,
                  decoration: BoxDecoration(
                    color: Colors.black,
                    border: Border.all(color: Colors.white24, width: 1.5),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: RTCVideoView(
                    c.localRenderer,
                    mirror: true,
                    objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
                  ),
                ),
              ),
            ),

          // Top bar & status
          SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                        decoration: BoxDecoration(
                          color: BesideColors.emerald.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: BesideColors.emerald.withValues(alpha: 0.45),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.lock_rounded, size: 13, color: BesideColors.emerald),
                            const SizedBox(width: 6),
                            Text(
                              'mTLS LAN P2P',
                              style: TextStyle(
                                color: BesideColors.emerald,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

                if (!showVideo) ...[
                  const Spacer(),
                  Container(
                    width: 112,
                    height: 112,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: BesideColors.emerald.withValues(alpha: 0.14),
                      border: Border.all(
                        color: BesideColors.emerald.withValues(alpha: 0.55),
                        width: 2,
                      ),
                    ),
                    child: Center(
                      child: Icon(
                        c.isVideo ? Icons.videocam_rounded : Icons.person_rounded,
                        size: 52,
                        color: BesideColors.emerald,
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                ] else
                  const Spacer(),

                Text(
                  peerName,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 26,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  c.phase == CallPhase.connected
                      ? _formatDuration(c.elapsed)
                      : (c.statusMessage ?? ''),
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.78),
                    fontSize: 14.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),

                if (!showVideo) const Spacer(),
                const SizedBox(height: 28),

                // Bottom controls
                Padding(
                  padding: const EdgeInsets.only(bottom: 36, left: 24, right: 24),
                  child: isIncoming
                      ? Row(
                          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                          children: [
                            _CallActionButton(
                              icon: Icons.call_end_rounded,
                              label: 'Decline',
                              background: const Color(0xFFEF4444),
                              onTap: () => c.declineIncomingCall(),
                            ),
                            _CallActionButton(
                              icon: Icons.call_rounded,
                              label: 'Audio',
                              background: BesideColors.emerald,
                              onTap: () => c.acceptIncomingCall(withVideo: false),
                            ),
                            if (c.isVideo)
                              _CallActionButton(
                                icon: Icons.videocam_rounded,
                                label: 'Video',
                                background: const Color(0xFF2563EB),
                                onTap: () => c.acceptIncomingCall(withVideo: true),
                              ),
                          ],
                        )
                      : Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            _CallActionButton(
                              icon: c.isMuted ? Icons.mic_off_rounded : Icons.mic_rounded,
                              label: c.isMuted ? 'Unmute' : 'Mute',
                              background: c.isMuted ? Colors.white24 : Colors.white12,
                              onTap: c.toggleMute,
                            ),
                            const SizedBox(width: 18),
                            if (c.isVideo) ...[
                              _CallActionButton(
                                icon: c.isCameraOff
                                    ? Icons.videocam_off_rounded
                                    : Icons.videocam_rounded,
                                label: c.isCameraOff ? 'Cam Off' : 'Camera',
                                background: c.isCameraOff ? Colors.white24 : Colors.white12,
                                onTap: c.toggleCamera,
                              ),
                              const SizedBox(width: 18),
                              if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) ...[
                                _CallActionButton(
                                  icon: Icons.cameraswitch_rounded,
                                  label: 'Flip',
                                  background: Colors.white12,
                                  onTap: () => c.switchCamera(),
                                ),
                                const SizedBox(width: 18),
                              ],
                            ],
                            if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) ...[
                              _CallActionButton(
                                icon: c.isSpeakerOn
                                    ? Icons.volume_up_rounded
                                    : Icons.hearing_rounded,
                                label: c.isSpeakerOn ? 'Speaker' : 'Earpiece',
                                background: c.isSpeakerOn ? Colors.white24 : Colors.white12,
                                onTap: () => c.toggleSpeaker(),
                              ),
                              const SizedBox(width: 18),
                            ],
                            _CallActionButton(
                              icon: Icons.call_end_rounded,
                              label: 'End',
                              background: const Color(0xFFEF4444),
                              onTap: () => c.hangUp(),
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
}

class _CallActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color background;
  final VoidCallback onTap;

  const _CallActionButton({
    required this.icon,
    required this.label,
    required this.background,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Material(
          color: background,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: SizedBox(
              width: 58,
              height: 58,
              child: Icon(icon, color: Colors.white, size: 26),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          label,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.8),
            fontSize: 11.5,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }
}
