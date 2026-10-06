import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirate_wallet/core/ffi/generated/frb_generated.dart';
import 'package:pirate_wallet/core/ffi/generated/models.dart';
import 'package:pirate_wallet/core/providers/wallet_providers.dart';
import 'package:pirate_wallet/features/receive/address_history_selection.dart';
import 'package:pirate_wallet/features/receive/receive_viewmodel.dart';

import '../../support/restored_wallet_api.dart';

const _saplingAddress = 'zs1historicalsaplingaddress';
const _ironwoodAddress = 'pirate1firstironwoodaddress';

class _Wallet extends ActiveWalletNotifier {
  @override
  String? build() => 'ironwood-receive-test-wallet';
}

class _NormalMode extends DecoyModeNotifier {
  @override
  bool build() => false;
}

class _ActivatingApi extends RestoredWalletApi {
  bool ironwoodActive = false;
  String currentAddress = _saplingAddress;
  final storedAddresses = <String>[_saplingAddress];
  Completer<List<AddressBalanceInfo>>? delayedBalances;
  final balanceRequestStarted = Completer<void>();

  @override
  Future<List<KeyGroupInfo>> crateApiListKeyGroups({
    required String walletId,
  }) async => [
    const KeyGroupInfo(
      id: 1,
      label: 'Seed',
      keyType: KeyTypeInfo.seed,
      seedAccountIndex: 0,
      spendable: true,
      hasSapling: true,
      hasIronwood: true,
      birthdayHeight: 1,
      createdAt: 1,
    ),
  ];

  @override
  Future<List<KeyAddressInfo>> crateApiListAddressesForKey({
    required String walletId,
    required int keyId,
  }) async => [
    for (final address in storedAddresses)
      KeyAddressInfo(
        keyId: 1,
        address: address,
        diversifierIndex: 0,
        createdAt: 1,
        colorTag: AddressBookColorTag.none,
      ),
  ];

  @override
  Future<String> crateApiCurrentReceiveAddress({
    required String walletId,
  }) async {
    if (ironwoodActive && currentAddress == _saplingAddress) {
      currentAddress = _ironwoodAddress;
      storedAddresses.add(currentAddress);
    }
    return currentAddress;
  }

  @override
  Future<String> crateApiNextReceiveAddress({required String walletId}) async {
    currentAddress = 'pirate1nextironwoodaddress';
    storedAddresses.add(currentAddress);
    return currentAddress;
  }

  List<AddressBalanceInfo> balances() => [
    for (var index = 0; index < storedAddresses.length; index++)
      AddressBalanceInfo(
        address: storedAddresses[index],
        keyId: 1,
        addressId: index + 1,
        // Both pools start at index zero; they are distinct addresses.
        diversifierIndex: index < 2 ? 0 : 1,
        createdAt: index + 1,
        balance: index == 0 ? BigInt.from(400000000000) : BigInt.zero,
        spendable: index == 0 ? BigInt.from(400000000000) : BigInt.zero,
        pending: BigInt.zero,
        colorTag: AddressBookColorTag.none,
      ),
  ];

  @override
  Future<List<AddressBalanceInfo>> crateApiListAddressBalances({
    required String walletId,
    int? keyId,
  }) async {
    final delay = delayedBalances;
    if (delay != null) {
      delayedBalances = null;
      balanceRequestStarted.complete();
      return delay.future;
    }
    return balances();
  }
}

Future<ProviderContainer> _initializedContainer(_ActivatingApi api) async {
  RustLib.initMock(api: api);
  addTearDown(RustLib.dispose);
  final container = ProviderContainer.test(
    overrides: [
      activeWalletProvider.overrideWith(_Wallet.new),
      decoyModeProvider.overrideWith(_NormalMode.new),
    ],
  );
  container.listen(receiveViewModelProvider, (_, _) {});
  await Future<void>.delayed(Duration.zero);
  return container;
}

void main() {
  test(
    'activation switches current address and preserves both pool histories',
    () async {
      final api = _ActivatingApi();
      final container = await _initializedContainer(api);
      expect(
        container.read(receiveViewModelProvider).currentAddress,
        _saplingAddress,
      );

      api.ironwoodActive = true;
      await container
          .read(receiveViewModelProvider.notifier)
          .refreshAddressHistory(force: true);

      final state = container.read(receiveViewModelProvider);
      expect(state.currentAddress, _ironwoodAddress);
      expect(
        state.addressHistory.map((address) => address.address),
        containsAll([_saplingAddress, _ironwoodAddress]),
      );
      expect(
        state.addressHistory
            .where((address) => address.isActive)
            .single
            .address,
        _ironwoodAddress,
      );
      expect(state.diversifierIndex, 0);
      expect(
        state.addressHistory
            .singleWhere((a) => a.address == _saplingAddress)
            .balance,
        BigInt.from(400000000000),
      );

      final displayed = selectAddressHistory(
        addresses: state.addressHistory,
        section: AddressHistorySection.visible,
        sort: AddressHistorySort.newest,
        keyId: 1,
      );
      expect(displayed.map((address) => address.address), [
        _ironwoodAddress,
        _saplingAddress,
      ]);
    },
  );

  test(
    'an earlier balance refresh cannot undo a completed manual rotation',
    () async {
      final api = _ActivatingApi()..ironwoodActive = true;
      final container = await _initializedContainer(api);
      final notifier = container.read(receiveViewModelProvider.notifier);
      final oldBalances = api.balances();
      final delayed = Completer<List<AddressBalanceInfo>>();
      api.delayedBalances = delayed;
      final refresh = notifier.refreshAddressHistory(force: true);
      await api.balanceRequestStarted.future;

      await notifier.generateNewAddress();
      delayed.complete(oldBalances);
      await refresh;

      final state = container.read(receiveViewModelProvider);
      expect(state.currentAddress, 'pirate1nextironwoodaddress');
      expect(state.diversifierIndex, 1);
      expect(
        state.addressHistory.map((address) => address.address),
        containsAll([
          _saplingAddress,
          _ironwoodAddress,
          'pirate1nextironwoodaddress',
        ]),
      );
      expect(
        state.addressHistory
            .where((address) => address.isActive)
            .single
            .address,
        state.currentAddress,
      );
    },
  );
}
