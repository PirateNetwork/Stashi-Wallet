import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirate_wallet/core/ffi/generated/frb_generated.dart';
import 'package:pirate_wallet/core/ffi/generated/models.dart';
import 'package:pirate_wallet/core/providers/wallet_providers.dart';
import 'package:pirate_wallet/features/keys/key_capabilities.dart';

const _fullWallet = WalletMeta(
  id: 'wallet-full',
  name: 'Full Wallet',
  createdAt: 0,
  watchOnly: false,
  birthdayHeight: 1500000,
  networkType: 'mainnet',
);

const _watchOnlyWallet = WalletMeta(
  id: 'wallet-watch',
  name: 'Watch Wallet',
  createdAt: 0,
  watchOnly: true,
  birthdayHeight: 1500000,
  networkType: 'mainnet',
);

const _seedKey = KeyGroupInfo(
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

const _importedSpendingKey = KeyGroupInfo(
  id: 2,
  label: 'Paper key',
  keyType: KeyTypeInfo.importedSpending,
  spendable: true,
  hasSapling: true,
  hasIronwood: false,
  birthdayHeight: 1600000,
  createdAt: 0,
);

const _importedViewingKey = KeyGroupInfo(
  id: 3,
  label: 'Audit viewing key',
  keyType: KeyTypeInfo.importedViewing,
  spendable: false,
  hasSapling: true,
  hasIronwood: true,
  birthdayHeight: 1700000,
  createdAt: 0,
);

class _FakeKeyInventoryApi extends Fake implements RustLibApi {
  int listCalls = 0;
  StateError? errorToThrow;
  List<KeyGroupInfo> keysToReturn = const <KeyGroupInfo>[];

  @override
  Future<List<KeyGroupInfo>> crateApiListKeyGroups({
    required String walletId,
  }) async {
    listCalls += 1;
    final err = errorToThrow;
    if (err != null) {
      throw err;
    }
    return keysToReturn;
  }

  @override
  Future<void> crateApiLockApp() async {}
}

void main() {
  group('WalletKeyInventoryState.resolve', () {
    test('seed-only inventory requires recovery phrase only', () {
      final state = WalletKeyInventoryState.resolve(
        wallet: _fullWallet,
        inventory: const AsyncData([_seedKey]),
      );

      expect(state, isA<WalletKeyInventoryReady>());
      final caps = (state as WalletKeyInventoryReady).capabilities;
      expect(caps.walletId, _fullWallet.id);
      expect(caps.isWatchOnly, isFalse);
      expect(caps.hasSeed, isTrue);
      expect(caps.hasSpendableKeys, isTrue);
      expect(caps.hasImportedSpendingKeys, isFalse);
      expect(caps.hasAnyKeys, isTrue);
      expect(
        caps.recoveryRequirement,
        WalletRecoveryRequirement.recoveryPhraseOnly,
      );
    });

    test('imported-only inventory requires imported spending keys only', () {
      final state = WalletKeyInventoryState.resolve(
        wallet: _fullWallet,
        inventory: const AsyncData([_importedSpendingKey]),
      );

      expect(state, isA<WalletKeyInventoryReady>());
      final caps = (state as WalletKeyInventoryReady).capabilities;
      expect(caps.walletId, _fullWallet.id);
      expect(caps.isWatchOnly, isFalse);
      expect(caps.hasSeed, isFalse);
      expect(caps.hasSpendableKeys, isTrue);
      expect(caps.hasImportedSpendingKeys, isTrue);
      expect(caps.hasAnyKeys, isTrue);
      expect(
        caps.recoveryRequirement,
        WalletRecoveryRequirement.importedSpendingKeysOnly,
      );
    });

    test('mixed seed + imported spending inventory requires both backups', () {
      final state = WalletKeyInventoryState.resolve(
        wallet: _fullWallet,
        inventory: const AsyncData([_seedKey, _importedSpendingKey]),
      );

      expect(state, isA<WalletKeyInventoryReady>());
      final caps = (state as WalletKeyInventoryReady).capabilities;
      expect(caps.walletId, _fullWallet.id);
      expect(caps.isWatchOnly, isFalse);
      expect(caps.hasSeed, isTrue);
      expect(caps.hasSpendableKeys, isTrue);
      expect(caps.hasImportedSpendingKeys, isTrue);
      expect(caps.hasAnyKeys, isTrue);
      expect(
        caps.recoveryRequirement,
        WalletRecoveryRequirement.recoveryPhraseAndImportedSpendingKeys,
      );
    });

    test('watch-only wallet resolves from metadata without inventory', () {
      final state = WalletKeyInventoryState.resolve(
        wallet: _watchOnlyWallet,
        inventory: null,
      );

      expect(state, isA<WalletKeyInventoryReady>());
      final caps = (state as WalletKeyInventoryReady).capabilities;
      expect(caps.walletId, _watchOnlyWallet.id);
      expect(caps.isWatchOnly, isTrue);
      expect(caps.hasSeed, isFalse);
      expect(caps.hasSpendableKeys, isFalse);
      expect(caps.hasImportedSpendingKeys, isFalse);
      expect(
        caps.recoveryRequirement,
        WalletRecoveryRequirement.viewingKeyOnly,
      );
    });

    test('non-watch-only wallet with viewing-only keys requires viewing key', () {
      final state = WalletKeyInventoryState.resolve(
        wallet: _fullWallet,
        inventory: const AsyncData([_importedViewingKey]),
      );

      expect(state, isA<WalletKeyInventoryReady>());
      final caps = (state as WalletKeyInventoryReady).capabilities;
      expect(caps.isWatchOnly, isFalse);
      expect(caps.hasSeed, isFalse);
      expect(caps.hasSpendableKeys, isFalse);
      expect(caps.hasImportedSpendingKeys, isFalse);
      expect(caps.hasAnyKeys, isTrue);
      expect(
        caps.recoveryRequirement,
        WalletRecoveryRequirement.viewingKeyOnly,
      );
    });

    test('loading inventory stays WalletKeyInventoryLoading with no flags', () {
      final fromLoading = WalletKeyInventoryState.resolve(
        wallet: _fullWallet,
        inventory: const AsyncLoading(),
      );
      final fromNull = WalletKeyInventoryState.resolve(
        wallet: _fullWallet,
        inventory: null,
      );

      expect(fromLoading, isA<WalletKeyInventoryLoading>());
      expect(fromLoading.walletId, _fullWallet.id);
      expect(fromNull, isA<WalletKeyInventoryLoading>());
      expect(fromNull.walletId, _fullWallet.id);
    });

    test('legitimately empty resolved inventory does not assume seed', () {
      final state = WalletKeyInventoryState.resolve(
        wallet: _fullWallet,
        inventory: const AsyncData(<KeyGroupInfo>[]),
      );

      expect(state, isA<WalletKeyInventoryReady>());
      final caps = (state as WalletKeyInventoryReady).capabilities;
      expect(caps.isWatchOnly, isFalse);
      expect(caps.hasSeed, isFalse);
      expect(caps.hasSpendableKeys, isFalse);
      expect(caps.hasImportedSpendingKeys, isFalse);
      expect(caps.hasAnyKeys, isFalse);
      expect(
        caps.recoveryRequirement,
        WalletRecoveryRequirement.verifyKeysBeforeRemoval,
      );
    });

    test('failed inventory stays WalletKeyInventoryError with error details', () {
      final failure = StateError('keychain locked');
      final state = WalletKeyInventoryState.resolve(
        wallet: _fullWallet,
        inventory: AsyncError(failure, StackTrace.current),
      );

      expect(state, isA<WalletKeyInventoryError>());
      final errorState = state as WalletKeyInventoryError;
      expect(errorState.walletId, _fullWallet.id);
      expect(errorState.error, same(failure));
    });
  });

  group('walletKeyGroupsProvider lifecycle and error propagation', () {
    late _FakeKeyInventoryApi api;

    setUp(() {
      api = _FakeKeyInventoryApi();
      RustLib.initMock(api: api);
    });

    tearDown(RustLib.dispose);

    test('propagates backend errors instead of falling back to empty list', () async {
      api.errorToThrow = StateError('database busy');
      final container = ProviderContainer.test();

      final sub = container.listen(
        walletKeyGroupsProvider(_fullWallet.id),
        (_, _) {},
      );
      addTearDown(sub.close);

      await expectLater(
        container.read(walletKeyGroupsProvider(_fullWallet.id).future),
        throwsA(isA<StateError>()),
      );
      expect(
        container.read(walletKeyGroupsProvider(_fullWallet.id)),
        isA<AsyncError<List<KeyGroupInfo>>>(),
      );
    });

    test('preserves legitimate empty inventory as AsyncData([])', () async {
      api.keysToReturn = const <KeyGroupInfo>[];
      final container = ProviderContainer.test();

      final result = await container.read(
        walletKeyGroupsProvider(_fullWallet.id).future,
      );
      expect(result, isEmpty);
      expect(
        container.read(walletKeyGroupsProvider(_fullWallet.id)),
        isA<AsyncData<List<KeyGroupInfo>>>(),
      );
    });

    test(
      'does not reload on unrelated runtime refreshes, but invalidates on lock',
      () async {
        api.keysToReturn = const [_seedKey];
        final container = ProviderContainer.test(
          overrides: [lockAppProvider.overrideWithValue(() async {})],
        );

        final sub = container.listen(
          walletKeyGroupsProvider(_fullWallet.id),
          (_, _) {},
        );
        addTearDown(sub.close);

        final first = await container.read(
          walletKeyGroupsProvider(_fullWallet.id).future,
        );
        expect(first, hasLength(1));
        expect(api.listCalls, 1);

        // Unrelated runtime and metadata refreshes must not reload inventory.
        container.read(refreshWalletRuntimeProvider)();
        container.read(refreshWalletsProvider)();
        await Future<void>.delayed(Duration.zero);
        expect(api.listCalls, 1);

        // Locking the app invalidates key inventory so stale data is cleared.
        api.keysToReturn = const [_seedKey, _importedSpendingKey];
        await container.read(appUnlockedProvider.notifier).lock();
        final reloaded = await container.read(
          walletKeyGroupsProvider(_fullWallet.id).future,
        );
        expect(reloaded, hasLength(2));
        expect(api.listCalls, 2);
      },
    );
  });
}
