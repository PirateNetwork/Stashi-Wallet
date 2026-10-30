# Migration Notes

This document tracks the migration path from the older Pirate light wallet deliverables to the unified wallet repo.

Scope
-----

This repository is intended to replace the older split surfaces over time:

- `piratewallet-light-cli`
- `qortal-piratewallet-light-cli`
- `PirateLightClientKit`
- `pirate-android-wallet-sdk`

Reference repos
---------------

The local compatibility references live under `reference_repos/`.

Use these branches as the current references:

- `reference_repos/piratewallet-light-cli`: `dev`
- `reference_repos/qortal-piratewallet-light-cli`: `master`
- `reference_repos/PirateLightClientKit`: `master`
- `reference_repos/pirate-android-wallet-sdk`: `master`
- `reference_repos/react-native-piratechain`: `master`

Current replacement status
--------------------------

Base CLI:

- new repo-owned binary: `crates/piratewallet-cli`
- shared backend: `crates/pirate-wallet-service`
- covers common wallet operations plus legacy-compatible key, seed, address, sync, export, notes, and clear aliases for most reference CLI workflows
- remaining CLI gaps: offline memo encryption/decryption, send progress, and price lookup

Flutter bridge:

- `crates/pirate-ffi-frb` now acts as a thin Flutter adapter over the shared backend surface
- app-facing wallet logic lives in `crates/pirate-wallet-service`

Qortal integration:

- new repo-owned adapter: `crates/pirate-qortal-cli`
- embeddable desktop JNI library: `crates/pirate-qortal-jni`
- shared Qortal behavior lives in `crates/pirate-wallet-service`
- `send` and `sendp2sh` use Qortal's supplied wallet-owned shielded address to select its full key group, including internal change
- `list` supplies the incoming, outgoing, and change metadata consumed by Qortal Core
- existing Qortal `wallet-<hash>.dat` blobs require one deterministic entropy-seed restore into encrypted SQLite; see `docs/qortal-handoff.md`
- external spending-key recovery has a verified, retry-idempotent `invokeJson` prerequisite that atomically stores one pool key, its proven address, and a rescan-required gate; file-format parsing remains in the Qortal integration layer

Default donation contacts
-------------------------

- schema v43 replaces the saved development donation fund's former Sapling address with `pirate198r8udsqm0dw6wh8skxzwj6qa0n98cyl7x96s3ql4ap8aawrcvxrghh5a0mfr7na9022svflelf` when a wallet database is opened
- the upgrade updates existing contacts across wallet IDs, including legacy entries, while preserving each updated row's ID, label, notes, colour, favourite status and usage history; deleted defaults are not recreated
- if the Ironwood address is already saved in the same wallet, that contact is retained unchanged and the obsolete Sapling duplicate is removed
- new wallets use the Ironwood development fund address; the general donation fund address is unchanged

Shared address book
-------------------

- contacts are shared by all wallets in this installation and stored in the existing SQLCipher-encrypted app registry; they are not synchronized to other devices or restored from a seed
- first use imports contacts from every registered wallet database, including legacy entries, before accepting shared edits; deleting a wallet also performs this import before removing its database
- imports receive new app-wide IDs; identical addresses with identical saved details are combined, retaining usage history, while different labels, notes, colours or favourite settings are retained as separate contacts
- address-based lookups use the most recently updated contact, with the lowest app-wide ID breaking ties; usage tracking updates that contact
- each source import and its completion marker commit together; retries do not resurrect contacts deleted from the shared book, and previously initialized donation defaults are not seeded again
- edits, favourites, deletions and usage are shared across wallets; removing one wallet leaves contacts available to the others, while removing the last wallet keeps the existing full local reset behaviour
- shared contacts remain protected by the app lock and are unavailable in decoy mode; changing the app passphrase rekeys the registry through the existing encrypted-storage flow
- original per-wallet copies remain encrypted for migration recovery; opening an older app version uses those older copies and does not reflect subsequent shared edits

Address derivation state
------------------------

- schema v38 stores the complete 88-bit ZIP-32 diversifier index for Sapling and Ironwood addresses
- the existing 32-bit `diversifier_index` remains a stable display sequence for API and UI compatibility; it is no longer the authoritative cryptographic derivation cursor
- the database stores the complete index as 11 big-endian bytes so indexed SQLite ordering matches its numeric order, while Rust key APIs use ZIP-32's native little-endian representation
- legacy address rows remain valid and are upgraded lazily by proving each encoded address against its full viewing key; the migration never guesses a Sapling raw index from the old valid-address ordinal
- newly decrypted notes persist their recovered key, scope, address, and complete index in the ordered sync transaction
- imported spending-key ownership is verified directly from the viewing key and address instead of scanning an arbitrary address range
- an incoming-only viewing key that omits the diversifier key can detect notes but cannot generate or reverse diversified addresses; address rotation remains unavailable for that key type by protocol design

iOS SDK:

- repo-owned native FFI: `crates/pirate-ffi-native`
- repo-owned wrapper/package path: `bindings/ios-sdk`
- typed Swift SDK surface now mirrors the Android SDK boundary
- local XCFramework packaging path exists
- remaining gap: host verification and release-time Swift Package Manager binary-target publication still need a finalized macOS-backed distribution flow

Android SDK:

- repo-owned native FFI: `crates/pirate-ffi-native`
- repo-owned Android module: `bindings/android-sdk`
- typed Kotlin SDK surface exists, JVM tests exist, and release AAR packaging works
- release artifacts: AAR plus module package zip
- intentional scope: shielded-first unified-wallet SDK, not a full transparent-wallet compatibility clone
- advanced APIs: the mobile SDK surfaces keep passphrase-gated seed export plus Sapling and Ironwood spending-key import/export under advanced key management

- CLI keeps the legacy raw `seed` export command for operator and integration use, while the Flutter wallet uses the separate gated `seed-export` flow

Edge path
---------

Edge currently depends on the older split native SDK repos and combines them inside a React Native wrapper.

The replacement path from this repo is now:

1. use `pirate-ffi-native` as the shared native Rust layer
2. stage the Android JNI libraries and iOS XCFramework slices into the React Native platform packages
3. consume the repo-owned React Native package

React Native package:

- repo-owned package path: `bindings/react-native-pirate-wallet`
- native binary package paths: `bindings/react-native-pirate-wallet-{android,android-x86_64,ios-device,ios-simulator-arm64,ios-simulator-x86_64}`
- JS wrapper: mirrors the shielded-first SDK surface
- Android native bridge: JNI-based bridge over `libpirate_ffi_native.so`
- iOS native bridge: Swift bridge over `PirateWalletNative.xcframework`

What is still not finished
--------------------------

- release-grade hosted SDK publication for Swift Package Manager
