/// Address book state management with FFI integration
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/address_entry.dart';
import '../../../core/errors/wallet_error_messages.dart';
import '../../../core/ffi/ffi_bridge.dart';
import '../../../core/i18n/arb_text_localizer.dart';
import '../../../core/providers/wallet_providers.dart';

// Wallet IDs remain an authorization context for FFI, while contacts are shared.
// Keep per-page filters, but refresh every cached context after a shared write.
final _addressBookChangesProvider =
    NotifierProvider<_AddressBookChanges, (int, String)>(
      _AddressBookChanges.new,
    );

class _AddressBookChanges extends Notifier<(int, String)> {
  @override
  (int, String) build() => (0, '');

  void changed(String walletId) => state = (state.$1 + 1, walletId);
}

// Match the default contact order in pirate-storage-sqlite/address_book.rs.
const _donationAddresses = [
  'pirate1gnakevaf7kv2rpcjssahj9uql2juf7kacqra0ynf6j47wsk67evme0f6y0t2r2fl55dqxpktjch',
  'pirate198r8udsqm0dw6wh8skxzwj6qa0n98cyl7x96s3ql4ap8aawrcvxrghh5a0mfr7na9022svflelf',
];

int _compareContacts(AddressEntry a, AddressEntry b) {
  if (a.isFavorite != b.isFavorite) return a.isFavorite ? -1 : 1;
  if (a.isFavorite) {
    int rank(AddressEntry entry) {
      final index = _donationAddresses.indexOf(entry.address);
      return index < 0 ? _donationAddresses.length : index;
    }

    final order = rank(a).compareTo(rank(b));
    if (order != 0) return order;
  }
  return a.label.compareTo(b.label);
}

/// Address book state
class AddressBookState {
  final List<AddressEntry> entries;
  final bool isLoading;
  final String? error;
  final String searchQuery;
  final ColorTag? filterColor;
  final bool showFavoritesOnly;

  const AddressBookState({
    this.entries = const [],
    this.isLoading = false,
    this.error,
    this.searchQuery = '',
    this.filterColor,
    this.showFavoritesOnly = false,
  });

  AddressBookState copyWith({
    List<AddressEntry>? entries,
    bool? isLoading,
    String? error,
    String? searchQuery,
    ColorTag? filterColor,
    bool? showFavoritesOnly,
  }) {
    return AddressBookState(
      entries: entries ?? this.entries,
      isLoading: isLoading ?? this.isLoading,
      error: error,
      searchQuery: searchQuery ?? this.searchQuery,
      filterColor: filterColor ?? this.filterColor,
      showFavoritesOnly: showFavoritesOnly ?? this.showFavoritesOnly,
    );
  }

  /// Get filtered entries
  List<AddressEntry> get filteredEntries {
    var result = List<AddressEntry>.of(entries);

    // Filter by favorites
    if (showFavoritesOnly) {
      result = result.where((e) => e.isFavorite).toList();
    }

    // Filter by color
    if (filterColor != null && filterColor != ColorTag.none) {
      result = result.where((e) => e.colorTag == filterColor).toList();
    }

    // Filter by search
    if (searchQuery.isNotEmpty) {
      final query = searchQuery.toLowerCase();
      result = result.where((e) {
        return e.label.toLowerCase().contains(query) ||
            e.address.toLowerCase().contains(query) ||
            (e.notes?.toLowerCase().contains(query) ?? false);
      }).toList();
    }

    // Pinned donation defaults lead, followed by other contacts alphabetically.
    result.sort(_compareContacts);

    return result;
  }

  /// Get entries by color
  Map<ColorTag, int> get colorCounts {
    final counts = <ColorTag, int>{};
    for (final entry in entries) {
      counts[entry.colorTag] = (counts[entry.colorTag] ?? 0) + 1;
    }
    return counts;
  }

  /// Get favorite count
  int get favoriteCount => entries.where((e) => e.isFavorite).length;
}

/// Convert FFI color tag to model color tag
ColorTag _ffiColorTagToModel(AddressBookColorTag ffiTag) {
  switch (ffiTag) {
    case AddressBookColorTag.none:
      return ColorTag.none;
    case AddressBookColorTag.red:
      return ColorTag.red;
    case AddressBookColorTag.orange:
      return ColorTag.orange;
    case AddressBookColorTag.yellow:
      return ColorTag.yellow;
    case AddressBookColorTag.green:
      return ColorTag.green;
    case AddressBookColorTag.blue:
      return ColorTag.blue;
    case AddressBookColorTag.purple:
      return ColorTag.purple;
    case AddressBookColorTag.pink:
      return ColorTag.pink;
    case AddressBookColorTag.gray:
      return ColorTag.gray;
  }
}

/// Convert model color tag to FFI color tag
AddressBookColorTag _modelColorTagToFfi(ColorTag modelTag) {
  switch (modelTag) {
    case ColorTag.none:
      return AddressBookColorTag.none;
    case ColorTag.red:
      return AddressBookColorTag.red;
    case ColorTag.orange:
      return AddressBookColorTag.orange;
    case ColorTag.yellow:
      return AddressBookColorTag.yellow;
    case ColorTag.green:
      return AddressBookColorTag.green;
    case ColorTag.blue:
      return AddressBookColorTag.blue;
    case ColorTag.purple:
      return AddressBookColorTag.purple;
    case ColorTag.pink:
      return AddressBookColorTag.pink;
    case ColorTag.gray:
      return AddressBookColorTag.gray;
  }
}

/// Convert FFI entry to model entry
AddressEntry _ffiEntryToModel(AddressBookEntryFfi ffi) {
  return AddressEntry(
    id: ffi.id,
    walletId: ffi.walletId,
    address: ffi.address,
    label: ffi.label,
    notes: ffi.notes,
    colorTag: _ffiColorTagToModel(ffi.colorTag),
    isFavorite: ffi.isFavorite,
    createdAt: ffi.createdAt,
    updatedAt: ffi.updatedAt,
    lastUsedAt: ffi.lastUsedAt,
    useCount: ffi.useCount,
  );
}

/// Address book notifier with FFI integration
class AddressBookNotifier extends Notifier<AddressBookState> {
  final String? _walletId;
  int _session = 0;
  int _loadRequest = 0;

  AddressBookNotifier([this._walletId]);

  String get walletId => _walletId ?? '';

  @override
  AddressBookState build() {
    final session = ++_session;
    final unlocked = ref.watch(appUnlockedProvider);
    final decoy = ref.watch(decoyModeProvider);
    if (!unlocked || decoy) return const AddressBookState();

    ref.listen(_addressBookChangesProvider, (_, change) {
      _loadEntries(clearEntries: change.$2 != walletId);
    });
    // A Notifier cannot read its state until build has returned.
    Future.microtask(() {
      if (_isCurrent(session)) _loadEntries();
    });
    return const AddressBookState(isLoading: true);
  }

  bool _isCurrent(int session) =>
      ref.mounted &&
      session == _session &&
      ref.read(appUnlockedProvider) &&
      !ref.read(decoyModeProvider);

  void _notifyChanged() {
    // An older list request must not overwrite a successful local mutation.
    _loadRequest++;
    ref.read(_addressBookChangesProvider.notifier).changed(walletId);
  }

  /// Load entries from FFI storage
  Future<void> _loadEntries({bool clearEntries = false}) async {
    final session = _session;
    if (!_isCurrent(session)) return;
    final request = ++_loadRequest;
    state = state.copyWith(
      entries: clearEntries ? const [] : null,
      isLoading: true,
      error: null,
    );

    try {
      final ffiEntries = await AddressBookEntryFfi.listAddressBook(walletId);
      final entries = ffiEntries.map(_ffiEntryToModel).toList();
      if (!_isCurrent(session) || request != _loadRequest) return;
      state = state.copyWith(entries: entries, isLoading: false);
    } catch (e) {
      if (!_isCurrent(session) || request != _loadRequest) return;
      state = state.copyWith(
        isLoading: false,
        error: walletOperationErrorMessage(
          e,
          fallback: 'Could not load your contacts. Please retry.'.tr,
        ),
      );
    }
  }

  /// Refresh entries
  Future<void> refresh() => _loadEntries();

  /// Add new entry via FFI
  Future<AddressEntry?> addEntry({
    required String address,
    required String label,
    String? notes,
    ColorTag colorTag = ColorTag.none,
  }) async {
    final session = _session;
    if (!_isCurrent(session)) return null;
    try {
      // Validate locally first
      final tempEntry = AddressEntry.create(
        walletId: walletId,
        address: address,
        label: label,
        notes: notes,
        colorTag: colorTag,
      );

      final errors = tempEntry.validate();
      if (errors.isNotEmpty) {
        state = state.copyWith(error: errors.first);
        return null;
      }

      // Add via FFI
      final ffiEntry = await AddressBookEntryFfi.addAddressBookEntry(
        walletId: walletId,
        address: address,
        label: label,
        notes: notes,
        colorTag: _modelColorTagToFfi(colorTag),
      );

      final newEntry = _ffiEntryToModel(ffiEntry);
      if (!_isCurrent(session)) return null;

      state = state.copyWith(
        entries: [...state.entries, newEntry],
        isLoading: false,
        error: null,
      );
      _notifyChanged();

      return newEntry;
    } catch (e) {
      if (!_isCurrent(session)) return null;
      const invalidAddress = 'Enter a valid Sapling or Ironwood address.';
      state = state.copyWith(
        error: e.toString().contains(invalidAddress)
            ? 'Enter a valid Sapling or Ironwood address.'.tr
            : walletOperationErrorMessage(
                e,
                fallback: 'Could not save the contact. Check the details and try again.'
                    .tr,
              ),
      );
      return null;
    }
  }

  /// Update entry via FFI
  Future<bool> updateEntry(AddressEntry entry) async {
    final session = _session;
    if (!_isCurrent(session)) return false;
    try {
      final errors = entry.validate();
      if (errors.isNotEmpty) {
        state = state.copyWith(error: errors.first);
        return false;
      }

      // Update via FFI
      final ffiEntry = await AddressBookEntryFfi.updateAddressBookEntry(
        walletId: walletId,
        id: entry.id,
        label: entry.label,
        notes: entry.notes,
        colorTag: _modelColorTagToFfi(entry.colorTag),
        isFavorite: entry.isFavorite,
      );

      final updated = _ffiEntryToModel(ffiEntry);
      if (!_isCurrent(session)) return false;

      // Update local state
      final entries = state.entries.map((e) {
        return e.id == entry.id ? updated : e;
      }).toList();

      state = state.copyWith(entries: entries, isLoading: false, error: null);
      _notifyChanged();
      return true;
    } catch (e) {
      if (!_isCurrent(session)) return false;
      state = state.copyWith(
        error: walletOperationErrorMessage(
          e,
          fallback:
              'Could not save the contact. Check the details and try again.'.tr,
        ),
      );
      return false;
    }
  }

  /// Delete entry via FFI
  Future<bool> deleteEntry(int id) async {
    final session = _session;
    if (!_isCurrent(session)) return false;
    try {
      // Delete via FFI
      await AddressBookEntryFfi.deleteAddressBookEntry(walletId, id);
      if (!_isCurrent(session)) return false;

      // Remove from local state
      final entries = state.entries.where((e) => e.id != id).toList();
      state = state.copyWith(entries: entries, isLoading: false, error: null);
      _notifyChanged();
      return true;
    } catch (e) {
      if (!_isCurrent(session)) return false;
      state = state.copyWith(
        error: walletOperationErrorMessage(
          e,
          fallback: 'Could not delete the contact. Please try again.'.tr,
        ),
      );
      return false;
    }
  }

  /// Toggle favorite via FFI
  Future<bool> toggleFavorite(int id) async {
    final session = _session;
    if (!_isCurrent(session)) return false;
    try {
      // Toggle via FFI
      final newFavoriteState =
          await AddressBookEntryFfi.toggleAddressBookFavorite(walletId, id);
      if (!_isCurrent(session)) return false;

      // Update local state
      final entries = state.entries.map((e) {
        if (e.id == id) {
          return e.copyWith(
            isFavorite: newFavoriteState,
            updatedAt: DateTime.now(),
          );
        }
        return e;
      }).toList();

      state = state.copyWith(entries: entries, isLoading: false, error: null);
      _notifyChanged();
      return true;
    } catch (e) {
      if (!_isCurrent(session)) return false;
      state = state.copyWith(
        error: walletOperationErrorMessage(
          e,
          fallback:
              'Could not save the contact. Check the details and try again.'.tr,
        ),
      );
      return false;
    }
  }

  /// Mark address as used via FFI
  Future<void> markUsed(String address) async {
    final session = _session;
    if (!_isCurrent(session)) return;
    try {
      // Storage selects the canonical contact if imported details conflict.
      // Reload its actual timestamp/count instead of approximating locally.
      await AddressBookEntryFfi.markAddressUsed(walletId, address);
      if (!_isCurrent(session)) return;
      _notifyChanged();
    } catch (e) {
      // Silent fail for usage tracking
    }
  }

  /// Set search query
  void setSearchQuery(String query) {
    state = state.copyWith(searchQuery: query);
  }

  /// Set color filter
  void setColorFilter(ColorTag? color) {
    state = state.copyWith(filterColor: color);
  }

  /// Toggle favorites filter
  void toggleFavoritesFilter() {
    state = state.copyWith(showFavoritesOnly: !state.showFavoritesOnly);
  }

  /// Clear filters
  void clearFilters() {
    state = state.copyWith(
      searchQuery: '',
      filterColor: null,
      showFavoritesOnly: false,
    );
  }
}

/// Provider for address book
AddressBookNotifier _createAddressBookNotifier(String walletId) {
  return AddressBookNotifier(walletId);
}

final addressBookProvider =
    NotifierProvider.family<AddressBookNotifier, AddressBookState, String>(
      _createAddressBookNotifier,
    );

/// Provider for recently used addresses
final recentAddressesProvider = Provider.family<List<AddressEntry>, String>((
  ref,
  walletId,
) {
  final state = ref.watch(addressBookProvider(walletId));
  return state.entries.where((e) => e.lastUsedAt != null).toList()..sort(
    (a, b) =>
        (b.lastUsedAt ?? DateTime(0)).compareTo(a.lastUsedAt ?? DateTime(0)),
  );
});

/// Provider for favorites
final favoriteAddressesProvider = Provider.family<List<AddressEntry>, String>((
  ref,
  walletId,
) {
  final state = ref.watch(addressBookProvider(walletId));
  return state.entries.where((e) => e.isFavorite).toList()
    ..sort(_compareContacts);
});

/// Provider for label lookup (for transaction history)
final addressLabelProvider = FutureProvider.family<String?, (String, String)>((
  ref,
  params,
) async {
  ref.watch(_addressBookChangesProvider);
  if (!ref.watch(appUnlockedProvider) || ref.watch(decoyModeProvider)) {
    return null;
  }
  final (walletId, address) = params;
  return AddressBookEntryFfi.getLabelForAddress(walletId, address);
});
