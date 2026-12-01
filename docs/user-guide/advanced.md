# Advanced use

[Previous: Troubleshooting](troubleshooting.md) | [Guide contents](README.md)

## Manage several wallets

Use the wallet selector at the top of Home to change the active wallet. The active selection controls balances, receiving addresses, key imports, rescans, and sends.

Double-check the wallet name before a sensitive action. A key imported into a wallet is not automatically added to another wallet.

## Exact birthdays and controlled rescans

An expert recovery normally uses a known block height before the first relevant transaction. This minimises scanning work without excluding transaction history.

- Use an exact height when a transaction record or previous wallet provides it.
- Use an earlier estimate when the first-use height is uncertain.
- Treat a birthday update and a rescan as separate decisions. Save the value, then accept the rescan prompt when the wallet information must be rebuilt immediately.
- Use the birthday stored with an imported key for its historical scan.

## Manual light-server configuration

Manual node settings are intended for users who operate or explicitly trust a lightwalletd endpoint.

1. Open **Settings > Privacy and Network > Node**.
2. Turn off automatic endpoint selection.
3. Enter the endpoint as a host and port.
4. Select TLS when the endpoint supports it.
5. If you use an SPKI pin, obtain and independently confirm the expected pin.
6. Save the endpoint and monitor its health and blockchain height.

Return to Auto if the endpoint stops advancing. A valid TLS connection does not confirm that a server is current or complete.

## SOCKS5 and I2P details

For SOCKS5, the proxy must be reachable from the Stashi Wallet process. Localhost means the same device, not another computer on the network.

For I2P, use an endpoint and route that are compatible with the current I2P configuration. I2P destinations cannot be reached through ordinary Direct networking.

## Address management

Open a key under **Keys & addresses** to complete the following tasks:

- Generate a new address for a supported shielded pool.
- Copy an existing address.
- Label addresses and apply colour tags.
- Archive addresses that you no longer want in the main list.
- Consolidate or sweep spendable balances.
- Export key material after authentication.

Archiving an address does not invalidate it. A payment sent to an archived address can still belong to the wallet.

## Seed accounts and sparse account layouts

Stashi Wallet adds seed accounts consecutively. This avoids a manual field in which a mistyped number could create a confusing sparse account layout.

If another wallet used a distant account index, add five accounts at a time and allow each scan to finish until you reach the expected account. Account additions are saved and derive both supported shielded key types from the parent seed phrase.

Automatic recovery checks the standard account and the bounded Sapling lookahead used by previous wallets. It does not scan every possible ZIP-32 account because the account space is large and shielded ownership requires each key to test the relevant outputs.

## Payment disclosure

Payment proofs let someone verify an individual shielded payment. A proof can reveal the recipient, amount, and memo for that payment.

1. To share a proof, open the outgoing transaction in **Activity**. Under **Payment proof**, select the copy control next to the output you want to share. Check the recipient when the transaction has multiple outputs.
2. To verify someone else's proof, open **Wallets > Verify payment**, paste the proof or the message containing it, and choose **Verify proof**.
3. Read the result and compare the revealed recipient, amount, and memo with the payment you expected.

Do not confuse a payment disclosure with a seed phrase or viewing key. Do not provide broader authority when a transaction proof is sufficient.

## Swaps

See [Swap and Trade](swaps.md) for funding, market and limit orders, fill tracking, and recovery.

## Local privacy data

Wallet labels, colour tags, address book notes, preferences, cached blocks, and debug logs can contain sensitive information even when they cannot spend funds.

- Encrypt device backups.
- Remove debug logs after support work.
- Treat viewing keys as private financial information.
- Review application data before transferring a computer to another person.

## Independent release verification

Check the signed checksum manifest first, then compare your local unsigned build with the matching published unsigned file. Signing, notarisation, and store packaging can change the final bytes. See [Verify Builds](../verify-build.md) for commands, provenance, and the Software Bill of Materials.
