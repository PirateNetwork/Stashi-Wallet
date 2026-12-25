//! One-time reconciliation of wallets that could have lost mined spend links.

use super::*;

/// Last block of the next range, walking backwards from a verified scan tip.
#[derive(Clone, Debug, Eq, PartialEq, serde::Serialize, serde::Deserialize)]
pub struct SpendCursor {
    tip_hash: Vec<u8>,
    /// Inclusive block height.
    pub height: u64,
    /// Expected block hash in compact block byte order.
    pub hash: Vec<u8>,
}

/// A transaction that consumed a wallet nullifier in a checked range.
pub struct HistoricalSpend {
    /// Transaction identifier in compact block byte order.
    pub txid: [u8; 32],
    /// Inclusive block height.
    pub height: u64,
    /// Block timestamp in seconds since the Unix epoch.
    pub time: u32,
    /// Fee in arrrtoshis, or zero when omitted by the server.
    pub fee: u32,
}

impl Repository<'_> {
    fn spend_cursor_key(account: i64) -> String {
        format!("historical_spends_v1_{account}")
    }

    fn save_spend_cursor(&self, account: i64, cursor: Option<&SpendCursor>) -> Result<()> {
        let value = serde_json::to_string(&cursor).map_err(|e| Error::Storage(e.to_string()))?;
        self.db.conn().execute(
            "INSERT INTO migration_state (key, value, updated_at) VALUES (?1, ?2, ?3)
             ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at",
            params![Self::spend_cursor_key(account), value, crate::now_rfc3339()],
        )?;
        Ok(())
    }

    fn stable_spend_tip(&self, tip: u64) -> Result<Option<Vec<u8>>> {
        let sync = SyncStateStorage::new(&self.db);
        let state = sync.load_sync_state()?;
        let queue = crate::ScanQueueStorage::new(&self.db);
        if state.scan_writes_pending
            || state.local_height != tip
            || state.last_checkpoint_height != tip
            || queue.repair_is_blocked()?
            || queue.next_found_note_range()?.is_some()
            || crate::SpendabilityStateStorage::new(&self.db)
                .load_state()?
                .rescan_required
        {
            return Ok(None);
        }
        Ok(sync.load_chain_block(tip)?.map(|b| b.hash))
    }

    /// Absence of a row means an unchecked wallet. JSON null records completion.
    /// A wallet with no notes before its first scan needs no separate pass.
    pub fn begin_spend_check(
        &self,
        account: i64,
        verified_tip: Option<u64>,
    ) -> Result<Option<SpendCursor>> {
        let tx = self.db.unchecked_immediate_transaction()?;
        let saved: Option<String> = tx
            .query_row(
                "SELECT value FROM migration_state WHERE key = ?1",
                [Self::spend_cursor_key(account)],
                |row| row.get(0),
            )
            .optional()?;
        let prior = match saved {
            Some(value) => match serde_json::from_str::<Option<SpendCursor>>(&value)
                .map_err(|e| Error::Storage(e.to_string()))?
            {
                None => return Ok(None),
                Some(cursor) => Some(cursor),
            },
            None => None,
        };
        if !tx.query_row("SELECT EXISTS (SELECT 1 FROM notes)", [], |row| {
            row.get::<_, bool>(0)
        })? {
            self.save_spend_cursor(account, None)?;
            tx.commit()?;
            return Ok(None);
        }
        let Some(tip) = verified_tip else {
            return Ok(None);
        };
        let Some(hash) = self.stable_spend_tip(tip)? else {
            return Ok(None);
        };
        if hash.len() != 32 {
            return Err(Error::Storage("Invalid historical spend anchor".into()));
        }
        let cursor = prior
            .filter(|c| c.tip_hash == hash && c.height <= tip && c.height > 0 && c.hash.len() == 32)
            .unwrap_or_else(|| SpendCursor {
                tip_hash: hash.clone(),
                height: tip,
                hash,
            });
        crate::SpendabilityStateStorage::new(&self.db).mark_sync_interrupted()?;
        self.save_spend_cursor(account, Some(&cursor))?;
        tx.commit()?;
        Ok(Some(cursor))
    }

    /// Recheck note ownership and reservations under the same write lock as
    /// the chain boundary. Never carry a row id across a network request.
    pub fn commit_spend_check(
        &self,
        account: i64,
        tip: u64,
        cursor: &SpendCursor,
        next: Option<(u64, Vec<u8>)>,
        matches: &HashMap<TypedNullifier, HistoricalSpend>,
    ) -> Result<Option<SpendCursor>> {
        let tx = self.db.unchecked_immediate_transaction()?;
        let saved: String = tx.query_row(
            "SELECT value FROM migration_state WHERE key = ?1",
            [Self::spend_cursor_key(account)],
            |row| row.get(0),
        )?;
        if self.stable_spend_tip(tip)?.as_ref() != Some(&cursor.tip_hash)
            || serde_json::from_str::<Option<SpendCursor>>(&saved)
                .map_err(|e| Error::Storage(e.to_string()))?
                .as_ref()
                != Some(cursor)
        {
            return Err(Error::Storage(
                "Scan changed during historical spend check".into(),
            ));
        }
        if !matches.is_empty() {
            let mut updates = Vec::new();
            let mut metadata = Vec::new();
            for note in self.get_spend_reconciliation_notes(account)? {
                let (Some(id), Ok(nf)) = (note.id, <[u8; 32]>::try_from(note.nullifier.as_slice()))
                else {
                    continue;
                };
                if let Some(spend) = matches.get(&(note.note_type, nf)) {
                    if note.height <= 0
                        || note.height as u64 >= spend.height
                        || spend.height > cursor.height
                    {
                        return Err(Error::Storage("Invalid historical spend height".into()));
                    }
                    updates.push((id, spend.txid));
                    for txid in [hex::encode(spend.txid), txid_hex_from_bytes(&spend.txid)] {
                        metadata.push((
                            txid,
                            spend.height as i64,
                            i64::from(spend.time),
                            i64::from(spend.fee),
                        ));
                    }
                }
            }
            metadata.sort_unstable();
            metadata.dedup();
            self.apply_spend_updates_in_transaction(&tx, account, &updates, &[], &metadata)?;
        }
        let next = next.map(|(height, hash)| SpendCursor {
            tip_hash: cursor.tip_hash.clone(),
            height,
            hash,
        });
        self.save_spend_cursor(account, next.as_ref())?;
        tx.commit()?;
        Ok(next)
    }
}
