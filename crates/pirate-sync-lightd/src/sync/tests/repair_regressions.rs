use super::resume_regressions::checkpoint_batches;
use super::*;

#[tokio::test]
async fn reaching_tip_requires_committed_scan_and_completed_key_replay() {
    let (_file, db, sink) = shardtree_test_database("validation-phase", 132);
    let tip = 152_903u64;
    SyncEngine::create_checkpoint_with_db(&db, u32::try_from(tip).unwrap()).unwrap();
    SyncEngine::save_sync_state_with_db(&sink, 152_855, tip, tip, tip, &[], true, &db).unwrap();
    let engine = engine_with_storage(sink);
    {
        let progress = engine.progress.write().await;
        progress.set_current(tip);
        progress.set_target(tip);
    }

    let storage = SyncStateStorage::new(&db);
    storage.mark_scan_writes_pending().unwrap();
    assert!(engine
        .check_witnesses_and_queue_rescans(tip, Some(&db), None)
        .await
        .is_err());
    assert_eq!(engine.progress.read().await.stage(), SyncStage::Verify);
    storage.save_sync_progress(&[], tip, tip, tip, 100).unwrap();

    let spendability = SpendabilityStateStorage::new(&db);
    let mut state = spendability.load_state().unwrap();
    state.rescan_required = true;
    state.required_rescan_from_height = 152_855;
    spendability.save_state(&state).unwrap();
    assert!(engine
        .check_witnesses_and_queue_rescans(tip, Some(&db), None)
        .await
        .unwrap()
        .is_none());
    assert_eq!(engine.progress.read().await.stage(), SyncStage::Verify);

    state.rescan_required = false;
    state.required_rescan_from_height = 0;
    spendability.save_state(&state).unwrap();
    assert!(engine
        .check_witnesses_and_queue_rescans(tip, Some(&db), None)
        .await
        .unwrap()
        .is_none());
    assert_eq!(engine.progress.read().await.stage(), SyncStage::Complete);
    assert!(spendability.load_state().unwrap().spendable);
}

fn queue_repair(db: &Database, end: u64) -> ScanRangeRow {
    SyncEngine::create_checkpoint_with_db(db, 152_899).unwrap();
    ScanQueueStorage::new(db)
        .queue_found_note_range(152_900, end, Some("test"))
        .unwrap();
    SyncEngine::activate_queued_found_note_range_with_db(db)
        .unwrap()
        .unwrap()
}

#[tokio::test]
async fn interrupted_repair_resumes_its_saved_checkpoint() {
    let (_file, db, sink) = shardtree_test_database("repair-resume", 126);
    let repair = queue_repair(&db, 153_000);
    let mut engine = engine_with_storage(sink.clone());
    assert_eq!(
        engine
            .prepare_found_note_replay(&repair, None)
            .await
            .unwrap(),
        152_900
    );
    SyncEngine::persist_shardtree_batches_for_storage(
        Some(&sink),
        &checkpoint_batches(4),
        Some(152_903),
        Some(&db),
    )
    .unwrap();
    SyncEngine::save_sync_state_with_db(&sink, 152_855, 152_903, 153_000, 152_903, &[], true, &db)
        .unwrap();
    drop(engine);

    let mut reopened = engine_with_storage(sink);
    let start = reopened.background_resume_height().unwrap();
    assert_eq!(start, 152_904);
    assert_eq!(
        reopened
            .align_durable_resume(start, ResumeChainPolicy::RepairMetadataGap)
            .await
            .unwrap(),
        start
    );
    reopened
        .initialize_shardtrees_for_sync(Some(&db), start)
        .await
        .unwrap();
    let restored = reopened
        .activate_queued_found_note_range(None)
        .await
        .unwrap()
        .unwrap();
    assert_eq!(restored.id, repair.id);
    assert_eq!(restored.resume_height, Some(start));
    assert_eq!(
        reopened
            .prepare_found_note_replay(&restored, None)
            .await
            .unwrap(),
        start
    );
    assert_eq!(
        SyncStateStorage::new(&db)
            .load_sync_state()
            .unwrap()
            .local_height,
        152_903
    );
    assert_eq!(*reopened.sapling_tree_position.read().await, 4);
}

#[tokio::test]
async fn interrupted_repair_without_a_checkpoint_rebuilds_an_empty_tree() {
    let (_file, db, sink) = shardtree_test_database("repair-lost-checkpoint", 133);
    let repair = queue_repair(&db, 153_000);
    let mut engine = engine_with_storage(sink);
    engine.set_birthday_height(152_855);
    engine
        .prepare_found_note_replay(&repair, None)
        .await
        .unwrap();
    db.conn()
        .execute_batch(
            "DELETE FROM sapling_tree_checkpoints; DELETE FROM orchard_tree_checkpoints;",
        )
        .unwrap();

    let start = engine.background_resume_height().unwrap();
    assert_eq!(start, 152_900);
    let activation =
        u64::from(PirateParamsNetwork::from_type(engine.network_type).sapling_activation_height);
    assert_eq!(
        engine
            .align_durable_resume(start, ResumeChainPolicy::RepairMetadataGap)
            .await
            .unwrap(),
        activation,
    );
    let resumed = ScanQueueStorage::new(&db)
        .next_found_note_range()
        .unwrap()
        .unwrap();
    assert_eq!(resumed.resume_height, Some(1));
    assert_eq!(
        engine
            .prepare_found_note_replay(&resumed, None)
            .await
            .unwrap(),
        activation
    );
}

#[tokio::test]
async fn old_in_progress_row_does_not_trust_the_previous_tip() {
    let (_file, db, sink) = shardtree_test_database("repair-legacy", 127);
    let repair = queue_repair(&db, 153_000);
    assert_eq!(repair.resume_height, None);
    SyncStateStorage::new(&db)
        .save_sync_state(160_000, 160_000, 152_899)
        .unwrap();
    let mut engine = engine_with_storage(sink);
    assert_eq!(
        engine
            .prepare_found_note_replay(&repair, None)
            .await
            .unwrap(),
        152_900
    );
    let resumed = ScanQueueStorage::new(&db)
        .next_found_note_range()
        .unwrap()
        .unwrap();
    assert_eq!(resumed.resume_height, Some(152_900));
    assert_eq!(
        SyncStateStorage::new(&db)
            .load_sync_state()
            .unwrap()
            .local_height,
        152_899
    );
}

#[tokio::test]
async fn repair_before_birthday_keeps_its_tree_replay_cursor_after_restart() {
    let (_file, db, sink) = shardtree_test_database("repair-prefix", 128);
    let queue = ScanQueueStorage::new(&db);
    queue
        .queue_found_note_range(3_000_000, 4_000_001, Some("test"))
        .unwrap();
    let repair = SyncEngine::activate_queued_found_note_range_with_db(&db)
        .unwrap()
        .unwrap();
    let mut engine = engine_with_storage(sink.clone());
    engine.set_birthday_height(3_000_000);
    let activation =
        u64::from(PirateParamsNetwork::from_type(engine.network_type).sapling_activation_height);
    assert_eq!(
        engine
            .prepare_found_note_replay(&repair, None)
            .await
            .unwrap(),
        activation
    );
    drop(engine);
    let mut reopened = engine_with_storage(sink);
    reopened.set_birthday_height(3_000_000);
    assert_eq!(reopened.background_resume_height().unwrap(), activation);
    assert!(matches!(
        reopened
            .initialize_shardtrees_for_sync(Some(&db), activation)
            .await
            .unwrap(),
        FrontierInitSource::ReplayFrom(_)
    ));
    let restored = reopened
        .activate_queued_found_note_range(None)
        .await
        .unwrap()
        .unwrap();
    assert_eq!(
        reopened
            .prepare_found_note_replay(&restored, None)
            .await
            .unwrap(),
        activation
    );
    assert_eq!(*reopened.sapling_tree_position.read().await, 0);
}

#[tokio::test]
async fn repair_cursor_and_scan_cursor_roll_back_together_on_write_failure() {
    let (_file, db, sink) = shardtree_test_database("repair-atomic", 129);
    let repair = queue_repair(&db, 153_000);
    let mut engine = engine_with_storage(sink.clone());
    engine
        .prepare_found_note_replay(&repair, None)
        .await
        .unwrap();
    SyncEngine::persist_shardtree_batches_for_storage(
        Some(&sink),
        &checkpoint_batches(4),
        Some(152_903),
        Some(&db),
    )
    .unwrap();
    db.conn().execute_batch(
        "CREATE TRIGGER reject_repair_progress BEFORE UPDATE OF resume_height ON scan_queue
         WHEN NEW.resume_height > 152900 BEGIN SELECT RAISE(ABORT, 'simulated write failure'); END;",
    ).unwrap();
    assert!(SyncEngine::save_sync_state_with_db(
        &sink,
        152_855,
        152_903,
        153_000,
        152_903,
        &[],
        true,
        &db,
    )
    .is_err());
    assert_eq!(
        SyncStateStorage::new(&db)
            .load_sync_state()
            .unwrap()
            .local_height,
        152_899
    );
    assert_eq!(
        ScanQueueStorage::new(&db)
            .next_found_note_range()
            .unwrap()
            .unwrap()
            .resume_height,
        Some(152_900)
    );
}

#[tokio::test]
async fn unresolved_full_repair_stays_blocked_after_restart_until_rescan() {
    let (_file, db, sink) = shardtree_test_database("repair-blocked", 130);
    let repair = queue_repair(&db, 152_904);
    let mut engine = engine_with_storage(sink.clone());
    engine
        .prepare_found_note_replay(&repair, None)
        .await
        .unwrap();
    SyncEngine::persist_shardtree_batches_for_storage(
        Some(&sink),
        &checkpoint_batches(4),
        Some(152_903),
        Some(&db),
    )
    .unwrap();
    SyncEngine::save_sync_state_with_db(&sink, 152_855, 152_903, 152_903, 152_903, &[], true, &db)
        .unwrap();
    let queue = ScanQueueStorage::new(&db);
    assert!(queue.next_found_note_range().unwrap().is_none());
    queue
        .queue_found_note_range(152_900, 152_904, Some("still missing"))
        .unwrap();
    assert!(queue.repair_is_blocked().unwrap());
    drop(engine);
    let mut reopened = engine_with_storage(sink);
    assert!(matches!(
        reopened
            .align_durable_resume(152_904, ResumeChainPolicy::RepairMetadataGap)
            .await,
        Err(Error::WitnessRepairFailed)
    ));
    assert!(matches!(
        reopened.activate_queued_found_note_range(None).await,
        Err(Error::WitnessRepairFailed)
    ));
    queue.clear_all().unwrap();
    assert!(!queue.repair_is_blocked().unwrap());
    assert_eq!(
        reopened
            .align_durable_resume(152_904, ResumeChainPolicy::RepairMetadataGap)
            .await
            .unwrap(),
        152_904
    );
}

#[tokio::test]
async fn successful_validation_allows_a_later_independent_repair() {
    let (_file, db, sink) = shardtree_test_database("repair-validated", 131);
    let repair = queue_repair(&db, 152_904);
    let mut engine = engine_with_storage(sink.clone());
    engine
        .prepare_found_note_replay(&repair, None)
        .await
        .unwrap();
    SyncEngine::persist_shardtree_batches_for_storage(
        Some(&sink),
        &checkpoint_batches(4),
        Some(152_903),
        Some(&db),
    )
    .unwrap();
    SyncEngine::save_sync_state_with_db(&sink, 152_855, 152_903, 152_903, 152_903, &[], true, &db)
        .unwrap();
    SpendabilityStateStorage::new(&db)
        .mark_sync_finalizing(152_904, 152_903)
        .unwrap();
    SyncEngine::check_witnesses_with_db(&sink, 152_903, false, &db).unwrap();
    let queue = ScanQueueStorage::new(&db);
    queue
        .queue_found_note_range(152_900, 152_904, Some("later repair"))
        .unwrap();
    assert!(!queue.repair_is_blocked().unwrap());
    assert!(queue.next_found_note_range().unwrap().is_some());
}
