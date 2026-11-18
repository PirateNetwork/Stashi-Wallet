import 'swap_intent_store.dart';
import 'swap_models.dart';

/// Serialises work within a wallet; a matching engine shares keys and balances.
/// Waiting jobs re-read their durable record after the preceding job finishes.
class SwapJobQueue {
  final Map<String, Future<void>> _tails = {};
  final Map<String, Future<void>> _jobs = {};

  Future<void> run(
    String walletId,
    String jobId,
    Future<void> Function() work,
  ) {
    final key = '$walletId/$jobId';
    final existing = _jobs[key];
    if (existing != null) return existing;
    final previous = _tails[walletId] ?? Future<void>.value();
    final job = previous.then((_) => work());
    final tail = job.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    _tails[walletId] = tail;
    _jobs[key] = job;
    tail.whenComplete(() {
      _jobs.remove(key);
      if (identical(_tails[walletId], tail)) _tails.remove(walletId);
    });
    return job;
  }
}

/// Stores signed bytes before a send and always retries those same bytes.
/// Storage belongs to SecureStorageSwapIntentStore; never export this payload.
class SwapExecutionJournal {
  SwapExecutionJournal(this.store);
  final SwapIntentStore store;

  static const legKeyPrefix = 'execution-leg-';
  static String legKey(int index) => '$legKeyPrefix$index';

  Future<SwapIntent> patch(SwapIntent intent, String key, Object value) =>
      store.update(
        intent.walletId,
        intent.id,
        (latest) => latest.copyWith(journal: {...latest.journal, key: value}),
      );

  Future<Map<String, dynamic>> send({
    required SwapIntent intent,
    required String action,
    required Future<Map<String, dynamic>> Function() prepare,
    required Future<bool> Function(Map<String, dynamic>) alreadyBroadcast,
    required Future<String> Function(Map<String, dynamic>) broadcast,
  }) async {
    final latest = await store.find(intent.walletId, intent.id);
    if (latest == null) throw StateError('Swap recovery record is missing.');
    var record = Map<String, dynamic>.from(
      latest.journal[action] as Map? ?? {},
    );
    if (record['broadcast'] == true) return record;
    if (record.isEmpty) {
      record = {...await prepare(), 'broadcast': false};
      if (record['txHash'] is! String || (record['txHash'] as String).isEmpty) {
        throw StateError(
          'A signed transaction must have a stable transaction ID.',
        );
      }
      await patch(latest, action, record);
    }
    // An earlier send might have succeeded before its response or journal write
    // was lost. An unindexed transaction is unknown, not proof of absence.
    if (!await alreadyBroadcast(record)) {
      final txid = await broadcast(record);
      if (txid.toLowerCase() != (record['txHash'] as String).toLowerCase()) {
        throw StateError('Broadcast returned a different transaction ID.');
      }
    }
    record = {
      ...record,
      'broadcast': true,
      'broadcastAt': DateTime.now().toUtc().toIso8601String(),
    };
    await patch(latest, action, record);
    return record;
  }
}
