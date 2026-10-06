use super::*;
use pirate_core::{inspect_mnemonic, MnemonicLanguage};
use pirate_params::{Network, NetworkType};
use zeroize::Zeroizing;

impl Repository<'_> {
    /// Check whether a stored seed secret lacks Ironwood material, without
    /// revealing spending fields while a signing session is locked.
    pub fn seed_ironwood_secret_upgrade_pending(&self, wallet_id: &str) -> Result<bool> {
        self.db
            .conn()
            .query_row(
                "SELECT EXISTS(SELECT 1 FROM wallet_secrets WHERE wallet_id = ?1 AND encrypted_mnemonic IS NOT NULL AND orchard_extsk IS NULL)",
                [wallet_id],
                |row| row.get(0),
            )
            .map_err(Into::into)
    }

    /// Fill absent Ironwood material only when the seed demonstrably owns the
    /// existing Sapling account. The caller owns the reconciliation transaction.
    pub(super) fn upgrade_seed_ironwood_material(
        &self,
        supplied_secret: &WalletSecret,
    ) -> Result<(WalletSecret, bool)> {
        let stored_secret = self.get_wallet_secret(&supplied_secret.wallet_id)?;
        let mut secret = stored_secret.as_ref().unwrap_or(supplied_secret).clone();
        if secret.account_id != supplied_secret.account_id || secret.extsk != supplied_secret.extsk
        {
            return Err(Error::Validation(
                "Wallet seed changed during key reconciliation; retry the operation".into(),
            ));
        }
        let Some(mnemonic_bytes) = secret.encrypted_mnemonic.as_deref() else {
            // A Sapling spending/viewing key cannot recover an Ironwood key.
            // Locked signing sessions also expose no mnemonic; defer the upgrade.
            return Ok((secret, false));
        };
        let keys = self.get_account_keys(secret.account_id)?;
        let provenance = self.get_seed_derived_account_keys(secret.account_id)?;
        let primary_matches = |key: &AccountKey| {
            key.key_scope == KeyScope::Account
                && key.sapling_extsk.as_deref() == Some(secret.extsk.as_slice())
        };
        let needs_upgrade = secret.orchard_extsk.is_none()
            || keys.iter().any(|key| {
                (primary_matches(key)
                    || provenance.iter().any(|entry| key.id == Some(entry.key_id)))
                    && (key.orchard_extsk.is_none() || key.orchard_fvk.is_none())
            });
        if !needs_upgrade {
            // Receive polls regularly. Do not repeat mnemonic PBKDF2 derivation
            // once the stored key set is complete.
            return Ok((secret, false));
        }
        let mnemonic = std::str::from_utf8(mnemonic_bytes)
            .map_err(|_| Error::Validation("Stored seed mnemonic is not valid UTF-8".into()))?;
        let language = secret
            .mnemonic_language
            .as_deref()
            .and_then(MnemonicLanguage::from_key)
            .or_else(|| inspect_mnemonic(mnemonic).detected_language)
            .unwrap_or(MnemonicLanguage::English);

        // Wallet secrets have no network field. Verify the complete account-0
        // Sapling key against the seed instead of guessing from UI labels.
        // Testnet and regtest share the same coin type and key derivation.
        let network = [NetworkType::Mainnet, NetworkType::Testnet]
            .into_iter()
            .find_map(|network_type| {
                ExtendedSpendingKey::from_mnemonic_with_account_and_language(
                    mnemonic,
                    network_type,
                    0,
                    Some(language),
                )
                .ok()
                .filter(|derived| derived.to_bytes() == secret.extsk)
                .map(|_| Network::from_type(network_type))
            });
        let Some(network) = network else {
            // Legacy or externally paired keys may not use this seed's ZIP-32
            // account-0 path. Preserve them rather than silently change ownership.
            return Ok((secret, false));
        };
        let seed = Zeroizing::new(
            ExtendedSpendingKey::seed_bytes_from_mnemonic_in_language(mnemonic, Some(language))
                .map_err(|error| Error::Validation(format!("Invalid stored seed: {error}")))?,
        );
        let master = IronwoodExtendedSpendingKey::master(&seed)
            .map_err(|error| Error::Validation(format!("Invalid Ironwood seed: {error}")))?;
        let derived_primary = master
            .derive_account(network.coin_type, 0)
            .map_err(|error| Error::Validation(format!("Invalid Ironwood account: {error}")))?;
        let mut changed = false;
        if secret.orchard_extsk.is_none() {
            // Retain the exact historical serialization if the key is already
            // stored in the account group but absent from the wallet secret.
            let existing = keys
                .iter()
                .filter(|key| primary_matches(key))
                .find_map(|key| {
                    key.orchard_extsk.as_deref().filter(|bytes| {
                        IronwoodExtendedSpendingKey::from_bytes(bytes)
                            .is_ok_and(|stored| stored.same_key_material(&derived_primary))
                    })
                });
            secret.orchard_extsk = Some(
                existing
                    .map(<[u8]>::to_vec)
                    .unwrap_or_else(|| derived_primary.to_bytes()),
            );
            if stored_secret.is_some() {
                let encrypted = self.encrypt_optional_spending_blob_for_wallet(
                    &secret.wallet_id,
                    secret.orchard_extsk.as_deref(),
                )?;
                self.db.conn().execute(
                    "UPDATE wallet_secrets SET orchard_extsk = ?1 WHERE wallet_id = ?2 AND orchard_extsk IS NULL",
                    params![encrypted, secret.wallet_id],
                )?;
            }
            changed = true;
        }
        let primary = IronwoodExtendedSpendingKey::from_bytes(
            secret
                .orchard_extsk
                .as_deref()
                .expect("Ironwood key present"),
        )
        .map_err(|error| Error::Validation(format!("Invalid Ironwood spending key: {error}")))?;

        for mut key in keys {
            if key.orchard_extsk.is_some() && key.orchard_fvk.is_some() {
                continue;
            }
            let expected = if primary_matches(&key) {
                primary.clone()
            } else if let Some(entry) = provenance.iter().find(|entry| key.id == Some(entry.key_id))
            {
                let expected_sapling =
                    ExtendedSpendingKey::from_mnemonic_with_account_and_language(
                        mnemonic,
                        network.network_type,
                        entry.derivation_index,
                        Some(language),
                    )
                    .map_err(|error| Error::Validation(format!("Invalid seed account: {error}")))?;
                if key.key_scope != KeyScope::Account
                    || key.sapling_extsk.as_deref() != Some(expected_sapling.to_bytes().as_slice())
                {
                    // Provenance alone is insufficient: verify the actual key.
                    continue;
                }
                master
                    .derive_account(network.coin_type, entry.derivation_index)
                    .map_err(|error| {
                        Error::Validation(format!("Invalid Ironwood account: {error}"))
                    })?
            } else {
                continue;
            };
            if key.orchard_extsk.as_deref().is_some_and(|bytes| {
                !IronwoodExtendedSpendingKey::from_bytes(bytes)
                    .is_ok_and(|stored| stored.same_key_material(&expected))
            }) || key.orchard_fvk.as_deref().is_some_and(|bytes| {
                !IronwoodExtendedFullViewingKey::from_bytes(bytes)
                    .is_ok_and(|stored| stored.same_key_material(&expected.to_extended_fvk()))
            }) {
                // Preserve explicitly paired/imported Ironwood material. Never
                // graft this seed's spending key onto a different viewing key.
                continue;
            }
            if key.orchard_extsk.is_none() {
                key.orchard_extsk = Some(expected.to_bytes());
            }
            if key.orchard_fvk.is_none() {
                let spending = IronwoodExtendedSpendingKey::from_bytes(
                    key.orchard_extsk.as_deref().expect("Ironwood key present"),
                )
                .map_err(|error| {
                    Error::Validation(format!("Invalid Ironwood spending key: {error}"))
                })?;
                key.orchard_fvk = Some(spending.to_extended_fvk().to_bytes());
            }
            self.upsert_account_key(&self.encrypt_account_key_fields(&key)?)?;
            changed = true;
        }
        Ok((secret, changed))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{EncryptionAlgorithm, EncryptionKey};

    const MNEMONIC: &str =
        "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about";

    fn test_db() -> Database {
        let file = tempfile::NamedTempFile::new().unwrap();
        let key = EncryptionKey::from_passphrase("ironwood-upgrade", &[0x55; 32]).unwrap();
        let master = MasterKey::generate(EncryptionAlgorithm::ChaCha20Poly1305);
        Database::open(file.path(), &key, master).unwrap()
    }

    fn legacy_seed(repo: &Repository<'_>, mnemonic: &str, network: NetworkType) -> WalletSecret {
        let account_id = repo
            .insert_account(&Account {
                id: None,
                name: "Legacy seed".into(),
                created_at: 1,
            })
            .unwrap();
        let sapling =
            ExtendedSpendingKey::from_mnemonic_with_account(mnemonic, network, 0).unwrap();
        let secret = WalletSecret {
            wallet_id: uuid::Uuid::new_v4().to_string(),
            account_id,
            extsk: sapling.to_bytes(),
            dfvk: Some(sapling.to_extended_fvk().to_bytes()),
            orchard_extsk: None,
            sapling_ivk: None,
            orchard_ivk: None,
            encrypted_mnemonic: Some(mnemonic.as_bytes().to_vec()),
            mnemonic_language: None,
            created_at: 1,
        };
        repo.upsert_wallet_secret(&repo.encrypt_wallet_secret_fields(&secret).unwrap())
            .unwrap();
        let mut primary = seed_key(&secret, 0, mnemonic, network);
        primary.key_type = KeyType::Seed;
        primary.encrypted_mnemonic = secret.encrypted_mnemonic.clone();
        repo.upsert_account_key(&repo.encrypt_account_key_fields(&primary).unwrap())
            .unwrap();
        secret
    }

    fn seed_key(
        secret: &WalletSecret,
        index: u32,
        mnemonic: &str,
        network: NetworkType,
    ) -> AccountKey {
        let sapling =
            ExtendedSpendingKey::from_mnemonic_with_account(mnemonic, network, index).unwrap();
        AccountKey {
            id: None,
            account_id: secret.account_id,
            key_type: KeyType::ImportSpend,
            key_scope: KeyScope::Account,
            label: Some(format!("Existing seed account {index}")),
            birthday_height: 10,
            created_at: 1,
            spendable: true,
            sapling_extsk: Some(sapling.to_bytes()),
            sapling_dfvk: Some(sapling.to_extended_fvk().to_bytes()),
            orchard_extsk: None,
            orchard_fvk: None,
            encrypted_mnemonic: None,
        }
    }

    fn ironwood(mnemonic: &str, network: NetworkType, index: u32) -> IronwoodExtendedSpendingKey {
        let seed = ExtendedSpendingKey::seed_bytes_from_mnemonic(mnemonic).unwrap();
        IronwoodExtendedSpendingKey::master(&seed)
            .unwrap()
            .derive_account(Network::from_type(network).coin_type, index)
            .unwrap()
    }

    #[test]
    fn upgrades_primary_and_tracked_seed_accounts_without_replacing_keys() {
        let db = test_db();
        let repo = Repository::new(&db);
        let secret = legacy_seed(&repo, MNEMONIC, NetworkType::Mainnet);
        let primary_id = repo.get_account_keys(secret.account_id).unwrap()[0]
            .id
            .unwrap();
        let mut tracked = Vec::new();
        for index in [1, 5, 17] {
            let mut key = seed_key(&secret, index, MNEMONIC, NetworkType::Mainnet);
            if index == 1 {
                let mut historical = ironwood(MNEMONIC, NetworkType::Mainnet, index);
                historical.parent_fvk_tag[0] ^= 0xff;
                key.orchard_extsk = Some(historical.to_bytes());
            }
            if index == 5 {
                // Preserve an explicitly paired Ironwood account, even when it
                // does not match the account derived from the Sapling seed.
                let foreign = ironwood(MNEMONIC, NetworkType::Mainnet, 6);
                key.orchard_extsk = Some(foreign.to_bytes());
                key.orchard_fvk = Some(foreign.to_extended_fvk().to_bytes());
            }
            let id = repo
                .upsert_account_key(&repo.encrypt_account_key_fields(&key).unwrap())
                .unwrap();
            repo.upsert_seed_derived_account_key(id, secret.account_id, index, false)
                .unwrap();
            tracked.push((id, index, key));
        }
        let imported = seed_key(&secret, 8, MNEMONIC, NetworkType::Mainnet);
        let imported_id = repo
            .upsert_account_key(&repo.encrypt_account_key_fields(&imported).unwrap())
            .unwrap();

        let (id, replay) = repo
            .reconcile_primary_seed_account_key(&secret, 20)
            .unwrap();
        assert_eq!(id, primary_id);
        assert!(replay);
        assert!(repo.seed_key_scan_replay_required().unwrap());
        assert_eq!(repo.get_account_keys(secret.account_id).unwrap().len(), 5);
        let updated_secret = repo.get_wallet_secret(&secret.wallet_id).unwrap().unwrap();
        assert_eq!(updated_secret.extsk, secret.extsk);
        assert_eq!(updated_secret.dfvk, secret.dfvk);
        assert_eq!(updated_secret.encrypted_mnemonic, secret.encrypted_mnemonic);
        assert_eq!(
            updated_secret.orchard_extsk,
            Some(ironwood(MNEMONIC, NetworkType::Mainnet, 0).to_bytes())
        );
        for (id, index, before) in &tracked {
            let after = repo.get_account_key_by_id(*id).unwrap().unwrap();
            assert_eq!(after.id, Some(*id));
            assert_eq!(after.sapling_extsk, before.sapling_extsk);
            assert_eq!(after.sapling_dfvk, before.sapling_dfvk);
            assert_eq!(after.label, before.label);
            assert_eq!(after.birthday_height, before.birthday_height);
            if let Some(bytes) = &before.orchard_extsk {
                assert_eq!(after.orchard_extsk.as_ref(), Some(bytes));
            } else {
                assert_eq!(
                    after.orchard_extsk,
                    Some(ironwood(MNEMONIC, NetworkType::Mainnet, *index).to_bytes())
                );
            }
            if before.orchard_fvk.is_some() {
                assert_eq!(after.orchard_fvk, before.orchard_fvk);
            } else {
                let spending = IronwoodExtendedSpendingKey::from_bytes(
                    after.orchard_extsk.as_deref().unwrap(),
                )
                .unwrap();
                assert_eq!(
                    after.orchard_fvk,
                    Some(spending.to_extended_fvk().to_bytes())
                );
            }
        }
        let after_import = repo.get_account_key_by_id(imported_id).unwrap().unwrap();
        assert_eq!(after_import.orchard_extsk, None);
        assert_eq!(after_import.orchard_fvk, None);

        // Repeated Receive reads may pass an older secret snapshot. They must
        // preserve the upgrade and must not clear the pending scan marker.
        assert_eq!(
            repo.reconcile_primary_seed_account_key(&secret, 20)
                .unwrap(),
            (primary_id, true)
        );
        repo.clear_seed_key_scan_replay_required().unwrap();
        assert_eq!(
            repo.reconcile_primary_seed_account_key(&secret, 20)
                .unwrap(),
            (primary_id, false)
        );
    }

    #[test]
    fn checks_seed_ownership_and_account_index_before_adding_ironwood() {
        let db = test_db();
        let repo = Repository::new(&db);
        let secret = legacy_seed(&repo, MNEMONIC, NetworkType::Mainnet);
        let wrong_index = seed_key(&secret, 2, MNEMONIC, NetworkType::Mainnet);
        let id = repo
            .upsert_account_key(&repo.encrypt_account_key_fields(&wrong_index).unwrap())
            .unwrap();
        repo.upsert_seed_derived_account_key(id, secret.account_id, 3, false)
            .unwrap();
        repo.reconcile_primary_seed_account_key(&secret, 20)
            .unwrap();
        let unchanged = repo.get_account_key_by_id(id).unwrap().unwrap();
        assert_eq!(unchanged.orchard_extsk, None);
        assert_eq!(unchanged.orchard_fvk, None);

        let mut foreign_view = seed_key(&secret, 4, MNEMONIC, NetworkType::Mainnet);
        foreign_view.orchard_fvk = Some(
            ironwood(MNEMONIC, NetworkType::Mainnet, 7)
                .to_extended_fvk()
                .to_bytes(),
        );
        let foreign_id = repo
            .upsert_account_key(&repo.encrypt_account_key_fields(&foreign_view).unwrap())
            .unwrap();
        repo.upsert_seed_derived_account_key(foreign_id, secret.account_id, 4, false)
            .unwrap();
        repo.reconcile_primary_seed_account_key(&secret, 20)
            .unwrap();
        let unchanged = repo.get_account_key_by_id(foreign_id).unwrap().unwrap();
        assert_eq!(unchanged.orchard_extsk, None);
        assert_eq!(unchanged.orchard_fvk, foreign_view.orchard_fvk);

        let other_db = test_db();
        let other_repo = Repository::new(&other_db);
        let mut wrong_seed = legacy_seed(&other_repo, MNEMONIC, NetworkType::Mainnet);
        let different_mnemonic =
            pirate_core::mnemonic::mnemonic_from_entropy(&[1; 16], MnemonicLanguage::English)
                .unwrap();
        wrong_seed.encrypted_mnemonic = Some(different_mnemonic.into_bytes());
        other_repo
            .upsert_wallet_secret(
                &other_repo
                    .encrypt_wallet_secret_fields(&wrong_seed)
                    .unwrap(),
            )
            .unwrap();
        let (_, changed) = other_repo
            .upgrade_seed_ironwood_material(&wrong_seed)
            .unwrap();
        assert!(!changed);
        assert_eq!(
            other_repo
                .get_wallet_secret(&wrong_seed.wallet_id)
                .unwrap()
                .unwrap()
                .orchard_extsk,
            None
        );

        wrong_seed.encrypted_mnemonic = None;
        other_repo
            .upsert_wallet_secret(
                &other_repo
                    .encrypt_wallet_secret_fields(&wrong_seed)
                    .unwrap(),
            )
            .unwrap();
        let (_, changed) = other_repo
            .upgrade_seed_ironwood_material(&wrong_seed)
            .unwrap();
        assert!(
            !changed,
            "standalone Sapling keys cannot manufacture Ironwood keys"
        );
    }

    #[test]
    fn upgrades_testnet_keys_in_the_original_mnemonic_language() {
        let db = test_db();
        let repo = Repository::new(&db);
        let mnemonic =
            pirate_core::mnemonic::mnemonic_from_entropy(&[0; 16], MnemonicLanguage::Spanish)
                .unwrap();
        let secret = legacy_seed(&repo, &mnemonic, NetworkType::Testnet);
        repo.reconcile_primary_seed_account_key(&secret, 20)
            .unwrap();
        assert_eq!(
            repo.get_wallet_secret(&secret.wallet_id)
                .unwrap()
                .unwrap()
                .orchard_extsk,
            Some(ironwood(&mnemonic, NetworkType::Testnet, 0).to_bytes())
        );
    }

    #[test]
    fn secondary_only_upgrade_still_requires_replay() {
        let db = test_db();
        let repo = Repository::new(&db);
        let mut secret = legacy_seed(&repo, MNEMONIC, NetworkType::Mainnet);
        let primary = ironwood(MNEMONIC, NetworkType::Mainnet, 0);
        secret.orchard_extsk = Some(primary.to_bytes());
        repo.upsert_wallet_secret(&repo.encrypt_wallet_secret_fields(&secret).unwrap())
            .unwrap();
        let mut key = repo.get_account_keys(secret.account_id).unwrap()[0].clone();
        key.orchard_extsk = secret.orchard_extsk.clone();
        key.orchard_fvk = Some(primary.to_extended_fvk().to_bytes());
        repo.upsert_account_key(&repo.encrypt_account_key_fields(&key).unwrap())
            .unwrap();
        assert_eq!(
            repo.reconcile_primary_seed_account_key(&secret, 20)
                .unwrap(),
            (key.id.unwrap(), false)
        );

        let secondary = seed_key(&secret, 1, MNEMONIC, NetworkType::Mainnet);
        let id = repo
            .upsert_account_key(&repo.encrypt_account_key_fields(&secondary).unwrap())
            .unwrap();
        repo.upsert_seed_derived_account_key(id, secret.account_id, 1, false)
            .unwrap();
        assert_eq!(
            repo.reconcile_primary_seed_account_key(&secret, 20)
                .unwrap(),
            (key.id.unwrap(), true)
        );
        assert!(repo.seed_key_scan_replay_required().unwrap());
        assert_eq!(
            repo.get_account_key_by_id(id)
                .unwrap()
                .unwrap()
                .orchard_extsk,
            Some(ironwood(MNEMONIC, NetworkType::Mainnet, 1).to_bytes())
        );
    }

    #[test]
    fn failed_replay_marker_rolls_back_the_entire_upgrade() {
        let db = test_db();
        let repo = Repository::new(&db);
        let secret = legacy_seed(&repo, MNEMONIC, NetworkType::Mainnet);
        let id = repo.get_account_keys(secret.account_id).unwrap()[0]
            .id
            .unwrap();
        db.conn().execute_batch(
            "CREATE TEMP TRIGGER reject_upgrade_marker BEFORE INSERT ON migration_state WHEN NEW.key = 'seed_key_scan_replay_required' BEGIN SELECT RAISE(ABORT, 'test rollback'); END;"
        ).unwrap();
        assert!(repo
            .reconcile_primary_seed_account_key(&secret, 20)
            .is_err());
        assert_eq!(
            repo.get_wallet_secret(&secret.wallet_id)
                .unwrap()
                .unwrap()
                .orchard_extsk,
            None
        );
        let key = repo.get_account_key_by_id(id).unwrap().unwrap();
        assert_eq!(key.orchard_extsk, None);
        assert_eq!(key.orchard_fvk, None);
        assert!(!repo.seed_key_scan_replay_required().unwrap());
    }
}
