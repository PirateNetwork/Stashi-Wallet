import '../i18n/arb_text_localizer.dart';
import 'transaction_errors.dart';

/// Only known, actionable reasons may cross from native diagnostics into UI.
/// Never include the original error: it can contain addresses, keys or paths.
String walletOperationErrorMessage(Object? error, {required String fallback}) {
  final reason = error.toString().toLowerCase();
  if (reason.contains('app is locked') ||
      reason.contains('wallet is locked') ||
      reason.contains('err_app_locked')) {
    return 'Your wallet is locked. Unlock Stashi Wallet, then try again.'.tr;
  }
  if (reason.contains('no active wallet') ||
      reason.contains('no wallet selected')) {
    return 'Select a wallet, then try again.'.tr;
  }
  if (reason.contains('database or disk is full') ||
      reason.contains('no space left on device') ||
      reason.contains('disk full')) {
    return 'Your device has run out of storage. Free some space, then try again.'
        .tr;
  }
  if (reason.contains('database is locked') ||
      reason.contains('database is busy')) {
    return 'Your wallet is busy. Wait a moment, then try again.'.tr;
  }
  return fallback;
}

/// Reuse established transaction validation reasons, but never expose their
/// technicalDetails. This is for preparation/signing, before any broadcast.
String transactionPreparationErrorMessage(Object error) {
  final mapped = TransactionErrorMapper.mapError(error);
  final fallback = switch (mapped.type) {
    // "Unavailable" alone is not proof that the wallet is locked.
    TransactionErrorType.walletLocked || TransactionErrorType.unknown =>
      'Could not prepare the transaction. Review the details and try again.'.tr,
    _ => mapped.displayMessage,
  };
  return walletOperationErrorMessage(error, fallback: fallback);
}

String viewingKeyImportErrorMessage(Object error) {
  final reason = error.toString().toLowerCase();
  final fallback =
      reason.contains('invalid sapling viewing key') ||
          reason.contains('invalid ironwood viewing key') ||
          reason.contains('viewing key cannot be empty')
      ? 'The viewing key could not be validated. Check that you copied the entire key.'
            .tr
      : 'Could not import the viewing key. Check the key and birthday height, then try again.'
            .tr;
  return walletOperationErrorMessage(error, fallback: fallback);
}

String importedKeyRemovalErrorMessage(Object error) {
  final reason = error.toString().toLowerCase();
  final fallback = reason.contains('may still control funds')
      ? 'This key may still control funds. Move the funds and finish synchronisation before removing the key.'
            .tr
      : reason.contains('pending transactions to confirm or expire') ||
            reason.contains('expired transaction to release its input notes')
      ? 'Wait for pending transactions to confirm or expire and release their funds before removing the key.'
            .tr
      : reason.contains('finish syncing and any required rescan') ||
            reason.contains('rescan before removing this key')
      ? 'Finish synchronisation and any required rescan before removing the key.'
            .tr
      : 'Could not remove the key. Reopen this page and check its balance and synchronisation status before trying again.'
            .tr;
  return walletOperationErrorMessage(error, fallback: fallback);
}

String seedAccountArchiveErrorMessage(Object error, {required bool archived}) {
  final reason = error.toString().toLowerCase();
  final fallback = reason.contains('finish syncing before archiving')
      ? 'Finish syncing before archiving this account.'.tr
      : reason.contains('this account has a pending transaction')
      ? 'Wait for the pending transaction to confirm or expire before archiving this account.'
            .tr
      : reason.contains('this account still has funds')
      ? 'This account still has funds. Move them before archiving it.'.tr
      : archived
      ? 'Could not archive this account. Please try again.'.tr
      : 'Could not restore this account. Please try again.'.tr;
  return walletOperationErrorMessage(error, fallback: fallback);
}

/// A failed reply after broadcast does not prove that the payment failed.
/// Do not tell the user to send a replacement that could pay twice.
String get unconfirmedBroadcastMessage => 'The send result could not be confirmed. Check Activity after synchronisation before sending again.'
    .tr;

/// Coarse, non-sensitive failure category for rescan diagnostic logs.
String rescanFailureCategory(Object? error) {
  final reason = error.toString().toLowerCase();
  if (reason.contains('app is locked') ||
      reason.contains('wallet is locked') ||
      reason.contains('err_app_locked')) {
    return 'wallet_locked';
  }
  if (reason.contains('database or disk is full') ||
      reason.contains('no space left on device') ||
      reason.contains('disk full')) {
    return 'storage_full';
  }
  if (reason.contains('database is locked') ||
      reason.contains('database is busy')) {
    return 'wallet_busy';
  }
  if (reason.contains('sync already') ||
      reason.contains('already syncing') ||
      reason.contains('rescan already') ||
      reason.contains('sync in progress')) {
    return 'sync_in_progress';
  }
  if (reason.contains('invalid height') ||
      reason.contains('birthday') ||
      reason.contains('height')) {
    return 'invalid_height';
  }
  if (reason.contains('no active wallet') ||
      reason.contains('wallet not found') ||
      reason.contains('no wallet selected')) {
    return 'wallet_not_found';
  }
  if (reason.contains('network') ||
      reason.contains('connect') ||
      reason.contains('timeout') ||
      reason.contains('transport')) {
    return 'network_unavailable';
  }
  return 'backend_rejected';
}

/// Actionable, sanitized user-facing error message for a rejected rescan.
String rescanErrorMessage(Object? error) {
  final category = rescanFailureCategory(error);
  final fallback = switch (category) {
    'sync_in_progress' =>
      'A sync or rescan is already running for this wallet. Wait for it to finish, then try again.'
          .tr,
    'invalid_height' => 'Enter a valid block height to rescan from.'.tr,
    'network_unavailable' =>
      'Could not reach the server to start rescan. Check your connection and try again.'
          .tr,
    _ => 'Could not start rescan. Please try again.'.tr,
  };
  return walletOperationErrorMessage(error, fallback: fallback);
}
