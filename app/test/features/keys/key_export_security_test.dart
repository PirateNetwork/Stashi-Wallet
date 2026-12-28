import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/core/ffi/generated/frb_generated.dart';
import 'package:pirate_wallet/core/ffi/generated/models.dart';
import 'package:pirate_wallet/core/providers/wallet_providers.dart';
import 'package:pirate_wallet/core/security/sensitive_action_authorization.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/features/keys/key_detail_screen.dart';
import 'package:pirate_wallet/features/keys/widgets/key_export_sheet.dart';
import 'package:pirate_wallet/features/settings/providers/preferences_providers.dart';

const _wallet = WalletMeta(
  id: 'vault-wallet',
  name: 'Vault Wallet',
  createdAt: 1700000000,
  watchOnly: false,
  birthdayHeight: 2400000,
);

const _saplingOnlyGroup = KeyGroupInfo(
  id: 1,
  label: 'Sapling imported',
  keyType: KeyTypeInfo.importedSpending,
  spendable: true,
  hasSapling: true,
  hasIronwood: false,
  birthdayHeight: 2400000,
  createdAt: 1700000000,
);

const _ironwoodOnlyGroup = KeyGroupInfo(
  id: 2,
  label: 'Ironwood imported',
  keyType: KeyTypeInfo.importedSpending,
  spendable: true,
  hasSapling: false,
  hasIronwood: true,
  birthdayHeight: 2400000,
  createdAt: 1700000001,
);

const _mixedSeedGroup = KeyGroupInfo(
  id: 3,
  label: 'Seed',
  keyType: KeyTypeInfo.seed,
  seedAccountIndex: 0,
  spendable: true,
  hasSapling: true,
  hasIronwood: true,
  birthdayHeight: 2400000,
  createdAt: 1700000002,
);

class _BiometricsOff extends BiometricsPreferenceNotifier {
  @override
  bool build() => false;

  @override
  Future<bool> readPersistedValue() async => false;
}

class _FixedActiveWallet extends ActiveWalletNotifier {
  _FixedActiveWallet(this._id);
  final String _id;

  @override
  String? build() => _id;
}

class _ScopedExportFakeApi extends Fake implements RustLibApi {
  _ScopedExportFakeApi({
    this.passphrase = 'valid-pass',
    this.groups = const [
      _saplingOnlyGroup,
      _ironwoodOnlyGroup,
      _mixedSeedGroup,
    ],
    this.onViewingExport,
    this.onFullExport,
  });

  final String passphrase;
  final List<KeyGroupInfo> groups;
  final Future<KeyViewingExportInfo> Function(String walletId, int keyId)?
  onViewingExport;
  final Future<KeyExportInfo> Function(String walletId, int keyId)?
  onFullExport;

  final verifiedPassphrases = <String>[];
  final viewingExportCalls = <(String, int)>[];
  final fullExportCalls = <(String, int)>[];

  @override
  Future<bool> crateApiVerifyAppPassphrase({required String passphrase}) async {
    verifiedPassphrases.add(passphrase);
    return passphrase == this.passphrase;
  }

  @override
  Future<List<KeyGroupInfo>> crateApiListKeyGroups({
    required String walletId,
  }) async => groups;

  @override
  Future<KeyViewingExportInfo> crateApiExportKeyGroupViewingKeys({
    required String walletId,
    required int keyId,
  }) async {
    viewingExportCalls.add((walletId, keyId));
    if (onViewingExport != null) {
      return onViewingExport!(walletId, keyId);
    }
    return switch (keyId) {
      1 => const KeyViewingExportInfo(
        keyId: 1,
        saplingViewingKey: 'zxviews1saplingonlykey',
        ironwoodViewingKey: null,
      ),
      2 => const KeyViewingExportInfo(
        keyId: 2,
        saplingViewingKey: null,
        ironwoodViewingKey: 'pirate-extended-viewing-key1ironwoodonly',
      ),
      _ => KeyViewingExportInfo(
        keyId: keyId,
        saplingViewingKey: 'zxviews1mixedkey$keyId',
        ironwoodViewingKey: 'pirate-extended-viewing-key1mixed$keyId',
      ),
    };
  }

  @override
  Future<KeyExportInfo> crateApiExportKeyGroupKeys({
    required String walletId,
    required int keyId,
  }) async {
    fullExportCalls.add((walletId, keyId));
    if (onFullExport != null) {
      return onFullExport!(walletId, keyId);
    }
    return KeyExportInfo(
      keyId: keyId,
      saplingViewingKey: 'zxviews1fullkey$keyId',
      ironwoodViewingKey: 'pirate-extended-viewing-key1full$keyId',
      saplingSpendingKey: 'secret-extended-key-main1spend$keyId',
      ironwoodSpendingKey: 'pirate-extended-spending-key1spend$keyId',
    );
  }

  @override
  Future<List<AddressBalanceInfo>> crateApiListAddressBalances({
    required String walletId,
    int? keyId,
  }) async => const [];

  @override
  Future<List<KeyAddressInfo>> crateApiListAddressesForKey({
    required String walletId,
    required int keyId,
  }) async => const [];
}

enum _WalletLookup { removed, failed, loading }

enum _Dismissal { lock, decoy, refresh }

void main() {
  Future<ProviderContainer> pumpHost(
    WidgetTester tester, {
    required _ScopedExportFakeApi api,
    bool unlocked = true,
    bool decoy = false,
    Future<List<WalletMeta>> Function()? loadWallets,
    required Widget child,
  }) async {
    RustLib.initMock(api: api);
    addTearDown(RustLib.dispose);

    final container = ProviderContainer.test(
      overrides: [
        activeWalletProvider.overrideWith(() => _FixedActiveWallet(_wallet.id)),
        walletsProvider.overrideWith(
          (ref) async => loadWallets == null ? [_wallet] : loadWallets(),
        ),
        biometricsEnabledProvider.overrideWith(_BiometricsOff.new),
        biometricAvailabilityProvider.overrideWith((ref) async => false),
        lockAppProvider.overrideWithValue(() async {}),
      ],
    );
    container.read(appUnlockedProvider.notifier).unlocked = unlocked;
    container.read(decoyModeProvider.notifier).enabled = decoy;

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(theme: PTheme.dark(), home: child),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  testWidgets(
    'viewing-only export uses scoped viewing FFI across Sapling-only, Ironwood-only, and mixed groups without calling full export',
    (tester) async {
      final api = _ScopedExportFakeApi();
      await pumpHost(
        tester,
        api: api,
        child: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () =>
                  showWalletViewingKeysDialog(context, wallet: _wallet),
              child: const Text('Export viewing'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Export viewing'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'valid-pass');
      await tester.tap(find.text('Verify'));
      await tester.pumpAndSettle();

      expect(api.viewingExportCalls, [
        (_wallet.id, 1),
        (_wallet.id, 2),
        (_wallet.id, 3),
      ]);
      expect(api.fullExportCalls, isEmpty);
      expect(find.text('zxviews1saplingonlykey'), findsOneWidget);
      expect(
        find.text('pirate-extended-viewing-key1ironwoodonly'),
        findsOneWidget,
      );
      expect(find.text('zxviews1mixedkey3'), findsOneWidget);
      expect(find.text('pirate-extended-viewing-key1mixed3'), findsOneWidget);
      expect(find.textContaining('secret-extended-key'), findsNothing);
      expect(find.textContaining('pirate-extended-spending-key'), findsNothing);
    },
  );

  testWidgets(
    'locking the app mid-export across multiple key groups aborts before presenting sensitive keys',
    (tester) async {
      final secondGroupGate = Completer<KeyExportInfo>();
      final api = _ScopedExportFakeApi(
        onFullExport: (walletId, keyId) async {
          if (keyId == 1) {
            return const KeyExportInfo(
              keyId: 1,
              saplingViewingKey: 'zxviews1group1',
              saplingSpendingKey: 'secret-extended-key-main1group1',
            );
          }
          return secondGroupGate.future;
        },
      );

      final container = await pumpHost(
        tester,
        api: api,
        child: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () =>
                  showWalletSpendingKeysDialog(context, wallet: _wallet),
              child: const Text('Export spending'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Export spending'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'valid-pass');
      await tester.tap(find.text('Verify'));
      await tester.pump();
      await tester.pump();

      // Group 1 finished and group 2 is now in flight; group 3 not yet requested.
      expect(api.fullExportCalls, [(_wallet.id, 1), (_wallet.id, 2)]);

      // Lock the app mid-export before group 2 returns.
      await container.read(appUnlockedProvider.notifier).lock();
      secondGroupGate.complete(
        const KeyExportInfo(
          keyId: 2,
          ironwoodViewingKey: 'pirate-extended-viewing-key1group2',
          ironwoodSpendingKey: 'pirate-extended-spending-key1group2',
        ),
      );
      await tester.pumpAndSettle();

      // Group 3 must never be queried and no sensitive keys or snackbar appear.
      expect(api.fullExportCalls, [(_wallet.id, 1), (_wallet.id, 2)]);
      expect(find.text('secret-extended-key-main1group1'), findsNothing);
      expect(find.text('pirate-extended-spending-key1group2'), findsNothing);
      expect(find.text('Spending keys'), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
    },
  );

  testWidgets(
    'switching into decoy mode mid-export across multiple key groups prevents displaying real keys',
    (tester) async {
      final secondGroupGate = Completer<KeyViewingExportInfo>();
      final api = _ScopedExportFakeApi(
        onViewingExport: (walletId, keyId) async {
          if (keyId == 1) {
            return const KeyViewingExportInfo(
              keyId: 1,
              saplingViewingKey: 'zxviews1realgroup1',
            );
          }
          return secondGroupGate.future;
        },
      );

      final container = await pumpHost(
        tester,
        api: api,
        child: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () =>
                  showWalletViewingKeysDialog(context, wallet: _wallet),
              child: const Text('Export viewing'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Export viewing'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'valid-pass');
      await tester.tap(find.text('Verify'));
      await tester.pump();
      await tester.pump();

      expect(api.viewingExportCalls, [(_wallet.id, 1), (_wallet.id, 2)]);

      // Switch to decoy mode while key group 2 is in flight.
      container.read(decoyModeProvider.notifier).enabled = true;
      secondGroupGate.complete(
        const KeyViewingExportInfo(
          keyId: 2,
          ironwoodViewingKey: 'pirate-extended-viewing-key1realgroup2',
        ),
      );
      await tester.pumpAndSettle();

      expect(api.viewingExportCalls, [(_wallet.id, 1), (_wallet.id, 2)]);
      expect(find.text('zxviews1realgroup1'), findsNothing);
      expect(find.text('pirate-extended-viewing-key1realgroup2'), findsNothing);
      expect(find.text('Viewing keys'), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
    },
  );

  testWidgets('failed initial lookup stops export before authentication', (
    tester,
  ) async {
    final api = _ScopedExportFakeApi();
    await pumpHost(
      tester,
      api: api,
      loadWallets: () async => throw StateError('Wallet lookup failed'),
      child: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () =>
                showWalletViewingKeysDialog(context, wallet: _wallet),
            child: const Text('Export viewing'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Export viewing'));
    await tester.pumpAndSettle();
    expect(find.text('Could not load wallets.'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(api.viewingExportCalls, isEmpty);
  });

  for (final state in _WalletLookup.values) {
    testWidgets(
      'export withholds key material when wallet lookup is ${state.name} mid-export',
      (tester) async {
        final exportGate = Completer<KeyViewingExportInfo>();
        final api = _ScopedExportFakeApi(
          groups: const [_saplingOnlyGroup, _ironwoodOnlyGroup],
          onViewingExport: (walletId, keyId) async {
            if (keyId == 1) {
              return const KeyViewingExportInfo(
                keyId: 1,
                saplingViewingKey: 'zxviews1deletedwalletkey1',
              );
            }
            return exportGate.future;
          },
        );
        final refresh = Completer<List<WalletMeta>>();
        var refreshing = false;
        final container = await pumpHost(
          tester,
          api: api,
          loadWallets: () async => refreshing ? refresh.future : [_wallet],
          child: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () =>
                    showWalletViewingKeysDialog(context, wallet: _wallet),
                child: const Text('Export viewing'),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Export viewing'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).last, 'valid-pass');
        await tester.tap(find.text('Verify'));
        await tester.pump();
        await tester.pump();

        expect(api.viewingExportCalls, [(_wallet.id, 1), (_wallet.id, 2)]);

        refreshing = true;
        container.invalidate(walletsProvider);
        final lookup = container.read(walletsProvider.future);
        switch (state) {
          case _WalletLookup.removed:
            refresh.complete([]);
            await lookup;
          case _WalletLookup.failed:
            refresh.completeError(StateError('Wallet lookup failed'));
            await expectLater(lookup, throwsStateError);
          case _WalletLookup.loading:
            addTearDown(() => refresh.complete([_wallet]));
        }
        exportGate.complete(
          const KeyViewingExportInfo(
            keyId: 2,
            ironwoodViewingKey: 'pirate-extended-viewing-key1deletedwalletkey2',
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('zxviews1deletedwalletkey1'), findsNothing);
        expect(
          find.text('pirate-extended-viewing-key1deletedwalletkey2'),
          findsNothing,
        );
        expect(find.text('Viewing keys'), findsNothing);
      },
    );
  }

  for (final event in _Dismissal.values) {
    testWidgets('open key export dialog closes on ${event.name}', (
      tester,
    ) async {
      final api = _ScopedExportFakeApi(groups: const [_saplingOnlyGroup]);
      final container = await pumpHost(
        tester,
        api: api,
        child: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () =>
                  showWalletViewingKeysDialog(context, wallet: _wallet),
              child: const Text('Export viewing'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Export viewing'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'valid-pass');
      await tester.tap(find.text('Verify'));
      await tester.pumpAndSettle();
      expect(find.text('zxviews1saplingonlykey'), findsOneWidget);

      switch (event) {
        case _Dismissal.lock:
          await container.read(appUnlockedProvider.notifier).lock();
        case _Dismissal.decoy:
          container.read(decoyModeProvider.notifier).enabled = true;
        case _Dismissal.refresh:
          container.invalidate(walletsProvider);
      }
      await tester.pumpAndSettle();
      expect(find.text('zxviews1saplingonlykey'), findsNothing);
      expect(find.text('Viewing keys'), findsNothing);
    });
  }

  testWidgets(
    'shared authorizeSensitiveAction rejects locked session and preserves byte-exact passphrases',
    (tester) async {
      const spacedPassphrase = '  exact pass é  ';
      final api = _ScopedExportFakeApi(passphrase: spacedPassphrase);
      SensitiveActionAuthorization? result;

      final container = await pumpHost(
        tester,
        api: api,
        unlocked: false,
        loadWallets: () async => const [
          _wallet,
          WalletMeta(
            id: 'another-wallet',
            name: 'Other wallet',
            createdAt: 1700000000,
            watchOnly: false,
            birthdayHeight: 2400000,
          ),
        ],
        child: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                result = await authorizeSensitiveAction(
                  context,
                  walletId: _wallet.id,
                  reason: 'Verify identity to export keys',
                );
              },
              child: const Text('Authorize'),
            ),
          ),
        ),
      );

      // Locked session is rejected immediately without opening a dialog.
      await tester.tap(find.text('Authorize'));
      await tester.pumpAndSettle();
      expect(result, isNull);
      expect(find.text('Verify passphrase'), findsNothing);

      // Unlock and verify byte-exact passphrase handling.
      container.read(appUnlockedProvider.notifier).unlocked = true;
      await tester.tap(find.text('Authorize'));
      await tester.pumpAndSettle();
      expect(find.text('Verify passphrase'), findsOneWidget);
      await tester.enterText(find.byType(TextField).last, spacedPassphrase);
      await tester.tap(find.text('Verify'));
      await tester.pumpAndSettle();

      expect(api.verifiedPassphrases, [spacedPassphrase]);
      expect(result, isNotNull);
      expect(result!.isDecoy, isFalse);
      expect(result!.isStillValidForWallet(container, _wallet.id), isTrue);
      expect(
        result!.isStillValidForWallet(container, 'another-wallet'),
        isFalse,
      );

      // Locking invalidates the returned authorization handle.
      await container.read(appUnlockedProvider.notifier).lock();
      expect(result!.isStillValidForWallet(container, _wallet.id), isFalse);
    },
  );

  testWidgets(
    'KeyDetailScreen uses shared auth and aborts key presentation if locked mid-export',
    (tester) async {
      final exportGate = Completer<KeyExportInfo>();
      final api = _ScopedExportFakeApi(
        groups: const [_mixedSeedGroup],
        onFullExport: (_, _) => exportGate.future,
      );

      final container = await pumpHost(
        tester,
        api: api,
        child: const KeyDetailScreen(keyId: 3, walletId: 'vault-wallet'),
      );

      await tester.tap(find.text('Export keys'));
      await tester.pumpAndSettle();
      expect(find.text('Verify passphrase'), findsOneWidget);
      await tester.enterText(find.byType(TextField).last, 'valid-pass');
      await tester.tap(find.text('Verify'));
      await tester.pump();
      await tester.pump();
      expect(api.fullExportCalls, [(_wallet.id, 3)]);

      await container.read(appUnlockedProvider.notifier).lock();
      exportGate.complete(
        const KeyExportInfo(
          keyId: 3,
          saplingViewingKey: 'zxviews1detailsecret',
          saplingSpendingKey: 'secret-extended-key-main1detailsecret',
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('zxviews1detailsecret'), findsNothing);
      expect(find.text('secret-extended-key-main1detailsecret'), findsNothing);
    },
  );
}
