import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../logging/keychain_diagnostics.dart';
import '../security/app_secure_storage.dart';
import 'swap_intent_store.dart';
import 'swap_keychain_access.dart';
import 'swap_models.dart';
import 'windows_legacy_swap_storage.dart';

class SecureStorageSwapIntentStore extends SwapIntentStore {
  SecureStorageSwapIntentStore({
    FlutterSecureStorage? storage,
    Future<String?> Function(String key)? legacyRead,
    SwapKeychainAccess? keychainAccess,
  }) : _storage = storage ?? appSecureStorage,
       _keychainAccess = keychainAccess ?? SwapKeychainAccess(),
       _legacyRead =
           legacyRead ??
           (storage == null && Platform.isWindows
               ? readLegacyWindowsSwapEntry
               : null);

  static const _keyPrefix = 'pirate_swap_intents_v1';
  static const _migrationKeyPrefix = 'pirate_swap_intents_windows_migrated_v1';

  final FlutterSecureStorage _storage;
  final SwapKeychainAccess _keychainAccess;
  final Future<String?> Function(String key)? _legacyRead;
  final _migrations = <String, Future<void>>{};

  @override
  Future<List<SwapIntent>> load(String walletId) =>
      _keychainAccess.run(walletId, () => _load(walletId));

  Future<List<SwapIntent>> _load(String walletId) async {
    final legacyRead = _legacyRead;
    if (legacyRead != null) {
      final migration = _migrations.putIfAbsent(
        walletId,
        () => _migrateWindowsRecords(walletId, legacyRead),
      );
      try {
        await migration;
      } finally {
        _migrations.removeWhere(
          (id, pending) => id == walletId && identical(pending, migration),
        );
      }
    }
    return _decode(
      walletId,
      await KeychainOperation.readSwapState.run(
        () => _storage.read(key: _key(walletId)),
      ),
    );
  }

  List<SwapIntent> _decode(String walletId, String? raw) {
    if (raw == null) return <SwapIntent>[];

    try {
      final decoded = jsonDecode(raw) as List;
      final intents = decoded
          .map(
            (entry) =>
                SwapIntent.fromJson(Map<String, dynamic>.from(entry as Map)),
          )
          .toList();
      _validateWalletRecords(walletId, intents);
      return intents;
    } catch (_) {
      // Treating unreadable recovery data as an empty wallet could overwrite
      // signed transaction receipts and allow the same action to be repeated.
      throw StateError(
        'Swap recovery records could not be read. Existing records were preserved. Do not start another swap until they can be recovered.',
      );
    }
  }

  Future<void> _migrateWindowsRecords(
    String walletId,
    Future<String?> Function(String key) readLegacy,
  ) async {
    final marker = '$_migrationKeyPrefix.$walletId';
    if (await _storage.read(key: marker) != null) return;

    final key = _key(walletId);
    final oldValue = await readLegacy(key);
    if (oldValue != null) {
      final existing = _decode(walletId, await _storage.read(key: key));
      final currentById = {for (final intent in existing) intent.id: intent};
      for (final intent in _decode(walletId, oldValue)) {
        final current = currentById[intent.id];
        if (current == null) {
          existing.add(intent);
        } else if (jsonEncode(current.toJson()) !=
            jsonEncode(intent.toJson())) {
          // Choosing between conflicting receipts could replay a transaction.
          throw StateError(
            'Previous and current swap recovery records disagree. Both were preserved.',
          );
        }
      }
      await _write(walletId, existing);
    }
    // Write the records first. An interruption before the marker is safe:
    // the next attempt recognizes records already copied with the same ID.
    await _storage.write(key: marker, value: '1');
  }

  @override
  Future<void> save(String walletId, List<SwapIntent> intents) =>
      _keychainAccess.run(walletId, () async {
        _validateWalletRecords(walletId, intents);
        // Even an explicit save must not erase an unreadable signed receipt.
        await _load(walletId);
        await _write(walletId, intents);
      });

  Future<void> _write(String walletId, List<SwapIntent> intents) async {
    final encoded = jsonEncode(
      intents.map((intent) => intent.toJson()).toList(),
    );
    await KeychainOperation.writeSwapState.run(
      () => _storage.write(key: _key(walletId), value: encoded),
    );
  }

  String _key(String walletId) => '$_keyPrefix.$walletId';

  void _validateWalletRecords(String walletId, List<SwapIntent> intents) {
    final identities = <String>{};
    for (final intent in intents) {
      final accepted = intent.acceptedQuote;
      if (intent.walletId != walletId ||
          intent.id.trim().isEmpty ||
          !identities.add(intent.id) ||
          (accepted != null &&
              (accepted.walletId != walletId ||
                  accepted.pair != intent.pair ||
                  accepted.side != intent.side))) {
        throw StateError(
          'Swap records contain inconsistent wallet identities.',
        );
      }
    }
  }
}
