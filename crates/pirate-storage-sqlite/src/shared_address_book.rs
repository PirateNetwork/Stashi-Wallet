//! App-wide contacts kept in the encrypted wallet registry.
//!
//! Stored wallet namespaces identify imported records, not visibility or wallet ownership.
//! Exact duplicates are combined; different saved details for an address remain separate.

use crate::address_book::{
    compare_contacts, AddressBookEntry, AddressBookStorage, ColorTag, DONATION_CONTACTS,
};
use crate::{Error, Result};
use rusqlite::{params, Connection, OptionalExtension, Transaction, TransactionBehavior};
use std::cmp::Ordering;

const SHARED_NAMESPACE: &str = "shared";

/// One registered wallet's local contacts, read before sharing the address book.
pub struct ContactSource {
    /// Registered wallet database from which these rows were read.
    pub wallet_id: String,
    /// All local namespaces, including historical `legacy` contacts.
    pub entries: Vec<AddressBookEntry>,
    /// Whether defaults were previously initialized, even if later deleted.
    pub defaults_initialized: bool,
}

/// Storage operations over the registry's complete address book.
pub struct SharedAddressBookStorage;

fn compare_timestamp(a: &str, b: &str) -> Ordering {
    match (
        time::OffsetDateTime::parse(a, &time::format_description::well_known::Rfc3339),
        time::OffsetDateTime::parse(b, &time::format_description::well_known::Rfc3339),
    ) {
        (Ok(a), Ok(b)) => a.cmp(&b),
        // Preserve historical malformed metadata deterministically. The FFI layer
        // still validates timestamps before showing an entry.
        _ => a.cmp(b),
    }
}

impl SharedAddressBookStorage {
    /// Whether this source's rows have already been imported successfully.
    pub fn source_imported(conn: &Connection, wallet_id: &str) -> Result<bool> {
        let table_exists: bool = conn.query_row(
            "SELECT EXISTS(SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'address_book_imports')",
            [],
            |row| row.get(0),
        )?;
        if !table_exists {
            return Ok(false);
        }
        Ok(conn.query_row(
            "SELECT EXISTS(SELECT 1 FROM address_book_imports WHERE source_wallet_id = ?1)",
            [wallet_id],
            |row| row.get(0),
        )?)
    }

    /// Import sources and initialize defaults atomically, without changing source databases.
    ///
    /// A source marker is committed with its contacts so retries never revive a
    /// contact removed from the shared book. Callers must read every pending
    /// source before allowing shared edits or deletions.
    pub fn initialize(conn: &Connection, sources: &[ContactSource]) -> Result<()> {
        Self::prepare(conn, sources, true)
    }

    /// Preserve source contacts before deleting their wallet, without initializing
    /// shared defaults until all remaining wallet books have been read.
    pub fn import_sources(conn: &Connection, sources: &[ContactSource]) -> Result<()> {
        Self::prepare(conn, sources, false)
    }

    fn prepare(
        conn: &Connection,
        sources: &[ContactSource],
        initialize_defaults: bool,
    ) -> Result<()> {
        let tx = Transaction::new_unchecked(conn, TransactionBehavior::Immediate)?;
        AddressBookStorage::create_table(&tx)?;
        tx.execute_batch(
            "CREATE TABLE IF NOT EXISTS address_book_imports (
                source_wallet_id TEXT PRIMARY KEY NOT NULL,
                defaults_initialized INTEGER NOT NULL DEFAULT 0
             );
             CREATE TABLE IF NOT EXISTS address_book_defaults (
                wallet_id TEXT PRIMARY KEY NOT NULL
             );",
        )?;

        for source in sources {
            if Self::source_imported(&tx, &source.wallet_id)? {
                continue;
            }
            for entry in &source.entries {
                Self::import_entry(&tx, &source.wallet_id, entry)?;
            }
            tx.execute(
                "INSERT INTO address_book_imports (source_wallet_id, defaults_initialized) VALUES (?1, ?2)",
                params![source.wallet_id, source.defaults_initialized],
            )?;
        }

        let first_initialization = initialize_defaults
            && tx.execute(
                "INSERT OR IGNORE INTO address_book_defaults (wallet_id) VALUES (?1)",
                [SHARED_NAMESPACE],
            )? != 0;
        let old_defaults_initialized: bool = tx.query_row(
            "SELECT EXISTS(SELECT 1 FROM address_book_imports WHERE defaults_initialized != 0)",
            [],
            |row| row.get(0),
        )?;
        if first_initialization && !old_defaults_initialized {
            for (address, label, notes) in DONATION_CONTACTS {
                if !Self::exists(&tx, address)? {
                    let entry = AddressBookEntry::new(
                        SHARED_NAMESPACE.into(),
                        address.into(),
                        label.into(),
                    )
                    .with_notes(notes.into())
                    .with_color_tag(ColorTag::Yellow)
                    .with_favorite(true);
                    AddressBookStorage::insert(&tx, &entry)?;
                }
            }
        }
        tx.commit()?;
        Ok(())
    }

    fn import_entry(conn: &Connection, source: &str, entry: &AddressBookEntry) -> Result<()> {
        let identical = conn
            .query_row(
                "SELECT id, wallet_id, address, label, notes, color_tag, is_favorite,
                    created_at, updated_at, last_used_at, use_count
             FROM address_book
             WHERE address = ?1 AND label = ?2 AND notes IS ?3
               AND color_tag = ?4 AND is_favorite = ?5
             ORDER BY id LIMIT 1",
                params![
                    entry.address,
                    entry.label,
                    entry.notes,
                    entry.color_tag.as_u8(),
                    entry.is_favorite
                ],
                AddressBookStorage::row_to_entry,
            )
            .optional()?;
        if let Some(mut stored) = identical {
            if compare_timestamp(&entry.created_at, &stored.created_at).is_lt() {
                stored.created_at.clone_from(&entry.created_at);
            }
            if compare_timestamp(&entry.updated_at, &stored.updated_at).is_gt() {
                stored.updated_at.clone_from(&entry.updated_at);
            }
            if let Some(incoming) = &entry.last_used_at {
                if stored
                    .last_used_at
                    .as_ref()
                    .is_none_or(|current| compare_timestamp(incoming, current).is_gt())
                {
                    stored.last_used_at = Some(incoming.clone());
                }
            }
            stored.use_count = stored.use_count.saturating_add(entry.use_count);
            conn.execute(
                "UPDATE address_book SET created_at = ?1, updated_at = ?2,
                        last_used_at = ?3, use_count = ?4 WHERE id = ?5",
                params![
                    stored.created_at,
                    stored.updated_at,
                    stored.last_used_at,
                    stored.use_count,
                    stored.id
                ],
            )?;
        } else {
            let mut imported = entry.clone();
            imported.wallet_id = format!("imported:{}:{}", source, entry.id);
            AddressBookStorage::insert(conn, &imported)?;
        }
        Ok(())
    }

    /// All contacts, independent of their original wallet.
    pub fn list(conn: &Connection) -> Result<Vec<AddressBookEntry>> {
        let mut entries = AddressBookStorage::list_all(conn)?;
        entries.sort_by(compare_contacts);
        Ok(entries)
    }

    /// Look up a registry-global contact ID.
    pub fn get_by_id(conn: &Connection, id: i64) -> Result<Option<AddressBookEntry>> {
        Ok(conn
            .query_row(
                "SELECT id, wallet_id, address, label, notes, color_tag, is_favorite,
                    created_at, updated_at, last_used_at, use_count
             FROM address_book WHERE id = ?1",
                [id],
                AddressBookStorage::row_to_entry,
            )
            .optional()?)
    }

    /// For conflicting historical details, the latest edited contact is canonical.
    /// Equal edit times use the lowest global ID for stable label and usage lookup.
    pub fn get_by_address(conn: &Connection, address: &str) -> Result<Option<AddressBookEntry>> {
        let mut stmt = conn.prepare(
            "SELECT id, wallet_id, address, label, notes, color_tag, is_favorite,
                    created_at, updated_at, last_used_at, use_count
             FROM address_book WHERE address = ?1",
        )?;
        let entries = stmt
            .query_map([address], AddressBookStorage::row_to_entry)?
            .collect::<std::result::Result<Vec<_>, _>>()?;
        Ok(entries.into_iter().max_by(|a, b| {
            compare_timestamp(&a.updated_at, &b.updated_at).then_with(|| b.id.cmp(&a.id))
        }))
    }

    /// Label used in transaction history and send confirmation.
    pub fn get_label_for_address(conn: &Connection, address: &str) -> Result<Option<String>> {
        Ok(Self::get_by_address(conn, address)?.map(|entry| entry.label))
    }

    /// Check the complete shared book for an address.
    pub fn exists(conn: &Connection, address: &str) -> Result<bool> {
        Ok(conn.query_row(
            "SELECT EXISTS(SELECT 1 FROM address_book WHERE address = ?1)",
            [address],
            |row| row.get(0),
        )?)
    }

    /// Number of shared contacts, including retained historical detail conflicts.
    pub fn count(conn: &Connection) -> Result<u32> {
        Ok(conn.query_row("SELECT COUNT(*) FROM address_book", [], |row| row.get(0))?)
    }

    /// Search saved labels, addresses, and notes across every source.
    pub fn search(conn: &Connection, query: &str) -> Result<Vec<AddressBookEntry>> {
        let query = query.to_lowercase();
        Ok(Self::list(conn)?
            .into_iter()
            .filter(|entry| {
                entry.label.to_lowercase().contains(&query)
                    || entry.address.to_lowercase().contains(&query)
                    || entry
                        .notes
                        .as_ref()
                        .is_some_and(|notes| notes.to_lowercase().contains(&query))
            })
            .collect())
    }

    /// Pinned contacts in the shared display order.
    pub fn list_favorites(conn: &Connection) -> Result<Vec<AddressBookEntry>> {
        Ok(Self::list(conn)?
            .into_iter()
            .filter(|entry| entry.is_favorite)
            .collect())
    }

    /// Most recently used contacts, comparing RFC3339 timestamps chronologically.
    pub fn recently_used(conn: &Connection, limit: u32) -> Result<Vec<AddressBookEntry>> {
        let mut entries: Vec<_> = Self::list(conn)?
            .into_iter()
            .filter(|entry| entry.last_used_at.is_some())
            .collect();
        entries.sort_by(|a, b| {
            compare_timestamp(
                b.last_used_at.as_deref().unwrap_or_default(),
                a.last_used_at.as_deref().unwrap_or_default(),
            )
            .then_with(|| a.id.cmp(&b.id))
        });
        entries.truncate(limit as usize);
        Ok(entries)
    }

    /// Add a globally unique address, validating it under the same write transaction.
    pub fn insert(conn: &Connection, entry: &AddressBookEntry) -> Result<i64> {
        let tx = Transaction::new_unchecked(conn, TransactionBehavior::Immediate)?;
        if Self::exists(&tx, &entry.address)? {
            return Err(Error::Validation(
                "Address already exists in address book".into(),
            ));
        }
        let mut entry = entry.clone();
        entry.wallet_id = SHARED_NAMESPACE.into();
        let id = AddressBookStorage::insert(&tx, &entry)?;
        tx.commit()?;
        Ok(id)
    }

    /// Update metadata without changing the stored address or import identity.
    pub fn update(conn: &Connection, entry: &AddressBookEntry) -> Result<()> {
        let stored = Self::get_by_id(conn, entry.id)?
            .ok_or_else(|| Error::NotFound("Address book entry not found".into()))?;
        let mut entry = entry.clone();
        entry.wallet_id = stored.wallet_id;
        AddressBookStorage::update(conn, &entry)
    }

    /// Remove a contact from every wallet's shared view.
    pub fn delete(conn: &Connection, id: i64) -> Result<()> {
        let entry = Self::get_by_id(conn, id)?
            .ok_or_else(|| Error::NotFound("Address book entry not found".into()))?;
        AddressBookStorage::delete(conn, &entry.wallet_id, id)
    }

    /// Change the shared pin state atomically.
    pub fn toggle_favorite(conn: &Connection, id: i64) -> Result<bool> {
        let tx = Transaction::new_unchecked(conn, TransactionBehavior::Immediate)?;
        let entry = Self::get_by_id(&tx, id)?
            .ok_or_else(|| Error::NotFound("Address book entry not found".into()))?;
        let favorite = AddressBookStorage::toggle_favorite(&tx, &entry.wallet_id, id)?;
        tx.commit()?;
        Ok(favorite)
    }

    /// Attribute a send once to the canonical contact rather than every retained duplicate.
    pub fn mark_used(conn: &Connection, address: &str) -> Result<()> {
        let tx = Transaction::new_unchecked(conn, TransactionBehavior::Immediate)?;
        if let Some(entry) = Self::get_by_address(&tx, address)? {
            let now = crate::now_rfc3339();
            tx.execute(
                "UPDATE address_book SET last_used_at = ?1, updated_at = ?1, use_count = ?2 WHERE id = ?3",
                params![now, entry.use_count.saturating_add(1), entry.id],
            )?;
        }
        tx.commit()?;
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn db() -> Connection {
        let conn = Connection::open_in_memory().unwrap();
        AddressBookStorage::create_table(&conn).unwrap();
        conn
    }

    fn contact(id: i64, address: &str, label: &str) -> AddressBookEntry {
        let mut entry = AddressBookEntry::new("legacy".into(), address.into(), label.into());
        entry.id = id;
        entry.created_at = "2025-01-01T00:00:00Z".into();
        entry.updated_at = "2025-01-01T00:00:00Z".into();
        entry
    }

    fn source(wallet_id: &str, entries: Vec<AddressBookEntry>) -> ContactSource {
        ContactSource {
            wallet_id: wallet_id.into(),
            entries,
            defaults_initialized: true,
        }
    }

    #[test]
    fn imports_every_source_and_legacy_rows_with_global_ids() {
        let conn = db();
        let mut first = contact(1, DONATION_CONTACTS[0].0, "Alice");
        first.notes = Some("Do not discard this note".into());
        first.color_tag = ColorTag::Pink;
        first.is_favorite = true;
        first.last_used_at = Some("2025-02-01T00:00:00Z".into());
        first.use_count = 9;
        let mut second = contact(1, DONATION_CONTACTS[1].0, "Bob");
        second.wallet_id = "wallet-b".into();
        SharedAddressBookStorage::initialize(
            &conn,
            &[
                source("wallet-a", vec![first.clone()]),
                source("wallet-b", vec![second]),
            ],
        )
        .unwrap();

        let entries = SharedAddressBookStorage::list(&conn).unwrap();
        assert_eq!(entries.len(), 2);
        assert_ne!(entries[0].id, entries[1].id);
        let alice = SharedAddressBookStorage::get_by_address(&conn, &first.address)
            .unwrap()
            .unwrap();
        assert_eq!(alice.label, first.label);
        assert_eq!(alice.notes, first.notes);
        assert_eq!(alice.color_tag, first.color_tag);
        assert_eq!(alice.is_favorite, first.is_favorite);
        assert_eq!(alice.created_at, first.created_at);
        assert_eq!(alice.updated_at, first.updated_at);
        assert_eq!(alice.last_used_at, first.last_used_at);
        assert_eq!(alice.use_count, first.use_count);
        assert!(SharedAddressBookStorage::source_imported(&conn, "wallet-a").unwrap());
        assert!(SharedAddressBookStorage::source_imported(&conn, "wallet-b").unwrap());
    }

    #[test]
    fn identical_contacts_merge_usage_and_compare_timestamps_chronologically() {
        let conn = db();
        let mut first = contact(1, DONATION_CONTACTS[0].0, "Alice");
        first.created_at = "2025-01-01T10:00:00+02:00".into();
        first.updated_at = "2025-01-01T10:00:00+02:00".into();
        first.last_used_at = Some("2025-01-01T10:00:00+02:00".into());
        first.use_count = u32::MAX;
        let mut second = first.clone();
        second.created_at = "2025-01-01T09:00:00Z".into();
        second.updated_at = "2025-01-01T09:00:00Z".into();
        second.last_used_at = Some("2025-01-01T09:00:00Z".into());
        second.use_count = 8;
        SharedAddressBookStorage::initialize(
            &conn,
            &[source("a", vec![first]), source("b", vec![second])],
        )
        .unwrap();
        let contacts = SharedAddressBookStorage::list(&conn).unwrap();
        assert_eq!(contacts.len(), 1);
        assert_eq!(contacts[0].created_at, "2025-01-01T10:00:00+02:00");
        assert_eq!(contacts[0].updated_at, "2025-01-01T09:00:00Z");
        assert_eq!(
            contacts[0].last_used_at.as_deref(),
            Some("2025-01-01T09:00:00Z")
        );
        assert_eq!(contacts[0].use_count, u32::MAX);
        SharedAddressBookStorage::mark_used(&conn, DONATION_CONTACTS[0].0).unwrap();
        assert_eq!(
            SharedAddressBookStorage::get_by_id(&conn, contacts[0].id)
                .unwrap()
                .unwrap()
                .use_count,
            u32::MAX
        );
    }

    #[test]
    fn conflicting_details_survive_and_address_lookup_uses_latest_edit() {
        let conn = db();
        let mut first = contact(1, DONATION_CONTACTS[0].0, "First label");
        first.updated_at = "2025-01-01T10:00:00+02:00".into();
        first.notes = Some("First private note".into());
        let mut second = first.clone();
        second.updated_at = "2025-01-01T09:00:00Z".into();
        second.label = "Second label".into();
        second.notes = Some("Second private note".into());
        SharedAddressBookStorage::initialize(
            &conn,
            &[source("a", vec![first]), source("b", vec![second])],
        )
        .unwrap();
        assert_eq!(SharedAddressBookStorage::count(&conn).unwrap(), 2);
        assert_eq!(
            SharedAddressBookStorage::get_label_for_address(&conn, DONATION_CONTACTS[0].0)
                .unwrap()
                .as_deref(),
            Some("Second label")
        );
        SharedAddressBookStorage::mark_used(&conn, DONATION_CONTACTS[0].0).unwrap();
        let entries = SharedAddressBookStorage::list(&conn).unwrap();
        assert_eq!(entries.iter().map(|entry| entry.use_count).sum::<u32>(), 1);
        assert_eq!(
            entries
                .iter()
                .find(|entry| entry.label == "Second label")
                .unwrap()
                .use_count,
            1
        );
        assert!(entries
            .iter()
            .any(|entry| entry.notes.as_deref() == Some("First private note")));
        assert!(entries
            .iter()
            .any(|entry| entry.notes.as_deref() == Some("Second private note")));
    }

    #[test]
    fn equal_edit_times_choose_the_lowest_global_id() {
        let conn = db();
        SharedAddressBookStorage::initialize(
            &conn,
            &[
                source("a", vec![contact(1, DONATION_CONTACTS[0].0, "First")]),
                source("b", vec![contact(1, DONATION_CONTACTS[0].0, "Second")]),
            ],
        )
        .unwrap();
        assert_eq!(
            SharedAddressBookStorage::get_label_for_address(&conn, DONATION_CONTACTS[0].0)
                .unwrap()
                .as_deref(),
            Some("First")
        );
    }

    #[test]
    fn deleted_defaults_and_contacts_do_not_return_on_retry_or_new_wallet() {
        let conn = db();
        let sources = [source(
            "a",
            vec![contact(1, DONATION_CONTACTS[0].0, "Saved")],
        )];
        SharedAddressBookStorage::initialize(&conn, &sources).unwrap();
        assert_eq!(SharedAddressBookStorage::count(&conn).unwrap(), 1);
        let entry = SharedAddressBookStorage::list(&conn).unwrap().remove(0);
        SharedAddressBookStorage::delete(&conn, entry.id).unwrap();
        SharedAddressBookStorage::initialize(&conn, &sources).unwrap();
        SharedAddressBookStorage::initialize(
            &conn,
            &[ContactSource {
                wallet_id: "new-wallet".into(),
                entries: vec![],
                defaults_initialized: false,
            }],
        )
        .unwrap();
        assert_eq!(SharedAddressBookStorage::count(&conn).unwrap(), 0);
    }

    #[test]
    fn fresh_install_seeds_defaults_only_once() {
        let conn = db();
        SharedAddressBookStorage::initialize(&conn, &[]).unwrap();
        let entries = SharedAddressBookStorage::list(&conn).unwrap();
        assert_eq!(entries.len(), 2);
        assert_eq!(entries[0].address, DONATION_CONTACTS[0].0);
        assert_eq!(entries[1].address, DONATION_CONTACTS[1].0);
        assert!(entries
            .iter()
            .all(|entry| entry.is_favorite && entry.color_tag == ColorTag::Yellow));
        for entry in entries {
            SharedAddressBookStorage::delete(&conn, entry.id).unwrap();
        }
        SharedAddressBookStorage::initialize(&conn, &[]).unwrap();
        assert_eq!(SharedAddressBookStorage::count(&conn).unwrap(), 0);
    }

    #[test]
    fn partial_import_preserves_default_deletions_after_source_wallet_removal() {
        let conn = db();
        let mut saved = contact(1, DONATION_CONTACTS[0].0, "Saved contact");
        saved.use_count = 3;
        let removed_wallet = [source("removed-wallet", vec![saved])];
        SharedAddressBookStorage::import_sources(&conn, &removed_wallet).unwrap();
        SharedAddressBookStorage::import_sources(&conn, &removed_wallet).unwrap();
        let imported = SharedAddressBookStorage::list(&conn).unwrap();
        assert_eq!(imported.len(), 1);
        assert_eq!(imported[0].use_count, 3, "retry must not count usage twice");
        let initialized: bool = conn
            .query_row(
                "SELECT EXISTS(SELECT 1 FROM address_book_defaults WHERE wallet_id = 'shared')",
                [],
                |row| row.get(0),
            )
            .unwrap();
        assert!(!initialized);

        // The removed source is no longer in the registry. Its persisted default
        // history must still suppress seeding the deleted development contact.
        SharedAddressBookStorage::initialize(
            &conn,
            &[ContactSource {
                wallet_id: "remaining-wallet".into(),
                entries: vec![],
                defaults_initialized: false,
            }],
        )
        .unwrap();
        assert_eq!(SharedAddressBookStorage::count(&conn).unwrap(), 1);
        assert!(!SharedAddressBookStorage::exists(&conn, DONATION_CONTACTS[1].0).unwrap());
        SharedAddressBookStorage::delete(&conn, imported[0].id).unwrap();
        SharedAddressBookStorage::initialize(&conn, &removed_wallet).unwrap();
        assert_eq!(SharedAddressBookStorage::count(&conn).unwrap(), 0);
    }

    #[test]
    fn partial_import_defers_defaults_until_all_remaining_sources_are_read() {
        for remaining_defaults_initialized in [false, true] {
            let conn = db();
            SharedAddressBookStorage::import_sources(
                &conn,
                &[ContactSource {
                    wallet_id: "removed-wallet".into(),
                    entries: vec![],
                    defaults_initialized: false,
                }],
            )
            .unwrap();
            assert_eq!(SharedAddressBookStorage::count(&conn).unwrap(), 0);
            SharedAddressBookStorage::initialize(
                &conn,
                &[ContactSource {
                    wallet_id: "remaining-wallet".into(),
                    entries: vec![],
                    defaults_initialized: remaining_defaults_initialized,
                }],
            )
            .unwrap();
            assert_eq!(
                SharedAddressBookStorage::count(&conn).unwrap(),
                if remaining_defaults_initialized { 0 } else { 2 },
            );
        }
    }

    #[test]
    fn failed_import_rolls_back_all_sources_and_markers() {
        let conn = db();
        let good = source("a", vec![contact(1, DONATION_CONTACTS[0].0, "Alice")]);
        let bad = source("b", vec![contact(1, "not-an-address", "Bob")]);
        assert!(SharedAddressBookStorage::initialize(&conn, &[good, bad]).is_err());
        assert_eq!(SharedAddressBookStorage::count(&conn).unwrap(), 0);
        assert!(!SharedAddressBookStorage::source_imported(&conn, "a").unwrap());
        assert!(!SharedAddressBookStorage::source_imported(&conn, "b").unwrap());
        // A retry still sees a fresh book rather than a committed defaults marker.
        SharedAddressBookStorage::initialize(&conn, &[]).unwrap();
        assert_eq!(SharedAddressBookStorage::count(&conn).unwrap(), 2);
    }

    #[test]
    fn every_read_and_mutation_uses_the_same_shared_records() {
        let conn = db();
        SharedAddressBookStorage::initialize(&conn, &[source("a", vec![])]).unwrap();
        let mut alice = contact(0, DONATION_CONTACTS[0].0, "Alice");
        alice.notes = Some("Lunch friend".into());
        let id = SharedAddressBookStorage::insert(&conn, &alice).unwrap();
        assert!(SharedAddressBookStorage::insert(&conn, &alice).is_err());
        assert!(SharedAddressBookStorage::exists(&conn, &alice.address).unwrap());
        assert_eq!(
            SharedAddressBookStorage::search(&conn, "LUNCH")
                .unwrap()
                .len(),
            1
        );
        assert!(SharedAddressBookStorage::list_favorites(&conn)
            .unwrap()
            .is_empty());
        assert!(SharedAddressBookStorage::toggle_favorite(&conn, id).unwrap());
        assert_eq!(
            SharedAddressBookStorage::list_favorites(&conn)
                .unwrap()
                .len(),
            1
        );
        assert!(SharedAddressBookStorage::recently_used(&conn, 1)
            .unwrap()
            .is_empty());
        SharedAddressBookStorage::mark_used(&conn, &alice.address).unwrap();
        assert_eq!(
            SharedAddressBookStorage::recently_used(&conn, 1).unwrap()[0].id,
            id
        );
        let mut entry = SharedAddressBookStorage::get_by_id(&conn, id)
            .unwrap()
            .unwrap();
        entry.wallet_id = "different caller context".into();
        entry.address = DONATION_CONTACTS[1].0.into();
        entry.label = "Renamed".into();
        SharedAddressBookStorage::update(&conn, &entry).unwrap();
        assert_eq!(
            SharedAddressBookStorage::get_label_for_address(&conn, &alice.address)
                .unwrap()
                .as_deref(),
            Some("Renamed")
        );
        assert!(!SharedAddressBookStorage::exists(&conn, &entry.address).unwrap());
        SharedAddressBookStorage::delete(&conn, id).unwrap();
        assert_eq!(SharedAddressBookStorage::count(&conn).unwrap(), 0);
        assert!(SharedAddressBookStorage::delete(&conn, id).is_err());
    }
}
