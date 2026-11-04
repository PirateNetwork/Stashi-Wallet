//! Exercise the upstream time arithmetic used during Tor bootstrap on each OS.

use saturating_time::SaturatingTime;
use std::sync::mpsc;
use std::time::{Duration, Instant, SystemTime};

#[test]
fn upstream_time_limits_terminate_and_saturate() {
    // A stuck boundary search must fail the test instead of hanging the runner.
    // Windows rounds sub-100ns adjustments, including some at time boundaries.
    const DEADLINE: Duration = Duration::from_secs(5);
    const BOUNDARY_STEP: Duration = Duration::from_secs(1);
    let (done, completed) = mpsc::channel();
    let worker = std::thread::spawn(move || {
        let epoch = SystemTime::UNIX_EPOCH;
        assert_eq!(epoch.saturating_sub(BOUNDARY_STEP), epoch - BOUNDARY_STEP);
        assert_eq!(epoch.saturating_add(BOUNDARY_STEP), epoch + BOUNDARY_STEP);

        let earliest = SystemTime::min_value();
        let latest = SystemTime::max_value();
        assert!(earliest.checked_sub(BOUNDARY_STEP).is_none());
        assert!(latest.checked_add(BOUNDARY_STEP).is_none());
        assert_eq!(earliest.saturating_sub(BOUNDARY_STEP), earliest);
        assert_eq!(latest.saturating_add(BOUNDARY_STEP), latest);

        let first_instant = Instant::min_value();
        let last_instant = Instant::max_value();
        assert!(first_instant.checked_sub(BOUNDARY_STEP).is_none());
        assert!(last_instant.checked_add(BOUNDARY_STEP).is_none());
        assert_eq!(first_instant.saturating_sub(BOUNDARY_STEP), first_instant);
        assert_eq!(last_instant.saturating_add(BOUNDARY_STEP), last_instant);
        done.send(()).expect("test is waiting for completion");
    });
    completed
        .recv_timeout(DEADLINE)
        .expect("Tor time arithmetic must finish without a boundary-search loop");
    worker.join().expect("time arithmetic assertions passed");
}
