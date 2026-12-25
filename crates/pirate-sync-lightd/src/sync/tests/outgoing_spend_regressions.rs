use super::*;
use crate::client::{CompactIronwoodAction, CompactSaplingSpend, CompactTx};

const INPUT_TXID: [u8; 32] = [0x3a; 32];
const NOTE_VALUE: i64 = 100_000_000;
const MINED_HEIGHT: u64 = 4_200_001;
const EXPIRY_HEIGHT: u32 = 4_200_040;

fn outgoing_txid() -> [u8; 32] {
    let mut txid = [0x36; 32];
    txid[0] = 0x78;
    txid
}

fn pending_payment(db: &Database, pools: &[StorageNoteType]) -> i64 {
    let repo = Repository::new(db);
    let account_id = repo
        .insert_account(&pirate_storage_sqlite::Account {
            id: None,
            name: "Pending payment".into(),
            created_at: 1,
        })
        .unwrap();
    let mut display_txid = outgoing_txid();
    display_txid.reverse();
    for &note_type in pools {
        repo.insert_note(&NoteRecord {
            id: None,
            account_id,
            key_id: None,
            note_type,
            value: NOTE_VALUE,
            nullifier: TEST_NULLIFIER.to_vec(),
            commitment: vec![0x21; 32],
            spent: true,
            height: MINED_HEIGHT as i64 - 1,
            txid: INPUT_TXID.to_vec(),
            output_index: 0,
            address_id: None,
            spent_txid: Some(display_txid.to_vec()),
            diversifier: None,
            note: None,
            position: None,
            memo: None,
        })
        .unwrap();
    }
    repo.upsert_outgoing_transaction_intent(
        account_id,
        &hex::encode(display_txid),
        (NOTE_VALUE * pools.len() as i64 - 10_000) as u64,
        10_000,
        1,
        EXPIRY_HEIGHT,
    )
    .unwrap();
    account_id
}

// A synthetic collision checks that the scanner never matches across pools.
const TEST_NULLIFIER: [u8; 32] = [0x17; 32];

fn payment_block(txid: [u8; 32], pools: &[StorageNoteType]) -> CompactBlockData {
    let mut block = empty_compact_block(MINED_HEIGHT);
    block.time = 2;
    block.transactions.push(CompactTx {
        index: Some(1),
        hash: txid.to_vec(),
        fee: None,
        spends: pools
            .iter()
            .filter(|&&pool| pool == StorageNoteType::Sapling)
            .map(|_| CompactSaplingSpend {
                nf: TEST_NULLIFIER.to_vec(),
            })
            .collect(),
        outputs: Vec::new(),
        // No wallet-owned output in either pool: only the spends identify this payment.
        actions: pools
            .iter()
            .filter(|&&pool| pool == StorageNoteType::Ironwood)
            .map(|_| CompactIronwoodAction {
                nullifier: TEST_NULLIFIER.to_vec(),
                cmx: canonical_test_commitment(1),
                ephemeral_key: Vec::new(),
                enc_ciphertext: Vec::new(),
                out_ciphertext: Vec::new(),
            })
            .collect(),
    });
    block
}

#[tokio::test]
async fn outgoing_spend_matches_after_restart_without_recognizing_change() {
    for pools in [
        &[StorageNoteType::Sapling][..],
        &[StorageNoteType::Ironwood][..],
        &[StorageNoteType::Sapling, StorageNoteType::Ironwood][..],
    ] {
        let (_file, db, mut sink) = shardtree_test_database("outgoing-restart", 101);
        sink.account_id = pending_payment(&db, pools);
        drop(db);
        let mut engine = engine_with_storage(sink.clone());
        engine.ensure_nullifier_cache().unwrap();
        engine
            .apply_spends(&[payment_block(outgoing_txid(), pools)], None, None)
            .await
            .unwrap();

        let db = Database::open_existing(&sink.db_path, &sink.key, sink.master_key).unwrap();
        let repo = Repository::new(&db);
        for &pool in pools {
            let note = repo
                .get_note_by_txid_and_index_with_type(sink.account_id, &INPUT_TXID, 0, Some(pool))
                .unwrap()
                .unwrap();
            assert_eq!(note.spent_txid.as_deref(), Some(outgoing_txid().as_slice()));
        }
        let scanned_height = u64::from(EXPIRY_HEIGHT) + 1;
        SyncStateStorage::new(&db)
            .save_sync_progress(&[], scanned_height, scanned_height, scanned_height, 0)
            .unwrap();
        let history = repo
            .get_transactions_with_options(sink.account_id, None, scanned_height, 1, true)
            .unwrap();
        let outgoing = history.iter().find(|entry| entry.amount < 0).unwrap();
        assert_eq!(outgoing.height, MINED_HEIGHT as i64);
        assert!(!outgoing.expired);
        assert_eq!(
            repo.release_expired_outgoing_notes(sink.account_id)
                .unwrap(),
            0
        );
        assert!(repo.get_unspent_notes(sink.account_id).unwrap().is_empty());
    }
}

#[tokio::test]
async fn outgoing_spend_persistence_failure_reaches_the_scan_caller() {
    let pools = &[StorageNoteType::Ironwood];
    let (_file, db, mut sink) = shardtree_test_database("outgoing-write", 102);
    sink.account_id = pending_payment(&db, pools);
    let mut engine = engine_with_storage(sink.clone());
    engine.ensure_nullifier_cache().unwrap();
    // A live scanner may already have cached the input before the broadcast.
    let repo = Repository::new(&db);
    let note = repo
        .get_note_by_txid_and_index_with_type(sink.account_id, &INPUT_TXID, 0, Some(pools[0]))
        .unwrap()
        .unwrap();
    engine.update_nullifier_cache(&[((pools[0], TEST_NULLIFIER), note.id.unwrap())]);
    db.conn()
        .execute_batch(
            "CREATE TEMP TRIGGER reject_tx BEFORE INSERT ON transactions
            BEGIN SELECT RAISE(ABORT, 'test transaction write failure'); END;",
        )
        .unwrap();

    let block = payment_block(outgoing_txid(), pools);
    SyncStateStorage::new(&db)
        .save_sync_state(
            MINED_HEIGHT - 1,
            u64::from(EXPIRY_HEIGHT) + 1,
            MINED_HEIGHT - 1,
        )
        .unwrap();
    assert!(engine
        .apply_spends(std::slice::from_ref(&block), Some(&db), None)
        .await
        .is_err());
    let stored = repo
        .get_note_by_txid_and_index_with_type(sink.account_id, &INPUT_TXID, 0, Some(pools[0]))
        .unwrap()
        .unwrap();
    assert_eq!(stored.spent_txid, note.spent_txid);
    assert_eq!(
        SyncStateStorage::new(&db)
            .load_sync_state()
            .unwrap()
            .local_height,
        MINED_HEIGHT - 1
    );
    db.conn().execute_batch("DROP TRIGGER reject_tx;").unwrap();
    drop(engine);
    drop(db);
    let mut engine = engine_with_storage(sink.clone());
    engine.ensure_nullifier_cache().unwrap();
    engine.apply_spends(&[block], None, None).await.unwrap();
    let db = Database::open_existing(&sink.db_path, &sink.key, sink.master_key).unwrap();
    let history = Repository::new(&db)
        .get_transactions_with_options(sink.account_id, None, u64::from(EXPIRY_HEIGHT) + 1, 1, true)
        .unwrap();
    assert_eq!(
        history
            .iter()
            .find(|entry| entry.amount < 0)
            .unwrap()
            .height,
        MINED_HEIGHT as i64
    );
}

fn persist_payment_checkpoint(db: &Database, sink: &StorageSink, checkpoint_height: u64) {
    let mut checkpoint = persistence_test_batches().remove(0);
    checkpoint.height = checkpoint_height;
    let id = BlockHeight::from(u32::try_from(checkpoint_height).unwrap());
    checkpoint.checkpoint_id = Some(id);
    for (_, retention) in &mut checkpoint.sapling {
        *retention = Retention::Checkpoint {
            id,
            marking: Marking::Marked,
        };
    }
    for (_, retention) in &mut checkpoint.orchard {
        *retention = Retention::Checkpoint {
            id,
            marking: Marking::Marked,
        };
    }
    SyncEngine::persist_shardtree_batches_for_storage(
        Some(sink),
        &[checkpoint],
        Some(checkpoint_height),
        Some(db),
    )
    .unwrap();
}

#[tokio::test]
async fn replacement_chain_does_not_release_the_note_spent_by_a_different_payment() {
    let pools = &[StorageNoteType::Sapling, StorageNoteType::Ironwood];
    let (_file, db, mut sink) = shardtree_test_database("outgoing-replacement", 103);
    sink.account_id = pending_payment(&db, pools);
    let checkpoint_height = MINED_HEIGHT - 1;
    persist_payment_checkpoint(&db, &sink, checkpoint_height);
    let mut engine = engine_with_storage(sink.clone());
    engine.ensure_nullifier_cache().unwrap();
    let mut original = payment_block(outgoing_txid(), pools);
    original.hash = vec![0x44; 32];
    let cache_dir = tempfile::tempdir().unwrap();
    let cache = BlockCache::for_test(cache_dir.path().join("blocks.sqlite")).unwrap();
    cache.store_blocks(std::slice::from_ref(&original)).unwrap();
    engine
        .apply_spends(&[original], Some(&db), None)
        .await
        .unwrap();

    engine
        .rollback_to_checkpoint(checkpoint_height, None)
        .await
        .unwrap();
    cache.delete_above(checkpoint_height).unwrap();
    assert!(cache
        .load_range_for_upgrade(MINED_HEIGHT, MINED_HEIGHT)
        .unwrap()
        .blocks
        .is_empty());
    let replacement_txid = [0x77; 32];
    let mut replacement = payment_block(replacement_txid, pools);
    replacement.hash = vec![0x55; 32];
    cache
        .store_blocks(std::slice::from_ref(&replacement))
        .unwrap();
    let replacement_blocks = cache
        .load_range_for_upgrade(MINED_HEIGHT, MINED_HEIGHT)
        .unwrap()
        .blocks;
    engine
        .apply_spends(&replacement_blocks, Some(&db), None)
        .await
        .unwrap();

    let repo = Repository::new(&db);
    let scanned_height = u64::from(EXPIRY_HEIGHT) + 1;
    SyncStateStorage::new(&db)
        .save_sync_progress(&[], scanned_height, scanned_height, scanned_height, 0)
        .unwrap();
    assert_eq!(
        repo.release_expired_outgoing_notes(sink.account_id)
            .unwrap(),
        0
    );
    for &pool in pools {
        let note = repo
            .get_note_by_txid_and_index_with_type(sink.account_id, &INPUT_TXID, 0, Some(pool))
            .unwrap()
            .unwrap();
        assert_eq!(
            note.spent_txid.as_deref(),
            Some(replacement_txid.as_slice())
        );
    }
    let history = repo
        .get_transactions_with_options(sink.account_id, None, scanned_height, 1, true)
        .unwrap();
    assert!(history.iter().any(|tx| tx.expired));
    assert!(history
        .iter()
        .any(|tx| tx.txid == hex::encode(replacement_txid) && tx.height == MINED_HEIGHT as i64));

    let (_baseline_file, baseline_db, mut baseline_sink) =
        shardtree_test_database("outgoing-baseline", 104);
    baseline_sink.account_id = pending_payment(&baseline_db, pools);
    let mut baseline = engine_with_storage(baseline_sink.clone());
    baseline.ensure_nullifier_cache().unwrap();
    baseline
        .apply_spends(&[replacement], Some(&baseline_db), None)
        .await
        .unwrap();
    let baseline_history = Repository::new(&baseline_db)
        .get_transactions_with_options(baseline_sink.account_id, None, scanned_height, 1, true)
        .unwrap();
    let summary = |history: &[pirate_storage_sqlite::models::TransactionRecord]| {
        let mut entries = history
            .iter()
            .map(|tx| (tx.txid.clone(), tx.height, tx.amount, tx.expired))
            .collect::<Vec<_>>();
        entries.sort_unstable();
        entries
    };
    assert_eq!(summary(&history), summary(&baseline_history));
}

#[tokio::test]
async fn recover_a_lost_spend_link_only_from_the_scanned_chain() {
    let pools = &[StorageNoteType::Sapling];
    let (_file, db, mut sink) = shardtree_test_database("lost-spend", 104);
    sink.account_id = pending_payment(&db, pools);
    let repo = Repository::new(&db);
    let mut block = payment_block(outgoing_txid(), pools);
    block.hash = vec![0x44; 32];
    let mut engine = engine_with_storage(sink.clone());
    engine.ensure_nullifier_cache().unwrap();
    engine
        .apply_spends(std::slice::from_ref(&block), Some(&db), None)
        .await
        .unwrap();
    let row = ChainBlockRow {
        height: MINED_HEIGHT,
        hash: block.hash.clone(),
        prev_hash: block.prev_hash.clone(),
        time: block.time,
    };
    SyncStateStorage::new(&db)
        .save_sync_progress(
            &[row],
            MINED_HEIGHT,
            MINED_HEIGHT,
            MINED_HEIGHT,
            MAX_REORG_SEARCH_DEPTH,
        )
        .unwrap();

    // Reproduce the stale write made by older versions after scanning.
    let mut stale = repo
        .get_notes_by_txid(sink.account_id, &INPUT_TXID)
        .unwrap()
        .remove(0);
    stale.spent = false;
    stale.spent_txid = None;
    repo.update_note_by_id(&stale).unwrap();
    drop(repo);
    drop(db);

    let directory = tempfile::tempdir().unwrap();
    let cache = BlockCache::for_test(directory.path().join("blocks.sqlite")).unwrap();
    {
        let db =
            Database::open_existing(&sink.db_path, &sink.key, sink.master_key.clone()).unwrap();
        let repo = Repository::new(&db);
        let recover = |pool| {
            SyncEngine::recover_cached_spends(
                &cache,
                &repo,
                sink.account_id,
                &[(pool, TEST_NULLIFIER)],
            )
            .unwrap()
        };
        assert_eq!(recover(StorageNoteType::Sapling), 0);
        let mut fork = block.clone();
        fork.hash = vec![0x99; 32];
        cache.store_blocks(&[fork]).unwrap();
        assert_eq!(recover(StorageNoteType::Sapling), 0);
        cache.store_blocks(&[block]).unwrap();
        assert_eq!(recover(StorageNoteType::Ironwood), 0);
        assert_eq!(repo.get_unspent_notes(sink.account_id).unwrap().len(), 1);
        SpendabilityStateStorage::new(&db)
            .mark_validated(MINED_HEIGHT, MINED_HEIGHT)
            .unwrap();
        SyncEngine::check_historical_spends(&db, sink.account_id, MINED_HEIGHT, || {
            BlockCache::for_test(directory.path().join("blocks.sqlite"))
        })
        .unwrap();
        assert!(!repo.spend_link_check_pending(sink.account_id).unwrap());
        assert!(ScanQueueStorage::new(&db)
            .next_found_note_range()
            .unwrap()
            .is_none());
        assert_eq!(recover(StorageNoteType::Sapling), 0);
    }
    let db = Database::open_existing(&sink.db_path, &sink.key, sink.master_key).unwrap();
    let repo = Repository::new(&db);
    assert!(repo.get_unspent_notes(sink.account_id).unwrap().is_empty());
    assert_eq!(
        repo.get_notes_by_txid(sink.account_id, &INPUT_TXID)
            .unwrap()[0]
            .spent_txid,
        Some(outgoing_txid().to_vec())
    );
    assert_eq!(
        SyncStateStorage::new(&db)
            .load_sync_state()
            .unwrap()
            .local_height,
        MINED_HEIGHT
    );
}

#[tokio::test]
async fn missing_spend_older_than_retained_hashes_queues_one_durable_replay() {
    let pools = &[StorageNoteType::Sapling, StorageNoteType::Ironwood];
    let (_file, db, mut sink) = shardtree_test_database("historical-spend", 105);
    sink.account_id = pending_payment(&db, pools);
    persist_payment_checkpoint(&db, &sink, MINED_HEIGHT - 1);
    let mut engine = engine_with_storage(sink.clone());
    engine.ensure_nullifier_cache().unwrap();
    let block = payment_block(outgoing_txid(), pools);
    engine
        .apply_spends(std::slice::from_ref(&block), Some(&db), None)
        .await
        .unwrap();
    let tip = MINED_HEIGHT + MAX_REORG_SEARCH_DEPTH + 1;
    let row = ChainBlockRow {
        height: tip,
        hash: vec![7; 32],
        prev_hash: vec![6; 32],
        time: 3,
    };
    SyncStateStorage::new(&db)
        .save_sync_progress(&[row], tip, tip, tip, MAX_REORG_SEARCH_DEPTH)
        .unwrap();
    let repo = Repository::new(&db);
    for mut note in repo
        .get_notes_by_txid(sink.account_id, &INPUT_TXID)
        .unwrap()
    {
        note.spent = false;
        note.spent_txid = None;
        repo.update_note_by_id(&note).unwrap();
    }
    SpendabilityStateStorage::new(&db)
        .mark_validated(tip, tip)
        .unwrap();
    // Failure after queuing must not lose the obligation or leave a partial repair.
    db.conn()
        .execute_batch(
            "CREATE TEMP TRIGGER fail_marker BEFORE INSERT ON migration_state
        BEGIN SELECT RAISE(ABORT, 'interrupted'); END;",
        )
        .unwrap();
    assert!(repo
        .check_spend_links(
            sink.account_id,
            tip,
            SPENDABILITY_REASON_ERR_WITNESS_REPAIR_QUEUED
        )
        .is_err());
    assert!(ScanQueueStorage::new(&db)
        .next_found_note_range()
        .unwrap()
        .is_none());
    assert!(repo.spend_link_check_pending(sink.account_id).unwrap());
    drop(repo);
    drop(db);
    let cache_dir = tempfile::tempdir().unwrap();
    let reopened =
        Database::open_existing(&sink.db_path, &sink.key, sink.master_key.clone()).unwrap();
    SyncEngine::check_historical_spends(&reopened, sink.account_id, tip, || {
        BlockCache::for_test(cache_dir.path().join("blocks.sqlite"))
    })
    .unwrap();
    drop(engine);
    drop(reopened);

    let db = Database::open_existing(&sink.db_path, &sink.key, sink.master_key.clone()).unwrap();
    let repo = Repository::new(&db);
    assert!(!repo.spend_link_check_pending(sink.account_id).unwrap());
    let mut engine = engine_with_storage(sink.clone());
    SyncEngine::check_historical_spends(&db, sink.account_id, tip, || panic!("already checked"))
        .unwrap();
    let repair = SyncEngine::activate_queued_found_note_range_with_db(&db)
        .unwrap()
        .unwrap();
    assert_eq!(
        (repair.range_start, repair.range_end),
        (MINED_HEIGHT, tip + 1)
    );
    assert!(
        !SpendabilityStateStorage::new(&db)
            .load_state()
            .unwrap()
            .spendable
    );
    assert_eq!(repo.get_unspent_notes(sink.account_id).unwrap().len(), 2);
    assert_eq!(
        engine
            .prepare_found_note_replay(&repair, None)
            .await
            .unwrap(),
        MINED_HEIGHT
    );
    engine
        .apply_spends(&[block], Some(&db), None)
        .await
        .unwrap();
    let notes = repo
        .get_notes_by_txid(sink.account_id, &INPUT_TXID)
        .unwrap();
    assert_eq!(notes.len(), pools.len());
    for note in notes {
        assert!(note.spent);
        assert_eq!(note.spent_txid.as_deref(), Some(outgoing_txid().as_slice()));
    }
}
