use super::*;

fn remove_legacy_ironwood_material(wallet_id: &str) -> (WalletSecret, Vec<u8>, i64) {
    let (_db, repo) = open_wallet_db_for(&wallet_id.to_string()).unwrap();
    let mut secret = repo.get_wallet_secret(wallet_id).unwrap().unwrap();
    let primary_id = ensure_primary_account_key(&repo, wallet_id, &secret).unwrap();
    let expected = secret.orchard_extsk.take().unwrap();
    repo.upsert_wallet_secret(&repo.encrypt_wallet_secret_fields(&secret).unwrap())
        .unwrap();
    let mut key = repo.get_account_key_by_id(primary_id).unwrap().unwrap();
    key.orchard_extsk = None;
    key.orchard_fvk = None;
    repo.upsert_account_key(&repo.encrypt_account_key_fields(&key).unwrap())
        .unwrap();
    repo.clear_seed_key_scan_replay_required().unwrap();
    (secret, expected, primary_id)
}

#[test]
fn first_signing_attempt_uses_the_upgraded_key_instead_of_the_stale_secret() {
    let _guard = GLOBAL_WALLET_STATE_TEST_MUTEX.lock().unwrap();
    reset_global_wallet_state_for_tests();
    let directory = tempfile::tempdir().unwrap();
    configure_wallet_storage(
        directory.path().to_string_lossy().into_owned(),
        "test-passphrase-123".into(),
    )
    .unwrap();
    let wallet = create_wallet("Legacy".into(), None, Some(1_000_000), None).unwrap();
    let (stale_secret, expected, primary_id) = remove_legacy_ironwood_material(&wallet);
    let (_db, repo) = open_wallet_db_for(&wallet).unwrap();
    let (sapling, ironwood, id) =
        tx_flow::primary_signing_key_material(&repo, &wallet, &stale_secret).unwrap();
    assert_eq!(id, primary_id);
    assert_eq!(sapling, stale_secret.extsk);
    assert_eq!(ironwood, Some(expected));
    assert!(stale_secret.orchard_extsk.is_none());
    assert!(repo.seed_key_scan_replay_required().unwrap());
    reset_global_wallet_state_for_tests();
}

#[test]
fn protected_unlock_upgrades_seed_material_without_starting_an_inactive_wallet() {
    let _guard = GLOBAL_WALLET_STATE_TEST_MUTEX.lock().unwrap();
    reset_global_wallet_state_for_tests();
    let directory = tempfile::tempdir().unwrap();
    configure_wallet_storage(
        directory.path().to_string_lossy().into_owned(),
        "test-passphrase-123".into(),
    )
    .unwrap();
    let wallet = create_wallet("Protected legacy".into(), None, Some(1_000_000), None).unwrap();
    let (_, expected, primary_id) = remove_legacy_ironwood_material(&wallet);
    let credential = "test-signing-credential-long-enough";
    enable_wallet_signing_protection(wallet.clone(), credential.into()).unwrap();
    lock_wallet_signing(wallet.clone()).unwrap();
    assert!(!sync_control::is_sync_running(wallet.clone()).unwrap());
    assert!(unlock_wallet_signing(wallet.clone(), "incorrect credential".into()).is_err());
    assert!(!get_wallet_signing_status(wallet.clone()).unwrap().unlocked);

    let status = unlock_wallet_signing(wallet.clone(), credential.into()).unwrap();
    assert!(status.unlocked);
    let (db, repo) = open_wallet_db_for(&wallet).unwrap();
    assert_eq!(
        repo.get_wallet_secret(&wallet)
            .unwrap()
            .unwrap()
            .orchard_extsk,
        Some(expected.clone())
    );
    let key = repo.get_account_key_by_id(primary_id).unwrap().unwrap();
    assert_eq!(key.orchard_extsk, Some(expected));
    assert!(key.orchard_fvk.is_some());
    assert!(repo.seed_key_scan_replay_required().unwrap());
    assert!(!sync_control::is_sync_running(wallet.clone()).unwrap());
    lock_wallet_signing(wallet.clone()).unwrap();
    assert!(repo
        .get_wallet_secret(&wallet)
        .unwrap()
        .unwrap()
        .orchard_extsk
        .is_none());
    assert!(repo
        .get_account_key_by_id(primary_id)
        .unwrap()
        .unwrap()
        .orchard_extsk
        .is_none());
    assert!(repo
        .get_account_key_by_id(primary_id)
        .unwrap()
        .unwrap()
        .orchard_fvk
        .is_some());
    let storage = pirate_storage_sqlite::SyncStateStorage::new(&db);
    storage
        .set_ironwood_activation_height(Some(4_200_000))
        .unwrap();
    storage.save_sync_state(4_200_100, 4_200_100, 0).unwrap();
    let current = current_receive_address(wallet.clone()).unwrap();
    assert!(current.starts_with("pirate1"));
    let balances = list_address_balances(wallet.clone(), None).unwrap();
    assert!(balances.iter().any(|entry| entry.address == current));
    assert!(balances.iter().all(|entry| entry.balance == 0));
    let locked_secret = repo.get_wallet_secret(&wallet).unwrap().unwrap();
    assert!(locked_secret.extsk.is_empty());
    assert!(locked_secret.orchard_extsk.is_none());
    let locked_key = repo.get_account_key_by_id(primary_id).unwrap().unwrap();
    assert!(locked_key.sapling_extsk.is_none());
    assert!(locked_key.orchard_extsk.is_none());
    let foreign_extsk = sapling::zip32::ExtendedSpendingKey::master(&[0x7b; 32]);
    let foreign_dfvk = ExtendedSpendingKey::from_bytes(&foreign_extsk.to_bytes())
        .unwrap()
        .to_extended_fvk()
        .to_bytes();
    let mut unrelated_view = locked_key;
    unrelated_view.id = None;
    unrelated_view.key_type = KeyType::ImportView;
    unrelated_view.spendable = false;
    unrelated_view.sapling_dfvk = Some(foreign_dfvk.clone());
    unrelated_view.orchard_fvk = None;
    unrelated_view.encrypted_mnemonic = None;
    let unrelated_id = repo
        .upsert_account_key(&repo.encrypt_account_key_fields(&unrelated_view).unwrap())
        .unwrap();
    assert_ne!(unrelated_id, primary_id);
    let mut unrelated_secret = locked_secret;
    unrelated_secret.dfvk = Some(foreign_dfvk);
    assert!(ensure_primary_account_key(&repo, &wallet, &unrelated_secret).is_err());
    unrelated_secret.dfvk = None;
    assert!(ensure_primary_account_key(&repo, &wallet, &unrelated_secret).is_err());
    assert!(!get_wallet_signing_status(wallet).unwrap().unlocked);
    reset_global_wallet_state_for_tests();
}

#[test]
fn protected_unlock_checks_the_stored_seed_secret_even_when_a_foreign_viewing_key_exists() {
    let _guard = GLOBAL_WALLET_STATE_TEST_MUTEX.lock().unwrap();
    reset_global_wallet_state_for_tests();
    let directory = tempfile::tempdir().unwrap();
    configure_wallet_storage(
        directory.path().to_string_lossy().into_owned(),
        "test-passphrase-123".into(),
    )
    .unwrap();
    let wallet = create_wallet("Paired legacy".into(), None, Some(1_000_000), None).unwrap();
    let (_, expected, old_primary_id) = remove_legacy_ironwood_material(&wallet);
    let (_db, repo) = open_wallet_db_for(&wallet).unwrap();
    let foreign = IronwoodExtendedSpendingKey::master(&[0x55; 32])
        .unwrap()
        .derive_account(141, 7)
        .unwrap();
    let mut old_primary = repo.get_account_key_by_id(old_primary_id).unwrap().unwrap();
    old_primary.orchard_extsk = Some(foreign.to_bytes());
    old_primary.orchard_fvk = Some(foreign.to_extended_fvk().to_bytes());
    repo.upsert_account_key(&repo.encrypt_account_key_fields(&old_primary).unwrap())
        .unwrap();
    let credential = "test-signing-credential-long-enough";
    enable_wallet_signing_protection(wallet.clone(), credential.into()).unwrap();
    lock_wallet_signing(wallet.clone()).unwrap();
    assert!(repo.seed_ironwood_secret_upgrade_pending(&wallet).unwrap());
    assert!(repo
        .get_account_key_by_id(old_primary_id)
        .unwrap()
        .unwrap()
        .orchard_fvk
        .is_some());

    unlock_wallet_signing(wallet.clone(), credential.into()).unwrap();
    assert!(!repo.seed_ironwood_secret_upgrade_pending(&wallet).unwrap());
    let secret = repo.get_wallet_secret(&wallet).unwrap().unwrap();
    assert_eq!(secret.orchard_extsk, Some(expected.clone()));
    let preserved = repo.get_account_key_by_id(old_primary_id).unwrap().unwrap();
    assert_eq!(preserved.orchard_extsk, Some(foreign.to_bytes()));
    assert_eq!(
        preserved.orchard_fvk,
        Some(foreign.to_extended_fvk().to_bytes())
    );
    let current_id = ensure_primary_account_key(&repo, &wallet, &secret).unwrap();
    assert_ne!(current_id, old_primary_id);
    assert_eq!(
        repo.get_account_key_by_id(current_id)
            .unwrap()
            .unwrap()
            .orchard_extsk,
        Some(expected)
    );
    assert!(repo.seed_key_scan_replay_required().unwrap());
    reset_global_wallet_state_for_tests();
}
