import 'package:decimal/decimal.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/core/swaps/swap_models.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/features/swap/widgets/swap_compose_card.dart';
import 'package:pirate_wallet/features/swap/widgets/swap_funding_balance_card.dart';
import 'package:pirate_wallet/features/swap/widgets/swap_deposit_panel.dart';

import '../../support/tooltip_finder.dart';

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
  for (final receive in [false, true]) {
    testWidgets(
      'price protection stays above the keyboard when editing ${receive ? 'receive' : 'pay'}',
      (tester) async {
        tester.view.physicalSize = const Size(360, 740);
        tester.view.devicePixelRatio = 1;
        tester.view.viewInsets = const FakeViewPadding(bottom: 338);
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          _app(
            Column(
              children: [
                const SizedBox(height: 180),
                SwapComposeCard(
                  pair: SwapPair.arrrLtc,
                  side: SwapSide.sellArrr,
                  payAmount: receive ? '' : '64.6',
                  receiveAmount: receive ? '0.1614' : '',
                  editingReceive: receive,
                  isQuoting: false,
                  capNotice: (
                    payAmount: Decimal.parse('64.5'),
                    fullAmountLimitPercent: Decimal.parse('2.4'),
                    balancePercent: null,
                  ),
                  quoteError: null,
                  walletBalance: '250',
                  ltcPayoutAddress: '',
                  slippagePercent: 1,
                  onPayAmountChanged: (_) {},
                  onReceiveAmountChanged: (_) {},
                  onFlip: () {},
                  onLtcAddressChanged: (_) {},
                  onSlippageChanged: (_) {},
                ),
              ],
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Adjust limit').hitTestable(), findsOneWidget);
        expect(find.text('Use available amount').hitTestable(), findsOneWidget);
        expect(
          find.text(receive ? '0.1614' : '64.6').hitTestable(),
          findsOneWidget,
        );
      },
    );
  }

  testWidgets(
    'a seller enters the payout address in the receive panel before fees',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      var destination = '';
      await tester.pumpWidget(
        _app(
          SwapComposeCard(
            pair: SwapPair.arrrLtc,
            side: SwapSide.sellArrr,
            payAmount: '100',
            receiveAmount: '0.24998',
            isQuoting: false,
            quoteError: null,
            walletBalance: '250',
            ltcPayoutAddress: '',
            slippagePercent: 1,
            onPayAmountChanged: (_) {},
            onReceiveAmountChanged: (_) {},
            onFlip: () {},
            onLtcAddressChanged: (value) => destination = value,
            onSlippageChanged: (_) {},
            totalDebitLabel: '100.5002 ARRR',
          ),
        ),
      );
      await tester.pumpAndSettle();
      final address = find.byType(TextField).last;
      expect(
        tester.widget<TextField>(address).decoration?.hintText,
        'LTC receiving address',
      );
      expect(
        tester.getTopLeft(address).dy,
        lessThan(tester.getTopLeft(find.text('Total you pay')).dy),
      );
      expect(tester.getBottomRight(address).dy, lessThan(744));
      await tester.enterText(address, 'LckspuMTMDyT7sRnNefKEtiT3rXoy4RLY3');
      expect(destination, 'LckspuMTMDyT7sRnNefKEtiT3rXoy4RLY3');
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'swap direction has a full touch target and quote totals align right',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      var flips = 0;
      await tester.pumpWidget(
        _app(
          SwapComposeCard(
            pair: SwapPair.arrrLtc,
            side: SwapSide.buyArrr,
            payAmount: '0.25',
            receiveAmount: '99.9999',
            isQuoting: false,
            quoteError: null,
            walletBalance: null,
            ltcPayoutAddress: '',
            slippagePercent: 1,
            onPayAmountChanged: (_) {},
            onReceiveAmountChanged: (_) {},
            onFlip: () => flips++,
            onLtcAddressChanged: (_) {},
            onSlippageChanged: (_) {},
            totalDebitLabel: '0.25127 LTC',
          ),
        ),
      );
      await tester.pumpAndSettle();
      final flip = findMaterialTooltip('Swap direction');
      expect(tester.getSize(flip).height, greaterThanOrEqualTo(44));
      await tester.tapAt(tester.getCenter(flip) + const Offset(0, 15));
      await tester.pump();
      expect(flips, 1);
      final total = find.text('0.25127 LTC');
      expect(tester.widget<Text>(total).textAlign, TextAlign.end);
      expect(
        tester.getRect(total).right,
        closeTo(tester.getRect(find.byType(SwapComposeCard)).right, 16),
      );
    },
  );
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
            onBalancePortion: (_) {},
            balancePortionsEnabled: true,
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
      await tester.ensureVisible(find.text('Rate and fees'));
      await tester.tap(find.text('Rate and fees'));
      await tester.pumpAndSettle();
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

  testWidgets('large-text funding card keeps its layout while refreshing', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const description = 'Add funds, withdraw, or recover an interrupted swap.';
    var isLoading = false;
    var refreshes = 0;
    await tester.pumpWidget(
      _app(
        StatefulBuilder(
          builder: (_, setState) => SwapFundingBalanceCard(
            ltcBalance: Decimal.parse('1.5'),
            arrrBalance: Decimal.fromInt(250),
            varrrBalance: null,
            isLoading: isLoading,
            isActionPending: false,
            onRefresh: () => setState(() {
              refreshes++;
              isLoading = true;
            }),
            onGetDepositAddress: (_) async => 'preview-not-a-payment-address',
            onWithdrawAsset: ({
              required asset,
              required address,
              required amount,
            }) async {},
          ),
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
    final refresh = findMaterialTooltip('Refresh swap balances');
    final bounds = tester.getRect(refresh);
    expect(bounds.size, const Size.square(48));
    await tester.tap(refresh);
    await tester.pump();
    expect(refreshes, 1);
    final indicator = find.byType(CircularProgressIndicator);
    expect(
      tester.widget<CircularProgressIndicator>(indicator).semanticsLabel,
      'Refreshing swap balances',
    );
    final loadingButton = find.ancestor(
      of: indicator,
      matching: find.byType(IconButton),
    );
    expect(tester.widget<IconButton>(loadingButton).onPressed, isNull);
    expect(tester.getRect(loadingButton), bounds);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
