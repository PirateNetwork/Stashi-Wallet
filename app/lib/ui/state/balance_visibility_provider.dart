import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Session-only presentation preference shared by Home and Wallets. No wallet
/// data is cached here, and masking never changes spendability or transactions.
class BalanceVisibility extends Notifier<bool> {
  @override
  bool build() => false;
  void toggle() => state = !state;
}

final balancesHiddenProvider = NotifierProvider<BalanceVisibility, bool>(
  BalanceVisibility.new,
);
