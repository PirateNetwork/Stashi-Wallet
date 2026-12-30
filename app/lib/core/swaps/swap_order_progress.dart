import 'package:decimal/decimal.dart';

import 'swap_execution_journal.dart';
import 'swap_execution_status.dart';
import 'swap_models.dart';

extension MakerOrderProgress on SwapIntent {
  List<MakerPause> get makerPauses {
    if (status != SwapIntentStatus.limitOrderPlaced) return const [];
    // An execution plan has at most one maker, always the final leg.
    final legs = plan.executionLegs;
    if (legs.isNotEmpty && !legs.last.isMaker) return const [];
    final record = legs.isEmpty
        ? journal
        : journal[SwapExecutionJournal.legKey(legs.length - 1)];
    final saved = record is Map ? record['makerPauses'] : null;
    if (saved is! List || saved.isEmpty) return const [];
    final reasons = [
      for (final reason in MakerPause.values)
        if (saved.contains(reason.name)) reason,
    ];
    return reasons.isEmpty ? const [MakerPause.unknown] : reasons;
  }
}

enum SwapFillStage {
  queued,
  matching,
  preparing,
  awaitingConfirmation,
  settling,
  refundPending,
  settled,
  skipped,
  failed,
  refunded,
  checking;

  bool get isCurrent => switch (this) {
    matching ||
    preparing ||
    awaitingConfirmation ||
    settling ||
    refundPending ||
    checking => true,
    queued || settled || skipped || failed || refunded => false,
  };
}

/// A display stage as first seen by Stashi. The observation time can differ
/// from the protocol event time, especially when reopening a saved order.
class SwapFillUpdate {
  const SwapFillUpdate(this.stage, this.observedAt);

  final SwapFillStage stage;
  final DateTime observedAt;

  Map<String, Object> toJournal() => {
    'stage': stage.name,
    'observedAt': observedAt.toUtc().toIso8601String(),
  };

  static SwapFillUpdate? _read(Object? value) {
    if (value is! Map) return null;
    final stage = _savedStage(value['stage']);
    final at = _savedDate(value['observedAt']);
    return stage == null || at == null ? null : SwapFillUpdate(stage, at);
  }
}

/// An observed status for presentation. Execution and recovery never use it
/// to decide whether a fill is safe, terminal, or eligible to dispatch.
class SwapFillProgress {
  const SwapFillProgress(
    this.stage, {
    this.startedAt,
    this.matchDeadline,
    this.refundAvailableAt,
    this.updates = const [],
  });

  final SwapFillStage stage;
  final DateTime? startedAt;
  final DateTime? matchDeadline;
  final DateTime? refundAvailableAt;

  /// Oldest first, in observation order even if the system clock changed.
  final List<SwapFillUpdate> updates;

  factory SwapFillProgress.observed({
    required KdfOrderSnapshot order,
    required KdfSwapExecution? fill,
    required bool receiptVerified,
    required bool preFundingFailure,
    Duration? matchWindow,
  }) {
    if (receiptVerified) return const SwapFillProgress(SwapFillStage.settled);
    if (fill == null) {
      return switch (order.phase) {
        KdfOrderPhase.active || KdfOrderPhase.matching => SwapFillProgress(
          SwapFillStage.matching,
          matchDeadline: matchWindow == null
              ? null
              : order.createdAt?.add(matchWindow),
        ),
        KdfOrderPhase.expired || KdfOrderPhase.cancelled =>
          const SwapFillProgress(SwapFillStage.skipped),
        KdfOrderPhase.filled ||
        KdfOrderPhase.unknown => const SwapFillProgress(SwapFillStage.checking),
      };
    }
    final events = fill.events;
    final counterparty = fill.role == 'maker' ? 'Taker' : 'Maker';
    final waitingForPayment =
        events.contains('${counterparty}PaymentWaitConfirmStarted') &&
        !events.contains('${counterparty}PaymentValidatedAndConfirmed');
    final waitingForReceipt =
        !fill.receiveConfirmed && fill.receiveTxHash != null;
    final stage = switch (fill.phase) {
      KdfSwapPhase.refunded when fill.refundConfirmed => SwapFillStage.refunded,
      KdfSwapPhase.refundPending ||
      KdfSwapPhase.refunded => SwapFillStage.refundPending,
      KdfSwapPhase.failed when preFundingFailure => SwapFillStage.failed,
      KdfSwapPhase.failed ||
      KdfSwapPhase.unknown ||
      KdfSwapPhase.notFound => SwapFillStage.checking,
      KdfSwapPhase.negotiating ||
      KdfSwapPhase.funding => SwapFillStage.preparing,
      KdfSwapPhase.succeeded || KdfSwapPhase.settling
          when waitingForPayment || waitingForReceipt =>
        SwapFillStage.awaitingConfirmation,
      KdfSwapPhase.settling || KdfSwapPhase.succeeded => SwapFillStage.settling,
    };
    return SwapFillProgress(
      stage,
      startedAt: stage.isCurrent ? fill.startedAt : null,
      refundAvailableAt: stage == SwapFillStage.refundPending
          ? fill.refundAvailableAt
          : null,
    );
  }

  Map<String, Object> toJournal() => {
    'stage': stage.name,
    if (startedAt != null) 'startedAt': startedAt!.toIso8601String(),
    if (matchDeadline != null)
      'matchDeadline': matchDeadline!.toIso8601String(),
    if (refundAvailableAt != null)
      'refundAvailableAt': refundAvailableAt!.toIso8601String(),
  };

  bool isNewObservation(Map<dynamic, dynamic> legRecord) {
    final history = legRecord['progressHistory'];
    final last = history is List
        ? SwapFillUpdate._read(history.lastOrNull)
        : null;
    return last?.stage != stage;
  }

  List<Object?> appendObservation(
    Map<dynamic, dynamic> legRecord,
    DateTime at,
  ) {
    final history = legRecord['progressHistory'];
    return [
      if (history is List) ...history,
      SwapFillUpdate(stage, at).toJournal(),
    ];
  }

  static SwapFillProgress? _read(Map<dynamic, dynamic> record) {
    final progress = record['progress'];
    if (progress is! Map) return null;
    final stage = _savedStage(progress['stage']);
    if (stage == null) return null;
    final history = record['progressHistory'];
    final updates = <SwapFillUpdate>[];
    if (history is List) {
      for (final entry in history) {
        final update = SwapFillUpdate._read(entry);
        // A gap cannot establish a duration between the rows on either side.
        if (update == null) {
          updates.clear();
        } else {
          updates.add(update);
        }
      }
    }
    return SwapFillProgress(
      stage,
      startedAt: _savedDate(progress['startedAt']),
      matchDeadline: _savedDate(progress['matchDeadline']),
      refundAvailableAt: _savedDate(progress['refundAvailableAt']),
      updates: updates.lastOrNull?.stage == stage
          ? List.unmodifiable(updates)
          : const [],
    );
  }
}

class SwapOrderProgress {
  static const standaloneFillKey = 'standaloneFillProgress';

  SwapOrderProgress.fromIntent(SwapIntent intent)
    : startedAt =
          _savedDate(intent.journal['orderDispatch']) ?? intent.createdAt,
      finishedAt = intent.status.isTerminal ? intent.updatedAt : null,
      fills = List.unmodifiable(
        intent.plan.executionLegs.isEmpty
            ? [?_readStandaloneFill(intent)]
            : [
                for (final (index, leg) in intent.plan.executionLegs.indexed)
                  if (!leg.isMaker) _readLeg(intent, index),
              ],
      );

  final DateTime startedAt;
  final DateTime? finishedAt;
  final List<SwapFillProgress> fills;

  bool get fillsSettled =>
      fills.isNotEmpty &&
      fills.every((fill) => fill.stage == SwapFillStage.settled);

  /// Use the same numbers as the timeline, including skipped legs. Maker
  /// orders and older records have no one-to-one mapping, so number those
  /// children separately in their saved order without guessing an amount.
  static Map<String, ({int number, Decimal? payAmount})> recoveryFills(
    SwapIntent intent,
  ) {
    final fills = <String, ({int number, Decimal? payAmount})>{};
    var number = 0;
    for (final (index, leg) in intent.plan.executionLegs.indexed) {
      if (leg.isMaker) continue;
      number++;
      if (intent.journal[SwapExecutionJournal.legKey(index)] case {
        'children': [final String child],
        'uuid': String(),
      }) {
        if (SwapExecutionJournal.orderForFill(intent, child) != null) {
          fills[child] = (
            number: number,
            payAmount: leg.payAmount(intent.side),
          );
        }
      }
    }
    for (final child in intent.childSwapUuids) {
      if (!fills.containsKey(child)) {
        fills[child] = (number: ++number, payAmount: null);
      }
    }
    return fills;
  }

  static SwapFillProgress? _readStandaloneFill(SwapIntent intent) {
    if (intent.childSwapUuids.length > 1) return null;
    if (intent.journal[standaloneFillKey]
        case final Map<Object?, Object?> record) {
      final progress = SwapFillProgress._read(record);
      if (progress != null) return progress;
    }
    // A saved market order can be reopened before its first observed status.
    // Older terminal records keep their existing summary without a timeline.
    return intent.marketSwapUuid != null && !intent.status.isTerminal
        ? const SwapFillProgress(SwapFillStage.checking)
        : null;
  }

  static SwapFillProgress _readLeg(SwapIntent intent, int index) {
    final record = intent.journal[SwapExecutionJournal.legKey(index)];
    if (record is! Map) {
      return SwapFillProgress(
        intent.journal['executionCancelled'] == true || intent.status.isTerminal
            ? SwapFillStage.skipped
            : SwapFillStage.queued,
      );
    }
    if (record['skipped'] == true) {
      return const SwapFillProgress(SwapFillStage.skipped);
    }
    final observed = SwapFillProgress._read(record);
    if (observed != null) return observed;
    // Older journals record verified paid volume but no intermediate statuses.
    if (record['completed'] == true) {
      final paid = Decimal.tryParse('${record['successfulPay']}');
      if (paid != null && paid > Decimal.zero) {
        return const SwapFillProgress(SwapFillStage.settled);
      }
      if (record['children'] is List && (record['children'] as List).isEmpty) {
        return const SwapFillProgress(SwapFillStage.skipped);
      }
    }
    return const SwapFillProgress(SwapFillStage.checking);
  }
}

DateTime? _savedDate(Object? value) =>
    value is String ? DateTime.tryParse(value) : null;

SwapFillStage? _savedStage(Object? value) =>
    SwapFillStage.values.where((stage) => stage.name == value).firstOrNull;
