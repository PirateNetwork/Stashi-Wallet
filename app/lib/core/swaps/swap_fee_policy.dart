import 'package:decimal/decimal.dart';

import 'swap_models.dart';

class SwapFeePolicyException implements Exception {
  const SwapFeePolicyException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Quotes and settles the service fee in the taker's pay asset.
///
/// The protocol amount comes from KDF, including its minimum/discount rules.
/// Network reserves round up; the service cap rounds down to a base unit so
/// the app never exceeds the disclosed 0.5% through rounding.
class SwapFeePolicy {
  const SwapFeePolicy();

  // KDF 0625aa1e quotes its generic 496-byte spend for ARRR. The shielded
  // claim builder (z_htlc::z_p2sh_spend) uses a fixed 1,000 atomic units.
  static final _genericArrrClaimFee = Decimal.parse('0.00000496');
  static final _shieldedArrrClaimFee = Decimal.parse('0.00001');

  SwapFeeAssessment assessTaker({
    required SwapAsset payAsset,
    required Decimal executedPayAmount,
    required Map<String, dynamic> preimage,
    SwapPair? pair,
  }) {
    final result = _result(preimage);
    final protocol = _readFee(result, 'taker_fee', SwapFeeKind.protocol);
    return assessExecuted(
      payAsset: payAsset,
      executedPayAmount: executedPayAmount,
      protocolFee: protocol,
      networkFees: [
        _readFee(result, 'base_coin_fee', SwapFeeKind.network),
        _readFee(result, 'rel_coin_fee', SwapFeeKind.network),
        _readFee(result, 'fee_to_send_taker_fee', SwapFeeKind.network),
      ],
      pair: pair,
    );
  }

  SwapFeeAssessment assessMaker({
    required SwapAsset payAsset,
    required Decimal executedPayAmount,
    required Map<String, dynamic> preimage,
    SwapPair? pair,
  }) {
    final result = _result(preimage);
    if (result.containsKey('taker_fee')) {
      final unexpected = _readFee(result, 'taker_fee', SwapFeeKind.protocol);
      if (unexpected.amount != Decimal.zero) {
        throw const SwapFeePolicyException(
          'A maker quote contains a taker fee.',
        );
      }
    }
    return assessExecuted(
      payAsset: payAsset,
      executedPayAmount: executedPayAmount,
      protocolFee: SwapFeeAmount(
        asset: payAsset,
        amount: Decimal.zero,
        kind: SwapFeeKind.protocol,
      ),
      networkFees: [
        _readFee(result, 'base_coin_fee', SwapFeeKind.network),
        _readFee(result, 'rel_coin_fee', SwapFeeKind.network),
      ],
      pair: pair,
      isMaker: true,
    );
  }

  /// Reconciles actual successful taker volume and actual protocol expenditure.
  /// Callers must not use planned volume for an unfilled or refunded swap.
  SwapFeeAssessment assessExecuted({
    required SwapAsset payAsset,
    required Decimal executedPayAmount,
    required SwapFeeAmount protocolFee,
    required List<SwapFeeAmount> networkFees,
    SwapPair? pair,
    bool isMaker = false,
    Decimal? takerPayAmount,
  }) {
    if (executedPayAmount <= Decimal.zero ||
        executedPayAmount !=
            executedPayAmount.truncate(scale: payAsset.decimals)) {
      throw const SwapFeePolicyException(
        'Trade amount must be positive and use the asset precision.',
      );
    }
    if (protocolFee.asset != payAsset ||
        protocolFee.kind != SwapFeeKind.protocol ||
        protocolFee.amount < Decimal.zero ||
        protocolFee.amount !=
            protocolFee.amount.truncate(scale: payAsset.decimals)) {
      throw const SwapFeePolicyException(
        'The protocol fee does not match the payment asset or precision.',
      );
    }
    if (protocolFee.paidFromTradingVolume) {
      // The supported KDF taker contract charges this separately. A different
      // contract changes the principal and needs explicit support, not a guess.
      throw const SwapFeePolicyException(
        'Protocol fees deducted from trade volume are not supported.',
      );
    }
    final allowedAssets = pair == null
        ? SwapAsset.values.toSet()
        : {pair.baseAsset, pair.relAsset};
    for (final fee in networkFees) {
      if (!allowedAssets.contains(fee.asset) ||
          fee.kind == SwapFeeKind.protocol ||
          fee.kind == SwapFeeKind.app ||
          fee.amount < Decimal.zero ||
          fee.amount != fee.amount.truncate(scale: fee.asset.decimals)) {
        throw const SwapFeePolicyException('Invalid blockchain fee estimate.');
      }
    }
    final takerPrincipal =
        takerPayAmount ?? (isMaker ? Decimal.zero : executedPayAmount);
    if (takerPrincipal < Decimal.zero ||
        takerPrincipal > executedPayAmount ||
        isMaker != (takerPrincipal == Decimal.zero) ||
        takerPrincipal != takerPrincipal.truncate(scale: payAsset.decimals)) {
      throw const SwapFeePolicyException('Invalid taker fee principal.');
    }
    final target = isMaker
        ? Decimal.zero
        : (takerPrincipal * totalTakerFeeRate).floor(scale: payAsset.decimals);
    if (isMaker && protocolFee.amount != Decimal.zero) {
      throw const SwapFeePolicyException('A maker quote contains a taker fee.');
    }
    if (!isMaker && target <= Decimal.zero) {
      throw const SwapFeePolicyException(
        'Trade amount is too small for the service fee.',
      );
    }
    if (protocolFee.amount > target) {
      throw const SwapFeePolicyException(
        'The protocol minimum exceeds the 0.5% service fee. Increase the trade amount.',
      );
    }
    final appAmount = target - protocolFee.amount;
    return SwapFeeAssessment(
      payAsset: payAsset,
      executedPayAmount: executedPayAmount,
      protocolFee: protocolFee,
      appFee: SwapFeeAmount(
        asset: payAsset,
        amount: appAmount,
        kind: SwapFeeKind.app,
        source: 'stashi',
      ),
      totalServiceFee: SwapFeeAmount(
        asset: payAsset,
        amount: target,
        kind: SwapFeeKind.app,
        source: 'total_service_fee',
      ),
      networkFees: networkFees,
      isMaker: isMaker,
      takerPayAmount: takerPrincipal,
    );
  }

  Map<String, dynamic> _result(Map<String, dynamic> response) {
    if (response['error'] != null || response['error_data'] != null) {
      throw const SwapFeePolicyException(
        'The engine could not estimate trade fees.',
      );
    }
    final result = response['result'];
    if (result is! Map) {
      throw const SwapFeePolicyException(
        'The engine did not return a fee estimate.',
      );
    }
    return Map<String, dynamic>.from(result);
  }

  SwapFeeAmount _readFee(
    Map<String, dynamic> result,
    String name,
    SwapFeeKind kind,
  ) {
    final raw = result[name];
    if (raw is! Map || raw['paid_from_trading_vol'] is! bool) {
      throw SwapFeePolicyException('Missing or invalid $name fee estimate.');
    }
    try {
      final asset = SwapAsset.parse(raw['coin'] as String);
      final fromVolume = raw['paid_from_trading_vol'] as bool;
      final quotedAmount = _baseUnits(
        raw,
        asset.decimals,
        roundUp: kind != SwapFeeKind.protocol,
      );
      final amount =
          kind == SwapFeeKind.network &&
              asset == SwapAsset.arrr &&
              fromVolume &&
              quotedAmount == _genericArrrClaimFee
          ? _shieldedArrrClaimFee
          : quotedAmount;
      return SwapFeeAmount(
        asset: asset,
        amount: amount,
        kind: kind,
        source: name,
        paidFromTradingVolume: fromVolume,
      );
    } on SwapFeePolicyException {
      rethrow;
    } catch (_) {
      throw SwapFeePolicyException('Invalid $name fee estimate.');
    }
  }

  Decimal _baseUnits(
    Map<Object?, Object?> raw,
    int decimals, {
    required bool roundUp,
  }) {
    final fraction = raw['amount_fraction'];
    if (fraction is Map) {
      final numerator = BigInt.parse(fraction['numer'].toString());
      final denominator = BigInt.parse(fraction['denom'].toString());
      if (numerator < BigInt.zero || denominator <= BigInt.zero) {
        throw const SwapFeePolicyException('Invalid fee fraction.');
      }
      final scale = BigInt.from(10).pow(decimals);
      final scaled = numerator * scale;
      var units = scaled ~/ denominator;
      if (roundUp && scaled.remainder(denominator) != BigInt.zero) {
        units += BigInt.one;
      }
      return (Decimal.fromBigInt(units) / Decimal.fromBigInt(scale)).toDecimal(
        scaleOnInfinitePrecision: decimals,
      );
    }
    final rawAmount = raw['amount'];
    // JSON doubles have already lost the exact amount; the RPC uses strings.
    if (rawAmount is! String) {
      throw const SwapFeePolicyException(
        'A fee amount must be an exact decimal string.',
      );
    }
    final amount = Decimal.parse(rawAmount);
    if (amount < Decimal.zero) {
      throw const SwapFeePolicyException('A fee cannot be negative.');
    }
    return roundUp
        ? amount.ceil(scale: decimals)
        : amount.floor(scale: decimals);
  }
}
