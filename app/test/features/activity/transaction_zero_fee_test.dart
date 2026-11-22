import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/core/ffi/generated/models.dart';
import 'package:pirate_wallet/core/providers/wallet_providers.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/features/activity/transaction_detail_screen.dart';

class _NoActiveWallet extends ActiveWalletNotifier {
  @override
  String? build() => null;
}

void main() {
  testWidgets('outgoing transaction details retain an exact zero fee', (
    tester,
  ) async {
    final transaction = TxInfo(
      txid: 'zero-fee-transaction',
      height: 100,
      timestamp: 1710000000,
      amount: -100000000,
      fee: BigInt.zero,
      confirmed: true,
      expired: false,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          activeWalletProvider.overrideWith(_NoActiveWallet.new),
          syncProgressStreamProvider.overrideWith((ref) => Stream.value(null)),
          syncStatusProvider.overrideWith((ref) async => null),
        ],
        child: MaterialApp(
          theme: PTheme.dark(),
          home: TransactionDetailScreen(
            txid: transaction.txid,
            transaction: transaction,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Network fee'), findsOneWidget);
    expect(find.text('0 ARRR'), findsOneWidget);
    expect(find.text('0.0001 ARRR'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
