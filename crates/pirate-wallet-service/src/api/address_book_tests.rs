use super::*;
use crate::api;
use pirate_core::keys::IronwoodExtendedSpendingKey;
use pirate_storage_sqlite::address_book::{ColorTag, DONATION_CONTACTS};
use std::collections::HashSet;
use std::sync::MutexGuard;

const PASSPHRASE: &str = "SharedContactsOld123!";
const WALLET_A: &str = "10000000-0000-4000-8000-000000000001";
const WALLET_B: &str = "10000000-0000-4000-8000-000000000002";
const WALLET_C: &str = "10000000-0000-4000-8000-000000000003";

#[test]
fn address_book_timestamps_use_unix_seconds() {
    for timestamp in [
        "1970-01-01T00:00:00Z",
        "1970-01-01T02:00:00.123456789+02:00",
        "1969-12-31T19:00:00.001-05:00",
    ] {
        assert_eq!(parse_rfc3339_timestamp(timestamp).unwrap(), 0);
    }
    assert_eq!(
        parse_rfc3339_timestamp("1969-12-31T23:59:59.999+00:00").unwrap(),
        -1
    );
    assert!(parse_rfc3339_timestamp("1970-01-01T00:00:00").is_err());
    assert!(parse_rfc3339_timestamp("2026-02-29T00:00:00Z").is_err());
}

struct Fixture {
    _directory: tempfile::TempDir,
    _guard: MutexGuard<'static, ()>,
}

impl Fixture {
    fn new() -> Self {
        let guard = api::GLOBAL_WALLET_STATE_TEST_MUTEX.lock().unwrap();
        api::reset_global_wallet_state_for_tests();
        let directory = tempfile::tempdir().unwrap();
        api::configure_wallet_storage(
            directory.path().to_string_lossy().into_owned(),
            PASSPHRASE.into(),
        )
        .unwrap();
        let fixture = Self {
            _directory: directory,
            _guard: guard,
        };
        fixture.register_wallet(WALLET_A);
        fixture.register_wallet(WALLET_B);
        fixture
    }

    fn register_wallet(&self, wallet_id: &str) {
        // Contacts need real encrypted storage and registry membership, but no
        // spending keys, proving parameters, network access, or chain scan.
        let registry = api::encrypted_db::open_wallet_registry().unwrap();
        api::wallet_registry::persist_wallet_meta(
            &registry,
            &api::WalletMeta {
                id: wallet_id.into(),
                name: wallet_id.into(),
                created_at: 1,
                watch_only: false,
                birthday_height: 1,
                network_type: Some("mainnet".into()),
            },
        )
        .unwrap();
        api::encrypted_db::open_wallet_db_with_passphrase(wallet_id, PASSPHRASE).unwrap();
        api::wallet_registry::load_wallet_registry_state(&registry).unwrap();
    }

    fn insert_old_contact(&self, source_wallet: &str, contact: &DbAddressBookEntry) -> i64 {
        let (db, _, _) =
            api::encrypted_db::open_wallet_db_with_passphrase(source_wallet, PASSPHRASE).unwrap();
        AddressBookStorage::insert(db.conn(), contact).unwrap()
    }
}

impl Drop for Fixture {
    fn drop(&mut self) {
        api::reset_global_wallet_state_for_tests();
    }
}

fn address(index: u8) -> String {
    IronwoodExtendedSpendingKey::master(&[index; 32])
        .unwrap()
        .to_extended_fvk()
        .default_address()
        .encode_for_network(pirate_params::NetworkType::Mainnet)
        .unwrap()
}

fn add_contact(wallet_id: &str, address: &str, label: &str) -> AddressBookEntryFfi {
    add_address_book_entry(
        wallet_id.into(),
        address.into(),
        label.into(),
        None,
        AddressBookColorTag::None,
    )
    .unwrap()
}

#[test]
fn contacts_can_be_managed_and_queried_from_either_seed_wallet() {
    let _fixture = Fixture::new();
    let initial_count = get_address_book_count(WALLET_A.into()).unwrap();
    let recipient = address(11);
    let alice = add_contact(WALLET_A, &recipient, "Alice");

    let from_b = get_address_book_entry(WALLET_B.into(), alice.id)
        .unwrap()
        .unwrap();
    assert_eq!(from_b.wallet_id, WALLET_B);
    assert_eq!(from_b.address, recipient);
    assert_eq!(
        get_address_book_count(WALLET_B.into()).unwrap(),
        initial_count + 1
    );
    assert!(address_exists_in_book(WALLET_B.into(), recipient.clone()).unwrap());
    assert_eq!(
        get_label_for_address(WALLET_B.into(), recipient.clone()).unwrap(),
        Some("Alice".into())
    );
    assert_eq!(
        get_address_book_entry_by_address(WALLET_B.into(), recipient.clone())
            .unwrap()
            .unwrap()
            .id,
        alice.id
    );
    assert!(add_address_book_entry(
        WALLET_B.into(),
        recipient.clone(),
        "Duplicate".into(),
        None,
        AddressBookColorTag::None,
    )
    .is_err());

    let updated = update_address_book_entry(
        WALLET_B.into(),
        alice.id,
        Some("Alice savings".into()),
        Some("Travel fund".into()),
        Some(AddressBookColorTag::Purple),
        Some(true),
    )
    .unwrap();
    assert_eq!(updated.wallet_id, WALLET_B);
    let from_a = get_address_book_entry(WALLET_A.into(), alice.id)
        .unwrap()
        .unwrap();
    assert_eq!(from_a.label, "Alice savings");
    assert_eq!(from_a.notes.as_deref(), Some("Travel fund"));
    assert!(matches!(from_a.color_tag, AddressBookColorTag::Purple));
    assert!(from_a.is_favorite);
    assert_eq!(
        search_address_book(WALLET_A.into(), "Travel".into())
            .unwrap()
            .len(),
        1
    );
    assert!(get_address_book_favorites(WALLET_A.into())
        .unwrap()
        .iter()
        .any(|entry| entry.id == alice.id));

    mark_address_used(WALLET_B.into(), recipient.clone()).unwrap();
    mark_address_used(WALLET_A.into(), recipient.clone()).unwrap();
    let recent = get_recently_used_addresses(WALLET_A.into(), 1).unwrap();
    assert_eq!(recent.len(), 1);
    assert_eq!(recent[0].id, alice.id);
    assert_eq!(recent[0].use_count, 2);
    assert!(recent[0].last_used_at.is_some());
    assert!(!toggle_address_book_favorite(WALLET_A.into(), alice.id).unwrap());
    assert!(
        !get_address_book_entry(WALLET_B.into(), alice.id)
            .unwrap()
            .unwrap()
            .is_favorite
    );

    delete_address_book_entry(WALLET_B.into(), alice.id).unwrap();
    assert!(get_address_book_entry(WALLET_A.into(), alice.id)
        .unwrap()
        .is_none());
    assert!(!address_exists_in_book(WALLET_A.into(), recipient.clone()).unwrap());
    assert!(get_label_for_address(WALLET_A.into(), recipient)
        .unwrap()
        .is_none());
    assert_eq!(
        get_address_book_count(WALLET_A.into()).unwrap(),
        initial_count
    );
}

#[test]
fn existing_books_and_legacy_rows_merge_without_losing_distinct_contact_details() {
    let fixture = Fixture::new();
    let alice_address = address(12);
    let bob_address = address(13);
    let legacy_address = address(14);
    let mut alice = DbAddressBookEntry::new(WALLET_A.into(), alice_address.clone(), "Alice".into())
        .with_notes("Shared contact".into())
        .with_color_tag(ColorTag::Green)
        .with_favorite(true);
    alice.use_count = 2;
    alice.last_used_at = Some("2026-01-01T12:00:00+00:00".into());
    let alice_local_id = fixture.insert_old_contact(WALLET_A, &alice);
    let bob = DbAddressBookEntry::new(WALLET_B.into(), bob_address.clone(), "Bob".into());
    let bob_local_id = fixture.insert_old_contact(WALLET_B, &bob);
    assert_eq!(alice_local_id, bob_local_id, "separate DBs reuse local IDs");

    let mut duplicate = alice.clone();
    duplicate.wallet_id = WALLET_B.into();
    duplicate.use_count = 3;
    duplicate.last_used_at = Some("2026-02-01T12:00:00+00:00".into());
    fixture.insert_old_contact(WALLET_B, &duplicate);
    fixture.insert_old_contact(
        WALLET_A,
        &DbAddressBookEntry::new(
            "legacy".into(),
            legacy_address.clone(),
            "Old invoice".into(),
        )
        .with_notes("Keep this original note".into()),
    );
    fixture.insert_old_contact(
        WALLET_B,
        &DbAddressBookEntry::new(
            "legacy".into(),
            legacy_address.clone(),
            "Other label".into(),
        )
        .with_notes("Keep this note too".into()),
    );

    let entries = list_address_book(WALLET_B.into()).unwrap();
    assert!(entries.iter().all(|entry| entry.wallet_id == WALLET_B));
    assert_eq!(
        entries
            .iter()
            .map(|entry| entry.id)
            .collect::<HashSet<_>>()
            .len(),
        entries.len()
    );
    let alice_entries: Vec<_> = entries
        .iter()
        .filter(|entry| entry.address == alice_address)
        .collect();
    assert_eq!(alice_entries.len(), 1);
    assert_eq!(alice_entries[0].notes.as_deref(), Some("Shared contact"));
    assert!(matches!(
        alice_entries[0].color_tag,
        AddressBookColorTag::Green
    ));
    assert!(alice_entries[0].is_favorite);
    assert_eq!(alice_entries[0].use_count, 5);
    assert_eq!(alice_entries[0].last_used_at, Some(1_769_947_200));
    assert!(entries
        .iter()
        .any(|entry| entry.address == bob_address && entry.label == "Bob"));
    let legacy: Vec<_> = entries
        .iter()
        .filter(|entry| entry.address == legacy_address)
        .collect();
    assert_eq!(legacy.len(), 2);
    assert!(legacy
        .iter()
        .any(|entry| entry.notes.as_deref() == Some("Keep this original note")));
    assert!(legacy
        .iter()
        .any(|entry| entry.notes.as_deref() == Some("Keep this note too")));

    let old_invoice = legacy
        .iter()
        .find(|entry| entry.label == "Old invoice")
        .unwrap();
    delete_address_book_entry(WALLET_B.into(), old_invoice.id).unwrap();
    let remaining = search_address_book(WALLET_A.into(), "Other label".into()).unwrap();
    assert_eq!(remaining.len(), 1);
    assert_eq!(remaining[0].address, legacy_address);
}

#[test]
fn deleted_shared_contacts_and_defaults_do_not_return_on_reload_or_new_wallet() {
    let fixture = Fixture::new();
    let recipient = address(15);
    fixture.insert_old_contact(
        WALLET_A,
        &DbAddressBookEntry::new(WALLET_A.into(), recipient.clone(), "Old contact".into()),
    );
    let contact = get_address_book_entry_by_address(WALLET_B.into(), recipient.clone())
        .unwrap()
        .unwrap();
    let donation =
        get_address_book_entry_by_address(WALLET_A.into(), DONATION_CONTACTS[0].0.into())
            .unwrap()
            .unwrap();
    delete_address_book_entry(WALLET_B.into(), contact.id).unwrap();
    delete_address_book_entry(WALLET_A.into(), donation.id).unwrap();

    for wallet_id in [WALLET_A, WALLET_B, WALLET_A] {
        let entries = list_address_book(wallet_id.into()).unwrap();
        assert!(!entries.iter().any(|entry| entry.address == recipient));
        assert!(!entries
            .iter()
            .any(|entry| entry.address == DONATION_CONTACTS[0].0));
    }
    fixture.register_wallet(WALLET_C);
    let entries = list_address_book(WALLET_C.into()).unwrap();
    assert!(!entries.iter().any(|entry| entry.address == recipient));
    assert!(!entries
        .iter()
        .any(|entry| entry.address == DONATION_CONTACTS[0].0));
    assert!(entries
        .iter()
        .any(|entry| entry.address == DONATION_CONTACTS[1].0));
}

#[test]
fn deleting_a_wallet_before_opening_contacts_preserves_its_existing_book() {
    let fixture = Fixture::new();
    let recipient = address(16);
    fixture.insert_old_contact(
        WALLET_A,
        &DbAddressBookEntry::new(
            WALLET_A.into(),
            recipient.clone(),
            "Saved before upgrade".into(),
        ),
    );
    let old_path = api::encrypted_db::wallet_db_path_for(WALLET_A).unwrap();

    api::delete_wallet(WALLET_A.into()).unwrap();

    assert!(!old_path.exists());
    let saved = get_address_book_entry_by_address(WALLET_B.into(), recipient)
        .unwrap()
        .unwrap();
    assert_eq!(saved.label, "Saved before upgrade");
    assert_eq!(saved.wallet_id, WALLET_B);

    // The last-wallet reset must close the shared registry handle before file
    // removal (Windows does not allow deleting a database with an idle handle).
    let registry_path = api::encrypted_db::wallet_registry_path().unwrap();
    api::delete_wallet(WALLET_B.into()).unwrap();
    assert!(!registry_path.exists());
    assert!(!api::passphrase_store::is_passphrase_set());
}

#[test]
fn a_missing_source_blocks_shared_changes_without_partial_import() {
    let fixture = Fixture::new();
    fixture.insert_old_contact(
        WALLET_A,
        &DbAddressBookEntry::new(WALLET_A.into(), address(19), "Pending import".into()),
    );
    let available_path = api::encrypted_db::wallet_db_path_for(WALLET_A).unwrap();
    let missing_path = api::encrypted_db::wallet_db_path_for(WALLET_B).unwrap();
    api::encrypted_db::invalidate_all_wallet_db_caches();
    // Remove only this test fixture's DB, leaving its registry and salt intact.
    std::fs::remove_file(&missing_path).unwrap();

    assert!(add_address_book_entry(
        WALLET_A.into(),
        address(20),
        "Must not be saved".into(),
        None,
        AddressBookColorTag::None,
    )
    .is_err());
    assert!(list_address_book(WALLET_A.into()).is_err());

    assert!(available_path.is_file());
    assert!(!missing_path.exists());
    assert_eq!(api::list_wallets().unwrap().len(), 2);
    let registry = api::encrypted_db::open_wallet_registry().unwrap();
    assert!(!SharedAddressBookStorage::source_imported(registry.conn(), WALLET_A).unwrap());
    assert!(!SharedAddressBookStorage::source_imported(registry.conn(), WALLET_B).unwrap());
    assert_eq!(SharedAddressBookStorage::count(registry.conn()).unwrap(), 0);
    let registered: i64 = registry
        .conn()
        .query_row("SELECT COUNT(*) FROM wallet_registry", [], |row| row.get(0))
        .unwrap();
    assert_eq!(registered, 2);
}

#[test]
fn wallet_removal_preserves_available_contacts_when_another_source_is_missing() {
    let fixture = Fixture::new();
    fixture.register_wallet(WALLET_C);
    let recipient = address(21);
    fixture.insert_old_contact(
        WALLET_A,
        &DbAddressBookEntry::new(
            WALLET_A.into(),
            recipient.clone(),
            "Keep after removal".into(),
        ),
    );
    let available_path = api::encrypted_db::wallet_db_path_for(WALLET_A).unwrap();
    let missing_path = api::encrypted_db::wallet_db_path_for(WALLET_B).unwrap();
    api::encrypted_db::invalidate_all_wallet_db_caches();
    std::fs::remove_file(&missing_path).unwrap();

    // A missing unrelated source must not prevent removing a healthy wallet,
    // provided its own contacts are preserved before its file is removed.
    api::delete_wallet(WALLET_A.into()).unwrap();
    assert!(!available_path.exists());
    assert!(!missing_path.exists());
    {
        let registry = api::encrypted_db::open_wallet_registry().unwrap();
        assert!(SharedAddressBookStorage::source_imported(registry.conn(), WALLET_A).unwrap());
        assert_eq!(
            SharedAddressBookStorage::get_label_for_address(registry.conn(), &recipient).unwrap(),
            Some("Keep after removal".into())
        );
    }
    assert!(list_address_book(WALLET_C.into()).is_err());

    // The missing wallet can also be removed without silently recreating a DB.
    api::delete_wallet(WALLET_B.into()).unwrap();
    assert!(!missing_path.exists());
    let wallets = api::list_wallets().unwrap();
    assert_eq!(wallets.len(), 1);
    assert_eq!(wallets[0].id, WALLET_C);
    let saved = get_address_book_entry_by_address(WALLET_C.into(), recipient)
        .unwrap()
        .unwrap();
    assert_eq!(saved.label, "Keep after removal");
    assert_eq!(saved.wallet_id, WALLET_C);
}

#[test]
fn shared_contacts_require_an_unlocked_registered_wallet_and_never_leak_to_decoy() {
    let _fixture = Fixture::new();
    let recipient = address(17);
    let contact = add_contact(WALLET_A, &recipient, "Private contact");
    api::encrypted_db::with_cached_wallet_registry(|db| {
        db.conn()
            .execute("CREATE TEMP TABLE contact_cache_probe (id INTEGER)", [])?;
        Ok(())
    })
    .unwrap();
    let cache_probe = || {
        api::encrypted_db::with_cached_wallet_registry(|db| {
            Ok(db.conn().query_row(
                "SELECT COUNT(*) FROM sqlite_temp_master WHERE name = 'contact_cache_probe'",
                [],
                |row| row.get::<_, u32>(0),
            )?)
        })
    };
    assert_eq!(cache_probe().unwrap(), 1);
    let unknown = "10000000-0000-4000-8000-000000000099";
    let unknown_path = api::encrypted_db::wallet_db_path_for(unknown).unwrap();
    assert!(list_address_book(unknown.into()).is_err());
    assert!(get_address_book_entry(unknown.into(), contact.id).is_err());
    assert!(delete_address_book_entry(unknown.into(), contact.id).is_err());
    assert!(!unknown_path.exists());

    let contact_epoch = api::WALLET_DB_CACHE_EPOCH.load(std::sync::atomic::Ordering::SeqCst);
    api::lock_app().unwrap();
    assert!(ensure_contact_session(contact_epoch).is_err());
    assert!(cache_probe().is_err());
    assert!(list_address_book(WALLET_B.into()).is_err());
    assert!(get_label_for_address(WALLET_B.into(), recipient.clone()).is_err());
    assert!(delete_address_book_entry(WALLET_B.into(), contact.id).is_err());
    api::unlock_app(PASSPHRASE.into()).unwrap();
    assert!(ensure_contact_session(contact_epoch).is_err());
    assert_eq!(cache_probe().unwrap(), 0);

    // Panic PIN can be activated while the real passphrase remains cached.
    // A registry-based book must still refuse access to its real contacts.
    api::set_panic_pin("582031".into()).unwrap();
    assert!(api::verify_panic_pin("582031".into()).unwrap());
    assert!(list_address_book(WALLET_A.into()).is_err());
    assert!(get_address_book_entry(WALLET_A.into(), contact.id).is_err());
    assert!(delete_address_book_entry(WALLET_A.into(), contact.id).is_err());
    assert!(list_address_book(api::panic_duress::DECOY_WALLET_ID.into()).is_err());

    api::unlock_app(PASSPHRASE.into()).unwrap();
    assert_eq!(
        get_address_book_entry(WALLET_B.into(), contact.id)
            .unwrap()
            .unwrap()
            .label,
        "Private contact"
    );
    api::clear_panic_pin().unwrap();
}

#[test]
fn a_missing_wallet_salt_leaves_other_wallets_on_the_original_passphrase() {
    let _fixture = Fixture::new();
    let wallets = api::WALLETS.read().clone();
    let first = &wallets[0].id;
    let second = &wallets[1].id;
    let salt = api::encrypted_db::wallet_db_salt_path(second).unwrap();
    std::fs::remove_file(&salt).unwrap();

    let err =
        api::change_app_passphrase(PASSPHRASE.into(), "SharedContactsNew456!".into()).unwrap_err();
    assert!(err.to_string().contains("Missing encryption salt"));
    assert!(!salt.try_exists().unwrap());
    api::encrypted_db::open_wallet_db_with_passphrase(first, PASSPHRASE).unwrap();
}

#[test]
fn failed_reencryption_restores_the_current_and_previously_updated_wallets() {
    let _fixture = Fixture::new();
    let wallets = api::WALLETS.read().clone();
    let (db, _, _) =
        api::encrypted_db::open_wallet_db_with_passphrase(&wallets[1].id, PASSPHRASE).unwrap();
    // A corrupt ciphertext fails inside the transaction, after SQLCipher
    // has changed the database key for the second wallet.
    db.conn()
        .execute_batch(
            "INSERT INTO frontier_snapshots (height, frontier, created_at, app_version)
         VALUES (1, X'00', '2026-01-01', 'test')",
        )
        .unwrap();
    drop(db);

    let err =
        api::change_app_passphrase(PASSPHRASE.into(), "SharedContactsNew456!".into()).unwrap_err();
    assert!(err.to_string().contains("Failed to decrypt existing data"));
    for wallet in wallets {
        api::encrypted_db::open_wallet_db_with_passphrase(&wallet.id, PASSPHRASE).unwrap();
    }
}

#[test]
fn shared_contacts_remain_available_after_the_app_passphrase_changes() {
    let _fixture = Fixture::new();
    let recipient = address(18);
    let contact = add_contact(WALLET_A, &recipient, "Encrypted contact");
    let new_passphrase = "SharedContactsNew456!";

    api::change_app_passphrase(PASSPHRASE.into(), new_passphrase.into()).unwrap();
    api::lock_app().unwrap();
    api::unlock_app(new_passphrase.into()).unwrap();

    let recovered = get_address_book_entry(WALLET_B.into(), contact.id)
        .unwrap()
        .unwrap();
    assert_eq!(recovered.address, recipient);
    assert_eq!(recovered.label, "Encrypted contact");
    assert_eq!(recovered.wallet_id, WALLET_B);
}
