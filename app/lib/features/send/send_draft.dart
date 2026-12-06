import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/ffi/ffi_bridge.dart' show WalletId;
import '../../core/providers/price_providers.dart';
import '../../core/providers/wallet_providers.dart';
import 'send_fee.dart';

const resumeSendDraft = 'resume-send-draft';

typedef SendRecipientDraft = ({String address, String amount, String memo});
typedef SendDraftSource = ({int? keyId, Set<int> addressIds});

/// Form input from an interrupted Send screen, held in memory until unlock.
class SendDraft {
  SendDraft({
    required this.walletId,
    required Iterable<SendRecipientDraft> recipients,
    required this.fee,
    required this.fiatQuote,
    required this.source,
  }) : recipients = List.unmodifiable(recipients);

  final WalletId walletId;
  final List<SendRecipientDraft> recipients;
  final SendFeeSelection fee;
  final ArrrPriceQuote? fiatQuote;
  final SendDraftSource? source;
}

final sendDraftStoreProvider = Provider<SendDraftStore>((ref) {
  final store = SendDraftStore();
  ref.listen(decoyModeProvider, (_, enabled) {
    if (enabled) store.pending = null;
  });
  return store;
});

class SendDraftStore {
  SendDraft? pending;

  SendDraft? take() {
    final draft = pending;
    pending = null;
    return draft;
  }
}
