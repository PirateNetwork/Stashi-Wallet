import 'package:decimal/decimal.dart';

import 'kdf_swap_payloads.dart';
import 'swap_execution_journal.dart';
import 'swap_execution_status.dart';
import 'swap_models.dart';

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

/// An observed status for presentation. Execution and recovery never use it
/// to decide whether a fill is safe, terminal, or eligible to dispatch.
class SwapFillProgress {
  const SwapFillProgress(
    this.stage, {
    this.startedAt,
    this.matchDeadline,
    this.refundAvailableAt,
  });

  final SwapFillStage stage;
  final DateTime? startedAt;
  final DateTime? matchDeadline;
  final DateTime? refundAvailableAt;

  factory SwapFillProgress.observed({
    required KdfOrderSnapshot order,
    required KdfSwapExecution? fill,
    required bool receiptVerified,
    required bool preFundingFailure,
  }) {
    if (receiptVerified) return const SwapFillProgress(SwapFillStage.settled);
    if (fill == null) {
      return switch (order.phase) {
        KdfOrderPhase.active || KdfOrderPhase.matching => SwapFillProgress(
          SwapFillStage.matching,
          matchDeadline: order.createdAt?.add(
            KdfSwapPayloads.targetedMatchWindow,
          ),
        ),
        KdfOrderPhase.expired || KdfOrderPhase.cancelled =>
          const SwapFillProgress(SwapFillStage.skipped),
        KdfOrderPhase.filled ||
        KdfOrderPhase.unknown => const SwapFillProgress(SwapFillStage.checking),
      };
    }
    final events = fill.events;
    final waitingForPayment =
        events.contains('MakerPaymentWaitConfirmStarted') &&
        !events.contains('MakerPaymentValidatedAndConfirmed');
    final waitingForReceipt =
        !fill.receiveConfirmed && fill.receiveTxHash != null;
    final stage = switch (fill.phase) {
      KdfSwapPhase.refunded when fill.refundConfirmed => SwapFillStage.refunded,
      KdfSwapPhase.refundPending ||
      KdfSwapPhase.refunded => SwapFillStage.refundPending,
      KdfSwapPhase.failed when preFundingFailure => SwapFillStage.failed,
      KdfSwapPhase.failed ||
      KdfSwapPhase.unknown ||
      KdfSwapPhase.matching => SwapFillStage.checking,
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

  static SwapFillProgress? _read(Map<dynamic, dynamic> record) {
    final progress = record['progress'];
    if (progress is! Map) return null;
    final stage = SwapFillStage.values
        .where((s) => s.name == progress['stage'])
        .firstOrNull;
    return stage == null
        ? null
        : SwapFillProgress(
            stage,
            startedAt: _savedDate(progress['startedAt']),
            matchDeadline: _savedDate(progress['matchDeadline']),
            refundAvailableAt: _savedDate(progress['refundAvailableAt']),
          );
  }
}

class SwapOrderProgress {
  SwapOrderProgress.fromIntent(SwapIntent intent)
    : startedAt =
          _savedDate(intent.journal['orderDispatch']) ?? intent.createdAt,
      finishedAt = intent.status.isTerminal ? intent.updatedAt : null,
      fills = List.unmodifiable([
        for (final (index, leg) in intent.plan.executionLegs.indexed)
          if (!leg.isMaker) _readLeg(intent, index),
      ]);

  final DateTime startedAt;
  final DateTime? finishedAt;
  final List<SwapFillProgress> fills;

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
