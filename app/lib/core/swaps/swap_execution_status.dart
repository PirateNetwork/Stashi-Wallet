import 'dart:convert';

import 'package:decimal/decimal.dart';

import 'kdf_trade_numbers.dart';

enum KdfSwapPhase {
  notFound,
  negotiating,
  funding,
  settling,
  succeeded,
  refundPending,
  refunded,
  failed,
  unknown,
}

/// A projection of public execution facts. Never retain the complete swap RPC:
/// legacy Started events can contain temporary signing keys and HTLC secrets.
class KdfSwapExecution {
  const KdfSwapExecution({
    required this.uuid,
    required this.phase,
    this.role,
    this.events = const [],
    this.myCoin,
    this.myAmount,
    this.otherCoin,
    this.otherAmount,
    this.protocolFee,
    this.netReceivedAmount,
    this.receiveTxHash,
    this.takerPaymentTxHash,
    this.protocolFeeTxHash,
    this.receiveNetworkFee,
    this.receiveConfirmed = false,
    this.recoverable = false,
    this.recoveryOffered = false,
    this.finishedLegacy = false,
    this.failedBeforeFunding = false,
    this.startedAt,
    this.refundAvailableAt,
    this.orderUuid,
    this.refundTxHash,
    this.refundConfirmed = false,
  });

  final String uuid;
  final KdfSwapPhase phase;
  final String? role;
  final List<String> events;
  final String? myCoin;
  final Decimal? myAmount;
  final String? otherCoin;
  final Decimal? otherAmount;
  final Decimal? protocolFee;

  /// Actual credit from the redemption transaction in local wallet history.
  /// Matched trading volumes alone do not prove how much arrived after mining.
  final Decimal? netReceivedAmount;
  final String? receiveTxHash;
  final String? takerPaymentTxHash;
  final String? protocolFeeTxHash;
  final Decimal? receiveNetworkFee;
  final bool receiveConfirmed;
  final bool recoverable;

  /// Reloaded's explicit indication for a finished swap. This is only a hint
  /// to offer recovery. KDF checks current chain state before acting.
  final bool recoveryOffered;
  final bool finishedLegacy;

  // Older takers finished after broadcasting a claim, before checking that
  // it confirmed. A missing wallet credit alone says nothing about the HTLC.
  bool get hasUnconfirmedLegacyClaim =>
      finishedLegacy &&
      role == 'taker' &&
      isSuccessful &&
      !receiveConfirmed &&
      receiveTxHash != null &&
      events.contains('MakerPaymentSpent') &&
      !events.contains('MakerPaymentSpendConfirmed');

  // The versioned my_swap_status response omits the legacy recoverable flag.
  // Ask KDF about unresolved V1 records before offering any action.
  bool get needsRecoveryStatus =>
      recoveryOffered ||
      hasUnconfirmedLegacyClaim ||
      (finishedLegacy &&
          !isSuccessful &&
          phase != KdfSwapPhase.refunded &&
          !failedBeforeFunding);

  final DateTime? startedAt;
  final DateTime? refundAvailableAt;
  final String? orderUuid;
  final String? refundTxHash;
  final bool refundConfirmed;

  bool get isSuccessful => phase == KdfSwapPhase.succeeded;
  bool get isTerminal =>
      isSuccessful ||
      phase == KdfSwapPhase.refunded ||
      phase == KdfSwapPhase.failed;

  /// A complete terminal history that rules out a payment attempt.
  final bool failedBeforeFunding;

  KdfSwapExecution withSettlement({
    KdfSwapPhase? phase,
    Decimal? netReceivedAmount,
    Decimal? protocolFee,
    Decimal? receiveNetworkFee,
    String? receiveTxHash,
    bool? receiveConfirmed,
    bool? refundConfirmed,
    bool? recoveryOffered,
    DateTime? refundAvailableAt,
  }) => KdfSwapExecution(
    uuid: uuid,
    phase: phase ?? this.phase,
    role: role,
    events: events,
    myCoin: myCoin,
    myAmount: myAmount,
    otherCoin: otherCoin,
    otherAmount: otherAmount,
    protocolFee: protocolFee ?? this.protocolFee,
    netReceivedAmount: netReceivedAmount ?? this.netReceivedAmount,
    receiveTxHash: receiveTxHash ?? this.receiveTxHash,
    takerPaymentTxHash: takerPaymentTxHash,
    protocolFeeTxHash: protocolFeeTxHash,
    receiveNetworkFee: receiveNetworkFee ?? this.receiveNetworkFee,
    receiveConfirmed: receiveConfirmed ?? this.receiveConfirmed,
    recoverable: recoverable,
    recoveryOffered: recoveryOffered ?? this.recoveryOffered,
    finishedLegacy: finishedLegacy,
    failedBeforeFunding:
        failedBeforeFunding &&
        (phase == null || phase == KdfSwapPhase.failed) &&
        recoveryOffered != true,
    startedAt: startedAt,
    refundAvailableAt: refundAvailableAt ?? this.refundAvailableAt,
    orderUuid: orderUuid,
    refundTxHash: refundTxHash,
    refundConfirmed: refundConfirmed ?? this.refundConfirmed,
  );

  factory KdfSwapExecution.fromResponse(
    Map<String, dynamic> response, {
    required String uuid,
  }) {
    final result = _map(response['result'] ?? response);
    final data = _map(result['swap_data'] ?? result['data'] ?? result);
    final type = (result['swap_type'] ?? result['type'] ?? '').toString();
    final role = type.toLowerCase().startsWith('maker')
        ? 'maker'
        : type.toLowerCase().startsWith('taker')
        ? 'taker'
        : null;
    final v2 = type.endsWith('V2');
    final records =
        <({String name, Map<String, dynamic> data, DateTime? at})>[];
    final events = data['events'] as List? ?? const [];
    for (final entry in events) {
      final record = _map(entry);
      final event = record.containsKey('event') ? record['event'] : entry;
      final at = _dateFromKdfMillis(record['timestamp']);
      if (event is String) {
        records.add((name: event, data: const {}, at: at));
      } else if (event is Map) {
        final json = _map(event);
        // Reloaded 0.6 tags V2 events internally. Completed has no payload.
        if (v2 && json['event_type'] is String) {
          records.add((
            name: json['event_type'] as String,
            data: _map(json['event_data']),
            at: at,
          ));
        } else if (json['type'] is String) {
          records.add((
            name: json['type'] as String,
            data: _map(json['data']),
            at: at,
          ));
        } else if (json.length == 1) {
          records.add((
            name: json.keys.single,
            data: _map(json.values.single),
            at: at,
          ));
        }
      }
    }
    final names = records.map((record) => record.name).toList(growable: false);
    final started = records
        .where((event) => event.name == 'Started')
        .firstOrNull;
    final startData = started?.data ?? const <String, dynamic>{};
    final info = _map(result['my_info']);
    final isMaker = role == 'maker';
    final myCoin = _nonempty(
      data['my_coin'] ??
          info['my_coin'] ??
          startData[isMaker ? 'maker_coin' : 'taker_coin'] ??
          data[isMaker ? 'maker_coin' : 'taker_coin'],
    );
    final otherCoin = _nonempty(
      data['other_coin'] ??
          info['other_coin'] ??
          startData[isMaker ? 'taker_coin' : 'maker_coin'] ??
          data[isMaker ? 'taker_coin' : 'maker_coin'],
    );
    final myAmount = _chainAmount(
      data[isMaker ? 'maker_volume' : 'taker_volume'] ??
          info['my_amount'] ??
          startData[isMaker ? 'maker_amount' : 'taker_amount'] ??
          data[isMaker ? 'maker_amount' : 'taker_amount'],
      myCoin,
    );
    final otherAmount = _chainAmount(
      data[isMaker ? 'taker_volume' : 'maker_volume'] ??
          info['other_amount'] ??
          startData[isMaker ? 'taker_amount' : 'maker_amount'] ??
          data[isMaker ? 'taker_amount' : 'maker_amount'],
      otherCoin,
    );
    final refunded = names.any(
      (name) => const {
        'MakerPaymentRefunded',
        'TakerPaymentRefunded',
        'TakerFundingRefunded',
        'TakerPaymentRefundedByWatcher',
      }.contains(name),
    );
    final refundRequired = names.any((name) => name.contains('Refund'));
    final errors = names.any(
      (name) => name.endsWith('Failed') || name == 'Aborted',
    );
    final fundedFailure =
        errors &&
        names.any(
          (name) => const {
            'MakerPaymentSent',
            'TakerPaymentSent',
            'TakerFundingSent',
            'MakerPaymentSentFundingSpendGenerated',
          }.contains(name),
        );
    const knownV1SuccessEvents = {
      'Started',
      'Negotiated',
      'TakerFeeSent',
      'TakerFeeValidated',
      'MakerPaymentInstructionsReceived',
      'TakerPaymentInstructionsReceived',
      'MakerPaymentReceived',
      'MakerPaymentWaitConfirmStarted',
      'MakerPaymentValidatedAndConfirmed',
      'MakerPaymentSent',
      'TakerPaymentReceived',
      'TakerPaymentWaitConfirmStarted',
      'TakerPaymentValidatedAndConfirmed',
      'TakerPaymentSent',
      'WatcherMessageSent',
      'TakerPaymentSpent',
      'MakerPaymentSpent',
      'MakerPaymentSpendConfirmed',
      'MakerPaymentSpentByWatcher',
      'TakerPaymentSpendConfirmStarted',
      'TakerPaymentSpendConfirmed',
      'Finished',
    };
    final hasUnknownV1Event =
        !v2 && names.any((name) => !knownV1SuccessEvents.contains(name));
    final finished = names.contains('Finished');
    final successEvidence = isMaker
        ? names.contains('TakerPaymentSpent')
        : names.contains('MakerPaymentSpent') ||
              names.contains('MakerPaymentSpentByWatcher');
    // Finished is emitted after both happy and error/refund paths in V1.
    // Unknown/new event schemas can never turn into a successful payout.
    final phase = refunded
        ? KdfSwapPhase.refunded
        : refundRequired || fundedFailure || (result['recoverable'] == true)
        ? KdfSwapPhase.refundPending
        : errors
        ? (finished || names.contains('Aborted')
              ? KdfSwapPhase.failed
              : KdfSwapPhase.refundPending)
        : role != null &&
              !hasUnknownV1Event &&
              ((v2 && names.lastOrNull == 'Completed') ||
                  (!v2 && finished && successEvidence))
        ? KdfSwapPhase.succeeded
        : names.any(
            (name) => name.contains('Payment') || name.contains('Funding'),
          )
        ? KdfSwapPhase.settling
        : names.any(
            (name) =>
                name == 'Negotiated' ||
                name == 'Started' ||
                name == 'Initialized',
          )
        ? KdfSwapPhase.negotiating
        : KdfSwapPhase.unknown;
    final wait = records
        .where((event) => event.name.endsWith('WaitRefundStarted'))
        .lastOrNull;
    final waitUntil = int.tryParse('${wait?.data['wait_until'] ?? ''}');
    final receiveEvent = records
        .where(
          (event) => isMaker
              ? event.name == 'TakerPaymentSpent'
              : event.name == 'MakerPaymentSpent' ||
                    event.name == 'MakerPaymentSpentByWatcher',
        )
        .lastOrNull;
    final feeEvent = records
        .where((event) => event.name == 'TakerFeeSent')
        .lastOrNull;
    final paymentEvent = !v2 && role == 'taker'
        ? records.where((event) => event.name == 'TakerPaymentSent').lastOrNull
        : null;
    final refundEvent = records
        .where(
          (event) => isMaker
              ? event.name == 'MakerPaymentRefunded'
              : const {
                  'TakerPaymentRefunded',
                  'TakerFundingRefunded',
                  'TakerPaymentRefundedByWatcher',
                }.contains(event.name),
        )
        .lastOrNull;
    return KdfSwapExecution(
      uuid: _nonempty(data['uuid']) ?? uuid,
      phase: phase,
      role: role,
      events: List.unmodifiable(names),
      // A failed send can follow a successful broadcast. Only release funds
      // for an intact history ending before the first possible send.
      failedBeforeFunding:
          phase == KdfSwapPhase.failed &&
          data['uuid'] == uuid &&
          names.length == events.length &&
          switch (type) {
            'TakerV1' || 'MakerV1' || 'Taker' || 'Maker' => switch (names) {
              ['StartFailed', 'Finished'] ||
              ['Started', 'NegotiateFailed', 'Finished'] => true,
              _ => false,
            },
            // A taker can send funding after Negotiated. A maker can send
            // payment after TakerFundingReceived. Aborted alone is ambiguous.
            'TakerV2' || 'MakerV2' =>
              data['is_finished'] == true &&
                  switch (names) {
                    ['Initialized', 'Aborted'] => true,
                    ['Initialized', 'WaitingForTakerFunding', 'Aborted'] =>
                      type == 'MakerV2',
                    _ => false,
                  },
            _ => false,
          },
      myCoin: myCoin,
      myAmount: myAmount,
      otherCoin: otherCoin,
      otherAmount: otherAmount,
      protocolFee: v2 && role == 'taker' ? kdfDecimal(data['dex_fee']) : null,
      receiveTxHash: _txHash(receiveEvent?.data['tx_hash']),
      takerPaymentTxHash: _txHash(paymentEvent?.data['tx_hash']),
      protocolFeeTxHash: role == 'taker'
          ? _txHash(feeEvent?.data['tx_hash'])
          : null,
      startedAt: started?.at,
      // A Finished error after publishing an HTLC does not prove funds are
      // free again. Recovery might require an explicit engine action after
      // its timelock, so keep it nonterminal until a refund/redemption exists.
      recoverable:
          !refunded && (fundedFailure || result['recoverable'] == true),
      finishedLegacy:
          const {'TakerV1', 'MakerV1', 'Taker', 'Maker'}.contains(type) &&
          names.lastOrNull == 'Finished',
      recoveryOffered:
          !v2 &&
          finished &&
          !refunded &&
          phase == KdfSwapPhase.refundPending &&
          result['recoverable'] == true,
      refundAvailableAt: waitUntil == null
          ? null
          : _dateFromKdfMillis(waitUntil * 1000),
      orderUuid: _nonempty(data['my_order_uuid']),
      refundTxHash: _txHash(refundEvent?.data['tx_hash']),
    );
  }
}

enum KdfOrderPhase { active, matching, filled, cancelled, expired, unknown }

DateTime? _dateFromKdfMillis(Object? value) {
  // Keep display timestamps within calendar year 9999, with room for deadlines.
  if (value is! int || value <= 0 || value > 253402300799999) return null;
  return DateTime.fromMillisecondsSinceEpoch(value, isUtc: true);
}

/// Reasons describe publication of the remaining volume only. A matched
/// swap can continue while its maker order is paused.
enum MakerPause {
  sync,
  servers,
  confirmations,
  feeEstimate,
  minimumVolume,
  volumeRead,
  unknown;

  // Reloaded 0.6 supplies prose, sometimes for both coins. Never persist
  // or display the engine's diagnostic text.
  static List<MakerPause> _parse(Object? reason) {
    final text = reason is String ? reason : '';
    bool isSync(String part) =>
        part.contains('the wallet scan') ||
        part.contains('the last wallet sync failed');
    final causes = [
      if (isSync(text)) MakerPause.sync,
      if (text
          .split('; ')
          .any(
            (part) =>
                part.contains('swap evidence not available') && !isSync(part),
          ))
        MakerPause.servers,
      if (text.contains('transactions are waiting for a block') ||
          text.contains(
            'the change of an own transaction is not confirmed yet',
          ))
        MakerPause.confirmations,
      if (text.contains('the claim fee is not known yet'))
        MakerPause.feeEstimate,
      if (text.contains('below the least one for the claim fee'))
        MakerPause.minimumVolume,
      if (text.contains('its volume could not be read')) MakerPause.volumeRead,
    ];
    return causes.isEmpty ? const [MakerPause.unknown] : causes;
  }
}

class KdfOrderSnapshot {
  const KdfOrderSnapshot({
    required this.uuid,
    required this.phase,
    this.role,
    this.base,
    this.rel,
    this.price,
    this.originalVolume,
    this.remainingVolume,
    this.createdAt,
    this.startedSwaps = const [],
    this.cancellable = false,
    this.pauses = const [],
  });

  final String uuid;
  final KdfOrderPhase phase;
  final String? role;
  final String? base;
  final String? rel;
  final Decimal? price;
  final Decimal? originalVolume;
  final Decimal? remainingVolume;
  final DateTime? createdAt;
  final List<String> startedSwaps;
  final bool cancellable;
  final List<MakerPause> pauses;

  List<String> get pauseNames => [for (final pause in pauses) pause.name];

  factory KdfOrderSnapshot.fromResponse(
    Map<String, dynamic> response, {
    required String uuid,
  }) {
    final result = _map(response['result'] ?? response);
    final order = _map(result['order'] ?? result);
    final request = _map(order['request']);
    final reportedUuid = _nonempty(order['uuid'] ?? request['uuid']);
    final role = _nonempty(result['type'])?.toLowerCase();
    final reason = result['cancellation_reason']?.toString().toLowerCase();
    final matches = _map(order['matches']);
    final swaps = <String>{
      ...((order['started_swaps'] as List?) ?? const []).whereType<String>(),
    };
    if (role == 'maker') {
      for (final value in matches.values) {
        final match = _map(value);
        if (match['connected'] != null) {
          final id = _nonempty(_map(match['request'])['uuid']);
          if (id != null) swaps.add(id);
        }
      }
    } else if (role == 'taker' &&
        matches.values.any((value) => _map(value)['connected'] != null)) {
      // Legacy taker matching retains its order UUID when the swap is created.
      swaps.add(uuid);
    }
    final phase = switch (reason) {
      'fulfilled' when reportedUuid != null => KdfOrderPhase.filled,
      'cancelled' || 'insufficientbalance' when reportedUuid != null =>
        KdfOrderPhase.cancelled,
      'expired' ||
      'timedout' when reportedUuid != null => KdfOrderPhase.expired,
      'tomaker' => KdfOrderPhase.active,
      null || '' =>
        result.containsKey('order')
            ? (matches.isNotEmpty
                  ? KdfOrderPhase.matching
                  : KdfOrderPhase.active)
            : KdfOrderPhase.unknown,
      _ => KdfOrderPhase.unknown,
    };
    return KdfOrderSnapshot(
      uuid: reportedUuid ?? uuid,
      pauses:
          role == 'maker' &&
              reportedUuid == uuid &&
              (phase == KdfOrderPhase.active ||
                  phase == KdfOrderPhase.matching) &&
              order['paused'] == true
          ? MakerPause._parse(order['paused_reason'])
          : const [],
      phase: phase,
      role: role,
      base: _nonempty(order['base'] ?? request['base']),
      rel: _nonempty(order['rel'] ?? request['rel']),
      price: kdfDecimal(order['price']),
      originalVolume: kdfDecimal(
        order['max_base_vol'] ?? request['base_amount'],
      ),
      remainingVolume: kdfDecimal(order['available_amount']),
      createdAt: _dateFromKdfMillis(order['created_at']),
      startedSwaps: List.unmodifiable(swaps),
      cancellable:
          order['cancellable'] == true && (reason == null || reason.isEmpty),
    );
  }
}

/// Signed transaction material must only be stored in the encrypted swap journal.
/// toString deliberately excludes the signed bytes and destination.
class PreparedKdfWithdrawal {
  const PreparedKdfWithdrawal({
    required this.coin,
    required this.address,
    required this.amount,
    required this.txHex,
    required this.txHash,
    this.txJson,
    this.networkFee,
  });

  final String coin;
  final String address;
  final Decimal amount;
  final String txHex;
  final String txHash;
  final Map<String, dynamic>? txJson;
  final Decimal? networkFee;

  factory PreparedKdfWithdrawal.fromResponse(
    Map<String, dynamic> response, {
    required String coin,
    required String address,
    Decimal? requestedAmount,
  }) {
    final result = _map(response['result'] ?? response);
    if (result['status'] != null && result['status'] != 'Ok') {
      throw const FormatException(
        'Withdrawal has not produced a signed transaction.',
      );
    }
    final detail = _map(result['details'] ?? result);
    final hex = _nonempty(detail['tx_hex']);
    final hash = _nonempty(detail['tx_hash']);
    if (hex == null ||
        hex.length.isOdd ||
        !RegExp(r'^[a-fA-F0-9]+$').hasMatch(hex) ||
        hash == null ||
        !RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(hash)) {
      throw const FormatException(
        'Withdrawal is missing valid signed bytes or transaction hash.',
      );
    }
    if (_nonempty(detail['coin'])?.toUpperCase() != coin.toUpperCase()) {
      throw const FormatException(
        'Withdrawal coin does not match the approved request.',
      );
    }
    final destinations = detail['to'];
    if (destinations is! List || !destinations.contains(address)) {
      throw const FormatException(
        'Withdrawal destination does not match the approved request.',
      );
    }
    // total_amount can be the entire value of spent shielded notes, including
    // change. It is not the recipient output amount. Exact withdrawals retain
    // the approved request; max withdrawals need an unambiguous external debit.
    final change = kdfDecimal(detail['my_balance_change']);
    final feeDetail = _map(detail['fee_details']);
    final fee = kdfDecimal(feeDetail['amount']);
    if (fee != null &&
        (fee < Decimal.zero ||
            (feeDetail['coin'] != null &&
                feeDetail['coin']?.toString().toUpperCase() !=
                    coin.toUpperCase()))) {
      throw const FormatException('Withdrawal fee denomination is invalid.');
    }
    final debit = change == null
        ? null
        : (change < Decimal.zero ? -change : change);
    final amount =
        requestedAmount ?? (debit != null && fee != null ? debit - fee : null);
    if (amount == null || amount <= Decimal.zero) {
      throw const FormatException(
        'Withdrawal recipient amount could not be established.',
      );
    }
    return PreparedKdfWithdrawal(
      coin: coin,
      address: address,
      amount: amount,
      txHex: hex.toLowerCase(),
      txHash: hash.toLowerCase(),
      txJson: detail['tx_json'] is Map ? _map(detail['tx_json']) : null,
      networkFee: fee,
    );
  }

  factory PreparedKdfWithdrawal.fromJson(Map<String, dynamic> json) =>
      PreparedKdfWithdrawal.fromResponse(
        {
          'result': {
            'coin': json['coin'],
            'to': [json['address']],
            'total_amount': json['amount'],
            'tx_hex': json['txHex'],
            'tx_hash': json['txHash'],
            'tx_json': json['txJson'],
            'fee_details': {'coin': json['coin'], 'amount': json['networkFee']},
          },
        },
        coin: json['coin'] as String,
        address: json['address'] as String,
        requestedAmount: kdfDecimal(json['amount']),
      );

  Map<String, dynamic> toJson() => {
    'coin': coin,
    'address': address,
    'amount': amount.toString(),
    'txHex': txHex,
    'txHash': txHash,
    if (txJson != null) 'txJson': txJson,
    if (networkFee != null) 'networkFee': networkFee.toString(),
  };

  @override
  String toString() => 'PreparedKdfWithdrawal($coin, $txHash)';
}

enum KdfWithdrawalObservation { unknown, broadcast, confirmed }

/// Only recognises the typed no-swap error. Other RPC failures remain errors.
bool isKdfSwapNotFound(Object? value) {
  if (value is Map) {
    if (value['error_type'] == 'NoSwapWithUuid') return true;
    return value.values.any(isKdfSwapNotFound);
  }
  if (value is String) {
    try {
      return isKdfSwapNotFound(jsonDecode(value));
    } catch (_) {
      return false;
    }
  }
  return false;
}

Decimal? kdfDecimal(Object? value) {
  if (value is Map) return kdfDecimal(value['decimal'] ?? value['amount']);
  if (value == null || value is double) return null;
  try {
    return Decimal.parse(value.toString());
  } catch (_) {
    return null;
  }
}

Decimal? _chainAmount(Object? value, String? coin) {
  final amount = kdfExactNumber(value);
  if (amount == null || amount < Decimal.zero.toRational()) return null;
  // These are the only UTXO/shielded assets supported by this integration.
  // KDF's trade history records exact matching volumes, while its transaction
  // builders spend whole atoms. Preserve that same conversion at this boundary.
  return switch (coin?.toUpperCase()) {
    'ARRR' || 'LTC' || 'VARRR' => kdfAtomicAmount(amount),
    _ => kdfDecimal(value),
  };
}

Map<String, dynamic> _map(Object? value) =>
    value is Map ? Map<String, dynamic>.from(value) : const <String, dynamic>{};
String? _nonempty(Object? value) =>
    value is String && value.trim().isNotEmpty ? value : null;
String? _txHash(Object? value) =>
    value is String && RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(value)
    ? value.toLowerCase()
    : null;
