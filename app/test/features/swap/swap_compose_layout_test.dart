import 'package:decimal/decimal.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirate_wallet/core/swaps/swap_models.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/features/swap/widgets/swap_compose_card.dart';
import 'package:pirate_wallet/features/swap/widgets/swap_funding_balance_card.dart';
import 'package:pirate_wallet/features/swap/widgets/swap_deposit_panel.dart';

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
  for (final scale in [1.0, 1.6, 2.0]) {
    testWidgets('complete quote costs remain readable at scale $scale', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        _app(
          SwapComposeCard(
            pair: SwapPair.arrrLtc,
            side: SwapSide.buyArrr,
            payAmount: '0.12345678',
            receiveAmount: '123.12345678',
            isQuoting: false,
            quoteError: null,
            walletBalance: '250',
            ltcPayoutAddress: '',
            slippagePercent: 1,
            onPayAmountChanged: (_) {},
            onReceiveAmountChanged: (_) {},
            onFlip: () {},
            onLtcAddressChanged: (_) {},
            onSlippageChanged: (_) {},
            onMax: () {},
            totalDebitLabel: '0.12409406 LTC',
            minimumReceiveLabel: '120.12345678 ARRR',
            feeLabel: '0.00061728 LTC service fee (0.5%)\n0.00002 LTC network fees\n0.0001 ARRR network fees',
            rateLabel: '1 ARRR ≈ 0.000001 LTC',
          ),
          scale: scale,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('0.12409406 LTC'), findsOneWidget);
      expect(find.text('120.12345678 ARRR'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
    testWidgets('deposit preserves long amount and address at scale $scale', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        _app(
          SwapDepositPanel(
            ltcAmount: '123456.12345678',
            assetTicker: 'LTC',
            depositAddress: 'LckspuMTMDyT7sRnNefKEtiT3rXoy4RLY3',
            depositExpiresAt: null,
            progressMessage: 'Waiting for confirmed deposit.',
            isExecuting: false,
            depositDetected: false,
            onContinue: () {},
            onCancel: () {},
            onExpired: () {},
            onRecheck: () {},
          ),
          scale: scale,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('123456.12345678 LTC'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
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
        'Funds reserved for deposits, open orders, and recovery stay under your keys. Manage them here, including funds left after an interrupted swap.';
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
    await tester.tap(find.text('Manage swap funds'));
    await tester.pumpAndSettle();
    expect(
      tester.getSize(find.text(description)).width,
      greaterThanOrEqualTo(250),
    );
    expect(tester.takeException(), isNull);
  });
}
