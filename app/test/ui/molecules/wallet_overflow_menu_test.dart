import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/core/ffi/generated/frb_generated.dart';
import 'package:pirate_wallet/core/ffi/generated/models.dart';
import 'package:pirate_wallet/core/providers/wallet_providers.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/design/tokens/colors.dart';
import 'package:pirate_wallet/features/pay/pay_screen.dart';
import 'package:pirate_wallet/features/settings/providers/preferences_providers.dart';
import 'package:pirate_wallet/features/settings/widgets/wallet_rescan_dialog.dart';
import 'package:pirate_wallet/ui/molecules/wallet_switcher.dart';

import '../../support/test_font_loader.dart';

const _dailySeedWallet = WalletMeta(
  id: 'daily',
  name: 'Daily Seed',
  createdAt: 0,
  watchOnly: false,
  birthdayHeight: 1500000,
  networkType: 'mainnet',
);

const _coldVaultSeedWallet = WalletMeta(
  id: 'vault',
  name: 'Cold Vault',
  createdAt: 0,
  watchOnly: false,
  birthdayHeight: 2400000,
  networkType: 'mainnet',
);

const _importedKeyWallet = WalletMeta(
  id: 'paper',
  name: 'Paper Import',
  createdAt: 0,
  watchOnly: false,
  birthdayHeight: 2100000,
  networkType: 'mainnet',
);

const _hybridSeedAndImportedWallet = WalletMeta(
  id: 'hybrid',
  name: 'Hybrid Vault',
  createdAt: 0,
  watchOnly: false,
  birthdayHeight: 2200000,
  networkType: 'mainnet',
);

const _viewOnlyWallet = WalletMeta(
  id: 'watch',
  name: 'Watch Vault',
  createdAt: 0,
  watchOnly: true,
  birthdayHeight: 2300000,
  networkType: 'mainnet',
);

const _seedKeyGroup = KeyGroupInfo(
  id: 1,
  label: 'Primary account',
  keyType: KeyTypeInfo.seed,
  spendable: true,
  hasSapling: true,
  hasIronwood: true,
  seedAccountIndex: 0,
  birthdayHeight: 1500000,
  createdAt: 0,
);

const _importedSpendingKeyGroup = KeyGroupInfo(
  id: 2,
  label: 'Imported paper key',
  keyType: KeyTypeInfo.importedSpending,
  spendable: true,
  hasSapling: true,
  hasIronwood: false,
  birthdayHeight: 2100000,
  createdAt: 0,
);

class _FixedActiveWallet extends ActiveWalletNotifier {
  _FixedActiveWallet(this._initialId);

  final String _initialId;

  @override
  String? build() => _initialId;

  @override
  Future<void> setActiveWallet(String id) async => state = id;
}

class _BiometricsOff extends BiometricsPreferenceNotifier {
  @override
  bool build() => false;
}

class _UnlockedSession extends AppUnlockedNotifier {
  @override
  bool build() => true;
}

class _ExportDialogApi extends Fake implements RustLibApi {
  final verifiedPassphrases = <String>[];
  final viewingExportCalls = <(String, int)>[];
  final fullExportCalls = <(String, int)>[];

  @override
  Future<bool> crateApiVerifyAppPassphrase({required String passphrase}) async {
    verifiedPassphrases.add(passphrase);
    return passphrase == 'valid-pass';
  }

  @override
  Future<List<KeyGroupInfo>> crateApiListKeyGroups({
    required String walletId,
  }) async => const [_seedKeyGroup];

  @override
  Future<KeyViewingExportInfo> crateApiExportKeyGroupViewingKeys({
    required String walletId,
    required int keyId,
  }) async {
    viewingExportCalls.add((walletId, keyId));
    return KeyViewingExportInfo(
      keyId: keyId,
      saplingViewingKey: 'zxviews1vaultsampleviewingkey',
      ironwoodViewingKey: 'pirate-extended-viewing-key1vaultsample',
    );
  }

  @override
  Future<KeyExportInfo> crateApiExportKeyGroupKeys({
    required String walletId,
    required int keyId,
  }) async {
    fullExportCalls.add((walletId, keyId));
    return KeyExportInfo(
      keyId: keyId,
      saplingViewingKey: 'zxviews1vaultsampleviewingkey',
      ironwoodViewingKey: 'pirate-extended-viewing-key1vaultsample',
      saplingSpendingKey: 'secret-extended-key-main1vaultsamplespend',
      ironwoodSpendingKey: null,
    );
  }
}

Finder _overflowMenuForWallet(String walletId) {
  final row = find.byKey(ValueKey('wallet-inventory-$walletId'));
  return find.descendant(
    of: row,
    matching: find.byWidgetPredicate((w) => w is PopupMenuButton),
  );
}

void main() {
  setUpAll(() async => loadTestFont('Inter', 'assets/fonts/Inter/Inter.ttf'));

  Future<GoRouter> pumpWalletHarness(
    WidgetTester tester, {
    String initialLocation = '/pay',
    String activeWalletId = 'daily',
    List<WalletMeta> wallets = const [
      _dailySeedWallet,
      _coldVaultSeedWallet,
      _importedKeyWallet,
      _viewOnlyWallet,
    ],
    Map<String, List<KeyGroupInfo>> keyGroups = const {
      'daily': [_seedKeyGroup],
      'vault': [_seedKeyGroup],
      'paper': [_importedSpendingKeyGroup],
      'hybrid': [_seedKeyGroup, _importedSpendingKeyGroup],
      'watch': [],
    },
    Future<List<KeyGroupInfo>> Function(String walletId)? keyGroupsLoader,
    List<(String, int)>? recordedRescans,
    Size size = const Size(430, 932),
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);

    final router = GoRouter(
      initialLocation: initialLocation,
      routes: [
        GoRoute(
          path: '/home',
          builder: (_, _) => const Scaffold(
            body: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [Text('Home route'), WalletSwitcherButton()],
              ),
            ),
          ),
        ),
        GoRoute(path: '/pay', builder: (_, _) => const PayScreen()),
        for (final path in [
          '/send',
          '/receive',
          '/payment-disclosure',
          '/settings/keys',
          '/settings/birthday-height',
          '/settings/export-seed',
          '/settings/watch-only',
          '/onboarding/create-or-import',
          '/onboarding/import-ivk',
        ])
          GoRoute(
            path: path,
            builder: (routeContext, state) => Scaffold(
              appBar: AppBar(
                leading: BackButton(onPressed: () => routeContext.pop()),
              ),
              body: Text('DEST:${state.uri}'),
            ),
          ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appUnlockedProvider.overrideWith(_UnlockedSession.new),
          activeWalletProvider.overrideWith(
            () => _FixedActiveWallet(activeWalletId),
          ),
          walletsProvider.overrideWith((ref) async => wallets),
          walletKeyGroupsProvider.overrideWith(
            (ref, walletId) => keyGroupsLoader != null
                ? keyGroupsLoader(walletId)
                : Future.value(keyGroups[walletId] ?? const <KeyGroupInfo>[]),
          ),
          rescanWalletProvider.overrideWithValue((walletId, fromHeight) async {
            recordedRescans?.add((walletId, fromHeight));
          }),
          walletRescanCheckpointLookupProvider.overrideWithValue(
            (_) async => null,
          ),
          biometricsEnabledProvider.overrideWith(_BiometricsOff.new),
          biometricAvailabilityProvider.overrideWith((ref) async => false),
          balanceStreamProvider.overrideWith(
            (ref) => Stream.value(
              Balance(
                total: BigInt.from(500000000),
                spendable: ref.watch(activeWalletProvider) == 'watch'
                    ? BigInt.zero
                    : BigInt.from(500000000),
                pending: BigInt.zero,
              ),
            ),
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
    return router;
  }

  testWidgets(
    'overflow menu adapts grouped items for seed, imported-key, and view-only wallets',
    (tester) async {
      await pumpWalletHarness(
        tester,
        wallets: const [
          _dailySeedWallet,
          _importedKeyWallet,
          _hybridSeedAndImportedWallet,
          _viewOnlyWallet,
        ],
      );

      expect(find.text('Imported key'), findsOneWidget);
      expect(find.text('Seed + imported keys'), findsOneWidget);
      expect(find.text('View only'), findsOneWidget);

      // 1. Full seed wallet: exposes Inspect & sync + Backup & keys + Manage.
      await tester.ensureVisible(_overflowMenuForWallet('daily'));
      await tester.tap(_overflowMenuForWallet('daily'));
      await tester.pumpAndSettle();

      for (final expected in [
        'Inspect & sync',
        'Keys & addresses',
        'Viewing keys',
        'Birthday height',
        'Rescan blockchain',
        'Backup & keys',
        'Backup seed phrase',
        'Export spending keys',
        'Rename',
        'Remove',
      ]) {
        expect(find.text(expected), findsWidgets);
      }

      // Dismiss popup menu cleanly.
      await tester.tapAt(const Offset(8, 8));
      await tester.pumpAndSettle();

      // 2. Imported spending key wallet: hides Backup seed phrase, keeps Export spending keys.
      await tester.ensureVisible(_overflowMenuForWallet('paper'));
      await tester.tap(_overflowMenuForWallet('paper'));
      await tester.pumpAndSettle();

      expect(find.text('Keys & addresses'), findsOneWidget);
      expect(find.text('Viewing keys'), findsOneWidget);
      expect(find.text('Birthday height'), findsOneWidget);
      expect(find.text('Rescan blockchain'), findsOneWidget);
      expect(find.text('Backup & keys'), findsOneWidget);
      expect(find.text('Backup seed phrase'), findsNothing);
      expect(find.text('Export spending keys'), findsOneWidget);

      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'This deletes "Paper Import" from this device. Make sure you have exported its spending keys offline if you want it back.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      // 3. Hybrid wallet (seed + imported spending keys): warns that seed alone does not restore imported keys.
      await tester.ensureVisible(_overflowMenuForWallet('hybrid'));
      await tester.tap(_overflowMenuForWallet('hybrid'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'This deletes "Hybrid Vault" from this device. Save both your recovery phrase and any separately imported spending keys. Your seed phrase alone cannot restore imported keys.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      // 4. View-only wallet: hides Backup & keys, Backup seed phrase, and Export spending keys.
      await tester.ensureVisible(_overflowMenuForWallet('watch'));
      await tester.tap(_overflowMenuForWallet('watch'));
      await tester.pumpAndSettle();

      expect(find.text('Inspect & sync'), findsOneWidget);
      expect(find.text('Keys & addresses'), findsOneWidget);
      expect(find.text('Viewing keys'), findsOneWidget);
      expect(find.text('Birthday height'), findsOneWidget);
      expect(find.text('Rescan blockchain'), findsOneWidget);
      expect(find.text('Backup & keys'), findsNothing);
      expect(find.text('Backup seed phrase'), findsNothing);
      expect(find.text('Export spending keys'), findsNothing);
      expect(find.text('Rename'), findsOneWidget);
      expect(find.text('Remove'), findsOneWidget);
    },
  );

  testWidgets(
    'active view-only wallet hides Send on PayScreen and explains read-only capabilities',
    (tester) async {
      await pumpWalletHarness(
        tester,
        activeWalletId: 'watch',
        wallets: const [_viewOnlyWallet, _dailySeedWallet],
      );

      expect(find.text('Send'), findsNothing);
      expect(find.text('Receive'), findsOneWidget);
      expect(
        find.text(
          'View-only wallet · You can receive and monitor funds, but cannot spend them.',
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'non-active wallet overflow actions target the selected wallet without mutating activeWalletProvider',
    (tester) async {
      final recordedRescans = <(String, int)>[];
      await pumpWalletHarness(
        tester,
        activeWalletId: 'daily',
        wallets: const [_dailySeedWallet, _coldVaultSeedWallet],
        recordedRescans: recordedRescans,
      );

      final container = ProviderScope.containerOf(
        tester.element(find.byType(PayScreen)),
      );
      expect(container.read(activeWalletProvider), 'daily');

      // 1. Keys & addresses on non-active Cold Vault targets walletId=vault.
      await tester.ensureVisible(_overflowMenuForWallet('vault'));
      await tester.tap(_overflowMenuForWallet('vault'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Keys & addresses'));
      await tester.pumpAndSettle();

      expect(
        find.text(
          'DEST:${Uri(path: '/settings/keys', queryParameters: {'walletId': 'vault'})}',
        ),
        findsOneWidget,
      );
      expect(container.read(activeWalletProvider), 'daily');

      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.byType(PayScreen), findsOneWidget);

      // 2. Birthday height on non-active Cold Vault targets walletId=vault.
      await tester.ensureVisible(_overflowMenuForWallet('vault'));
      await tester.tap(_overflowMenuForWallet('vault'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Birthday height'));
      await tester.pumpAndSettle();

      expect(
        find.text(
          'DEST:${Uri(path: '/settings/birthday-height', queryParameters: {'walletId': 'vault'})}',
        ),
        findsOneWidget,
      );
      expect(container.read(activeWalletProvider), 'daily');

      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();

      // 3. Backup seed phrase on non-active Cold Vault targets walletId=vault.
      await tester.ensureVisible(_overflowMenuForWallet('vault'));
      await tester.tap(_overflowMenuForWallet('vault'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Backup seed phrase'));
      await tester.pumpAndSettle();

      expect(
        find.text(
          'DEST:${Uri(path: '/settings/export-seed', queryParameters: {'walletId': 'vault'})}',
        ),
        findsOneWidget,
      );
      expect(container.read(activeWalletProvider), 'daily');

      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();

      // 4. Rescan blockchain on non-active Cold Vault labels Cold Vault and uses its birthday height.
      await tester.ensureVisible(_overflowMenuForWallet('vault'));
      await tester.tap(_overflowMenuForWallet('vault'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rescan blockchain'));
      await tester.pumpAndSettle();

      expect(find.text('Rescan Blockchain'), findsOneWidget);
      expect(find.text('Wallet: Cold Vault'), findsOneWidget);
      expect(find.widgetWithText(TextField, '2400000'), findsOneWidget);

      await tester.tap(find.text('Rescan'));
      await tester.pumpAndSettle();
      expect(recordedRescans, [('vault', 2400000)]);
    },
  );

  for (final platform in [TargetPlatform.android, TargetPlatform.macOS]) {
    testWidgets(
      'opening a wallet route from WalletSwitcherButton on $platform dismisses modal and pops back to caller',
      (tester) async {
        debugDefaultTargetPlatformOverride = platform;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);

        await pumpWalletHarness(
          tester,
          initialLocation: '/home',
          activeWalletId: 'daily',
          wallets: const [_dailySeedWallet, _coldVaultSeedWallet],
          size: platform == TargetPlatform.macOS
              ? const Size(1280, 900)
              : const Size(430, 932),
        );

        expect(find.text('Home route'), findsOneWidget);

        await tester.tap(find.byType(WalletSwitcherButton));
        await tester.pumpAndSettle();

        await tester.tap(_overflowMenuForWallet('vault'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Keys & addresses'));
        await tester.pumpAndSettle();

        expect(
          find.text(
            'DEST:${Uri(path: '/settings/keys', queryParameters: {'walletId': 'vault'})}',
          ),
          findsOneWidget,
        );

        // Pressing Back returns directly to /home with the switcher modal closed.
        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();

        expect(find.text('Home route'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('wallet-inventory-vault')),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
        debugDefaultTargetPlatformOverride = null;
      },
    );

    testWidgets(
      'transient WalletSwitcherButton on $platform completes rescan, viewing keys, and spending keys without unmounted ref crash',
      (tester) async {
        debugDefaultTargetPlatformOverride = platform;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        final api = _ExportDialogApi();
        RustLib.initMock(api: api);
        addTearDown(RustLib.dispose);

        final recordedRescans = <(String, int)>[];
        await pumpWalletHarness(
          tester,
          initialLocation: '/home',
          activeWalletId: 'daily',
          wallets: const [_dailySeedWallet, _coldVaultSeedWallet],
          recordedRescans: recordedRescans,
          size: platform == TargetPlatform.macOS
              ? const Size(1280, 900)
              : const Size(430, 932),
        );

        // 1. Rescan blockchain for inactive Cold Vault from transient switcher.
        await tester.tap(find.byType(WalletSwitcherButton));
        await tester.pumpAndSettle();
        await tester.tap(_overflowMenuForWallet('vault'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Rescan blockchain'));
        await tester.pumpAndSettle();

        expect(find.text('Rescan Blockchain'), findsOneWidget);
        expect(find.text('Wallet: Cold Vault'), findsOneWidget);
        await tester.tap(find.text('Rescan'));
        await tester.pumpAndSettle();
        expect(recordedRescans, [('vault', 2400000)]);
        expect(tester.takeException(), isNull);

        // 2. Viewing keys: cancel at passphrase gate, then complete authorization.
        await tester.tap(find.byType(WalletSwitcherButton));
        await tester.pumpAndSettle();
        await tester.tap(_overflowMenuForWallet('vault'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Viewing keys'));
        await tester.pumpAndSettle();

        expect(find.text('Verify passphrase'), findsOneWidget);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(api.viewingExportCalls, isEmpty);
        expect(api.fullExportCalls, isEmpty);

        await tester.tap(find.byType(WalletSwitcherButton));
        await tester.pumpAndSettle();
        await tester.tap(_overflowMenuForWallet('vault'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Viewing keys'));
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextField).last, 'valid-pass');
        await tester.tap(find.text('Verify'));
        await tester.pumpAndSettle();
        expect(find.text('zxviews1vaultsampleviewingkey'), findsOneWidget);
        expect(
          find.text('secret-extended-key-main1vaultsamplespend'),
          findsNothing,
        );
        expect(api.viewingExportCalls, [('vault', 1)]);
        expect(api.fullExportCalls, isEmpty);
        await tester.tap(find.text('Close'));
        await tester.pumpAndSettle();

        // 3. Export spending keys: cancel warning, then complete authorization.
        await tester.tap(find.byType(WalletSwitcherButton));
        await tester.pumpAndSettle();
        await tester.tap(_overflowMenuForWallet('vault'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Export spending keys'));
        await tester.pumpAndSettle();

        expect(find.text('Reveal spending keys?'), findsOneWidget);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(api.fullExportCalls, isEmpty);

        await tester.tap(find.byType(WalletSwitcherButton));
        await tester.pumpAndSettle();
        await tester.tap(_overflowMenuForWallet('vault'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Export spending keys'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Continue'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).last, 'valid-pass');
        await tester.tap(find.text('Verify'));
        await tester.pumpAndSettle();

        expect(
          find.text('secret-extended-key-main1vaultsamplespend'),
          findsOneWidget,
        );
        expect(api.viewingExportCalls, [('vault', 1)]);
        expect(api.fullExportCalls, [('vault', 1)]);
        await tester.tap(find.text('Close'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        debugDefaultTargetPlatformOverride = null;
      },
    );
  }

  testWidgets(
    'view-only wallets skip key inventory lookups on render and removal',
    (tester) async {
      final queriedWalletIds = <String>[];
      await pumpWalletHarness(
        tester,
        activeWalletId: 'watch',
        wallets: const [_viewOnlyWallet, _dailySeedWallet],
        keyGroupsLoader: (walletId) async {
          queriedWalletIds.add(walletId);
          return const [_seedKeyGroup];
        },
      );

      // Only the non-watch-only wallet triggers a key inventory lookup.
      expect(queriedWalletIds, ['daily']);

      await tester.ensureVisible(_overflowMenuForWallet('watch'));
      await tester.tap(_overflowMenuForWallet('watch'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();

      expect(
        find.text(
          'This removes "Watch Vault" from this device. You will need its viewing key to add it again.',
        ),
        findsOneWidget,
      );
      expect(queriedWalletIds, ['daily']);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'failed inventory blocks destructive removal until retry succeeds and reloads fresh keys after import',
    (tester) async {
      var failLookup = true;
      var keys = <KeyGroupInfo>[_seedKeyGroup];

      await pumpWalletHarness(
        tester,
        activeWalletId: 'daily',
        wallets: const [_dailySeedWallet],
        keyGroupsLoader: (walletId) async {
          if (failLookup) {
            throw StateError('inventory unavailable');
          }
          return List<KeyGroupInfo>.from(keys);
        },
      );

      // Row reflects error state without guessing backup capabilities.
      expect(find.textContaining('Could not load key details'), findsOneWidget);
      await tester.tap(_overflowMenuForWallet('daily'));
      await tester.pumpAndSettle();
      expect(find.text('Backup & keys'), findsNothing);
      expect(find.text('Backup seed phrase'), findsNothing);
      expect(find.text('Export spending keys'), findsNothing);
      expect(find.text('Retry key check'), findsOneWidget);

      // Opening Remove while inventory fails blocks destructive Remove and offers Retry.
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      expect(find.text('Remove wallet?'), findsOneWidget);
      expect(
        find.text(
          "Could not verify this wallet's keys before removing it. Retry before removing so you do not lose separately imported keys.",
        ),
        findsOneWidget,
      );
      expect(find.widgetWithText(ElevatedButton, 'Remove'), findsNothing);
      expect(find.text('Remove'), findsNothing);
      expect(find.text('Retry'), findsOneWidget);

      // Simulate backend recovery with seed-only inventory and tap Retry.
      failLookup = false;
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'This deletes "Daily Seed" from this device. Make sure you have the seed saved if you want it back.',
        ),
        findsOneWidget,
      );
      expect(find.text('Remove'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      // Simulate an imported spending key added to the same wallet before Remove is reopened.
      keys = <KeyGroupInfo>[_seedKeyGroup, _importedSpendingKeyGroup];
      await tester.tap(_overflowMenuForWallet('daily'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();

      // Fresh lookup on Remove picks up the imported key and displays the mixed warning.
      expect(
        find.text(
          'This deletes "Daily Seed" from this device. Save both your recovery phrase and any separately imported spending keys. Your seed phrase alone cannot restore imported keys.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'loading inventory hides backup actions and blocks destructive removal until resolved',
    (tester) async {
      final pending = Completer<List<KeyGroupInfo>>();
      await pumpWalletHarness(
        tester,
        activeWalletId: 'daily',
        wallets: const [_dailySeedWallet],
        keyGroupsLoader: (_) => pending.future,
      );

      expect(find.textContaining('Checking keys...'), findsOneWidget);
      await tester.tap(_overflowMenuForWallet('daily'));
      await tester.pumpAndSettle();
      expect(find.text('Backup & keys'), findsNothing);
      expect(find.text('Backup seed phrase'), findsNothing);
      expect(find.text('Export spending keys'), findsNothing);

      await tester.tap(find.text('Remove'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Remove wallet?'), findsOneWidget);
      expect(
        find.text('Checking wallet keys before removal...'),
        findsOneWidget,
      );
      expect(
        find.descendant(of: find.byType(Dialog), matching: find.text('Remove')),
        findsNothing,
      );

      // Resolve with legitimately empty inventory: shows verify-backups warning without assuming seed.
      pending.complete(const <KeyGroupInfo>[]);
      await tester.pumpAndSettle();
      expect(
        find.text(
          'This deletes "Daily Seed" from this device. Verify your backups under Keys & addresses before removing it.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'removal waits for refreshed inventory before advising which keys to save',
    (tester) async {
      final refresh = Completer<List<KeyGroupInfo>>();
      var calls = 0;
      await pumpWalletHarness(
        tester,
        activeWalletId: 'daily',
        wallets: const [_dailySeedWallet],
        keyGroupsLoader: (_) async {
          if (++calls == 1) return [_seedKeyGroup];
          return refresh.future;
        },
      );

      await tester.tap(_overflowMenuForWallet('daily'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(calls, 2);
      expect(find.text('Remove'), findsNothing);
      expect(find.textContaining('seed saved'), findsNothing);
      expect(
        find.text('Checking wallet keys before removal...'),
        findsOneWidget,
      );

      refresh.complete([_seedKeyGroup, _importedSpendingKeyGroup]);
      await tester.pumpAndSettle();
      expect(find.textContaining('Save both'), findsOneWidget);
      expect(find.text('Remove'), findsOneWidget);
    },
  );
}
