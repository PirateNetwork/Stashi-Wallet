import 'package:flutter_test/flutter_test.dart';
import 'package:pirate_wallet/core/errors/wallet_error_messages.dart';

void main() {
  const fallback = 'Could not complete this action.';

  test('unknown native diagnostics never become user-facing text', () {
    const secret = 'secret-extended-key-private-fixture';
    expect(
      walletOperationErrorMessage(StateError(secret), fallback: fallback),
      fallback,
    );
    expect(
      transactionPreparationErrorMessage(StateError(secret)),
      isNot(contains(secret)),
    );
    expect(
      viewingKeyImportErrorMessage(StateError(secret)),
      isNot(contains(secret)),
    );
    expect(
      importedKeyRemovalErrorMessage(StateError(secret)),
      isNot(contains(secret)),
    );
  });

  test('locked wallet and busy database have different recovery guidance', () {
    expect(
      walletOperationErrorMessage(
        StateError(
          'AnyhowException(App is locked: Security error: app is locked)',
        ),
        fallback: fallback,
      ),
      'Your wallet is locked. Unlock Stashi Wallet, then try again.',
    );
    expect(
      walletOperationErrorMessage(
        StateError('database is locked'),
        fallback: fallback,
      ),
      'Your wallet is busy. Wait a moment, then try again.',
    );
    expect(
      walletOperationErrorMessage(
        StateError('Address refresh unavailable'),
        fallback: fallback,
      ),
      fallback,
    );
  });

  test('storage failures tell the user to free device space', () {
    for (final reason in [
      'database or disk is full',
      'No space left on device',
    ]) {
      expect(
        walletOperationErrorMessage(StateError(reason), fallback: fallback),
        'Your device has run out of storage. Free some space, then try again.',
      );
    }
  });

  test('viewing-key validation keeps private input out of its explanation', () {
    final message = viewingKeyImportErrorMessage(
      StateError('Invalid Sapling viewing key (xFVK): private-fixture'),
    );
    expect(
      message,
      'The viewing key could not be validated. Check that you copied the entire key.',
    );
    expect(message, isNot(contains('private-fixture')));
  });

  test('removal blockers retain their specific safe next steps', () {
    expect(
      importedKeyRemovalErrorMessage(
        StateError(
          'This key may still control funds; move them and finish syncing before removal',
        ),
      ),
      contains('Move the funds'),
    );
    expect(
      importedKeyRemovalErrorMessage(
        StateError(
          'Wait for pending transactions to confirm or expire before removing a key',
        ),
      ),
      contains('confirm or expire'),
    );
    expect(
      importedKeyRemovalErrorMessage(
        StateError(
          'Finish syncing and any required rescan before removing an imported key',
        ),
      ),
      contains('any required rescan'),
    );
  });

  test('archive distinguishes a pending sweep from an incomplete scan', () {
    final message = seedAccountArchiveErrorMessage(
      StateError('This account has a pending transaction: private-fixture'),
      archived: true,
    );
    expect(
      message,
      'Wait for the pending transaction to confirm or expire before archiving this account.',
    );
  });

  test('preparation reuses known transaction reasons without diagnostics', () {
    final message = transactionPreparationErrorMessage(
      StateError('ERR_SYNC_FINALIZING private-fixture'),
    );
    expect(message, contains('Spendability is finalizing'));
    expect(message, isNot(contains('private-fixture')));
    expect(unconfirmedBroadcastMessage, contains('Check Activity'));
    expect(unconfirmedBroadcastMessage, isNot(contains('try again')));
  });
}
