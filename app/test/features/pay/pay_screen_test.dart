import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/core/ffi/generated/models.dart';
import 'package:pirate_wallet/core/providers/wallet_providers.dart';
import 'package:pirate_wallet/core/swaps/swap_availability.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/features/pay/pay_screen.dart';
import 'package:pirate_wallet/features/settings/providers/preferences_providers.dart';
import 'package:pirate_wallet/ui/atoms/p_icon.dart';
import 'package:pirate_wallet/ui/state/balance_visibility_provider.dart';

import '../../support/test_font_loader.dart';
import '../../support/tooltip_finder.dart';

const _daily = WalletMeta(
  id: 'daily',
  name: 'Daily & private',
  createdAt: 0,
  watchOnly: false,
  birthdayHeight: 1,
  networkType: 'mainnet',
);
const _viewOnly = WalletMeta(
  id: 'view',
  name: 'View-only savings',
  createdAt: 0,
  watchOnly: true,
  birthdayHeight: 1,
  networkType: 'mainnet',
);

const _dailySeedKey = KeyGroupInfo(
  id: 1,
  label: 'Primary account',
  keyType: KeyTypeInfo.seed,
  spendable: true,
  hasSapling: true,
  hasIronwood: true,
  seedAccountIndex: 0,
  birthdayHeight: 1,
  createdAt: 0,
);

class _Active extends ActiveWalletNotifier {
  @override
  String? build() => 'daily';
  @override
  Future<void> setActiveWallet(String id) async => state = id;
}

void main() {
  setUpAll(() async => loadTestFont('Inter', 'assets/fonts/Inter/Inter.ttf'));

  Future<void> pumpInventory(
    WidgetTester tester, {
    Size size = const Size(390, 844),
    double textScale = 1,
    List<WalletMeta> wallets = const [_daily, _viewOnly],
    Stream<Balance?> Function(Ref)? balances,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    final router = GoRouter(
      initialLocation: '/pay',
      routes: [
        GoRoute(path: '/pay', builder: (_, _) => const PayScreen()),
        for (final path in [
          '/send',
          '/receive',
          '/payment-disclosure',
          '/settings/keys',
          '/settings/watch-only',
          '/settings/export-seed',
          '/onboarding/create-or-import',
          '/onboarding/import-ivk',
        ])
          GoRoute(
            path: path,
            builder: (_, state) => Scaffold(body: Text(state.uri.toString())),
          ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          activeWalletProvider.overrideWith(_Active.new),
          walletsProvider.overrideWith((ref) async => wallets),
          walletKeyGroupsProvider.overrideWith(
            (ref, walletId) async =>
                walletId == _daily.id ? const [_dailySeedKey] : const [],
          ),
          balanceStreamProvider.overrideWith(
            balances ??
                (ref) => Stream.value(
                  Balance(
                    total: BigInt.from(2247523456789),
                    spendable: BigInt.from(2247523456789),
                    pending: BigInt.zero,
                  ),
                ),
          ),
        ],
        child: MaterialApp.router(
          theme: PTheme.dark(),
          routerConfig: router,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final swapsAllowed in [false, true]) {
    testWidgets('wallet tools respect swap permission $swapsAllowed', (
      tester,
    ) async {
      final activated = <String>[];
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            allowKomodoSwapApisProvider.overrideWithValue(swapsAllowed),
          ],
          child: MaterialApp(
            theme: PTheme.dark(),
            home: Scaffold(
              body: PaySheet(
                onSend: () => activated.add('send'),
                onReceive: () => activated.add('receive'),
                onVerify: () => activated.add('verify'),
                onSwap: () => activated.add('swap'),
              ),
            ),
          ),
        ),
      );
      expect(find.text('Wallet tools'), findsOneWidget);
      for (final label in ['Send', 'Receive', 'Verify payment']) {
        await tester.ensureVisible(find.text(label));
        await tester.tap(find.text(label));
      }
      await tester.ensureVisible(find.text('Swap'));
      final swap = find
          .ancestor(of: find.text('Swap'), matching: find.byType(InkWell))
          .first;
      final availableInBuild =
          kAtomicSwapsEnabled || kKdfReloadedPreviewEnabled;
      final enabled = availableInBuild && swapsAllowed;
      expect(tester.widget<InkWell>(swap).onTap != null, enabled);
      if (enabled) await tester.tap(find.text('Swap'));
      expect(activated, ['send', 'receive', 'verify', if (enabled) 'swap']);
      expect(
        find.text('Unavailable in this release'),
        availableInBuild ? findsNothing : findsOneWidget,
      );
      expect(
        find.text('Disabled'),
        availableInBuild && !swapsAllowed ? findsOneWidget : findsNothing,
      );
    });
  }

  testWidgets('tools use square artwork inside their wider alignment slot', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: PaySheet(
              onSend: () {},
              onReceive: () {},
              onVerify: () {},
              onSwap: () {},
              toolsOnly: true,
            ),
          ),
        ),
      ),
    );
    expect(find.text('Send'), findsNothing);
    final proof = find.byWidgetPredicate(
      (w) => w is PIcon && w.icon == Icons.fact_check_outlined,
    );
    final paint = find.descendant(
      of: proof,
      matching: find.byType(CustomPaint),
    );
    expect(tester.getSize(paint), const Size(22, 22));
    expect(find.text('Verify payment'), findsOneWidget);
  });

  for (final size in [
    const Size(320, 640),
    const Size(844, 390),
    const Size(1097, 706),
  ]) {
    testWidgets('every tool remains reachable at $size with enlarged text', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: PTheme.dark(),
            home: MediaQuery(
              data: MediaQueryData(
                size: size,
                textScaler: const TextScaler.linear(1.6),
              ),
              child: Scaffold(
                body: PaySheet(
                  onSend: () {},
                  onReceive: () {},
                  onVerify: () {},
                  onSwap: () {},
                ),
              ),
            ),
          ),
        ),
      );
      for (final label in ['Send', 'Receive', 'Verify payment', 'Swap']) {
        await tester.ensureVisible(find.text(label));
        await tester.pumpAndSettle();
        expect(find.text(label).hitTestable(), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'Wallets preserves management, account and recovery entry points',
    (tester) async {
      await pumpInventory(tester);
      expect(find.text(_daily.name), findsOneWidget);
      expect(find.text(_viewOnly.name), findsOneWidget);
      await tester.tap(find.text('Accounts & addresses'));
      await tester.pumpAndSettle();
      for (final label in [
        'Manage keys & addresses',
        'View only wallet',
        'Backup seed phrase',
      ]) {
        expect(find.text(label), findsOneWidget);
      }
      await tester.ensureVisible(find.text('Backup seed phrase'));
      await tester.tap(find.text('Backup seed phrase'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          Uri(
            path: '/settings/export-seed',
            queryParameters: {'walletId': _daily.id},
          ).toString(),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'switching inventory does not pop the page or mislabel old funds',
    (tester) async {
      final first = StreamController<Balance?>();
      final second = StreamController<Balance?>();
      addTearDown(first.close);
      addTearDown(second.close);
      await pumpInventory(
        tester,
        balances: (ref) => ref.watch(activeWalletProvider) == 'daily'
            ? first.stream
            : second.stream,
      );
      first.add(
        Balance(
          total: BigInt.from(12345000000),
          spendable: BigInt.from(12345000000),
          pending: BigInt.zero,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('123.45000000 ARRR'), findsOneWidget);
      await tester.ensureVisible(find.text(_viewOnly.name));
      await tester.tap(find.text(_viewOnly.name));
      await tester.pump();
      expect(find.byType(PayScreen), findsOneWidget);
      expect(find.bySemanticsLabel('123.45000000 ARRR'), findsNothing);
      expect(find.text('Loading balance...'), findsOneWidget);
      second.add(
        Balance(
          total: BigInt.from(500000000),
          spendable: BigInt.zero,
          pending: BigInt.zero,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('5.00000000 ARRR'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('masking removes inventory values immediately from semantics', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    try {
      await pumpInventory(tester, wallets: const [_daily]);
      await tester.tap(findMaterialTooltip('Hide balance'));
      await tester.pump();
      expect(find.bySemanticsLabel(RegExp('22,475|22475')), findsNothing);
      expect(find.bySemanticsLabel('••••••••'), findsOneWidget);
      final element = tester.element(find.byType(PayScreen));
      expect(
        ProviderScope.containerOf(element).read(balancesHiddenProvider),
        isTrue,
      );
    } finally {
      handle.dispose();
    }
  });

  testWidgets(
    'narrow inventory keeps precise small balances and all management actions',
    (tester) async {
      await pumpInventory(
        tester,
        size: const Size(320, 844),
        textScale: 1.6,
        wallets: const [_daily],
        balances: (ref) => Stream.value(
          Balance(
            total: BigInt.one,
            spendable: BigInt.one,
            pending: BigInt.zero,
          ),
        ),
      );
      expect(find.bySemanticsLabel('0.00000001 ARRR'), findsOneWidget);
      final heading = tester.widget<Text>(find.text('Wallets'));
      expect(heading.maxLines, 1);
      expect(heading.softWrap, isFalse);
      final amount = tester.widget<Text>(
        find.descendant(
          of: find.bySemanticsLabel('0.00000001 ARRR'),
          matching: find.byType(Text),
        ),
      );
      expect(amount.maxLines, 1);
      expect(amount.softWrap, isFalse);
      await tester.tap(
        find.byWidgetPredicate((w) => w is PopupMenuButton).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('Rename'), findsOneWidget);
      expect(find.text('Remove'), findsOneWidget);
      await tester.tap(find.text('Rename'));
      await tester.pumpAndSettle();
      expect(find.text('Rename wallet'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
}
