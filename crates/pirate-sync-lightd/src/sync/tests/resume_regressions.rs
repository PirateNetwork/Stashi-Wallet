use super::*;

pub(super) fn checkpoint_batches(count: u32) -> Vec<ShardtreeBatch> {
    persistence_test_batches_with_count(count)
        .into_iter()
        .map(|mut batch| {
            batch.height += 152_800;
            let id = BlockHeight::from(u32::try_from(batch.height).unwrap());
            batch.checkpoint_id = Some(id);
            for (_, retention) in &mut batch.sapling {
                *retention = Retention::Checkpoint {
                    id,
                    marking: if retention.is_marked() {
                        Marking::Marked
                    } else {
                        Marking::None
                    },
                };
            }
            for (_, retention) in &mut batch.orchard {
                *retention = Retention::Checkpoint {
                    id,
                    marking: if retention.is_marked() {
                        Marking::Marked
                    } else {
                        Marking::None
                    },
                };
            }
            batch
        })
        .collect()
}

fn first_sapling_witness_exists(db: &Database) -> bool {
    let store = SqliteShardStore::<_, SaplingNode, SAPLING_SHARD_HEIGHT>::from_connection(
        db.conn(),
        SAPLING_TABLE_PREFIX,
    )
    .unwrap();
    let mut tree: ShardTree<_, { NOTE_COMMITMENT_TREE_DEPTH }, SAPLING_SHARD_HEIGHT> =
        ShardTree::new(store, SHARDTREE_PRUNING_DEPTH);
    tree.witness_at_checkpoint_depth_caching(Position::from(0u64), 0)
        .unwrap()
        .is_some()
}

#[tokio::test]
async fn resume_without_exact_checkpoint_preserves_existing_witnesses() {
    let (_file, db, sink) = shardtree_test_database("resume-checkpoint-gap", 121);
    let mut batches = checkpoint_batches(2);
    batches[1].checkpoint_id = None;
    batches[1].sapling[0].1 = Retention::Ephemeral;
    batches[1].orchard[0].1 = Retention::Ephemeral;
    SyncEngine::persist_shardtree_batches_for_storage(
        Some(&sink),
        &batches,
        Some(152_901),
        Some(&db),
    )
    .unwrap();
    // Reproduce an older release's cursor beyond its last common checkpoint.
    SyncStateStorage::new(&db)
        .save_sync_state(152_901, 160_000, 152_900)
        .unwrap();
    assert!(first_sapling_witness_exists(&db));
    let mut engine = engine_with_storage(sink);
    let start = engine
        .align_durable_resume(152_902, ResumeChainPolicy::RepairMetadataGap)
        .await
        .unwrap();
    assert_eq!(start, 152_901);
    assert_eq!(
        SyncStateStorage::new(&db)
            .load_sync_state()
            .unwrap()
            .local_height,
        152_900
    );
    assert!(first_sapling_witness_exists(&db));
    assert!(matches!(
        engine
            .initialize_shardtrees_for_sync(Some(&db), start)
            .await
            .unwrap(),
        FrontierInitSource::LocalSnapshot
    ));
    assert_eq!(*engine.sapling_tree_position.read().await, 1);
}

#[tokio::test]
async fn resume_rewinds_ahead_trees_before_assigning_note_positions() {
    let (_file, db, sink) = shardtree_test_database("resume-ahead-trees", 122);
    let blocks = (0..4u8)
        .map(|offset| {
            let mut block = empty_compact_block(4_200_000 + u64::from(offset));
            block.transactions = vec![compact_tx_with_commitments(
                0,
                0x40 + offset,
                1 + offset,
                11 + offset,
            )];
            block
        })
        .collect::<Vec<_>>();
    let previous = engine_with_storage(sink.clone());
    previous
        .update_commitment_trees(
            &blocks,
            prepare_commitment_batch(&blocks),
            &[],
            FrontierCheckpointMode::PerBlock,
            None,
            None,
            Some(&db),
            None,
        )
        .await
        .unwrap();
    drop(previous);
    SyncStateStorage::new(&db)
        .save_sync_state(4_200_001, 4_300_000, 4_200_001)
        .unwrap();
    let mut engine = engine_with_storage(sink);
    let start = engine
        .align_durable_resume(4_200_002, ResumeChainPolicy::RepairMetadataGap)
        .await
        .unwrap();
    assert_eq!(start, 4_200_002);
    assert_eq!(*engine.sapling_tree_position.read().await, 2);
    assert_eq!(*engine.orchard_tree_position.read().await, 2);
    let mut note = DecryptedNote::new(start, 0, 0, 1, [0; 32], [0; 32], Vec::new());
    note.commitment = canonical_test_commitment(3).try_into().unwrap();
    let ironwood_commitment: [u8; 32] = canonical_test_commitment(13).try_into().unwrap();
    let ironwood_note = DecryptedNote::new_ironwood(OrchardDecryptedNoteInit {
        height: start,
        tx_index: 0,
        output_index: 0,
        value: 1,
        commitment: ironwood_commitment,
        nullifier: [0; 32],
        encrypted_memo: Vec::new(),
        position: None,
    });
    let replayed = &blocks[2..3];
    let (_, mappings, _, _) = engine
        .update_commitment_trees(
            replayed,
            prepare_commitment_batch(replayed),
            &[note, ironwood_note],
            FrontierCheckpointMode::PerBlock,
            None,
            None,
            Some(&db),
            None,
        )
        .await
        .unwrap();
    assert_eq!(
        mappings.sapling_by_tx.get(&TxOutputKey {
            txid: [0x42; 32],
            index: 0
        }),
        Some(&2)
    );
    assert_eq!(
        mappings.orchard_by_commitment.get(&ironwood_commitment),
        Some(&2)
    );
}

#[tokio::test]
async fn reopening_a_wallet_preserves_scan_progress_at_the_common_checkpoint() {
    let (_file, db, sink) = shardtree_test_database("resume-progress", 96);
    // Including the birthday block, the checkpoint covers 49 of 98 blocks.
    let height = 152_903;
    let tip = 152_952;
    SyncEngine::persist_shardtree_batches_for_storage(
        Some(&sink),
        &checkpoint_batches(4),
        Some(height),
        Some(&db),
    )
    .unwrap();
    SyncEngine::save_sync_state_with_db(&sink, 152_855, height, tip, height, &[], true, &db)
        .unwrap();
    drop(db);

    let mut engine = engine_with_storage(sink);
    let next = engine.background_resume_height().unwrap();
    assert_eq!(next, height + 1);
    assert_eq!(
        engine
            .align_durable_resume(next, ResumeChainPolicy::RepairMetadataGap)
            .await
            .unwrap(),
        next
    );
    engine
        .finish_background_sync_preparation(next, tip)
        .await
        .unwrap();
    let progress = engine.progress.read().await;
    assert_eq!(progress.current_height(), height);
    assert_eq!(progress.percentage(), 50.0);
    assert!(!progress.is_complete());
}

#[tokio::test]
async fn aligned_resume_keeps_the_next_block_and_witness() {
    let (_file, db, sink) = shardtree_test_database("resume-aligned", 123);
    SyncEngine::persist_shardtree_batches_for_storage(
        Some(&sink),
        &checkpoint_batches(4),
        Some(152_903),
        Some(&db),
    )
    .unwrap();
    SyncEngine::save_sync_state_with_db(&sink, 152_855, 152_903, 152_903, 152_903, &[], true, &db)
        .unwrap();
    let spendability = SpendabilityStateStorage::new(&db);
    spendability.mark_validated(152_904, 152_903).unwrap();
    let mut engine = engine_with_storage(sink);
    assert_eq!(
        engine
            .align_durable_resume(152_904, ResumeChainPolicy::RepairMetadataGap)
            .await
            .unwrap(),
        152_904
    );
    assert!(spendability.load_state().unwrap().spendable);
    engine
        .initialize_shardtrees_for_sync(Some(&db), 152_904)
        .await
        .unwrap();
    assert!(first_sapling_witness_exists(&db));
    assert_eq!(*engine.sapling_tree_position.read().await, 4);
    assert_eq!(*engine.orchard_tree_position.read().await, 4);
}

#[tokio::test]
async fn interrupted_first_batch_rewinds_even_with_a_zero_scan_cursor() {
    let (_file, db, sink) = shardtree_test_database("resume-first-batch", 132);
    SyncEngine::create_checkpoint_with_db(&db, 152_899).unwrap();
    SyncStateStorage::new(&db)
        .mark_scan_writes_pending()
        .unwrap();
    SyncEngine::persist_shardtree_batches_for_storage(
        Some(&sink),
        &checkpoint_batches(4),
        Some(152_903),
        Some(&db),
    )
    .unwrap();
    assert_eq!(
        SyncStateStorage::new(&db)
            .load_sync_state()
            .unwrap()
            .local_height,
        0
    );
    let mut engine = engine_with_storage(sink);
    engine.set_birthday_height(152_900);
    let start = engine.background_resume_height().unwrap();
    assert_eq!(
        engine
            .align_durable_resume(start, ResumeChainPolicy::RepairMetadataGap)
            .await
            .unwrap(),
        152_900
    );
    assert!(!SyncEngine::has_common_tree_checkpoint(&db, 152_903).unwrap());
    assert_eq!(*engine.sapling_tree_position.read().await, 0);
    assert_eq!(*engine.orchard_tree_position.read().await, 0);
}

#[test]
fn note_persistence_cannot_change_the_scan_cursor_or_target() {
    let (_file, db, sink) = shardtree_test_database("note-cursor", 124);
    SyncStateStorage::new(&db)
        .save_sync_state(152_900, 160_000, 152_900)
        .unwrap();
    let mut note = DecryptedNote::new(152_901, 0, 2, 100, [0x24; 32], [0x31; 32], Vec::new());
    note.set_tx_hash(vec![0x73; 32]);
    note.position = Some(10);
    sink.persist_notes_with_db(
        &db,
        &[note],
        &HashMap::new(),
        &HashMap::new(),
        &PositionMaps::default(),
    )
    .unwrap();
    let state = SyncStateStorage::new(&db).load_sync_state().unwrap();
    assert_eq!(state.local_height, 152_900);
    assert_eq!(state.target_height, 160_000);
    assert_eq!(state.last_checkpoint_height, 152_900);
}

#[test]
fn scan_cursor_requires_a_checkpoint_in_both_pools() {
    let (_file, db, sink) = shardtree_test_database("cursor-checkpoint", 125);
    let result = SyncEngine::save_sync_state_with_db(
        &sink,
        152_855,
        152_900,
        160_000,
        152_899,
        &[],
        true,
        &db,
    );
    assert!(result.is_err());
    assert_eq!(
        SyncStateStorage::new(&db)
            .load_sync_state()
            .unwrap()
            .local_height,
        0
    );
}
