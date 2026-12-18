import 'network_locks.dart';

/// Service interfacing with the Android platform to acquire and release
/// the WifiManager.MulticastLock for reliable mDNS packet reception.
/// Delegates to the unified [NetworkLocksService].
class MulticastLockService {
  /// Acquires the Android WifiManager.MulticastLock idempotently.
  static Future<bool> acquire() => NetworkLocksService.acquireMulticast();

  /// Releases the Android WifiManager.MulticastLock idempotently.
  static Future<bool> release() => NetworkLocksService.releaseMulticast();

  /// Checks whether the lock is currently held.
  static Future<bool> isHeld() => NetworkLocksService.isMulticastHeld();
}
