import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show Int64List;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/core/ffi/generated/frb_generated.dart';
import 'package:pirate_wallet/core/ffi/generated/models.dart';
import 'package:pirate_wallet/core/providers/wallet_providers.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/design/tokens/colors.dart';
import 'package:pirate_wallet/features/keys/consolidate_key_screen.dart';
import 'package:pirate_wallet/features/keys/key_detail_screen.dart';
import 'package:pirate_wallet/features/keys/keys_screen.dart';
import 'package:pirate_wallet/features/keys/sweep_key_screen.dart';
import 'package:pirate_wallet/ui/atoms/p_button.dart';
import 'package:pirate_wallet/ui/organisms/p_app_bar.dart';

const _walletA = WalletMeta(
  id: 'wallet-a',
  name: 'Wallet Alpha',
  createdAt: 0,
  watchOnly: false,
  birthdayHeight: 1500000,
  networkType: 'mainnet',
);

const _walletB = WalletMeta(
  id: 'wallet-b',
  name: 'Wallet Beta',
  createdAt: 0,
  watchOnly: false,
  birthdayHeight: 2400000,
  networkType: 'mainnet',
);

const _sharedKeyId = 7;

const _walletAKey = KeyGroupInfo(
  id: _sharedKeyId,
  label: 'Alpha Spend Key',
  keyType: KeyTypeInfo.seed,
  spendable: true,
  hasSapling: true,
  hasIronwood: false,
  seedAccountIndex: 0,
  birthdayHeight: 1500000,
  createdAt: 0,
);

const _walletBKey = KeyGroupInfo(
  id: _sharedKeyId,
  label: 'Beta Spend Key',
  keyType: KeyTypeInfo.seed,
  spendable: true,
  hasSapling: true,
  hasIronwood: false,
  seedAccountIndex: 0,
  birthdayHeight: 2400000,
  createdAt: 0,
);

class _TrackingActiveWallet extends ActiveWalletNotifier {
  _TrackingActiveWallet(this._initial);

  final String _initial;
  final switches = <String>[];

  @override
  String? build() => _initial;

  @override
  Future<void> setActiveWallet(String id) async {
    switches.add(id);
    state = id;
  }
}

class _ScopedKeysApi extends Fake implements RustLibApi {
  final listedKeyWallets = <String>[];
  final consolidationBuilds = <(String, int, String)>[];
  final sweepBuilds = <(String, List<int>?, String)>[];

  @override
  Future<List<KeyGroupInfo>> crateApiListKeyGroups({
    required String walletId,
  }) async {
    listedKeyWallets.add(walletId);
    return switch (walletId) {
      'wallet-a' => const [_walletAKey],
      'wallet-b' => const [_walletBKey],
      _ => const <KeyGroupInfo>[],
    };
  }

  @override
  Future<List<AddressBalanceInfo>> crateApiListAddressBalances({
    required String walletId,
    int? keyId,
  }) async => [
    AddressBalanceInfo(
      address: walletId == 'wallet-b'
          ? 'zs1walletbaddress000000000000000000000000000'
          : 'zs1walletaaddress000000000000000000000000000',
      keyId: keyId ?? _sharedKeyId,
      addressId: 1,
      diversifierIndex: 0,
      createdAt: 1700000000,
      balance: BigInt.from(200000000),
      spendable: BigInt.from(200000000),
      pending: BigInt.zero,
      colorTag: AddressBookColorTag.none,
    ),
  ];

  @override
  Future<List<KeyAddressInfo>> crateApiListAddressesForKey({
    required String walletId,
    required int keyId,
  }) async => [
    KeyAddressInfo(
      keyId: keyId,
      address: walletId == 'wallet-b'
          ? 'zs1walletbaddress000000000000000000000000000'
          : 'zs1walletaaddress000000000000000000000000000',
      diversifierIndex: 0,
      label: null,
      createdAt: 1700000000,
      colorTag: AddressBookColorTag.none,
    ),
  ];

  @override
  Future<String> crateApiCurrentReceiveAddress({
    required String walletId,
  }) async => walletId == 'wallet-b'
      ? 'zs1walletbaddress000000000000000000000000000'
      : 'zs1walletaaddress000000000000000000000000000';

  @override
  Future<PendingTx> crateApiBuildConsolidationTx({
    required String walletId,
    required int keyId,
    required String targetAddress,
    BigInt? feeOpt,
  }) async {
    consolidationBuilds.add((walletId, keyId, targetAddress));
    return PendingTx(
      id: 'pending-consolidate',
      outputs: [
        Output(addr: targetAddress, amount: BigInt.from(199990000), memo: null),
      ],
      totalAmount: BigInt.from(199990000),
      fee: BigInt.from(10000),
      change: BigInt.zero,
      inputTotal: BigInt.from(200000000),
      numInputs: 2,
      expiryHeight: 4500000,
      createdAt: 1700000000,
    );
  }

  @override
  Future<PendingTx> crateApiBuildSweepTx({
    required String walletId,
    required String targetAddress,
    BigInt? feeOpt,
    Int64List? keyIdsFilter,
    Int64List? addressIdsFilter,
  }) async {
    sweepBuilds.add((
      walletId,
      keyIdsFilter?.map((e) => e.toInt()).toList(),
      targetAddress,
    ));
    return PendingTx(
      id: 'pending-sweep',
      outputs: [
        Output(addr: targetAddress, amount: BigInt.from(199990000), memo: null),
      ],
      totalAmount: BigInt.from(199990000),
      fee: BigInt.from(10000),
      change: BigInt.zero,
      inputTotal: BigInt.from(200000000),
      numInputs: 1,
      expiryHeight: 4500000,
      createdAt: 1700000000,
    );
  }
}

void main() {
  group('KeysScreen target-wallet sync eligibility', () {
    Future<void> pumpKeysScreen(
      WidgetTester tester, {
      required String activeWalletId,
      required String targetWalletId,
      required bool activeStreamSyncing,
      required Map<String, bool> walletSyncMap,
    }) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 900);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            activeWalletProvider.overrideWith(
              () => _TrackingActiveWallet(activeWalletId),
            ),
            walletsProvider.overrideWith(
              (ref) async => const [_walletA, _walletB],
            ),
            syncProgressStreamProvider.overrideWith(
              (ref) => Stream.value(
                SyncStatus(
                  localHeight: BigInt.from(100),
                  targetHeight: BigInt.from(activeStreamSyncing ? 200 : 100),
                  percent: activeStreamSyncing ? 50 : 100,
                  stage: activeStreamSyncing
                      ? SyncStage.notes
                      : SyncStage.verify,
                  blocksPerSecond: activeStreamSyncing ? 10 : 0,
                  notesDecrypted: BigInt.zero,
                  lastBatchMs: BigInt.zero,
                ),
              ),
            ),
            walletIsSyncingProvider.overrideWith(
              (ref, walletId) async => walletSyncMap[walletId] ?? false,
            ),
          ],
          child: MaterialApp(
            theme: PTheme.dark(),
            builder: (context, child) {
              AppColors.syncWithTheme(Theme.of(context).brightness);
              return child ?? const SizedBox.shrink();
            },
            home: KeyManagementScreen(
              walletId: targetWalletId,
              keyLoader: (walletId) async => walletId == 'wallet-b'
                  ? const [_walletBKey]
                  : const [_walletAKey],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets(
      'Wallet A syncing does not block seed account creation while managing Wallet B',
      (tester) async {
        await pumpKeysScreen(
          tester,
          activeWalletId: 'wallet-a',
          targetWalletId: 'wallet-b',
          activeStreamSyncing: true,
          walletSyncMap: const {'wallet-a': true, 'wallet-b': false},
        );

        expect(
          tester.widget<PAppBar>(find.byType(PAppBar)).subtitle,
          'Wallet: Wallet Beta',
        );
        final addOne = find.widgetWithText(PButton, 'Add next account');
        expect(addOne, findsOneWidget);
        expect(tester.widget<PButton>(addOne).onPressed, isNotNull);
      },
    );

    testWidgets(
      'Wallet B syncing blocks seed account creation for Wallet B while leaving Wallet A enabled',
      (tester) async {
        // Managing Wallet A while Wallet B is syncing -> Wallet A remains enabled.
        await pumpKeysScreen(
          tester,
          activeWalletId: 'wallet-a',
          targetWalletId: 'wallet-a',
          activeStreamSyncing: false,
          walletSyncMap: const {'wallet-a': false, 'wallet-b': true},
        );
        expect(
          tester.widget<PAppBar>(find.byType(PAppBar)).subtitle,
          'Wallet: Wallet Alpha',
        );
        final addAlpha = find.widgetWithText(PButton, 'Add next account');
        expect(tester.widget<PButton>(addAlpha).onPressed, isNotNull);

        // Managing Wallet B while Wallet B is syncing (even though active Wallet A is idle) -> disabled.
        await pumpKeysScreen(
          tester,
          activeWalletId: 'wallet-a',
          targetWalletId: 'wallet-b',
          activeStreamSyncing: false,
          walletSyncMap: const {'wallet-a': false, 'wallet-b': true},
        );
        expect(
          tester.widget<PAppBar>(find.byType(PAppBar)).subtitle,
          'Wallet: Wallet Beta',
        );
        final addBeta = find.widgetWithText(PButton, 'Add next account');
        expect(tester.widget<PButton>(addBeta).onPressed, isNull);
      },
    );
  });

  group('Consolidate and Sweep bind strictly to (walletId, keyId)', () {
    late _ScopedKeysApi api;

    setUp(() {
      api = _ScopedKeysApi();
      RustLib.initMock(api: api);
    });

    tearDown(RustLib.dispose);

    testWidgets(
      'opening Consolidate and Sweep for inactive Wallet B with shared keyId=7 never mutates active Wallet A',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1280, 900);
        addTearDown(tester.view.reset);

        final activeNotifier = _TrackingActiveWallet('wallet-a');
        final router = GoRouter(
          initialLocation: '/settings/keys/detail?keyId=7&walletId=wallet-b',
          routes: [
            GoRoute(
              path: '/settings/keys/detail',
              builder: (_, state) => KeyDetailScreen(
                keyId: int.parse(state.uri.queryParameters['keyId']!),
                walletId: state.uri.queryParameters['walletId'],
              ),
            ),
            GoRoute(
              path: '/settings/keys/consolidate',
              builder: (_, state) => ConsolidateKeyScreen(
                keyId: int.parse(state.uri.queryParameters['keyId']!),
                walletId: state.uri.queryParameters['walletId'],
              ),
            ),
            GoRoute(
              path: '/settings/keys/sweep',
              builder: (_, state) => SweepKeyScreen(
                keyId: int.parse(state.uri.queryParameters['keyId']!),
                walletId: state.uri.queryParameters['walletId'],
              ),
            ),
          ],
        );
        addTearDown(router.dispose);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              activeWalletProvider.overrideWith(() => activeNotifier),
              walletsProvider.overrideWith(
                (ref) async => const [_walletA, _walletB],
              ),
            ],
            child: MaterialApp.router(
              theme: PTheme.dark(),
              routerConfig: router,
              builder: (context, child) {
                AppColors.syncWithTheme(Theme.of(context).brightness);
                return child ?? const SizedBox.shrink();
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        // KeyDetailScreen shows Wallet Beta's key #7, not Wallet Alpha's key #7.
        expect(
          tester.widget<PAppBar>(find.byType(PAppBar)).subtitle,
          'Wallet: Wallet Beta',
        );
        expect(find.text('Beta Spend Key'), findsOneWidget);
        expect(find.text('Alpha Spend Key'), findsNothing);

        // Open Consolidate balances -> stays bound to (wallet-b, 7) without switching active wallet.
        await tester.tap(find.text('Consolidate balances'));
        await tester.pumpAndSettle();
        expect(activeNotifier.switches, isEmpty);
        expect(
          tester.widget<PAppBar>(find.byType(PAppBar)).subtitle,
          'Wallet: Wallet Beta',
        );
        expect(find.text('Beta Spend Key'), findsOneWidget);

        await tester.tap(find.text('Preview consolidation'));
        await tester.pumpAndSettle();
        expect(api.consolidationBuilds, [
          ('wallet-b', 7, 'zs1walletbaddress000000000000000000000000000'),
        ]);

        // Go back to KeyDetailScreen and open Sweep balance -> also stays bound to (wallet-b, 7).
        router.pop();
        await tester.pumpAndSettle();

        await tester.tap(find.text('Sweep balance'));
        await tester.pumpAndSettle();
        expect(activeNotifier.switches, isEmpty);
        expect(
          tester.widget<PAppBar>(find.byType(PAppBar)).subtitle,
          'Wallet: Wallet Beta',
        );
        expect(find.text('Beta Spend Key'), findsOneWidget);

        await tester.tap(find.text('Preview sweep'));
        await tester.pumpAndSettle();
        expect(api.sweepBuilds, hasLength(1));
        expect(api.sweepBuilds.single.$1, 'wallet-b');
        expect(api.sweepBuilds.single.$2, [7]);
        expect(
          api.sweepBuilds.single.$3,
          'zs1walletbaddress000000000000000000000000000',
        );
      },
    );
  });
}
