// Pinned Reloaded netid 8762 uses the base protocol fee rate 1/777.
// Netid 6133 is a separate network with a 2% base protocol fee.
// Keep preview sessions, the SDK admission check and market reads consistent.
const kdfReloadedNetId = 8762;

// Reloaded asks relays in sequence and gives each ten seconds. Allow for two
// attempts and the local HTTP response while keeping a bounded market read.
const kdfOrderbookResponseTimeout = Duration(seconds: 24);
