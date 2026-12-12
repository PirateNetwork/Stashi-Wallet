import 'swap_execution_status.dart';
import 'swap_models.dart';

enum KdfRecoveryAction {
  refundedMyPayment,
  spentOtherPayment;

  static KdfRecoveryAction parse(Object? value) => switch (value) {
    'RefundedMyPayment' => refundedMyPayment,
    'SpentOtherPayment' => spentOtherPayment,
    _ => throw const FormatException('Invalid swap recovery action.'),
  };

  String? coinFor(KdfSwapExecution fill) => switch (this) {
    refundedMyPayment => fill.myCoin,
    spentOtherPayment => fill.otherCoin,
  };
}

/// The identifying fields returned by the engine after a recovery send.
/// The RPC also returns signed bytes, which this receipt does not retain.
class KdfRecoveryReceipt {
  const KdfRecoveryReceipt({
    required this.action,
    required this.coin,
    required this.txHash,
  });

  final KdfRecoveryAction action;
  final String coin;
  final String txHash;

  factory KdfRecoveryReceipt.fromJson(Map<String, dynamic> json) {
    final action = KdfRecoveryAction.parse(json['action']);
    final coin = json['coin'];
    final hash = json['tx_hash'];
    if (coin is! String ||
        !SwapAsset.values.any((asset) => asset.ticker == coin) ||
        hash is! String ||
        !RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(hash)) {
      throw const FormatException('Invalid swap recovery transaction.');
    }
    return KdfRecoveryReceipt(
      action: action,
      coin: coin,
      txHash: hash.toLowerCase(),
    );
  }

  Map<String, dynamic> toJson() => {
    'action': switch (action) {
      KdfRecoveryAction.refundedMyPayment => 'RefundedMyPayment',
      KdfRecoveryAction.spentOtherPayment => 'SpentOtherPayment',
    },
    'coin': coin,
    'tx_hash': txHash,
  };
}

/// The part of a legacy recovery record that Stashi can check against history.
/// Drop signed bytes and server error strings at the RPC boundary.
final class KdfRecoveryStatus {
  const KdfRecoveryStatus._({
    required this.receipts,
    required this.accepted,
    required this.canRecover,
    required this.recoverable,
    required this.hasAttempt,
    required this.preview,
    required this.refundNotBefore,
  });

  final List<KdfRecoveryReceipt> receipts;
  final KdfRecoveryReceipt? accepted;
  final bool canRecover;
  final bool recoverable;
  final bool hasAttempt;
  final KdfRecoveryAction? preview;
  final DateTime? refundNotBefore;

  factory KdfRecoveryStatus.fromJson(
    Map<String, dynamic> result,
    KdfSwapExecution fill,
  ) {
    if (result['uuid'] != fill.uuid ||
        result['version'] != 'legacy' ||
        fill.role == null ||
        result['role'] != fill.role ||
        result['finished'] is! bool ||
        result['recoverable'] is! bool ||
        result['recovery_running'] is! bool ||
        result['attempts'] is! List<Object?> ||
        result['recorded_by_swap'] is! List<Object?>) {
      throw const FormatException('Invalid swap recovery status.');
    }

    final deadline = result['refund_not_before'];
    if (deadline != null &&
        (deadline is! int || deadline <= 0 || deadline > 253402300799)) {
      throw const FormatException('Invalid refund deadline.');
    }
    final receipts = <KdfRecoveryReceipt>[];
    KdfRecoveryReceipt receipt(Object? value) {
      if (value is! Map<String, dynamic>) {
        throw const FormatException('Invalid recovery transaction.');
      }
      final tx = KdfRecoveryReceipt.fromJson(value);
      if (tx.coin != tx.action.coinFor(fill)) {
        throw const FormatException('Unexpected recovery asset.');
      }
      receipts.add(tx);
      return tx;
    }

    KdfRecoveryReceipt? accepted;
    var hasAttempt = false;
    var incomplete = false;
    for (final entry in (result['attempts'] as List<Object?>).reversed) {
      if (entry is! Map<String, dynamic> ||
          !const {null, 'swap', 'recovery'}.contains(entry['origin'])) {
        throw const FormatException('Invalid recovery attempt.');
      }
      final manual = entry['origin'] != 'swap';
      hasAttempt |= manual;
      final broadcast = entry['broadcast'];
      switch (broadcast) {
        case 'none':
          if (entry['tx_hash'] != null || entry['refused_before'] != null) {
            throw const FormatException('Unexpected recovery transaction.');
          }
          continue;
        case 'sending':
        case 'unknown':
        case 'refused':
          // A crash during a send or even a refusal may leave a mined tx.
          // Without its hash we cannot safely ask for a replay.
          if (entry['tx_hash'] == null) {
            incomplete = true;
            continue;
          }
          break;
        case 'accepted':
        case 'found':
          break;
        default:
          throw const FormatException('Unknown recovery broadcast.');
      }
      final tx = receipt(entry);
      if (manual && (broadcast == 'accepted' || broadcast == 'found')) {
        accepted ??= tx;
      }
      // A server can refuse a transaction it already has. The first fee
      // attempt may therefore confirm instead of the replacement.
      final previous = entry['refused_before'] ?? const <Object?>[];
      if (previous is! List) {
        throw const FormatException('Invalid recovery history.');
      }
      for (final prior in previous) {
        if (prior is! Map) throw const FormatException('Invalid fee retry.');
        receipt({...entry, 'tx_hash': prior['tx_hash']});
      }
    }
    var recordedClaim = false;
    for (final entry in result['recorded_by_swap'] as List<Object?>) {
      final tx = receipt(entry);
      if (tx.action == KdfRecoveryAction.spentOtherPayment &&
          tx.txHash == fill.receiveTxHash) {
        recordedClaim = true;
      }
    }

    KdfRecoveryAction? preview;
    final proposal = result['recovery_preview'];
    if (proposal != null) {
      if (proposal is! Map<String, dynamic>) {
        throw const FormatException('Invalid recovery preview.');
      }
      switch (proposal['outcome']) {
        case 'would_refuse':
          break;
        case 'would_send':
          preview = KdfRecoveryAction.parse(proposal['action']);
          final coin = proposal['coin'];
          if (coin is! String || preview.coinFor(fill) != coin) {
            throw const FormatException('Unexpected recovery asset.');
          }
        default:
          throw const FormatException('Invalid recovery preview.');
      }
    }
    return KdfRecoveryStatus._(
      receipts: List.unmodifiable(receipts),
      accepted: accepted,
      hasAttempt: hasAttempt,
      recoverable: result['recoverable'] == true,
      canRecover:
          result['finished'] == true &&
          // An old taker can have a recorded claim and recoverable=false.
          // Only KDF's chain preview can establish that it can be claimed again.
          (fill.hasUnconfirmedLegacyClaim
              ? recordedClaim && preview == KdfRecoveryAction.spentOtherPayment
              : result['recoverable'] == true) &&
          result['recovery_running'] == false &&
          !incomplete &&
          accepted == null,
      preview: preview,
      refundNotBefore: deadline == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(
              (deadline as int) * 1000,
              isUtc: true,
            ),
    );
  }
}
