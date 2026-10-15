import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirate_wallet/core/ffi/ffi_bridge.dart';
import 'package:pirate_wallet/core/ffi/generated/models.dart';
import 'package:pirate_wallet/core/i18n/arb_text_localizer.dart';
import 'package:pirate_wallet/core/providers/price_providers.dart';
import 'package:pirate_wallet/core/providers/wallet_providers.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/design/tokens/spacing.dart';
import 'package:pirate_wallet/features/home/home_screen.dart';
import 'package:pirate_wallet/features/settings/providers/transport_providers.dart';
import 'package:pirate_wallet/features/settings/providers/preferences_providers.dart';
import 'package:pirate_wallet/ui/molecules/transaction_row_v2.dart';
import 'package:pirate_wallet/ui/organisms/balance_hero.dart';

import '../../support/test_font_loader.dart';

class _TestTunnelModeNotifier extends TunnelModeNotifier {
  @override
  TunnelMode build() => const TunnelMode.direct();
}

class _TestTorStatusNotifier extends TorStatusNotifier {
  @override
  TorStatusDetails build() => const TorStatusDetails(status: 'ready');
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
}) {
  final syncedStatus = SyncStatus(
    localHeight: BigInt.from(4100000),
    targetHeight: BigInt.from(4100000),
    percent: 100,
    eta: null,
    stage: SyncStage.verify,
    lastCheckpoint: null,
    blocksPerSecond: 0,
    notesDecrypted: BigInt.zero,
    lastBatchMs: BigInt.zero,
  );

  return ProviderScope(
    retry: (_, _) => null,
    key: key,
    overrides: [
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
        (ref) => Stream.value(syncStatus ?? syncedStatus),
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
      tunnelModeProvider.overrideWith(_TestTunnelModeNotifier.new),
      torStatusProvider.overrideWith(_TestTorStatusNotifier.new),
      transportConfigProvider.overrideWith(_TestTransportConfigNotifier.new),
      lightdEndpointConfigProvider.overrideWith(
        (ref) async =>
            const LightdEndpointConfig(url: 'https://lightd1.pirate.black:443'),
      ),
    ],
    child: MaterialApp(
      theme: PTheme.dark(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: const Scaffold(body: HomeScreen(useScaffold: false)),
    ),
  );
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
