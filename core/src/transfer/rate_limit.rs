use std::sync::atomic::{AtomicBool, Ordering};
use std::time::Duration;
use tokio::time::Instant;

/// Manages the pairing window for a Beside node.
/// Enforces Amendment 3:
/// - Window opens for a specified duration (60 seconds by default).
/// - Window allows EXACTLY ONE connection attempt.
/// - Closes immediately after the first attempt completes, fails, or is declined.
#[derive(Debug)]
pub struct PairingWindow {
    deadline: Instant,
    attempt_claimed: AtomicBool,
    explicitly_closed: AtomicBool,
}

impl PairingWindow {
    pub fn new(timeout: Duration) -> Self {
        Self {
            deadline: Instant::now() + timeout,
            attempt_claimed: AtomicBool::new(false),
            explicitly_closed: AtomicBool::new(false),
        }
    }

    /// Checks if the pairing window is currently open and has not yet had an attempt claimed.
    pub fn is_open(&self) -> bool {
        if self.explicitly_closed.load(Ordering::SeqCst) {
            return false;
        }
        if self.attempt_claimed.load(Ordering::SeqCst) {
            return false;
        }
        Instant::now() < self.deadline
    }

    /// Atomically claims the single allowed pairing attempt.
    /// Returns `true` if this caller claimed the single allowed attempt before expiration.
    /// Returns `false` if already claimed, closed, or expired.
    pub fn claim_attempt(&self) -> bool {
        if self.explicitly_closed.load(Ordering::SeqCst) {
            return false;
        }
        if Instant::now() >= self.deadline {
            return false;
        }
        // Exactly one attempt allowed: compare_exchange false -> true
        self.attempt_claimed
            .compare_exchange(false, true, Ordering::SeqCst, Ordering::SeqCst)
            .is_ok()
    }

    /// Explicitly closes the pairing window.
    pub fn close(&self) {
        self.explicitly_closed.store(true, Ordering::SeqCst);
    }

    /// Returns the remaining duration until the window expires, or Duration::ZERO if expired.
    pub fn remaining_time(&self) -> Duration {
        if self.explicitly_closed.load(Ordering::SeqCst)
            || self.attempt_claimed.load(Ordering::SeqCst)
        {
            return Duration::ZERO;
        }
        let now = Instant::now();
        if now < self.deadline {
            self.deadline - now
        } else {
            Duration::ZERO
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn test_pairing_window_single_attempt() {
        let window = PairingWindow::new(Duration::from_secs(60));
        assert!(window.is_open());

        // First attempt claims successfully
        assert!(window.claim_attempt());

        // Second attempt is immediately rejected (rate limited / window closed)
        assert!(!window.is_open());
        assert!(!window.claim_attempt());
    }

    #[tokio::test]
    async fn test_pairing_window_explicit_close() {
        let window = PairingWindow::new(Duration::from_secs(60));
        assert!(window.is_open());
        window.close();
        assert!(!window.is_open());
        assert!(!window.claim_attempt());
    }

    #[tokio::test]
    async fn test_pairing_window_timeout_paused_time() {
        // Amendment 6: Use paused time for timeout tests, and say in PROGRESS.md that this proves
        // logic, not real clocks.
        tokio::time::pause();

        let window = PairingWindow::new(Duration::from_secs(60));
        assert!(window.is_open());
        assert!(window.remaining_time() > Duration::from_secs(50));

        // Advance paused time by 61 seconds
        tokio::time::advance(Duration::from_secs(61)).await;

        assert!(!window.is_open());
        assert_eq!(window.remaining_time(), Duration::ZERO);
        assert!(
            !window.claim_attempt(),
            "Expired window must reject attempts"
        );
    }
}
