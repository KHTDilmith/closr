import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import '../src/rust/api/app_api.dart' as rust_api;

enum CallPhase {
  idle,
  ringingOutgoing,
  ringingIncoming,
  connecting,
  connected,
  ended,
}

typedef SendCallSignalFn = Future<void> Function(
  rust_api.DiscoveredPeerCard peer,
  String payload,
);

/// Local-first P2P WebRTC Voice & Video Call controller.
/// Uses Closr's existing mTLS 1.3 peer channel for encrypted signaling (zero cloud servers).
class CallController extends ChangeNotifier {
  static const String signalPrefix = '__CLOSR_CALL_V1__:';

  final SendCallSignalFn sendSignal;

  CallController({required this.sendSignal});

  CallPhase _phase = CallPhase.idle;
  CallPhase get phase => _phase;

  String? _callId;
  String? get callId => _callId;

  rust_api.DiscoveredPeerCard? _remotePeer;
  rust_api.DiscoveredPeerCard? get remotePeer => _remotePeer;

  bool _isVideo = false;
  bool get isVideo => _isVideo;

  bool _isMuted = false;
  bool get isMuted => _isMuted;

  bool _isCameraOff = false;
  bool get isCameraOff => _isCameraOff;

  bool _isSpeakerOn = true;
  bool get isSpeakerOn => _isSpeakerOn;

  String? _statusMessage;
  String? get statusMessage => _statusMessage;

  Duration _elapsed = Duration.zero;
  Duration get elapsed => _elapsed;

  final RTCVideoRenderer localRenderer = RTCVideoRenderer();
  final RTCVideoRenderer remoteRenderer = RTCVideoRenderer();
  bool _renderersInitialized = false;

  RTCPeerConnection? _pc;
  MediaStream? _localStream;
  String? _pendingRemoteOfferSdp;
  final List<RTCIceCandidate> _pendingRemoteCandidates = [];
  bool _remoteDescriptionSet = false;
  Timer? _durationTimer;
  Timer? _ringTimeoutTimer;

  bool get isActive => _phase != CallPhase.idle && _phase != CallPhase.ended;

  Future<void> _ensureRenderers() async {
    if (_renderersInitialized) return;
    await localRenderer.initialize();
    await remoteRenderer.initialize();
    _renderersInitialized = true;
  }

  Future<RTCPeerConnection> _createConnection(rust_api.DiscoveredPeerCard peer, String callId) async {
    // 100% local LAN P2P — no external STUN/TURN servers required.
    final config = <String, dynamic>{
      'iceServers': <Map<String, dynamic>>[],
      'sdpSemantics': 'unified-plan',
    };
    final pc = await createPeerConnection(config);

    pc.onIceCandidate = (RTCIceCandidate candidate) {
      if (candidate.candidate == null || candidate.candidate!.isEmpty) return;
      unawaited(_sendJsonSignal(peer, {
        'type': 'ice',
        'callId': callId,
        'candidate': candidate.candidate,
        'sdpMid': candidate.sdpMid,
        'sdpMLineIndex': candidate.sdpMLineIndex,
      }));
    };

    pc.onTrack = (RTCTrackEvent event) {
      if (event.streams.isNotEmpty) {
        remoteRenderer.srcObject = event.streams.first;
        notifyListeners();
      }
    };

    pc.onConnectionState = (RTCPeerConnectionState state) {
      if (state == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
        _ringTimeoutTimer?.cancel();
        _phase = CallPhase.connected;
        _statusMessage = 'Encrypted LAN call';
        _startDurationTimer();
        notifyListeners();
      } else if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed ||
          state == RTCPeerConnectionState.RTCPeerConnectionStateClosed ||
          state == RTCPeerConnectionState.RTCPeerConnectionStateDisconnected) {
        if (_phase == CallPhase.connected || _phase == CallPhase.connecting) {
          unawaited(_finishCall(reason: 'Call ended', notifyPeer: false));
        }
      }
    };

    return pc;
  }

  Future<void> _openLocalMedia({required bool video}) async {
    final constraints = <String, dynamic>{
      'audio': {
        'echoCancellation': true,
        'noiseSuppression': true,
        'autoGainControl': true,
      },
      'video': video
          ? {
              'facingMode': 'user',
              'width': {'ideal': 1280},
              'height': {'ideal': 720},
              'frameRate': {'ideal': 30},
            }
          : false,
    };
    _localStream = await navigator.mediaDevices.getUserMedia(constraints);
    localRenderer.srcObject = _localStream;
    _isMuted = false;
    _isCameraOff = !video;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      try {
        await Helper.setSpeakerphoneOn(video);
        _isSpeakerOn = video;
      } catch (_) {}
    }
  }

  /// Initiates an outgoing LAN Voice or Video call to [peer].
  Future<void> startCall(
    rust_api.DiscoveredPeerCard peer, {
    required bool video,
  }) async {
    if (isActive) return;
    try {
      await _ensureRenderers();
      _resetInternal();
      final id = 'call_${DateTime.now().microsecondsSinceEpoch}';
      _callId = id;
      _remotePeer = peer;
      _isVideo = video;
      _phase = CallPhase.ringingOutgoing;
      _statusMessage = 'Calling ${peer.deviceName}...';
      notifyListeners();

      await _openLocalMedia(video: video);
      final pc = await _createConnection(peer, id);
      _pc = pc;
      for (final track in _localStream!.getTracks()) {
        await pc.addTrack(track, _localStream!);
      }

      final offer = await pc.createOffer({
        'offerToReceiveAudio': true,
        'offerToReceiveVideo': video,
      });
      await pc.setLocalDescription(offer);

      await _sendJsonSignal(peer, {
        'type': 'offer',
        'callId': id,
        'video': video,
        'sdp': offer.sdp,
      });

      _ringTimeoutTimer?.cancel();
      _ringTimeoutTimer = Timer(const Duration(seconds: 45), () {
        if (_phase == CallPhase.ringingOutgoing) {
          unawaited(_finishCall(reason: 'No answer', notifyPeer: true));
        }
      });
    } catch (e) {
      await _finishCall(reason: 'Call failed: $e', notifyPeer: false);
    }
  }

  /// Accepts an incoming call (optionally overriding [withVideo]).
  Future<void> acceptIncomingCall({bool? withVideo}) async {
    if (_phase != CallPhase.ringingIncoming ||
        _remotePeer == null ||
        _callId == null ||
        _pendingRemoteOfferSdp == null) {
      return;
    }
    try {
      await _ensureRenderers();
      final peer = _remotePeer!;
      final id = _callId!;
      final useVideo = withVideo ?? _isVideo;
      _isVideo = useVideo;
      _phase = CallPhase.connecting;
      _statusMessage = 'Connecting...';
      notifyListeners();

      await _openLocalMedia(video: useVideo);
      final pc = await _createConnection(peer, id);
      _pc = pc;
      for (final track in _localStream!.getTracks()) {
        await pc.addTrack(track, _localStream!);
      }

      await pc.setRemoteDescription(
        RTCSessionDescription(_pendingRemoteOfferSdp!, 'offer'),
      );
      _remoteDescriptionSet = true;
      await _drainPendingCandidates();

      final answer = await pc.createAnswer({
        'offerToReceiveAudio': true,
        'offerToReceiveVideo': useVideo,
      });
      await pc.setLocalDescription(answer);

      await _sendJsonSignal(peer, {
        'type': 'answer',
        'callId': id,
        'video': useVideo,
        'sdp': answer.sdp,
      });
    } catch (e) {
      await _finishCall(reason: 'Failed to answer: $e', notifyPeer: true);
    }
  }

  Future<void> declineIncomingCall() async {
    if (_remotePeer != null && _callId != null) {
      unawaited(_sendJsonSignal(_remotePeer!, {
        'type': 'decline',
        'callId': _callId,
      }));
    }
    await _finishCall(reason: 'Call declined', notifyPeer: false);
  }

  Future<void> hangUp() async {
    await _finishCall(reason: 'Call ended', notifyPeer: true);
  }

  void toggleMute() {
    _isMuted = !_isMuted;
    for (final track in _localStream?.getAudioTracks() ?? const <MediaStreamTrack>[]) {
      track.enabled = !_isMuted;
    }
    notifyListeners();
  }

  void toggleCamera() {
    if (!_isVideo) return;
    _isCameraOff = !_isCameraOff;
    for (final track in _localStream?.getVideoTracks() ?? const <MediaStreamTrack>[]) {
      track.enabled = !_isCameraOff;
    }
    notifyListeners();
  }

  Future<void> switchCamera() async {
    final tracks = _localStream?.getVideoTracks() ?? const <MediaStreamTrack>[];
    if (tracks.isEmpty) return;
    try {
      await Helper.switchCamera(tracks.first);
    } catch (_) {}
  }

  Future<void> toggleSpeaker() async {
    _isSpeakerOn = !_isSpeakerOn;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      try {
        await Helper.setSpeakerphoneOn(_isSpeakerOn);
      } catch (_) {}
    }
    notifyListeners();
  }

  /// Routes an incoming `__CLOSR_CALL_V1__:` payload received over mTLS.
  Future<void> handleIncomingSignal({
    required rust_api.DiscoveredPeerCard sender,
    required String rawMessage,
  }) async {
    if (!rawMessage.startsWith(signalPrefix)) return;
    Map<String, dynamic> data;
    try {
      data = jsonDecode(rawMessage.substring(signalPrefix.length)) as Map<String, dynamic>;
    } catch (_) {
      return;
    }

    final type = data['type'] as String? ?? '';
    final incomingCallId = data['callId'] as String? ?? '';
    if (type.isEmpty || incomingCallId.isEmpty) return;

    switch (type) {
      case 'offer':
        if (isActive && _callId != incomingCallId) {
          unawaited(_sendJsonSignal(sender, {
            'type': 'busy',
            'callId': incomingCallId,
          }));
          return;
        }
        _resetInternal();
        _callId = incomingCallId;
        _remotePeer = sender;
        _isVideo = data['video'] == true;
        _pendingRemoteOfferSdp = data['sdp'] as String?;
        _phase = CallPhase.ringingIncoming;
        _statusMessage = _isVideo
            ? 'Incoming video call from ${sender.deviceName}'
            : 'Incoming voice call from ${sender.deviceName}';
        notifyListeners();
        _ringTimeoutTimer?.cancel();
        _ringTimeoutTimer = Timer(const Duration(seconds: 45), () {
          if (_phase == CallPhase.ringingIncoming && _callId == incomingCallId) {
            unawaited(_finishCall(reason: 'Missed call', notifyPeer: false));
          }
        });
        break;

      case 'answer':
        if (_callId != incomingCallId || _pc == null) return;
        final sdp = data['sdp'] as String?;
        if (sdp == null) return;
        _ringTimeoutTimer?.cancel();
        _phase = CallPhase.connecting;
        _statusMessage = 'Connecting...';
        notifyListeners();
        await _pc!.setRemoteDescription(RTCSessionDescription(sdp, 'answer'));
        _remoteDescriptionSet = true;
        await _drainPendingCandidates();
        break;

      case 'ice':
        if (_callId != incomingCallId) return;
        final candStr = data['candidate'] as String?;
        if (candStr == null || candStr.isEmpty) return;
        final candidate = RTCIceCandidate(
          candStr,
          data['sdpMid'] as String?,
          data['sdpMLineIndex'] as int?,
        );
        if (_pc != null && _remoteDescriptionSet) {
          await _pc!.addCandidate(candidate);
        } else {
          _pendingRemoteCandidates.add(candidate);
        }
        break;

      case 'decline':
        if (_callId != incomingCallId) return;
        await _finishCall(reason: '${sender.deviceName} declined', notifyPeer: false);
        break;

      case 'busy':
        if (_callId != incomingCallId) return;
        await _finishCall(reason: '${sender.deviceName} is on another call', notifyPeer: false);
        break;

      case 'hangup':
        if (_callId != incomingCallId) return;
        await _finishCall(reason: 'Call ended', notifyPeer: false);
        break;
    }
  }

  Future<void> _drainPendingCandidates() async {
    if (_pc == null) return;
    final list = List<RTCIceCandidate>.of(_pendingRemoteCandidates);
    _pendingRemoteCandidates.clear();
    for (final c in list) {
      try {
        await _pc!.addCandidate(c);
      } catch (_) {}
    }
  }

  Future<void> _sendJsonSignal(
    rust_api.DiscoveredPeerCard peer,
    Map<String, dynamic> body,
  ) async {
    try {
      await sendSignal(peer, '$signalPrefix${jsonEncode(body)}');
    } catch (e) {
      debugPrint('[CallController] Failed to send signal ${body['type']}: $e');
    }
  }

  void _startDurationTimer() {
    _durationTimer?.cancel();
    _elapsed = Duration.zero;
    _durationTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      _elapsed += const Duration(seconds: 1);
      notifyListeners();
    });
  }

  Future<void> _finishCall({required String reason, required bool notifyPeer}) async {
    final peer = _remotePeer;
    final id = _callId;
    if (notifyPeer && peer != null && id != null) {
      unawaited(_sendJsonSignal(peer, {'type': 'hangup', 'callId': id}));
    }
    _durationTimer?.cancel();
    _ringTimeoutTimer?.cancel();
    try {
      for (final track in _localStream?.getTracks() ?? const <MediaStreamTrack>[]) {
        await track.stop();
      }
      await _localStream?.dispose();
    } catch (_) {}
    _localStream = null;
    if (_renderersInitialized) {
      localRenderer.srcObject = null;
      remoteRenderer.srcObject = null;
    }
    try {
      await _pc?.close();
      await _pc?.dispose();
    } catch (_) {}
    _pc = null;
    _pendingRemoteOfferSdp = null;
    _pendingRemoteCandidates.clear();
    _remoteDescriptionSet = false;
    _statusMessage = reason;
    _phase = CallPhase.ended;
    notifyListeners();

    Future<void>.delayed(const Duration(milliseconds: 900), () {
      if (_phase == CallPhase.ended) {
        _resetInternal();
        notifyListeners();
      }
    });
  }

  void _resetInternal() {
    _durationTimer?.cancel();
    _ringTimeoutTimer?.cancel();
    _phase = CallPhase.idle;
    _callId = null;
    _remotePeer = null;
    _isVideo = false;
    _isMuted = false;
    _isCameraOff = false;
    _elapsed = Duration.zero;
    _statusMessage = null;
    _pendingRemoteOfferSdp = null;
    _pendingRemoteCandidates.clear();
    _remoteDescriptionSet = false;
  }

  @override
  void dispose() {
    _durationTimer?.cancel();
    _ringTimeoutTimer?.cancel();
    _pc?.dispose();
    _localStream?.dispose();
    if (_renderersInitialized) {
      localRenderer.dispose();
      remoteRenderer.dispose();
    }
    super.dispose();
  }
}
