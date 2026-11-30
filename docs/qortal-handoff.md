# Qortal Integration Handoff

## Integration target

Qortal Core loads Pirate Wallet as a desktop JNI library through
`com.rust.litewalletjni.LiteWalletJni`. It does not launch a wallet CLI
process. The handoff artifact is therefore `pirate-qortal-jni`; the
`pirate-qortal-cli` binary remains useful for command-line testing only.

## Native artifacts

`scripts/build-qortal-jni.sh` produces these platform-specific libraries:

| Platform | File |
| --- | --- |
| Linux x86_64 | `librust-linux-x86_64.so` |
| Linux aarch64 | `librust-linux-aarch64.so` |
| Windows x86_64 | `librust-windows-x86_64.dll` |
| macOS x86_64 | `librust-macos-x86_64.dylib` |
| macOS aarch64 | `librust-macos-aarch64.dylib` |

Qortal Core must add the aarch64 filename to its platform selector before
Apple Silicon can load it natively. Qortal's current selector also maps
FreeBSD to the Linux filenames, but Linux GNU shared libraries are not FreeBSD
binaries. FreeBSD needs its own Rust target, build, filename, and tested runner;
it is not part of this artifact set.

The Java declarations to merge into Qortal Core are under
`bindings/qortal-jni/`.

The adapter preserves the legacy utility contracts as well as the command
surface: `initlogging()` returns `OK`, mnemonic generation returns
`seedPhrase`, validation returns `checkSeedPhrase: Ok/Error`, and wallet
initialization includes both `seed` and `birthday`.

## Required Qortal Core changes

### Configure storage before initialization

For each entropy-backed Qortal wallet, select a separate directory and call:

```java
LiteWalletJni.configurestorage(walletDirectory.toString(), encryptionKey);
```

Use a path below Qortal's existing Pirate Chain wallet directory, scoped by the
same entropy hash used for `wallet-<hash>.dat`. The existing
`ARRRWalletEncryption + entropy` key derivation can remain the encryption key.
This keeps different Qortal accounts isolated while allowing the unified core
to switch namespaces safely.

### Migrate the old wallet blob once

The old library serialized its complete wallet into `wallet-<hash>.dat`. The
unified core uses an encrypted SQLite registry and wallet database, so that blob
is not a compatible database format.

Qortal already derives the deterministic mnemonic from the same 32-byte
entropy. Migration is therefore:

1. Call `configurestorage()` for the entropy-specific namespace.
2. Derive the mnemonic with `getseedphrasefromentropyb64()`.
3. Call `initfromseed()` even when the old `.dat` file exists.
4. Start sync and confirm the expected address before allowing spending.
5. Archive or remove the old `.dat` file after the unified wallet has synced.

The JNI tests pin the legacy Sapling derivation path
`m/32'/141'/0'` against a known entropy/address vector. Ironwood account zero is
derived from the same BIP39 seed in addition to that unchanged Sapling account.

Subsequent starts call `configurestorage()` and `initfromseed()` again. The JNI
adapter selects the existing deterministic wallet instead of restoring a
duplicate. `initfromb64()` can select an already migrated unified database, but
it deliberately refuses to treat a legacy blob as SQLite.

The unified database persists every mutation. Remove the hourly `save()` and
load/write cycle from `PirateChainWalletController`; no explicit save is needed.

### Remove obsolete proving-parameter inputs

The JNI signatures retain `params`, `saplingOutputBase64`, and
`saplingSpendBase64` during the transition so the Java declaration remains
easy to merge. The unified core does not read them. Qortal can remove
`coinparams.json`, `saplingoutput_base64`, and `saplingspend_base64` from the
published library bundle after its Java integration stops checking for them.

### Update sync-status parsing

Use `in_progress`, not the older `syncing` field. While syncing, the object
contains:

- `sync_id` as a numeric, monotonically increasing session id
- `start_block`, `end_block`, `synced_blocks`, and `total_blocks`
- `trial_decryptions_blocks` and `txn_scan_blocks`
- `batch_num` and `batch_total`

When idle it contains `scanned_height`. The unified scanner processes block
download, trial decryption, and transaction recording as one pipeline, so the
two legacy scan counters report the same completed block range. It is exposed
as one logical batch (`batch_num: 0`, `batch_total: 1`).

## Command compatibility

`LiteWalletJni.execute(command, args)` accepts the commands used by Qortal Core:

| Command | Unified implementation |
| --- | --- |
| `sync` | Starts compact sync on the persistent service runtime |
| `syncstatus` / `syncStatus` | Returns the Qortal progress schema |
| `height` | Returns the local scanned height |
| `info` | Returns `latest_block_height`, querying the configured server before the first sync |
| `balance` | Returns shielded wallet totals and external receive-address balances |
| `list` | Returns incoming, outgoing, and change metadata |
| `export` | Returns the active-pool address and matching keys from its spendable key group |
| `send` | Selects the key group identified by the supplied wallet-owned input address |
| `sendp2sh` | Funds a positive-value P2SH output from the selected key group's Sapling notes |
| `redeemp2sh` | Redeems or refunds funding output zero |
| `encryptionstatus` | Always reports encrypted storage |
| `encrypt`, `decrypt`, `unlock` | Transition-compatible success responses; storage is unlocked by `configurestorage()` |

Qortal request objects may use the legacy output field `address`; the unified
service also accepts its native field name `addr`.

The top-level `balance` totals include internal change. Its `z_addresses` array
contains external receive-address rows only, matching Qortal's address-picker
contract, and must not be summed to reconstruct the wallet total. It includes a
primary external address for each available pool, with Sapling first for legacy
clients. For sends, the supplied external address identifies its owning key
group; note selection also includes that group's internal change so post-Ironwood
funds remain spendable. Ordinary sends can pay either shielded pool.
The `export` command follows activation as well: it returns Sapling key material
before Ironwood and the matching Ironwood address and keys afterward.

Before the first sync, `height` reports the restore birthday rather than zero.
This preserves Qortal's initialization check without claiming the wallet is
current: `info` obtains the real chain tip, so Qortal's synchronization gate
still sees the wallet as behind. The JNI adapter uses direct transport to match
the legacy embedded wallet's network behavior.

`list` constructs incoming metadata from the encrypted note database and
recovers outgoing Sapling and Ironwood recipients from the raw transaction. If
a historical raw transaction is temporarily unavailable, the response emits
one `[UNKNOWN]` recipient only when confirmed local accounting establishes its
non-internal outgoing value: spent inputs minus internal received outputs and
a stored fee or a fee established from the raw transaction. When local
accounting is available, a partially recovered recipient list is completed
with an unknown-recipient remainder. Decrypted recipients take precedence over
local accounting when recovery covers every shielded output and there are no
transparent outputs and confirmed local output scopes are known. Otherwise, a
recovered subtotal exceeding local accounting leaves the total unknown rather
than rejecting the recovered recipients. The display amount is not used for
this calculation because stored intents exclude fees while historical net
amounts include them.

Unconfirmed change, missing address scope (including dangling address links),
inferred fees, or invalid arithmetic leave that value unknown. If remote
recovery also fails, `list` returns a metadata-unavailable error naming the
txid rather than fabricating an amount. This error affects the history
request; it does not require stopping the wallet. A known zero outgoing value
is represented by a zero-valued metadata item so legacy consumers can still
account for the fee. Outgoing detection uses spent notes or stored intent, not
the net amount sign, so self-transfers are eligible for recovery too. Expired
unmined intents are omitted because the legacy schema has no failed-send
state. Only the locally scanned height proves expiry; an advertised server
target does not. The history limit applies after this filtering. Consumers
should use the top-level `fee` once per transaction, not infer one fee per
recipient metadata item; a single transaction can have several recipients or a
recovered/unknown remainder.

P2SH redemption verifies that the input is P2SH, the redeem script hashes to
that address, and funding output zero pays the same address. It rejects a
request when outputs plus the declared fee do not consume the exact funding
value, preventing an accidental remainder from becoming miner fee. Ironwood
redemption outputs obtain their anchor from lightwalletd, so Qortal's temporary
null-seed wallet does not need a separate sync first.

## Build and verify

From the repository root:

```bash
bash scripts/build-qortal-jni.sh
cd crates
cargo test -p pirate-qortal-jni --locked
cargo test -p pirate-wallet-service qortal --locked
cargo test -p pirate-cli-core --lib qortal_ --locked
cargo test -p pirate-core qortal_p2sh --locked -- --nocapture
```

The JNI library also exports `invokeJson(requestJson, pretty)`, which exposes
the typed `WalletServiceRequest` contract directly for future Qortal code that
no longer needs command-string compatibility.

## Verified spending-key recovery

Qortal recovery code should use `import_spending_key_verified`, not the older
`import_spending_key` request. The verified request imports exactly one pool at
a time and requires the caller to provide the receive address. The sequential
address index remains required as legacy response/display metadata:

```json
{
  "method": "import_spending_key_verified",
  "wallet_id": "<wallet UUID>",
  "pool": "sapling",
  "spending_key": "<encoded spending key>",
  "expected_address": "<wallet receive address>",
  "address_index": 0,
  "label": "Recovered wallet",
  "birthday_height": 123456
}
```

Before modifying SQLite, the wallet service decodes the key and address for the
active wallet network and proves ownership directly with the full viewing key.
It recovers and persists the real 88-bit ZIP-32 diversifier index without an
address-range search; the supplied 32-bit `address_index` is not a security
boundary or derivation cursor. The wallet must already have a nonzero known
chain tip, and the birthday must not exceed that tip. The only height ever
recorded as the known tip is the block height of a server snapshot the sync
engine has validated; the local resume height and the caller-supplied wallet
birthday are never recorded, so a synchronization that fails before it reaches
a server leaves the tip unknown and imports keep being refused. The recorded
tip is monotonic and survives sync cancellation, including the internal
cancellation that ends a completed one-shot sync, so callers can synchronize,
cancel cleanly, and then import. Both sync paths record it: the foreground
engine records it immediately after server validation, and background
preparation records it before it reports that the wallet is already current, so
a wallet with no blocks to scan still ends up with the tip persisted.

A failed or interrupted synchronization leaves the persisted heights and any
pending rescan, imported-key replay, or witness-repair gate in place, and a
rescan rewind does not lower the recorded target height while that rescan is
required. It also sets a durable interruption latch on the wallet's
spendability state. Spendability status is otherwise recomputed from the
rescan and repair gates and the anchor heights, none of which a failed run
changes, so without the latch a wallet validated by an earlier run would report
`OK` again on the next poll and offer an anchor that the failed run never
revalidated. While the latch is set, spendability status reports not spendable
with reason code `ERR_SYNC_FINALIZING`; a pending rescan or witness repair
still takes precedence in the reason code. The latch is released when a
synchronization validates an anchor again, and when a rescan begins, because
the rescan gate is strictly stronger. A mismatch is rejected without writing the key. A
successful request atomically stores the encrypted key, verified address, and
durable rescan-required state. Repeating the same request returns the existing
key group instead of inserting a duplicate, and an earlier repeated birthday
lowers the retained scan start.

The response contains only `key_id`, `pool`, `address`, `address_index`,
`birthday_height`, `already_imported`, `rescan_required`, and
`required_rescan_from_height`; it never returns the spending key. When
`required_rescan_from_height` is non-null, the caller must invoke `rescan` from
that height and keep sending disabled until spendability reports that the
rescan has completed. This field is the durable minimum across all pending
verified-key imports, so callers must not substitute the most recent key's
`birthday_height`. The native rescan path also clamps later caller requests to
this floor after a restart. A null value means no verified-key replay is
pending; `rescan_required` can still be true for a different wallet-wide
reason. An exact delayed retry is a true no-op: it preserves a completed rescan
and returns the wallet's current `rescan_required` state instead of disabling
spending again.

Valid all-uppercase Bech32 spending keys and addresses are accepted. Address
storage and responses use canonical lowercase; mixed-case and wrong-network
encodings are rejected. Callers do not need to normalize Bech32 casing before
invoking this request.

Starting the full birthday rescan deliberately clears any narrower queued
witness-repair range because the historical replay supersedes it. The storage
operation normally owns its immediate transaction. If a future native caller
invokes it inside an existing transaction, that outer caller owns rollback on
error. Before the transaction starts, the service serializes the import with
sync lifecycle operations and stops any active engine so the next engine loads
the updated account-key inventory.

This operation is the native prerequisite for importing external Pirate wallet
exports into Qortal's encrypted SQLite wallet. File parsing and user-facing
format selection remain Qortal-side follow-up work. Viewing-key recovery is not
covered by this request.

## Transaction history recovery deadline

Qortal transaction history loads stored rows first. Recipient/memo recovery is
optional and has one five-second deadline covering connection and all outgoing
transactions together, with one network attempt per candidate transaction hash
(the compatibility lookup can try both byte orders). If that budget
expires, the request retains completed metadata and uses locally validated
`[UNKNOWN]` outgoing values where available. If any unresolved outgoing value
cannot be established locally, the whole history request returns a bounded
metadata-unavailable error instead of a partial or misleading transaction list.
Completed rows are returned only when the whole history request succeeds.
The recovery future is cancelled directly, not detached. This keeps optional
lightwalletd reads from exhausting Core's native-operation timeout and blocking
subsequent balance/status requests. The bound covers remote enrichment, not
synchronous local database loading or transaction decoding.

## Opt-in partial transaction history

The typed JSON method `qortal_list_transactions_partial` accepts `wallet_id`
and optional `limit` and returns an object with a `transactions` array. It
uses the same local loading, expiry filtering, and shared recovery deadline as
`list`, but retains rows whose outgoing totals cannot be established. Existing
`list` and `qortal_list_transactions` responses remain strict: older consumers
must not silently interpret an unknown total as zero or sum an incomplete
recipient list. Consumers must explicitly adopt the new method before showing
partial history. No Core or GUI consumer is changed by this native API
addition.

Each row contains `txid`, `block_height`, `datetime`, `unconfirmed`,
`has_outgoing`, the four existing incoming/outgoing metadata arrays, and:

- `outgoing_value`: established non-internal outgoing total, or null.
  Incoming-only rows use zero. It excludes the transaction fee.
- `outgoing_value_estimate`: a separate default-fee estimate for confirmed,
  locally attributed rows with no stored fee; otherwise null. Never use it as
  an established total. Custom fees and dust added to fees can change the
  result.
- `fee`: a stored fee or one established from raw transaction value balances,
  or null; `fee_estimate` separately reports the conventional default for
  outgoing rows without a stored fee.
- `metadata_complete`: whether outgoing value accounting is complete. It does
  not promise every recipient address or memo is known; an established
  remainder can still use `[UNKNOWN]`. Incoming metadata keeps the existing
  database scope classification and is not certified by this flag.
- `metadata_error`: a txid-scoped diagnostic for incomplete outgoing
  accounting, or null. Incomplete rows do not prevent other rows from being
  returned.

The four optional aggregate amount/fee fields encode arrrtoshis as decimal
strings or null. Metadata entries retain their existing numeric value
encoding. Consumers must not sum incomplete outgoing metadata as the
transaction total, charge a fee per recipient, or substitute an estimate for a
null amount without labeling it estimated. Pending intent totals do not
establish external payments: requested recipients can include internal
addresses.

Raw recovery verifies the requested transaction id. A nonempty recovered list
alone does not prove complete coverage: missing keys, failed recovery, or
dummy outputs may leave it incomplete. Full coverage takes precedence over
local accounting only when confirmed local output scopes are known; decrypted
addresses alone cannot repair missing change attribution. Pending or scope-
uncertain rows retain null totals even with full raw coverage. Individually
recovered recipients are retained and a contradicted local total is discarded.
Checked summation rejects overflow as an incomplete row. Scope checks for the
Qortal local fallback include dangling address links without changing the
GUI's existing transfer-splitting rules.

## Padded outputs and fee recovery

Sapling and Ironwood builders can pad transactions with zero-valued outputs
that do not decrypt with the wallet's outgoing viewing keys. Therefore a
recovered-recipient count below the raw output count does not prove that a
real recipient is missing. It also does not prove the converse: a nonempty
recovery can still omit a positive-valued output. Neither case is inferred
from decryption failure alone.

For Sapling/Ironwood transactions with no transparent inputs or outputs and no
unsupported pool components, the parsed transaction's public value balances
establish the fee. The transaction id is checked before using those balances;
negative or overflowing fees are rejected. For confirmed, locally attributed
history without a send intent, that fee can complete the spent-input-minus-
internal-receipt accounting even when padding does not decrypt. An unrecovered
positive remainder remains an unknown-recipient item, not discarded padding.
This also handles custom fees and dust added to a fee without assuming the
default fee is exact. A raw fee alone proves neither input ownership nor
change scope; the local accounting prerequisites still apply.

Pending or scope-uncertain rows without independent total evidence stay in
partial history with a null outgoing total, available recipient metadata, and
an unconfirmed flag. This avoids hiding the history while also avoiding a
fabricated amount. Strict legacy `list` can still reject these rows; consumers
requiring partial availability must use `qortal_list_transactions_partial`
through the existing JNI `invokeJson` entry point. No new command-table alias
is required. Clients should render unknown amounts as unavailable, and label
any separately supplied estimate. This API change alone does not update a
consumer that continues to call strict `list`.
