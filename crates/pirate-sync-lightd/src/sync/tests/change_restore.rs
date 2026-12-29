use super::*;
use crate::client::{CompactIronwoodAction, CompactSaplingOutput, CompactSaplingSpend, CompactTx};
use pirate_core::{BuildAndSignMultiInputs, ShieldedBuilder};

const HEIGHT: u64 = 4_200_000;
const SEED: &str =
    "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about";

fn deposit(address: sapling::PaymentAddress) -> CompactTx {
    let note = address.create_note(
        sapling::value::NoteValue::from_raw(300_000),
        Rseed::AfterZip212([31; 32]),
    );
    let cmu = note.cmu().to_bytes().to_vec();
    let encryption = sapling::note_encryption::sapling_note_encryption(
        None,
        note,
        [0; 512],
        &mut StdRng::seed_from_u64(42),
    );
    CompactTx {
        hash: vec![1; 32],
        outputs: vec![CompactSaplingOutput {
            cmu,
            ephemeral_key: <SaplingDomain as zcash_note_encryption::Domain>::epk_bytes(
                encryption.epk(),
            )
            .0
            .to_vec(),
            ciphertext: encryption.encrypt_note_plaintext()[..COMPACT_NOTE_SIZE].to_vec(),
        }],
        ..Default::default()
    }
}

fn compact(raw: &[u8]) -> CompactTx {
    let tx = read_pirate_transaction(raw).unwrap();
    let mut compact = CompactTx {
        hash: tx.txid().as_ref().to_vec(),
        fee: Some(10_000),
        ..Default::default()
    };
    if let Some(bundle) = tx.sapling_bundle() {
        for spend in bundle.shielded_spends() {
            compact.spends.push(CompactSaplingSpend {
                nf: spend.nullifier().0.to_vec(),
            });
        }
        for output in bundle.shielded_outputs() {
            compact.outputs.push(CompactSaplingOutput {
                cmu: output.cmu().to_bytes().to_vec(),
                ephemeral_key: output.ephemeral_key().0.to_vec(),
                ciphertext: output.enc_ciphertext()[..COMPACT_NOTE_SIZE].to_vec(),
            });
        }
    }
    if let Some(bundle) = tx.ironwood_bundle() {
        for action in bundle.actions() {
            let note = action.encrypted_note();
            compact.actions.push(CompactIronwoodAction {
                nullifier: action.nullifier().to_bytes().to_vec(),
                cmx: action.cmx().to_bytes().to_vec(),
                ephemeral_key: note.epk_bytes.to_vec(),
                enc_ciphertext: note.enc_ciphertext[..COMPACT_NOTE_SIZE].to_vec(),
                out_ciphertext: vec![],
            });
        }
    }
    compact
}

async fn replay(sink: &StorageSink, db: &Database, blocks: &[CompactBlockData]) {
    let repo = Repository::new(db);
    let mut engine = engine_with_storage(sink.clone());
    for key in repo.get_account_keys(sink.account_id).unwrap() {
        engine.keys.push(
            build_key_group_from_account_key(&key, None)
                .unwrap()
                .unwrap(),
        );
    }
    engine.trial_decrypt_keys = TrialDecryptKeys::from_key_groups(&engine.keys);
    let (mut notes, _) = engine.trial_decrypt_batch(blocks).await.unwrap();
    let (_, positions, _, _) = engine
        .update_commitment_trees(
            blocks,
            prepare_commitment_batch(blocks),
            &notes,
            FrontierCheckpointMode::PerBlock,
            None,
            None,
            Some(db),
            None,
        )
        .await
        .unwrap();
    engine.apply_positions(&mut notes, &positions).await;
    engine
        .apply_sapling_nullifiers(&mut notes, &positions)
        .await
        .unwrap();
    sink.persist_notes_with_db(db, &notes, &HashMap::new(), &HashMap::new(), &positions)
        .unwrap();
    engine.ensure_nullifier_cache().unwrap();
    engine.apply_spends(blocks, Some(db), None).await.unwrap();
}

// Every iteration starts with the recovery material and compact history only.
// The second payment needs both the imported key's Sapling change and the
// seed's Ironwood receipt. The last payment spends the resulting Ironwood change.
#[tokio::test]
async fn restore_and_spend_internal_change_in_both_pools() {
    let imported = test_spending_keys(
        "legal winner thank year wave sausage worth useful legal winner thank yellow",
    )
    .0;
    let mut blocks = linked_compact_blocks(HEIGHT, HEIGHT + 3);
    blocks[0].transactions = vec![deposit(imported.to_extended_fvk().derive_address(0).inner)];
    let recipient = IronwoodExtendedSpendingKey::master(&[9; 32])
        .unwrap()
        .to_extended_fvk()
        .address_at(0);
    for (step, expected) in [300_000, 290_000, 70_000, 0].into_iter().enumerate() {
        let height = HEIGHT + step as u64;
        let (_file, db, mut sink) = shardtree_test_database("restore", 88 + step as u8);
        let repo = Repository::new(&db);
        let account_id = repo
            .insert_account(&pirate_storage_sqlite::Account {
                id: None,
                name: "Restored".into(),
                created_at: 1,
            })
            .unwrap();
        sink.account_id = account_id;
        let (seed_sk, ironwood) = test_spending_keys(SEED);
        let add = |key_type,
                   sapling: &ExtendedSpendingKey,
                   orchard: Option<&IronwoodExtendedSpendingKey>| {
            let key = AccountKey {
                id: None,
                account_id,
                key_type,
                key_scope: KeyScope::Account,
                label: None,
                birthday_height: HEIGHT as i64,
                created_at: 1,
                spendable: true,
                sapling_extsk: Some(sapling.to_bytes()),
                sapling_dfvk: None,
                orchard_extsk: orchard.map(|sk| sk.to_bytes()),
                orchard_fvk: None,
                encrypted_mnemonic: None,
            };
            repo.upsert_account_key(&repo.encrypt_account_key_fields(&key).unwrap())
                .unwrap()
        };
        let seed_id = add(KeyType::Seed, &seed_sk, Some(&ironwood));
        // Also restore with just the seed after the mixed payment. The
        // imported key is no longer needed to spend the Ironwood change.
        let imported_id = (step != 2).then(|| add(KeyType::ImportSpend, &imported, None));
        replay(&sink, &db, &blocks[..=step]).await;
        drop(db);
        let db =
            Database::open_existing(&sink.db_path, &sink.key, sink.master_key.clone()).unwrap();
        let repo = Repository::new(&db);
        assert_eq!(
            repo.calculate_balance(account_id, height, 1).unwrap(),
            (expected, 0, expected)
        );
        let history = repo
            .get_transactions_with_options(account_id, None, height, 1, false)
            .unwrap();
        let mut movements: Vec<_> = history.iter().map(|tx| (tx.height, tx.amount)).collect();
        movements.sort_unstable();
        let h = HEIGHT as i64;
        let all = [
            (h, 300_000),
            (h + 1, -10_000),
            (h + 2, -220_000),
            (h + 3, -70_000),
        ];
        if imported_id.is_none() {
            // The seed sees only the Ironwood receipt and its net spend.
            assert_eq!(movements, [(h + 1, 100_000), (h + 2, -30_000)]);
        } else {
            assert_eq!(movements, all[..=step]);
        }
        if step == 3 {
            break;
        }
        let available_notes = repo
            .get_unspent_selectable_notes_at_anchor_filtered(account_id, height, 1, None, None)
            .unwrap();
        assert_eq!(available_notes.len(), if step == 1 { 2 } else { 1 });
        if step > 0 {
            let (owner, amount) = if step == 1 {
                (imported_id.unwrap(), 190_000)
            } else {
                (seed_id, 70_000)
            };
            let change = repo
                .get_unspent_notes(account_id)
                .unwrap()
                .into_iter()
                .find(|n| n.value == amount)
                .unwrap();
            let addresses = repo.get_all_addresses(account_id).unwrap();
            let address = addresses
                .iter()
                .find(|a| a.id == change.address_id)
                .unwrap();
            assert_eq!(address.address_scope, AddressScope::Internal);
            assert_eq!(address.key_id, Some(owner));
        }
        let mut builder = ShieldedBuilder::with_network_and_ironwood_activation_height(
            NetworkType::Mainnet,
            Some(HEIGHT as u32),
        );
        let dest = if step == 0 {
            ironwood.to_extended_fvk().address_at(0)
        } else {
            recipient.clone()
        };
        builder
            .add_ironwood_output(dest.inner, [100_000, 210_000, 60_000][step], None)
            .unwrap();
        builder.with_fee_per_action(10_000);
        let signed = builder
            .build_and_sign_multi(BuildAndSignMultiInputs {
                default_sapling_spending_key: (step == 0).then_some(&imported),
                default_ironwood_spending_key: (step > 0).then_some(&ironwood),
                sapling_spending_keys_by_id: imported_id
                    .into_iter()
                    .map(|id| (id, imported.clone()))
                    .collect(),
                ironwood_spending_keys_by_id: HashMap::from([(seed_id, ironwood.clone())]),
                available_notes,
                target_height: height as u32 + 1,
                ironwood_anchor: Some(
                    repo.resolve_orchard_anchor_from_db_state(height)
                        .unwrap()
                        .unwrap_or_else(orchard::tree::Anchor::empty_tree),
                ),
                change_diversifier_index: 0,
            })
            .await
            .unwrap();
        blocks[step + 1].transactions = vec![compact(&signed.raw_tx)];
    }
}
