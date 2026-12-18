import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

typedef NotificationDecisionCallback = void Function(
    String transferId, bool decision);
typedef NotificationCopyCallback = void Function(String transferId);

/// Service interfacing with the Android Foreground Service and Notification actions.
class ForegroundTransferService {
  static const MethodChannel _channel =
      MethodChannel('com.beside.app/foreground_service');

  static NotificationDecisionCallback? _onDecisionCallback;
  static NotificationCopyCallback? _onCopyCallback;

  static bool _isAndroid() {
    return !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  }

  /// Initializes listening for notification action callbacks from Android.
  static void initialize(
    NotificationDecisionCallback onDecision, {
    NotificationCopyCallback? onNotificationCopy,
  }) {
    _onDecisionCallback = onDecision;
    _onCopyCallback = onNotificationCopy;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onIncomingDecision') {
        final args = call.arguments as Map<dynamic, dynamic>?;
        if (args != null) {
          final transferId = args['transferId'] as String? ?? '';
          final decision = args['decision'] as bool? ?? false;
          _onDecisionCallback?.call(transferId, decision);
        }
      } else if (call.method == 'onNotificationCopy') {
        final args = call.arguments as Map<dynamic, dynamic>?;
        final transferId = args?['transferId'] as String? ?? '';
        _onCopyCallback?.call(transferId);
      }
    });
  }

  /// Requests notification permission on Android 13+ (`POST_NOTIFICATIONS`).
  static Future<bool> requestNotificationPermission() async {
    if (!_isAndroid()) return true;
    try {
      final res =
          await _channel.invokeMethod<bool>('requestNotificationPermission');
      return res ?? true;
    } on MissingPluginException {
      return true;
    } catch (e) {
      debugPrint(
          'ForegroundTransferService.requestNotificationPermission error: $e');
      return false;
    }
  }

  /// Starts the Android Foreground Service with dataSync type and persistent notification.
  static Future<bool> startTransfer({
    required String fileName,
    required String direction,
    int totalBytes = 0,
  }) async {
    if (!_isAndroid()) return true;
    try {
      final res = await _channel.invokeMethod<bool>('startTransfer', {
        'fileName': fileName,
        'direction': direction,
        'totalBytes': totalBytes,
      });
      return res ?? false;
    } on MissingPluginException {
      return true;
    } catch (e) {
      debugPrint('ForegroundTransferService.startTransfer error: $e');
      return false;
    }
  }

  /// Updates progress on the persistent notification.
  static Future<bool> updateProgress({
    required String fileName,
    required int bytesTransferred,
    required int totalBytes,
    required double speedMbps,
    bool isSluggish = false,
  }) async {
    if (!_isAndroid()) return true;
    try {
      final res = await _channel.invokeMethod<bool>('updateProgress', {
        'fileName': fileName,
        'bytesTransferred': bytesTransferred,
        'totalBytes': totalBytes,
        'speedMbps': speedMbps,
        'isSluggish': isSluggish,
      });
      return res ?? false;
    } on MissingPluginException {
      return true;
    } catch (e) {
      return false;
    }
  }

  /// Stops the Android Foreground Service and removes persistent notification.
  static Future<bool> stopTransfer() async {
    if (!_isAndroid()) return true;
    try {
      final res = await _channel.invokeMethod<bool>('stopTransfer');
      return res ?? false;
    } on MissingPluginException {
      return true;
    } catch (e) {
      debugPrint('ForegroundTransferService.stopTransfer error: $e');
      return false;
    }
  }

  /// Shows high-priority incoming transfer notification with Accept/Decline action buttons.
  static Future<bool> showIncomingPrompt({
    required String transferId,
    required String senderName,
    required String fingerprint,
    required bool isVerified,
    required String fileName,
    required int fileSize,
    String? previewBody,
  }) async {
    if (!_isAndroid()) return true;
    try {
      final res = await _channel.invokeMethod<bool>('showIncomingPrompt', {
        'transferId': transferId,
        'senderName': senderName,
        'fingerprint': fingerprint,
        'isVerified': isVerified,
        'fileName': fileName,
        'fileSize': fileSize,
        'previewBody': previewBody,
      });
      return res ?? false;
    } on MissingPluginException {
      return true;
    } catch (e) {
      debugPrint('ForegroundTransferService.showIncomingPrompt error: $e');
      return false;
    }
  }

  /// Dismisses incoming transfer notification.
  static Future<bool> dismissIncomingPrompt() async {
    if (!_isAndroid()) return true;
    try {
      final res = await _channel.invokeMethod<bool>('dismissIncomingPrompt');
      return res ?? false;
    } on MissingPluginException {
      return true;
    } catch (e) {
      return false;
    }
  }
}
