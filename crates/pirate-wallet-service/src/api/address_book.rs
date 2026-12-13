use super::{address_book_color_from_ffi, address_book_color_to_ffi};
use crate::models::{AddressBookColorTag, AddressBookEntryFfi, WalletId};
use anyhow::{anyhow, Result};
use pirate_storage_sqlite::address_book::{
    AddressBookEntry as DbAddressBookEntry, AddressBookStorage,
};
use pirate_storage_sqlite::shared_address_book::{ContactSource, SharedAddressBookStorage};
use rusqlite::Connection;

// Serialize first-use imports with contact mutations. Contacts live in the encrypted
// app registry, not in the requesting wallet's database.
static SHARED_ADDRESS_BOOK_LOCK: parking_lot::Mutex<()> = parking_lot::Mutex::new(());

fn ensure_contact_session(epoch: u64) -> Result<()> {
    if epoch != super::WALLET_DB_CACHE_EPOCH.load(std::sync::atomic::Ordering::SeqCst) {
        return Err(anyhow!("Address book session changed. Please retry."));
    }
    Ok(())
}

fn with_shared_address_book<T>(
    wallet_id: &str,
    operation: impl FnOnce(&Connection) -> Result<T>,
) -> Result<T> {
    super::panic_duress::ensure_not_decoy("Address book")?;
    super::encrypted_db::app_passphrase()?;
    let _guard = SHARED_ADDRESS_BOOK_LOCK.lock();
    // Authentication may have changed while this call waited for an import.
    super::panic_duress::ensure_not_decoy("Address book")?;
    super::ensure_wallet_registry_loaded()?;
    let (epoch, source_ids) = super::encrypted_db::with_cached_wallet_registry(|registry| {
        let wallet_ids = {
            let mut statement = registry
                .conn()
                .prepare("SELECT id FROM wallet_registry ORDER BY created_at, id")?;
            let ids = statement
                .query_map([], |row| row.get::<_, String>(0))?
                .collect::<std::result::Result<Vec<_>, _>>()?;
            ids
        };
        if !wallet_ids.iter().any(|id| id == wallet_id) {
            return Err(anyhow!("Wallet not found: {}", wallet_id));
        }

        let mut source_ids = Vec::new();
        for source_id in wallet_ids {
            if !SharedAddressBookStorage::source_imported(registry.conn(), &source_id)? {
                source_ids.push(source_id);
            }
        }
        Ok((
            super::WALLET_DB_CACHE_EPOCH.load(std::sync::atomic::Ordering::SeqCst),
            source_ids,
        ))
    })?;
    // Read sources outside the registry-cache mutex: opening a source takes the
    // wallet registry's state lock, whose deletion path invalidates this cache.
    // The address-book lock still excludes contact writes throughout the import.
    let sources = source_ids
        .iter()
        .map(|id| read_contact_source(id))
        .collect::<Result<Vec<_>>>()?;
    super::encrypted_db::with_cached_wallet_registry(|registry| {
        // A lock, rekey or storage change while reading sources revokes the
        // snapshots; never publish an old session's contacts into a new one.
        ensure_contact_session(epoch)?;
        // Finish every source before allowing edits, so a delayed old copy cannot
        // resurrect a contact removed from the shared book.
        SharedAddressBookStorage::initialize(registry.conn(), &sources)?;
        super::panic_duress::ensure_not_decoy("Address book")?;
        super::encrypted_db::app_passphrase()?;
        operation(registry.conn())
    })
}

fn read_contact_source(source_id: &str) -> Result<ContactSource> {
    if !super::encrypted_db::wallet_db_path_for(source_id)?.is_file() {
        return Err(anyhow!(
            "Could not migrate contacts: a wallet database is unavailable"
        ));
    }
    let (db, _repo) = super::encrypted_db::open_wallet_db_for(source_id)?;
    let has_defaults_table: bool = db.conn().query_row(
        "SELECT EXISTS(SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'address_book_defaults')",
        [],
        |row| row.get(0),
    )?;
    let defaults_initialized = has_defaults_table
        && db.conn().query_row(
            "SELECT EXISTS(SELECT 1 FROM address_book_defaults)",
            [],
            |row| row.get::<_, bool>(0),
        )?;
    Ok(ContactSource {
        wallet_id: source_id.to_owned(),
        entries: AddressBookStorage::list_all(db.conn())?,
        defaults_initialized,
    })
}

/// Preserve the old local book before its wallet database can be removed.
pub(super) fn preserve_contacts_before_wallet_removal(wallet_id: &str) -> Result<()> {
    super::panic_duress::ensure_not_decoy("Address book")?;
    let _guard = SHARED_ADDRESS_BOOK_LOCK.lock();
    super::panic_duress::ensure_not_decoy("Address book")?;
    super::ensure_wallet_registry_loaded()?;
    let (epoch, imported) = super::encrypted_db::with_cached_wallet_registry(|registry| {
        let registered: bool = registry.conn().query_row(
            "SELECT EXISTS(SELECT 1 FROM wallet_registry WHERE id = ?1)",
            [wallet_id],
            |row| row.get(0),
        )?;
        if !registered {
            return Err(anyhow!("Wallet not found: {}", wallet_id));
        }
        let imported = SharedAddressBookStorage::source_imported(registry.conn(), wallet_id)?;
        Ok((
            super::WALLET_DB_CACHE_EPOCH.load(std::sync::atomic::Ordering::SeqCst),
            imported,
        ))
    })?;
    if !imported {
        // An unrelated unavailable source must not prevent wallet removal.
        // A missing target file has no contacts left to preserve; do not create it.
        if super::encrypted_db::wallet_db_path_for(wallet_id)?.try_exists()? {
            let source = read_contact_source(wallet_id)?;
            super::encrypted_db::with_cached_wallet_registry(|registry| {
                ensure_contact_session(epoch)?;
                super::panic_duress::ensure_not_decoy("Address book")?;
                SharedAddressBookStorage::import_sources(registry.conn(), &[source])?;
                Ok(())
            })?;
        }
    }
    Ok(())
}

fn parse_rfc3339_timestamp(value: &str) -> Result<i64> {
    let parsed = time::OffsetDateTime::parse(value, &time::format_description::well_known::Rfc3339)
        .map_err(|e| anyhow!("Invalid timestamp: {}", e))?;
    Ok(parsed.unix_timestamp())
}

fn address_book_entry_to_ffi(entry: DbAddressBookEntry) -> Result<AddressBookEntryFfi> {
    Ok(AddressBookEntryFfi {
        id: entry.id,
        wallet_id: entry.wallet_id,
        address: entry.address,
        label: entry.label,
        notes: entry.notes,
        color_tag: address_book_color_to_ffi(entry.color_tag),
        is_favorite: entry.is_favorite,
        created_at: parse_rfc3339_timestamp(&entry.created_at)?,
        updated_at: parse_rfc3339_timestamp(&entry.updated_at)?,
        last_used_at: match entry.last_used_at {
            Some(value) => Some(parse_rfc3339_timestamp(&value)?),
            None => None,
        },
        use_count: entry.use_count,
    })
}

pub(super) fn list_address_book(wallet_id: WalletId) -> Result<Vec<AddressBookEntryFfi>> {
    with_shared_address_book(&wallet_id, |conn| {
        entries_to_ffi(SharedAddressBookStorage::list(conn)?, &wallet_id)
    })
}

// wallet_id is retained as the caller's authorization/routing context for FFI
// compatibility. Storage namespaces are internal and never identify a contact owner.
fn entry_to_ffi(mut entry: DbAddressBookEntry, wallet_id: &str) -> Result<AddressBookEntryFfi> {
    entry.wallet_id = wallet_id.to_owned();
    address_book_entry_to_ffi(entry)
}

fn entries_to_ffi(
    entries: Vec<DbAddressBookEntry>,
    wallet_id: &str,
) -> Result<Vec<AddressBookEntryFfi>> {
    entries
        .into_iter()
        .map(|entry| entry_to_ffi(entry, wallet_id))
        .collect()
}

pub(super) fn add_address_book_entry(
    wallet_id: WalletId,
    address: String,
    label: String,
    notes: Option<String>,
    color_tag: AddressBookColorTag,
) -> Result<AddressBookEntryFfi> {
    with_shared_address_book(&wallet_id, |conn| {
        let mut entry = DbAddressBookEntry::new(String::new(), address, label);
        if let Some(notes_value) = notes {
            if !notes_value.is_empty() {
                entry = entry.with_notes(notes_value);
            }
        }
        entry = entry.with_color_tag(address_book_color_from_ffi(color_tag));
        let id = SharedAddressBookStorage::insert(conn, &entry)?;
        let stored = SharedAddressBookStorage::get_by_id(conn, id)?
            .ok_or_else(|| anyhow!("Address book entry not found after insert"))?;
        entry_to_ffi(stored, &wallet_id)
    })
}

pub(super) fn update_address_book_entry(
    wallet_id: WalletId,
    id: i64,
    label: Option<String>,
    notes: Option<String>,
    color_tag: Option<AddressBookColorTag>,
    is_favorite: Option<bool>,
) -> Result<AddressBookEntryFfi> {
    with_shared_address_book(&wallet_id, |conn| {
        let mut entry = SharedAddressBookStorage::get_by_id(conn, id)?
            .ok_or_else(|| anyhow!("Address book entry not found"))?;
        if let Some(label_value) = label {
            entry.label = label_value;
        }
        if let Some(notes_value) = notes {
            entry.notes = if notes_value.is_empty() {
                None
            } else {
                Some(notes_value)
            };
        }
        if let Some(tag) = color_tag {
            entry.color_tag = address_book_color_from_ffi(tag);
        }
        if let Some(favorite) = is_favorite {
            entry.is_favorite = favorite;
        }
        SharedAddressBookStorage::update(conn, &entry)?;
        let updated = SharedAddressBookStorage::get_by_id(conn, id)?
            .ok_or_else(|| anyhow!("Address book entry not found after update"))?;
        entry_to_ffi(updated, &wallet_id)
    })
}

pub(super) fn delete_address_book_entry(wallet_id: WalletId, id: i64) -> Result<()> {
    with_shared_address_book(&wallet_id, |conn| {
        SharedAddressBookStorage::delete(conn, id)?;
        Ok(())
    })
}

pub(super) fn toggle_address_book_favorite(wallet_id: WalletId, id: i64) -> Result<bool> {
    with_shared_address_book(&wallet_id, |conn| {
        Ok(SharedAddressBookStorage::toggle_favorite(conn, id)?)
    })
}

pub(super) fn mark_address_used(wallet_id: WalletId, address: String) -> Result<()> {
    with_shared_address_book(&wallet_id, |conn| {
        SharedAddressBookStorage::mark_used(conn, &address)?;
        Ok(())
    })
}

pub(super) fn get_label_for_address(
    wallet_id: WalletId,
    address: String,
) -> Result<Option<String>> {
    with_shared_address_book(&wallet_id, |conn| {
        Ok(SharedAddressBookStorage::get_label_for_address(
            conn, &address,
        )?)
    })
}

pub(super) fn address_exists_in_book(wallet_id: WalletId, address: String) -> Result<bool> {
    with_shared_address_book(&wallet_id, |conn| {
        Ok(SharedAddressBookStorage::exists(conn, &address)?)
    })
}

pub(super) fn get_address_book_count(wallet_id: WalletId) -> Result<u32> {
    with_shared_address_book(&wallet_id, |conn| {
        Ok(SharedAddressBookStorage::count(conn)?)
    })
}

pub(super) fn get_address_book_entry(
    wallet_id: WalletId,
    id: i64,
) -> Result<Option<AddressBookEntryFfi>> {
    with_shared_address_book(&wallet_id, |conn| {
        SharedAddressBookStorage::get_by_id(conn, id)?
            .map(|entry| entry_to_ffi(entry, &wallet_id))
            .transpose()
    })
}

pub(super) fn get_address_book_entry_by_address(
    wallet_id: WalletId,
    address: String,
) -> Result<Option<AddressBookEntryFfi>> {
    with_shared_address_book(&wallet_id, |conn| {
        SharedAddressBookStorage::get_by_address(conn, &address)?
            .map(|entry| entry_to_ffi(entry, &wallet_id))
            .transpose()
    })
}

pub(super) fn search_address_book(
    wallet_id: WalletId,
    query: String,
) -> Result<Vec<AddressBookEntryFfi>> {
    with_shared_address_book(&wallet_id, |conn| {
        entries_to_ffi(SharedAddressBookStorage::search(conn, &query)?, &wallet_id)
    })
}

pub(super) fn get_address_book_favorites(wallet_id: WalletId) -> Result<Vec<AddressBookEntryFfi>> {
    with_shared_address_book(&wallet_id, |conn| {
        entries_to_ffi(SharedAddressBookStorage::list_favorites(conn)?, &wallet_id)
    })
}

pub(super) fn get_recently_used_addresses(
    wallet_id: WalletId,
    limit: u32,
) -> Result<Vec<AddressBookEntryFfi>> {
    with_shared_address_book(&wallet_id, |conn| {
        entries_to_ffi(
            SharedAddressBookStorage::recently_used(conn, limit)?,
            &wallet_id,
        )
    })
}

#[cfg(test)]
#[path = "address_book_tests.rs"]
mod tests;
