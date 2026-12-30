import 'swap_intent_store.dart';
import 'swap_models.dart';

enum SwapUnfilledCancellation {
  unavailable,
  available,
  noneRemaining;

  // Dispatch is recorded before submitting an order to KDF. A missing
  // acknowledgement alone does not establish that nothing was submitted.
  static bool canCancelLocally(SwapIntent intent) =>
      (intent.status == SwapIntentStatus.prepared ||
          (intent.status == SwapIntentStatus.recoveryRequired &&
              intent.canReprepare &&
              !intent.journal.keys.any((key) => key.startsWith('funding-')))) &&
      !intent.isRecoveryWithdrawal &&
      !intent.settlementStopped &&
      !intent.hasSignedSettlement &&
      !intent.hasDispatchedOrder &&
      intent.childSwapUuids.isEmpty &&
      !intent.journal.keys.any(
        (key) => key.startsWith(SwapExecutionJournal.legKeyPrefix),
      );

  factory SwapUnfilledCancellation.forIntent(SwapIntent intent) {
    if (canCancelLocally(intent)) return available;
    if (intent.status.isTerminal ||
        intent.journal['executionCancelled'] == true ||
        intent.journal['remainderCancelled'] == true) {
      return unavailable;
    }
    if (intent.plan.executionLegs.isEmpty) {
      return intent.status == SwapIntentStatus.limitOrderPlaced
          ? available
          : unavailable;
    }
    for (var index = 0; index < intent.plan.executionLegs.length; index++) {
      final leg = intent.journal[SwapExecutionJournal.legKey(index)];
      // Queued legs and older observations without proof of closure can
      // still have an unfilled amount, including a maker remainder.
      if (leg is! Map ||
          !(leg['orderClosed'] == true ||
              leg['orderClosed'] == null && leg['completed'] == true ||
              leg['skipped'] == true)) {
        return available;
      }
    }
    return noneRemaining;
  }
}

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

  static bool hasUnacknowledgedDispatch(SwapIntent intent) {
    if (intent.journal['orderDispatch'] != null &&
        intent.limitOrderUuid == null &&
        intent.marketSwapUuid == null) {
      return true;
    }
    // A prior leg may have supplied the order UUID even when the latest
    // request has no acknowledgement of its own.
    return intent.journal.entries.any((entry) {
      final leg = entry.value;
      return entry.key.startsWith(legKeyPrefix) &&
          leg is Map &&
          leg['dispatch'] != null &&
          leg['uuid'] == null;
    });
  }

  /// Child discovery order is independent of the order in which legs were
  /// planned. An ambiguous link cannot identify the order for recovery.
  static ({String uuid, SwapExecutionLeg leg})? orderForFill(
    SwapIntent intent,
    String fillUuid,
  ) {
    final owners = [
      for (final (index, leg) in intent.plan.executionLegs.indexed)
        if (intent.journal[legKey(index)] case {
          'children': final List<Object?> children,
          'uuid': final String orderUuid,
        })
          if (children.contains(fillUuid)) (uuid: orderUuid, leg: leg),
    ];
    return owners.length == 1 ? owners.single : null;
  }

  Future<SwapIntent> patch(SwapIntent intent, String key, Object value) =>
      store.update(
        intent.walletId,
        intent.id,
        (latest) => latest.copyWith(journal: {...latest.journal, key: value}),
      );

  Future<Map<String, dynamic>> send({
    required SwapIntent intent,
    required String action,
    Future<Map<String, dynamic>> Function()? prepare,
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
      if (prepare == null) {
        throw StateError('The saved signed transaction is missing.');
      }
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
