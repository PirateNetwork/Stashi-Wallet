import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirate_wallet/core/ffi/generated/frb_generated.dart';
import 'package:pirate_wallet/core/providers/wallet_providers.dart';
import 'package:pirate_wallet/features/receive/receive_viewmodel.dart';

import '../../support/restored_wallet_api.dart';

class _Wallet extends ActiveWalletNotifier {
  @override
  String? build() => 'receive-error-test-wallet';
}

class _NormalMode extends DecoyModeNotifier {
  @override
  bool build() => false;
}

class _Api extends RestoredWalletApi {
  StateError? readError;
  StateError? rotationError;

  @override
  Future<String> crateApiCurrentReceiveAddress({
    required String walletId,
  }) async {
    if (readError case final error?) throw error;
    return super.crateApiCurrentReceiveAddress(walletId: walletId);
  }

  @override
  Future<String> crateApiNextReceiveAddress({required String walletId}) async {
    if (rotationError case final error?) throw error;
    return 'zs1new-test-address';
  }
}

void main() {
  late _Api api;
  late ProviderContainer container;

  setUp(() {
    api = _Api();
    RustLib.initMock(api: api);
    container = ProviderContainer.test(
      overrides: [
        activeWalletProvider.overrideWith(_Wallet.new),
        decoyModeProvider.overrideWith(_NormalMode.new),
      ],
    );
  });
  tearDown(RustLib.dispose);

  Future<void> initialise() async {
    container.listen(receiveViewModelProvider, (_, _) {});
    await Future<void>.delayed(Duration.zero);
  }

  test(
    'locked receive failures explain how to recover without native text',
    () async {
      api.readError = StateError('App is locked: private-fixture');
      await initialise();
      expect(
        container.read(receiveViewModelProvider).error,
        'Your wallet is locked. Unlock Stashi Wallet, then try again.',
      );
      expect(container.read(receiveViewModelProvider).isLoading, false);
    },
  );

  test(
    'failed new address keeps the usable previous address and safe message',
    () async {
      await initialise();
      final previousAddress = container
          .read(receiveViewModelProvider)
          .currentAddress;
      api.rotationError = StateError('native private-fixture');
      await container
          .read(receiveViewModelProvider.notifier)
          .generateNewAddress();
      final state = container.read(receiveViewModelProvider);
      expect(state.currentAddress, previousAddress);
      expect(state.isLoading, false);
      expect(
        state.error,
        'Could not create a new address. Your previous addresses still work. Please try again.',
      );
      expect(state.error, isNot(contains('private-fixture')));
    },
  );
}
