import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirate_wallet/core/ffi/generated/frb_generated.dart';
import 'package:pirate_wallet/core/ffi/generated/models.dart';
import 'package:pirate_wallet/core/providers/wallet_providers.dart';
import 'package:pirate_wallet/features/address_book/providers/address_book_provider.dart';

import '../../support/restored_wallet_api.dart';

class _Api extends RestoredWalletApi {
  StateError? readError;
  StateError? deleteError;

  @override
  Future<List<AddressBookEntryFfi>> crateApiListAddressBook({
    required String walletId,
  }) async {
    if (readError case final error?) throw error;
    return [
      AddressBookEntryFfi(
        id: 1,
        walletId: walletId,
        address: 'zs1contact-address',
        label: 'Contact',
        colorTag: AddressBookColorTag.none,
        isFavorite: false,
        createdAt: 1,
        updatedAt: 1,
        useCount: 0,
      ),
    ];
  }

  @override
  Future<void> crateApiDeleteAddressBookEntry({
    required String walletId,
    required int id,
  }) async {
    if (deleteError case final error?) throw error;
  }
}

void main() {
  late _Api api;
  late ProviderContainer container;
  final provider = addressBookProvider('contact-error-test-wallet');
  setUp(() {
    api = _Api();
    RustLib.initMock(api: api);
    container = ProviderContainer.test();
    container.read(appUnlockedProvider.notifier).unlocked = true;
  });
  tearDown(RustLib.dispose);

  Future<void> initialise() async {
    container.listen(provider, (_, _) {});
    await Future<void>.delayed(Duration.zero);
  }

  test(
    'load failure gives retry guidance rather than native diagnostics',
    () async {
      api.readError = StateError('storage private-contact-fixture');
      await initialise();
      expect(container.read(provider).isLoading, false);
      expect(
        container.read(provider).error,
        'Could not load your contacts. Please retry.',
      );
      api.readError = null;
      await container.read(provider.notifier).refresh();
      expect(container.read(provider).error, isNull);
      expect(container.read(provider).entries.single.label, 'Contact');
    },
  );

  test(
    'failed deletion retains the contact and identifies the failed operation',
    () async {
      await initialise();
      api.deleteError = StateError('private-contact-fixture');
      expect(await container.read(provider.notifier).deleteEntry(1), false);
      expect(container.read(provider).entries.single.label, 'Contact');
      expect(
        container.read(provider).error,
        'Could not delete the contact. Please try again.',
      );
    },
  );
}
