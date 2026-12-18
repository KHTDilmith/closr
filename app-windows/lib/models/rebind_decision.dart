/// Action decided by [RebindDecisionEvaluator].
enum RebindAction {
  /// No rebind needed (binding healthy or waiting on hysteresis/cooldown).
  none,

  /// Binding confirmed stale and safe to rebind now.
  rebindNow,

  /// Binding confirmed stale, but rebind deferred because an active transfer is in progress.
  deferTransferInProgress,
}

/// Pure evaluation logic for listener rebind and discovery recovery decisions.
/// Ensures Beside never thrashes interfaces or terminates in-flight transfers.
class RebindDecisionEvaluator {
  /// Minimum cooldown interval between two consecutive rebinds (prevents thrashing).
  static const Duration defaultMinRebindInterval = Duration(seconds: 15);

  /// Number of consecutive stale checks required before triggering a rebind (hysteresis).
  static const int defaultRequiredConsecutiveChecks = 2;

  /// Evaluates whether a listener should be rebound.
  ///
  /// Invariants:
  /// 1. If [isStale] is false, never rebinds ([RebindAction.none]).
  /// 2. If [consecutiveStaleCount] < [requiredChecks], waits for hysteresis ([RebindAction.none]).
  /// 3. If [lastRebindAt] was within [minInterval], respects cooldown ([RebindAction.none]).
  /// 4. If [isTransferActive] is true, never kills the transfer ([RebindAction.deferTransferInProgress]).
  /// 5. Otherwise, returns [RebindAction.rebindNow].
  static RebindAction evaluate({
    required bool isStale,
    required int consecutiveStaleCount,
    required bool isTransferActive,
    required DateTime? lastRebindAt,
    required DateTime now,
    Duration minInterval = defaultMinRebindInterval,
    int requiredChecks = defaultRequiredConsecutiveChecks,
  }) {
    if (!isStale) {
      return RebindAction.none;
    }
    if (consecutiveStaleCount < requiredChecks) {
      return RebindAction.none;
    }
    if (lastRebindAt != null && now.difference(lastRebindAt) < minInterval) {
      return RebindAction.none;
    }
    if (isTransferActive) {
      return RebindAction.deferTransferInProgress;
    }
    return RebindAction.rebindNow;
  }
}
