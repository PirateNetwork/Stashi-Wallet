import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/core/ffi/ffi_bridge.dart';
import 'package:pirate_wallet/core/ffi/generated/models.dart';
import 'package:pirate_wallet/core/i18n/arb_text_localizer.dart';
import 'package:pirate_wallet/core/providers/price_providers.dart';
import 'package:pirate_wallet/core/providers/wallet_providers.dart';
import 'package:pirate_wallet/core/providers/wallet_sync_presentation_provider.dart';
import 'package:pirate_wallet/core/security/clipboard_manager.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/design/tokens/spacing.dart';
import 'package:pirate_wallet/features/home/home_screen.dart';
import 'package:pirate_wallet/features/home/widgets/home_header_controls.dart';
import 'package:pirate_wallet/features/home/widgets/home_sync_indicator.dart';
import 'package:pirate_wallet/features/settings/providers/transport_providers.dart';
import 'package:pirate_wallet/features/settings/providers/preferences_providers.dart';
import 'package:pirate_wallet/ui/atoms/p_button.dart';
import 'package:pirate_wallet/ui/molecules/transaction_row_v2.dart';
import 'package:pirate_wallet/ui/molecules/wallet_sync_status.dart';
import 'package:pirate_wallet/ui/organisms/balance_hero.dart';

import '../../support/test_font_loader.dart';
import '../../support/tooltip_finder.dart';

class _TestTunnelModeNotifier extends TunnelModeNotifier {
  @override
  TunnelMode build() => const TunnelMode.direct();
}

class _TestTorStatusNotifier extends TorStatusNotifier {
  @override
  TorStatusDetails build() => const TorStatusDetails(status: 'ready');
}

class _TestBalancePrimaryFiatNotifier extends BalancePrimaryFiatNotifier {
  @override
  bool build() => false;

  @override
  Future<void> setPrimaryFiat({required bool enabled}) async {
    state = enabled;
  }
}

class _TestCurrencyNotifier extends CurrencyPreferenceNotifier {
  @override
  CurrencyPreference build() => CurrencyPreference.usd;
}

class _TestTransportConfigNotifier extends TransportConfigNotifier {
  @override
  TransportConfig build() => const TransportConfig(
    mode: 'direct',
    dnsProvider: 'cloudflare_doh',
    socks5Config: {},
    i2pEndpoint: '',
    tlsPins: [],
    torBridge: TorBridgeConfig(
      useBridges: false,
      fallbackToBridges: true,
      transport: 'snowflake',
      bridgeLines: [],
      transportPath: null,
    ),
  );
}

Widget _testApp({
  BigInt? total,
  BigInt? pending,
  List<TxInfo> transactions = const [],
  Key? key,
  double textScale = 1,
  Future<List<TxInfo>> Function()? loadTransactions,
  Stream<Balance>? balanceStream,
  SyncStatus? syncStatus,
  Stream<SyncStatus>? syncStatuses,
  double leadingPaneWidth = 0,
  GoRouter? router,
}) {
  final syncedStatus = SyncStatus(
    localHeight: BigInt.from(4100000),
    targetHeight: BigInt.from(4100000),
    percent: 100,
    eta: null,
    stage: SyncStage.complete,
    lastCheckpoint: null,
    blocksPerSecond: 0,
    notesDecrypted: BigInt.zero,
    lastBatchMs: BigInt.zero,
  );

  Widget scaleText(BuildContext context, Widget? child) => RepaintBoundary(
    key: const ValueKey('home-capture'),
    child: MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: TextScaler.linear(textScale)),
      child: child!,
    ),
  );

  return ProviderScope(
    retry: (_, _) => null,
    key: key,
    overrides: [
      allowKomodoSwapApisProvider.overrideWithValue(true),
      activeWalletMetaProvider.overrideWithValue(
        WalletMeta(
          id: 'wallet-1',
          name: 'My Stashi Wallet',
          createdAt: 0,
          watchOnly: false,
          birthdayHeight: 3500000,
          networkType: 'mainnet',
        ),
      ),
      balanceStreamProvider.overrideWith(
        (ref) =>
            balanceStream ??
            Stream.value(
              Balance(
                total: total ?? BigInt.from(100000000),
                spendable: BigInt.from(100000000),
                pending: pending ?? BigInt.zero,
              ),
            ),
      ),
      syncProgressStreamProvider.overrideWith(
        (ref) => syncStatuses ?? Stream.value(syncStatus ?? syncedStatus),
      ),
      syncStatusProvider.overrideWith(
        (ref) async => syncStatus ?? syncedStatus,
      ),
      transactionsProvider.overrideWith(
        (ref) async =>
            loadTransactions == null ? transactions : await loadTransactions(),
      ),
      arrrPriceQuoteProvider.overrideWith(
        (ref) => Stream.value(
          ArrrPriceQuote(
            currency: CurrencyPreference.usd,
            pricePerArrr: 0.25,
            fetchedAt: DateTime(2026, 9, 8),
            source: ArrrPriceSource.coingecko,
          ),
        ),
      ),
      decoySyncHeightProvider.overrideWith((ref) async => 0),
      balancePrimaryFiatProvider.overrideWith(
        _TestBalancePrimaryFiatNotifier.new,
      ),
      currencyPreferenceProvider.overrideWith(_TestCurrencyNotifier.new),
      tunnelModeProvider.overrideWith(_TestTunnelModeNotifier.new),
      torStatusProvider.overrideWith(_TestTorStatusNotifier.new),
      transportConfigProvider.overrideWith(_TestTransportConfigNotifier.new),
      lightdEndpointConfigProvider.overrideWith(
        (ref) async =>
            const LightdEndpointConfig(url: 'https://lightd1.pirate.black:443'),
      ),
    ],
    child: router == null
        ? MaterialApp(
            theme: PTheme.dark(),
            builder: scaleText,
            home: Scaffold(
              body: Row(
                children: [
                  SizedBox(width: leadingPaneWidth),
                  const Expanded(
                    child: SelectionArea(child: HomeScreen(useScaffold: false)),
                  ),
                ],
              ),
            ),
          )
        : MaterialApp.router(
            theme: PTheme.dark(),
            builder: scaleText,
            routerConfig: router,
          ),
  );
}

List<TxInfo> _recentTransactions() => [
  for (var index = 0; index < 10; index++)
    TxInfo(
      txid: 'recent-$index',
      height: 4099999 - index,
      timestamp: DateTime(2026, 10, 3).millisecondsSinceEpoch ~/ 1000 - index,
      amount: index.isEven ? 99990000 : -99990000,
      fee: index.isEven ? BigInt.zero : BigInt.from(10000),
      memo: null,
      confirmed: true,
      expired: false,
    ),
];

Future<void> _captureHome(WidgetTester tester, String name) async {
  final directory = Platform.environment['PIRATE_UI_CAPTURE_DIR'];
  if (directory == null) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const ValueKey('home-capture')),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    await File('$directory/$name.png')
        .writeAsBytes(bytes!.buffer.asUint8List());
  });
}

// DecoratedSliver has sliver geometry, not a RenderBox. Measure the painted
// surface itself so a narrower panel cannot hide behind a full-width title.
Rect _activityBounds(WidgetTester tester) {
  final sliver = tester.renderObject<RenderSliver>(
    find.byType(DecoratedSliver),
  );
  final topLeft = MatrixUtils.transformPoint(
    sliver.getTransformTo(null),
    Offset.zero,
  );
  return Rect.fromLTWH(
    topLeft.dx,
    topLeft.dy,
    sliver.constraints.crossAxisExtent,
    sliver.geometry!.paintExtent,
  );
}

List<String> _recordClipboard(WidgetTester tester) {
  final writes = <String>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      if (call.method == 'Clipboard.setData') {
        writes.add((call.arguments as Map)['text'] as String);
      }
      if (call.method == 'Clipboard.getData') {
        return {'text': writes.isEmpty ? null : writes.last};
      }
      return null;
    },
  );
  addTearDown(() {
    ClipboardManager.cancelAutoClear();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    );
  });
  return writes;
}

class _ViewportCase {
  const _ViewportCase(
    this.name,
    this.size, {
    this.pixelRatio = 1,
    this.textScale = 1,
    this.platform = TargetPlatform.android,
    this.paneInset = 0,
  });

  final String name;
  final Size size;
  final double pixelRatio;
  final double textScale;
  final TargetPlatform platform;
  final double paneInset;
}

void main() {
  setUpAll(() async {
    await ArbTextLocalizer.instance.setLocale('de');
    await ArbTextLocalizer.instance.setLocale('en');
    await loadTestFont('Inter', 'assets/fonts/Inter/Inter.ttf');
    await loadTestFont(
      'JetBrainsMono',
      'assets/fonts/JetBrainsMono/JetBrainsMono.ttf',
    );
  });

  testWidgets('Home waits for the wallet height after unlocking', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final updates = StreamController<SyncStatus>();
    addTearDown(updates.close);
    await tester.pumpWidget(_testApp(syncStatuses: updates.stream));
    await tester.pumpAndSettle();

    expect(find.byKey(HomeSyncIndicator.currentHeightKey), findsNothing);
    expect(find.text('Preparing sync'), findsOneWidget);
    expect(find.text('0.0%'), findsNothing);

    SyncStatus preparing(int local) => SyncStatus(
      localHeight: BigInt.from(local),
      targetHeight: BigInt.from(4210500),
      percent: 0,
      stage: SyncStage.preparing,
      blocksPerSecond: 0,
      notesDecrypted: BigInt.zero,
      lastBatchMs: BigInt.zero,
    );
    updates.add(preparing(0));
    await tester.pumpAndSettle();
    expect(find.byKey(HomeSyncIndicator.currentHeightKey), findsNothing);
    expect(find.text('0.0%'), findsNothing);

    updates.add(preparing(2423000));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('2,423,000'), findsOneWidget);
    expect(find.text('0.0%'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  testWidgets('desktop Home distinguishes a checkpoint resume from a rewind', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final updates = StreamController<SyncStatus>();
    addTearDown(updates.close);
    SyncStatus status(SyncStage stage, int local) => SyncStatus(
      localHeight: BigInt.from(local),
      targetHeight: BigInt.from(4210500),
      percent: 0,
      stage: stage,
      blocksPerSecond: 0,
      notesDecrypted: BigInt.zero,
      lastBatchMs: BigInt.zero,
    );
    await tester.pumpWidget(
      _testApp(
        syncStatuses: updates.stream,
        transactions: _recentTransactions(),
      ),
    );

    updates.add(status(SyncStage.preparing, 4210000));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Preparing sync'), findsOneWidget);
    expect(find.text('4,210,000'), findsOneWidget);
    expect(find.text('Fetching commitment tree state'), findsNothing);
    await _captureHome(tester, 'wallet-checkpoint-resume');

    updates.add(status(SyncStage.repair, 3399999));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Repairing wallet'), findsOneWidget);
    expect(find.text('3,399,999'), findsOneWidget);
    await _captureHome(tester, 'wallet-scan-rewind');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: const TargetPlatformVariant({TargetPlatform.windows}));

  for (final (name, size, platform, compactSummary) in [
    ('phone', const Size(390, 844), TargetPlatform.android, true),
    ('tablet', const Size(834, 1194), TargetPlatform.iOS, true),
    ('desktop', const Size(1280, 900), TargetPlatform.windows, false),
  ]) {
    testWidgets('caught-up $name home keeps one compact status location', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(_testApp());
      await tester.pumpAndSettle();

      expect(find.text('Up to date'), findsNothing);
      expect(
        find.byKey(WalletSyncStatusAction.actionKey),
        compactSummary ? findsOneWidget : findsNothing,
      );
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant({platform}));

    testWidgets('new blocks keep the $name home panel hidden after catchup', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final updates = StreamController<SyncStatus>();
      addTearDown(updates.close);
      SyncStatus status(SyncStage stage, int local, int target) => SyncStatus(
        localHeight: BigInt.from(local),
        targetHeight: BigInt.from(target),
        percent: local == target ? 100 : 99.9,
        stage: stage,
        blocksPerSecond: 0,
        notesDecrypted: BigInt.zero,
        lastBatchMs: BigInt.zero,
      );
      await tester.pumpWidget(
        _testApp(
          syncStatuses: updates.stream,
          total: BigInt.from(34100000000),
          transactions: _recentTransactions(),
        ),
      );
      updates.add(status(SyncStage.headers, 4098500, 4100000));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byType(HomeSyncIndicator), findsOneWidget);
      await _captureHome(tester, 'home-initial-catchup-$name');
      updates.add(status(SyncStage.complete, 4100000, 4100000));
      await tester.pumpAndSettle();
      expect(find.byType(HomeSyncIndicator), findsNothing);
      for (final phase in [SyncStage.headers, SyncStage.verify]) {
        updates.add(
          status(phase, phase == SyncStage.verify ? 4100001 : 4100000, 4100001),
        );
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.byType(HomeSyncIndicator), findsNothing);
        final scope = ProviderScope.containerOf(
          tester.element(find.byType(HomeScreen)),
        );
        expect(scope.read(walletSyncPresentationProvider).isComplete, isFalse);
      }
      await _captureHome(tester, 'home-following-$name');
      updates.add(status(SyncStage.complete, 4100001, 4100001));
      await tester.pumpAndSettle();
      expect(find.byType(HomeSyncIndicator), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    }, variant: TargetPlatformVariant({platform}));
  }

  testWidgets('home keeps final wallet checks visible at the chain tip', (
    tester,
  ) async {
    await tester.pumpWidget(
      _testApp(
        syncStatus: SyncStatus(
          localHeight: BigInt.from(4100000),
          targetHeight: BigInt.from(4100000),
          percent: 100,
          stage: SyncStage.verify,
          blocksPerSecond: 0,
          notesDecrypted: BigInt.zero,
          lastBatchMs: BigInt.zero,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('Checking wallet'), findsOneWidget);
    expect(find.text('Synced'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('balance click copies exact ARRR without units or grouping', (
    tester,
  ) async {
    final copied = _recordClipboard(tester);
    await tester.pumpWidget(_testApp(total: BigInt.parse('12345678901234567')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(BalanceHero.amountKey));
    await tester.pump();
    expect(copied.last, '123456789.01234567');
    expect(find.text('Balance copied'), findsOneWidget);
    expect(tester.takeException(), isNull);
    ClipboardManager.cancelAutoClear();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('copy follows the displayed currency and respects hiding', (
    tester,
  ) async {
    final copied = _recordClipboard(tester);
    await tester.pumpWidget(_testApp());
    await tester.pumpAndSettle();
    await tester.tap(findMaterialTooltip('Swap balance display'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(BalanceHero.amountKey));
    await tester.pump();
    expect(copied.last, '0.25');
    await tester.tap(findMaterialTooltip('Hide balance'));
    await tester.pumpAndSettle();
    await Clipboard.setData(const ClipboardData(text: 'unrelated clipboard'));
    await tester.tap(find.byKey(BalanceHero.amountKey));
    await tester.pump();
    expect(copied.last, 'unrelated clipboard');
    expect(findMaterialTooltip('Copy balance'), findsNothing);
    expect(tester.takeException(), isNull);
    ClipboardManager.cancelAutoClear();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('loading and unavailable balances do not expose a copy action', (
    tester,
  ) async {
    for (final stream in [
      () => const Stream<Balance>.empty(),
      () => Stream<Balance>.error(StateError('balance unavailable')),
    ]) {
      await tester.pumpWidget(
        _testApp(key: UniqueKey(), balanceStream: stream()),
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<BalanceHero>(find.byType(BalanceHero)).onCopy,
        isNull,
      );
      expect(findMaterialTooltip('Copy balance'), findsNothing);
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'maximising never shrinks the activity surface or insets the viewport',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      tester.view.physicalSize = const Size(940, 900);
      await tester.pumpWidget(
        _testApp(leadingPaneWidth: 200, transactions: _recentTransactions()),
      );
      await tester.pumpAndSettle();
      final homeState = tester.state(find.byType(HomeScreen));
      var previousWidth = 0.0;

      for (final windowWidth in [940.0, 1024.0, 1440.0, 1920.0, 2560.0]) {
        tester.view.physicalSize = Size(windowWidth, 900);
        await tester.pumpAndSettle();
        final viewport = tester.getRect(find.byType(CustomScrollView));
        expect(viewport.left, closeTo(200, 0.1));
        expect(viewport.right, closeTo(windowWidth, 0.1));
        final scrollbar = find.descendant(
          of: find.byType(CustomScrollView),
          matching: find.byWidgetPredicate((widget) => widget is RawScrollbar),
        );
        expect(scrollbar, findsOneWidget);
        expect(tester.getRect(scrollbar).right, closeTo(viewport.right, 0.1));

        final activity = _activityBounds(tester);
        expect(
          activity.width,
          greaterThanOrEqualTo(previousWidth - 0.1),
          reason: 'The activity panel shrank when widened to $windowWidth.',
        );
        expect(activity.left, greaterThanOrEqualTo(viewport.left + 16));
        expect(activity.right, lessThanOrEqualTo(viewport.right - 16));
        expect(activity.center.dx, closeTo(viewport.center.dx, 0.1));
        final walletLeft = tester
            .getRect(find.byKey(HomeHeaderControls.walletControlKey))
            .left;
        // The page-level wallet selector stays near the navigation edge,
        // independently of the centred reading column on large desktops.
        expect(walletLeft - viewport.left, inInclusiveRange(24, 32));
        if (viewport.width >= 800) {
          expect(walletLeft, closeTo(viewport.left + 32, 0.1));
        }
        expect(
          tester.getRect(find.byType(BalanceHero)).center.dx,
          closeTo(activity.center.dx, 0.1),
        );
        expect(tester.state(find.byType(HomeScreen)), same(homeState));
        expect(tester.takeException(), isNull);
        previousWidth = activity.width;
      }
      // Large desktops should use their available pane without creating an
      // unreadably wide history or retaining the old sub-900-pixel panel.
      expect(previousWidth, inInclusiveRange(1000, 1200));
      debugDefaultTargetPlatformOverride = null;
    },
  );

  for (final viewportCase in const [
    _ViewportCase(
      'small mobile with large text',
      Size(320, 640),
      textScale: 1.6,
    ),
    _ViewportCase('mobile high DPI', Size(390, 844), pixelRatio: 3),
    _ViewportCase('mobile landscape', Size(844, 390), pixelRatio: 3),
    _ViewportCase('small tablet', Size(600, 960), pixelRatio: 1.5),
    _ViewportCase('portrait tablet', Size(768, 1024), pixelRatio: 2),
    _ViewportCase(
      'landscape tablet',
      Size(1024, 768),
      pixelRatio: 2,
      platform: TargetPlatform.iOS,
    ),
    _ViewportCase(
      'tablet multitasking pane',
      Size(1024, 768),
      pixelRatio: 2,
      paneInset: 384,
      platform: TargetPlatform.iOS,
    ),
    _ViewportCase(
      'Windows 125 percent scaling',
      Size(1280, 720),
      pixelRatio: 1.25,
      platform: TargetPlatform.windows,
      paneInset: 200,
    ),
    _ViewportCase(
      'Windows 150 percent scaling',
      Size(1706, 960),
      pixelRatio: 1.5,
      platform: TargetPlatform.windows,
      paneInset: 200,
    ),
    _ViewportCase(
      'retina desktop',
      Size(1920, 1080),
      pixelRatio: 2,
      platform: TargetPlatform.macOS,
      paneInset: 200,
    ),
    _ViewportCase(
      'ultrawide desktop',
      Size(3440, 1440),
      platform: TargetPlatform.linux,
      paneInset: 200,
    ),
  ]) {
    testWidgets('keeps the Home pane coherent on ${viewportCase.name}', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = viewportCase.platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      tester.view.devicePixelRatio = viewportCase.pixelRatio;
      tester.view.physicalSize = viewportCase.size * viewportCase.pixelRatio;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        _testApp(
          transactions: _recentTransactions(),
          pending: BigInt.from(50000000),
          textScale: viewportCase.textScale,
          leadingPaneWidth: viewportCase.paneInset,
        ),
      );
      await tester.pumpAndSettle();

      final viewport = tester.getRect(find.byType(CustomScrollView));
      expect(viewport.left, closeTo(viewportCase.paneInset, 0.1));
      expect(viewport.right, closeTo(viewportCase.size.width, 0.1));
      final heroBounds = tester.getRect(find.byType(BalanceHero));
      final hero = tester.widget<BalanceHero>(find.byType(BalanceHero));
      expect(hero.balanceText, '1.00000000 ARRR');
      expect(hero.helperText, 'Pending: 0.50000000 ARRR');

      // Short landscape and enlarged text may need vertical scrolling, but
      // neither primary action nor the recent-activity rows may be clipped.
      final scrollable = find
          .descendant(
            of: find.byType(CustomScrollView),
            matching: find.byType(Scrollable),
          )
          .first;
      for (final label in ['Send', 'Receive']) {
        await tester.scrollUntilVisible(
          find.text(label),
          120,
          scrollable: scrollable,
        );
        await tester.pumpAndSettle();
        expect(find.text(label).hitTestable(), findsOneWidget);
      }
      await tester.scrollUntilVisible(
        find.byKey(HomeScreen.recentActivityTitleKey),
        120,
        scrollable: scrollable,
      );
      await tester.pumpAndSettle();
      final activity = _activityBounds(tester);
      expect(activity.left, greaterThanOrEqualTo(viewport.left + 16));
      expect(activity.right, lessThanOrEqualTo(viewport.right - 16));
      expect(activity.center.dx, closeTo(viewport.center.dx, 0.1));
      expect(heroBounds.center.dx, closeTo(activity.center.dx, 0.1));
      final firstRow = tester.getRect(find.byType(TransactionRowV2).first);
      expect(firstRow.left, greaterThanOrEqualTo(activity.left));
      expect(firstRow.right, lessThanOrEqualTo(activity.right));
      expect(find.text('View all').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('short windows compact the hero without hiding balance data', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 900);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      _testApp(leadingPaneWidth: 200, transactions: _recentTransactions()),
    );
    await tester.pumpAndSettle();
    final regularHeroHeight = tester.getSize(find.byType(BalanceHero)).height;
    expect(
      tester.widget<BalanceHero>(find.byType(BalanceHero)).compact,
      isFalse,
    );

    tester.view.physicalSize = const Size(1280, 600);
    await tester.pumpAndSettle();
    final hero = tester.widget<BalanceHero>(find.byType(BalanceHero));
    expect(hero.compact, isTrue);
    expect(hero.balanceText, '1.00000000 ARRR');
    expect(hero.secondaryText, r'USD $0.25');
    expect(
      tester.getSize(find.byType(BalanceHero)).height,
      lessThan(regularHeroHeight),
    );
    expect(find.text('Send').hitTestable(), findsOneWidget);
    expect(find.text('Receive').hitTestable(), findsOneWidget);
    expect(
      tester.getRect(find.byKey(HomeScreen.recentActivityTitleKey)).bottom,
      lessThan(600),
    );
    expect(tester.takeException(), isNull);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('resizing preserves balance privacy and the activity scroll', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 900);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_testApp(transactions: _recentTransactions()));
    await tester.pumpAndSettle();
    final homeState = tester.state(find.byType(HomeScreen));
    await tester.tap(findMaterialTooltip('Hide balance'));
    await tester.pumpAndSettle();

    for (final size in const [
      Size(2560, 1440),
      Size(768, 1024),
      Size(390, 844),
      Size(844, 390),
      Size(1280, 900),
    ]) {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      expect(tester.state(find.byType(HomeScreen)), same(homeState));
      expect(
        tester.widget<BalanceHero>(find.byType(BalanceHero)).isHidden,
        isTrue,
      );
      expect(tester.takeException(), isNull);
    }
    await tester.tap(findMaterialTooltip('Show balance'));
    await tester.pumpAndSettle();
    await tester.tap(findMaterialTooltip('Swap balance display'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<BalanceHero>(find.byType(BalanceHero)).balanceText,
      r'USD $0.25',
    );
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -400));
    await tester.pumpAndSettle();
    final scrollable = find.descendant(
      of: find.byType(CustomScrollView),
      matching: find.byType(Scrollable),
    );
    final scrollState = tester.state<ScrollableState>(scrollable.first);
    final scrollOffset = scrollState.position.pixels;
    expect(scrollOffset, greaterThan(0));
    tester.view.physicalSize = const Size(1440, 900);
    await tester.pumpAndSettle();
    expect(tester.state<ScrollableState>(scrollable.first), same(scrollState));
    expect(scrollState.position.pixels, closeTo(scrollOffset, 0.1));
    expect(tester.takeException(), isNull);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('primary actions and payment tools still navigate after resize', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 900);
    addTearDown(tester.view.reset);
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) =>
              const Scaffold(body: HomeScreen(useScaffold: false)),
        ),
        for (final path in [
          '/send',
          '/receive',
          '/swap',
          '/payment-disclosure',
          '/activity',
        ])
          GoRoute(
            path: path,
            builder: (_, _) => Scaffold(body: Text('Opened $path')),
          ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      _testApp(router: router, transactions: _recentTransactions()),
    );
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(1920, 1080);
    await tester.pumpAndSettle();

    for (final (label, path) in const [
      ('Send', '/send'),
      ('Receive', '/receive'),
      ('View all', '/activity'),
    ]) {
      await tester.ensureVisible(find.text(label));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(find.text('Opened $path'), findsOneWidget);
      router.pop();
      await tester.pumpAndSettle();
    }
    await tester.scrollUntilVisible(
      find.text('More tools'),
      -180,
      scrollable: find
          .descendant(
            of: find.byType(CustomScrollView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('More tools'));
    await tester.pumpAndSettle();
    expect(find.text('Verify payment'), findsOneWidget);
    await tester.tap(find.text('Swap'));
    await tester.pumpAndSettle();
    expect(find.text('Opened /swap'), findsOneWidget);
    router.pop();
    await tester.pumpAndSettle();
    await tester.tap(find.text('More tools'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Verify payment'));
    await tester.pumpAndSettle();
    expect(find.text('Opened /payment-disclosure'), findsOneWidget);
    expect(tester.takeException(), isNull);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('sizes the header to include fiat and pending balance', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_testApp(key: const ValueKey('settled')));
    await tester.pumpAndSettle();
    final settled = tester.getSize(find.byType(BalanceHero)).height;
    expect(find.text(r'USD $0.25'), findsOneWidget);
    await tester.pumpWidget(
      _testApp(pending: BigInt.from(50000000), key: const ValueKey('pending')),
    );
    await tester.pumpAndSettle();
    expect(
      tester.getSize(find.byType(BalanceHero)).height,
      greaterThan(settled),
    );
    final fiat = tester.getRect(find.text(r'USD $0.25'));
    final pending = tester.getRect(find.text('Pending: 0.50000000 ARRR'));
    expect(pending.top, greaterThanOrEqualTo(fiat.bottom));
    expect(tester.takeException(), isNull);
  });

  for (final width in [320.0, 390.0]) {
    testWidgets('German home fits at $width with enlarged text', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await ArbTextLocalizer.instance.setLocale('de');
      addTearDown(() => ArbTextLocalizer.instance.setLocale('en'));
      await tester.pumpWidget(
        _testApp(
          textScale: 1.6,
          syncStatus: SyncStatus(
            localHeight: BigInt.from(4000000),
            targetHeight: BigInt.from(4100000),
            percent: 97,
            eta: BigInt.from(120),
            stage: SyncStage.witness,
            lastCheckpoint: null,
            blocksPerSecond: 20,
            notesDecrypted: BigInt.zero,
            lastBatchMs: BigInt.zero,
          ),
        ),
      );
      // Active sync keeps its progress animation running.
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Wallet balance'.tr), findsOneWidget);
      expect(find.text('Merkle-Pfade werden aufgebaut'), findsOneWidget);
      expect(find.text('Restzeit'), findsOneWidget);
      await tester.ensureVisible(find.text('Empfangen'));
      await tester.pump(const Duration(milliseconds: 500));
      final label = tester.widget<Text>(find.text('Empfangen'));
      expect(label.maxLines, 1);
      expect(label.softWrap, isFalse);
      expect(find.text('Empfangen').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  for (final size in [
    const Size(320, 640),
    const Size(390, 844),
    const Size(844, 390),
    const Size(1097, 706),
    const Size(1280, 900),
  ]) {
    testWidgets(
      'shows fiat and pending without overflow at $size with enlarged text',
      (tester) async {
        debugDefaultTargetPlatformOverride = size.width > 1000
            ? TargetPlatform.linux
            : TargetPlatform.android;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          _testApp(pending: BigInt.from(50000000), textScale: 1.6),
        );
        await tester.pumpAndSettle();
        expect(find.text(r'USD $0.25'), findsOneWidget);
        expect(find.text('Pending: 0.50000000 ARRR'), findsOneWidget);
        final hero = tester.getRect(find.byType(BalanceHero));
        final pending = tester.getRect(find.text('Pending: 0.50000000 ARRR'));
        expect(pending.bottom, lessThanOrEqualTo(hero.bottom));
        // The sliver can be below the initial viewport in short landscape.
        await tester.scrollUntilVisible(
          find.text('Receive'),
          120,
          scrollable: find
              .descendant(
                of: find.byType(CustomScrollView),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tester.pumpAndSettle();
        expect(find.text('Receive').hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
        debugDefaultTargetPlatformOverride = null;
      },
    );
  }

  testWidgets('lets the balance scroll away to leave room for activity', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_testApp());
    await tester.pumpAndSettle();
    final before = tester
        .getTopLeft(find.byKey(HomeScreen.headerSurfaceKey))
        .dy;
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.byKey(HomeScreen.headerSurfaceKey)).dy,
      lessThan(before),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'failed activity offers retry instead of claiming the wallet is empty',
    (tester) async {
      var calls = 0;
      await tester.pumpWidget(
        _testApp(
          loadTransactions: () async {
            calls++;
            if (calls == 1) throw StateError('native diagnostics');
            return [];
          },
        ),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Retry'),
        200,
        scrollable: find
            .descendant(
              of: find.byType(CustomScrollView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(find.text('No activity yet'), findsNothing);
      expect(find.textContaining('native diagnostics'), findsNothing);
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(calls, 2);
      expect(find.text('No activity yet'), findsOneWidget);
    },
  );

  testWidgets('empty activity waits for synchronisation to finish', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      _testApp(
        key: const ValueKey('syncing'),
        syncStatus: SyncStatus(
          localHeight: BigInt.from(4000000),
          targetHeight: BigInt.from(4100000),
          percent: 97,
          eta: BigInt.from(120),
          stage: SyncStage.notes,
          lastCheckpoint: null,
          blocksPerSecond: 20,
          notesDecrypted: BigInt.zero,
          lastBatchMs: BigInt.zero,
        ),
      ),
    );
    // Active synchronisation keeps its progress animation running.
    await tester.pump(const Duration(milliseconds: 500));
    final completionMessage = find.text(
      'Your balance and transactions will appear after synchronisation is complete.',
    );
    await tester.ensureVisible(completionMessage);
    await tester.pump(const Duration(milliseconds: 500));

    expect(completionMessage, findsOneWidget);
    expect(
      find.text('Transactions will appear as your wallet catches up.'),
      findsNothing,
    );
    expect(find.text('Receive ARRR'), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(_testApp(key: const ValueKey('synced')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Receive ARRR'));
    await tester.pumpAndSettle();

    expect(completionMessage, findsNothing);
    expect(find.text('No activity yet'), findsOneWidget);
    expect(
      find.text('Share your private address to receive ARRR.'),
      findsOneWidget,
    );
    expect(find.text('Receive ARRR').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final width in [320.0, 390.0]) {
    for (final scale in [1.6, 2.0]) {
      testWidgets('large-text payment actions reflow at $width / $scale', (
        tester,
      ) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 844);
        addTearDown(tester.view.reset);
        try {
          await tester.pumpWidget(_testApp(textScale: scale));
          await tester.pumpAndSettle();
          final send = find.ancestor(
            of: find.text('Send'),
            matching: find.byType(PButton),
          );
          final receive = find.ancestor(
            of: find.text('Receive'),
            matching: find.byType(PButton),
          );
          expect(
            tester.getRect(receive).top,
            greaterThan(tester.getRect(send).bottom),
          );
          expect(tester.getSize(receive).width, greaterThan(width - 65));
          final label = tester.renderObject<RenderBox>(find.text('Receive'));
          final painted = MatrixUtils.transformRect(
            label.getTransformTo(null),
            Offset.zero & label.size,
          );
          expect(painted.width, greaterThanOrEqualTo(label.size.width * 0.99));
          expect(tester.takeException(), isNull);
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      });
    }
  }

  testWidgets('an unavailable balance is never displayed as zero', (
    tester,
  ) async {
    await tester.pumpWidget(
      _testApp(balanceStream: Stream.error(StateError('unavailable'))),
    );
    await tester.pumpAndSettle();
    expect(find.text('Balance unavailable'), findsOneWidget);
    expect(find.text('0.00000000 ARRR'), findsNothing);
    expect(find.text('Share your address to get paid.'), findsNothing);
  });
  testWidgets('keeps long recent amounts clear and separates mobile cards', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);

    final timestamp = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final transactions = [
      TxInfo(
        txid: 'large-receive',
        height: 4099999,
        timestamp: timestamp,
        amount: 7799999970000,
        fee: BigInt.zero,
        memo: null,
        confirmed: true,
        expired: false,
      ),
      TxInfo(
        txid: 'large-send',
        height: 4099998,
        timestamp: timestamp - 60,
        amount: -1234567890000,
        fee: BigInt.from(10000),
        memo: null,
        confirmed: true,
        expired: false,
      ),
    ];

    await tester.pumpWidget(_testApp(transactions: transactions));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -900));
    await tester.pumpAndSettle();

    final rows = find.byType(TransactionRowV2);
    expect(rows, findsNWidgets(2));
    expect(find.text('+77999.9997 ARRR'), findsOneWidget);
    expect(find.text('-12345.6789 ARRR'), findsOneWidget);

    final first = tester.getRect(rows.at(0));
    final second = tester.getRect(rows.at(1));
    expect(second.top - first.bottom, PSpacing.sm);
    expect(tester.takeException(), isNull);
    debugDefaultTargetPlatformOverride = null;
  });
}
