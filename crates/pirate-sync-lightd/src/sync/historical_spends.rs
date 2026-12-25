//! Walk compact spend data backwards without rewinding either commitment tree.

use super::*;
use pirate_storage_sqlite::repository::{HistoricalSpend, SpendCursor};

const RANGE_BLOCKS: u64 = 2048;
const CHUNK_BYTES: u64 = 4 * 1024 * 1024;

// A range can arrive in many bounded chunks. Retain only wallet matches
// until the last block connects to the already checked suffix.
pub(super) struct SpendRange {
    next: u64,
    parent: Option<Vec<u8>>,
    last: Option<Vec<u8>>,
    pub(super) matches: HashMap<TypedNullifier, HistoricalSpend>,
}

impl SpendRange {
    fn new(start: u64) -> Self {
        Self {
            next: start,
            parent: None,
            last: None,
            matches: HashMap::new(),
        }
    }

    fn append(
        &mut self,
        blocks: &[CompactBlockData],
        inputs: &HashMap<TypedNullifier, u64>,
    ) -> Result<()> {
        let Some(first) = blocks.first() else {
            return Err(Error::Sync("Missing historical blocks".into()));
        };
        let end = self.next + blocks.len() as u64 - 1;
        SyncEngine::validate_compact_block_range(self.next, end, blocks)?;
        if self
            .last
            .as_ref()
            .is_some_and(|hash| hash != &first.prev_hash)
        {
            return Err(Error::Sync("Disconnected historical blocks".into()));
        }
        self.parent.get_or_insert_with(|| first.prev_hash.clone());
        for block in blocks {
            for tx in &block.transactions {
                let spends = tx
                    .spends
                    .iter()
                    .map(|s| (StorageNoteType::Sapling, &s.nf))
                    .chain(
                        tx.actions
                            .iter()
                            .map(|a| (StorageNoteType::Ironwood, &a.nullifier)),
                    );
                for (pool, bytes) in spends {
                    let nf: [u8; 32] = bytes
                        .as_slice()
                        .try_into()
                        .map_err(|_| Error::Sync("Invalid nullifier".into()))?;
                    if let Some(received) = inputs.get(&(pool, nf)) {
                        let spend = HistoricalSpend {
                            txid: tx
                                .hash
                                .as_slice()
                                .try_into()
                                .map_err(|_| Error::Sync("Invalid transaction id".into()))?,
                            height: block.height,
                            time: block.time,
                            fee: tx.fee.unwrap_or_default(),
                        };
                        if *received >= block.height
                            || self.matches.insert((pool, nf), spend).is_some()
                        {
                            return Err(Error::Sync("Inconsistent historical spend".into()));
                        }
                    }
                }
            }
        }
        self.next = end + 1;
        self.last = blocks.last().map(|b| b.hash.clone());
        Ok(())
    }

    fn connects_to(&self, cursor: &SpendCursor) -> bool {
        self.next == cursor.height + 1 && self.last.as_ref() == Some(&cursor.hash)
    }
}

impl SyncEngine {
    async fn historical_range(
        &self,
        cache: Option<&BlockCache>,
        start: u64,
        cursor: &SpendCursor,
        inputs: &HashMap<TypedNullifier, u64>,
    ) -> Result<SpendRange> {
        if let Some(cache) = cache {
            let mut range = SpendRange::new(start);
            while range.next <= cursor.height {
                if self.cancel.is_cancelled() {
                    return Err(Error::Cancelled);
                }
                let Ok(chunk) = cache.load_bounded_work_range_for_upgrade(
                    range.next,
                    cursor.height,
                    CHUNK_BYTES,
                    u64::MAX,
                    1,
                    1,
                ) else {
                    break;
                };
                if !chunk.legacy_heights.is_empty() || range.append(&chunk.blocks, inputs).is_err()
                {
                    break;
                }
            }
            if range.connects_to(cursor) {
                return Ok(range);
            }
        }

        // Retry the whole range on a gap or fork. Only ordinary block ranges
        // cross the transport boundary, never a wallet identifier or nullifier.
        let stream = self.client.compact_block_chunk_stream(
            height_to_u32(start)?..height_to_u32(cursor.height + 1)?,
            CHUNK_BYTES,
            None,
        );
        self.read_spend_range(start, cursor, inputs, stream).await
    }

    pub(super) async fn read_spend_range(
        &self,
        start: u64,
        cursor: &SpendCursor,
        inputs: &HashMap<TypedNullifier, u64>,
        mut stream: mpsc::Receiver<Result<crate::client::CompactBlockChunk>>,
    ) -> Result<SpendRange> {
        let mut range = SpendRange::new(start);
        loop {
            tokio::select! {
                _ = self.cancel.cancelled() => return Err(Error::Cancelled),
                chunk = stream.recv() => match chunk {
                    Some(chunk) => range.append(&chunk?.blocks, inputs)?,
                    None => break,
                }
            }
        }
        if !range.connects_to(cursor) {
            return Err(Error::Sync(
                "Historical range does not connect to the scanned chain".into(),
            ));
        }
        Ok(range)
    }

    pub(super) async fn reconcile_historical_spends(
        &mut self,
        verified_tip: Option<u64>,
        cache: Option<BlockCache>,
    ) -> Result<()> {
        let Some(sink) = &self.storage else {
            return Ok(());
        };
        let account = sink.account_id;
        let db = Database::open_existing(&sink.db_path, &sink.key, sink.master_key.clone())?;
        let Some(mut cursor) = Repository::new(&db).begin_spend_check(account, verified_tip)?
        else {
            return Ok(());
        };
        let Some(tip) = verified_tip else {
            return Ok(());
        };
        self.progress.write().await.set_repairing();
        self.nullifier_cache.clear();
        self.nullifier_cache_loaded = false;
        let mut inputs = HashMap::new();
        for note in Repository::new(&db).get_spend_reconciliation_notes(account)? {
            if note.height <= 0 || note.height as u64 >= cursor.height {
                continue;
            }
            let Ok(nf) = <[u8; 32]>::try_from(note.nullifier.as_slice()) else {
                continue;
            };
            if nf != [0; 32] {
                inputs.insert((note.note_type, nf), note.height as u64);
            }
        }
        let Some(first) = inputs.values().min().map(|height| height + 1) else {
            Repository::new(&db).commit_spend_check(
                account,
                tip,
                &cursor,
                None,
                &HashMap::new(),
            )?;
            return Ok(());
        };
        // Round the lower bound down to avoid requesting the precise height
        // of the oldest wallet note. Spends cannot precede their inputs.
        let activation =
            u64::from(PirateParamsNetwork::from_type(self.network_type).sapling_activation_height);
        let floor = (first / RANGE_BLOCKS * RANGE_BLOCKS)
            .max(activation.min(first))
            .max(1);
        loop {
            if self.cancel.is_cancelled() {
                return Err(Error::Cancelled);
            }
            let start = (cursor.height.saturating_sub(RANGE_BLOCKS - 1)).max(floor);
            let range = self
                .historical_range(cache.as_ref(), start, &cursor, &inputs)
                .await?;
            if self.cancel.is_cancelled() {
                return Err(Error::Cancelled);
            }
            let next = if start <= first {
                None
            } else {
                Some((
                    start - 1,
                    range
                        .parent
                        .ok_or_else(|| Error::Sync("Missing historical range".into()))?,
                ))
            };
            let Some(saved) = Repository::new(&db).commit_spend_check(
                account,
                tip,
                &cursor,
                next,
                &range.matches,
            )?
            else {
                break;
            };
            cursor = saved;
            tokio::task::yield_now().await;
        }
        Ok(())
    }
}
