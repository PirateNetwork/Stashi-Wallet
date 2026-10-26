import 'swap_models.dart';

abstract class SwapIntentStore {
  final Map<String, Future<void>> _writes = {};

  Future<List<SwapIntent>> load(String walletId);
  Future<void> save(String walletId, List<SwapIntent> intents);

  Future<T> _serialize<T>(String walletId, Future<T> Function() action) {
    final previous = _writes[walletId] ?? Future<void>.value();
    final next = previous.then((_) => action());
    // A failed write must fail its caller without poisoning subsequent reads.
    final tail = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    _writes[walletId] = tail;
    tail.whenComplete(() {
      if (identical(_writes[walletId], tail)) _writes.remove(walletId);
    });
    return next;
  }

  Future<SwapIntent?> find(String walletId, String intentId) async {
    await (_writes[walletId] ?? Future<void>.value());
    for (final entry in await load(walletId)) {
      if (entry.id == intentId) return entry;
    }
    return null;
  }

  Future<void> upsert(SwapIntent intent) =>
      _serialize(intent.walletId, () async {
        final intents = await load(intent.walletId);
        final index = intents.indexWhere((entry) => entry.id == intent.id);
        if (index >= 0) {
          intents[index] = intent;
        } else {
          intents.add(intent);
        }
        await save(intent.walletId, intents);
      });

  Future<SwapIntent> update(
    String walletId,
    String intentId,
    SwapIntent Function(SwapIntent) change,
  ) => _serialize(walletId, () async {
    final intents = await load(walletId);
    final index = intents.indexWhere((entry) => entry.id == intentId);
    if (index < 0) throw StateError('Swap recovery record is missing.');
    final updated = change(intents[index]);
    if (updated.id != intentId || updated.walletId != walletId) {
      throw StateError('A swap update cannot change its wallet or identity.');
    }
    intents[index] = updated;
    await save(walletId, intents);
    return updated;
  });

  Future<void> remove(String walletId, String intentId) =>
      _serialize(walletId, () async {
        final intents = await load(walletId);
        intents.removeWhere((intent) => intent.id == intentId);
        await save(walletId, intents);
      });
}

class InMemorySwapIntentStore extends SwapIntentStore {
  final Map<String, List<SwapIntent>> _entries = <String, List<SwapIntent>>{};

  @override
  Future<List<SwapIntent>> load(String walletId) async {
    return List<SwapIntent>.from(_entries[walletId] ?? const <SwapIntent>[]);
  }

  @override
  Future<void> save(String walletId, List<SwapIntent> intents) async {
    _entries[walletId] = List<SwapIntent>.from(intents);
  }
}
