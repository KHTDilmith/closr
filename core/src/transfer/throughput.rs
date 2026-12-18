use crate::error::ProtocolError;
use std::time::{Duration, Instant};

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ThroughputFloorConfig {
    pub window_duration: Duration,
    pub min_bytes_per_window: u64,
    pub max_consecutive_breaches: u32,
}

impl Default for ThroughputFloorConfig {
    fn default() -> Self {
        Self {
            window_duration: Duration::from_secs(60),
            min_bytes_per_window: 1024 * 1024, // 1 MB / 60s floor (~17 KB/s)
            max_consecutive_breaches: 2,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum TransferProgressEvent {
    SluggishStream {
        bytes_in_window: u64,
        window_duration: Duration,
        consecutive_breaches: u32,
        current_speed_bps: u64,
    },
    Progress {
        bytes_transferred: u64,
        total_bytes: u64,
    },
}

pub struct ThroughputMonitor {
    config: Option<ThroughputFloorConfig>,
    window_start: Instant,
    bytes_in_current_window: u64,
    consecutive_breaches: u32,
    total_bytes_transferred: u64,
    total_expected_bytes: u64,
}

impl ThroughputMonitor {
    pub fn new(total_expected_bytes: u64, config: Option<ThroughputFloorConfig>) -> Self {
        Self {
            config,
            window_start: Instant::now(),
            bytes_in_current_window: 0,
            consecutive_breaches: 0,
            total_bytes_transferred: 0,
            total_expected_bytes,
        }
    }

    /// Record newly read/written bytes. Returns an optional progress or sluggish event,
    /// or returns ProtocolError::ThroughputFloorBreached if consecutive breaches reach the threshold.
    pub fn on_bytes_transferred(
        &mut self,
        n: usize,
    ) -> Result<Option<TransferProgressEvent>, ProtocolError> {
        let n = n as u64;
        self.bytes_in_current_window += n;
        self.total_bytes_transferred += n;

        if let Some(ref config) = self.config {
            let elapsed = self.window_start.elapsed();
            if elapsed >= config.window_duration {
                let bytes = self.bytes_in_current_window;
                let elapsed_secs = elapsed.as_secs().max(1);
                let speed_bps = bytes / elapsed_secs;

                // Reset rolling window
                self.window_start = Instant::now();
                self.bytes_in_current_window = 0;

                if bytes < config.min_bytes_per_window {
                    self.consecutive_breaches += 1;
                    let event = TransferProgressEvent::SluggishStream {
                        bytes_in_window: bytes,
                        window_duration: config.window_duration,
                        consecutive_breaches: self.consecutive_breaches,
                        current_speed_bps: speed_bps,
                    };

                    if self.consecutive_breaches >= config.max_consecutive_breaches {
                        let floor_bps =
                            config.min_bytes_per_window / config.window_duration.as_secs().max(1);
                        return Err(ProtocolError::ThroughputFloorBreached {
                            floor_bytes_per_sec: floor_bps,
                            consecutive_windows: self.consecutive_breaches,
                            actual_bytes_per_sec: speed_bps,
                        });
                    }

                    return Ok(Some(event));
                } else {
                    // Recovered! Reset consecutive breach count
                    self.consecutive_breaches = 0;
                }
            }
        }

        Ok(Some(TransferProgressEvent::Progress {
            bytes_transferred: self.total_bytes_transferred,
            total_bytes: self.total_expected_bytes,
        }))
    }

    pub fn total_transferred(&self) -> u64 {
        self.total_bytes_transferred
    }

    pub fn consecutive_breaches(&self) -> u32 {
        self.consecutive_breaches
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_throughput_monitor_normal_progress() {
        let mut monitor = ThroughputMonitor::new(1000, None);
        let res = monitor.on_bytes_transferred(100).unwrap();
        assert_eq!(
            res,
            Some(TransferProgressEvent::Progress {
                bytes_transferred: 100,
                total_bytes: 1000,
            })
        );
        assert_eq!(monitor.total_transferred(), 100);
    }

    #[test]
    fn test_throughput_monitor_breaches_after_two_windows() {
        let config = ThroughputFloorConfig {
            window_duration: Duration::from_millis(50),
            min_bytes_per_window: 1000,
            max_consecutive_breaches: 2,
        };
        let mut monitor = ThroughputMonitor::new(10_000, Some(config));

        // Window 1: transfer only 10 bytes and sleep past 50ms
        monitor.on_bytes_transferred(10).unwrap();
        std::thread::sleep(Duration::from_millis(60));

        let ev1 = monitor.on_bytes_transferred(10).unwrap();
        assert!(matches!(
            ev1,
            Some(TransferProgressEvent::SluggishStream {
                consecutive_breaches: 1,
                ..
            })
        ));
        assert_eq!(monitor.consecutive_breaches(), 1);

        // Window 2: transfer another 10 bytes and sleep past 50ms
        std::thread::sleep(Duration::from_millis(60));
        let ev2 = monitor.on_bytes_transferred(10);
        assert!(matches!(
            ev2,
            Err(ProtocolError::ThroughputFloorBreached {
                consecutive_windows: 2,
                ..
            })
        ));
    }

    #[test]
    fn test_throughput_monitor_recovery_resets_consecutive_counter() {
        let config = ThroughputFloorConfig {
            window_duration: Duration::from_millis(50),
            min_bytes_per_window: 1000,
            max_consecutive_breaches: 2,
        };
        let mut monitor = ThroughputMonitor::new(10_000, Some(config));

        // Window 1: below floor
        monitor.on_bytes_transferred(10).unwrap();
        std::thread::sleep(Duration::from_millis(60));
        let ev1 = monitor.on_bytes_transferred(10).unwrap();
        assert!(matches!(
            ev1,
            Some(TransferProgressEvent::SluggishStream {
                consecutive_breaches: 1,
                ..
            })
        ));

        // Window 2: above floor (1500 bytes)
        monitor.on_bytes_transferred(1500).unwrap();
        std::thread::sleep(Duration::from_millis(60));
        let ev2 = monitor.on_bytes_transferred(10).unwrap();
        // Should have reset counter
        assert_eq!(monitor.consecutive_breaches(), 0);
        assert!(matches!(ev2, Some(TransferProgressEvent::Progress { .. })));
    }
}
