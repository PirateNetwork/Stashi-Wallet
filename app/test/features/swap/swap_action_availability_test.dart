import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/core/providers/connection_status_provider.dart';
import 'package:pirate_wallet/core/providers/price_providers.dart';
import 'package:pirate_wallet/core/providers/wallet_providers.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/features/swap/swap_screen.dart';
import 'package:pirate_wallet/features/swap/swap_viewmodel.dart';
import 'package:pirate_wallet/features/swap/widgets/swap_review_sheet.dart';
import 'package:pirate_wallet/core/swaps/swap_models.dart';
import 'package:pirate_wallet/ui/atoms/p_button.dart';

class _StaticSwap extends SwapViewModel {
  _StaticSwap(this.initial);
  final SwapViewModelState initial;
  @override
  SwapViewModelState build() => initial;
  @override
  Future<void> refreshFundingBalances({bool clearMessages = true}) async {}
  @override
  Future<void> refreshOrderbook() async {}
}

Widget _screen(SwapViewModelState state, {required bool advanced}) =>
    ProviderScope(
      overrides: [
        swapViewModelProvider.overrideWith(() => _StaticSwap(state)),
        swapUsesAdvancedUiProvider.overrideWithValue(advanced),
        swapWalletBalanceProvider.overrideWithValue('250'),
        activeWalletMetaProvider.overrideWithValue(null),
        arrrUsdPriceQuoteProvider.overrideWith((ref) => const Stream.empty()),
        ltcUsdPriceQuoteProvider.overrideWith((ref) => const Stream.empty()),
        connectionStatusLevelProvider.overrideWithValue(
          ConnectionStatusLevel.secure,
        ),
      ],
      child: MaterialApp(theme: PTheme.dark(), home: const SwapScreen()),
    );

void main() {
  testWidgets('valid limit text cannot enable trading without a quote', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      _screen(
        const SwapViewModelState(
          payAmountText: '1',
          limitPriceText: '0.0025',
          useAdvancedOverride: true,
          advancedOrderType: SwapAdvancedOrderType.limit,
          fundingSource: SwapFundingSource.swapBalance,
        ),
        advanced: true,
      ),
    );
    await tester.pump();
    final action = tester.widget<PButton>(
      find.widgetWithText(PButton, 'Buy ARRR'),
    );
    expect(action.onPressed, isNull);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'confirmation is disabled while the reviewed quote is refreshing',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        _screen(
          const SwapViewModelState(
            step: SwapUiStep.review,
            isQuoting: true,
            payAmountText: '0.25',
            receiveAmountText: '99.9',
            fundingSource: SwapFundingSource.swapBalance,
          ),
          advanced: false,
        ),
      );
      await tester.pump();
      final action = tester.widget<PButton>(
        find.widgetWithText(PButton, 'Continue to funding'),
      );
      expect(action.onPressed, isNull);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final scale in [1.0, 1.6, 2.0]) {
    testWidgets(
      'review keeps exact separate asset costs at text scale $scale',
      (tester) async {
        tester.view.physicalSize = const Size(320, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(
            theme: PTheme.dark(),
            home: Scaffold(
              body: MediaQuery(
                data: MediaQueryData(textScaler: TextScaler.linear(scale)),
                child: const SingleChildScrollView(
                  child: Padding(
                    padding: EdgeInsets.all(16),
                    child: SwapReviewSheet(
                      side: SwapSide.buyArrr,
                      pair: SwapPair.arrrLtc,
                      payAmount: '0.25127',
                      receiveAmount: '99.9999',
                      rateLabel: null,
                      feeLabel: null,
                      costRows: [
                        (label: 'Service fee (0.5%)', amount: '0.00125 LTC'),
                        (label: 'LTC network', amount: '0.00002 LTC'),
                        (label: 'ARRR network', amount: '0.0001 ARRR'),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        for (final amount in ['0.00125 LTC', '0.00002 LTC', '0.0001 ARRR']) {
          expect(find.text(amount), findsOneWidget);
        }
        expect(find.text('0.25127 LTC'), findsOneWidget);
        expect(find.text('99.9999 ARRR'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
