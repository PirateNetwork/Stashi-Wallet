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
        assert_eq!(recover(StorageNoteType::Sapling), 1);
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

fn historical_payment(
    db: &Database,
    sink: &mut StorageSink,
    partial: bool,
) -> Vec<CompactBlockData> {
    let pools = &[StorageNoteType::Sapling, StorageNoteType::Ironwood];
    sink.account_id = pending_payment(db, pools);
    let repo = Repository::new(db);
    // A spend made with a different wallet has no local intent.
    db.conn()
        .execute("DELETE FROM outgoing_transaction_intents", [])
        .unwrap();
    // Only one of the inputs may still point at a confirmed transaction.
    for mut note in repo
        .get_notes_by_txid(sink.account_id, &INPUT_TXID)
        .unwrap()
    {
        if partial && note.note_type == StorageNoteType::Sapling {
            repo.upsert_transaction(&hex::encode(outgoing_txid()), MINED_HEIGHT as i64, 2, 0)
                .unwrap();
        } else {
            note.spent = false;
            note.spent_txid = None;
            repo.update_note_by_id(&note).unwrap();
        }
    }
    let tip = MINED_HEIGHT + 2048;
    let floor = MINED_HEIGHT / 2048 * 2048;
    let mut blocks = linked_compact_blocks(floor, tip);
    let mut payment = payment_block(outgoing_txid(), pools);
    let action = &mut payment.transactions[0].actions[0];
    action.ephemeral_key = vec![1; 32];
    action.enc_ciphertext = vec![2; 52];
    blocks[(MINED_HEIGHT - floor) as usize].transactions = payment.transactions;
    let last = blocks.last().unwrap();
    SyncStateStorage::new(db)
        .save_sync_progress(
            &[ChainBlockRow {
                height: tip,
                hash: last.hash.clone(),
                prev_hash: last.prev_hash.clone(),
                time: 3,
            }],
            tip,
            tip,
            tip,
            MAX_REORG_SEARCH_DEPTH,
        )
        .unwrap();
    SpendabilityStateStorage::new(db)
        .mark_validated(tip, tip)
        .unwrap();
    blocks
}

#[tokio::test]
async fn historical_spends_resume_without_transaction_records_or_tree_replay() {
    let (_file, db, mut sink) = shardtree_test_database("historical-spend", 105);
    let blocks = historical_payment(&db, &mut sink, false);
    assert!(Repository::new(&db)
        .request_spend_check(
            sink.account_id,
            &[(StorageNoteType::Ironwood, TEST_NULLIFIER)]
        )
        .unwrap());
    let tip = blocks.last().unwrap().height;
    let directory = tempfile::tempdir().unwrap();
    let cache = || BlockCache::for_test(directory.path().join("blocks.sqlite")).unwrap();
    cache().store_blocks(&blocks).unwrap();
    let mut engine = engine_with_storage(sink.clone());
    // Simulate interruption between writing the lost links and marking the
    // last batch complete. Only the newer, empty batch should survive.
    db.conn()
        .execute_batch(
            "CREATE TRIGGER interrupt BEFORE UPDATE ON migration_state
         WHEN NEW.value = 'null' BEGIN SELECT RAISE(ABORT, 'interrupted'); END;",
        )
        .unwrap();
    assert!(engine
        .reconcile_historical_spends(Some(tip), Some(cache()))
        .await
        .is_err());
    let repo = Repository::new(&db);
    assert_eq!(repo.get_unspent_notes(sink.account_id).unwrap().len(), 2);
    assert_eq!(
        repo.begin_spend_check(sink.account_id, Some(tip))
            .unwrap()
            .unwrap()
            .height,
        MINED_HEIGHT
    );
    assert!(
        !SpendabilityStateStorage::new(&db)
            .load_state()
            .unwrap()
            .spendable
    );
    db.conn().execute_batch("DROP TRIGGER interrupt").unwrap();
    drop(repo);
    drop(db);
    drop(engine);
    cache().delete_above(MINED_HEIGHT).unwrap();
    let mut engine = engine_with_storage(sink.clone());
    engine
        .reconcile_historical_spends(Some(tip), Some(cache()))
        .await
        .unwrap();
    let db = Database::open_existing(&sink.db_path, &sink.key, sink.master_key.clone()).unwrap();
    let repo = Repository::new(&db);
    let notes = repo
        .get_notes_by_txid(sink.account_id, &INPUT_TXID)
        .unwrap();
    assert_eq!(notes.len(), 2);
    for note in notes {
        assert!(note.spent);
        assert_eq!(note.spent_txid.as_deref(), Some(outgoing_txid().as_slice()));
    }
    assert!(repo
        .get_spend_reconciliation_notes(sink.account_id)
        .unwrap()
        .is_empty());
    assert_eq!(
        SyncStateStorage::new(&db)
            .load_sync_state()
            .unwrap()
            .local_height,
        tip
    );
    assert!(ScanQueueStorage::new(&db)
        .next_found_note_range()
        .unwrap()
        .is_none());
    assert!(repo
        .begin_spend_check(sink.account_id, Some(tip))
        .unwrap()
        .is_none());
}

#[tokio::test]
async fn historical_spends_check_each_input_even_when_the_payment_is_known() {
    let (_file, db, mut sink) = shardtree_test_database("partial-spend", 106);
    let blocks = historical_payment(&db, &mut sink, true);
    assert!(Repository::new(&db)
        .request_spend_check(
            sink.account_id,
            &[(StorageNoteType::Ironwood, TEST_NULLIFIER)]
        )
        .unwrap());
    let tip = blocks.last().unwrap().height;
    let directory = tempfile::tempdir().unwrap();
    let cache = BlockCache::for_test(directory.path().join("blocks.sqlite")).unwrap();
    cache.store_blocks(&blocks).unwrap();
    let repo = Repository::new(&db);
    let inputs = repo
        .get_spend_reconciliation_notes(sink.account_id)
        .unwrap();
    assert_eq!(inputs.len(), 1);
    assert_eq!(inputs[0].note_type, StorageNoteType::Ironwood);
    let mut engine = engine_with_storage(sink.clone());
    engine.cancel.cancel();
    assert!(matches!(
        engine.reconcile_historical_spends(Some(tip), None).await,
        Err(Error::Cancelled)
    ));
    engine.cancel.reset();
    engine
        .reconcile_historical_spends(Some(tip), Some(cache))
        .await
        .unwrap();
    assert!(repo.get_unspent_notes(sink.account_id).unwrap().is_empty());
    assert!(repo
        .get_spend_reconciliation_notes(sink.account_id)
        .unwrap()
        .is_empty());
}

#[tokio::test]
async fn historical_spend_stream_must_reach_the_verified_chain_before_writing() {
    let (_file, db, mut sink) = shardtree_test_database("spend-stream", 107);
    let blocks = historical_payment(&db, &mut sink, false);
    assert!(Repository::new(&db)
        .request_spend_check(
            sink.account_id,
            &[(StorageNoteType::Ironwood, TEST_NULLIFIER)]
        )
        .unwrap());
    let tip = blocks.last().unwrap().height;
    let repo = Repository::new(&db);
    let account = sink.account_id;
    let cursor = repo.begin_spend_check(account, Some(tip)).unwrap().unwrap();
    let engine = engine_with_storage(sink);
    let inputs = HashMap::from([((StorageNoteType::Sapling, TEST_NULLIFIER), MINED_HEIGHT - 1)]);
    let stream = |blocks: &[CompactBlockData]| {
        let (tx, rx) = mpsc::channel(4);
        for chunk in blocks.chunks(1024) {
            tx.try_send(Ok(crate::client::CompactBlockChunk {
                blocks: chunk.to_vec(),
                encoded_block_bytes: vec![],
                encoded_bytes: 0,
                endpoint: String::new(),
            }))
            .unwrap();
        }
        rx
    };
    let start = blocks[0].height;
    let read =
        |data: &[CompactBlockData]| engine.read_spend_range(start, &cursor, &inputs, stream(data));
    assert!(read(&blocks[..blocks.len() - 1]).await.is_err());
    let mut fork = blocks.clone();
    fork.last_mut().unwrap().hash = vec![0x83; 32];
    assert!(read(&fork).await.is_err());
    let mut gap = blocks.clone();
    gap[1024].prev_hash = vec![0; 32];
    assert!(read(&gap).await.is_err());
    let mut malformed = blocks.clone();
    malformed[(MINED_HEIGHT - start) as usize].transactions[0].spends[0]
        .nf
        .pop();
    assert!(read(&malformed).await.is_err());
    let mut duplicate = blocks.clone();
    let block = &mut duplicate[(MINED_HEIGHT - start) as usize];
    block.transactions.push(block.transactions[0].clone());
    assert!(read(&duplicate).await.is_err());
    let mut foreign = blocks.clone();
    foreign[(MINED_HEIGHT - start) as usize].transactions[0]
        .spends
        .clear();
    // The Ironwood nullifier has identical bytes to our Sapling input.
    assert!(read(&foreign).await.unwrap().matches.is_empty());
    let checked = read(&blocks).await.unwrap();
    assert_eq!(checked.matches.len(), 1);
    assert!(checked
        .matches
        .contains_key(&(StorageNoteType::Sapling, TEST_NULLIFIER)));
    // A competing sync replaced the boundary while the request was in flight.
    SyncStateStorage::new(&db)
        .save_sync_progress(
            &[ChainBlockRow {
                height: tip,
                hash: vec![0x83; 32],
                prev_hash: blocks.last().unwrap().prev_hash.clone(),
                time: 4,
            }],
            tip,
            tip,
            tip,
            MAX_REORG_SEARCH_DEPTH,
        )
        .unwrap();
    assert!(repo
        .commit_spend_check(account, tip, &cursor, None, &checked.matches)
        .is_err());
    assert_eq!(repo.get_unspent_notes(account).unwrap().len(), 2);
    let replacement = repo.begin_spend_check(account, Some(tip)).unwrap().unwrap();
    assert_eq!(replacement.hash, vec![0x83; 32]);
}

#[tokio::test]
async fn historical_spends_require_a_stable_tip_and_leave_unspent_notes_alone() {
    let (_file, db, mut sink) = shardtree_test_database("unspent", 108);
    let mut blocks = historical_payment(&db, &mut sink, false);
    let tip = blocks.last().unwrap().height;
    let repo = Repository::new(&db);
    let account = sink.account_id;
    // Even a wallet with missing history must not pay for an audit on
    // upgrade. No cache or server is available in this test.
    let mut healthy = engine_with_storage(sink.clone());
    healthy
        .reconcile_historical_spends(Some(tip), None)
        .await
        .unwrap();
    let inputs = [(StorageNoteType::Sapling, TEST_NULLIFIER)];
    assert!(!repo.request_spend_check(account + 1, &inputs).unwrap());
    assert!(!repo.request_spend_check(account, &[]).unwrap());
    assert!(!repo
        .request_spend_check(account, &[(StorageNoteType::Sapling, [3; 32])])
        .unwrap());
    assert!(
        SpendabilityStateStorage::new(&db)
            .load_state()
            .unwrap()
            .spendable
    );
    assert!(repo.request_spend_check(account, &inputs).unwrap());
    assert!(!repo.request_spend_check(account, &inputs).unwrap());
    assert!(
        !SpendabilityStateStorage::new(&db)
            .load_state()
            .unwrap()
            .spendable
    );
    assert!(repo.begin_spend_check(account, None).unwrap().is_none());
    assert!(repo
        .begin_spend_check(account, Some(tip - 1))
        .unwrap()
        .is_none());
    for block in &mut blocks {
        block.transactions.clear();
    }
    let directory = tempfile::tempdir().unwrap();
    let cache = BlockCache::for_test(directory.path().join("blocks.sqlite")).unwrap();
    cache.store_blocks(&blocks).unwrap();
    let mut engine = engine_with_storage(sink);
    engine
        .reconcile_historical_spends(Some(tip), Some(cache))
        .await
        .unwrap();
    assert_eq!(repo.get_unspent_notes(account).unwrap().len(), 2);
    assert!(repo
        .begin_spend_check(account, Some(tip))
        .unwrap()
        .is_none());
    assert!(!repo.request_spend_check(account, &inputs).unwrap());
}
