import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../security/app_secure_storage.dart';
import 'swap_intent_store.dart';
import 'swap_models.dart';

class SecureStorageSwapIntentStore extends SwapIntentStore {
  SecureStorageSwapIntentStore({FlutterSecureStorage? storage})
    : _storage = storage ?? appSecureStorage;

  static const _keyPrefix = 'pirate_swap_intents_v1';

  final FlutterSecureStorage _storage;

  @override
  Future<List<SwapIntent>> load(String walletId) async {
    final raw = await _storage.read(key: _key(walletId));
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

  @override
  Future<void> save(String walletId, List<SwapIntent> intents) async {
    _validateWalletRecords(walletId, intents);
    // Even an explicit save must not erase an unreadable signed receipt.
    await load(walletId);
    final encoded = jsonEncode(
      intents.map((intent) => intent.toJson()).toList(),
    );
    await _storage.write(key: _key(walletId), value: encoded);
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
