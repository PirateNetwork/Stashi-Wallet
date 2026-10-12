use super::*;

#[test]
fn app_lock_revokes_cached_credentials_and_export_authorization_without_changing_wallets() {
    let _guard = GLOBAL_WALLET_STATE_TEST_MUTEX.lock().unwrap();
    reset_global_wallet_state_for_tests();
    let directory = tempfile::tempdir().unwrap();
    let passphrase = "test-app-lock-passphrase";
    configure_wallet_storage(
        directory.path().to_string_lossy().into_owned(),
        passphrase.into(),
    )
    .unwrap();
    let wallet = create_wallet("Lock regression".into(), None, Some(1_000_000), None).unwrap();
    let address = current_receive_address(wallet.clone()).unwrap();
    let original_meta = get_wallet_meta(&wallet).unwrap();
    let signing_credential = "test-wallet-signing-credential";
    enable_wallet_signing_protection(wallet.clone(), signing_credential.into()).unwrap();
    assert!(get_wallet_signing_status(wallet.clone()).unwrap().unlocked);
    assert!(passphrase_store::is_passphrase_set());
    assert!(WALLET_DB_CACHE.with(|cache| !cache.borrow().entries.is_empty()));

    start_seed_export(wallet.clone()).unwrap();
    acknowledge_seed_warning().unwrap();
    skip_seed_biometric().unwrap();
    assert_eq!(get_seed_export_state().unwrap(), "AwaitingPassphrase");

    lock_app().unwrap();
    lock_app().unwrap(); // Repeated lifecycle/native notifications are harmless.
    assert!(!passphrase_store::is_passphrase_set());
    assert!(!spending_protection::is_signing_session_unlocked(&wallet));
    assert!(WALLET_DB_CACHE.with(|cache| cache.borrow().entries.is_empty()));
    assert_eq!(get_seed_export_state().unwrap(), "Cancelled");
    assert!(!are_seed_screenshots_blocked().unwrap());
    assert!(open_wallet_db_for(&wallet).is_err());
    assert!(seed_export::export_seed_with_cached_passphrase(wallet.clone(), None).is_err());

    assert!(unlock_app("incorrect app passphrase".into()).is_err());
    assert!(!passphrase_store::is_passphrase_set());
    assert!(!spending_protection::is_signing_session_unlocked(&wallet));

    unlock_app(passphrase.into()).unwrap();
    assert!(passphrase_store::is_passphrase_set());
    assert!(!get_wallet_signing_status(wallet.clone()).unwrap().unlocked);
    assert_eq!(get_seed_export_state().unwrap(), "Cancelled");
    let restored_meta = get_wallet_meta(&wallet).unwrap();
    assert_eq!(restored_meta.id, original_meta.id);
    assert_eq!(restored_meta.name, original_meta.name);
    assert_eq!(restored_meta.birthday_height, original_meta.birthday_height);
    assert_eq!(current_receive_address(wallet.clone()).unwrap(), address);
    assert_eq!(get_active_wallet().unwrap(), Some(wallet));
    reset_global_wallet_state_for_tests();
}
