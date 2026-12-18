import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Unified Network Locks Service interfacing with the Android platform.
/// Manages MulticastLock, WifiLock (FULL_LOW_LATENCY / FULL_HIGH_PERF),
/// and WakeLock with idempotent lifecycles.
class NetworkLocksService {
  static const MethodChannel _channel =
      MethodChannel('com.beside.app/network_locks');

  static void Function(String event)? _onNetworkChanged;
  static bool _handlerRegistered = false;

  /// Registers a callback invoked when Android ConnectivityManager reports
  /// a Wi-Fi / Ethernet network availability, loss, or link-property change.
  static void setNetworkChangeHandler(void Function(String event)? handler) {
    _onNetworkChanged = handler;
    if (_handlerRegistered) return;
    _handlerRegistered = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onNetworkChanged') {
        final args = call.arguments;
        final event =
            (args is Map ? args['event']?.toString() : null) ?? 'changed';
        _onNetworkChanged?.call(event);
      }
    });
  }

  static bool _isAndroid() {
    return !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  }

  /// Acquires Android WifiManager.MulticastLock idempotently.
  static Future<bool> acquireMulticast() async {
    if (!_isAndroid()) {
      debugPrint('NetworkLocksService.acquireMulticast: no-op on desktop (AC power)');
      return true;
    }
    try {
      final res = await _channel.invokeMethod<bool>('acquireMulticast');
      return res ?? false;
    } on MissingPluginException {
      return true;
    } catch (e) {
      debugPrint('NetworkLocksService.acquireMulticast error: $e');
      return false;
    }
  }

  /// Releases Android WifiManager.MulticastLock idempotently.
  static Future<bool> releaseMulticast() async {
    if (!_isAndroid()) return false;
    try {
      final res = await _channel.invokeMethod<bool>('releaseMulticast');
      return res ?? false;
    } on MissingPluginException {
      return false;
    } catch (e) {
      debugPrint('NetworkLocksService.releaseMulticast error: $e');
      return false;
    }
  }

  /// Checks whether MulticastLock is currently held.
  static Future<bool> isMulticastHeld() async {
    if (!_isAndroid()) return false;
    try {
      final res = await _channel.invokeMethod<bool>('isMulticastHeld');
      return res ?? false;
    } on MissingPluginException {
      return false;
    } catch (e) {
      return false;
    }
  }

  /// Acquires transfer locks (WifiLock + partial WakeLock) idempotently.
  /// Strictly held ONLY during active transfers.
  static Future<bool> acquireTransferLocks() async {
    if (!_isAndroid()) {
      debugPrint('NetworkLocksService.acquireTransferLocks: no-op on desktop (AC power)');
      return true;
    }
    try {
      final res = await _channel.invokeMethod<bool>('acquireTransferLocks');
      return res ?? false;
    } on MissingPluginException {
      return true;
    } catch (e) {
      debugPrint('NetworkLocksService.acquireTransferLocks error: $e');
      return false;
    }
  }

  /// Releases transfer locks (WifiLock + partial WakeLock) idempotently.
  static Future<bool> releaseTransferLocks() async {
    if (!_isAndroid()) return false;
    try {
      final res = await _channel.invokeMethod<bool>('releaseTransferLocks');
      return res ?? false;
    } on MissingPluginException {
      return false;
    } catch (e) {
      debugPrint('NetworkLocksService.releaseTransferLocks error: $e');
      return false;
    }
  }

  /// Checks whether transfer locks are held.
  static Future<bool> areTransferLocksHeld() async {
    if (!_isAndroid()) return false;
    try {
      final res = await _channel.invokeMethod<bool>('areTransferLocksHeld');
      return res ?? false;
    } on MissingPluginException {
      return false;
    } catch (e) {
      return false;
    }
  }

  /// Releases all locks and clears references.
  static Future<bool> releaseAll() async {
    if (!_isAndroid()) return true;
    try {
      final res = await _channel.invokeMethod<bool>('releaseAll');
      return res ?? false;
    } on MissingPluginException {
      return true;
    } catch (e) {
      debugPrint('NetworkLocksService.releaseAll error: $e');
      return false;
    }
  }

  /// Sets whether background visibility is enabled (starts/stops BesideForegroundService).
  static Future<bool> setBackgroundVisibility(bool enabled) async {
    if (!_isAndroid()) return enabled;
    try {
      final res = await _channel.invokeMethod<bool>(
        'setBackgroundVisibility',
        {'enabled': enabled},
      );
      return res ?? enabled;
    } on MissingPluginException {
      return enabled;
    } catch (e) {
      return enabled;
    }
  }

  /// Returns true if Android battery optimizations are ignored for Beside.
  static Future<bool> isIgnoringBatteryOptimizations() async {
    if (!_isAndroid()) return true;
    try {
      final res =
          await _channel.invokeMethod<bool>('isIgnoringBatteryOptimizations');
      return res ?? true;
    } on MissingPluginException {
      return true;
    } catch (e) {
      return true;
    }
  }

  /// Opens the Android system battery optimization prompt/settings for Beside.
  static Future<bool> requestIgnoreBatteryOptimizations() async {
    if (!_isAndroid()) return true;
    try {
      final res = await _channel
          .invokeMethod<bool>('requestIgnoreBatteryOptimizations');
      return res ?? false;
    } on MissingPluginException {
      return true;
    } catch (e) {
      debugPrint(
          'NetworkLocksService.requestIgnoreBatteryOptimizations error: $e');
      return false;
    }
  }
}
