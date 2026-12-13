//! Database schema migrations

use crate::{address_book::GENERAL_FUND_IRONWOOD_ADDRESS, Error, Result};
use rusqlite::Connection;
use std::sync::Mutex;

const SCHEMA_VERSION: i32 = 46;
const LEGACY_GENERAL_FUND_ADDRESS: &str =
    "zs1ymgqg9dnt20q3y6lk8za2a7cq53evmqwy4lvnfruq5z4z9g3tj8znejw28e39r64yakgvcgurv2";

// Wallet activation and UI reads can open separate connections concurrently.
// Serialize the whole upgrade, including its initial schema-version read:
// per-migration SQLite transactions alone leave gaps for a stale upgrader.
static MIGRATION_LOCK: Mutex<()> = Mutex::new(());

/// Run all migrations
pub fn run_migrations(conn: &Connection) -> Result<()> {
    let _guard = MIGRATION_LOCK
        .lock()
        .map_err(|_| Error::Migration("Database migration lock poisoned".into()))?;
    let current_version = get_schema_version(conn)?;

    tracing::debug!(
        "Running migrations: current_version={}, target_version={}",
        current_version,
        SCHEMA_VERSION
    );

    if current_version < 1 {
        migrate_v1(conn)?;
    }

    if current_version < 2 {
        migrate_v2(conn)?;
    }

    if current_version < 3 {
        migrate_v3(conn)?;
    }

    if current_version < 4 {
        migrate_v4(conn)?;
    }

    if current_version < 5 {
        migrate_v5(conn)?;
    }

    if current_version < 6 {
        migrate_v6(conn)?;
    }

    if current_version < 7 {
        migrate_v7(conn)?;
    }

    if current_version < 8 {
        migrate_v8(conn)?;
    }

    if current_version < 9 {
        migrate_v9(conn)?;
    }

    if current_version < 10 {
        migrate_v10(conn)?;
    }

    if current_version < 11 {
        migrate_v11(conn)?;
    }

    if current_version < 12 {
        migrate_v12(conn)?;
    }

    if current_version < 13 {
        migrate_v13(conn)?;
    }

    if current_version < 14 {
        migrate_v14(conn)?;
    }

    if current_version < 15 {
        migrate_v15(conn)?;
    }

    if current_version < 16 {
        migrate_v16(conn)?;
    }
    if current_version < 17 {
        migrate_v17(conn)?;
    }
    if current_version < 18 {
        migrate_v18(conn)?;
    }
    if current_version < 19 {
        migrate_v19(conn)?;
    }
    if current_version < 20 {
        migrate_v20(conn)?;
    }
    if current_version < 21 {
        migrate_v21(conn)?;
    }
    if current_version < 22 {
        migrate_v22(conn)?;
    }
    if current_version < 23 {
        migrate_v23(conn)?;
    }
    if current_version < 24 {
        migrate_v24(conn)?;
    }
    if current_version < 25 {
        migrate_v25(conn)?;
    }
    if current_version < 26 {
        migrate_v26(conn)?;
    }
    if current_version < 27 {
        migrate_v27(conn)?;
    }
    if current_version < 28 {
        migrate_v28(conn)?;
    }
    if current_version < 29 {
        migrate_v29(conn)?;
    }
    if current_version < 30 {
        migrate_v30(conn)?;
    }
    if current_version < 31 {
        migrate_v31(conn)?;
    }
    if current_version < 32 {
        migrate_v32(conn)?;
    }
    if current_version < 33 {
        migrate_v33(conn)?;
    }
    if current_version < 34 {
        migrate_v34(conn)?;
    }
    if current_version < 35 {
        migrate_v35(conn)?;
    }
    if current_version < 36 {
        migrate_v36(conn)?;
    }
    if current_version < 37 {
        migrate_v37(conn)?;
    }
    if current_version < 38 {
        migrate_v38(conn)?;
    }
    if current_version < 39 {
        migrate_v39(conn)?;
    }
    if current_version < 40 {
        migrate_v40(conn)?;
    }

    if current_version < 41 {
        migrate_v41(conn)?;
    }
    if current_version < 42 {
        migrate_v42(conn)?;
    }
    if current_version < 43 {
        migrate_v43(conn)?;
    }
    if current_version < 44 {
        migrate_v44(conn)?;
    }
    if current_version < 45 {
        let tx = conn.unchecked_transaction()?;
        tx.execute_batch(
            "ALTER TABLE seed_derived_account_keys ADD COLUMN archived_at_height INTEGER
             CHECK (archived_at_height IS NULL OR
                    (archived_at_height > 0 AND derivation_index > 0 AND is_discovery_candidate = 0));",
        )?;
        set_schema_version(&tx, 45)?;
        tx.commit()?;
    }
    if current_version < 46 {
        let tx = conn.unchecked_transaction()?;
        rotate_donation_contact(
            &tx,
            LEGACY_GENERAL_FUND_ADDRESS,
            GENERAL_FUND_IRONWOOD_ADDRESS,
        )?;
        set_schema_version(&tx, 46)?;
        tx.commit()?;
    }

    // Only set schema version if it changed (to avoid UNIQUE constraint errors)
    let final_version = get_schema_version(conn)?;
    if final_version != SCHEMA_VERSION {
        set_schema_version(conn, SCHEMA_VERSION)?;
    } else {
        tracing::debug!(
            "Schema version already at target {}, skipping set_schema_version",
            SCHEMA_VERSION
        );
    }

    Ok(())
}

fn migrate_v44(conn: &Connection) -> Result<()> {
    let tx = conn.unchecked_transaction()?;
    // NULL distinguishes old/never-started repairs from a replay whose
    // checkpoint and next height were committed together.
    tx.execute_batch(
        "ALTER TABLE scan_queue ADD COLUMN resume_height INTEGER CHECK (resume_height > 0);
         ALTER TABLE scan_queue ADD COLUMN failure_reason TEXT;
         ALTER TABLE sync_state ADD COLUMN scan_writes_pending INTEGER NOT NULL DEFAULT 1
            CHECK (scan_writes_pending IN (0, 1));",
    )?;
    set_schema_version(&tx, 44)?;
    tx.commit()?;
    Ok(())
}

fn migrate_v43(conn: &Connection) -> Result<()> {
    // Keep historical migration addresses fixed even if defaults change again.
    const OLD_DEV_FUND: &str =
        "zs15v92wrnvuwlrdvsm88prkhazhthkeu3p4ts09jw73mnedlrxm7xydxwc2um4l28qan7n5ln95jk";
    const IRONWOOD_DEV_FUND: &str =
        "pirate198r8udsqm0dw6wh8skxzwj6qa0n98cyl7x96s3ql4ap8aawrcvxrghh5a0mfr7na9022svflelf";
    let tx = conn.unchecked_transaction()?;
    rotate_donation_contact(&tx, OLD_DEV_FUND, IRONWOOD_DEV_FUND)?;
    tx.commit()?;
    Ok(())
}

fn rotate_donation_contact(
    tx: &rusqlite::Transaction<'_>,
    old: &str,
    replacement: &str,
) -> Result<()> {
    // If the replacement is already saved, retain that contact's metadata and
    // remove only the obsolete duplicate rather than failing the wallet upgrade.
    tx.execute(
        "DELETE FROM address_book
         WHERE address = ?1 AND EXISTS (
             SELECT 1 FROM address_book AS replacement
             WHERE replacement.wallet_id = address_book.wallet_id
               AND replacement.address = ?2
         )",
        rusqlite::params![old, replacement],
    )?;
    // Match the old address, not its editable label or pin/color preferences.
    // This includes legacy contacts; deleted defaults are never reinserted.
    tx.execute(
        "UPDATE address_book SET address = ?2, updated_at = ?3 WHERE address = ?1",
        rusqlite::params![old, replacement, crate::now_rfc3339()],
    )?;
    Ok(())
}

fn migrate_v42(conn: &Connection) -> Result<()> {
    // Independent of chain height: reorgs change confirmation status, not
    // the recovery material for an immutable transaction's outputs.
    conn.execute_batch(
        "CREATE TABLE IF NOT EXISTS payment_disclosures (
            wallet_id TEXT NOT NULL,
            network TEXT NOT NULL,
            txid TEXT NOT NULL,
            payload BLOB NOT NULL,
            PRIMARY KEY (wallet_id, network, txid)
        );",
    )?;
    Ok(())
}

fn get_schema_version(conn: &Connection) -> Result<i32> {
    let exists: bool = conn.query_row(
        "SELECT EXISTS(SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'schema_version')",
        [],
        |row| row.get(0),
    )?;
    if !exists {
        return Ok(0);
    }
    // Busy/corrupt/read errors must never masquerade as a brand-new database
    // and trigger replay of destructive historical migrations.
    let version: Option<i32> =
        conn.query_row("SELECT MAX(version) FROM schema_version", [], |row| {
            row.get(0)
        })?;
    Ok(version.unwrap_or(0))
}

fn set_schema_version(conn: &Connection, version: i32) -> Result<()> {
    conn.execute(
        "CREATE TABLE IF NOT EXISTS schema_version (version INTEGER PRIMARY KEY)",
        [],
    )?;

    // Use INSERT OR IGNORE to safely handle case where version already exists
    // This is idempotent and prevents UNIQUE constraint errors
    match conn.execute(
        "INSERT OR IGNORE INTO schema_version (version) VALUES (?1)",
        [version],
    ) {
        Ok(rows_affected) => {
            if rows_affected > 0 {
                tracing::debug!("Inserted schema version {}", version);
            } else {
                tracing::debug!("Schema version {} already exists, skipped insert", version);
            }
            Ok(())
        }
        Err(e) => {
            // If INSERT OR IGNORE fails for some reason, try to check if it exists
            let exists: bool = conn
                .query_row(
                    "SELECT EXISTS(SELECT 1 FROM schema_version WHERE version = ?1)",
                    [version],
                    |row| row.get(0),
                )
                .unwrap_or(false);

            if exists {
                tracing::debug!(
                    "Schema version {} already exists (verified after insert failure)",
                    version
                );
                Ok(())
            } else {
                Err(e.into())
            }
        }
    }
}

fn migrate_v1(conn: &Connection) -> Result<()> {
    conn.execute_batch(
        r#"
        CREATE TABLE accounts (
            id INTEGER PRIMARY KEY,
            name TEXT NOT NULL,
            created_at INTEGER NOT NULL
        );

        CREATE TABLE addresses (
            id INTEGER PRIMARY KEY,
            account_id INTEGER NOT NULL,
            diversifier_index INTEGER NOT NULL,
            address TEXT NOT NULL UNIQUE,
            FOREIGN KEY (account_id) REFERENCES accounts(id)
        );

        CREATE TABLE notes (
            id INTEGER PRIMARY KEY,
            account_id INTEGER NOT NULL,
            value INTEGER NOT NULL,
            nullifier BLOB NOT NULL UNIQUE,
            commitment BLOB NOT NULL,
            spent BOOLEAN NOT NULL DEFAULT 0,
            height INTEGER NOT NULL,
            FOREIGN KEY (account_id) REFERENCES accounts(id)
        );

        CREATE TABLE transactions (
            id INTEGER PRIMARY KEY,
            txid TEXT NOT NULL UNIQUE,
            height INTEGER NOT NULL,
            timestamp INTEGER NOT NULL,
            fee INTEGER NOT NULL
        );

        CREATE TABLE memos (
            id INTEGER PRIMARY KEY,
            tx_id INTEGER NOT NULL,
            memo BLOB NOT NULL,
            FOREIGN KEY (tx_id) REFERENCES transactions(id)
        );

        CREATE TABLE checkpoints (
            height INTEGER PRIMARY KEY,
            hash TEXT NOT NULL,
            timestamp INTEGER NOT NULL,
            sapling_tree_size INTEGER NOT NULL
        );

        CREATE INDEX idx_notes_account ON notes(account_id);
        CREATE INDEX idx_notes_spent ON notes(spent);
        CREATE INDEX idx_addresses_account ON addresses(account_id);
        CREATE INDEX idx_transactions_height ON transactions(height);
        "#,
    )
    .map_err(|e| Error::Migration(e.to_string()))?;

    Ok(())
}

fn migrate_v2(conn: &Connection) -> Result<()> {
    conn.execute_batch(
        r#"
        -- Sapling commitment tree frontier snapshots
        CREATE TABLE frontier_snapshots (
            height INTEGER PRIMARY KEY,
            frontier BLOB NOT NULL,
            created_at TEXT NOT NULL,
            app_version TEXT NOT NULL
        );

        CREATE INDEX idx_frontier_snapshots_created ON frontier_snapshots(created_at);
        "#,
    )
    .map_err(|e| Error::Migration(e.to_string()))?;

    Ok(())
}

fn migrate_v3(conn: &Connection) -> Result<()> {
    conn.execute_batch(
        r#"
        -- Sync state tracking
        CREATE TABLE sync_state (
            id INTEGER PRIMARY KEY CHECK (id = 1),
            local_height INTEGER NOT NULL DEFAULT 0,
            target_height INTEGER NOT NULL DEFAULT 0,
            last_checkpoint_height INTEGER NOT NULL DEFAULT 0,
            updated_at TEXT NOT NULL
        );

        -- Initialize with default row
        INSERT INTO sync_state (id, local_height, target_height, last_checkpoint_height, updated_at)
        VALUES (1, 0, 0, 0, datetime('now'));
        "#,
    )
    .map_err(|e| Error::Migration(e.to_string()))?;

    Ok(())
}

fn migrate_v4(conn: &Connection) -> Result<()> {
    conn.execute_batch(
        r#"
        -- Decoy vault configuration for panic PIN
        CREATE TABLE decoy_vault_config (
            id INTEGER PRIMARY KEY CHECK (id = 1),
            enabled BOOLEAN NOT NULL DEFAULT 0,
            panic_pin_hash TEXT,
            panic_pin_salt BLOB,
            decoy_wallet_name TEXT NOT NULL DEFAULT 'Wallet',
            created_at INTEGER NOT NULL,
            last_activated INTEGER,
            activation_count INTEGER NOT NULL DEFAULT 0
        );

        -- Address book for external contacts
        CREATE TABLE IF NOT EXISTS address_book (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            address TEXT NOT NULL UNIQUE,
            label TEXT NOT NULL,
            notes TEXT,
            color TEXT NOT NULL DEFAULT '"Grey"',
            created_at TEXT NOT NULL,
            last_used TEXT
        );

        CREATE INDEX IF NOT EXISTS idx_address_book_label ON address_book(label);
        CREATE INDEX IF NOT EXISTS idx_address_book_address ON address_book(address);

        -- Wallet metadata with watch-only flag
        CREATE TABLE IF NOT EXISTS wallet_meta (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            watch_only BOOLEAN NOT NULL DEFAULT 0,
            birthday_height INTEGER NOT NULL,
            created_at INTEGER NOT NULL,
            ivk_fingerprint TEXT,
            encrypted_seed BLOB,
            encrypted_ivk BLOB
        );

        -- Seed export audit log
        CREATE TABLE seed_export_log (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            wallet_id TEXT NOT NULL,
            timestamp INTEGER NOT NULL,
            device_info TEXT,
            biometric_used BOOLEAN NOT NULL DEFAULT 0,
            result TEXT NOT NULL,
            FOREIGN KEY (wallet_id) REFERENCES wallet_meta(id)
        );

        CREATE INDEX idx_seed_export_log_wallet ON seed_export_log(wallet_id);
        CREATE INDEX idx_seed_export_log_timestamp ON seed_export_log(timestamp);
        "#,
    )
    .map_err(|e| Error::Migration(e.to_string()))?;

    Ok(())
}

fn migrate_v5(conn: &Connection) -> Result<()> {
    // Add Sapling spend metadata needed for building transactions:
    // txid, output index, diversifier, merkle path, and serialized note bytes.
    conn.execute_batch(
        r#"
        ALTER TABLE notes ADD COLUMN txid BLOB NOT NULL DEFAULT x'';
        ALTER TABLE notes ADD COLUMN output_index INTEGER NOT NULL DEFAULT 0;
        ALTER TABLE notes ADD COLUMN diversifier BLOB NOT NULL DEFAULT x'';
        ALTER TABLE notes ADD COLUMN merkle_path BLOB NOT NULL DEFAULT x'';
        ALTER TABLE notes ADD COLUMN note BLOB NOT NULL DEFAULT x'';
        ALTER TABLE notes ADD COLUMN memo BLOB;
        "#,
    )
    .map_err(|e| Error::Migration(e.to_string()))?;

    Ok(())
}

fn migrate_v6(conn: &Connection) -> Result<()> {
    // Wallet secrets (encrypted spending keys)
    conn.execute_batch(
        r#"
        CREATE TABLE wallet_secrets (
            wallet_id TEXT PRIMARY KEY,
            account_id INTEGER NOT NULL,
            extsk BLOB NOT NULL,
            dfvk BLOB,
            created_at INTEGER NOT NULL
        );
        "#,
    )
    .map_err(|e| Error::Migration(e.to_string()))?;

    Ok(())
}

fn migrate_v7(conn: &Connection) -> Result<()> {
    // Sync operation logs for diagnostics
    conn.execute_batch(
        r#"
        CREATE TABLE sync_logs (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            wallet_id TEXT NOT NULL,
            timestamp INTEGER NOT NULL,
            level TEXT NOT NULL CHECK (level IN ('DEBUG', 'INFO', 'WARN', 'ERROR')),
            module TEXT NOT NULL,
            message TEXT NOT NULL
        );

        CREATE INDEX idx_sync_logs_wallet ON sync_logs(wallet_id);
        CREATE INDEX idx_sync_logs_timestamp ON sync_logs(timestamp DESC);
        CREATE INDEX idx_sync_logs_level ON sync_logs(level);
        "#,
    )
    .map_err(|e| Error::Migration(e.to_string()))?;

    Ok(())
}

fn migrate_v8(conn: &Connection) -> Result<()> {
    // Add address_type column to addresses table
    // Add orchard_extsk column to wallet_secrets table
    conn.execute_batch(
        r#"
        -- Add address_type column to addresses (default to Sapling for existing addresses)
        ALTER TABLE addresses ADD COLUMN address_type TEXT NOT NULL DEFAULT 'Sapling' CHECK (address_type IN ('Sapling', 'Orchard'));
        
        -- Add orchard_extsk column to wallet_secrets (optional, for Orchard keys)
        ALTER TABLE wallet_secrets ADD COLUMN orchard_extsk BLOB;
        "#,
    )
    .map_err(|e| Error::Migration(e.to_string()))?;

    Ok(())
}

fn migrate_v9(conn: &Connection) -> Result<()> {
    // Add Orchard note support to notes table
    // SQLite doesn't support DROP COLUMN, so we'll make fields nullable and add new ones
    conn.execute_batch(
        r#"
        -- Add note_type column (default to Sapling for existing notes)
        ALTER TABLE notes ADD COLUMN note_type TEXT NOT NULL DEFAULT 'Sapling' CHECK (note_type IN ('Sapling', 'Orchard'));
        
        -- Make Sapling-specific fields nullable (they were NOT NULL before, but we'll allow NULL for Orchard notes)
        -- SQLite doesn't support changing NOT NULL constraint, so we'll handle this in application code
        -- The existing columns remain, but we'll allow NULL values for Orchard notes
        
        -- Add Orchard-specific fields
        ALTER TABLE notes ADD COLUMN anchor BLOB;
        ALTER TABLE notes ADD COLUMN position INTEGER;
        "#,
    )
    .map_err(|e| Error::Migration(e.to_string()))?;

    Ok(())
}

fn migrate_v10(conn: &Connection) -> Result<()> {
    // Add IVK support for watch-only wallets
    conn.execute_batch(
        r#"
        -- Add Sapling IVK column (32 bytes) for watch-only wallets
        ALTER TABLE wallet_secrets ADD COLUMN sapling_ivk BLOB;
        
        -- Add Orchard IVK column (64 bytes) for watch-only wallets
        ALTER TABLE wallet_secrets ADD COLUMN orchard_ivk BLOB;
        "#,
    )
    .map_err(|e| Error::Migration(e.to_string()))?;

    Ok(())
}

fn migrate_v11(conn: &Connection) -> Result<()> {
    // Add label column to addresses table for address book
    conn.execute_batch(
        r#"
        -- Add label column to addresses (optional, for address book)
        ALTER TABLE addresses ADD COLUMN label TEXT;
        "#,
    )
    .map_err(|e| Error::Migration(e.to_string()))?;

    Ok(())
}

fn migrate_v12(conn: &Connection) -> Result<()> {
    // Add encrypted_mnemonic column to wallet_secrets table
    conn.execute_batch(
        r#"
        -- Add encrypted_mnemonic column (optional, only for wallets created/restored from seed)
        ALTER TABLE wallet_secrets ADD COLUMN encrypted_mnemonic BLOB;
        "#,
    )
    .map_err(|e| Error::Migration(e.to_string()))?;

    Ok(())
}

fn migrate_v30(conn: &Connection) -> Result<()> {
    conn.execute_batch(
        r#"
        ALTER TABLE wallet_secrets ADD COLUMN mnemonic_language TEXT;

        UPDATE wallet_secrets
        SET mnemonic_language = 'english'
        WHERE encrypted_mnemonic IS NOT NULL
          AND mnemonic_language IS NULL;
        "#,
    )
    .map_err(|e| Error::Migration(e.to_string()))?;

    Ok(())
}

fn migrate_v31(conn: &Connection) -> Result<()> {
    let migration_result = conn.execute_batch(
        r#"
        BEGIN IMMEDIATE;

        INSERT INTO migration_state (key, value, updated_at)
        VALUES ('v31_chain_block_metadata', 'started', datetime('now'))
        ON CONFLICT(key) DO UPDATE SET
            value = excluded.value,
            updated_at = excluded.updated_at;

        -- Canonical per-height block identity used to detect reorgs across
        -- app restarts. This is intentionally wallet-local rather than relying
        -- on the shared compact-block cache.
        CREATE TABLE IF NOT EXISTS chain_blocks (
            height INTEGER PRIMARY KEY,
            hash BLOB NOT NULL,
            prev_hash BLOB NOT NULL,
            time INTEGER NOT NULL DEFAULT 0,
            updated_at TEXT NOT NULL
        );
        CREATE INDEX IF NOT EXISTS idx_chain_blocks_hash
            ON chain_blocks(hash);

        -- Existing wallets synced before this migration only persisted heights,
        -- so their chain-derived state cannot be proven to belong to the current
        -- canonical branch. Preserve keys/metadata, but rebuild notes, txs,
        -- witness trees, and chain metadata from compact blocks.
        DELETE FROM notes;
        DELETE FROM transactions;
        DELETE FROM memos;
        DELETE FROM unlinked_spend_nullifiers;
        DELETE FROM checkpoints;
        DELETE FROM frontier_snapshots;
        DELETE FROM sync_logs;
        DELETE FROM scan_queue;
        DELETE FROM sapling_note_shards;
        DELETE FROM orchard_note_shards;
        DELETE FROM chain_blocks;

        DELETE FROM sapling_tree_cap;
        DELETE FROM sapling_tree_checkpoint_marks_removed;
        DELETE FROM sapling_tree_checkpoints;
        DELETE FROM sapling_tree_shards;
        DELETE FROM orchard_tree_cap;
        DELETE FROM orchard_tree_checkpoint_marks_removed;
        DELETE FROM orchard_tree_checkpoints;
        DELETE FROM orchard_tree_shards;

        UPDATE sync_state SET
            local_height = 0,
            target_height = 0,
            last_checkpoint_height = 0,
            updated_at = datetime('now')
        WHERE id = 1;

        UPDATE spendability_state SET
            spendable = 0,
            rescan_required = 1,
            target_height = 0,
            anchor_height = 0,
            validated_anchor_height = 0,
            repair_queued = 0,
            repair_from_height = 0,
            reason_code = 'ERR_RESCAN_REQUIRED',
            updated_at = datetime('now')
        WHERE id = 1;

        INSERT INTO migration_state (key, value, updated_at)
        VALUES ('v31_chain_block_metadata', 'completed', datetime('now'))
        ON CONFLICT(key) DO UPDATE SET
            value = excluded.value,
            updated_at = excluded.updated_at;

        COMMIT;
        "#,
    );

    if let Err(e) = migration_result {
        let _ = conn.execute_batch("ROLLBACK;");
        return Err(Error::Migration(e.to_string()));
    }

    Ok(())
}

fn migrate_v32(conn: &Connection) -> Result<()> {
    conn.execute_batch(
        r#"
        BEGIN IMMEDIATE;

        CREATE TABLE IF NOT EXISTS sapling_tree_retained_checkpoints (
            checkpoint_id INTEGER PRIMARY KEY
        );
        CREATE TABLE IF NOT EXISTS orchard_tree_retained_checkpoints (
            checkpoint_id INTEGER PRIMARY KEY
        );

        INSERT INTO migration_state (key, value, updated_at)
        VALUES ('v32_shardtree_retained_checkpoints', 'completed', datetime('now'))
        ON CONFLICT(key) DO UPDATE SET
            value = excluded.value,
            updated_at = excluded.updated_at;

        COMMIT;
        "#,
    )
    .map_err(|e| Error::Migration(e.to_string()))?;

    Ok(())
}

fn migrate_v33(conn: &Connection) -> Result<()> {
    conn.execute_batch(
        r#"
        BEGIN IMMEDIATE;

        -- Wallet-authored payment intent is not chain-derived state. Keep it
        -- separate from transactions so a rescan can reconstruct confirmations
        -- without losing the exact amount the user sent.
        CREATE TABLE IF NOT EXISTS outgoing_transaction_intents (
            txid TEXT PRIMARY KEY,
            account_id BLOB NOT NULL,
            amount BLOB NOT NULL,
            fee BLOB NOT NULL,
            broadcast_at INTEGER NOT NULL
        );
        CREATE INDEX IF NOT EXISTS idx_outgoing_transaction_intents_broadcast_at
            ON outgoing_transaction_intents(broadcast_at DESC);

        INSERT INTO migration_state (key, value, updated_at)
        VALUES ('v33_outgoing_transaction_intents', 'completed', datetime('now'))
        ON CONFLICT(key) DO UPDATE SET
            value = excluded.value,
            updated_at = excluded.updated_at;

        COMMIT;
        "#,
    )
    .map_err(|e| Error::Migration(e.to_string()))?;

    Ok(())
}

fn migrate_v34(conn: &Connection) -> Result<()> {
    let mut stmt = conn.prepare("PRAGMA table_info(sync_state)")?;
    let columns = stmt
        .query_map([], |row| row.get::<_, String>(1))?
        .collect::<std::result::Result<Vec<_>, _>>()?;
    drop(stmt);
    let alter_sync_state = if columns
        .iter()
        .any(|column| column == "ironwood_activation_height")
    {
        ""
    } else {
        "ALTER TABLE sync_state ADD COLUMN ironwood_activation_height INTEGER;"
    };

    conn.execute_batch(&format!(
        r#"
        BEGIN IMMEDIATE;

        {alter_sync_state}

        INSERT INTO migration_state (key, value, updated_at)
        VALUES ('v34_ironwood_activation_height', 'completed', datetime('now'))
        ON CONFLICT(key) DO UPDATE SET
            value = excluded.value,
            updated_at = excluded.updated_at;

        COMMIT;
        "#
    ))
    .map_err(|e| Error::Migration(e.to_string()))?;

    Ok(())
}

fn migrate_v35(conn: &Connection) -> Result<()> {
    conn.execute_batch(
        r#"
        BEGIN IMMEDIATE;

        CREATE TABLE IF NOT EXISTS address_display_preferences (
            address_id INTEGER PRIMARY KEY,
            is_pinned INTEGER NOT NULL DEFAULT 0 CHECK (is_pinned IN (0, 1)),
            is_archived INTEGER NOT NULL DEFAULT 0 CHECK (is_archived IN (0, 1)),
            updated_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
            FOREIGN KEY(address_id) REFERENCES addresses(id) ON DELETE CASCADE
        );
        CREATE INDEX IF NOT EXISTS idx_address_display_preferences_archived_pinned
            ON address_display_preferences(is_archived, is_pinned);

        INSERT INTO migration_state (key, value, updated_at)
        VALUES ('v35_address_display_preferences', 'completed', datetime('now'))
        ON CONFLICT(key) DO UPDATE SET
            value = excluded.value,
            updated_at = excluded.updated_at;

        COMMIT;
        "#,
    )
    .map_err(|e| Error::Migration(e.to_string()))?;

    Ok(())
}

fn migrate_v36(conn: &Connection) -> Result<()> {
    conn.execute_batch(
        r#"
        BEGIN IMMEDIATE;

        -- Preserve the ZIP-32 account index and discovery lifecycle for
        -- Sapling keys derived from a restored seed. Keeping this separate
        -- from account_keys maintains compatibility with the existing key
        -- type contract while allowing callers to distinguish these keys
        -- from explicit imports.
        CREATE TABLE IF NOT EXISTS seed_derived_account_keys (
            key_id INTEGER PRIMARY KEY,
            account_id INTEGER NOT NULL,
            derivation_index INTEGER NOT NULL CHECK (derivation_index > 0),
            is_discovery_candidate INTEGER NOT NULL DEFAULT 1
                CHECK (is_discovery_candidate IN (0, 1)),
            created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
            UNIQUE(account_id, derivation_index),
            FOREIGN KEY(key_id) REFERENCES account_keys(id) ON DELETE CASCADE
        );
        CREATE INDEX IF NOT EXISTS idx_seed_derived_account_keys_account
            ON seed_derived_account_keys(account_id, derivation_index);
        CREATE INDEX IF NOT EXISTS idx_seed_derived_account_keys_candidate
            ON seed_derived_account_keys(account_id, is_discovery_candidate);

        INSERT INTO migration_state (key, value, updated_at)
        VALUES ('v36_seed_derived_account_keys', 'completed', datetime('now'))
        ON CONFLICT(key) DO UPDATE SET
            value = excluded.value,
            updated_at = excluded.updated_at;

        COMMIT;
        "#,
    )
    .map_err(|e| Error::Migration(e.to_string()))?;

    Ok(())
}

fn migrate_v37(conn: &Connection) -> Result<()> {
    let mut stmt = conn.prepare("PRAGMA table_info(spendability_state)")?;
    let columns = stmt
        .query_map([], |row| row.get::<_, String>(1))?
        .collect::<std::result::Result<Vec<_>, _>>()?;
    drop(stmt);

    let add_rescan_floor = if columns
        .iter()
        .any(|column| column == "required_rescan_from_height")
    {
        ""
    } else {
        "ALTER TABLE spendability_state ADD COLUMN required_rescan_from_height INTEGER NOT NULL DEFAULT 0 CHECK (required_rescan_from_height >= 0);"
    };
    let add_import_generation = if columns
        .iter()
        .any(|column| column == "key_import_generation")
    {
        ""
    } else {
        "ALTER TABLE spendability_state ADD COLUMN key_import_generation INTEGER NOT NULL DEFAULT 0 CHECK (key_import_generation >= 0);"
    };

    conn.execute_batch(&format!(
        r#"
        BEGIN IMMEDIATE;

        {add_rescan_floor}
        {add_import_generation}

        INSERT INTO migration_state (key, value, updated_at)
        VALUES ('v37_verified_key_rescan_requirement', 'completed', datetime('now'))
        ON CONFLICT(key) DO UPDATE SET
            value = excluded.value,
            updated_at = excluded.updated_at;

        COMMIT;
        "#
    ))
    .map_err(|e| Error::Migration(e.to_string()))?;

    Ok(())
}

fn migrate_v38(conn: &Connection) -> Result<()> {
    let mut stmt = conn.prepare("PRAGMA table_info(addresses)")?;
    let columns = stmt
        .query_map([], |row| row.get::<_, String>(1))?
        .collect::<std::result::Result<Vec<_>, _>>()?;
    drop(stmt);

    let add_full_index = if columns
        .iter()
        .any(|column| column == "diversifier_index_be")
    {
        ""
    } else {
        "ALTER TABLE addresses ADD COLUMN diversifier_index_be BLOB CHECK (diversifier_index_be IS NULL OR length(diversifier_index_be) = 11);"
    };

    conn.execute_batch(&format!(
        r#"
        BEGIN IMMEDIATE;

        {add_full_index}

        -- Big-endian storage makes SQLite's bytewise BLOB ordering match the
        -- numeric ordering of ZIP-32's little-endian 88-bit index.
        CREATE UNIQUE INDEX IF NOT EXISTS idx_addresses_full_diversifier
            ON addresses(
                account_id,
                key_id,
                address_scope,
                address_type,
                diversifier_index_be
            )
            WHERE key_id IS NOT NULL AND diversifier_index_be IS NOT NULL;

        INSERT INTO migration_state (key, value, updated_at)
        VALUES ('v38_full_diversifier_indices', 'completed', datetime('now'))
        ON CONFLICT(key) DO UPDATE SET
            value = excluded.value,
            updated_at = excluded.updated_at;

        COMMIT;
        "#
    ))
    .map_err(|e| Error::Migration(e.to_string()))?;

    Ok(())
}

fn migrate_v39(conn: &Connection) -> Result<()> {
    // Some early development databases reported a newer schema version while
    // missing the v33 durable-intent table. Re-run the idempotent prerequisite
    // so v39 repairs that shape instead of failing wallet startup.
    migrate_v33(conn)?;

    let mut stmt = conn.prepare("PRAGMA table_info(outgoing_transaction_intents)")?;
    let columns = stmt
        .query_map([], |row| row.get::<_, String>(1))?
        .collect::<std::result::Result<Vec<_>, _>>()?;
    drop(stmt);

    let add_expiry_height = if columns.iter().any(|column| column == "expiry_height") {
        ""
    } else {
        "ALTER TABLE outgoing_transaction_intents ADD COLUMN expiry_height INTEGER NOT NULL DEFAULT 0 CHECK (expiry_height >= 0);"
    };

    conn.execute_batch(&format!(
        r#"
        BEGIN IMMEDIATE;

        {add_expiry_height}

        INSERT INTO migration_state (key, value, updated_at)
        VALUES ('v39_outgoing_transaction_expiry', 'completed', datetime('now'))
        ON CONFLICT(key) DO UPDATE SET
            value = excluded.value,
            updated_at = excluded.updated_at;

        COMMIT;
        "#
    ))
    .map_err(|e| Error::Migration(e.to_string()))?;

    Ok(())
}

fn migrate_v40(conn: &Connection) -> Result<()> {
    conn.execute_batch(
        r#"
        BEGIN IMMEDIATE;

        CREATE TABLE IF NOT EXISTS signing_key_protection (
            wallet_id TEXT PRIMARY KEY,
            account_id INTEGER NOT NULL,
            kdf_salt BLOB NOT NULL,
            credential_check BLOB NOT NULL,
            created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
        );
        CREATE UNIQUE INDEX IF NOT EXISTS idx_signing_key_protection_account
            ON signing_key_protection(account_id);

        INSERT INTO migration_state (key, value, updated_at)
        VALUES ('v40_wallet_signing_sessions', 'completed', datetime('now'))
        ON CONFLICT(key) DO UPDATE SET
            value = excluded.value,
            updated_at = excluded.updated_at;

        COMMIT;
        "#,
    )
    .map_err(|e| Error::Migration(e.to_string()))?;

    Ok(())
}

fn migrate_v41(conn: &Connection) -> Result<()> {
    // Durable interruption latch for spendability.
    //
    // `mark_sync_interrupted` used to record an interruption only in
    // `spendable`/`reason_code`, both of which the public status recomputes
    // from the rescan/repair gates and the anchor heights. A wallet that had
    // been validated before therefore reported `OK` again as soon as a sync
    // failed, against an anchor the failed run never revalidated. The latch
    // below is the durable signal the public status honours.
    //
    // The `spendability_state` CREATE TABLE statements in the earlier
    // migrations are deliberately left untouched: as with
    // `required_rescan_from_height` and `key_import_generation` in v37, a
    // fresh database runs every migration in order, so the ALTER below gives
    // fresh and upgraded databases the same final schema.
    let mut stmt = conn.prepare("PRAGMA table_info(spendability_state)")?;
    let columns = stmt
        .query_map([], |row| row.get::<_, String>(1))?
        .collect::<std::result::Result<Vec<_>, _>>()?;
    drop(stmt);

    // An empty column list means the table itself is absent. Every genuine
    // upgrade path has it by now (v20 creates it, v25/v27/v28 rebuild it), but
    // a database that reports a newer schema version than its actual shape
    // must not fail wallet startup here. This mirrors the defensive handling
    // v39 already applies to the v33 table.
    let table_present = !columns.is_empty();
    let add_sync_interrupted = if !table_present
        || columns.iter().any(|column| column == "sync_interrupted")
    {
        ""
    } else {
        "ALTER TABLE spendability_state ADD COLUMN sync_interrupted INTEGER NOT NULL DEFAULT 0 CHECK (sync_interrupted IN (0,1));"
    };

    conn.execute_batch(&format!(
        r#"
        BEGIN IMMEDIATE;

        {add_sync_interrupted}

        INSERT INTO migration_state (key, value, updated_at)
        VALUES ('v41_sync_interruption_latch', 'completed', datetime('now'))
        ON CONFLICT(key) DO UPDATE SET
            value = excluded.value,
            updated_at = excluded.updated_at;

        COMMIT;
        "#
    ))
    .map_err(|e| Error::Migration(e.to_string()))?;

    Ok(())
}

fn migrate_v13(conn: &Connection) -> Result<()> {
    let mut stmt = conn.prepare("PRAGMA table_info(address_book)")?;
    let columns = stmt
        .query_map([], |row| row.get::<_, String>(1))?
        .collect::<std::result::Result<Vec<_>, _>>()?;

    // No address_book table yet; create the new schema.
    if columns.is_empty() {
        conn.execute_batch(
            r#"
            CREATE TABLE IF NOT EXISTS address_book (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                wallet_id TEXT NOT NULL,
                address TEXT NOT NULL,
                label TEXT NOT NULL,
                notes TEXT,
                color_tag INTEGER NOT NULL DEFAULT 0,
                is_favorite INTEGER NOT NULL DEFAULT 0,
                created_at TEXT NOT NULL,
                updated_at TEXT NOT NULL,
                last_used_at TEXT,
                use_count INTEGER NOT NULL DEFAULT 0,
                UNIQUE(wallet_id, address)
            );

            CREATE INDEX IF NOT EXISTS idx_address_book_wallet ON address_book(wallet_id);
            CREATE INDEX IF NOT EXISTS idx_address_book_label ON address_book(wallet_id, label);
            CREATE INDEX IF NOT EXISTS idx_address_book_favorite ON address_book(wallet_id, is_favorite);
            "#,
        )?;
        return Ok(());
    }

    // Already upgraded.
    if columns.iter().any(|c| c == "wallet_id") {
        return Ok(());
    }

    conn.execute_batch(
        r#"
        ALTER TABLE address_book RENAME TO address_book_legacy;

        CREATE TABLE address_book (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            wallet_id TEXT NOT NULL,
            address TEXT NOT NULL,
            label TEXT NOT NULL,
            notes TEXT,
            color_tag INTEGER NOT NULL DEFAULT 0,
            is_favorite INTEGER NOT NULL DEFAULT 0,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL,
            last_used_at TEXT,
            use_count INTEGER NOT NULL DEFAULT 0,
            UNIQUE(wallet_id, address)
        );

        INSERT INTO address_book (
            wallet_id,
            address,
            label,
            notes,
            color_tag,
            is_favorite,
            created_at,
            updated_at,
            last_used_at,
            use_count
        )
        SELECT
            'legacy',
            address,
            label,
            notes,
            CASE LOWER(color)
                WHEN 'red' THEN 1
                WHEN 'orange' THEN 2
                WHEN 'yellow' THEN 3
                WHEN 'green' THEN 4
                WHEN 'blue' THEN 5
                WHEN 'purple' THEN 6
                WHEN 'pink' THEN 7
                WHEN 'gray' THEN 8
                WHEN 'grey' THEN 8
                ELSE 0
            END,
            0,
            created_at,
            created_at,
            last_used,
            0
        FROM address_book_legacy;

        DROP TABLE address_book_legacy;

        CREATE INDEX IF NOT EXISTS idx_address_book_wallet ON address_book(wallet_id);
        CREATE INDEX IF NOT EXISTS idx_address_book_label ON address_book(wallet_id, label);
        CREATE INDEX IF NOT EXISTS idx_address_book_favorite ON address_book(wallet_id, is_favorite);
        "#,
    )?;

    Ok(())
}

fn migrate_v14(conn: &Connection) -> Result<()> {
    conn.execute_batch(
        r#"
        -- Track address creation time and optional color tags
        ALTER TABLE addresses ADD COLUMN created_at INTEGER NOT NULL DEFAULT 0;
        ALTER TABLE addresses ADD COLUMN color_tag INTEGER NOT NULL DEFAULT 0;

        UPDATE addresses
        SET created_at = strftime('%s','now')
        WHERE created_at = 0;
        "#,
    )
    .map_err(|e| Error::Migration(e.to_string()))?;

    Ok(())
}

fn migrate_v15(conn: &Connection) -> Result<()> {
    conn.execute_batch(
        r#"
        -- Track spending transaction for notes (encrypted bytes)
        ALTER TABLE notes ADD COLUMN spent_txid BLOB;
        "#,
    )
    .map_err(|e| Error::Migration(e.to_string()))?;

    Ok(())
}

fn migrate_v16(conn: &Connection) -> Result<()> {
    conn.execute_batch(
        r#"
        -- Store additional key sources per wallet account
        CREATE TABLE IF NOT EXISTS account_keys (
            account_id INTEGER PRIMARY KEY,
            key_type TEXT NOT NULL CHECK (key_type IN ('seed', 'import_spend', 'import_view')),
            key_scope TEXT NOT NULL CHECK (key_scope IN ('account', 'single_address')),
            label TEXT,
            birthday_height INTEGER NOT NULL DEFAULT 0,
            created_at INTEGER NOT NULL,
            spendable BOOLEAN NOT NULL DEFAULT 0,
            sapling_extsk BLOB,
            sapling_dfvk BLOB,
            orchard_extsk BLOB,
            orchard_fvk BLOB,
            encrypted_mnemonic BLOB
        );

        CREATE INDEX IF NOT EXISTS idx_account_keys_spendable ON account_keys(spendable);
        CREATE INDEX IF NOT EXISTS idx_account_keys_type ON account_keys(key_type);

        -- Track if addresses are external (receive) or internal (change/consolidation)
        ALTER TABLE addresses ADD COLUMN address_scope TEXT NOT NULL DEFAULT 'external'
            CHECK (address_scope IN ('external', 'internal'));

        -- Link notes to address rows (encrypted identifier)
        ALTER TABLE notes ADD COLUMN address_id BLOB;
        "#,
    )
    .map_err(|e| Error::Migration(e.to_string()))?;

    Ok(())
}

fn migrate_v17(conn: &Connection) -> Result<()> {
    conn.execute_batch(
        r#"
        -- Allow multiple key sources per account (add surrogate key)
        CREATE TABLE IF NOT EXISTS account_keys_v2 (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            account_id INTEGER NOT NULL,
            key_type TEXT NOT NULL CHECK (key_type IN ('seed', 'import_spend', 'import_view')),
            key_scope TEXT NOT NULL CHECK (key_scope IN ('account', 'single_address')),
            label TEXT,
            birthday_height INTEGER NOT NULL DEFAULT 0,
            created_at INTEGER NOT NULL,
            spendable BOOLEAN NOT NULL DEFAULT 0,
            sapling_extsk BLOB,
            sapling_dfvk BLOB,
            orchard_extsk BLOB,
            orchard_fvk BLOB,
            encrypted_mnemonic BLOB
        );

        INSERT INTO account_keys_v2 (
            account_id,
            key_type,
            key_scope,
            label,
            birthday_height,
            created_at,
            spendable,
            sapling_extsk,
            sapling_dfvk,
            orchard_extsk,
            orchard_fvk,
            encrypted_mnemonic
        )
        SELECT
            account_id,
            key_type,
            key_scope,
            label,
            birthday_height,
            created_at,
            spendable,
            sapling_extsk,
            sapling_dfvk,
            orchard_extsk,
            orchard_fvk,
            encrypted_mnemonic
        FROM account_keys;

        DROP TABLE IF EXISTS account_keys;
        ALTER TABLE account_keys_v2 RENAME TO account_keys;

        CREATE INDEX IF NOT EXISTS idx_account_keys_account ON account_keys(account_id);
        CREATE INDEX IF NOT EXISTS idx_account_keys_spendable ON account_keys(spendable);
        CREATE INDEX IF NOT EXISTS idx_account_keys_type ON account_keys(key_type);

        -- Track which key group an address belongs to
        ALTER TABLE addresses ADD COLUMN key_id INTEGER;
        "#,
    )
    .map_err(|e| Error::Migration(e.to_string()))?;

    Ok(())
}

fn migrate_v18(conn: &Connection) -> Result<()> {
    conn.execute_batch(
        r#"
        -- Track which key group a note belongs to (encrypted)
        ALTER TABLE notes ADD COLUMN key_id BLOB;
        "#,
    )
    .map_err(|e| Error::Migration(e.to_string()))?;

    Ok(())
}

fn migrate_v19(conn: &Connection) -> Result<()> {
    conn.execute_batch(
        r#"
        -- Nullifier spends observed before corresponding notes are discovered.
        -- This tracks "unlinked nullifier" behavior for both Sapling and Orchard.
        CREATE TABLE IF NOT EXISTS unlinked_spend_nullifiers (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            account_id BLOB NOT NULL,
            note_type TEXT NOT NULL CHECK (note_type IN ('Sapling', 'Orchard')),
            nullifier BLOB NOT NULL,
            spending_txid BLOB NOT NULL,
            created_at INTEGER NOT NULL,
            updated_at INTEGER NOT NULL
        );

        CREATE INDEX IF NOT EXISTS idx_unlinked_spends_note_type
            ON unlinked_spend_nullifiers(note_type);
        CREATE INDEX IF NOT EXISTS idx_unlinked_spends_created_at
            ON unlinked_spend_nullifiers(created_at);
        "#,
    )
    .map_err(|e| Error::Migration(e.to_string()))?;

    Ok(())
}

fn migrate_v20(conn: &Connection) -> Result<()> {
    conn.execute_batch(
        r#"
        -- Deterministic spendability/anchor-validation state used by send prechecks.
        CREATE TABLE IF NOT EXISTS spendability_state (
            id INTEGER PRIMARY KEY CHECK (id = 1),
            spendable INTEGER NOT NULL DEFAULT 0,
            rescan_required INTEGER NOT NULL DEFAULT 1,
            target_height INTEGER NOT NULL DEFAULT 0,
            anchor_height INTEGER NOT NULL DEFAULT 0,
            validated_anchor_height INTEGER NOT NULL DEFAULT 0,
            repair_queued INTEGER NOT NULL DEFAULT 0,
            repair_from_height INTEGER NOT NULL DEFAULT 0,
            reason_code TEXT NOT NULL DEFAULT 'ERR_RESCAN_REQUIRED',
            updated_at TEXT NOT NULL
        );

        INSERT OR IGNORE INTO spendability_state (
            id,
            spendable,
            rescan_required,
            target_height,
            anchor_height,
            validated_anchor_height,
            repair_queued,
            repair_from_height,
            reason_code,
            updated_at
        )
        VALUES (
            1,
            0,
            1,
            0,
            0,
            0,
            0,
            0,
            'ERR_RESCAN_REQUIRED',
            datetime('now')
        );

        -- Migration marker to make upgrade state explicit for diagnostics.
        CREATE TABLE IF NOT EXISTS migration_state (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL,
            updated_at TEXT NOT NULL
        );

        INSERT INTO migration_state (key, value, updated_at)
        VALUES ('v20_spendability_refactor', 'applied', datetime('now'))
        ON CONFLICT(key) DO UPDATE SET
            value = excluded.value,
            updated_at = excluded.updated_at;
        "#,
    )
    .map_err(|e| Error::Migration(e.to_string()))?;

    Ok(())
}

fn migrate_v21(conn: &Connection) -> Result<()> {
    // Internal-testing destructive reset of chain-derived state so all wallets
    // move onto deterministic spendability/witness validation through a full rescan.
    conn.execute_batch("PRAGMA wal_checkpoint(TRUNCATE);")
        .map_err(|e| Error::Migration(e.to_string()))?;

    let migration_result = conn.execute_batch(
        r#"
        BEGIN IMMEDIATE;

        CREATE TABLE IF NOT EXISTS migration_state (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL,
            updated_at TEXT NOT NULL
        );

        INSERT INTO migration_state (key, value, updated_at)
        VALUES ('v21_spendability_refactor_state', 'started', datetime('now'))
        ON CONFLICT(key) DO UPDATE SET
            value = excluded.value,
            updated_at = excluded.updated_at;

        -- Chain-derived data only; wallet metadata and key material are preserved.
        DELETE FROM notes;
        DELETE FROM transactions;
        DELETE FROM memos;
        DELETE FROM unlinked_spend_nullifiers;
        DELETE FROM checkpoints;
        DELETE FROM frontier_snapshots;
        DELETE FROM sync_logs;

        UPDATE sync_state SET
            local_height = 0,
            target_height = 0,
            last_checkpoint_height = 0,
            updated_at = datetime('now')
        WHERE id = 1;

        UPDATE spendability_state SET
            spendable = 0,
            rescan_required = 1,
            target_height = 0,
            anchor_height = 0,
            validated_anchor_height = 0,
            repair_queued = 0,
            repair_from_height = 0,
            reason_code = 'ERR_RESCAN_REQUIRED',
            updated_at = datetime('now')
        WHERE id = 1;

        INSERT INTO migration_state (key, value, updated_at)
        VALUES ('v21_spendability_refactor_state', 'completed', datetime('now'))
        ON CONFLICT(key) DO UPDATE SET
            value = excluded.value,
            updated_at = excluded.updated_at;

        COMMIT;
        "#,
    );

    if let Err(e) = migration_result {
        let _ = conn.execute_batch("ROLLBACK;");
        return Err(Error::Migration(e.to_string()));
    }

    Ok(())
}

fn migrate_v22(conn: &Connection) -> Result<()> {
    let migration_result = conn.execute_batch(
        r#"
        BEGIN IMMEDIATE;

        CREATE TABLE IF NOT EXISTS scan_queue (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            range_start INTEGER NOT NULL,
            range_end INTEGER NOT NULL,
            priority INTEGER NOT NULL,
            status TEXT NOT NULL CHECK (status IN ('pending', 'in_progress', 'done')),
            reason TEXT,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL
        );

        CREATE INDEX IF NOT EXISTS idx_scan_queue_status_priority_start
            ON scan_queue(status, priority DESC, range_start ASC);
        CREATE INDEX IF NOT EXISTS idx_scan_queue_priority_end
            ON scan_queue(priority, range_end);

        INSERT INTO migration_state (key, value, updated_at)
        VALUES ('v22_scan_queue', 'applied', datetime('now'))
        ON CONFLICT(key) DO UPDATE SET
            value = excluded.value,
            updated_at = excluded.updated_at;

        -- Carry forward any previously queued repair into the scan queue.
        INSERT INTO scan_queue (
            range_start,
            range_end,
            priority,
            status,
            reason,
            created_at,
            updated_at
        )
        SELECT
            CASE
                WHEN repair_from_height > 0 THEN repair_from_height
                ELSE 1
            END,
            CASE
                WHEN target_height > 0 THEN target_height + 1
                WHEN anchor_height > 0 THEN anchor_height + 1
                ELSE 2
            END,
            40,
            'pending',
            'legacy_spendability_repair',
            datetime('now'),
            datetime('now')
        FROM spendability_state
        WHERE id = 1
          AND repair_queued = 1;

        COMMIT;
        "#,
    );

    if let Err(e) = migration_result {
        let _ = conn.execute_batch("ROLLBACK;");
        return Err(Error::Migration(e.to_string()));
    }

    Ok(())
}

fn migrate_v23(conn: &Connection) -> Result<()> {
    let migration_result = conn.execute_batch(
        r#"
        BEGIN IMMEDIATE;

        CREATE TABLE IF NOT EXISTS migration_state (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL,
            updated_at TEXT NOT NULL
        );

        -- Legacy per-note witness blobs are no longer canonical spendability inputs.
        -- Keep columns for compatibility with existing encrypted schema, but clear data.
        UPDATE notes
        SET merkle_path = NULL,
            anchor = NULL;

        INSERT INTO migration_state (key, value, updated_at)
        VALUES ('v23_disable_legacy_witness_blobs', 'applied', datetime('now'))
        ON CONFLICT(key) DO UPDATE SET
            value = excluded.value,
            updated_at = excluded.updated_at;

        COMMIT;
        "#,
    );

    if let Err(e) = migration_result {
        let _ = conn.execute_batch("ROLLBACK;");
        return Err(Error::Migration(e.to_string()));
    }

    Ok(())
}

fn migrate_v24(conn: &Connection) -> Result<()> {
    let migration_result = conn.execute_batch(
        r#"
        BEGIN IMMEDIATE;

        CREATE TABLE IF NOT EXISTS migration_state (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL,
            updated_at TEXT NOT NULL
        );

        -- Canonicalize note storage by removing legacy per-note witness blobs.
        CREATE TABLE notes_v24 (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            account_id BLOB NOT NULL,
            note_type TEXT NOT NULL CHECK (note_type IN ('Sapling', 'Orchard')),
            value BLOB NOT NULL,
            nullifier BLOB NOT NULL,
            commitment BLOB NOT NULL,
            spent BLOB NOT NULL,
            height BLOB NOT NULL,
            txid BLOB NOT NULL,
            output_index BLOB NOT NULL,
            spent_txid BLOB,
            diversifier BLOB,
            note BLOB,
            position BLOB,
            memo BLOB,
            address_id BLOB,
            key_id BLOB
        );

        INSERT INTO notes_v24 (
            id,
            account_id,
            note_type,
            value,
            nullifier,
            commitment,
            spent,
            height,
            txid,
            output_index,
            spent_txid,
            diversifier,
            note,
            position,
            memo,
            address_id,
            key_id
        )
        SELECT
            id,
            account_id,
            note_type,
            value,
            nullifier,
            commitment,
            spent,
            height,
            txid,
            output_index,
            spent_txid,
            diversifier,
            note,
            position,
            memo,
            address_id,
            key_id
        FROM notes;

        DROP TABLE notes;
        ALTER TABLE notes_v24 RENAME TO notes;

        CREATE INDEX IF NOT EXISTS idx_notes_account ON notes(account_id);
        CREATE INDEX IF NOT EXISTS idx_notes_spent ON notes(spent);

        INSERT INTO migration_state (key, value, updated_at)
        VALUES ('v24_drop_legacy_note_witness_columns', 'applied', datetime('now'))
        ON CONFLICT(key) DO UPDATE SET
            value = excluded.value,
            updated_at = excluded.updated_at;

        COMMIT;
        "#,
    );

    if let Err(e) = migration_result {
        let _ = conn.execute_batch("ROLLBACK;");
        return Err(Error::Migration(e.to_string()));
    }

    Ok(())
}

fn migrate_v25(conn: &Connection) -> Result<()> {
    // Internal-test destructive canonicalization:
    // keep wallet metadata + key material, reset chain-derived state and queue/spendability
    // tables to deterministic defaults requiring a full rescan.
    let migration_result = conn.execute_batch(
        r#"
        BEGIN IMMEDIATE;

        CREATE TABLE IF NOT EXISTS migration_state (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL,
            updated_at TEXT NOT NULL
        );

        INSERT INTO migration_state (key, value, updated_at)
        VALUES ('v25_canonical_refactor', 'started', datetime('now'))
        ON CONFLICT(key) DO UPDATE SET
            value = excluded.value,
            updated_at = excluded.updated_at;

        -- Rebuild scan queue to canonical shape.
        DROP TABLE IF EXISTS scan_queue;
        CREATE TABLE scan_queue (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            range_start INTEGER NOT NULL CHECK (range_start > 0),
            range_end INTEGER NOT NULL CHECK (range_end > range_start),
            priority INTEGER NOT NULL,
            status TEXT NOT NULL CHECK (status IN ('pending', 'in_progress', 'done')),
            reason TEXT,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL
        );
        CREATE INDEX IF NOT EXISTS idx_scan_queue_status_priority_start
            ON scan_queue(status, priority DESC, range_start ASC);
        CREATE INDEX IF NOT EXISTS idx_scan_queue_priority_end
            ON scan_queue(priority, range_end);

        -- Rebuild spendability state to canonical shape.
        DROP TABLE IF EXISTS spendability_state;
        CREATE TABLE spendability_state (
            id INTEGER PRIMARY KEY CHECK (id = 1),
            spendable INTEGER NOT NULL DEFAULT 0 CHECK (spendable IN (0,1)),
            rescan_required INTEGER NOT NULL DEFAULT 1 CHECK (rescan_required IN (0,1)),
            target_height INTEGER NOT NULL DEFAULT 0 CHECK (target_height >= 0),
            anchor_height INTEGER NOT NULL DEFAULT 0 CHECK (anchor_height >= 0),
            validated_anchor_height INTEGER NOT NULL DEFAULT 0 CHECK (validated_anchor_height >= 0),
            repair_queued INTEGER NOT NULL DEFAULT 0 CHECK (repair_queued IN (0,1)),
            repair_from_height INTEGER NOT NULL DEFAULT 0 CHECK (repair_from_height >= 0),
            reason_code TEXT NOT NULL DEFAULT 'ERR_RESCAN_REQUIRED',
            updated_at TEXT NOT NULL
        );
        INSERT INTO spendability_state (
            id,
            spendable,
            rescan_required,
            target_height,
            anchor_height,
            validated_anchor_height,
            repair_queued,
            repair_from_height,
            reason_code,
            updated_at
        )
        VALUES (
            1,
            0,
            1,
            0,
            0,
            0,
            0,
            0,
            'ERR_RESCAN_REQUIRED',
            datetime('now')
        );

        -- Reset chain-derived state; wallet metadata / keys are preserved.
        DELETE FROM notes;
        DELETE FROM transactions;
        DELETE FROM memos;
        DELETE FROM unlinked_spend_nullifiers;
        DELETE FROM checkpoints;
        DELETE FROM frontier_snapshots;
        DELETE FROM sync_logs;

        UPDATE sync_state SET
            local_height = 0,
            target_height = 0,
            last_checkpoint_height = 0,
            updated_at = datetime('now')
        WHERE id = 1;

        INSERT INTO migration_state (key, value, updated_at)
        VALUES ('v25_canonical_refactor', 'completed', datetime('now'))
        ON CONFLICT(key) DO UPDATE SET
            value = excluded.value,
            updated_at = excluded.updated_at;

        COMMIT;
        "#,
    );

    if let Err(e) = migration_result {
        let _ = conn.execute_batch("ROLLBACK;");
        return Err(Error::Migration(e.to_string()));
    }

    Ok(())
}

fn migrate_v26(conn: &Connection) -> Result<()> {
    // Canonical spendability migration:
    // - preserve wallet metadata/secrets/settings
    // - rebuild canonical shard scan views
    // - enforce deterministic post-migration spendability gate
    let migration_result = conn.execute_batch(
        r#"
        BEGIN IMMEDIATE;

        CREATE TABLE IF NOT EXISTS migration_state (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL,
            updated_at TEXT NOT NULL
        );

        INSERT INTO migration_state (key, value, updated_at)
        VALUES ('v26_spendability_state', 'started', datetime('now'))
        ON CONFLICT(key) DO UPDATE SET
            value = excluded.value,
            updated_at = excluded.updated_at;

        -- Canonical shard scan views.
        DROP VIEW IF EXISTS v_sapling_shard_unscanned_ranges;
        DROP VIEW IF EXISTS v_sapling_shard_scan_ranges;
        DROP VIEW IF EXISTS v_orchard_shard_unscanned_ranges;
        DROP VIEW IF EXISTS v_orchard_shard_scan_ranges;

        CREATE VIEW v_sapling_shard_scan_ranges AS
        SELECT
            range_start AS block_range_start,
            range_end AS block_range_end,
            range_start AS subtree_start_height,
            (range_end - 1) AS subtree_end_height,
            priority,
            status,
            reason
        FROM scan_queue;

        CREATE VIEW v_sapling_shard_unscanned_ranges AS
        SELECT
            block_range_start,
            block_range_end,
            subtree_start_height,
            subtree_end_height,
            priority,
            status,
            reason
        FROM v_sapling_shard_scan_ranges
        WHERE status IN ('pending', 'in_progress');

        CREATE VIEW v_orchard_shard_scan_ranges AS
        SELECT
            range_start AS block_range_start,
            range_end AS block_range_end,
            range_start AS subtree_start_height,
            (range_end - 1) AS subtree_end_height,
            priority,
            status,
            reason
        FROM scan_queue;

        CREATE VIEW v_orchard_shard_unscanned_ranges AS
        SELECT
            block_range_start,
            block_range_end,
            subtree_start_height,
            subtree_end_height,
            priority,
            status,
            reason
        FROM v_orchard_shard_scan_ranges
        WHERE status IN ('pending', 'in_progress');

        -- Deterministic post-migration gating.
        UPDATE spendability_state SET
            spendable = 0,
            rescan_required = 1,
            target_height = 0,
            anchor_height = 0,
            validated_anchor_height = 0,
            repair_queued = 0,
            repair_from_height = 0,
            reason_code = 'ERR_RESCAN_REQUIRED',
            updated_at = datetime('now')
        WHERE id = 1;

        INSERT INTO migration_state (key, value, updated_at)
        VALUES ('v26_spendability_state', 'completed', datetime('now'))
        ON CONFLICT(key) DO UPDATE SET
            value = excluded.value,
            updated_at = excluded.updated_at;

        COMMIT;
        "#,
    );

    if let Err(e) = migration_result {
        let _ = conn.execute_batch("ROLLBACK;");
        return Err(Error::Migration(e.to_string()));
    }

    Ok(())
}

fn migrate_v27(conn: &Connection) -> Result<()> {
    // Canonical destructive rewrite for internal testing:
    // - preserve wallet metadata/secrets/settings
    // - reset chain-derived state
    // - rebuild queue/spendability/view structures to deterministic defaults
    conn.execute_batch("PRAGMA wal_checkpoint(TRUNCATE);")
        .map_err(|e| Error::Migration(e.to_string()))?;

    let migration_result = conn.execute_batch(
        r#"
        BEGIN IMMEDIATE;

        CREATE TABLE IF NOT EXISTS migration_state (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL,
            updated_at TEXT NOT NULL
        );

        INSERT INTO migration_state (key, value, updated_at)
        VALUES ('v27_canonical_schema_rewrite', 'started', datetime('now'))
        ON CONFLICT(key) DO UPDATE SET
            value = excluded.value,
            updated_at = excluded.updated_at;

        DROP VIEW IF EXISTS v_sapling_shard_unscanned_ranges;
        DROP VIEW IF EXISTS v_sapling_shard_scan_ranges;
        DROP VIEW IF EXISTS v_orchard_shard_unscanned_ranges;
        DROP VIEW IF EXISTS v_orchard_shard_scan_ranges;

        DROP TABLE IF EXISTS sapling_note_shards;
        DROP TABLE IF EXISTS orchard_note_shards;
        CREATE TABLE sapling_note_shards (
            shard_index INTEGER PRIMARY KEY,
            subtree_start_height INTEGER NOT NULL,
            subtree_end_height INTEGER,
            contains_marked INTEGER NOT NULL DEFAULT 1 CHECK (contains_marked IN (0,1))
        );
        CREATE TABLE orchard_note_shards (
            shard_index INTEGER PRIMARY KEY,
            subtree_start_height INTEGER NOT NULL,
            subtree_end_height INTEGER,
            contains_marked INTEGER NOT NULL DEFAULT 1 CHECK (contains_marked IN (0,1))
        );
        CREATE INDEX IF NOT EXISTS idx_sapling_note_shards_height
            ON sapling_note_shards(subtree_start_height, subtree_end_height);
        CREATE INDEX IF NOT EXISTS idx_orchard_note_shards_height
            ON orchard_note_shards(subtree_start_height, subtree_end_height);

        DROP TABLE IF EXISTS scan_queue;
        CREATE TABLE scan_queue (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            range_start INTEGER NOT NULL CHECK (range_start > 0),
            range_end INTEGER NOT NULL CHECK (range_end > range_start),
            priority INTEGER NOT NULL,
            status TEXT NOT NULL CHECK (status IN ('pending', 'in_progress', 'done')),
            reason TEXT,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL
        );
        CREATE INDEX IF NOT EXISTS idx_scan_queue_status_priority_start
            ON scan_queue(status, priority DESC, range_start ASC);
        CREATE INDEX IF NOT EXISTS idx_scan_queue_priority_end
            ON scan_queue(priority, range_end);

        DROP TABLE IF EXISTS spendability_state;
        CREATE TABLE spendability_state (
            id INTEGER PRIMARY KEY CHECK (id = 1),
            spendable INTEGER NOT NULL DEFAULT 0 CHECK (spendable IN (0,1)),
            rescan_required INTEGER NOT NULL DEFAULT 1 CHECK (rescan_required IN (0,1)),
            target_height INTEGER NOT NULL DEFAULT 0 CHECK (target_height >= 0),
            anchor_height INTEGER NOT NULL DEFAULT 0 CHECK (anchor_height >= 0),
            validated_anchor_height INTEGER NOT NULL DEFAULT 0 CHECK (validated_anchor_height >= 0),
            repair_queued INTEGER NOT NULL DEFAULT 0 CHECK (repair_queued IN (0,1)),
            repair_from_height INTEGER NOT NULL DEFAULT 0 CHECK (repair_from_height >= 0),
            reason_code TEXT NOT NULL DEFAULT 'ERR_RESCAN_REQUIRED',
            updated_at TEXT NOT NULL
        );
        INSERT INTO spendability_state (
            id,
            spendable,
            rescan_required,
            target_height,
            anchor_height,
            validated_anchor_height,
            repair_queued,
            repair_from_height,
            reason_code,
            updated_at
        )
        VALUES (
            1,
            0,
            1,
            0,
            0,
            0,
            0,
            0,
            'ERR_RESCAN_REQUIRED',
            datetime('now')
        );

        CREATE VIEW v_sapling_shard_scan_ranges AS
        SELECT
            shard.shard_index,
            (shard.shard_index << 16) AS start_position,
            ((shard.shard_index + 1) << 16) AS end_position_exclusive,
            shard.subtree_start_height,
            shard.subtree_end_height,
            shard.contains_marked,
            scan_queue.range_start AS block_range_start,
            scan_queue.range_end AS block_range_end,
            scan_queue.priority,
            scan_queue.status,
            scan_queue.reason
        FROM sapling_note_shards shard
        INNER JOIN scan_queue
            ON shard.subtree_start_height < scan_queue.range_end
           AND (
                scan_queue.range_start <= shard.subtree_end_height
                OR shard.subtree_end_height IS NULL
           );

        CREATE VIEW v_sapling_shard_unscanned_ranges AS
        WITH wallet_birthday AS (SELECT MIN(birthday_height) AS height FROM account_keys)
        SELECT
            shard_index,
            start_position,
            end_position_exclusive,
            block_range_start,
            block_range_end,
            subtree_start_height,
            subtree_end_height,
            contains_marked,
            priority,
            status,
            reason
        FROM v_sapling_shard_scan_ranges
        INNER JOIN wallet_birthday
        WHERE status IN ('pending', 'in_progress')
          AND block_range_end > wallet_birthday.height;

        CREATE VIEW v_orchard_shard_scan_ranges AS
        SELECT
            shard.shard_index,
            (shard.shard_index << 16) AS start_position,
            ((shard.shard_index + 1) << 16) AS end_position_exclusive,
            shard.subtree_start_height,
            shard.subtree_end_height,
            shard.contains_marked,
            scan_queue.range_start AS block_range_start,
            scan_queue.range_end AS block_range_end,
            scan_queue.priority,
            scan_queue.status,
            scan_queue.reason
        FROM orchard_note_shards shard
        INNER JOIN scan_queue
            ON shard.subtree_start_height < scan_queue.range_end
           AND (
                scan_queue.range_start <= shard.subtree_end_height
                OR shard.subtree_end_height IS NULL
           );

        CREATE VIEW v_orchard_shard_unscanned_ranges AS
        WITH wallet_birthday AS (SELECT MIN(birthday_height) AS height FROM account_keys)
        SELECT
            shard_index,
            start_position,
            end_position_exclusive,
            block_range_start,
            block_range_end,
            subtree_start_height,
            subtree_end_height,
            contains_marked,
            priority,
            status,
            reason
        FROM v_orchard_shard_scan_ranges
        INNER JOIN wallet_birthday
        WHERE status IN ('pending', 'in_progress')
          AND block_range_end > wallet_birthday.height;

        -- Reset chain-derived state; wallet metadata/key material remain intact.
        DELETE FROM notes;
        DELETE FROM transactions;
        DELETE FROM memos;
        DELETE FROM unlinked_spend_nullifiers;
        DELETE FROM checkpoints;
        DELETE FROM frontier_snapshots;
        DELETE FROM sync_logs;
        DELETE FROM sapling_note_shards;
        DELETE FROM orchard_note_shards;

        UPDATE sync_state SET
            local_height = 0,
            target_height = 0,
            last_checkpoint_height = 0,
            updated_at = datetime('now')
        WHERE id = 1;

        INSERT INTO migration_state (key, value, updated_at)
        VALUES ('v27_canonical_schema_rewrite', 'completed', datetime('now'))
        ON CONFLICT(key) DO UPDATE SET
            value = excluded.value,
            updated_at = excluded.updated_at;

        COMMIT;
        "#,
    );

    if let Err(e) = migration_result {
        let _ = conn.execute_batch("ROLLBACK;");
        return Err(Error::Migration(e.to_string()));
    }

    Ok(())
}

fn migrate_v28(conn: &Connection) -> Result<()> {
    let migration_result = conn.execute_batch(
        r#"
        BEGIN IMMEDIATE;

        INSERT INTO migration_state (key, value, updated_at)
        VALUES ('v28_position_shard_views', 'started', datetime('now'))
        ON CONFLICT(key) DO UPDATE SET
            value = excluded.value,
            updated_at = excluded.updated_at;

        DROP VIEW IF EXISTS v_sapling_shard_unscanned_ranges;
        DROP VIEW IF EXISTS v_sapling_shard_scan_ranges;
        DROP VIEW IF EXISTS v_orchard_shard_unscanned_ranges;
        DROP VIEW IF EXISTS v_orchard_shard_scan_ranges;

        DROP TABLE IF EXISTS sapling_note_shards;
        DROP TABLE IF EXISTS orchard_note_shards;
        CREATE TABLE sapling_note_shards (
            shard_index INTEGER PRIMARY KEY,
            start_position INTEGER NOT NULL CHECK (start_position >= 0),
            end_position_exclusive INTEGER NOT NULL CHECK (end_position_exclusive > start_position),
            subtree_start_height INTEGER NOT NULL,
            subtree_end_height INTEGER,
            contains_marked INTEGER NOT NULL DEFAULT 1 CHECK (contains_marked IN (0,1))
        );
        CREATE TABLE orchard_note_shards (
            shard_index INTEGER PRIMARY KEY,
            start_position INTEGER NOT NULL CHECK (start_position >= 0),
            end_position_exclusive INTEGER NOT NULL CHECK (end_position_exclusive > start_position),
            subtree_start_height INTEGER NOT NULL,
            subtree_end_height INTEGER,
            contains_marked INTEGER NOT NULL DEFAULT 1 CHECK (contains_marked IN (0,1))
        );
        CREATE INDEX IF NOT EXISTS idx_sapling_note_shards_position
            ON sapling_note_shards(start_position, end_position_exclusive);
        CREATE INDEX IF NOT EXISTS idx_orchard_note_shards_position
            ON orchard_note_shards(start_position, end_position_exclusive);
        CREATE INDEX IF NOT EXISTS idx_sapling_note_shards_height
            ON sapling_note_shards(subtree_start_height, subtree_end_height);
        CREATE INDEX IF NOT EXISTS idx_orchard_note_shards_height
            ON orchard_note_shards(subtree_start_height, subtree_end_height);

        DROP TABLE IF EXISTS scan_queue;
        CREATE TABLE scan_queue (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            range_start INTEGER NOT NULL CHECK (range_start > 0),
            range_end INTEGER NOT NULL CHECK (range_end > range_start),
            priority INTEGER NOT NULL,
            status TEXT NOT NULL CHECK (status IN ('pending', 'in_progress', 'done')),
            reason TEXT,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL
        );
        CREATE INDEX IF NOT EXISTS idx_scan_queue_status_priority_start
            ON scan_queue(status, priority DESC, range_start ASC);
        CREATE INDEX IF NOT EXISTS idx_scan_queue_priority_end
            ON scan_queue(priority, range_end);

        DROP TABLE IF EXISTS spendability_state;
        CREATE TABLE spendability_state (
            id INTEGER PRIMARY KEY CHECK (id = 1),
            spendable INTEGER NOT NULL DEFAULT 0 CHECK (spendable IN (0,1)),
            rescan_required INTEGER NOT NULL DEFAULT 1 CHECK (rescan_required IN (0,1)),
            target_height INTEGER NOT NULL DEFAULT 0 CHECK (target_height >= 0),
            anchor_height INTEGER NOT NULL DEFAULT 0 CHECK (anchor_height >= 0),
            validated_anchor_height INTEGER NOT NULL DEFAULT 0 CHECK (validated_anchor_height >= 0),
            repair_queued INTEGER NOT NULL DEFAULT 0 CHECK (repair_queued IN (0,1)),
            repair_from_height INTEGER NOT NULL DEFAULT 0 CHECK (repair_from_height >= 0),
            reason_code TEXT NOT NULL DEFAULT 'ERR_RESCAN_REQUIRED',
            updated_at TEXT NOT NULL
        );
        INSERT INTO spendability_state (
            id,
            spendable,
            rescan_required,
            target_height,
            anchor_height,
            validated_anchor_height,
            repair_queued,
            repair_from_height,
            reason_code,
            updated_at
        )
        VALUES (
            1,
            0,
            1,
            0,
            0,
            0,
            0,
            0,
            'ERR_RESCAN_REQUIRED',
            datetime('now')
        );

        CREATE VIEW v_sapling_shard_scan_ranges AS
        SELECT
            shard.shard_index,
            shard.start_position,
            shard.end_position_exclusive,
            shard.subtree_start_height,
            shard.subtree_end_height,
            shard.contains_marked,
            scan_queue.range_start AS block_range_start,
            scan_queue.range_end AS block_range_end,
            scan_queue.priority,
            scan_queue.status,
            scan_queue.reason
        FROM sapling_note_shards shard
        INNER JOIN scan_queue
            ON shard.subtree_start_height < scan_queue.range_end
           AND (
                scan_queue.range_start <= shard.subtree_end_height
                OR shard.subtree_end_height IS NULL
           );

        CREATE VIEW v_sapling_shard_unscanned_ranges AS
        WITH wallet_birthday AS (
            SELECT IFNULL(MIN(birthday_height), 0) AS height FROM account_keys
        )
        SELECT
            shard_index,
            start_position,
            end_position_exclusive,
            block_range_start,
            block_range_end,
            subtree_start_height,
            subtree_end_height,
            contains_marked,
            priority,
            status,
            reason
        FROM v_sapling_shard_scan_ranges
        INNER JOIN wallet_birthday
        WHERE status IN ('pending', 'in_progress')
          AND block_range_end > wallet_birthday.height;

        CREATE VIEW v_orchard_shard_scan_ranges AS
        SELECT
            shard.shard_index,
            shard.start_position,
            shard.end_position_exclusive,
            shard.subtree_start_height,
            shard.subtree_end_height,
            shard.contains_marked,
            scan_queue.range_start AS block_range_start,
            scan_queue.range_end AS block_range_end,
            scan_queue.priority,
            scan_queue.status,
            scan_queue.reason
        FROM orchard_note_shards shard
        INNER JOIN scan_queue
            ON shard.subtree_start_height < scan_queue.range_end
           AND (
                scan_queue.range_start <= shard.subtree_end_height
                OR shard.subtree_end_height IS NULL
           );

        CREATE VIEW v_orchard_shard_unscanned_ranges AS
        WITH wallet_birthday AS (
            SELECT IFNULL(MIN(birthday_height), 0) AS height FROM account_keys
        )
        SELECT
            shard_index,
            start_position,
            end_position_exclusive,
            block_range_start,
            block_range_end,
            subtree_start_height,
            subtree_end_height,
            contains_marked,
            priority,
            status,
            reason
        FROM v_orchard_shard_scan_ranges
        INNER JOIN wallet_birthday
        WHERE status IN ('pending', 'in_progress')
          AND block_range_end > wallet_birthday.height;

        -- Reset chain-derived state; wallet metadata/key material remain intact.
        DELETE FROM notes;
        DELETE FROM transactions;
        DELETE FROM memos;
        DELETE FROM unlinked_spend_nullifiers;
        DELETE FROM checkpoints;
        DELETE FROM frontier_snapshots;
        DELETE FROM sync_logs;
        DELETE FROM sapling_note_shards;
        DELETE FROM orchard_note_shards;

        UPDATE sync_state SET
            local_height = 0,
            target_height = 0,
            last_checkpoint_height = 0,
            updated_at = datetime('now')
        WHERE id = 1;

        INSERT INTO migration_state (key, value, updated_at)
        VALUES ('v28_position_shard_views', 'completed', datetime('now'))
        ON CONFLICT(key) DO UPDATE SET
            value = excluded.value,
            updated_at = excluded.updated_at;

        COMMIT;
        "#,
    );

    if let Err(e) = migration_result {
        let _ = conn.execute_batch("ROLLBACK;");
        return Err(Error::Migration(e.to_string()));
    }

    Ok(())
}

fn migrate_v29(conn: &Connection) -> Result<()> {
    let migration_result = conn.execute_batch(
        r#"
        BEGIN IMMEDIATE;

        INSERT INTO migration_state (key, value, updated_at)
        VALUES ('v29_shardtree_store_tables', 'started', datetime('now'))
        ON CONFLICT(key) DO UPDATE SET
            value = excluded.value,
            updated_at = excluded.updated_at;

        -- Canonical shardtree persistence (Sapling + Orchard), aligned with
        -- SqliteShardStore table naming conventions.
        CREATE TABLE IF NOT EXISTS sapling_tree_cap (
            cap_id INTEGER PRIMARY KEY,
            cap_data BLOB NOT NULL
        );
        CREATE TABLE IF NOT EXISTS sapling_tree_checkpoint_marks_removed (
            checkpoint_id INTEGER NOT NULL,
            mark_removed_position INTEGER NOT NULL,
            CONSTRAINT sapling_mark_removed_unique UNIQUE (checkpoint_id, mark_removed_position)
        );
        CREATE TABLE IF NOT EXISTS sapling_tree_checkpoints (
            checkpoint_id INTEGER PRIMARY KEY,
            position INTEGER
        );
        CREATE TABLE IF NOT EXISTS sapling_tree_shards (
            shard_index INTEGER PRIMARY KEY,
            subtree_end_height INTEGER,
            root_hash BLOB,
            shard_data BLOB,
            contains_marked INTEGER,
            CONSTRAINT sapling_root_unique UNIQUE (root_hash)
        );
        CREATE INDEX IF NOT EXISTS idx_sapling_tree_shards_subtree_end_height
            ON sapling_tree_shards(subtree_end_height);

        CREATE TABLE IF NOT EXISTS orchard_tree_cap (
            cap_id INTEGER PRIMARY KEY,
            cap_data BLOB NOT NULL
        );
        CREATE TABLE IF NOT EXISTS orchard_tree_checkpoint_marks_removed (
            checkpoint_id INTEGER NOT NULL,
            mark_removed_position INTEGER NOT NULL,
            CONSTRAINT orchard_mark_removed_unique UNIQUE (checkpoint_id, mark_removed_position)
        );
        CREATE TABLE IF NOT EXISTS orchard_tree_checkpoints (
            checkpoint_id INTEGER PRIMARY KEY,
            position INTEGER
        );
        CREATE TABLE IF NOT EXISTS orchard_tree_shards (
            shard_index INTEGER PRIMARY KEY,
            subtree_end_height INTEGER,
            root_hash BLOB,
            shard_data BLOB,
            contains_marked INTEGER,
            CONSTRAINT orchard_root_unique UNIQUE (root_hash)
        );
        CREATE INDEX IF NOT EXISTS idx_orchard_tree_shards_subtree_end_height
            ON orchard_tree_shards(subtree_end_height);

        -- Start from deterministic empty tree-store state.
        DELETE FROM sapling_tree_cap;
        DELETE FROM sapling_tree_checkpoint_marks_removed;
        DELETE FROM sapling_tree_checkpoints;
        DELETE FROM sapling_tree_shards;
        DELETE FROM orchard_tree_cap;
        DELETE FROM orchard_tree_checkpoint_marks_removed;
        DELETE FROM orchard_tree_checkpoints;
        DELETE FROM orchard_tree_shards;

        -- Require rescan so shardtree state is rebuilt from canonical compact blocks.
        UPDATE spendability_state
        SET
            spendable = 0,
            rescan_required = 1,
            target_height = 0,
            anchor_height = 0,
            validated_anchor_height = 0,
            repair_queued = 0,
            repair_from_height = 0,
            reason_code = 'ERR_RESCAN_REQUIRED',
            updated_at = datetime('now')
        WHERE id = 1;

        UPDATE sync_state SET
            local_height = 0,
            target_height = 0,
            last_checkpoint_height = 0,
            updated_at = datetime('now')
        WHERE id = 1;

        INSERT INTO migration_state (key, value, updated_at)
        VALUES ('v29_shardtree_store_tables', 'completed', datetime('now'))
        ON CONFLICT(key) DO UPDATE SET
            value = excluded.value,
            updated_at = excluded.updated_at;

        COMMIT;
        "#,
    );

    if let Err(e) = migration_result {
        let _ = conn.execute_batch("ROLLBACK;");
        return Err(Error::Migration(e.to_string()));
    }

    Ok(())
}

#[cfg(test)]
mod concurrent_open_tests {
    use super::*;
    #[test]
    fn simultaneous_wallet_opens_do_not_replay_legacy_witness_migrations() {
        use std::sync::{Arc, Barrier};
        use std::time::Duration;
        let directory = tempfile::tempdir().unwrap();
        let path = directory.path().join("legacy-wallet.db");
        {
            let conn = Connection::open(&path).unwrap();
            migrate_v1(&conn).unwrap();
            migrate_v2(&conn).unwrap();
            migrate_v3(&conn).unwrap();
            migrate_v4(&conn).unwrap();
            migrate_v5(&conn).unwrap();
            migrate_v6(&conn).unwrap();
            migrate_v7(&conn).unwrap();
            migrate_v8(&conn).unwrap();
            migrate_v9(&conn).unwrap();
            migrate_v10(&conn).unwrap();
            migrate_v11(&conn).unwrap();
            migrate_v12(&conn).unwrap();
            migrate_v13(&conn).unwrap();
            migrate_v14(&conn).unwrap();
            migrate_v15(&conn).unwrap();
            migrate_v16(&conn).unwrap();
            migrate_v17(&conn).unwrap();
            migrate_v18(&conn).unwrap();
            migrate_v19(&conn).unwrap();
            migrate_v20(&conn).unwrap();
            migrate_v21(&conn).unwrap();
            migrate_v22(&conn).unwrap();
            set_schema_version(&conn, 22).unwrap();
            conn.execute(
                "INSERT INTO accounts (id, name, created_at) VALUES (901, 'preserved-wallet', 1)",
                [],
            )
            .unwrap();
            conn.execute(
                "INSERT INTO address_book (wallet_id, address, label, created_at, updated_at)
                 VALUES ('wallet-a', 'fixture-address', 'Preserved contact', '2026-09-10', '2026-09-10')",
                [],
            ).unwrap();
        }
        let barrier = Arc::new(Barrier::new(4));
        let workers: Vec<_> = (0..4)
            .map(|_| {
                let path = path.clone();
                let barrier = barrier.clone();
                std::thread::spawn(move || {
                    let conn = Connection::open(path).unwrap();
                    conn.busy_timeout(Duration::from_secs(10)).unwrap();
                    barrier.wait();
                    run_migrations(&conn)
                })
            })
            .collect();
        for worker in workers {
            worker.join().unwrap().unwrap();
        }
        let conn = Connection::open(path).unwrap();
        let name: String = conn
            .query_row("SELECT name FROM accounts WHERE id = 901", [], |row| {
                row.get(0)
            })
            .unwrap();
        assert_eq!(name, "preserved-wallet");
        let contact: String = conn
            .query_row(
                "SELECT label FROM address_book WHERE wallet_id = 'wallet-a'",
                [],
                |row| row.get(0),
            )
            .unwrap();
        assert_eq!(contact, "Preserved contact");
        run_migrations(&conn).unwrap();
    }
}

#[cfg(test)]
mod donation_contact_upgrade_tests {
    use super::*;
    use crate::address_book::{AddressBookEntry, AddressBookStorage, ColorTag};
    use crate::{Database, EncryptionAlgorithm, EncryptionKey, MasterKey};

    const OLD_DEV_FUND: &str =
        "zs15v92wrnvuwlrdvsm88prkhazhthkeu3p4ts09jw73mnedlrxm7xydxwc2um4l28qan7n5ln95jk";
    const IRONWOOD_DEV_FUND: &str =
        "pirate198r8udsqm0dw6wh8skxzwj6qa0n98cyl7x96s3ql4ap8aawrcvxrghh5a0mfr7na9022svflelf";

    fn v42_address_book() -> Connection {
        let conn = Connection::open_in_memory().unwrap();
        AddressBookStorage::create_table(&conn).unwrap();
        conn.execute_batch(
            "CREATE TABLE address_book_defaults (wallet_id TEXT PRIMARY KEY NOT NULL);
             CREATE TABLE scan_queue (
                id INTEGER PRIMARY KEY, range_start INTEGER, range_end INTEGER,
                priority INTEGER, status TEXT, reason TEXT, created_at TEXT, updated_at TEXT
             );
             CREATE TABLE sync_state (id INTEGER PRIMARY KEY);
             CREATE TABLE seed_derived_account_keys (
                 key_id INTEGER PRIMARY KEY, account_id INTEGER NOT NULL,
                 derivation_index INTEGER NOT NULL, is_discovery_candidate INTEGER NOT NULL
             );",
        )
        .unwrap();
        set_schema_version(&conn, 42).unwrap();
        conn
    }

    fn saved_contact(conn: &Connection, entry: AddressBookEntry) -> AddressBookEntry {
        let id = AddressBookStorage::insert(conn, &entry).unwrap();
        AddressBookStorage::get_by_id(conn, &entry.wallet_id, id)
            .unwrap()
            .unwrap()
    }

    fn seed_v42_defaults(conn: &Connection, wallet_id: &str) -> AddressBookEntry {
        conn.execute(
            "INSERT INTO address_book_defaults(wallet_id) VALUES (?1)",
            [wallet_id],
        )
        .unwrap();
        saved_contact(
            conn,
            AddressBookEntry::new(
                wallet_id.into(),
                LEGACY_GENERAL_FUND_ADDRESS.into(),
                "Pirate Chain's General Donation Fund".into(),
            )
            .with_notes("The official address for the Pirate Chain general fund".into())
            .with_color_tag(ColorTag::Yellow)
            .with_favorite(true),
        );
        saved_contact(
            conn,
            AddressBookEntry::new(
                wallet_id.into(),
                OLD_DEV_FUND.into(),
                "Pirate Chain's Development Donation Fund".into(),
            )
            .with_notes("The official address for the Pirate Chain development fund".into())
            .with_color_tag(ColorTag::Yellow)
            .with_favorite(true),
        )
    }

    fn assert_same_contact(actual: &AddressBookEntry, expected: &AddressBookEntry) {
        assert_eq!(actual.id, expected.id);
        assert_eq!(actual.wallet_id, expected.wallet_id);
        assert_eq!(actual.address, expected.address);
        assert_eq!(actual.label, expected.label);
        assert_eq!(actual.notes, expected.notes);
        assert_eq!(actual.color_tag, expected.color_tag);
        assert_eq!(actual.is_favorite, expected.is_favorite);
        assert_eq!(actual.created_at, expected.created_at);
        assert_eq!(actual.updated_at, expected.updated_at);
        assert_eq!(actual.last_used_at, expected.last_used_at);
        assert_eq!(actual.use_count, expected.use_count);
    }

    #[test]
    fn v46_rotates_the_saved_general_fund_when_reopening_an_encrypted_book() {
        let temp = tempfile::tempdir().unwrap();
        let path = temp.path().join("address-book.db");
        let key = EncryptionKey::from_passphrase("test-passphrase", &[0; 16]).unwrap();
        let master_key = MasterKey::generate(EncryptionAlgorithm::ChaCha20Poly1305);
        let db = Database::open(&path, &key, master_key.clone()).unwrap();
        db.conn()
            .execute("DELETE FROM schema_version WHERE version > 45", [])
            .unwrap();
        assert_eq!(get_schema_version(db.conn()).unwrap(), 45);

        let mut original = saved_contact(
            db.conn(),
            AddressBookEntry::new(
                "shared".into(),
                LEGACY_GENERAL_FUND_ADDRESS.into(),
                "My General Fund contact".into(),
            )
            .with_notes("Keep my notes".into())
            .with_color_tag(ColorTag::Blue),
        );
        // An already saved replacement in a legacy wallet keeps its details.
        let replacement = saved_contact(
            db.conn(),
            AddressBookEntry::new(
                "legacy".into(),
                GENERAL_FUND_IRONWOOD_ADDRESS.into(),
                "Saved Ironwood address".into(),
            ),
        );
        saved_contact(
            db.conn(),
            AddressBookEntry::new(
                "legacy".into(),
                LEGACY_GENERAL_FUND_ADDRESS.into(),
                "Old General Fund contact".into(),
            ),
        );
        let development = saved_contact(
            db.conn(),
            AddressBookEntry::new(
                "legacy".into(),
                IRONWOOD_DEV_FUND.into(),
                "Development Fund contact".into(),
            ),
        );
        drop(db);

        let db = Database::open(&path, &key, master_key.clone()).unwrap();
        let migrated = AddressBookStorage::get_by_id(db.conn(), "shared", original.id)
            .unwrap()
            .unwrap();
        original.address = GENERAL_FUND_IRONWOOD_ADDRESS.into();
        original.updated_at.clone_from(&migrated.updated_at);
        assert_same_contact(&migrated, &original);
        assert!(
            !AddressBookStorage::exists(db.conn(), "legacy", LEGACY_GENERAL_FUND_ADDRESS).unwrap()
        );
        assert_same_contact(
            &AddressBookStorage::get_by_id(db.conn(), "legacy", replacement.id)
                .unwrap()
                .unwrap(),
            &replacement,
        );
        assert_same_contact(
            &AddressBookStorage::get_by_id(db.conn(), "legacy", development.id)
                .unwrap()
                .unwrap(),
            &development,
        );
        assert_eq!(get_schema_version(db.conn()).unwrap(), SCHEMA_VERSION);
        drop(db);

        let db = Database::open(&path, &key, master_key).unwrap();
        assert_same_contact(
            &AddressBookStorage::get_by_id(db.conn(), "shared", original.id)
                .unwrap()
                .unwrap(),
            &migrated,
        );
    }

    #[test]
    fn v43_rotates_existing_dev_fund_without_losing_contact_metadata() {
        let conn = v42_address_book();
        let mut dev = seed_v42_defaults(&conn, "wallet-a");
        conn.execute(
            "UPDATE address_book SET label = 'My development donation',
                notes = 'My saved donation note', color_tag = 5, is_favorite = 0,
                created_at = '2024-01-02T03:04:05+00:00',
                updated_at = '2024-01-03T03:04:05+00:00',
                last_used_at = '2025-02-03T04:05:06+00:00', use_count = 17
             WHERE id = ?1",
            [dev.id],
        )
        .unwrap();
        dev = AddressBookStorage::get_by_id(&conn, "wallet-a", dev.id)
            .unwrap()
            .unwrap();
        run_migrations(&conn).unwrap();

        let migrated = AddressBookStorage::get_by_id(&conn, "wallet-a", dev.id)
            .unwrap()
            .unwrap();
        assert_ne!(migrated.updated_at, dev.updated_at);
        assert!(time::OffsetDateTime::parse(
            &migrated.updated_at,
            &time::format_description::well_known::Rfc3339
        )
        .is_ok());
        dev.address = IRONWOOD_DEV_FUND.into();
        dev.updated_at = migrated.updated_at.clone();
        assert_same_contact(&migrated, &dev);
        assert!(!AddressBookStorage::exists(&conn, "wallet-a", OLD_DEV_FUND).unwrap());
        assert_eq!(AddressBookStorage::count(&conn, "wallet-a").unwrap(), 2);
        assert!(
            AddressBookStorage::exists(&conn, "wallet-a", GENERAL_FUND_IRONWOOD_ADDRESS).unwrap()
        );
        assert_eq!(get_schema_version(&conn).unwrap(), SCHEMA_VERSION);
    }

    #[test]
    fn v43_rotates_every_wallet_and_legacy_namespace_independently() {
        let conn = v42_address_book();
        for wallet_id in ["wallet-a", "wallet-b", "legacy"] {
            seed_v42_defaults(&conn, wallet_id);
        }
        let already_new = saved_contact(
            &conn,
            AddressBookEntry::new(
                "new-address-only".into(),
                IRONWOOD_DEV_FUND.into(),
                "My existing Ironwood contact".into(),
            ),
        );

        run_migrations(&conn).unwrap();

        for wallet_id in ["wallet-a", "wallet-b", "legacy"] {
            assert!(AddressBookStorage::exists(&conn, wallet_id, IRONWOOD_DEV_FUND).unwrap());
            assert!(!AddressBookStorage::exists(&conn, wallet_id, OLD_DEV_FUND).unwrap());
            assert_eq!(AddressBookStorage::count(&conn, wallet_id).unwrap(), 2);
        }
        assert_same_contact(
            &AddressBookStorage::get_by_id(&conn, "new-address-only", already_new.id)
                .unwrap()
                .unwrap(),
            &already_new,
        );
    }

    #[test]
    fn v43_does_not_recreate_a_deleted_default_dev_contact() {
        let conn = v42_address_book();
        let dev = seed_v42_defaults(&conn, "wallet-a");
        AddressBookStorage::delete(&conn, "wallet-a", dev.id).unwrap();

        run_migrations(&conn).unwrap();
        AddressBookStorage::ensure_default_contacts(&conn, "wallet-a").unwrap();
        run_migrations(&conn).unwrap();
        AddressBookStorage::ensure_default_contacts(&conn, "wallet-a").unwrap();

        assert!(!AddressBookStorage::exists(&conn, "wallet-a", OLD_DEV_FUND).unwrap());
        assert!(!AddressBookStorage::exists(&conn, "wallet-a", IRONWOOD_DEV_FUND).unwrap());
        assert_eq!(AddressBookStorage::count(&conn, "wallet-a").unwrap(), 1);
    }

    #[test]
    fn v43_keeps_a_preexisting_ironwood_contact_when_retiring_the_duplicate() {
        let conn = v42_address_book();
        let obsolete = seed_v42_defaults(&conn, "wallet-a");
        let mut existing = AddressBookEntry::new(
            "wallet-a".into(),
            IRONWOOD_DEV_FUND.into(),
            "Already saved development address".into(),
        )
        .with_notes("Preserve my Ironwood contact's notes".into())
        .with_color_tag(ColorTag::Purple);
        existing.created_at = "2025-01-02T03:04:05+00:00".into();
        existing.updated_at = "2025-01-03T03:04:05+00:00".into();
        existing.last_used_at = Some("2025-06-07T08:09:10+00:00".into());
        existing.use_count = 29;
        let existing = saved_contact(&conn, existing);

        run_migrations(&conn).unwrap();

        assert!(!AddressBookStorage::exists(&conn, "wallet-a", OLD_DEV_FUND).unwrap());
        assert!(
            AddressBookStorage::get_by_id(&conn, "wallet-a", obsolete.id)
                .unwrap()
                .is_none()
        );
        assert_same_contact(
            &AddressBookStorage::get_by_id(&conn, "wallet-a", existing.id)
                .unwrap()
                .unwrap(),
            &existing,
        );
        assert_eq!(AddressBookStorage::count(&conn, "wallet-a").unwrap(), 2);
    }

    #[test]
    fn v43_does_not_rewrite_a_legacy_address_deliberately_saved_after_upgrade() {
        let conn = v42_address_book();
        let original = seed_v42_defaults(&conn, "wallet-a");
        run_migrations(&conn).unwrap();
        let migrated = AddressBookStorage::get_by_id(&conn, "wallet-a", original.id)
            .unwrap()
            .unwrap();
        let archived = saved_contact(
            &conn,
            AddressBookEntry::new(
                "wallet-a".into(),
                OLD_DEV_FUND.into(),
                "Archived Sapling donation address".into(),
            )
            .with_notes("Added deliberately after the upgrade".into()),
        );

        run_migrations(&conn).unwrap();
        AddressBookStorage::ensure_default_contacts(&conn, "wallet-a").unwrap();

        assert_same_contact(
            &AddressBookStorage::get_by_id(&conn, "wallet-a", original.id)
                .unwrap()
                .unwrap(),
            &migrated,
        );
        assert_same_contact(
            &AddressBookStorage::get_by_id(&conn, "wallet-a", archived.id)
                .unwrap()
                .unwrap(),
            &archived,
        );
        assert_eq!(AddressBookStorage::count(&conn, "wallet-a").unwrap(), 3);
    }
}
