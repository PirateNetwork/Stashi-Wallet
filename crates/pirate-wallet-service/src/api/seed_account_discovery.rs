use super::*;
use std::collections::{HashMap, HashSet};

/// Matches the historical desktop wallet's unused-address gap rule.
///
/// Shielded ownership cannot be queried without trial decryption, so discovery
/// must be bounded. Accounts 1 through 5 cover the legacy wallet's complete
/// default lookahead while keeping restore work deterministic.
pub(super) const LEGACY_SAPLING_ACCOUNT_GAP_LIMIT: u32 = 5;
const MAX_ZIP32_ACCOUNT_INDEX: u32 = 0x7fff_ffff;

const DISCOVERY_LOG_SCHEMA_VERSION: u8 = 1;

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub(super) struct SeedAccountDiscoveryPreparation {
    pub candidates_added: usize,
    pub existing_keys_linked: usize,
    pub candidate_count: usize,
}

pub(super) fn mark_legacy_sapling_discovery_not_required(repo: &Repository<'_>) -> Result<()> {
    repo.set_legacy_sapling_account_discovery_complete(true)
        .map_err(|error| anyhow!(error.to_string()))
}

fn ironwood_key_material_compatible(
    key: &AccountKey,
    expected: &IronwoodExtendedSpendingKey,
) -> bool {
    key.orchard_extsk.as_deref().is_none_or(|bytes| {
        IronwoodExtendedSpendingKey::from_bytes(bytes)
            .is_ok_and(|stored| stored.same_key_material(expected))
    }) && key.orchard_fvk.as_deref().is_none_or(|bytes| {
        IronwoodExtendedFullViewingKey::from_bytes(bytes)
            .is_ok_and(|stored| stored.same_key_material(&expected.to_extended_fvk()))
    })
}

/// Add the next one or five ZIP-32 accounts as durable wallet keys.
///
/// Unlike restore-time lookahead candidates, these accounts are never retired
/// merely because a scan finds no notes. This makes repeated additions a
/// predictable way to reach sparse account layouts without accepting an
/// arbitrary account index from the UI.
pub(super) fn add_next_seed_accounts(wallet_id: &WalletId, count: u32) -> Result<Vec<u32>> {
    ensure_not_decoy("Add seed accounts")?;
    if count != 1 && count != 5 {
        return Err(anyhow!(
            "Seed accounts can only be added one or five at a time"
        ));
    }

    let wallet = get_wallet_meta(wallet_id)?;
    if wallet.watch_only {
        return Err(anyhow!(
            "Seed accounts are unavailable for view-only wallets"
        ));
    }

    let (_db, repo) = open_wallet_db_for(wallet_id)?;
    let secret = repo
        .get_wallet_secret(wallet_id)?
        .ok_or_else(|| anyhow!("Wallet secret not found for {wallet_id}"))?;
    let mnemonic_bytes = secret
        .encrypted_mnemonic
        .as_deref()
        .ok_or_else(|| anyhow!("This wallet does not have a seed phrase"))?;
    let mnemonic = std::str::from_utf8(mnemonic_bytes)
        .map_err(|_| anyhow!("Stored seed mnemonic is not valid UTF-8"))?;
    let mnemonic_language = wallet_secret_mnemonic_language(&secret, mnemonic)?;

    let metadata = repo.get_seed_derived_account_keys(secret.account_id)?;
    if metadata.iter().any(|entry| entry.is_discovery_candidate) {
        return Err(anyhow!(
            "Wait for the current seed account scan to finish before adding more accounts"
        ));
    }
    let previous_index = metadata.iter().map(|entry| entry.derivation_index).max();
    let first_index = previous_index
        .unwrap_or(0)
        .checked_add(1)
        .ok_or_else(|| anyhow!("No more ZIP-32 account indices are available"))?;
    let last_index = first_index
        .checked_add(count - 1)
        .filter(|index| *index <= MAX_ZIP32_ACCOUNT_INDEX)
        .ok_or_else(|| anyhow!("No more ZIP-32 account indices are available"))?;

    let network = pirate_params::Network::from_type(wallet_network_type(wallet_id)?);
    let seed_bytes = ExtendedSpendingKey::seed_bytes_from_mnemonic_in_language(
        mnemonic,
        Some(mnemonic_language),
    )?;
    let ironwood_master = IronwoodExtendedSpendingKey::master(&seed_bytes)?;
    let existing_account_keys = repo.get_account_keys(secret.account_id)?;
    let created_at = time::UtcDateTime::now().unix_timestamp();
    let mut accounts = Vec::with_capacity(count as usize);
    for (offset, derivation_index) in (first_index..=last_index).enumerate() {
        let sapling_extsk = ExtendedSpendingKey::from_mnemonic_with_account_and_language(
            mnemonic,
            network.network_type,
            derivation_index,
            Some(mnemonic_language),
        )?;
        let ironwood_extsk = ironwood_master.derive_account(network.coin_type, derivation_index)?;
        let sapling_extsk_bytes = sapling_extsk.to_bytes();
        let sapling_dfvk_bytes = sapling_extsk.to_extended_fvk().to_bytes();
        let ironwood_extsk_bytes = ironwood_extsk.to_bytes();
        let ironwood_fvk_bytes = ironwood_extsk.to_extended_fvk().to_bytes();
        let sapling_matches = |key: &AccountKey| {
            key.sapling_extsk.as_ref() == Some(&sapling_extsk_bytes)
                || (key.sapling_extsk.is_none()
                    && key.sapling_dfvk.as_ref() == Some(&sapling_dfvk_bytes))
        };
        let reusable_key = existing_account_keys
            .iter()
            .filter(|key| sapling_matches(key))
            .find(|key| ironwood_key_material_compatible(key, &ironwood_extsk));
        if reusable_key.is_none() && existing_account_keys.iter().any(sapling_matches) {
            return Err(anyhow!(
                "An existing Sapling key for seed account {derivation_index} has incompatible Ironwood material"
            ));
        }
        let key = AccountKey {
            id: reusable_key.and_then(|key| key.id),
            account_id: secret.account_id,
            key_type: KeyType::ImportSpend,
            key_scope: KeyScope::Account,
            label: reusable_key
                .and_then(|key| key.label.clone())
                .or_else(|| Some(format!("Seed account {derivation_index}"))),
            birthday_height: reusable_key.map_or(i64::from(wallet.birthday_height), |key| {
                if key.birthday_height > 0 {
                    key.birthday_height.min(i64::from(wallet.birthday_height))
                } else {
                    i64::from(wallet.birthday_height)
                }
            }),
            created_at: reusable_key.map_or(created_at.saturating_add(offset as i64), |key| {
                key.created_at
            }),
            spendable: true,
            sapling_extsk: Some(sapling_extsk_bytes),
            sapling_dfvk: Some(sapling_dfvk_bytes),
            // Retain historical serialization when the ancestry tag is the
            // only difference; it represents the same seed account.
            orchard_extsk: reusable_key
                .and_then(|key| key.orchard_extsk.clone())
                .or(Some(ironwood_extsk_bytes)),
            orchard_fvk: reusable_key
                .and_then(|key| key.orchard_fvk.clone())
                .or(Some(ironwood_fvk_bytes)),
            encrypted_mnemonic: None,
        };
        accounts.push((derivation_index, repo.encrypt_account_key_fields(&key)?));
    }

    repo.insert_seed_derived_accounts(secret.account_id, previous_index, &accounts)?;
    sync_control::clear_wallet_data_caches(wallet_id);
    let added = (first_index..=last_index).collect::<Vec<_>>();
    append_discovery_event(
        wallet_id,
        "user_added",
        serde_json::json!({
            "first_index": first_index,
            "last_index": last_index,
            "count": count,
            "birthday_height": wallet.birthday_height,
            "sapling": true,
            "ironwood": true,
        }),
    );
    Ok(added)
}

pub(super) fn prepare_legacy_sapling_account_discovery(
    repo: &Repository<'_>,
    secret: &WalletSecret,
    birthday_height: u32,
) -> Result<SeedAccountDiscoveryPreparation> {
    if repo.legacy_sapling_account_discovery_complete()? {
        return Ok(SeedAccountDiscoveryPreparation::default());
    }
    prepare_legacy_seed_candidates(repo, secret, birthday_height)
}

/// Re-derive retired lookahead keys for an explicit rescan. Persist the keys
/// and the replay floor together so an ordinary sync after an interruption
/// cannot advance the old cursor without scanning for the added keys.
pub(super) fn prepare_legacy_seed_recheck(
    db: &Database,
    secret: &WalletSecret,
    birthday_height: u32,
) -> Result<SeedAccountDiscoveryPreparation> {
    let tx = db.unchecked_immediate_transaction()?;
    let repo = Repository::new(db);
    let outcome = prepare_legacy_seed_candidates(&repo, secret, birthday_height)?;
    if outcome.candidate_count > 0 {
        repo.set_legacy_sapling_account_discovery_complete(false)?;
        let from_height = repo
            .get_wallet_birthday_height(secret.account_id)?
            .unwrap_or(u64::from(birthday_height))
            .max(1);
        let spendability = SpendabilityStateStorage::new(db);
        let pending = spendability.load_state()?.required_rescan_from_height;
        if outcome.candidates_added > 0 || pending == 0 || pending > from_height {
            spendability
                .require_key_history_rescan(from_height, SPENDABILITY_REASON_ERR_RESCAN_REQUIRED)?;
        }
    }
    tx.commit()?;
    Ok(outcome)
}

fn prepare_legacy_seed_candidates(
    repo: &Repository<'_>,
    secret: &WalletSecret,
    birthday_height: u32,
) -> Result<SeedAccountDiscoveryPreparation> {
    if secret.extsk.is_empty() || secret.encrypted_mnemonic.is_none() {
        // A signing-locked wallet can still scan candidates it already has.
        return Ok(SeedAccountDiscoveryPreparation {
            candidate_count: repo
                .get_seed_derived_account_keys(secret.account_id)?
                .into_iter()
                .filter(|entry| entry.is_discovery_candidate)
                .count(),
            ..SeedAccountDiscoveryPreparation::default()
        });
    }

    let mnemonic_bytes = secret
        .encrypted_mnemonic
        .as_deref()
        .ok_or_else(|| anyhow!("Seed mnemonic is unavailable for account discovery"))?;
    let mnemonic = std::str::from_utf8(mnemonic_bytes)
        .map_err(|_| anyhow!("Stored seed mnemonic is not valid UTF-8"))?;
    let mnemonic_language = wallet_secret_mnemonic_language(secret, mnemonic)?;
    let network = pirate_params::Network::mainnet();
    let seed = Zeroizing::new(ExtendedSpendingKey::seed_bytes_from_mnemonic_in_language(
        mnemonic,
        Some(mnemonic_language),
    )?);
    let ironwood_master = IronwoodExtendedSpendingKey::master(&seed)?;

    let account_keys = repo.get_account_keys(secret.account_id)?;
    let existing_by_extsk = account_keys
        .iter()
        .filter_map(|key| {
            key.sapling_extsk
                .as_ref()
                .map(|extsk| (extsk.clone(), key.id))
        })
        .filter_map(|(extsk, id)| id.map(|id| (extsk, id)))
        .collect::<HashMap<_, _>>();
    let existing_metadata = repo.get_seed_derived_account_keys(secret.account_id)?;
    let existing_indices = existing_metadata
        .iter()
        .map(|metadata| metadata.derivation_index)
        .collect::<HashSet<_>>();

    let mut outcome = SeedAccountDiscoveryPreparation::default();
    for derivation_index in 1..=LEGACY_SAPLING_ACCOUNT_GAP_LIMIT {
        if existing_indices.contains(&derivation_index) {
            continue;
        }

        let extsk = ExtendedSpendingKey::from_mnemonic_with_account_and_language(
            mnemonic,
            network.network_type,
            derivation_index,
            Some(mnemonic_language),
        )?;
        let extsk_bytes = extsk.to_bytes();
        let key_id = if let Some(key_id) = existing_by_extsk.get(&extsk_bytes).copied() {
            // Never retire a key the user explicitly imported before discovery.
            repo.upsert_seed_derived_account_key(
                key_id,
                secret.account_id,
                derivation_index,
                false,
            )?;
            outcome.existing_keys_linked += 1;
            key_id
        } else {
            let ironwood_extsk =
                ironwood_master.derive_account(network.coin_type, derivation_index)?;
            let key = AccountKey {
                id: None,
                account_id: secret.account_id,
                key_type: KeyType::ImportSpend,
                key_scope: KeyScope::Account,
                label: Some(format!("Seed account {derivation_index}")),
                birthday_height: i64::from(birthday_height),
                created_at: time::UtcDateTime::now().unix_timestamp(),
                spendable: true,
                sapling_extsk: Some(extsk_bytes),
                sapling_dfvk: Some(extsk.to_extended_fvk().to_bytes()),
                orchard_extsk: Some(ironwood_extsk.to_bytes()),
                orchard_fvk: Some(ironwood_extsk.to_extended_fvk().to_bytes()),
                encrypted_mnemonic: None,
            };
            let encrypted = repo.encrypt_account_key_fields(&key)?;
            let key_id = repo.upsert_account_key(&encrypted)?;
            repo.upsert_seed_derived_account_key(
                key_id,
                secret.account_id,
                derivation_index,
                true,
            )?;
            outcome.candidates_added += 1;
            key_id
        };

        tracing::debug!(
            key_id,
            derivation_index,
            "Prepared legacy Sapling seed account lookahead"
        );
    }

    outcome.candidate_count = repo
        .get_seed_derived_account_keys(secret.account_id)?
        .into_iter()
        .filter(|metadata| metadata.is_discovery_candidate)
        .count();
    append_discovery_event(
        &secret.wallet_id,
        "prepared",
        serde_json::json!({
            "candidates_added": outcome.candidates_added,
            "existing_keys_linked": outcome.existing_keys_linked,
            "candidate_count": outcome.candidate_count,
            "gap_limit": LEGACY_SAPLING_ACCOUNT_GAP_LIMIT,
        }),
    );
    Ok(outcome)
}

pub(super) fn finalize_legacy_sapling_account_discovery(
    wallet_id: &WalletId,
) -> Result<pirate_storage_sqlite::SeedAccountDiscoveryFinalization> {
    let (db, repo) = open_wallet_db_for(wallet_id)?;
    if repo.legacy_sapling_account_discovery_complete()?
        || SpendabilityStateStorage::new(&db)
            .load_state()?
            .required_rescan_from_height
            > 0
    {
        return Ok(pirate_storage_sqlite::SeedAccountDiscoveryFinalization::default());
    }
    let secret = repo
        .get_wallet_secret(wallet_id)?
        .ok_or_else(|| anyhow!("Wallet secret not found for {wallet_id}"))?;
    let outcome = repo.finalize_legacy_sapling_account_discovery(secret.account_id)?;
    if repo.legacy_sapling_account_discovery_complete()? {
        append_discovery_event(
            wallet_id,
            "finalized",
            serde_json::json!({
                "retained": outcome.retained,
                "retired": outcome.retired,
                "highest_used_index": outcome.highest_used_index,
                "gap_limit": LEGACY_SAPLING_ACCOUNT_GAP_LIMIT,
            }),
        );
    }
    Ok(outcome)
}

fn append_discovery_event(wallet_id: &str, phase: &str, data: serde_json::Value) {
    let timestamp = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap_or_default()
        .as_millis();
    let event = serde_json::json!({
        "id": "log_seed_account_discovery",
        "timestamp": timestamp,
        "location": "api::seed_account_discovery",
        "message": "seed account discovery",
        "data": {
            "schema_version": DISCOVERY_LOG_SCHEMA_VERSION,
            "wallet_id": wallet_id,
            "phase": phase,
            "details": data,
        },
        "sessionId": "debug-session",
        "runId": "run1",
        "hypothesisId": "K",
    });
    pirate_core::debug_log::append_line(&event.to_string());
}

#[cfg(test)]
mod tests {
    use super::*;
    use pirate_storage_sqlite::{EncryptionAlgorithm, MasterKey, NoteRecord, SyncStateStorage};

    const MNEMONIC: &str =
        "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about";

    #[test]
    fn saved_birthday_correction_reaches_the_seed_rescan_after_reopening() {
        let _guard = GLOBAL_WALLET_STATE_TEST_MUTEX.lock().unwrap();
        reset_global_wallet_state_for_tests();
        let directory = tempfile::tempdir().unwrap();
        let storage = directory.path().to_string_lossy().into_owned();
        configure_wallet_storage(storage.clone(), "test-passphrase".into()).unwrap();
        let wallet_id = restore_wallet(
            "Restored".into(),
            MNEMONIC.into(),
            Some(60_000),
            Some(MnemonicLanguage::English),
        )
        .unwrap();
        let (_, repo) = open_wallet_db_for(&wallet_id).unwrap();
        let secret = repo.get_wallet_secret(&wallet_id).unwrap().unwrap();

        // A custom rescan, even at a later height, cannot commit a correction.
        wallet_registry::apply_pending_seed_birthday(&wallet_id, 600_000, &repo, &secret).unwrap();
        assert_eq!(
            repo.get_wallet_birthday_height(secret.account_id).unwrap(),
            Some(60_000)
        );
        set_wallet_birthday_height(wallet_id.clone(), 600_000).unwrap();
        drop(repo);
        reset_global_wallet_state_for_tests();
        configure_wallet_storage(storage, "test-passphrase".into()).unwrap();

        let (db, repo) = open_wallet_db_for(&wallet_id).unwrap();
        wallet_registry::apply_pending_seed_birthday(&wallet_id, 60_000, &repo, &secret).unwrap();
        assert_eq!(
            repo.get_wallet_birthday_height(secret.account_id).unwrap(),
            Some(60_000)
        );
        wallet_registry::apply_pending_seed_birthday(&wallet_id, 600_000, &repo, &secret).unwrap();
        prepare_legacy_seed_recheck(&db, &secret, 600_000).unwrap();
        let keys = repo.get_account_keys(secret.account_id).unwrap();
        assert_eq!(keys.len(), 6);
        assert!(keys.iter().all(|key| key.birthday_height == 600_000));
        let spendability = SpendabilityStateStorage::new(&db).load_state().unwrap();
        assert_eq!(spendability.required_rescan_from_height, 600_000);
        assert!(!spendability.spendable);
        drop(repo);
        drop(db);
        reset_global_wallet_state_for_tests();
    }

    #[test]
    fn saved_birthday_correction_preserves_known_history_and_pending_recovery() {
        let file = tempfile::NamedTempFile::new().unwrap();
        let key = EncryptionKey::from_legacy_password("birthday-correction-fixture");
        let master_key = MasterKey::generate(EncryptionAlgorithm::ChaCha20Poly1305);
        let db = Database::open(file.path(), &key, master_key).unwrap();
        let repo = Repository::new(&db);
        let secret = restored_seed_fixture(&repo);
        repo.reconcile_primary_seed_account_key(&secret, 60_000)
            .unwrap();
        prepare_legacy_sapling_account_discovery(&repo, &secret, 60_000).unwrap();
        let candidates = repo
            .get_seed_derived_account_keys(secret.account_id)
            .unwrap();
        // A separately imported key can also be linked to a seed index.
        let linked_import = candidates[0].key_id;
        repo.upsert_seed_derived_account_key(linked_import, secret.account_id, 1, false)
            .unwrap();
        for (candidate, pool) in [
            (&candidates[1], StoredNoteType::Sapling),
            (&candidates[2], StoredNoteType::Ironwood),
        ] {
            let index = candidate.derivation_index as u8;
            repo.insert_note(&NoteRecord {
                id: None,
                account_id: secret.account_id,
                key_id: Some(candidate.key_id),
                note_type: pool,
                value: 50,
                nullifier: vec![index; 32],
                commitment: vec![index; 32],
                spent: pool == StoredNoteType::Sapling,
                height: 4_180_000,
                txid: vec![index; 32],
                output_index: 0,
                address_id: None,
                spent_txid: None,
                diversifier: None,
                note: None,
                position: Some(0),
                memo: None,
            })
            .unwrap();
        }

        let spendability = SpendabilityStateStorage::new(&db);
        spendability
            .require_key_history_rescan(60_000, SPENDABILITY_REASON_ERR_RESCAN_REQUIRED)
            .unwrap();
        let pending = spendability.load_state().unwrap();
        let correct = || {
            repo.correct_inherited_seed_birthdays(
                &secret,
                4_200_000,
                SPENDABILITY_REASON_ERR_RESCAN_REQUIRED,
            )
            .unwrap()
        };
        assert!(!correct());
        assert_eq!(
            spendability.load_state().unwrap().key_import_generation,
            pending.key_import_generation
        );
        assert!(repo
            .get_account_keys(secret.account_id)
            .unwrap()
            .iter()
            .all(|key| key.birthday_height == 60_000));

        // Resume the correction after the earlier recovery requirement ends.
        assert!(spendability
            .complete_required_rescan(pending.key_import_generation, 60_000)
            .unwrap());
        assert!(correct());
        for key in repo.get_account_keys(secret.account_id).unwrap() {
            let retained = [linked_import, candidates[1].key_id, candidates[2].key_id]
                .contains(&key.id.unwrap());
            let expected = if retained { 60_000 } else { 4_200_000 };
            assert_eq!(key.birthday_height, expected);
        }
        assert_eq!(
            spendability
                .load_state()
                .unwrap()
                .required_rescan_from_height,
            60_000
        );
    }

    #[test]
    fn seed_account_reuse_accepts_historical_ironwood_tags_only() {
        let seed = ExtendedSpendingKey::seed_bytes_from_mnemonic_in_language(
            MNEMONIC,
            Some(MnemonicLanguage::English),
        )
        .unwrap();
        let expected = IronwoodExtendedSpendingKey::master(&seed)
            .unwrap()
            .derive_account(141, 1)
            .unwrap();
        let mut historical = expected.clone();
        historical.parent_fvk_tag[0] ^= 0xff;
        let mut key = AccountKey {
            id: Some(1),
            account_id: 1,
            key_type: KeyType::ImportSpend,
            key_scope: KeyScope::Account,
            label: None,
            birthday_height: 1,
            created_at: 1,
            spendable: true,
            sapling_extsk: None,
            sapling_dfvk: None,
            orchard_extsk: Some(historical.to_bytes()),
            orchard_fvk: Some(historical.to_extended_fvk().to_bytes()),
            encrypted_mnemonic: None,
        };
        assert!(ironwood_key_material_compatible(&key, &expected));

        let mut changed = historical.clone();
        changed.chain_code[0] ^= 1;
        key.orchard_extsk = Some(changed.to_bytes());
        assert!(!ironwood_key_material_compatible(&key, &expected));

        key.orchard_extsk = Some(historical.to_bytes());
        let other = IronwoodExtendedSpendingKey::master(&seed)
            .unwrap()
            .derive_account(141, 2)
            .unwrap();
        key.orchard_fvk = Some(other.to_extended_fvk().to_bytes());
        assert!(!ironwood_key_material_compatible(&key, &expected));

        key.orchard_fvk = Some(vec![0; 10]);
        assert!(!ironwood_key_material_compatible(&key, &expected));
    }

    fn restored_seed_fixture(repo: &Repository<'_>) -> WalletSecret {
        let account_id = repo
            .insert_account(&Account {
                id: None,
                name: "Restored".to_string(),
                created_at: 1,
            })
            .unwrap();
        let account_zero = ExtendedSpendingKey::from_mnemonic_with_account_and_language(
            MNEMONIC,
            NetworkType::Mainnet,
            0,
            Some(MnemonicLanguage::English),
        )
        .unwrap();
        let secret = WalletSecret {
            wallet_id: "restored-wallet".to_string(),
            account_id,
            extsk: account_zero.to_bytes(),
            dfvk: Some(account_zero.to_extended_fvk().to_bytes()),
            orchard_extsk: None,
            sapling_ivk: None,
            orchard_ivk: None,
            encrypted_mnemonic: Some(MNEMONIC.as_bytes().to_vec()),
            mnemonic_language: Some(MnemonicLanguage::English.as_key().to_string()),
            created_at: 1,
        };
        repo.upsert_wallet_secret(&repo.encrypt_wallet_secret_fields(&secret).unwrap())
            .unwrap();
        secret
    }

    #[test]
    fn rescan_rechecks_retired_groups_and_keeps_discovered_accounts_after_reopen() {
        let file = tempfile::NamedTempFile::new().unwrap();
        let key = EncryptionKey::from_passphrase("legacy-discovery", &[0x44; 32]).unwrap();
        let master_key = MasterKey::generate(EncryptionAlgorithm::ChaCha20Poly1305);
        let db = Database::open(file.path(), &key, master_key.clone()).unwrap();
        let repo = Repository::new(&db);
        let secret = restored_seed_fixture(&repo);
        let account_id = secret.account_id;
        let first = prepare_legacy_sapling_account_discovery(&repo, &secret, 1).unwrap();
        let second = prepare_legacy_sapling_account_discovery(&repo, &secret, 1).unwrap();
        let metadata = repo.get_seed_derived_account_keys(account_id).unwrap();

        assert_eq!(first.candidates_added, 5);
        assert_eq!(first.candidate_count, 5);
        assert_eq!(second.candidates_added, 0);
        assert_eq!(second.candidate_count, 5);
        assert_eq!(
            metadata
                .iter()
                .map(|entry| entry.derivation_index)
                .collect::<Vec<_>>(),
            vec![1, 2, 3, 4, 5]
        );
        for entry in &metadata {
            let stored = repo
                .get_account_key_by_id(entry.key_id)
                .unwrap()
                .expect("candidate account key");
            let expected = ExtendedSpendingKey::from_mnemonic_with_account_and_language(
                MNEMONIC,
                NetworkType::Mainnet,
                entry.derivation_index,
                Some(MnemonicLanguage::English),
            )
            .unwrap();
            assert_eq!(stored.sapling_extsk, Some(expected.to_bytes()));
            let seed = ExtendedSpendingKey::seed_bytes_from_mnemonic(MNEMONIC).unwrap();
            let ironwood = IronwoodExtendedSpendingKey::master(&seed)
                .unwrap()
                .derive_account(141, entry.derivation_index)
                .unwrap();
            assert_eq!(stored.orchard_extsk, Some(ironwood.to_bytes()));
            assert_eq!(
                stored.orchard_fvk,
                Some(ironwood.to_extended_fvk().to_bytes())
            );
        }

        let finalized = repo
            .finalize_legacy_sapling_account_discovery(account_id)
            .unwrap();
        assert_eq!(finalized.retired, 5);
        assert!(repo
            .get_seed_derived_account_keys(account_id)
            .unwrap()
            .is_empty());
        assert_eq!(
            prepare_legacy_sapling_account_discovery(&repo, &secret, 100)
                .unwrap()
                .candidate_count,
            0,
        );

        // A later explicit rescan recreates the retired keys as hidden. A
        // restart immediately after preparing the rescan must preserve both
        // the candidates and their historical coverage requirement.
        let recheck = prepare_legacy_seed_recheck(&db, &secret, 100).unwrap();
        assert_eq!(recheck.candidates_added, 5);
        drop(repo);
        drop(db);
        let db = Database::open_existing(file.path(), &key, master_key.clone()).unwrap();
        let repo = Repository::new(&db);
        let spendability = SpendabilityStateStorage::new(&db);
        let pending = spendability.load_state().unwrap();
        assert_eq!(pending.required_rescan_from_height, 100);
        assert!(!pending.spendable);
        assert!(!repo.legacy_sapling_account_discovery_complete().unwrap());
        assert_eq!(
            prepare_legacy_seed_recheck(&db, &secret, 100)
                .unwrap()
                .candidates_added,
            0
        );
        assert_eq!(
            spendability.load_state().unwrap().key_import_generation,
            pending.key_import_generation
        );

        let candidates = repo.get_seed_derived_account_keys(account_id).unwrap();
        assert!(candidates.iter().all(|entry| entry.is_discovery_candidate));
        let finish = |from, target| {
            super::super::sync_control::finish_key_history_replay(
                &db,
                &secret.wallet_id,
                pending.key_import_generation,
                from,
                target,
            )
            .unwrap()
        };
        // Store the same note records as the shielded scan would. A spent
        // Sapling note also establishes that its group was used.
        for (candidate, pool, spent) in [
            (&candidates[1], StoredNoteType::Sapling, true),
            (&candidates[3], StoredNoteType::Ironwood, false),
        ] {
            let index = candidate.derivation_index as u8;
            repo.insert_note(&NoteRecord {
                id: None,
                account_id,
                key_id: Some(candidate.key_id),
                note_type: pool,
                value: 50,
                nullifier: vec![index; 32],
                commitment: vec![index; 32],
                spent,
                height: 200,
                txid: vec![index; 32],
                output_index: 0,
                address_id: None,
                spent_txid: None,
                diversifier: None,
                note: None,
                position: Some(0),
                memo: None,
            })
            .unwrap();
        }
        assert!(!finish(100, 250)); // Only note writes, no committed scan cursor.
        let sync_state = SyncStateStorage::new(&db);
        sync_state.save_sync_state(250, 250, 250).unwrap();
        assert!(!finish(100, 250)); // Updating heights alone leaves writes pending.
        sync_state
            .save_sync_progress(&[], 250, 250, 250, 0)
            .unwrap();
        assert!(!finish(201, 250)); // A later start cannot satisfy the floor.
        assert!(finish(100, 250));
        drop(repo);
        drop(db);

        let db = Database::open_existing(file.path(), &key, master_key).unwrap();
        let repo = Repository::new(&db);
        let visible = repo.get_seed_derived_account_keys(account_id).unwrap();
        assert_eq!(visible.len(), 2);
        for (retained, original) in visible.iter().zip([&candidates[1], &candidates[3]]) {
            assert_eq!(retained.key_id, original.key_id);
            assert_eq!(retained.derivation_index, original.derivation_index);
            assert!(!retained.is_discovery_candidate);
        }
        assert_eq!(
            prepare_legacy_seed_recheck(&db, &secret, 100)
                .unwrap()
                .candidates_added,
            3
        );
        let rediscovered = repo.get_seed_derived_account_keys(account_id).unwrap();
        assert_eq!(rediscovered[1], visible[0]);
        assert_eq!(rediscovered[3], visible[1]);

        let viewing_secret = WalletSecret {
            extsk: Vec::new(),
            encrypted_mnemonic: None,
            ..secret
        };
        let locked_recheck = prepare_legacy_seed_recheck(&db, &viewing_secret, 100).unwrap();
        assert_eq!(locked_recheck.candidates_added, 0);
        assert_eq!(locked_recheck.candidate_count, 3);
    }
}
