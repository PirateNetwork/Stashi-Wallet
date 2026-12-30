import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:decimal/decimal.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/core/ffi/generated/models.dart'
    show TunnelMode, WalletMeta;
import 'package:pirate_wallet/core/providers/connection_status_provider.dart';
import 'package:pirate_wallet/core/providers/price_providers.dart';
import 'package:pirate_wallet/core/providers/wallet_providers.dart';
import 'package:pirate_wallet/core/swaps/kdf_arrr_activation_progress.dart';
import 'package:pirate_wallet/core/swaps/kdf_orderbook_parser.dart';
import 'package:pirate_wallet/core/swaps/kdf_swap_engine.dart';
import 'package:pirate_wallet/core/swaps/swap_candle_history.dart';
import 'package:pirate_wallet/core/swaps/swap_candle_providers.dart';
import 'package:pirate_wallet/core/swaps/swap_gate_candles.dart';
import 'package:pirate_wallet/core/swaps/swap_amount_utils.dart';
import 'package:pirate_wallet/core/swaps/swap_fee_policy.dart';
import 'package:pirate_wallet/core/swaps/swap_execution_journal.dart';
import 'package:pirate_wallet/core/swaps/swap_quote_engine.dart';
import 'package:pirate_wallet/features/settings/providers/preferences_providers.dart';
import 'package:pirate_wallet/core/swaps/swap_models.dart';
import 'package:pirate_wallet/core/swaps/swap_order_progress.dart';
import 'package:pirate_wallet/core/swaps/swap_providers.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/design/themes/pirate_gold_palette.dart';
import 'package:pirate_wallet/design/themes/wallet_palette.dart';
import 'package:pirate_wallet/design/tokens/colors.dart';
import 'package:pirate_wallet/features/swap/swap_screen.dart';
import 'package:pirate_wallet/features/swap/swap_viewmodel.dart';
import 'package:pirate_wallet/features/swap/widgets/swap_asset_icon.dart';
import 'package:pirate_wallet/features/swap/widgets/swap_compose_card.dart';
import 'package:pirate_wallet/features/swap/widgets/swap_candlestick_chart.dart';
import 'package:pirate_wallet/features/swap/widgets/swap_market_chart.dart';
import 'package:pirate_wallet/features/swap/widgets/swap_market_colors.dart';
import 'package:pirate_wallet/features/swap/widgets/swap_fill_timeline.dart';
import 'package:pirate_wallet/features/swap/widgets/swap_funding_balance_card.dart';
import 'package:pirate_wallet/features/swap/widgets/swap_review_sheet.dart';
import 'package:pirate_wallet/ui/atoms/p_button.dart';
import 'package:pirate_wallet/ui/organisms/primary_action_dock.dart';

import '../../support/test_font_loader.dart';
import '../../support/tooltip_finder.dart';

// Public Orchard test vector encoded with Pirate's mainnet Ironwood prefix.
const _previewReceiveAddress =
    'pirate13lens6t3edjt3emcnyydmr4a0h5j5689s635mw874xv7l5spd7h8vag2ltn7a9qkg67tjz3um7w';
const _previewWallet = WalletMeta(
  id: 'layout-test-wallet',
  name: 'My ARRR Wallet 1',
  createdAt: 0,
  watchOnly: false,
  birthdayHeight: 3800000,
  networkType: 'mainnet',
);

SwapQuote _fundedQuote(
  SwapPair pair,
  Decimal price, {
  SwapSide side = SwapSide.buyArrr,
  Decimal? arrrAmount,
  List<SwapFeeAmount>? networkFees,
  bool? keepRelInSwapBalance,
  DateTime? createdAt,
}) {
  final arrr = arrrAmount ?? Decimal.fromInt(100);
  final rel = price * arrr;
  final buy = side == SwapSide.buyArrr;
  final principal = buy ? rel : arrr;
  final payAsset = buy ? pair.relAsset : SwapAsset.arrr;
  final fees = const SwapFeePolicy().assessExecuted(
    pair: pair,
    payAsset: payAsset,
    executedPayAmount: principal,
    protocolFee: SwapFeeAmount(
      asset: payAsset,
      amount: (principal * Decimal.parse('0.0013')).floor(scale: 8),
      kind: SwapFeeKind.protocol,
    ),
    networkFees:
        networkFees ??
        [
          SwapFeeAmount(
            asset: pair.relAsset,
            amount: Decimal.parse('0.00003'),
            paidFromTradingVolume: !buy,
          ),
          SwapFeeAmount(
            asset: SwapAsset.arrr,
            amount: Decimal.parse('0.00001'),
            paidFromTradingVolume: buy,
          ),
        ],
  );
  return SwapQuote(
    walletId: 'layout-test-wallet',
    side: side,
    pair: pair,
    baseAsset: SwapAsset.arrr,
    relAsset: pair.relAsset,
    requestedLtcAmount: fees.requiredPayAmount,
    fees: SwapFeeBreakdown.fromAssessment(fees, pair: pair),
    createdAt: createdAt ?? DateTime.now().toUtc(),
    plan: SwapPlan(
      side: side,
      pair: pair,
      keepRelInSwapBalance: keepRelInSwapBalance ?? !buy,
      referencePriceLtcPerArrr: price,
      marketArrrAmount: arrr,
      marketLtcAmount: rel,
      remainderLtcAmount: Decimal.zero,
      remainderArrrAmount: Decimal.zero,
      slippageCap: Decimal.parse('0.01'),
      realizedSlippage: Decimal.zero,
      fills: const [],
      appFeeArrrAmount: Decimal.zero,
      feeAssessment: fees,
    ),
  );
}

SwapViewModelState _fundedState(SwapQuote quote) => SwapViewModelState(
  pair: quote.pair,
  side: quote.side,
  quote: quote,
  payAmountText: quote.plan.feeAssessment!.executedPayAmount.toString(),
  receiveAmountText: quote.plan.expectedReceiveAmount.toString(),
  minReceiveAmountText:
      (quote.plan.expectedReceiveAmount * Decimal.parse('0.99'))
          .floor(scale: 8)
          .toString(),
  fundingSource: SwapFundingSource.swapBalance,
  fundingLtcBalance: Decimal.fromInt(2),
  fundingArrrBalance: Decimal.fromInt(250),
  ltcPayoutAddress: 'LckspuMTMDyT7sRnNefKEtiT3rXoy4RLY3',
  fundingVarrrBalance: Decimal.fromInt(1000),
);

class _PreviewSwap extends SwapViewModel {
  _PreviewSwap(this.initial, this.onFundingRefresh, this.onRecoverFill);
  final SwapViewModelState initial;
  final VoidCallback? onFundingRefresh;
  final ValueChanged<String>? onRecoverFill;
  final balancePortions = <int>[];
  int reviewRefreshes = 0;
  int cancellations = 0;

  @override
  Future<void> cancelUnfilledOrders() async {
    cancellations++;
  }

  // This fixture has no live quoting service.
  @override
  void updatePayAmount(String value) {
    state = state.copyWith(
      payAmountText: value,
      clearQuote: true,
      clearCapNotice: true,
    );
  }

  @override
  SwapViewModelState build() => initial;
  @override
  Future<void> refreshFundingBalances({bool clearMessages = true}) async {
    onFundingRefresh?.call();
  }

  @override
  Future<void> retryFundingBalances() => refreshFundingBalances();

  @override
  Future<void> refreshOrderbook() async {}

  @override
  Future<void> refreshOrders() async {}

  @override
  Future<void> recoverFill(SwapIntent intent, String fillUuid) async {
    onRecoverFill?.call(fillUuid);
  }

  @override
  Future<void> refreshReviewQuote(SwapQuote shown) async {
    reviewRefreshes++;
    state = state.copyWith(isQuoting: true, clearReviewRefreshError: true);
  }

  @override
  Future<void> usePayBalancePortion(int percent) async {
    balancePortions.add(percent);
  }

  void displayFundingState(
    SwapViewModelState Function(SwapViewModelState) edit,
  ) {
    state = edit(state);
  }

  void displayBook(KdfOrderbook book, DateTime observedAt) {
    state = state.copyWith(
      orderbookAsks: book.asks,
      orderbookBids: book.bids,
      orderbookUpdatedAt: observedAt,
    );
  }

  void displayIntent(SwapIntent intent) {
    state = state.copyWith(
      activeIntent: intent,
      step: intent.status.isTerminal
          ? SwapUiStep.complete
          : SwapUiStep.executing,
    );
  }

  void displayArrrBalance(Decimal? balance) {
    state = state.copyWith(
      fundingArrrBalance: balance,
      unavailableFundingAssets: balance == null ? {SwapAsset.arrr} : const {},
    );
  }
}

class _PreviewWallet extends ActiveWalletNotifier {
  @override
  String build() => 'layout-test-wallet';
}

class _PreviewActivationEngine extends KdfSwapEngine {
  _PreviewActivationEngine(this.arrrActivationProgress);

  @override
  final ValueNotifier<KdfArrrActivationProgress?> arrrActivationProgress;

  @override
  bool isRunningForWallet(String walletId) => walletId == _previewWallet.id;
}

class _PreviewTunnelMode extends TunnelModeNotifier {
  _PreviewTunnelMode(this.mode);

  final TunnelMode mode;

  @override
  TunnelMode build() => mode;
}

Widget _app(
  SwapViewModelState state, {
  required bool advanced,
  double scale = 1,
  Brightness brightness = Brightness.dark,
  WalletPalette? palette,
  VoidCallback? onFundingRefresh,
  ValueChanged<String>? onRecoverFill,
  bool usePreviewWallet = false,
  bool disableAnimations = false,
  TunnelMode tunnelMode = const TunnelMode.direct(),
  KdfSwapEngine? swapEngine,
}) => ProviderScope(
  overrides: [
    if (swapEngine != null) kdfSwapEngineProvider.overrideWithValue(swapEngine),
    tunnelModeProvider.overrideWith(() => _PreviewTunnelMode(tunnelMode)),
    if (usePreviewWallet) ...[
      activeWalletProvider.overrideWith(_PreviewWallet.new),
      currentAddressProvider.overrideWith(
        (ref) async => _previewReceiveAddress,
      ),
    ],
    swapCandleAccessProvider.overrideWithValue(true),
    swapCandleWarmupProvider.overrideWith((ref) {}),
    swapCandleHistoryProvider.overrideWith((ref, interval) async {
      final directory =
          Platform.environment['PIRATE_SWAP_COIN_GECKO_REPLAY_DIR'];
      final replay = directory == null
          ? Platform.environment['PIRATE_SWAP_CANDLE_REPLAY_FILE']
          : '$directory/cg-arrr-${interval.historyDays}.json';
      final gate = Platform.environment['PIRATE_SWAP_CANDLE_SOURCE'] == 'gate';
      return replay == null
          ? null
          : SwapCandleHistory(
              candles: gate
                  ? parseGateCandles(
                      jsonDecode(File(replay).readAsStringSync()),
                      interval,
                    )
                  : parseCoinGeckoCandles(
                      jsonDecode(File(replay).readAsStringSync()),
                      interval,
                    ),
              source: gate ? SwapCandleSource.gate : SwapCandleSource.coinGecko,
              fetchedAt: DateTime.now().toUtc(),
            );
    }),
    swapViewModelProvider.overrideWith(
      () => _PreviewSwap(
        state.copyWith(isAdvanced: advanced),
        onFundingRefresh,
        onRecoverFill,
      ),
    ),
    swapWalletBalanceProvider.overrideWithValue('250'),
    activeWalletMetaProvider.overrideWithValue(
      usePreviewWallet ? _previewWallet : null,
    ),
    arrrUsdPriceQuoteProvider.overrideWith(
      (ref) => Stream.value(
        ArrrPriceQuote(
          currency: CurrencyPreference.usd,
          pricePerArrr: 0.147,
          source: ArrrPriceSource.coingecko,
          fetchedAt: DateTime.now().toUtc(),
        ),
      ),
    ),
    ltcUsdPriceQuoteProvider.overrideWith((ref) => const Stream.empty()),
    connectionStatusLevelProvider.overrideWithValue(
      ConnectionStatusLevel.limited,
    ),
  ],
  child: MaterialApp(
    theme: brightness == Brightness.light
        ? PTheme.light(palette: palette)
        : PTheme.dark(palette: palette),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        textScaler: TextScaler.linear(scale),
        disableAnimations: disableAnimations,
      ),
      child: RepaintBoundary(key: const ValueKey('swap-capture'), child: child),
    ),
    home: const SwapScreen(),
  ),
);

Future<void> _capture(WidgetTester tester, String name) async {
  final output = Platform.environment['PIRATE_SWAP_CAPTURE_DIR'];
  if (output == null) return;
  final images = tester.widgetList<Image>(find.byType(Image)).toList();
  if (images.isNotEmpty) {
    final context = tester.element(find.byType(Image).first);
    await tester.runAsync(() async {
      for (final image in images) {
        await precacheImage(image.image, context);
      }
    });
    await tester.pump();
  }
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const ValueKey('swap-capture')),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await File('$output/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

const _nothingToCancel = 'No unfilled orders to cancel.';

Future<void> _checkDisabledCancelTooltip(
  WidgetTester tester,
  Finder button, {
  required bool useMouse,
  String? capture,
}) async {
  final tooltip = find.descendant(
    of: button,
    matching: findMaterialTooltip(_nothingToCancel),
  );
  expect(tester.widget<PButton>(button).onPressed, isNull);
  expect(tooltip, findsOneWidget);
  expect(find.text(_nothingToCancel), findsNothing);
  await tester.ensureVisible(button);
  final semantics = tester.ensureSemantics();
  try {
    expect(
      tester.getSemantics(tooltip).getSemanticsData().tooltip,
      _nothingToCancel,
    );
  } finally {
    semantics.dispose();
  }

  await tester.tap(tooltip);
  await tester.pumpAndSettle();
  expect(find.text('Cancel unfilled order?'), findsNothing);
  expect(find.text(_nothingToCancel), findsNothing);

  TestGesture? mouse;
  if (useMouse) {
    mouse = await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
    await mouse.addPointer();
    await mouse.moveTo(tester.getCenter(tooltip));
    await tester.pump(const Duration(milliseconds: 500));
  } else {
    await tester.longPress(tooltip);
  }
  await tester.pumpAndSettle();
  expect(find.text(_nothingToCancel), findsOneWidget);
  expect(find.text('Cancel unfilled order?'), findsNothing);
  if (capture != null) await _capture(tester, capture);
  await mouse?.removePointer();
  Tooltip.dismissAllToolTips();
  await tester.pumpAndSettle();
  expect(find.text(_nothingToCancel), findsNothing);
}

void main() {
  setUpAll(() async {
    await loadTestFont('Inter', 'assets/fonts/Inter/Inter.ttf');
    await loadTestFont(
      'JetBrainsMono',
      'assets/fonts/JetBrainsMono/JetBrainsMono.ttf',
    );
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });

  for (final (label, size) in [
    ('desktop', const Size(1440, 1000)),
    ('phone', const Size(390, 844)),
  ]) {
    testWidgets('a Tor wallet can use the normal Swap and Trade UI on $label', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      final price = Decimal.parse('0.003');
      final quote = _fundedQuote(SwapPair.arrrLtc, price);
      final state = _fundedState(quote).copyWith(
        orderbookAsks: [
          SwapOrderbookLevel(
            priceLtcPerArrr: price,
            arrrAmount: Decimal.fromInt(250),
          ),
        ],
        orderbookBids: [
          SwapOrderbookLevel(
            priceLtcPerArrr: Decimal.parse('0.0029'),
            arrrAmount: Decimal.fromInt(180),
          ),
        ],
        orderbookUpdatedAt: DateTime.now().toUtc(),
      );

      await tester.pumpWidget(
        _app(state, advanced: false, tunnelMode: const TunnelMode.tor()),
      );
      await tester.pumpAndSettle();
      expect(find.byType(SwapComposeCard), findsOneWidget);
      final review = find.widgetWithText(PButton, 'Review swap');
      expect(tester.widget<PButton>(review).onPressed, isNotNull);
      await _capture(tester, 'swap-on-tor-$label');

      await tester.tap(find.widgetWithText(TextButton, 'Trade'));
      await tester.pumpAndSettle();
      final model = ProviderScope.containerOf(
        tester.element(find.byType(SwapScreen)),
      ).read(swapViewModelProvider.notifier) as _PreviewSwap;
      model.displayFundingState((state) => state.copyWith(quote: quote));
      await tester.pumpAndSettle();
      expect(find.byType(SwapComposeCard), findsNothing);
      final buy = find.widgetWithText(PButton, 'Buy ARRR');
      expect(tester.widget<PButton>(buy).onPressed, isNotNull);
      await _capture(tester, 'trade-on-tor-$label');
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('reopening Swap after Trade selects Swap again', (tester) async {
    await tester.pumpWidget(_app(const SwapViewModelState(), advanced: false));
    await tester.pumpAndSettle();
    expect(find.byType(SwapComposeCard), findsOneWidget);

    await tester.tap(find.widgetWithText(TextButton, 'Trade'));
    await tester.pumpAndSettle();
    expect(find.byType(SwapComposeCard), findsNothing);

    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    navigator.pushReplacement<void, void>(
      MaterialPageRoute(builder: (_) => const SizedBox.shrink()),
    );
    await tester.pumpAndSettle();
    navigator.pushReplacement<void, void>(
      MaterialPageRoute(builder: (_) => const SwapScreen()),
    );
    await tester.pumpAndSettle();
    expect(find.byType(SwapComposeCard), findsOneWidget);
  });

  for (final (label, size, scale, reduceMotion) in [
    ('desktop', const Size(1440, 1000), 1.0, false),
    ('phone', const Size(390, 1080), 1.0, false),
    ('large-text', const Size(320, 900), 2.0, true),
  ]) {
    testWidgets('fill timeline inserts newest status first at $label', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      final now = DateTime.now().toUtc();
      final started = now.subtract(const Duration(seconds: 513));
      final quote = _fundedQuote(
        SwapPair.arrrLtc,
        Decimal.parse('0.0043'),
        side: SwapSide.sellArrr,
      );
      final plan = quote.plan.withExecutionLegs([
        SwapExecutionLeg(
          arrrAmount: Decimal.fromInt(60),
          relAmount: Decimal.parse('0.258'),
          priceRelPerArrr: Decimal.parse('0.0043'),
          isMaker: false,
        ),
        SwapExecutionLeg(
          arrrAmount: Decimal.fromInt(40),
          relAmount: Decimal.parse('0.172'),
          priceRelPerArrr: Decimal.parse('0.0043'),
          isMaker: false,
        ),
      ]);
      final updates = [
        SwapFillUpdate(SwapFillStage.matching, started),
        SwapFillUpdate(
          SwapFillStage.preparing,
          started.add(const Duration(seconds: 31)),
        ),
        SwapFillUpdate(
          SwapFillStage.awaitingConfirmation,
          started.add(const Duration(seconds: 135)),
        ),
        SwapFillUpdate(
          SwapFillStage.settling,
          started.add(const Duration(seconds: 495)),
        ),
        SwapFillUpdate(SwapFillStage.settled, now),
      ];
      SwapIntent intentWithUpdates(int count, {bool? orderClosed}) {
        final complete = count == updates.length;
        return SwapIntent(
          id: 'fill-timeline-preview',
          walletId: quote.walletId,
          side: quote.side,
          pair: quote.pair,
          status: complete
              ? SwapIntentStatus.completed
              : SwapIntentStatus.settling,
          createdAt: started,
          updatedAt: now,
          plan: plan,
          journal: {
            'orderDispatch': started.toIso8601String(),
            SwapExecutionJournal.legKey(0): {
              'orderClosed': ?orderClosed,
              'progress': SwapFillProgress(
                updates[count - 1].stage,
                startedAt: complete ? null : started,
              ).toJournal(),
              'progressHistory': updates
                  .take(count)
                  .map((update) => update.toJournal())
                  .toList(),
            },
            SwapExecutionJournal.legKey(1): {
              'orderClosed': true,
              'completed': true,
              'successfulPay': '40',
              'progress': const SwapFillProgress(SwapFillStage.settled)
                  .toJournal(),
            },
          },
        );
      }

      await tester.pumpWidget(
        _app(
          _fundedState(quote).copyWith(
            step: SwapUiStep.executing,
            progress: SwapProgressStage.matchingMarketOrder,
            activeIntent: intentWithUpdates(3),
          ),
          advanced: true,
          scale: scale,
          disableAnimations: reduceMotion,
        ),
      );
      await tester.pumpAndSettle();
      final cancelButton = find.widgetWithText(
        PButton,
        'Cancel unfilled order',
      );
      expect(tester.widget<PButton>(cancelButton).onPressed, isNotNull);
      expect(findMaterialTooltip(_nothingToCancel), findsNothing);
      final card = find.byType(SwapFillTimeline);
      final previous = find.descendant(
        of: card,
        matching: find.text('Waiting for LTC confirmations'),
      );
      final model = ProviderScope.containerOf(
        tester.element(find.byType(SwapScreen)),
        listen: false,
      ).read(swapViewModelProvider.notifier) as _PreviewSwap;
      final before = tester.getTopLeft(previous).dy;
      model.displayIntent(intentWithUpdates(4, orderClosed: true));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 85));
      final during = tester.getTopLeft(previous).dy;
      await tester.pumpAndSettle();
      final after = tester.getTopLeft(previous).dy;
      expect(after, greaterThan(before));
      if (reduceMotion) {
        expect(during, after);
      } else {
        expect(during, inExclusiveRange(before, after));
      }
      final latest = tester.getTopLeft(
        find.descendant(of: card, matching: find.text('Settling')),
      );
      expect(latest.dy, lessThan(after));
      expect(latest.dx, tester.getTopLeft(previous).dx);
      expect(
        find.descendant(of: card, matching: find.text('0:06:00')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: card, matching: find.text('0:01:44')),
        findsOneWidget,
      );
      if (label == 'desktop') {
        await _capture(tester, 'cancel-progress-desktop-idle');
      }
      await _checkDisabledCancelTooltip(
        tester,
        cancelButton,
        useMouse: label == 'desktop',
        capture: switch (label) {
          'desktop' => 'cancel-progress-desktop-hover',
          'phone' => 'cancel-progress-phone-long-press',
          _ => null,
        },
      );

      model.displayIntent(intentWithUpdates(5, orderClosed: true));
      await tester.pumpAndSettle();
      expect(find.text('2 of 2 settled'), findsOneWidget);
      expect(
        find.descendant(of: card, matching: find.text('Settled')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: card, matching: find.textContaining('Elapsed')),
        findsNothing,
      );
      expect(cancelButton, findsNothing);
      if (label == 'desktop') {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpWidget(
          _app(
            SwapViewModelState(
              incompleteIntents: [intentWithUpdates(4, orderClosed: true)],
            ),
            advanced: true,
            usePreviewWallet: true,
          ),
        );
        await tester.pumpAndSettle();
        final activeRow = find.text('Sell ARRR/LTC');
        await tester.ensureVisible(activeRow);
        await tester.tap(activeRow);
        await tester.pumpAndSettle();
        final panelButton = find.widgetWithText(PButton, 'Cancel order');
        await _checkDisabledCancelTooltip(
          tester,
          panelButton,
          useMouse: true,
          capture: 'cancel-orders-list-desktop-hover',
        );
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a single market swap uses the Fill 1 timeline', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 930);
    addTearDown(tester.view.reset);
    final now = DateTime.now().toUtc();
    final started = now.subtract(const Duration(minutes: 8));
    final quote = _fundedQuote(
      SwapPair.arrrLtc,
      Decimal.parse('0.0043'),
      side: SwapSide.sellArrr,
    );
    final updates = [
      SwapFillUpdate(SwapFillStage.matching, started),
      SwapFillUpdate(
        SwapFillStage.preparing,
        started.add(const Duration(seconds: 12)),
      ),
      SwapFillUpdate(
        SwapFillStage.awaitingConfirmation,
        started.add(const Duration(minutes: 2)),
      ),
      SwapFillUpdate(
        SwapFillStage.settling,
        now.subtract(const Duration(seconds: 18)),
      ),
    ];
    final intent = SwapIntent(
      id: 'standalone-fill-preview',
      walletId: quote.walletId,
      side: quote.side,
      pair: quote.pair,
      status: SwapIntentStatus.settling,
      createdAt: started,
      updatedAt: now,
      plan: quote.plan,
      marketSwapUuid: 'market-order',
      childSwapUuids: const ['market-order'],
      journal: {
        'orderDispatch': started.toIso8601String(),
        SwapOrderProgress.standaloneFillKey: {
          'progress': SwapFillProgress(
            SwapFillStage.settling,
            startedAt: updates[1].observedAt,
          ).toJournal(),
          'progressHistory': updates
              .map((update) => update.toJournal())
              .toList(),
        },
      },
    );
    await tester.pumpWidget(
      _app(
        _fundedState(quote).copyWith(
          step: SwapUiStep.executing,
          progress: SwapProgressStage.matchingMarketOrder,
          activeIntent: intent,
        ),
        advanced: false,
        usePreviewWallet: true,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Fill 1'), findsOneWidget);
    expect(find.text('0 of 1 settled'), findsOneWidget);
    expect(find.text('Time in step'), findsOneWidget);
    expect(find.text('Back to Swap'), findsOneWidget);
    expect(find.text('Match and settle'), findsNothing);
    final timeline = find.byType(SwapFillTimeline);
    expect(timeline, findsOneWidget);
    expect(
      tester
          .getTopLeft(
            find.descendant(of: timeline, matching: find.text('Settling')),
          )
          .dy,
      lessThan(
        tester.getTopLeft(find.text('Waiting for LTC confirmations')).dy,
      ),
    );
    expect(tester.takeException(), isNull);
    await _capture(tester, 'single-market-swap-fill-timeline');
  });

  for (final (label, size) in [
    ('desktop', const Size(1440, 900)),
    ('phone', const Size(390, 844)),
  ]) {
    testWidgets('reopen an unmatched order on $label', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      final startedAt = DateTime(2026, 12, 7, 16, 8, 45).toUtc();
      final closedAt = startedAt.add(const Duration(seconds: 33));
      final quote = _fundedQuote(SwapPair.arrrLtc, Decimal.parse('0.0043'));
      final intent = SwapIntent(
        id: 'unmatched-order',
        walletId: _previewWallet.id,
        side: SwapSide.buyArrr,
        status: SwapIntentStatus.cancelled,
        createdAt: startedAt,
        updatedAt: closedAt,
        plan: quote.plan,
        marketSwapUuid: 'unmatched-taker',
        journal: {
          SwapOrderProgress.standaloneFillKey: {
            'progress': const SwapFillProgress(SwapFillStage.skipped)
                .toJournal(),
            'progressHistory': [
              SwapFillUpdate(SwapFillStage.matching, startedAt).toJournal(),
              SwapFillUpdate(SwapFillStage.skipped, closedAt).toJournal(),
            ],
          },
        },
      );
      await tester.pumpWidget(
        _app(_fundedState(quote), advanced: false, usePreviewWallet: true),
      );
      final container = ProviderScope.containerOf(
        tester.element(find.byType(SwapScreen)),
      );
      container.read(swapViewModelProvider.notifier).resumeIntent(intent);
      await tester.pumpAndSettle();
      expect(find.text('Cancelled'), findsOneWidget);
      expect(
        find.text('No swap started. Unused funds remain in your swap balance.'),
        findsOneWidget,
      );
      expect(find.text('Cancel unfilled order'), findsNothing);
      expect(find.text('Check recovery'), findsNothing);
      expect(find.text('Done'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _capture(tester, 'unmatched-swap-$label');
    });

    testWidgets('withdrawal recovery outcomes on $label', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      final quote = _fundedQuote(SwapPair.arrrLtc, Decimal.parse('0.0043'));
      final now = DateTime.utc(2026, 12, 4);
      final withdrawal = SwapIntent(
        id: 'saved-withdrawal',
        walletId: quote.walletId,
        side: SwapSide.sellArrr,
        status: SwapIntentStatus.recoveryRequired,
        createdAt: now,
        updatedAt: now,
        plan: quote.plan,
        journal: const {'recoveryWithdrawal': true, 'asset': 'LTC'},
      );
      const unchanged = 'Recovery check complete. The status is unchanged.';
      final state = _fundedState(quote).copyWith(
        step: SwapUiStep.error,
        progress: SwapProgressStage.failed,
        activeIntent: withdrawal.copyWith(
          journal: {
            ...withdrawal.journal,
            SwapIntent.recoveryDeliveryKey: {
              'txHash': 'a' * 64,
              'broadcast': false,
            },
          },
        ),
        progressMessage:
            'Stashi could not confirm whether this withdrawal was sent.\n\n$unchanged',
      );
      await tester.pumpWidget(_app(state, advanced: false));
      await tester.pumpAndSettle();
      expect(find.textContaining(unchanged), findsOneWidget);
      expect(find.textContaining('Funds may still be locked'), findsNothing);
      expect(find.text('Check recovery'), findsOneWidget);
      await _capture(tester, 'withdrawal-recovery-unchanged-$label');

      const unsent =
          'This withdrawal was never sent. Start a new withdrawal from Manage swap funds.';
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        _app(
          state.copyWith(
            step: SwapUiStep.complete,
            activeIntent: withdrawal.copyWith(
              status: SwapIntentStatus.cancelled,
            ),
            progressMessage: unsent,
          ),
          advanced: false,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(unsent), findsOneWidget);
      expect(find.textContaining('Funds may still be locked'), findsNothing);
      expect(find.text('Check recovery'), findsNothing);
      expect(find.text('Done'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _capture(tester, 'withdrawal-never-sent-$label');
      final confirmed = withdrawal.copyWith(
        status: SwapIntentStatus.completed,
        journal: {
          ...withdrawal.journal,
          SwapIntent.recoveryDeliveryKey: {
            'amount': '0.01',
            'broadcast': true,
            'txHash': 'a' * 64,
          },
        },
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        _app(
          SwapViewModelState(history: [confirmed]),
          advanced: false,
          usePreviewWallet: true,
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Recent swaps'));
      await tester.pumpAndSettle();
      expect(find.text('Withdrawal'), findsOneWidget);
      expect(find.textContaining('0.01\u00a0LTC'), findsOneWidget);
      await _capture(tester, 'withdrawal-history-$label');
      final container = ProviderScope.containerOf(
        tester.element(find.byType(SwapScreen)),
      );
      container.read(swapViewModelProvider.notifier).resumeIntent(confirmed);
      await tester.pumpAndSettle();
      expect(find.text('Withdrawal'), findsOneWidget);
      expect(find.text('Confirmed'), findsOneWidget);
      expect(find.text('Swap complete'), findsNothing);
      await _capture(tester, 'withdrawal-confirmed-$label');

      final pending = confirmed.copyWith(status: SwapIntentStatus.settling);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        _app(
          SwapViewModelState(history: [pending], incompleteIntents: [pending]),
          advanced: false,
          usePreviewWallet: true,
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Orders & settlement'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Withdrawal').first);
      await tester.pumpAndSettle();
      expect(find.text('Awaiting confirmation'), findsWidgets);
      await tester.ensureVisible(find.text('Orders & settlement'));
      await tester.pumpAndSettle();
      expect(find.text('Trade amount'), findsNothing);
      await _capture(tester, 'withdrawal-pending-$label');
    });
  }

  for (final (label, size, brightness) in [
    ('desktop', const Size(1280, 920), Brightness.dark),
    ('phone', const Size(390, 844), Brightness.light),
  ]) {
    for (final advanced in [false, true]) {
      final mode = advanced ? 'trade' : 'swap';
      testWidgets('protected depth in $mode on $label', (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = label == 'desktop'
            ? const Size(1440, 1180)
            : const Size(390, 884);
        addTearDown(tester.view.reset);
        final price = Decimal.parse('0.0025');
        final quantity = Decimal.parse('64.5');
        final quote = _fundedQuote(
          SwapPair.arrrLtc,
          price,
          side: SwapSide.sellArrr,
          arrrAmount: quantity,
        );
        final state = _fundedState(quote).copyWith(
          clearQuote: true,
          payAmountText: '100',
          receiveAmountText: '',
          useSwapReceivingAddress: true,
          capNotice: (
            payAmount: quantity,
            fullAmountLimitPercent: Decimal.parse('2.4'),
            balancePercent: null,
          ),
          orderbookBids: [
            SwapOrderbookLevel(priceLtcPerArrr: price, arrrAmount: quantity),
            SwapOrderbookLevel(
              priceLtcPerArrr: Decimal.parse('0.00244'),
              arrrAmount: Decimal.fromInt(80),
            ),
          ],
          orderbookAsks: [
            SwapOrderbookLevel(
              priceLtcPerArrr: Decimal.parse('0.00256'),
              arrrAmount: Decimal.fromInt(110),
            ),
          ],
          orderbookUpdatedAt: DateTime.now().toUtc(),
        );
        await tester.pumpWidget(
          _app(
            state,
            advanced: advanced,
            brightness: brightness,
            usePreviewWallet: true,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('64.5 ARRR within your 1.0% limit'), findsOneWidget);
        if (!advanced) {
          expect(
            tester
                .widgetList<TextField>(find.byType(TextField))
                .any((field) => field.decoration?.hintText == '—'),
            isTrue,
          );
        }
        if (advanced && label == 'desktop') {
          await tester.tap(find.text('Depth').first);
          await tester.pumpAndSettle();
        }
        final adjust = find.text('Adjust limit');
        if (adjust.hitTestable().evaluate().isEmpty) {
          await Scrollable.ensureVisible(
            tester.element(adjust),
            alignment: 0.86,
          );
        }
        await tester.pumpAndSettle();
        await _capture(tester, 'depth-$mode-$label');
        await tester.tap(adjust);
        await tester.pumpAndSettle();
        expect(find.text('Current limit: 1.0%'), findsOneWidget);
        if (!advanced) await _capture(tester, 'depth-limit-$label');
        await tester.tap(find.text('2.4%'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(find.text('64.5 ARRR within your 1.0% limit'), findsOneWidget);
        final use = find.text('Use available amount');
        await tester.ensureVisible(use);
        await tester.tap(use);
        await tester.pump();
        expect(find.text('Adjust limit'), findsNothing);
        expect(find.text('64.5'), findsWidgets);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }

    testWidgets('limited book depth on $label', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      final quote = _fundedQuote(SwapPair.arrrLtc, Decimal.parse('0.0025'));
      final state = _fundedState(quote).copyWith(
        clearQuote: true,
        payAmountText: '1',
        receiveAmountText: '',
        capNotice: (
          payAmount: Decimal.parse('0.12345678'),
          fullAmountLimitPercent: null,
          balancePercent: null,
        ),
      );
      await tester.pumpWidget(
        _app(
          state,
          advanced: false,
          brightness: brightness,
          usePreviewWallet: true,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('No full quote'), findsOneWidget);
      expect(find.textContaining('for the full amount'), findsNothing);
      await _capture(tester, 'depth-thin-$label');
      await tester.pumpWidget(const SizedBox.shrink());
      tester.view.physicalSize = const Size(320, 680);
      await tester.pumpWidget(
        _app(state, advanced: true, scale: 2, usePreviewWallet: true),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Use available amount'), findsOneWidget);
    });

    for (final targeted in [false, true]) {
      final variant = targeted ? 'targeted' : 'standalone';
      testWidgets(
        'manual recovery confirms the selected $variant fill on $label',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = size;
          addTearDown(tester.view.reset);
          final quote = _fundedQuote(SwapPair.arrrLtc, Decimal.parse('0.0043'));
          final now = DateTime.now().toUtc();
          final intent = SwapIntent(
            id: 'manual-recovery',
            walletId: quote.walletId,
            side: quote.side,
            pair: quote.pair,
            status: SwapIntentStatus.refundPending,
            createdAt: now,
            updatedAt: now,
            plan: !targeted
                ? quote.plan
                : quote.plan.withExecutionLegs([
                    SwapExecutionLeg(
                      arrrAmount: Decimal.fromInt(90),
                      relAmount: Decimal.parse('0.387'),
                      priceRelPerArrr: Decimal.parse('0.0043'),
                      orderId: 'first',
                    ),
                    SwapExecutionLeg(
                      arrrAmount: Decimal.fromInt(10),
                      relAmount: Decimal.parse('0.043'),
                      priceRelPerArrr: Decimal.parse('0.0043'),
                      orderId: 'offer',
                    ),
                  ]),
            marketSwapUuid: 'saved-order',
            // Discovery can run in the opposite order to the fill timeline.
            childSwapUuids: targeted
                ? const ['fill-b', 'fill-a']
                : const ['fill-a', 'fill-b'],
            journal: {
              SwapIntent.kdfRecoveryCandidatesKey: ['fill-a', 'fill-b'],
              if (targeted) ...{
                SwapExecutionJournal.legKey(0): {
                  'uuid': 'first',
                  'children': ['fill-a'],
                },
                SwapExecutionJournal.legKey(1): {
                  'uuid': 'second',
                  'children': ['fill-b'],
                },
              },
            },
          );
          final requests = <String>[];
          await tester.pumpWidget(
            _app(
              _fundedState(quote).copyWith(
                step: SwapUiStep.error,
                activeIntent: intent,
                progress: SwapProgressStage.failed,
                executionError: 'Stashi will ask before sending a claim or refund. Network fees may apply.',
              ),
              advanced: false,
              brightness: brightness,
              usePreviewWallet: true,
              onRecoverFill: requests.add,
            ),
          );
          await tester.pumpAndSettle();
          final heading = find.text('Recovery');
          expect(heading, findsOneWidget);
          if (!targeted) {
            expect(
              tester.widget<Text>(heading).style?.color,
              AppColors.of(tester.element(heading)).error,
            );
          }
          expect(find.text('Refund pending'), findsNothing);
          expect(
            find.textContaining('Network fees may apply.'),
            findsOneWidget,
          );
          expect(
            find.textContaining('Funds may still be locked'),
            findsNothing,
          );
          expect(find.text('Done'), findsNothing);
          expect(find.text('Recover funds'), findsNothing);
          expect(find.text('Cancel unfilled order'), findsNothing);
          final recover = find.widgetWithText(PButton, 'Review recovery');
          if (targeted) {
            expect(
              tester.getTopLeft(recover).dy,
              lessThan(tester.getTopLeft(find.text('Order progress')).dy),
            );
          }
          await tester.ensureVisible(recover);
          await _capture(tester, 'swap-manual-recovery-$variant-$label');
          await tester.tap(recover);
          await tester.pumpAndSettle();
          await _capture(tester, 'swap-manual-recovery-select-$variant-$label');
          await tester.tap(
            find.descendant(
              of: find.byType(AlertDialog),
              matching: find.text('Fill 2'),
            ),
          );
          await tester.pumpAndSettle();
          final confirmation = find.byType(AlertDialog);
          expect(
            find.descendant(of: confirmation, matching: find.text('Fill 2')),
            findsOneWidget,
          );
          expect(requests, isEmpty);
          expect(
            find.descendant(
              of: confirmation,
              matching: find.text(
                quote.side == SwapSide.buyArrr
                    ? 'Buy ARRR with LTC'
                    : 'Sell ARRR for LTC',
              ),
            ),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: confirmation,
              matching: find.textContaining('Started at'),
            ),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: confirmation,
              matching: find.text('Trade amount · 0.043 LTC'),
            ),
            targeted ? findsOneWidget : findsNothing,
          );
          await _capture(
            tester,
            'swap-manual-recovery-confirm-$variant-$label',
          );
          await tester.tap(find.widgetWithText(PButton, 'Cancel'));
          await tester.pumpAndSettle();
          expect(requests, isEmpty);

          await tester.tap(recover);
          await tester.pumpAndSettle();
          await tester.tap(
            find.descendant(
              of: find.byType(AlertDialog),
              matching: find.text('Fill 2'),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(
            find.descendant(
              of: confirmation,
              matching: find.widgetWithText(PButton, 'Recover funds'),
            ),
          );
          await tester.pumpAndSettle();
          expect(requests, ['fill-b']);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets('a paused maker can be cancelled and resumes in place', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    final quote = _fundedQuote(SwapPair.arrrLtc, Decimal.parse('0.0043'));
    final now = DateTime.now().toUtc();
    final order = SwapIntent(
      id: 'paused-order',
      walletId: quote.walletId,
      side: quote.side,
      pair: quote.pair,
      status: SwapIntentStatus.limitOrderPlaced,
      createdAt: now,
      updatedAt: now,
      plan: quote.plan,
      limitOrderUuid: 'maker-order',
      journal: const {
        'makerPauses': ['sync', 'confirmations'],
      },
    );
    await tester.pumpWidget(
      _app(
        _fundedState(quote).copyWith(
          activeIntent: order,
          step: SwapUiStep.executing,
          progress: SwapProgressStage.placingLimitRemainder,
        ),
        advanced: true,
        usePreviewWallet: true,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Order paused'), findsOneWidget);
    expect(find.textContaining('ARRR swap wallet to sync'), findsOneWidget);
    expect(
      find.textContaining('pending transactions to confirm'),
      findsOneWidget,
    );
    expect(find.text('Cancel unfilled order'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _capture(tester, 'maker-paused');
    final model = ProviderScope.containerOf(
      tester.element(find.byType(SwapScreen)),
      listen: false,
    ).read(swapViewModelProvider.notifier) as _PreviewSwap;
    model.displayIntent(order.copyWith(journal: const {}));
    await tester.pumpAndSettle();
    expect(find.text('Limit order open'), findsOneWidget);
    expect(find.textContaining('ARRR swap wallet to sync'), findsNothing);
  });

  testWidgets('an order can finish while cancellation is being confirmed', (
    tester,
  ) async {
    final quote = _fundedQuote(SwapPair.arrrLtc, Decimal.parse('0.0043'));
    final now = DateTime.now().toUtc();
    final order = SwapIntent(
      id: 'open-order',
      walletId: quote.walletId,
      side: quote.side,
      pair: quote.pair,
      status: SwapIntentStatus.limitOrderPlaced,
      createdAt: now,
      updatedAt: now,
      plan: quote.plan,
      limitOrderUuid: 'maker-order',
    );
    await tester.pumpWidget(
      _app(
        _fundedState(quote).copyWith(
          activeIntent: order,
          step: SwapUiStep.executing,
          progress: SwapProgressStage.placingLimitRemainder,
        ),
        advanced: true,
        usePreviewWallet: true,
      ),
    );
    await tester.pumpAndSettle();
    final model = ProviderScope.containerOf(
      tester.element(find.byType(SwapScreen)),
      listen: false,
    ).read(swapViewModelProvider.notifier) as _PreviewSwap;
    final cancel = find.text('Cancel unfilled order');
    await tester.ensureVisible(cancel);
    await tester.tap(cancel);
    await tester.pumpAndSettle();
    expect(find.text('Cancel unfilled order?'), findsOneWidget);
    model.displayIntent(order.copyWith(status: SwapIntentStatus.completed));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel order'));
    await tester.pumpAndSettle();
    expect(model.cancellations, 0);
    expect(find.text('Swap complete'), findsOneWidget);
  });

  testWidgets('recovery checks delivery after a confirmed fill', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 930);
    addTearDown(tester.view.reset);
    final quote = _fundedQuote(SwapPair.arrrLtc, Decimal.parse('0.0043'));
    final now = DateTime.now().toUtc();
    const fill = SwapFillProgress(SwapFillStage.settled);
    const recoveryMessage =
        'The fill is confirmed. Stashi could not verify a final transfer fee within the amount you approved. Check recovery to try again.';
    final intent = SwapIntent(
      id: 'checking-delivery-preview',
      childSwapUuids: const ['fill'],
      walletId: quote.walletId,
      side: quote.side,
      pair: quote.pair,
      status: SwapIntentStatus.recoveryRequired,
      createdAt: now.subtract(const Duration(minutes: 8)),
      updatedAt: now,
      plan: quote.plan,
      marketSwapUuid: 'saved-market-order',
      lastError: recoveryMessage,
      journal: {
        SwapOrderProgress.standaloneFillKey: {
          'progress': fill.toJournal(),
          'progressHistory': [SwapFillUpdate(fill.stage, now).toJournal()],
        },
      },
    );
    await tester.pumpWidget(
      _app(
        _fundedState(quote).copyWith(
          step: SwapUiStep.error,
          activeIntent: intent,
          isCheckingRecovery: true,
          progress: SwapProgressStage.failed,
          executionError: recoveryMessage,
        ),
        advanced: false,
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Final settlement pending'), findsOneWidget);
    expect(find.text('1 of 1 settled'), findsOneWidget);
    expect(find.text(recoveryMessage), findsOneWidget);
    expect(find.textContaining('Funds may still be locked'), findsNothing);
    final button = find.widgetWithText(PButton, 'Checking status');
    expect(tester.widget<PButton>(button).loading, isTrue);
    expect(tester.widget<PButton>(button).onPressed, isNull);
    expect(tester.takeException(), isNull);
    await _capture(tester, 'single-swap-recovery-check');

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(
      _app(
        _fundedState(quote).copyWith(
          step: SwapUiStep.error,
          activeIntent: intent,
          progress: SwapProgressStage.failed,
          executionError: recoveryMessage,
        ),
        advanced: false,
        usePreviewWallet: true,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('More actions'));
    await tester.pumpAndSettle();
    await _capture(tester, 'settlement-menu');
    await tester.tap(find.text('Stop automatic settlement'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await _capture(tester, 'settlement-confirmation');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Final settlement pending'), findsOneWidget);

    ProviderScope.containerOf(tester.element(find.byType(SwapScreen)))
        .read(swapViewModelProvider.notifier)
        .resumeIntent(
          intent.copyWith(
            status: SwapIntentStatus.cancelled,
            journal: {...intent.journal, 'automaticSettlementAbandoned': true},
          ),
        );
    await tester.pumpAndSettle();
    expect(find.text('Automatic settlement stopped'), findsOneWidget);
    await _capture(tester, 'settlement-stopped');

    ProviderScope.containerOf(tester.element(find.byType(SwapScreen)))
        .read(swapViewModelProvider.notifier)
        .resumeIntent(
          intent.copyWith(
            status: SwapIntentStatus.cancelled,
            journal: {
              ...intent.journal,
              'automaticSettlementAbandoned': true,
              'manualServiceFee': '0.000009',
              'fee-settlement': {
                'confirmed': true,
                'broadcast': true,
                'txHash': 'a' * 64,
              },
            },
          ),
        );
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Stashi service fee · 0.000009'),
      findsOneWidget,
    );
    await _capture(tester, 'manual-fee-confirmed');

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(
      _app(
        SwapViewModelState(history: [intent], incompleteIntents: [intent]),
        advanced: false,
        usePreviewWallet: true,
      ),
    );
    await tester.pumpAndSettle();
    final pending = find.text('Final settlement pending', skipOffstage: false);
    expect(pending, findsNWidgets(2));
    expect(find.text('Needs attention', skipOffstage: false), findsNothing);
    await tester.ensureVisible(find.text('Recent swaps'));
    await tester.pumpAndSettle();
    await _capture(tester, 'single-swap-settlement-history');

    for (final (label, size, scale) in [
      ('phone', const Size(390, 844), 1.0),
      ('phone-large-text', const Size(320, 844), 2.0),
      ('tablet', const Size(800, 1280), 1.0),
    ]) {
      await tester.pumpWidget(const SizedBox.shrink());
      tester.view.physicalSize = size;
      await tester.pumpWidget(
        _app(
          SwapViewModelState(history: [intent], incompleteIntents: [intent]),
          advanced: false,
          scale: scale,
          usePreviewWallet: true,
        ),
      );
      await tester.pumpAndSettle();
      final status = find.text('Final settlement pending').last;
      await tester.ensureVisible(status);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(status.hitTestable(), findsOneWidget);
      expect(tester.getRect(status).right, lessThanOrEqualTo(size.width));
      await _capture(tester, 'single-swap-settlement-history-$label');
    }
  });

  for (final (label, size, scale, activeFill) in [
    (
      'confirmations-desktop',
      const Size(1440, 900),
      1.0,
      SwapFillStage.awaitingConfirmation,
    ),
    ('matching-desktop', const Size(1440, 900), 1.0, SwapFillStage.matching),
    (
      'matching-window-elapsed',
      const Size(1440, 900),
      1.0,
      SwapFillStage.matching,
    ),
    ('refund-phone', const Size(390, 1080), 1.0, SwapFillStage.refundPending),
    (
      'confirmations-large-text',
      const Size(320, 844),
      2.0,
      SwapFillStage.awaitingConfirmation,
    ),
  ]) {
    testWidgets('saved multi-fill progress at $label', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      final now = DateTime.now().toUtc();
      final startedAt = now.subtract(const Duration(minutes: 18));
      final quote = _fundedQuote(
        SwapPair.arrrLtc,
        Decimal.parse('0.0043'),
        side: SwapSide.sellArrr,
      );
      const count = 82;
      final plan = quote.plan.withExecutionLegs([
        for (var index = 0; index < count; index++)
          SwapExecutionLeg(
            arrrAmount: Decimal.one,
            relAmount: Decimal.parse('0.0043'),
            priceRelPerArrr: Decimal.parse('0.0043'),
            isMaker: false,
          ),
      ]);
      final current = SwapFillProgress(
        activeFill,
        startedAt: activeFill == SwapFillStage.matching
            ? null
            : now.subtract(const Duration(minutes: 1)),
        matchDeadline: activeFill == SwapFillStage.matching
            ? now.add(
                Duration(seconds: label == 'matching-window-elapsed' ? -2 : 24),
              )
            : null,
        refundAvailableAt: activeFill == SwapFillStage.refundPending
            ? now.add(const Duration(minutes: 15))
            : null,
      );
      final refundPending = activeFill == SwapFillStage.refundPending;
      final intent = SwapIntent(
        id: 'multi-fill-preview',
        walletId: quote.walletId,
        side: quote.side,
        pair: quote.pair,
        status: refundPending
            ? SwapIntentStatus.refundPending
            : SwapIntentStatus.settling,
        createdAt: startedAt,
        updatedAt: now,
        plan: plan,
        journal: {
          'orderDispatch': startedAt.toIso8601String(),
          for (var index = 0; index < 23; index++)
            SwapExecutionJournal.legKey(index): {
              'progress': const SwapFillProgress(SwapFillStage.settled)
                  .toJournal(),
              if (label == 'confirmations-desktop' && index < 2)
                'progressHistory': [
                  SwapFillUpdate(SwapFillStage.matching, startedAt).toJournal(),
                  SwapFillUpdate(
                    SwapFillStage.settled,
                    startedAt.add(Duration(minutes: index + 1)),
                  ).toJournal(),
                ],
            },
          SwapExecutionJournal.legKey(23): {'progress': current.toJournal()},
          SwapExecutionJournal.legKey(24): {'skipped': true},
          SwapExecutionJournal.legKey(25): {'skipped': true},
        },
      );
      await tester.pumpWidget(
        _app(
          _fundedState(quote).copyWith(
            step: refundPending ? SwapUiStep.error : SwapUiStep.executing,
            activeIntent: intent,
            progress: refundPending
                ? SwapProgressStage.failed
                : SwapProgressStage.matchingMarketOrder,
            isExecuting: !refundPending,
          ),
          advanced: true,
          scale: scale,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Sell ARRR for LTC'), findsOneWidget);
      expect(find.text('23 of 82 settled'), findsOneWidget);
      expect(find.text('56'), findsOneWidget);
      expect(find.text('Fill 24'), findsOneWidget);
      if (label == 'confirmations-desktop') {
        expect(find.text('Fill 2'), findsOneWidget);
        expect(find.text('Fill 1'), findsNothing);
        final previousFills = find.text('Previous fills');
        await tester.ensureVisible(previousFills);
        await tester.tap(previousFills);
        await tester.pumpAndSettle();
        expect(find.text('Fill 1'), findsOneWidget);
        await tester.tap(previousFills);
        await tester.pumpAndSettle();
      }
      switch (activeFill) {
        case SwapFillStage.awaitingConfirmation:
          expect(find.text('Waiting for LTC confirmations'), findsOneWidget);
        case SwapFillStage.matching:
          if (label == 'matching-window-elapsed') {
            expect(find.text('Checking match result'), findsOneWidget);
            expect(find.textContaining('Match window ends'), findsNothing);
          } else {
            expect(find.textContaining('Match window ends in'), findsOneWidget);
          }
        case SwapFillStage.refundPending:
          expect(find.textContaining('Refund window opens at'), findsOneWidget);
          expect(find.text('Swap refunded'), findsNothing);
        case SwapFillStage.queued ||
            SwapFillStage.preparing ||
            SwapFillStage.settling ||
            SwapFillStage.settled ||
            SwapFillStage.skipped ||
            SwapFillStage.failed ||
            SwapFillStage.refunded ||
            SwapFillStage.checking:
          fail('Unexpected progress test case');
      }
      if (label != 'confirmations-large-text' &&
          label != 'matching-window-elapsed') {
        await _capture(tester, 'order-progress-$label');
      }
      if (!refundPending) {
        expect(
          find.textContaining('Follow this order from Orders & settlement.'),
          findsOneWidget,
        );
        final back = find.text('Back to Trade');
        await tester.ensureVisible(back);
        await tester.tap(back);
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pumpAndSettle();
        expect(find.text('Trade'), findsOneWidget);
        expect(find.text('Order progress'), findsNothing);
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'review refreshes automatically and disables confirmation until a new quote',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1440, 1100);
      addTearDown(tester.view.reset);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final expired = _fundedQuote(
        SwapPair.arrrLtc,
        Decimal.parse('0.00315'),
        arrrAmount: Decimal.fromInt(22),
        createdAt: DateTime.now().toUtc().subtract(const Duration(minutes: 2)),
      );
      await tester.pumpWidget(
        _app(
          _fundedState(expired).copyWith(
            step: SwapUiStep.review,
            arrReceivingAddress: 'pirate1reviewfixture',
            minReceiveAmountText: formatSwapAmount(
              expired.minimumReceiveAmount,
            ),
          ),
          advanced: false,
          usePreviewWallet: true,
        ),
      );
      final model = ProviderScope.containerOf(
        tester.element(find.byType(SwapScreen)),
      ).read(swapViewModelProvider.notifier) as _PreviewSwap;
      final confirm = find.widgetWithText(PButton, 'Confirm swap');
      expect(tester.widget<PButton>(confirm).onPressed, isNull);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(model.reviewRefreshes, 1);
      expect(find.text('Refreshing quote…'), findsOneWidget);
      expect(tester.widget<PButton>(confirm).onPressed, isNull);
      await tester.pumpAndSettle();
      await _capture(tester, 'review-quote-refreshing');

      model.displayFundingState(
        (state) => state.copyWith(
          isQuoting: false,
          reviewRefreshError: 'Fee preview unavailable.',
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      expect(model.reviewRefreshes, 1);
      expect(tester.widget<PButton>(confirm).onPressed, isNull);
      await _capture(tester, 'review-quote-retry');
      await tester.tap(find.widgetWithText(TextButton, 'Retry'));
      await tester.pump();
      expect(model.reviewRefreshes, 2);

      final fresh = _fundedQuote(
        SwapPair.arrrLtc,
        Decimal.parse('0.003168'),
        arrrAmount: Decimal.parse('21.875'),
      );
      model.displayFundingState(
        (state) => state.copyWith(
          quote: fresh,
          receiveAmountText: formatSwapAmount(fresh.plan.expectedReceiveAmount),
          minReceiveAmountText: formatSwapAmount(fresh.minimumReceiveAmount),
          isQuoting: false,
          updatedReviewFields: {
            SwapReviewField.rate,
            SwapReviewField.receive,
            SwapReviewField.minimum,
          },
        ),
      );
      await tester.pump();
      expect(find.textContaining('Quote valid for'), findsOneWidget);
      expect(
        find.text('Quote updated. Review the highlighted changes.'),
        findsOneWidget,
      );
      expect(tester.widget<PButton>(confirm).onPressed, isNotNull);
      await tester.pumpAndSettle();
      await _capture(tester, 'review-quote-updated');
    },
  );

  testWidgets(
    'desktop review dock spans the viewport and keeps fees readable',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1536, 1000);
      addTearDown(tester.view.reset);
      final quote = _fundedQuote(
        SwapPair.arrrLtc,
        Decimal.parse('0.0041381'),
        side: SwapSide.sellArrr,
        arrrAmount: Decimal.fromInt(25),
        keepRelInSwapBalance: false,
        networkFees: [
          for (var fill = 0; fill < 2; fill++) ...[
            SwapFeeAmount(
              asset: SwapAsset.arrr,
              amount: Decimal.parse('0.00001'),
            ),
            SwapFeeAmount(
              asset: SwapAsset.ltc,
              amount: Decimal.parse('0.00000496'),
              paidFromTradingVolume: true,
            ),
            SwapFeeAmount(
              asset: SwapAsset.arrr,
              amount: Decimal.parse('0.00001'),
            ),
          ],
          SwapFeeAmount(
            asset: SwapAsset.ltc,
            amount: Decimal.parse('0.00002'),
            kind: SwapFeeKind.withdrawal,
            paidFromTradingVolume: true,
          ),
        ],
      );
      await tester.pumpWidget(
        _app(
          _fundedState(quote).copyWith(
            step: SwapUiStep.review,
            advancedOrderType: SwapAdvancedOrderType.limit,
            useSwapReceivingAddress: false,
          ),
          advanced: true,
        ),
      );
      await tester.pumpAndSettle();
      final dock = tester.getRect(find.byType(PrimaryActionDock));
      final sheet = tester.getRect(find.byType(SwapReviewSheet));
      final action = tester.getRect(
        find.widgetWithText(PButton, 'Place order'),
      );
      expect(dock.width, 1536);
      expect(action.right, closeTo(sheet.right, 1));
      expect(action.top, greaterThan(dock.top));
      expect(
        find.textContaining(
          'Fills can overlap once earlier payments and fees confirm.',
        ),
        findsNothing,
      );
      await _capture(tester, 'review-order-overview-desktop-dark');
      final fees = find.text('Fee breakdown');
      await tester.ensureVisible(fees);
      await tester.tap(fees);
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.text('Spent network fees are not refundable.'),
      );
      await tester.pumpAndSettle();
      expect(find.text('Service fee: 0.125 ARRR'), findsOneWidget);
      expect(find.textContaining('Protocol fee:'), findsNothing);
      expect(
        find.textContaining('The protocol fee is included in the service fee'),
        findsNothing,
      );
      expect(find.text('Blockchain fee: 0.00004 ARRR'), findsOneWidget);
      expect(find.text('Blockchain fee: 0.00000992 LTC'), findsOneWidget);
      expect(find.textContaining('Blockchain fee:'), findsNWidgets(2));
      expect(find.text('Delivery network fee: 0.00002 LTC'), findsOneWidget);
      expect(
        find.textContaining('Swaps do not have the privacy'),
        findsNothing,
      );
      await _capture(tester, 'review-order-desktop-dark');
      expect(tester.takeException(), isNull);
    },
  );

  for (final advanced in [false, true]) {
    testWidgets(
      'prepared history opens details before cancellation (advanced=$advanced)',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = advanced
            ? const Size(1450, 940)
            : const Size(390, 844);
        addTearDown(tester.view.reset);
        final quote = _fundedQuote(SwapPair.arrrLtc, Decimal.parse('0.0043'));
        final now = DateTime.utc(2026, 12, 10);
        final intent = SwapIntent(
          id: 'prepared-order',
          walletId: _previewWallet.id,
          side: quote.side,
          status: SwapIntentStatus.prepared,
          createdAt: now,
          updatedAt: now,
          plan: quote.plan,
        );
        final restored = SwapIntent.fromJson(intent.toJson());
        await tester.pumpWidget(
          _app(
            SwapViewModelState(
              history: [restored],
              incompleteIntents: [restored],
            ),
            advanced: advanced,
            usePreviewWallet: true,
          ),
        );
        await tester.pumpAndSettle();
        final model = ProviderScope.containerOf(
          tester.element(find.byType(SwapScreen)),
          listen: false,
        ).read(swapViewModelProvider.notifier) as _PreviewSwap;
        final row = find.text('Prepared').last;
        await tester.ensureVisible(row);
        await tester.pumpAndSettle();
        await tester.tap(row);
        await tester.pumpAndSettle();
        final cancel = find.text('Cancel unfilled order');
        expect(cancel, findsOneWidget);
        expect(find.text('Prepared'), findsOneWidget);
        expect(find.textContaining('Trade amount'), findsOneWidget);
        expect(find.text('Swap in progress'), findsNothing);
        expect(model.cancellations, 0);
        await tester.ensureVisible(cancel);
        await tester.pumpAndSettle();
        await _capture(
          tester,
          advanced ? 'prepared-desktop' : 'prepared-phone',
        );
        await tester.tap(cancel);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Keep order'));
        await tester.pumpAndSettle();
        expect(model.cancellations, 0);
        await tester.tap(cancel);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Cancel order'));
        await tester.pumpAndSettle();
        expect(model.cancellations, 1);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'history and open orders both open details and Back returns to Trade',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1450, 940);
      addTearDown(tester.view.reset);
      final quote = _fundedQuote(
        SwapPair.arrrLtc,
        Decimal.parse('0.0041381'),
        side: SwapSide.sellArrr,
      );
      final now = DateTime.utc(2026, 11, 18, 15, 44);
      final intent = SwapIntent(
        id: 'preview-open-order',
        walletId: quote.walletId,
        side: quote.side,
        pair: quote.pair,
        status: SwapIntentStatus.limitOrderPlaced,
        createdAt: now,
        updatedAt: now,
        plan: SwapPlan(
          side: quote.side,
          referencePriceLtcPerArrr: Decimal.parse('0.0041381'),
          limitPriceLtcPerArrr: Decimal.parse('0.0041381'),
          marketArrrAmount: Decimal.zero,
          marketLtcAmount: Decimal.zero,
          remainderArrrAmount: Decimal.parse('263.13473498'),
          remainderLtcAmount: Decimal.parse('1.08846616'),
          slippageCap: Decimal.zero,
          realizedSlippage: Decimal.zero,
          fills: const [],
          appFeeArrrAmount: Decimal.zero,
          keepRelInSwapBalance: true,
        ),
        limitOrderUuid: 'preview-maker-order',
      );
      await tester.pumpWidget(
        _app(
          SwapViewModelState(history: [intent], incompleteIntents: [intent]),
          advanced: true,
          usePreviewWallet: true,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(PopupMenuButton<String>), findsNothing);
      await _capture(tester, 'trade-without-obsolete-menu-desktop-dark');

      final history = find.text('View');
      await tester.ensureVisible(history);
      await tester.pumpAndSettle();
      await _capture(tester, 'orders-and-history-desktop-dark');
      await tester.tap(history);
      await tester.pumpAndSettle();
      expect(find.text('Limit order open'), findsOneWidget);
      expect(find.text('Swap complete'), findsNothing);
      expect(find.text('Trade amount · 263.13473498 ARRR'), findsOneWidget);
      expect(find.text('Limit price · 0.0041381 LTC / ARRR'), findsOneWidget);
      expect(find.text('Cancel unfilled order'), findsOneWidget);
      await _capture(tester, 'open-limit-order-desktop-dark');
      await tester.tap(findMaterialTooltip('Back'));
      await tester.pumpAndSettle();
      expect(find.text('Trade'), findsOneWidget);

      final activeRow = find.text('Sell ARRR/LTC');
      await tester.ensureVisible(activeRow);
      await tester.tap(activeRow);
      await tester.pumpAndSettle();
      final details = find.text('View details');
      await tester.ensureVisible(details);
      await tester.tap(details);
      await tester.pumpAndSettle();
      expect(find.text('Limit order open'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  for (final entry in [
    ('desktop', const Size(1600, 1000), 1.0),
    ('tablet', const Size(900, 1000), 1.0),
    ('phone', const Size(390, 844), 1.0),
    ('phone-large-text', const Size(320, 844), 1.6),
  ]) {
    for (final advanced in [false, true]) {
      testWidgets('${advanced ? 'Trade' : 'Swap'} fits ${entry.$1}', (
        tester,
      ) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = entry.$2;
        addTearDown(tester.view.reset);
        final state = SwapViewModelState(
          payAmountText: '0.25',
          receiveAmountText: '99.9999',
          fundingLtcBalance: Decimal.zero,
          fundingArrrBalance: Decimal.zero,
          fundingVarrrBalance: Decimal.zero,
          orderbookError: 'Could not load the market. Try again.',
          fundingBalanceError: 'ARRR swap activation failed.',
        );
        var fundingRefreshes = 0;
        await tester.pumpWidget(
          _app(
            state,
            advanced: advanced,
            scale: entry.$3,
            onFundingRefresh: () => fundingRefreshes++,
          ),
        );
        await tester.pump(const Duration(milliseconds: 500));
        await _capture(tester, '${advanced ? 'trade' : 'swap'}-${entry.$1}');
        final action = find.widgetWithText(PButton, 'Review swap');
        if (!advanced) {
          expect(action, findsOneWidget);
          expect(tester.widget<PButton>(action).onPressed, isNull);
          expect(find.widgetWithText(TextButton, 'Add LTC'), findsOneWidget);
          final form = tester.getRect(find.byType(SwapComposeCard));
          final button = tester.getRect(action);
          expect(button.width, closeTo(form.width, 0.1));
          expect(button.height, lessThanOrEqualTo(68));
          final error = tester.getRect(
            find.text('ARRR swap activation failed.').first,
          );
          expect(error.top, greaterThanOrEqualTo(form.bottom));
          final retry = tester.getRect(
            find.byKey(const ValueKey('swap-funding-retry')),
          );
          final statusBottom = error.bottom > retry.bottom
              ? error.bottom
              : retry.bottom;
          expect(button.top - statusBottom, lessThanOrEqualTo(28));
          expect(find.byType(SwapAssetIcon), findsAtLeastNWidgets(2));
        } else if (entry.$1 == 'desktop') {
          expect(find.text('Market unavailable'), findsAtLeastNWidgets(1));
          expect(find.text('Market data is stale'), findsNothing);
          expect(find.text('No available orders'), findsNothing);
          expect(find.text('Retry'), findsAtLeastNWidgets(2));
          expect(find.text('0 ARRR'), findsNothing);
          expect(find.byType(SwapPairIcons), findsAtLeastNWidgets(2));
        }
        final fundingRetry = find.byKey(const ValueKey('swap-funding-retry'));
        expect(fundingRetry, findsOneWidget);
        await tester.ensureVisible(fundingRetry);
        await tester.pumpAndSettle();
        expect(
          find.text('ARRR swap activation failed.').first.hitTestable(),
          findsOneWidget,
        );
        final beforeRetry = fundingRefreshes;
        await tester.tap(fundingRetry);
        await tester.pump();
        expect(fundingRefreshes, beforeRetry + 1);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }

  for (final size in [const Size(1600, 1000), const Size(390, 844)]) {
    testWidgets('funded simple quote fits $size', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      final quote = _fundedQuote(SwapPair.arrrLtc, Decimal.parse('0.002502'));
      expect(quote.plan.hasCurrentFeeAssessment, isTrue);
      await tester.pumpWidget(
        _app(_fundedState(quote), advanced: false, usePreviewWallet: true),
      );
      await tester.pump(const Duration(milliseconds: 500));
      await _capture(
        tester,
        'swap-${size.width > 600 ? 'desktop' : 'phone'}-ready',
      );
      final action = find.widgetWithText(PButton, 'Review swap');
      expect(tester.widget<PButton>(action).onPressed, isNotNull);
      expect(find.text('ARRR swap activation failed.'), findsNothing);
      await tester.ensureVisible(action);
      expect(action.hitTestable(), findsOneWidget);
      if (size.width > 600) {
        final fees = find.text('Rate and fees');
        await tester.ensureVisible(fees);
        await tester.tap(fees);
        await tester.pumpAndSettle();
        expect(find.text('Costs'), findsOneWidget);
        expect(
          find.textContaining('0.5% applies to matched taker amounts'),
          findsNothing,
        );
        await _capture(tester, 'swap-rate-and-fees');
        await tester.ensureVisible(action);
        await tester.tap(action);
        await tester.pumpAndSettle();
        final confirm = find.widgetWithText(PButton, 'Confirm swap');
        expect(tester.widget<PButton>(confirm).onPressed, isNotNull);
        expect(find.text(_previewReceiveAddress), findsOneWidget);
        await _capture(tester, 'swap-review-desktop');
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets(
    'quick amount preview keeps other sizes tappable and review disabled',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1440, 1050);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        _app(
          SwapViewModelState(
            fundingLtcBalance: Decimal.parse('0.06817338'),
            isQuoting: true,
            pendingQuickAmount: (
              percent: 50,
              budget: Decimal.parse('0.03408669'),
              grossReceive: Decimal.parse('10.80527031'),
            ),
          ),
          advanced: false,
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Budget including fees'), findsOneWidget);
      expect(find.text('Estimated receive before fees'), findsOneWidget);
      expect(find.text('0.03408669'), findsOneWidget);
      expect(find.text('10.80527031'), findsOneWidget);
      final review = find.widgetWithText(PButton, 'Checking fees…');
      expect(tester.widget<PButton>(review).onPressed, isNull);
      final max = find.widgetWithText(TextButton, 'Max');
      await tester.tap(max);
      final model = ProviderScope.containerOf(
        tester.element(find.byType(SwapScreen)),
      ).read(swapViewModelProvider.notifier) as _PreviewSwap;
      expect(model.balancePortions, [100]);
      await _capture(tester, 'swap-quick-amounts-checking-fees');
    },
  );

  testWidgets('a quick amount replaces a selected longer input in one form', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 930);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      _app(
        SwapViewModelState(
          payAmountText: '0.01234567',
          fundingLtcBalance: Decimal.parse('0.0004'),
        ),
        advanced: false,
      ),
    );
    await tester.pump();
    final input = find.byType(EditableText).first;
    await tester.showKeyboard(input);
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: '0.01234567',
        selection: TextSelection(baseOffset: 0, extentOffset: 10),
      ),
    );
    await tester.pump();
    final model = ProviderScope.containerOf(
      tester.element(find.byType(SwapScreen)),
    ).read(swapViewModelProvider.notifier) as _PreviewSwap;
    model.displayFundingState(
      (state) => state.copyWith(
        isQuoting: true,
        pendingQuickAmount: (
          percent: 25,
          budget: Decimal.parse('0.0001'),
          grossReceive: null,
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.byType(SwapComposeCard), findsOneWidget);
    expect(tester.widget<EditableText>(input).controller.selection.end, 6);

    model.displayFundingState(
      (state) => state.copyWith(
        payAmountText: '',
        isQuoting: false,
        quoteError: 'This trade is too small. Increase the LTC amount to at least 0.000546.',
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(SwapComposeCard), findsOneWidget);
    await _capture(tester, 'single-swap-form-after-quick-amount-error');
  });

  testWidgets(
    'simple Swap shows the selected spendable balance and four quick amounts',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 844);
      addTearDown(tester.view.reset);
      var refreshes = 0;
      await tester.pumpWidget(
        _app(
          SwapViewModelState(
            fundingLtcBalance: Decimal.parse('0.24'),
            fundingVarrrBalance: Decimal.parse('56.25'),
          ),
          advanced: false,
          scale: 1.6,
          onFundingRefresh: () => refreshes++,
        ),
      );
      await tester.pumpAndSettle();
      final model = ProviderScope.containerOf(
        tester.element(find.byType(SwapScreen)),
      ).read(swapViewModelProvider.notifier) as _PreviewSwap;
      final card = find.byType(SwapComposeCard);
      expect(
        find.descendant(of: card, matching: find.text('0.24 LTC available')),
        findsOneWidget,
      );
      await _capture(tester, 'swap-quick-amounts-large-text');
      final max = find.widgetWithText(TextButton, 'Max');
      for (final text in ['25%', '50%', '75%', 'Max']) {
        final button = find.widgetWithText(TextButton, text);
        await tester.ensureVisible(button);
        expect(tester.getSize(button).height, greaterThanOrEqualTo(44));
        await tester.tap(button);
      }
      expect(model.balancePortions, [25, 50, 75, 100]);

      model.displayFundingState(
        (state) => state.copyWith(pair: SwapPair.arrrVarrr),
      );
      await tester.pumpAndSettle();
      expect(find.text('56.25 vARRR available'), findsOneWidget);
      expect(find.text('0.24 LTC available'), findsNothing);
      expect(find.widgetWithText(TextButton, 'Add vARRR'), findsOneWidget);

      model.displayFundingState(
        (state) => state.copyWith(fundingVarrrBalance: Decimal.zero),
      );
      await tester.pumpAndSettle();
      expect(find.text('0 vARRR available'), findsOneWidget);
      expect(tester.widget<TextButton>(max).onPressed, isNull);

      model.displayFundingState(
        (state) => state.copyWith(unavailableFundingAssets: {SwapAsset.varrr}),
      );
      await tester.pumpAndSettle();
      expect(find.text('0 vARRR available'), findsNothing);
      expect(find.text('Could not read vARRR swap balance.'), findsOneWidget);
      expect(tester.widget<TextButton>(max).onPressed, isNull);
      final retry = find.byKey(const ValueKey('swap-funding-retry'));
      final beforeRetry = refreshes;
      await tester.ensureVisible(retry);
      await tester.tap(retry);
      await tester.pump();
      expect(refreshes, beforeRetry + 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final (label, size, brightness, advanced, palette) in [
    ('swap-desktop-dark', const Size(1440, 900), Brightness.dark, false, null),
    ('swap-phone-light', const Size(390, 844), Brightness.light, false, null),
    (
      'trade-phone-gold',
      const Size(390, 844),
      Brightness.dark,
      true,
      pirateGoldDarkPalette,
    ),
  ]) {
    testWidgets('market balance shortfall suggests Max on $label', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        _app(
          SwapViewModelState(
            side: SwapSide.sellArrr,
            payAmountText: '1',
            fundingArrrBalance: Decimal.one,
            useSwapReceivingAddress: true,
          ),
          advanced: advanced,
          brightness: brightness,
          palette: palette,
          usePreviewWallet: true,
        ),
      );
      await tester.pumpAndSettle();
      final model = ProviderScope.containerOf(
        tester.element(find.byType(SwapScreen)),
      ).read(swapViewModelProvider.notifier) as _PreviewSwap;
      final max = find.widgetWithText(TextButton, 'Max');
      final action = find.widgetWithText(PButton, 'Use Max');
      final warning = find.text('Fees put this amount over your balance.');
      final colors = AppColors.of(tester.element(max));
      final style = tester.widget<TextButton>(max).style!;
      expect(style.foregroundColor!.resolve({}), colors.warning);
      expect(style.backgroundColor!.resolve({}), colors.warningBackground);
      expect(style.side!.resolve({})!.color, colors.warning);
      expect(warning, findsOneWidget);
      expect(action, findsOneWidget);
      await _capture(tester, 'use-max-suggested-$label');
      await tester.ensureVisible(action);
      await tester.tap(action);
      await tester.ensureVisible(max);
      await tester.tap(max);
      expect(model.balancePortions, [100, 100]);

      final quote = _fundedQuote(
        SwapPair.arrrLtc,
        Decimal.parse('0.00288'),
        side: SwapSide.sellArrr,
        arrrAmount: Decimal.parse('0.9938'),
        networkFees: [
          SwapFeeAmount(
            asset: SwapAsset.arrr,
            amount: Decimal.parse('0.001231'),
          ),
          SwapFeeAmount(
            asset: SwapAsset.ltc,
            amount: Decimal.parse('0.00003'),
            paidFromTradingVolume: true,
          ),
        ],
      );
      model.displayFundingState(
        (state) => state.copyWith(
          quote: quote,
          appliedMaxBalance: Decimal.one,
          payAmountText: formatSwapAmount(quote.plan.marketPayAmount),
          receiveAmountText: formatSwapAmount(quote.plan.expectedReceiveAmount),
          ltcPayoutAddress: _fundedState(quote).ltcPayoutAddress,
        ),
      );
      await tester.pumpAndSettle();
      final scheme = Theme.of(tester.element(max)).colorScheme;
      expect(
        tester.widget<TextButton>(max).style!.backgroundColor!.resolve({}),
        scheme.primary,
      );
      expect(warning, findsNothing);
      expect(action, findsNothing);
      expect(find.text('Total you pay'), findsOneWidget);
      final review = find.widgetWithText(
        PButton,
        advanced ? 'Sell ARRR' : 'Review swap',
      );
      expect(review, findsOneWidget);
      expect(tester.widget<PButton>(review).onPressed, isNotNull);
      if (!advanced) {
        final receiveAmount = formatSwapAmount(
          quote.plan.expectedReceiveAmount,
        );
        final field = find.byWidgetPredicate(
          (widget) =>
              widget is TextField && widget.controller?.text == receiveAmount,
        );
        final context = tester.element(field);
        final width = TextPainter.computeWidth(
          text: TextSpan(
            text: receiveAmount,
            style: tester.widget<TextField>(field).style,
          ),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        );
        expect(width, lessThanOrEqualTo(tester.getSize(field).width));
      }
      expect(tester.takeException(), isNull);
      await _capture(tester, 'use-max-applied-$label');
    });
  }

  for (final (label, size) in [
    ('phone', const Size(390, 844)),
    ('desktop', const Size(1280, 920)),
  ]) {
    testWidgets('available balances explain order reservations on $label', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      final quote = _fundedQuote(SwapPair.arrrLtc, Decimal.parse('0.002502'));
      final now = DateTime.now().toUtc();
      final order = SwapIntent(
        id: 'reserved-order',
        walletId: quote.walletId,
        side: quote.side,
        status: SwapIntentStatus.marketSwapStarted,
        marketSwapUuid: 'matching',
        createdAt: now,
        updatedAt: now,
        plan: quote.plan,
        acceptedQuote: quote,
      );
      await tester.pumpWidget(
        _app(
          _fundedState(quote).copyWith(
            incompleteIntents: [order],
            fundingLtcBalance: Decimal.fromInt(100) - order.requestedPayAmount,
            heldFundingBalances: {
              SwapAsset.arrr: Decimal.fromInt(12),
              SwapAsset.ltc: order.requestedPayAmount,
            },
            fundingArrrBalance: Decimal.zero,
          ),
          advanced: false,
        ),
      );
      final manage = find.text('Manage swap funds');
      await tester.ensureVisible(manage);
      await tester.tap(manage);
      await tester.pumpAndSettle();
      await tester.ensureVisible(manage);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Available balances exclude').hitTestable(),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      expect(find.textContaining('On hold: 12 ARRR'), findsOneWidget);
      await _capture(tester, 'available-after-orders-$label');
    });
  }

  testWidgets('the funding panel explains how to review reserved funds', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    final quote = _fundedQuote(SwapPair.arrrLtc, Decimal.parse('0.002502'));
    const message =
        'A pending order reserves this asset. Open the order and check recovery or review More actions.';
    await tester.pumpWidget(
      _app(
        _fundedState(quote).copyWith(fundingActionMessage: message),
        advanced: false,
      ),
    );
    final manage = find.text('Manage swap funds');
    await tester.ensureVisible(manage);
    await tester.tap(manage);
    await tester.pumpAndSettle();
    await tester.ensureVisible(manage);
    await tester.pumpAndSettle();
    expect(find.text(message), findsOneWidget);
    expect(find.text(message).hitTestable(), findsOneWidget);
    await _capture(tester, 'swap-reserved-phone');
  });

  testWidgets(
    'funding shows available balances and retains explicit withdrawal',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.reset);
      final quote = _fundedQuote(SwapPair.arrrLtc, Decimal.parse('0.002502'));
      await tester.pumpWidget(
        _app(
          _fundedState(quote),
          advanced: false,
          brightness: Brightness.light,
        ),
      );
      final manage = find.text('Manage swap funds');
      await tester.ensureVisible(manage);
      expect(find.text('Available balances'), findsOneWidget);
      await tester.tap(manage);
      await tester.pumpAndSettle();
      final withdraw = find.widgetWithText(PButton, 'Withdraw');
      await tester.ensureVisible(withdraw);
      await tester.pumpAndSettle();
      await _capture(tester, 'swap-phone-manage-funds');
      expect(withdraw.hitTestable(), findsOneWidget);
      expect(find.text('Move ARRR to Stashi'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final (label, size, brightness, palette, scale) in [
    ('desktop-dark', const Size(1440, 930), Brightness.dark, null, 1.0),
    ('tablet-light', const Size(820, 1050), Brightness.light, null, 1.0),
    (
      'phone-pirate-gold',
      const Size(390, 844),
      Brightness.dark,
      pirateGoldDarkPalette,
      1.0,
    ),
    ('phone-large-text', const Size(320, 844), Brightness.light, null, 1.6),
  ]) {
    testWidgets('withdrawal dialog fits the Swap screen on $label', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        _app(
          SwapViewModelState(
            side: SwapSide.sellArrr,
            fundingArrrBalance: Decimal.parse('25.94590409'),
            fundingLtcBalance: Decimal.parse('0.06817338'),
            fundingVarrrBalance: Decimal.zero,
          ),
          advanced: false,
          usePreviewWallet: true,
          brightness: brightness,
          palette: palette,
          scale: scale,
        ),
      );
      final manage = find.text('Manage swap funds');
      await tester.ensureVisible(manage);
      await tester.tap(manage);
      await tester.pumpAndSettle();
      final withdraw = find.widgetWithText(PButton, 'Withdraw');
      await tester.ensureVisible(withdraw);
      await tester.pumpAndSettle();
      if (scale > 1) {
        expect(find.text('25.94590409'), findsOneWidget);
        await _capture(tester, 'withdrawal-funding-large-text');
      }
      await tester.tap(withdraw);
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('ARRR'),
        ),
      );
      await tester.pumpAndSettle();
      final dialog = find.byKey(const ValueKey('swap-withdrawal-dialog'));
      final address = find
          .descendant(of: dialog, matching: find.byType(TextField))
          .first;
      await tester.enterText(address, _previewReceiveAddress);
      await tester.tap(find.descendant(of: dialog, matching: find.text('Max')));
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      final editable = tester
          .state<EditableTextState>(
            find.descendant(of: address, matching: find.byType(EditableText)),
          )
          .renderEditable;
      final addressStart = editable.getLocalRectForCaret(
        const TextPosition(offset: 0),
      );
      final addressEnd = editable.getLocalRectForCaret(
        TextPosition(offset: _previewReceiveAddress.length),
      );
      // The caret can extend a fraction of a pixel beyond the text line.
      expect(addressStart.top, greaterThanOrEqualTo(-1));
      expect(addressEnd.bottom, lessThanOrEqualTo(editable.size.height + 1));
      await tester.ensureVisible(address);
      await tester.pumpAndSettle();
      expect(
        find
            .descendant(
              of: dialog,
              matching: find.widgetWithText(PButton, 'Withdraw'),
            )
            .hitTestable(),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await _capture(tester, 'withdrawal-$label');
    });
  }

  for (final (label, size, scale) in [
    ('desktop', const Size(1440, 1000), 1.0),
    ('tablet', const Size(820, 1180), 1.0),
    ('trade-desktop', const Size(1440, 1000), 1.0),
    ('phone', const Size(390, 844), 1.0),
    ('phone-large-text', const Size(360, 800), 1.6),
  ]) {
    testWidgets('ARRR activation fits the funding card on $label', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      final activation = ValueNotifier<KdfArrrActivationProgress?>((
        phase: KdfArrrActivationPhase.downloading,
        percent: 42,
      ));
      var refreshes = 0;
      addTearDown(activation.dispose);
      await tester.pumpWidget(
        _app(
          SwapViewModelState(
            side: label == 'phone-large-text'
                ? SwapSide.sellArrr
                : SwapSide.buyArrr,
            isLoadingFundingBalance: true,
            unavailableFundingAssets: const {SwapAsset.arrr},
            fundingLtcBalance: Decimal.zero,
            fundingVarrrBalance: Decimal.zero,
          ),
          advanced: label == 'trade-desktop',
          brightness: label == 'desktop' ? Brightness.light : Brightness.dark,
          usePreviewWallet: true,
          swapEngine: _PreviewActivationEngine(activation),
          onFundingRefresh: () => refreshes++,
          disableAnimations: label == 'phone-large-text',
          scale: scale,
        ),
      );
      final statusLink = find.byKey(const ValueKey('arrr-swap-funding-status'));
      expect(
        find.descendant(
          of: statusLink,
          matching: find.text('Downloading ARRR blocks'),
        ),
        findsOneWidget,
      );
      expect(find.text('42%'), findsNothing);
      await tester.ensureVisible(statusLink);
      await tester.pumpAndSettle();
      await _capture(tester, 'arrr-status-link-$label');
      final beforeDetails = refreshes;
      await tester.tap(statusLink);
      await tester.pumpAndSettle();
      expect(refreshes, beforeDetails);

      final details = find.byType(SwapFundingBalanceCard);
      final download = find.descendant(
        of: details,
        matching: find.text('Downloading ARRR blocks'),
      );
      final deposit = find.widgetWithText(PButton, 'Deposit');
      final withdraw = find.widgetWithText(PButton, 'Withdraw');
      expect(find.text('42%').hitTestable(), findsOneWidget);
      expect(find.text('Balance unavailable'), findsNothing);
      expect(deposit.hitTestable(), findsOneWidget);
      expect(withdraw.hitTestable(), findsOneWidget);
      if (!label.startsWith('phone')) {
        expect(
          tester.getRect(download).right,
          lessThan(tester.getRect(deposit).left),
        );
        expect(
          tester.getRect(download).bottom,
          greaterThan(tester.getRect(deposit).top),
        );
      } else {
        expect(
          tester.getRect(download).bottom,
          lessThan(tester.getRect(deposit).top),
        );
      }
      await _capture(tester, 'arrr-activation-$label');

      activation.value = (
        phase: KdfArrrActivationPhase.retrying,
        percent: null,
      );
      await tester.pump();
      expect(find.text('Retrying ARRR sync'), findsNWidgets(2));
      expect(find.text('42%'), findsNothing);
      expect(deposit.hitTestable(), findsOneWidget);
      expect(withdraw.hitTestable(), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 500));
      await _capture(tester, 'arrr-retrying-$label');

      activation.value = (phase: KdfArrrActivationPhase.scanning, percent: 68);
      await tester.pumpAndSettle();
      expect(find.text('Scanning ARRR blocks'), findsNWidgets(2));
      expect(find.text('68%'), findsOneWidget);
      activation.value = (phase: KdfArrrActivationPhase.failed, percent: null);
      await tester.pumpAndSettle();
      final refresh = find.byKey(const ValueKey('swap-funding-details-retry'));
      if (label == 'phone') {
        final manage = find.text('Manage swap funds');
        await tester.ensureVisible(manage);
        await tester.tap(manage);
        await tester.pumpAndSettle();
        expect(refresh, findsNothing);
        await tester.ensureVisible(statusLink);
        await tester.tap(statusLink);
        await tester.pumpAndSettle();
        expect(refresh.hitTestable(), findsOneWidget);
        expect(refreshes, beforeDetails);
      }
      await tester.ensureVisible(refresh);
      await tester.pumpAndSettle();
      final previousRefreshes = refreshes;
      await tester.tap(refresh);
      expect(refreshes, previousRefreshes + 1);

      final vm = ProviderScope.containerOf(
        tester.element(find.byType(SwapScreen)),
      ).read(swapViewModelProvider.notifier) as _PreviewSwap;
      vm.displayFundingState(
        (state) => state.copyWith(isLoadingFundingBalance: false),
      );
      await tester.pumpAndSettle();
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.text('Balance unavailable'), findsNothing);
      expect(
        find.text('Could not prepare ARRR swap balance.'),
        findsNWidgets(2),
      );
      await _capture(tester, 'arrr-setup-failed-$label');

      activation.value = null;
      await tester.pump();
      expect(find.text('Scanning ARRR blocks'), findsNothing);
      expect(find.text('Could not read ARRR swap balance.'), findsNWidgets(2));
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets(
    'desktop Trade requires consent before reducing Max to the available depth',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1560, 1120);
      addTearDown(tester.view.reset);
      final bestBid = Decimal.parse('0.00271366');
      final capacity = Decimal.parse('275.62');
      final quote = _fundedQuote(
        SwapPair.arrrLtc,
        bestBid,
        side: SwapSide.sellArrr,
        arrrAmount: capacity,
      );
      final ticket = _fundedState(quote).copyWith(
        fundingArrrBalance: Decimal.parse('351.2516'),
        clearQuote: true,
        payAmountText: '351.2516',
        capNotice: (
          payAmount: capacity,
          fullAmountLimitPercent: Decimal.parse('2.4'),
          balancePercent: 100,
        ),
        receiveAmountText: '',
        orderbookBids: [
          SwapOrderbookLevel(priceLtcPerArrr: bestBid, arrrAmount: capacity),
          SwapOrderbookLevel(
            priceLtcPerArrr: Decimal.parse('0.0026509'),
            arrrAmount: Decimal.parse('563.99'),
          ),
        ],
        orderbookAsks: [
          SwapOrderbookLevel(
            priceLtcPerArrr: Decimal.parse('0.0034174309173402460592'),
            arrrAmount: Decimal.parse('122.19'),
          ),
          SwapOrderbookLevel(
            priceLtcPerArrr: Decimal.parse('0.0034832'),
            arrrAmount: Decimal.parse('261.7'),
          ),
        ],
        orderbookUpdatedAt: DateTime.now().toUtc(),
      );
      await tester.pumpWidget(_app(ticket, advanced: true));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Depth').first);
      await tester.pumpAndSettle();
      expect(find.textContaining('Try 2.4%'), findsOneWidget);
      expect(find.text('Use available amount'), findsOneWidget);
      final action = find.widgetWithText(PButton, 'Sell ARRR');
      expect(tester.widget<PButton>(action).onPressed, isNull);
      await _capture(tester, 'trade-market-max');

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        _app(
          ticket.copyWith(
            clearQuote: true,
            clearCapNotice: true,
            payAmountText: '',
            receiveAmountText: '',
          ),
          advanced: true,
          usePreviewWallet: true,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Depth').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Market'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Limit').last);
      await tester.pumpAndSettle();
      expect(find.text('0.00306555'), findsOneWidget);
      await _capture(tester, 'trade-limit-default');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a sell shows its pair rate with swap-balance funding and an explicit destination choice',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1600, 1000);
      addTearDown(tester.view.reset);
      final quote = _fundedQuote(
        SwapPair.arrrLtc,
        Decimal.parse('0.0039'),
        side: SwapSide.sellArrr,
      );
      await tester.pumpWidget(
        _app(
          _fundedState(quote)
              .copyWith(fundingArrrBalance: Decimal.fromInt(125)),
          advanced: true,
          brightness: Brightness.light,
        ),
      );
      await tester.pumpAndSettle();
      final rate = formatSwapAmount(quote.plan.effectiveMarketPriceRelPerArrr!);
      expect(find.text('1 ARRR ≈ $rate LTC'), findsOneWidget);
      expect(find.text('Total you pay'), findsOneWidget);
      expect(find.text('Total debit'), findsNothing);
      final sellAction = find.widgetWithText(PButton, 'Sell ARRR');
      expect(
        AppColors.of(tester.element(sellAction)).gradientAStart,
        SwapMarketColors.of(tester.element(sellAction)).sell,
      );
      expect(find.text('Available for swaps: 125 ARRR'), findsOneWidget);
      expect(find.text('Wallet 250 ARRR'), findsNothing);
      expect(find.text('Transfer from Stashi'), findsNothing);
      expect(find.text('Funding method'), findsNothing);
      expect(find.text('Swap balance'), findsWidgets);
      expect(find.text('Add ARRR'), findsOneWidget);
      await _capture(tester, 'trade-desktop-sell-ticket');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'a trade updates its balance and distinguishes a failed read from zero',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1600, 1050);
      addTearDown(tester.view.reset);
      final quote = _fundedQuote(
        SwapPair.arrrLtc,
        Decimal.parse('0.0039'),
        side: SwapSide.sellArrr,
      );
      await tester.pumpWidget(
        _app(
          _fundedState(quote).copyWith(
            fundingArrrBalance: Decimal.parse('351.2516'),
            orderbookBids: [
              for (final (price, amount) in [
                ('0.0039', 122),
                ('0.00386', 230),
                ('0.0038', 450),
              ])
                SwapOrderbookLevel(
                  priceLtcPerArrr: Decimal.parse(price),
                  arrrAmount: Decimal.fromInt(amount),
                ),
            ],
            orderbookAsks: [
              for (final (price, amount) in [
                ('0.00396', 181),
                ('0.00402', 330),
                ('0.0041', 257),
              ])
                SwapOrderbookLevel(
                  priceLtcPerArrr: Decimal.parse(price),
                  arrrAmount: Decimal.fromInt(amount),
                ),
            ],
            orderbookUpdatedAt: DateTime.now().toUtc(),
          ),
          advanced: true,
        ),
      );
      await tester.pumpAndSettle();
      final screen = tester.element(find.byType(SwapScreen));
      await tester.tap(find.text('Depth').first);
      await tester.pumpAndSettle();
      final model = ProviderScope.containerOf(
        screen,
      ).read(swapViewModelProvider.notifier) as _PreviewSwap;
      expect(find.text('Available for swaps: 351.2516 ARRR'), findsOneWidget);

      model.displayArrrBalance(Decimal.parse('100.625'));
      await tester.pumpAndSettle();
      expect(find.text('Available for swaps: 100.625 ARRR'), findsOneWidget);
      expect(find.text('Available for swaps: 351.2516 ARRR'), findsNothing);
      final action = find.widgetWithText(PButton, 'Sell ARRR');
      expect(tester.widget<PButton>(action).onPressed, isNotNull);
      await _capture(tester, 'trade-updated-swap-balance');

      model.displayArrrBalance(null);
      await tester.pumpAndSettle();
      expect(find.text('Available for swaps: 0 ARRR'), findsNothing);
      expect(find.text('Available for swaps: 100.625 ARRR'), findsNothing);
      expect(find.text('Could not read ARRR swap balance.'), findsOneWidget);
      expect(tester.widget<PButton>(action).onPressed, isNull);
      await _capture(tester, 'trade-unavailable-swap-balance');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final (label, brightness, size) in [
    ('desktop-dark', Brightness.dark, const Size(1600, 1200)),
    ('desktop-light', Brightness.light, const Size(1600, 1120)),
    ('phone-dark', Brightness.dark, const Size(390, 1000)),
    ('live-inverse-desktop-dark', Brightness.dark, const Size(1600, 1360)),
    ('live-depth-desktop-dark', Brightness.dark, const Size(1600, 1360)),
  ]) {
    testWidgets('limit order explains matching and remainder at $label', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      final liveInverse = label.startsWith('live-inverse');
      final liveDepth = label.startsWith('live-depth');
      final bids = liveInverse || liveDepth
          ? parseKdfOrderbook(
              Map<String, dynamic>.from(
                jsonDecode(
                  File(
                    liveDepth
                        ? 'test/fixtures/swaps/kdf_8762_first_two_bids.json'
                        : 'test/fixtures/swaps/kdf_8762_inverse_bids.json',
                  ).readAsStringSync(),
                ) as Map,
              ),
            ).bids
          : [
              for (final (index, amount, price) in [
                (1, '40', '0.0045'),
                (2, '30', '0.0043'),
              ])
                SwapOrderbookLevel(
                  priceLtcPerArrr: Decimal.parse(price),
                  arrrAmount: Decimal.parse(amount),
                  orderId: '00000000-0000-4000-8000-00000000000$index',
                  raw: const {'base_min_volume': '1', 'is_mine': false},
                ),
            ];
      final limit = liveDepth
          ? '0.0041381'
          : (liveInverse ? '0.0043669' : '0.0043');
      var plan = const SwapQuoteEngine().planLimit(
        side: SwapSide.sellArrr,
        pair: SwapPair.arrrLtc,
        amount: liveDepth
            ? Decimal.parse('263.13473498')
            : Decimal.fromInt(liveInverse ? 100 : 80),
        price: Decimal.parse(limit),
        offers: bids,
        keepRelInSwapBalance: true,
      );
      final legs = [
        for (final leg in plan.executionLegs)
          leg.withFees(
            const SwapFeePolicy().assessExecuted(
              payAsset: SwapAsset.arrr,
              executedPayAmount: leg.arrrAmount,
              isMaker: leg.isMaker,
              protocolFee: SwapFeeAmount(
                asset: SwapAsset.arrr,
                kind: SwapFeeKind.protocol,
                amount: leg.isMaker
                    ? Decimal.zero
                    : (leg.arrrAmount / Decimal.fromInt(777))
                          .toDecimal(scaleOnInfinitePrecision: 16)
                          .ceil(scale: 8),
              ),
              networkFees: [
                SwapFeeAmount(
                  asset: SwapAsset.arrr,
                  amount: Decimal.parse('0.00001'),
                ),
              ],
            ),
          ),
      ];
      plan = plan.withExecutionLegs(legs);
      final fee = const SwapFeePolicy().assessExecuted(
        payAsset: SwapAsset.arrr,
        executedPayAmount: plan.plannedPayAmount,
        takerPayAmount: plan.takerPayAmount,
        protocolFee: SwapFeeAmount(
          asset: SwapAsset.arrr,
          kind: SwapFeeKind.protocol,
          amount: legs.fold(
            Decimal.zero,
            (sum, leg) => sum + leg.feeAssessment!.protocolFee.amount,
          ),
        ),
        networkFees: [
          for (final leg in legs) ...leg.feeAssessment!.networkFees,
          SwapFeeAmount(
            asset: SwapAsset.arrr,
            amount: Decimal.parse('0.00001'),
            source: 'app_fee_transfer',
          ),
        ],
      );
      plan = plan.withFeeAssessment(fee);
      expect(plan.hasCurrentFeeAssessment, isTrue);
      final quote = SwapQuote(
        walletId: 'layout-test-wallet',
        side: SwapSide.sellArrr,
        baseAsset: SwapAsset.arrr,
        relAsset: SwapAsset.ltc,
        requestedLtcAmount: plan.marketRelAmount,
        fees: SwapFeeBreakdown(assessment: fee),
        plan: plan,
        minimumReceiveOverride: Decimal.parse('0.344'),
        createdAt: DateTime.now().toUtc(),
      );
      await tester.pumpWidget(
        _app(
          _fundedState(quote).copyWith(
            advancedOrderType: SwapAdvancedOrderType.limit,
            limitPriceText: limit,
            fundingArrrBalance: liveDepth ? Decimal.fromInt(350) : null,
            orderbookBids: bids,
            orderbookAsks: [
              SwapOrderbookLevel(
                priceLtcPerArrr: Decimal.parse('0.004'),
                arrrAmount: Decimal.fromInt(20),
              ),
            ],
            orderbookUpdatedAt: DateTime.now().toUtc(),
          ),
          advanced: true,
          brightness: brightness,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Match existing offers'), findsOneWidget);
      expect(
        find.textContaining(
          'Fills can overlap once earlier payments and fees confirm.',
        ),
        findsOneWidget,
      );
      expect(
        find.text(liveDepth ? 'Stays in swap balance' : 'Post to order book'),
        findsOneWidget,
      );
      expect(find.text('Selected depth'), findsNothing);
      if (liveDepth) {
        expect(find.text('263.13473498'), findsOneWidget);
        expect(find.text('82 atomic swaps'), findsOneWidget);
        expect(find.text('Service fee'), findsOneWidget);
        final action = tester.widget<PButton>(
          find.widgetWithText(PButton, 'Sell ARRR'),
        );
        expect(action.onPressed, isNotNull);
        final grouping = find.byKey(const ValueKey('swap-orderbook-grouping'));
        await tester.tap(grouping);
        await tester.pumpAndSettle();
        await tester.tap(find.text('0.0000001').last);
        await tester.pumpAndSettle();
      }
      if (size.width >= 1280) {
        expect(find.byIcon(Icons.info_outline), findsOneWidget);
      }
      await _capture(tester, 'limit-mixed-$label');
      if (liveInverse &&
          Platform.environment['PIRATE_SWAP_COIN_GECKO_REPLAY_DIR'] != null) {
        await tester.tap(find.byKey(const ValueKey('candle-interval-day4')));
        await tester.pumpAndSettle();
        expect(find.text(r'$0.1470'), findsOneWidget);
        await _capture(tester, 'trade-inverse-4d');
      }
      if (label == 'desktop-dark') {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpWidget(
          _app(
            _fundedState(quote).copyWith(
              step: SwapUiStep.review,
              advancedOrderType: SwapAdvancedOrderType.limit,
            ),
            advanced: true,
            brightness: brightness,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('2 atomic swaps'), findsOneWidget);
        expect(
          find.text(
            'Fills can overlap once earlier payments and fees confirm.',
          ),
          findsOneWidget,
        );
        await _capture(tester, 'multi-fill-review-desktop-dark');
        await tester.pumpWidget(const SizedBox.shrink());
        final now = DateTime.now().toUtc();
        final intent = SwapIntent(
          id: 'preview-order',
          walletId: quote.walletId,
          side: quote.side,
          pair: quote.pair,
          status: SwapIntentStatus.marketSwapStarted,
          createdAt: now,
          updatedAt: now,
          plan: plan,
          acceptedQuote: quote,
        );
        await tester.pumpWidget(
          _app(
            _fundedState(quote).copyWith(
              step: SwapUiStep.executing,
              activeIntent: intent,
              progress: SwapProgressStage.matchingMarketOrder,
              isExecuting: true,
            ),
            advanced: true,
            brightness: brightness,
          ),
        );
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.text('Cancel unfilled order'), findsOneWidget);
        await _capture(tester, 'partial-fill-progress-desktop-dark');
        await tester.tap(findMaterialTooltip('Back'));
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.text('Trade'), findsOneWidget);
        expect(find.text('Swap in progress'), findsNothing);
      }
      expect(tester.takeException(), isNull);
    });
  }

  for (final pair in SwapPair.values) {
    for (final (label, size, brightness, scale) in [
      ('desktop', const Size(1600, 1000), Brightness.dark, 1.0),
      ('desktop-light', const Size(1600, 1000), Brightness.light, 1.0),
      ('tablet', const Size(900, 1000), Brightness.dark, 1.0),
      ('phone', const Size(390, 844), Brightness.dark, 1.0),
      ('phone-light', const Size(390, 844), Brightness.light, 1.0),
      ('phone-large-text', const Size(320, 900), Brightness.dark, 2.0),
    ]) {
      testWidgets('loaded ${pair.displayName} retains coin artwork at $label', (
        tester,
      ) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.reset);
        final center = pair == SwapPair.arrrLtc
            ? Decimal.parse('0.0025')
            : Decimal.one;
        final tick = pair == SwapPair.arrrLtc
            ? Decimal.parse('0.000001')
            : Decimal.parse('0.0001');
        List<SwapOrderbookLevel> levels({required bool bids}) => [
          for (var i = 1; i <= 12; i++)
            SwapOrderbookLevel(
              priceLtcPerArrr: bids
                  ? center - tick * Decimal.fromInt(i)
                  : center + tick * Decimal.fromInt(i),
              arrrAmount: Decimal.fromInt(40 + i * 7),
            ),
        ];
        final quote = _fundedQuote(pair, center + tick * Decimal.fromInt(2));
        await tester.pumpWidget(
          _app(
            _fundedState(quote).copyWith(
              orderbookAsks: levels(bids: false),
              orderbookBids: levels(bids: true),
              orderbookUpdatedAt: DateTime.now().toUtc(),
            ),
            advanced: true,
            brightness: brightness,
            scale: scale,
            usePreviewWallet: true,
          ),
        );
        await tester.pump(const Duration(milliseconds: 500));
        await _capture(tester, 'trade-${pair.name}-$label-loaded');
        final candleCanvas = find.byKey(SwapCandlestickChart.canvasKey);
        if (size.width > 1000 && candleCanvas.evaluate().isNotEmpty) {
          final mouse = await tester.createGesture(
            kind: ui.PointerDeviceKind.mouse,
          );
          await mouse.addPointer();
          await mouse.moveTo(
            tester.getTopLeft(candleCanvas) + const Offset(160, 90),
          );
          await tester.pump();
          await _capture(tester, 'trade-${pair.name}-$label-crosshair');
          await mouse.removePointer();
          await tester.pump();
          if (pair == SwapPair.arrrLtc && label == 'desktop') {
            final timeAxis = find.byKey(SwapCandlestickChart.timeAxisKey);
            final priceAxis = find.byKey(SwapCandlestickChart.priceAxisKey);
            await tester.drag(timeAxis, const Offset(-140, 0));
            await tester.pumpAndSettle();
            await _capture(tester, 'trade-desktop-time-zoom-in');
            await tester.drag(timeAxis, const Offset(240, 0));
            await tester.pumpAndSettle();
            await _capture(tester, 'trade-desktop-time-zoom-out');
            await tester.tap(find.text('Reset'));
            await tester.pump();
            await tester.drag(priceAxis, const Offset(0, -100));
            await tester.pumpAndSettle();
            await _capture(tester, 'trade-desktop-price-zoom-in');
            await tester.drag(priceAxis, const Offset(0, 200));
            await tester.pumpAndSettle();
            await _capture(tester, 'trade-desktop-price-zoom-out');
            await tester.tap(find.text('Reset'));
            await tester.pump();
          }
        }
        final pairIcon = tester.widget<SwapPairIcons>(
          find.byType(SwapPairIcons).first,
        );
        expect(pairIcon.pair.relAsset, pair.relAsset);
        expect(find.text('Market data is stale'), findsNothing);
        expect(find.text('Market unavailable'), findsNothing);
        final action = find.widgetWithText(PButton, 'Buy ARRR');
        expect(tester.widget<PButton>(action).onPressed, isNotNull);
        expect(
          AppColors.of(tester.element(action)).gradientAStart,
          SwapMarketColors.of(tester.element(action)).buy,
        );
        if (size.width < 600 || scale > 1.3) {
          for (final label in ['Order', 'Order book', 'Chart']) {
            final tab = find.widgetWithText(TextButton, label).first;
            final bounds = tester.getRect(tab);
            expect(bounds.left, greaterThanOrEqualTo(0));
            expect(bounds.right, lessThanOrEqualTo(size.width));
            expect(tab.hitTestable(), findsOneWidget);
          }
          await tester.ensureVisible(find.text('Order book').first);
          await tester.tap(find.text('Order book').first);
          await tester.pumpAndSettle();
          await _capture(tester, 'trade-${pair.name}-$label-orderbook-loaded');
          expect(tester.takeException(), isNull);
          await tester.ensureVisible(find.text('Chart').first);
          await tester.tap(find.text('Chart').first);
          await tester.pumpAndSettle();
          await tester.ensureVisible(
            find.widgetWithText(TextButton, 'Order').first,
          );
          await tester.pumpAndSettle();
          await _capture(tester, 'trade-${pair.name}-$label-price-loaded');
          if (candleCanvas.evaluate().isNotEmpty) {
            await tester.ensureVisible(candleCanvas);
            await tester.pumpAndSettle();
            if (scale > 1.3) {
              final update = find
                  .textContaining(RegExp(r'^History fetched '))
                  .first;
              final paragraph = tester.renderObject<RenderParagraph>(
                find
                    .descendant(of: update, matching: find.byType(RichText))
                    .first,
              );
              final glyph = paragraph
                  .getBoxesForSelection(
                    const TextSelection(baseOffset: 0, extentOffset: 2),
                  )
                  .first;
              final glyphStart = paragraph.localToGlobal(
                Offset(glyph.left, glyph.top),
              );
              final chart = tester.getRect(find.byType(SwapMarketChart));
              expect(glyphStart.dx, greaterThanOrEqualTo(chart.left));
              expect(
                tester.getRect(update).right,
                lessThanOrEqualTo(chart.right),
              );
            }
            await _capture(tester, 'trade-${pair.name}-$label-price-detail');
          }
          await tester.ensureVisible(find.text('Depth').first);
          await tester.tap(find.text('Depth').first);
          await tester.pumpAndSettle();
          await _capture(tester, 'trade-${pair.name}-$label-depth-loaded');
        } else if (pair == SwapPair.arrrLtc && label == 'desktop') {
          await tester.tap(find.text('Depth').first);
          await tester.pumpAndSettle();
          await _capture(tester, 'trade-${pair.name}-$label-depth-loaded');
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }

  final marketReplayDir = Platform.environment['PIRATE_SWAP_MARKET_REPLAY_DIR'];
  if (marketReplayDir != null) {
    Map<String, dynamic> readCapture(String file) =>
        jsonDecode(File('$marketReplayDir/$file').readAsStringSync())
            as Map<String, dynamic>;

    for (final (label, size, brightness, scale, pair) in [
      (
        'desktop-light',
        const Size(1600, 1000),
        Brightness.light,
        1.0,
        SwapPair.arrrLtc,
      ),
      (
        'desktop-dark',
        const Size(1600, 1000),
        Brightness.dark,
        1.0,
        SwapPair.arrrLtc,
      ),
      (
        'tablet-light',
        const Size(1024, 1000),
        Brightness.light,
        1.0,
        SwapPair.arrrLtc,
      ),
      (
        'phone-light',
        const Size(390, 844),
        Brightness.light,
        1.0,
        SwapPair.arrrLtc,
      ),
      (
        'phone-dark',
        const Size(390, 844),
        Brightness.dark,
        1.0,
        SwapPair.arrrLtc,
      ),
      (
        'phone-large-text',
        const Size(320, 900),
        Brightness.light,
        2.0,
        SwapPair.arrrLtc,
      ),
      (
        'varrr-empty',
        const Size(1600, 1000),
        Brightness.light,
        1.0,
        SwapPair.arrrVarrr,
      ),
    ]) {
      testWidgets('replays captured public orders at $label', (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          _app(
            SwapViewModelState(pair: pair),
            advanced: true,
            scale: scale,
            brightness: brightness,
          ),
        );
        await tester.pump();
        final provider = ProviderScope.containerOf(
          tester.element(find.byType(SwapScreen)),
          listen: false,
        );
        final viewModel =
            provider.read(swapViewModelProvider.notifier) as _PreviewSwap;
        final samples =
            readCapture('quote-observations.json')['samples']
                as Map<String, dynamic>;
        for (final sample
            in (samples[pair.relTicker] as List).cast<Map<String, dynamic>>()) {
          List<SwapOrderbookLevel> level(String field) => [
            if (sample[field] case final String value)
              SwapOrderbookLevel(
                priceLtcPerArrr: Decimal.parse(value),
                arrrAmount: Decimal.one,
              ),
          ];
          viewModel.displayBook(
            KdfOrderbook(asks: level('best_ask'), bids: level('best_bid')),
            DateTime.parse(sample['observed_at'] as String),
          );
          await tester.pump();
        }
        final capture = readCapture('ARRR-${pair.relTicker}-latest.json');
        final book = parseKdfOrderbook(capture);
        viewModel.displayBook(
          book,
          DateTime.parse(capture['observed_at'] as String),
        );
        await tester.pumpAndSettle();

        final bookTab = find.text('Order book');
        final chartTab = find.text('Chart');
        if (chartTab.evaluate().isNotEmpty) {
          await tester.tap(bookTab.first);
          await tester.pumpAndSettle();
          await _capture(tester, 'public-$label-orderbook');
          expect(tester.takeException(), isNull);
          if (scale > 1.3) {
            await tester.ensureVisible(find.text('Price (LTC)').first);
            await tester.pumpAndSettle();
            await _capture(tester, 'public-$label-rows');
            await tester.dragFrom(
              Offset(size.width - 60, 220),
              const Offset(-440, 0),
            );
            await tester.pumpAndSettle();
            expect(find.text('Total (LTC)').hitTestable(), findsOneWidget);
            await _capture(tester, 'public-$label-totals');
            await tester.ensureVisible(chartTab);
            await tester.pumpAndSettle();
          }
          await tester.tap(chartTab);
          await tester.pumpAndSettle();
        }
        await _capture(tester, 'public-$label-price');
        expect(tester.takeException(), isNull);
        final depth = find.text('Depth').first;
        await tester.tap(depth);
        await tester.pumpAndSettle();
        await _capture(tester, 'public-$label-depth');
        expect(tester.takeException(), isNull);
        if (label == 'desktop-light') {
          expect(find.text('Mid-price'), findsAtLeastNWidgets(1));
          expect(find.textContaining(RegExp(r'Spread -')), findsNothing);
          await tester.tap(find.text('Market').first);
          await tester.pumpAndSettle();
          await _capture(tester, 'public-desktop-light-order-type');
        }
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }
}
