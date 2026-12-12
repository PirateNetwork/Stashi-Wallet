//! Sync progress tracking with ETA calculation and performance counters

use parking_lot::RwLock;
use std::sync::Arc;
use std::time::{Duration, Instant};

/// Sync stage
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SyncStage {
    /// Fetching headers
    Headers,
    /// Scanning notes
    Notes,
    /// Building witness tree
    Witness,
    /// Verifying chain
    Verify,
    /// Preparing local state and the server connection
    Preparing,
    /// Fetching the birthday commitment-tree state
    TreeState,
    /// Complete
    Complete,
    /// Rebuilding local witness data
    Repair,
    /// A completed repair failed validation
    RepairBlocked,
}

impl SyncStage {
    /// Get display name
    pub fn name(&self) -> &'static str {
        match self {
            Self::Headers => "Fetching Headers",
            Self::Notes => "Scanning Notes",
            Self::Witness => "Building Witnesses",
            Self::Verify => "Synching Chain",
            Self::Preparing => "Preparing Sync",
            Self::TreeState => "Fetching Commitment Tree State",
            Self::Complete => "Synced",
            Self::Repair => "Repairing wallet",
            Self::RepairBlocked => "Repair paused",
        }
    }
}

/// Performance counters snapshot
#[derive(Debug, Clone, Default)]
pub struct PerfCountersSnapshot {
    /// Total notes decrypted (matched wallet)
    pub notes_decrypted: u64,
    /// Last batch processing time in milliseconds
    pub last_batch_ms: u64,
    /// Average batch processing time in milliseconds
    pub avg_batch_ms: u64,
    /// Total commitments applied to frontier
    pub commitments_applied: u64,
}

/// Sync progress
#[derive(Debug, Clone)]
pub struct SyncProgress {
    inner: Arc<RwLock<ProgressInner>>,
}

#[derive(Debug, Clone)]
struct ProgressInner {
    current_height: u64,
    target_height: u64,
    /// Height immediately before the first block in the scan.
    base_height: u64,
    stage: SyncStage,
    repairing: bool,
    start_time: Option<Instant>,
    last_update: Option<Instant>,
    eta_last_update: Option<Instant>,
    eta_last_height: u64,
    eta_seconds: Option<u64>,
    blocks_per_second: f64,
    last_checkpoint: Option<u64>,
    // Performance counters
    notes_decrypted: u64,
    last_batch_ms: u64,
    total_batch_ms: u64,
    batch_count: u64,
    commitments_applied: u64,
    /// A new foreground session requires a tip query begun after this instant.
    tip_observation_required_after: Instant,
    verified_tip_request_started_at: Option<Instant>,
}

impl ProgressInner {
    fn start(&mut self, base_height: u64) {
        let now = Instant::now();
        self.start_time = Some(now);
        self.last_update = Some(now);
        self.eta_last_update = Some(now);
        self.base_height = base_height;
        self.eta_last_height = self.current_height;
        self.eta_seconds = None;
        self.blocks_per_second = 0.0;
        // Reset perf counters
        self.notes_decrypted = 0;
        self.last_batch_ms = 0;
        self.total_batch_ms = 0;
        self.batch_count = 0;
        self.commitments_applied = 0;
    }

    fn percentage(&self) -> f64 {
        if self.target_height == 0 {
            return 0.0;
        }
        if self.current_height >= self.target_height {
            return 100.0;
        }
        if self.target_height <= self.base_height {
            return 0.0;
        }

        let total = self.target_height - self.base_height;
        let done = self.current_height.saturating_sub(self.base_height);

        (done as f64 / total as f64) * 100.0
    }
}

impl SyncProgress {
    /// Create new progress tracker
    pub fn new() -> Self {
        Self {
            inner: Arc::new(RwLock::new(ProgressInner {
                current_height: 0,
                target_height: 0,
                base_height: 0,
                stage: SyncStage::Headers,
                repairing: false,
                start_time: None,
                last_update: None,
                eta_last_update: None,
                eta_last_height: 0,
                eta_seconds: None,
                blocks_per_second: 0.0,
                last_checkpoint: None,
                notes_decrypted: 0,
                last_batch_ms: 0,
                total_batch_ms: 0,
                batch_count: 0,
                commitments_applied: 0,
                tip_observation_required_after: Instant::now(),
                verified_tip_request_started_at: None,
            })),
        }
    }

    /// Start a new range immediately after the current height.
    pub fn start(&self) {
        let mut inner = self.inner.write();
        let base_height = inner.current_height;
        inner.start(base_height);
    }

    /// Publish the inclusive scan bounds and the first block still to scan.
    ///
    /// Blocks scanned by an earlier session count towards the percentage, but
    /// only blocks processed in this session contribute to the rate and ETA.
    pub(crate) fn prepare_scan(&self, first_height: u64, next_height: u64, target_height: u64) {
        let mut inner = self.inner.write();
        inner.current_height = next_height.saturating_sub(1);
        inner.target_height = target_height;
        inner.stage = SyncStage::Preparing;
        // A repair can require history preceding the wallet birthday.
        inner.start(first_height.min(next_height).saturating_sub(1));
    }

    /// Update current height
    pub fn set_current(&self, height: u64) {
        self.inner.write().current_height = height;
    }

    /// Set target height
    pub fn set_target(&self, height: u64) {
        self.inner.write().target_height = height;
    }

    /// Require the next completion observation to include a new server check.
    ///
    /// This only affects session freshness; scan progress, validation and spend
    /// eligibility are unchanged. Cloned progress handles share the obligation.
    pub fn require_fresh_tip_observation(&self) {
        self.inner.write().tip_observation_required_after = Instant::now();
    }

    /// Whether a server request belonging to this session has succeeded.
    pub(crate) fn has_fresh_tip_observation(&self) -> bool {
        let inner = self.inner.read();
        inner
            .verified_tip_request_started_at
            .is_some_and(|started_at| started_at > inner.tip_observation_required_after)
    }

    /// Record a successful, validated tip query after publishing its target and
    /// scan stage. A request begun before a foreground session cannot establish
    /// freshness for that session, even if its response arrives afterwards.
    pub(crate) fn record_verified_tip_observation(
        &self,
        request_started_at: Instant,
        verified_tip_height: u64,
    ) {
        let mut inner = self.inner.write();
        // A lagging server cannot validate the local resume tip. The engine
        // deliberately postpones reorg handling there; keep freshness pending.
        if verified_tip_height < inner.current_height {
            inner.verified_tip_request_started_at = None;
            return;
        }
        inner.verified_tip_request_started_at = Some(
            inner
                .verified_tip_request_started_at
                .map_or(request_started_at, |previous| {
                    previous.max(request_started_at)
                }),
        );
    }

    /// Whether a Complete snapshot still describes the current progress and a
    /// tip query belonging to this foreground session. Check all facts under
    /// one lock so publishing a newer target cannot validate an older snapshot.
    pub fn completion_observation_is_current(&self, local_height: u64, target_height: u64) -> bool {
        let inner = self.inner.read();
        inner.stage == SyncStage::Complete
            && !inner.repairing
            && inner.target_height > 0
            && inner.current_height >= inner.target_height
            && inner.current_height == local_height
            && inner.target_height == target_height
            && inner
                .verified_tip_request_started_at
                .is_some_and(|started_at| started_at > inner.tip_observation_required_after)
    }

    /// Set stage
    pub fn set_stage(&self, stage: SyncStage) {
        self.inner.write().stage = stage;
    }

    /// Keep repair visible while individual batches fetch, scan, and persist.
    pub(crate) fn set_repairing(&self) {
        self.inner.write().repairing = true;
    }

    /// Set last checkpoint
    pub fn set_checkpoint(&self, height: u64) {
        self.inner.write().last_checkpoint = Some(height);
    }

    /// Update ETA calculation
    pub fn update_eta(&self) {
        let mut inner = self.inner.write();

        let now = Instant::now();
        if inner.eta_last_update.is_none() {
            inner.eta_last_update = Some(now);
            inner.eta_last_height = inner.current_height;
            inner.last_update = Some(now);
            return;
        }

        let last_eta_update = inner.eta_last_update.unwrap_or(now);
        let elapsed = now.duration_since(last_eta_update).as_secs_f64();
        let blocks_advanced = inner.current_height.saturating_sub(inner.eta_last_height);

        // Estimate throughput from recent progress deltas only, so ETA stays
        // responsive and does not include idle/cancel-wait downtime.
        if blocks_advanced > 0 && elapsed > 0.0 {
            let instant_blocks_per_second = blocks_advanced as f64 / elapsed;
            inner.blocks_per_second = if inner.blocks_per_second > 0.0 {
                (inner.blocks_per_second * 0.7) + (instant_blocks_per_second * 0.3)
            } else {
                instant_blocks_per_second
            };
            inner.eta_last_height = inner.current_height;
            inner.eta_last_update = Some(now);
        } else if elapsed >= 5.0 {
            // Avoid stale timestamps causing future ETA spikes.
            inner.eta_last_height = inner.current_height;
            inner.eta_last_update = Some(now);
        }

        let blocks_remaining = inner.target_height.saturating_sub(inner.current_height);
        if blocks_remaining == 0 {
            inner.eta_seconds = Some(0);
        } else if inner.blocks_per_second > 0.0 {
            inner.eta_seconds =
                Some((blocks_remaining as f64 / inner.blocks_per_second).ceil() as u64);
        } else {
            inner.eta_seconds = None;
        }

        inner.last_update = Some(now);
    }

    /// Get progress percentage
    pub fn percentage(&self) -> f64 {
        self.inner.read().percentage()
    }

    /// Get current height
    pub fn current_height(&self) -> u64 {
        self.inner.read().current_height
    }

    /// Get target height
    pub fn target_height(&self) -> u64 {
        self.inner.read().target_height
    }

    /// Get current stage
    pub fn stage(&self) -> SyncStage {
        let inner = self.inner.read();
        if inner.repairing && inner.stage != SyncStage::RepairBlocked {
            SyncStage::Repair
        } else {
            inner.stage
        }
    }

    /// Get ETA in seconds
    pub fn eta_seconds(&self) -> Option<u64> {
        self.inner.read().eta_seconds
    }

    /// Get blocks per second
    pub fn blocks_per_second(&self) -> f64 {
        self.inner.read().blocks_per_second
    }

    /// Get last checkpoint height
    pub fn last_checkpoint(&self) -> Option<u64> {
        self.inner.read().last_checkpoint
    }

    /// Get elapsed time
    pub fn elapsed(&self) -> Option<Duration> {
        self.inner.read().start_time.map(|start| start.elapsed())
    }

    // ========================================================================
    // Performance Counters
    // ========================================================================

    /// Record batch completion with perf metrics
    pub fn record_batch(&self, notes: u64, commitments: u64, duration_ms: u64) {
        let mut inner = self.inner.write();
        inner.notes_decrypted += notes;
        inner.commitments_applied += commitments;
        inner.last_batch_ms = duration_ms;
        inner.total_batch_ms += duration_ms;
        inner.batch_count += 1;
    }

    /// Get notes decrypted count
    pub fn notes_decrypted(&self) -> u64 {
        self.inner.read().notes_decrypted
    }

    /// Get last batch processing time in ms
    pub fn last_batch_ms(&self) -> u64 {
        self.inner.read().last_batch_ms
    }

    /// Get average batch processing time in ms
    pub fn avg_batch_ms(&self) -> u64 {
        let inner = self.inner.read();
        if inner.batch_count == 0 {
            return 0;
        }
        inner.total_batch_ms / inner.batch_count
    }

    /// Get total commitments applied
    pub fn commitments_applied(&self) -> u64 {
        self.inner.read().commitments_applied
    }

    /// Get perf counters snapshot
    pub fn perf_snapshot(&self) -> PerfCountersSnapshot {
        let inner = self.inner.read();
        PerfCountersSnapshot {
            notes_decrypted: inner.notes_decrypted,
            last_batch_ms: inner.last_batch_ms,
            avg_batch_ms: if inner.batch_count > 0 {
                inner.total_batch_ms / inner.batch_count
            } else {
                0
            },
            commitments_applied: inner.commitments_applied,
        }
    }

    /// Publish successful validation at the target without changing the scan cursor.
    pub fn complete(&self) {
        let mut inner = self.inner.write();
        if inner.target_height == 0 || inner.current_height < inner.target_height {
            return;
        }
        inner.stage = SyncStage::Complete;
        inner.repairing = false;
        inner.eta_seconds = Some(0);
    }

    /// Check if complete
    pub fn is_complete(&self) -> bool {
        self.stage() == SyncStage::Complete
    }

    /// Get summary string
    pub fn summary(&self) -> String {
        let inner = self.inner.read();

        let eta_str = match inner.eta_seconds {
            Some(secs) if secs > 0 => format!("ETA: {}m {}s", secs / 60, secs % 60),
            _ => "ETA: calculating...".to_string(),
        };

        format!(
            "{} | {}/{} ({:.1}%) | {:.1} blocks/s | {}",
            inner.stage.name(),
            inner.current_height,
            inner.target_height,
            inner.percentage(),
            inner.blocks_per_second,
            eta_str
        )
    }
}

impl Default for SyncProgress {
    fn default() -> Self {
        Self::new()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn completion_requires_a_tip_request_from_the_current_observation() {
        let progress = SyncProgress::new();
        progress.set_target(100);
        progress.set_current(100);
        progress.complete();
        assert!(!progress.completion_observation_is_current(100, 100));

        let stale_request =
            progress.inner.read().tip_observation_required_after + Duration::from_secs(1);
        progress.record_verified_tip_observation(stale_request, 99);
        assert!(!progress.completion_observation_is_current(100, 100));
        progress.record_verified_tip_observation(stale_request, 100);
        assert!(progress.completion_observation_is_current(100, 100));
        progress.record_verified_tip_observation(stale_request, 99);
        assert!(!progress.completion_observation_is_current(100, 100));
        progress.record_verified_tip_observation(stale_request, 100);

        // Model a foreground boundary after an old request began. Returning
        // that request later cannot satisfy the new observation, nor can simply
        // re-publishing Complete without another successful server response.
        progress.inner.write().tip_observation_required_after =
            stale_request + Duration::from_secs(1);
        let clone = progress.clone();
        clone.record_verified_tip_observation(stale_request, 100);
        clone.complete();
        assert!(!progress.completion_observation_is_current(100, 100));

        clone.record_verified_tip_observation(stale_request + Duration::from_secs(1), 100);
        assert!(!progress.completion_observation_is_current(100, 100));

        clone.record_verified_tip_observation(stale_request + Duration::from_secs(2), 100);
        assert!(progress.completion_observation_is_current(100, 100));
        assert!(!progress.completion_observation_is_current(99, 100));
        assert!(!progress.completion_observation_is_current(100, 99));
    }

    #[test]
    fn a_fresh_tip_never_completes_pending_scan_or_repair_work() {
        let progress = SyncProgress::new();
        progress.set_target(100);
        progress.set_current(100);
        progress.complete();
        let observed_at =
            progress.inner.read().tip_observation_required_after + Duration::from_secs(1);
        progress.record_verified_tip_observation(observed_at, 100);
        assert!(progress.completion_observation_is_current(100, 100));

        // Publish a discovered backlog before acknowledging its observation.
        // Matching the earlier Complete snapshot must now fail.
        progress.set_target(200);
        progress.set_stage(SyncStage::Headers);
        progress.record_verified_tip_observation(Instant::now(), 200);
        assert!(!progress.completion_observation_is_current(100, 100));
        assert!(!progress.completion_observation_is_current(100, 200));

        progress.set_current(200);
        progress.set_stage(SyncStage::Verify);
        assert!(!progress.completion_observation_is_current(200, 200));
        progress.complete();
        assert!(progress.completion_observation_is_current(200, 200));
        progress.set_repairing();
        assert!(!progress.completion_observation_is_current(200, 200));
    }

    #[test]
    fn test_progress_creation() {
        let progress = SyncProgress::new();
        assert_eq!(progress.current_height(), 0);
        assert_eq!(progress.target_height(), 0);
    }

    #[test]
    fn resuming_a_scan_keeps_its_range_and_restarts_rate_measurement() {
        let progress = SyncProgress::new();
        progress.prepare_scan(101, 101, 1_000);
        assert_eq!(progress.percentage(), 0.0);
        progress.set_current(550);
        assert_eq!(progress.percentage(), 50.0);

        progress.prepare_scan(101, 551, 1_000);
        assert_eq!(progress.percentage(), 50.0);
        assert!(progress.summary().contains("(50.0%)"));
        assert_eq!(progress.inner.read().eta_last_height, 550);
        assert_eq!(progress.eta_seconds(), None);
        assert!(!progress.is_complete());

        progress.set_target(1_100);
        assert_eq!(progress.percentage(), 45.0);
        progress.set_current(500);
        assert_eq!(progress.percentage(), 40.0);

        // A new range beginning here has no work in common with the old one.
        progress.start();
        assert_eq!(progress.percentage(), 0.0);
    }

    #[test]
    fn a_replay_before_the_birthday_counts_the_earlier_work() {
        let progress = SyncProgress::new();
        progress.prepare_scan(501, 101, 900);
        assert_eq!(progress.percentage(), 0.0);
        progress.set_current(300);
        assert_eq!(progress.percentage(), 25.0);
    }

    #[test]
    fn test_stage_names() {
        assert_eq!(SyncStage::Headers.name(), "Fetching Headers");
        assert_eq!(SyncStage::Notes.name(), "Scanning Notes");
        assert_eq!(SyncStage::Witness.name(), "Building Witnesses");
        assert_eq!(SyncStage::Verify.name(), "Synching Chain");
        assert_eq!(SyncStage::Preparing.name(), "Preparing Sync");
        assert_eq!(
            SyncStage::TreeState.name(),
            "Fetching Commitment Tree State"
        );
        assert_eq!(SyncStage::Complete.name(), "Synced");
    }

    #[test]
    fn test_completion() {
        let progress = SyncProgress::new();
        progress.set_target(100);
        progress.set_current(0);

        assert!(!progress.is_complete());

        progress.complete();
        assert_eq!(progress.current_height(), 0);
        assert!(!progress.is_complete());
        progress.set_current(100);
        assert!(!progress.is_complete());
        progress.complete();
        assert!(progress.is_complete());
        assert_eq!(progress.stage(), SyncStage::Complete);
    }

    #[test]
    fn test_summary_string() {
        let progress = SyncProgress::new();
        progress.set_target(1000);
        progress.set_current(500);
        progress.start();

        let summary = progress.summary();
        assert!(summary.contains("500"));
        assert!(summary.contains("1000"));
    }
}
