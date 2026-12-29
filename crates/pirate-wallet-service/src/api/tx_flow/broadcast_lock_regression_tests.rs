use super::*;

#[test]
fn accepted_broadcast_keeps_its_reservation_and_intent_when_the_app_locks() {
    let _guard = GLOBAL_WALLET_STATE_TEST_MUTEX.lock().unwrap();
    reset_global_wallet_state_for_tests();
    let directory = tempfile::tempdir().unwrap();
    configure_wallet_storage(
        directory.path().to_string_lossy().into_owned(),
        "test-broadcast-lock-passphrase".into(),
    )
    .unwrap();
    let wallet = create_wallet(
        "Broadcast lock regression".into(),
        None,
        Some(1_000_000),
        None,
    )
    .unwrap();
    let (_db, broadcast_repo) = open_wallet_db_for(&wallet).unwrap();
    let account_id = broadcast_repo
        .get_wallet_secret(&wallet)
        .unwrap()
        .unwrap()
        .account_id;
    let nullifier = vec![0x51; 32];
    let deposit_txid = vec![0x52; 32];
    // Synthetic bookkeeping data: this test neither proves nor broadcasts a
    // transaction, and requires no funds or external node.
    broadcast_repo
        .insert_note(&pirate_storage_sqlite::NoteRecord {
            id: None,
            account_id,
            key_id: None,
            note_type: StoredNoteType::Sapling,
            value: 200_010_000,
            nullifier: nullifier.clone(),
            commitment: vec![0x53; 32],
            spent: false,
            height: 1_000_001,
            txid: deposit_txid.clone(),
            output_index: 0,
            address_id: None,
            spent_txid: None,
            diversifier: None,
            note: None,
            position: Some(0),
            memo: None,
        })
        .unwrap();
    let signed = SignedTx {
        txid: hex::encode([0x54; 32]),
        raw: Vec::new(),
        size: 0,
    };
    store_broadcast_context(
        &signed.txid,
        BroadcastContext {
            wallet_id: wallet.clone(),
            account_id,
            spent_nullifiers: vec![(StoredNoteType::Sapling, nullifier.try_into().unwrap())],
            sent_amount: 100_000_000,
            fee: 10_000,
            created_at_ms: unix_timestamp_millis(),
        },
    );

    lock_app().unwrap();
    assert!(!passphrase_store::is_passphrase_set());
    assert!(open_wallet_db_for(&wallet).is_err());
    assert_eq!(
        broadcast_repo.get_unspent_notes(account_id).unwrap().len(),
        1
    );

    record_accepted_broadcast(&signed, 1_000_020, &broadcast_repo);
    assert!(broadcast_repo
        .get_unspent_notes(account_id)
        .unwrap()
        .is_empty());
    let notes = broadcast_repo
        .get_notes_by_txid(account_id, &deposit_txid)
        .unwrap();
    assert_eq!(notes.len(), 1);
    assert_eq!(notes[0].spent_txid, Some(vec![0x54; 32]));
    let intents = broadcast_repo
        .get_outgoing_transaction_intents(account_id)
        .unwrap();
    assert_eq!(intents.len(), 1);
    assert_eq!(intents[0].txid, signed.txid);
    assert_eq!(intents[0].amount, 100_000_000);
    assert_eq!(intents[0].fee, 10_000);
    assert_eq!(intents[0].expiry_height, 1_000_020);
    assert_eq!(
        broadcast_repo
            .calculate_balance(account_id, 1_000_002, 1)
            .unwrap(),
        (0, 100_000_000, 100_000_000)
    );
    assert!(broadcast_context_wallet(&signed.txid).is_none());
    assert!(!passphrase_store::is_passphrase_set());
    assert!(open_wallet_db_for(&wallet).is_err());

    reset_global_wallet_state_for_tests();
}
