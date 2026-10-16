import 'package:decimal/decimal.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirate_wallet/core/swaps/swap_models.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/features/swap/widgets/swap_compose_card.dart';
import 'package:pirate_wallet/features/swap/widgets/swap_funding_balance_card.dart';

Widget _app(Widget child, {double scale = 1}) => MaterialApp(
  theme: PTheme.dark(),
  home: Scaffold(
    body: MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(scale)),
      child: SingleChildScrollView(
        child: Padding(padding: const EdgeInsets.all(16), child: child),
      ),
    ),
  ),
);

void main() {
  for (final scale in [1.0, 1.6]) {
    testWidgets(
      'swap inputs retain precision and bare treatment at scale $scale',
      (tester) async {
        tester.view.physicalSize = const Size(320, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        var typed = '';
        SwapAsset? picked;
        await tester.pumpWidget(
          _app(
            SwapComposeCard(
              pair: SwapPair.arrrLtc,
              side: SwapSide.buyArrr,
              payAmount: '0.25',
              receiveAmount: '100',
              isQuoting: false,
              quoteError: null,
              walletBalance: '250 ARRR',
              ltcPayoutAddress: '',
              slippagePercent: 5,
              onPayAmountChanged: (value) => typed = value,
              onReceiveAmountChanged: (_) {},
              onFlip: () {},
              onLtcAddressChanged: (_) {},
              onSlippageChanged: (_) {},
              onAssetSelected: ({required isPayRow, required asset}) =>
                  picked = asset,
            ),
            scale: scale,
          ),
        );
        await tester.pumpAndSettle();
        final field = find.byType(TextField).first;
        await tester.enterText(field, '1.23456789');
        expect(typed, '1.23456789');
        final decoration = tester.widget<TextField>(field).decoration!;
        expect(decoration.enabledBorder, InputBorder.none);
        expect(decoration.filled, isFalse);
        expect(decoration.focusedBorder, isA<UnderlineInputBorder>());
        Focus.of(tester.element(find.text('LTC').first)).requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(find.text('Select coin'), findsOneWidget);
        await tester.tap(find.text('vARRR'));
        await tester.pumpAndSettle();
        expect(picked, SwapAsset.varrr);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('large-text funding explanation has the full content width', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const description =
        'Temporary KDF balances used for deposits, open orders, and recovery. These funds are recoverable from the same wallet seed in Komodo Wallet.';
    await tester.pumpWidget(
      _app(
        SwapFundingBalanceCard(
          ltcBalance: Decimal.parse('1.5'),
          arrrBalance: Decimal.fromInt(250),
          varrrBalance: null,
          isLoading: false,
          isActionPending: false,
          onRefresh: () {},
          onGetDepositAddress: (_) async => 'preview-not-a-payment-address',
          onWithdrawAsset: ({
            required asset,
            required address,
            required amount,
          }) async {},
          onSweepArrrToWallet: () async {},
        ),
        scale: 1.6,
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester.getSize(find.text(description)).width,
      greaterThanOrEqualTo(250),
    );
    expect(tester.takeException(), isNull);
  });
}
