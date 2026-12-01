import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirate_wallet/core/ffi/generated/frb_generated.dart';
import 'package:pirate_wallet/core/ffi/generated/models.dart';
import 'package:pirate_wallet/core/providers/wallet_providers.dart';
import 'package:pirate_wallet/features/address_book/providers/address_book_provider.dart';

import '../../support/restored_wallet_api.dart';

const _address =
    'pirate1gnakevaf7kv2rpcjssahj9uql2juf7kacqra0ynf6j47wsk67evme0f6y0t2r2fl55dqxpktjch';
const _secondAddress =
    'pirate198r8udsqm0dw6wh8skxzwj6qa0n98cyl7x96s3ql4ap8aawrcvxrghh5a0mfr7na9022svflelf';

class _Contact {
  final int id;
  final String address;
  String label;
  String? notes;
  AddressBookColorTag colorTag;
  bool favorite = false;
  int uses = 0;

  _Contact(this.id, this.address, this.label, this.notes, this.colorTag);

  AddressBookEntryFfi forWallet(String walletId) => AddressBookEntryFfi(
    id: id,
    walletId: walletId,
    address: address,
    label: label,
    notes: notes,
    colorTag: colorTag,
    isFavorite: favorite,
    createdAt: 1,
    updatedAt: 1 + uses,
    lastUsedAt: uses == 0 ? null : uses + 1,
    useCount: uses,
  );
}

/// A deterministic shared store behind the existing generated FFI mock.
/// Tests never open a wallet database or use the network.
class _Api extends RestoredWalletApi {
  final contacts = <int, _Contact>{
    1: _Contact(1, _address, 'Alice', null, AddressBookColorTag.none),
  };
  final reads = <String>[];
  Completer<List<AddressBookEntryFfi>>? nextRead;
  Completer<void>? nextWrite;

  _Contact? canonical(String address) {
    final matches =
        contacts.values.where((entry) => entry.address == address).toList()
          ..sort((a, b) {
            final updated = b.uses.compareTo(a.uses);
            return updated == 0 ? a.id.compareTo(b.id) : updated;
          });
    return matches.firstOrNull;
  }

  @override
  Future<List<AddressBookEntryFfi>> crateApiListAddressBook({
    required String walletId,
  }) async {
    reads.add(walletId);
    final pending = nextRead;
    nextRead = null;
    return pending?.future ??
        contacts.values.map((entry) => entry.forWallet(walletId)).toList();
  }

  @override
  Future<String?> crateApiGetLabelForAddress({
    required String walletId,
    required String address,
  }) async => canonical(address)?.label;

  @override
  Future<AddressBookEntryFfi> crateApiAddAddressBookEntry({
    required String walletId,
    required String address,
    required String label,
    String? notes,
    required AddressBookColorTag colorTag,
  }) async {
    final contact = _Contact(2, address, label, notes, colorTag);
    contacts[contact.id] = contact;
    return contact.forWallet(walletId);
  }

  @override
  Future<AddressBookEntryFfi> crateApiUpdateAddressBookEntry({
    required String walletId,
    required int id,
    String? label,
    String? notes,
    AddressBookColorTag? colorTag,
    bool? isFavorite,
  }) async {
    final contact = contacts[id]!;
    contact.label = label ?? contact.label;
    contact.notes = notes ?? contact.notes;
    contact.colorTag = colorTag ?? contact.colorTag;
    contact.favorite = isFavorite ?? contact.favorite;
    final result = contact.forWallet(walletId);
    final pending = nextWrite;
    nextWrite = null;
    if (pending != null) await pending.future;
    return result;
  }

  @override
  Future<void> crateApiDeleteAddressBookEntry({
    required String walletId,
    required int id,
  }) async {
    contacts.remove(id);
  }

  @override
  Future<bool> crateApiToggleAddressBookFavorite({
    required String walletId,
    required int id,
  }) async {
    final contact = contacts[id]!;
    return contact.favorite = !contact.favorite;
  }

  @override
  Future<void> crateApiMarkAddressUsed({
    required String walletId,
    required String address,
  }) async {
    canonical(address)!.uses++;
  }
}

void main() {
  late _Api api;
  late ProviderContainer container;
  final first = addressBookProvider('first-seed');
  final second = addressBookProvider('second-seed');

  setUp(() {
    api = _Api();
    RustLib.initMock(api: api);
    container = ProviderContainer.test();
    container.read(appUnlockedProvider.notifier).unlocked = true;
  });
  tearDown(RustLib.dispose);

  Future<void> loadBoth() async {
    container.listen(first, (_, _) {});
    container.listen(second, (_, _) {});
    await container.pump();
    await Future<void>.delayed(Duration.zero);
  }

  test(
    'edits, favorites, usage and deletion update other cached wallets',
    () async {
      await loadBoth();
      final label = addressLabelProvider(('second-seed', _address));
      container.listen(label, (_, _) {});
      expect(await container.read(label.future), 'Alice');
      final notifier = container.read(first.notifier);
      final changed = container
          .read(first)
          .entries
          .single
          .copyWith(label: 'Alice updated', notes: 'Shared note');
      expect(await notifier.updateEntry(changed), isTrue);
      await container.pump();
      expect(container.read(second).entries.single.label, 'Alice updated');
      expect(container.read(second).entries.single.notes, 'Shared note');
      expect(container.read(second).entries.single.walletId, 'second-seed');
      expect(await container.read(label.future), 'Alice updated');

      expect(await notifier.toggleFavorite(1), isTrue);
      await container.pump();
      expect(
        container.read(favoriteAddressesProvider('second-seed')),
        hasLength(1),
      );
      await notifier.markUsed(_address);
      await container.pump();
      expect(
        container.read(recentAddressesProvider('second-seed')).single.useCount,
        1,
      );

      expect(await container.read(second.notifier).deleteEntry(1), isTrue);
      await container.pump();
      expect(container.read(first).entries, isEmpty);
      expect(await container.read(label.future), isNull);
    },
  );

  test(
    'adding a shared contact preserves the other page search filter',
    () async {
      await loadBoth();
      container.read(second.notifier).setSearchQuery('Bob');
      final created = await container
          .read(first.notifier)
          .addEntry(address: _secondAddress, label: 'Bob');
      expect(created, isNotNull);
      await container.pump();
      expect(container.read(second).entries, hasLength(2));
      expect(container.read(second).searchQuery, 'Bob');
      expect(container.read(second).filteredEntries.single.label, 'Bob');
    },
  );

  test('an older list response cannot undo a completed shared write', () async {
    await loadBoth();
    final oldContact = api.contacts[1]!.forWallet('first-seed');
    final delayed = api.nextRead = Completer<List<AddressBookEntryFfi>>();
    final refresh = container.read(first.notifier).refresh();
    await container
        .read(first.notifier)
        .addEntry(address: _secondAddress, label: 'Bob');
    delayed.complete([oldContact]);
    await refresh;
    await container.pump();
    expect(container.read(first).entries, hasLength(2));
    expect(container.read(second).entries, hasLength(2));
  });

  test(
    'conflicting imported labels use the same canonical contact as storage',
    () async {
      api.contacts[3] = _Contact(
        3,
        _address,
        'Newer contact name',
        null,
        AddressBookColorTag.none,
      )..uses = 10;
      await loadBoth();
      final notifier = container.read(first.notifier);
      final label = addressLabelProvider(('first-seed', _address));
      expect(await container.read(label.future), 'Newer contact name');
      await notifier.markUsed(_address);
      await container.pump();
      expect(
        container.read(first).entries.firstWhere((e) => e.id == 1).useCount,
        0,
      );
      expect(
        container.read(second).entries.firstWhere((e) => e.id == 3).useCount,
        11,
      );

      api.contacts[1]!.uses = 11;
      await notifier.refresh();
      expect(await container.refresh(label.future), 'Alice');
    },
  );

  test('locking clears cached contacts and rejects a late read', () async {
    await loadBoth();
    final oldContact = api.contacts[1]!.forWallet('first-seed');
    final delayed = api.nextRead = Completer<List<AddressBookEntryFfi>>();
    final refresh = container.read(first.notifier).refresh();
    container.read(appUnlockedProvider.notifier).unlocked = false;
    await container.pump();
    delayed.complete([oldContact]);
    await refresh;
    expect(container.read(first).entries, isEmpty);
    expect(container.read(second).entries, isEmpty);
    final readCount = api.reads.length;
    await container.read(first.notifier).refresh();
    expect(api.reads.length, readCount);
    expect(
      await container.read(
        addressLabelProvider(('first-seed', _address)).future,
      ),
      isNull,
    );
  });

  test(
    'decoy mode hides real contacts and normal unlock reloads them',
    () async {
      await loadBoth();
      final delayed = api.nextWrite = Completer<void>();
      final update = container
          .read(first.notifier)
          .updateEntry(
            container.read(first).entries.single.copyWith(label: 'New name'),
          );
      container.read(decoyModeProvider.notifier).enabled = true;
      await container.pump();
      delayed.complete();
      expect(await update, isFalse);
      expect(container.read(first).entries, isEmpty);
      expect(container.read(second).entries, isEmpty);
      expect(
        await container.read(
          addressLabelProvider(('first-seed', _address)).future,
        ),
        isNull,
      );

      container.read(decoyModeProvider.notifier).enabled = false;
      await container.pump();
      await Future<void>.delayed(Duration.zero);
      expect(container.read(first).entries.single.label, 'New name');
      expect(container.read(second).entries.single.label, 'New name');
    },
  );
}
