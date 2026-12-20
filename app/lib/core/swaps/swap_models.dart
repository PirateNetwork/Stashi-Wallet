import 'package:decimal/decimal.dart';
import 'package:rational/rational.dart';

import 'kdf_trade_numbers.dart';

// A bounded number of separately funded swaps. The live market's
// first grouped price level contains forty individual maker advertisements.
const maxSwapTakerLegs = 128;
const maxSwapSlippagePercent = 25;

Decimal _nonnegativeReceive(Decimal amount) =>
    amount > Decimal.zero ? amount : Decimal.zero;

const swapDepositWindow = Duration(minutes: 45);
const appTakerFeeRecipientArrrAddress =
    'zs14sk0j58tl0pp3geamszpyc376em6uuvrezhsr2zuxmnefryx6nptjwl7rydtr9rdn73e6da36gv';
const appTakerFeeRecipientLtcAddress = 'LckspuMTMDyT7sRnNefKEtiT3rXoy4RLY3';
const appTakerFeeRecipientVarrrAddress = 'RVtR8n9EkXYV6bvXMjY3ArfyiTVEhnhysD';
final totalTakerFeeRate = Decimal.parse('0.005');

Decimal _scaleSwapDecimal(Decimal value, {int scale = 8}) {
  return Decimal.parse(value.toStringAsFixed(scale));
}

Decimal _divideSwapDecimal(Decimal value, Decimal divisor, {int scale = 8}) {
  return (value / divisor).toDecimal(scaleOnInfinitePrecision: scale);
}

enum SwapAsset {
  arrr('ARRR'),
  ltc('LTC'),
  varrr('vARRR');

  const SwapAsset(this.ticker);

  final String ticker;

  int get decimals => 8;

  String get appFeeRecipient => switch (this) {
    SwapAsset.arrr => appTakerFeeRecipientArrrAddress,
    SwapAsset.ltc => appTakerFeeRecipientLtcAddress,
    SwapAsset.varrr => appTakerFeeRecipientVarrrAddress,
  };

  static SwapAsset parse(String value) {
    final normalized = value.toUpperCase();
    return SwapAsset.values.firstWhere(
      (asset) =>
          asset.ticker.toUpperCase() == normalized ||
          asset.name.toUpperCase() == normalized,
    );
  }
}

enum SwapPair {
  arrrLtc(SwapAsset.arrr, SwapAsset.ltc),
  arrrVarrr(SwapAsset.arrr, SwapAsset.varrr);

  const SwapPair(this.baseAsset, this.relAsset);

  final SwapAsset baseAsset;
  final SwapAsset relAsset;

  String get displayName => '${baseAsset.ticker}/${relAsset.ticker}';
  String get baseTicker => baseAsset.ticker;
  String get relTicker => relAsset.ticker;

  static SwapPair fromAssets({
    required SwapAsset base,
    required SwapAsset rel,
  }) {
    return SwapPair.values.firstWhere(
      (pair) => pair.baseAsset == base && pair.relAsset == rel,
      orElse: () => throw ArgumentError('Unsupported swap pair $base/$rel'),
    );
  }

  static SwapPair parse(Object? value) {
    if (value == null) return SwapPair.arrrLtc;
    final text = value.toString();
    for (final pair in SwapPair.values) {
      if (pair.name == text ||
          pair.displayName.toUpperCase() == text.toUpperCase()) {
        return pair;
      }
    }
    throw ArgumentError('Unsupported swap pair $text');
  }
}

enum SwapSide { buyArrr, sellArrr }

enum SwapIntentStatus {
  prepared,
  waitingForDeposit,
  marketSwapStarted,
  limitOrderPlaced,
  completed,
  cancelled,
  failed,
  settling,
  refundPending,
  refunded,
  recoveryRequired;

  bool get isTerminal => switch (this) {
    completed || cancelled || failed || refunded => true,
    prepared ||
    waitingForDeposit ||
    marketSwapStarted ||
    limitOrderPlaced ||
    settling ||
    refundPending ||
    recoveryRequired => false,
  };
}

enum SwapProgressStage {
  startingKdf,
  activatingCoins,
  waitingForDeposit,
  matchingMarketOrder,
  placingLimitRemainder,
  withdrawing,
  complete,
  failed,
}

enum SwapOrderKind { market, limit }

enum SwapOrderStatus { active, filled, cancelled, failed, unknown }

Decimal decimalFromJson(Object? value) {
  if (value == null) return Decimal.zero;
  return Decimal.parse(value.toString());
}

String decimalToJson(Decimal value) => value.toString();

enum SwapFeeKind { protocol, app, network, withdrawal }

/// One amount in one asset. Amounts in different assets must never be summed.
class SwapFeeAmount {
  const SwapFeeAmount({
    required this.asset,
    required this.amount,
    this.kind = SwapFeeKind.network,
    this.paidFromTradingVolume = false,
    this.source = '',
  });

  factory SwapFeeAmount.fromJson(Map<String, dynamic> json) => SwapFeeAmount(
    asset: SwapAsset.parse(json['asset'] as String),
    amount: decimalFromJson(json['amount']),
    kind: SwapFeeKind.values.byName(json['kind'] as String),
    paidFromTradingVolume: json['paidFromTradingVolume'] == true,
    source: json['source'] as String? ?? '',
  );

  final SwapAsset asset;
  final Decimal amount;
  final SwapFeeKind kind;
  final bool paidFromTradingVolume;
  final String source;

  Map<String, dynamic> toJson() => {
    'asset': asset.ticker,
    'amount': amount.toString(),
    'kind': kind.name,
    'paidFromTradingVolume': paidFromTradingVolume,
    'source': source,
  };
}

/// Accepted service-fee terms and separately denominated blockchain reserves.
/// The service fee is charged in the taker's pay asset, never the received ARRR.
class SwapFeeAssessment {
  SwapFeeAssessment({
    required this.payAsset,
    required this.executedPayAmount,
    required this.protocolFee,
    required this.appFee,
    required this.totalServiceFee,
    required List<SwapFeeAmount> networkFees,
    this.isMaker = false,
    Decimal? takerPayAmount,
    this.policyVersion = 2,
    String? appFeeRecipient,
  }) : takerPayAmount =
           takerPayAmount ?? (isMaker ? Decimal.zero : executedPayAmount),
       networkFees = List.unmodifiable(networkFees),
       appFeeRecipient = appFeeRecipient ?? payAsset.appFeeRecipient;

  factory SwapFeeAssessment.fromJson(Map<String, dynamic> json) =>
      SwapFeeAssessment(
        payAsset: SwapAsset.parse(json['payAsset'] as String),
        executedPayAmount: decimalFromJson(json['executedPayAmount']),
        protocolFee: SwapFeeAmount.fromJson(
          Map<String, dynamic>.from(json['protocolFee'] as Map),
        ),
        appFee: SwapFeeAmount.fromJson(
          Map<String, dynamic>.from(json['appFee'] as Map),
        ),
        totalServiceFee: SwapFeeAmount.fromJson(
          Map<String, dynamic>.from(json['totalServiceFee'] as Map),
        ),
        networkFees: (json['networkFees'] as List)
            .map(
              (value) => SwapFeeAmount.fromJson(
                Map<String, dynamic>.from(value as Map),
              ),
            )
            .toList(),
        isMaker: json['isMaker'] == true,
        takerPayAmount: json['takerPayAmount'] == null
            ? null
            : decimalFromJson(json['takerPayAmount']),
        policyVersion: json['policyVersion'] as int? ?? 0,
        appFeeRecipient: json['appFeeRecipient'] as String,
      );

  final int policyVersion;
  final bool isMaker;
  final SwapAsset payAsset;
  final Decimal executedPayAmount;

  /// Principal paid as taker; maker principal carries no service fee.
  final Decimal takerPayAmount;
  final SwapFeeAmount protocolFee;
  final SwapFeeAmount appFee;
  final SwapFeeAmount totalServiceFee;
  final List<SwapFeeAmount> networkFees;
  final String appFeeRecipient;

  Decimal get appFeeTransferReserve => networkFees
      .where((entry) => entry.source == 'app_fee_transfer')
      .fold(Decimal.zero, (sum, entry) => sum + entry.amount);

  Decimal networkFeeFor(SwapAsset asset, {bool? paidFromTradingVolume}) =>
      networkFees
          .where(
            (fee) =>
                fee.asset == asset &&
                (paidFromTradingVolume == null ||
                    fee.paidFromTradingVolume == paidFromTradingVolume),
          )
          .fold(Decimal.zero, (sum, fee) => sum + fee.amount);

  Decimal get requiredPayAmount =>
      executedPayAmount +
      appFee.amount +
      (protocolFee.paidFromTradingVolume ? Decimal.zero : protocolFee.amount) +
      networkFeeFor(payAsset, paidFromTradingVolume: false);

  Decimal receiveDeduction(SwapAsset asset) =>
      networkFeeFor(asset, paidFromTradingVolume: true);

  /// Extra funding required in an asset other than the pay asset.
  Decimal additionalBalanceRequired(SwapAsset asset) => asset == payAsset
      ? Decimal.zero
      : networkFeeFor(asset, paidFromTradingVolume: false);

  bool get isCurrentPolicy {
    final expectedTotal = isMaker
        ? Decimal.zero
        : (takerPayAmount * totalTakerFeeRate).floor(scale: payAsset.decimals);
    return policyVersion == 2 &&
        appFeeRecipient == payAsset.appFeeRecipient &&
        executedPayAmount > Decimal.zero &&
        takerPayAmount >= Decimal.zero &&
        takerPayAmount <= executedPayAmount &&
        isMaker == (takerPayAmount == Decimal.zero) &&
        takerPayAmount == takerPayAmount.truncate(scale: payAsset.decimals) &&
        executedPayAmount ==
            executedPayAmount.truncate(scale: payAsset.decimals) &&
        protocolFee.asset == payAsset &&
        appFee.asset == payAsset &&
        totalServiceFee.asset == payAsset &&
        protocolFee.kind == SwapFeeKind.protocol &&
        appFee.kind == SwapFeeKind.app &&
        !protocolFee.paidFromTradingVolume &&
        !appFee.paidFromTradingVolume &&
        protocolFee.amount >= Decimal.zero &&
        appFee.amount >= Decimal.zero &&
        protocolFee.amount ==
            protocolFee.amount.truncate(scale: payAsset.decimals) &&
        appFee.amount == appFee.amount.truncate(scale: payAsset.decimals) &&
        totalServiceFee.amount == expectedTotal &&
        (isMaker || expectedTotal > Decimal.zero) &&
        protocolFee.amount + appFee.amount == expectedTotal &&
        (!isMaker || protocolFee.amount == Decimal.zero) &&
        networkFees.every(
          (fee) =>
              (fee.kind == SwapFeeKind.network ||
                  fee.kind == SwapFeeKind.withdrawal) &&
              fee.amount >= Decimal.zero &&
              fee.amount == fee.amount.truncate(scale: fee.asset.decimals),
        );
  }

  Map<String, dynamic> toJson() => {
    'policyVersion': policyVersion,
    'isMaker': isMaker,
    'payAsset': payAsset.ticker,
    'executedPayAmount': executedPayAmount.toString(),
    'takerPayAmount': takerPayAmount.toString(),
    'protocolFee': protocolFee.toJson(),
    'appFee': appFee.toJson(),
    'totalServiceFee': totalServiceFee.toJson(),
    'networkFees': networkFees.map((fee) => fee.toJson()).toList(),
    'appFeeRecipient': appFeeRecipient,
  };
}

class SwapFeeBreakdown {
  SwapFeeBreakdown({
    Decimal? kdfFee,
    Decimal? baseNetworkFee,
    Decimal? relNetworkFee,
    Decimal? withdrawalFee,
    this.assessment,
    this.raw = const <String, dynamic>{},
  }) : kdfFee = kdfFee ?? Decimal.zero,
       baseNetworkFee = baseNetworkFee ?? Decimal.zero,
       relNetworkFee = relNetworkFee ?? Decimal.zero,
       withdrawalFee = withdrawalFee ?? Decimal.zero;

  factory SwapFeeBreakdown.fromAssessment(
    SwapFeeAssessment assessment, {
    required SwapPair pair,
    Map<String, dynamic> raw = const {},
  }) => SwapFeeBreakdown(
    kdfFee: assessment.protocolFee.amount,
    baseNetworkFee: assessment.networkFeeFor(pair.baseAsset),
    relNetworkFee: assessment.networkFeeFor(pair.relAsset),
    assessment: assessment,
    raw: raw,
  );

  factory SwapFeeBreakdown.fromJson(Map<String, dynamic> json) {
    return SwapFeeBreakdown(
      kdfFee: decimalFromJson(json['kdfFee']),
      baseNetworkFee: decimalFromJson(json['baseNetworkFee']),
      relNetworkFee: decimalFromJson(json['relNetworkFee']),
      withdrawalFee: decimalFromJson(json['withdrawalFee']),
      assessment: json['assessment'] == null
          ? null
          : SwapFeeAssessment.fromJson(
              Map<String, dynamic>.from(json['assessment'] as Map),
            ),
      raw: Map<String, dynamic>.from(json['raw'] as Map? ?? const {}),
    );
  }

  final Decimal kdfFee;
  final Decimal baseNetworkFee;
  final Decimal relNetworkFee;
  final Decimal withdrawalFee;
  final SwapFeeAssessment? assessment;
  final Map<String, dynamic> raw;

  /// Asset-denominated totals replace the former mixed-currency sum.
  Decimal totalFor(SwapAsset asset) {
    final terms = assessment;
    if (terms == null) {
      throw StateError(
        'Legacy fee totals have no reliable asset denomination.',
      );
    }
    return terms.networkFeeFor(asset) +
        (terms.payAsset == asset ? terms.totalServiceFee.amount : Decimal.zero);
  }

  Map<String, dynamic> toJson() => {
    'kdfFee': decimalToJson(kdfFee),
    'baseNetworkFee': decimalToJson(baseNetworkFee),
    'relNetworkFee': decimalToJson(relNetworkFee),
    'withdrawalFee': decimalToJson(withdrawalFee),
    if (assessment != null) 'assessment': assessment!.toJson(),
    'raw': raw,
  };
}

/// A selected price and the depth at that price or better on its book side.
typedef SwapOrderbookSelection = ({
  Decimal priceRelPerArrr,
  Decimal cumulativeArrr,
  Decimal cumulativeRel,
});

class SwapOrderbookLevel {
  const SwapOrderbookLevel({
    required this.priceLtcPerArrr,
    required this.arrrAmount,
    this.orderId,
    this.raw = const <String, dynamic>{},
  });

  factory SwapOrderbookLevel.fromJson(Map<String, dynamic> json) {
    return SwapOrderbookLevel(
      priceLtcPerArrr: decimalFromJson(json['priceLtcPerArrr']),
      arrrAmount: decimalFromJson(json['arrrAmount']),
      orderId: json['orderId'] as String?,
      raw: Map<String, dynamic>.from(json['raw'] as Map? ?? const {}),
    );
  }

  final Decimal priceLtcPerArrr;
  final Decimal arrrAmount;
  final String? orderId;
  final Map<String, dynamic> raw;

  Decimal get ltcAmount => priceLtcPerArrr * arrrAmount;
  Decimal get relAmount => ltcAmount;
  Decimal get priceRelPerArrr => priceLtcPerArrr;

  Map<String, dynamic> toJson() => {
    'priceLtcPerArrr': decimalToJson(priceLtcPerArrr),
    'arrrAmount': decimalToJson(arrrAmount),
    if (orderId != null) 'orderId': orderId,
    'raw': raw,
  };
}

class SwapMarketFill {
  const SwapMarketFill({
    required this.priceLtcPerArrr,
    required this.arrrAmount,
    required this.ltcAmount,
    this.orderId,
  });

  factory SwapMarketFill.fromJson(Map<String, dynamic> json) {
    return SwapMarketFill(
      priceLtcPerArrr: decimalFromJson(json['priceLtcPerArrr']),
      arrrAmount: decimalFromJson(json['arrrAmount']),
      ltcAmount: decimalFromJson(json['ltcAmount']),
      orderId: json['orderId'] as String?,
    );
  }

  final Decimal priceLtcPerArrr;
  final Decimal arrrAmount;
  final Decimal ltcAmount;
  final String? orderId;

  Decimal get priceRelPerArrr => priceLtcPerArrr;
  Decimal get relAmount => ltcAmount;

  Map<String, dynamic> toJson() => {
    'priceLtcPerArrr': decimalToJson(priceLtcPerArrr),
    'arrrAmount': decimalToJson(arrrAmount),
    'ltcAmount': decimalToJson(ltcAmount),
    if (orderId != null) 'orderId': orderId,
  };
}

/// Exact matching terms, kept separately from the whole atoms sent on chain.
class SwapMatchAmounts {
  SwapMatchAmounts({required this.arrr, required this.rel}) {
    if (arrr <= Rational.zero || rel <= Rational.zero) {
      throw ArgumentError('Matching amounts must be positive.');
    }
  }

  factory SwapMatchAmounts.fromJson(Map<String, dynamic> json) {
    final arrr = kdfExactNumber(json['arrr']);
    final rel = kdfExactNumber(json['rel']);
    if (arrr == null || rel == null) {
      throw const FormatException('Invalid exact matching amounts.');
    }
    return SwapMatchAmounts(arrr: arrr, rel: rel);
  }

  /// Exact order-matching volumes, before the native transaction builder's
  /// conversion to coin atoms. Inverse bids can have fractional atomic units.
  final Rational arrr;
  final Rational rel;

  Rational get price => rel / arrr;

  Map<String, dynamic> toJson() => {
    'arrr': kdfFraction(arrr),
    'rel': kdfFraction(rel),
  };
}

/// One separately matched KDF order. A taker order can match only one maker,
/// so a book sweep must preserve each offer's identity and amount durably.
class SwapExecutionLeg {
  const SwapExecutionLeg({
    required this.arrrAmount,
    required this.relAmount,
    required this.priceRelPerArrr,
    this.isMaker = false,
    this.orderId,
    this.feeAssessment,
    this.matchAmounts,
  });

  factory SwapExecutionLeg.fromJson(Map<String, dynamic> json) =>
      SwapExecutionLeg(
        arrrAmount: decimalFromJson(json['arrrAmount']),
        relAmount: decimalFromJson(json['relAmount']),
        priceRelPerArrr: decimalFromJson(json['priceRelPerArrr']),
        isMaker: json['isMaker'] == true,
        orderId: json['orderId'] as String?,
        matchAmounts: json['matchAmounts'] == null
            ? null
            : SwapMatchAmounts.fromJson(
                Map<String, dynamic>.from(json['matchAmounts'] as Map),
              ),
        feeAssessment: json['feeAssessment'] == null
            ? null
            : SwapFeeAssessment.fromJson(
                Map<String, dynamic>.from(json['feeAssessment'] as Map),
              ),
      );

  final Decimal arrrAmount;
  final Decimal relAmount;
  final Decimal priceRelPerArrr;
  final bool isMaker;
  final String? orderId;
  final SwapFeeAssessment? feeAssessment;
  final SwapMatchAmounts? matchAmounts;

  Decimal payAmount(SwapSide side) =>
      side == SwapSide.buyArrr ? relAmount : arrrAmount;

  SwapExecutionLeg withFees(SwapFeeAssessment fees) => SwapExecutionLeg(
    arrrAmount: arrrAmount,
    relAmount: relAmount,
    priceRelPerArrr: priceRelPerArrr,
    isMaker: isMaker,
    orderId: orderId,
    feeAssessment: fees,
    matchAmounts: matchAmounts,
  );

  Map<String, dynamic> toJson() => {
    'arrrAmount': arrrAmount.toString(),
    'relAmount': relAmount.toString(),
    'priceRelPerArrr': priceRelPerArrr.toString(),
    'isMaker': isMaker,
    if (orderId != null) 'orderId': orderId,
    if (feeAssessment != null) 'feeAssessment': feeAssessment!.toJson(),
    if (matchAmounts != null) 'matchAmounts': matchAmounts!.toJson(),
  };
}

class SwapPlan {
  const SwapPlan({
    required this.side,
    required this.referencePriceLtcPerArrr,
    required this.marketArrrAmount,
    required this.marketLtcAmount,
    required this.remainderLtcAmount,
    required this.remainderArrrAmount,
    required this.slippageCap,
    required this.realizedSlippage,
    required this.fills,
    required this.appFeeArrrAmount,
    this.limitPriceLtcPerArrr,
    this.feeAssessment,
    this.accountingVersion = 2,
    this.pair = SwapPair.arrrLtc,
    this.executionLegs = const [],
    this.keepRelInSwapBalance = false,
  });

  factory SwapPlan.fromJson(Map<String, dynamic> json) {
    return SwapPlan(
      side: SwapSide.values.byName(json['side'] as String),
      referencePriceLtcPerArrr: decimalFromJson(
        json['referencePriceLtcPerArrr'],
      ),
      marketArrrAmount: decimalFromJson(json['marketArrrAmount']),
      marketLtcAmount: decimalFromJson(json['marketLtcAmount']),
      remainderLtcAmount: decimalFromJson(json['remainderLtcAmount']),
      remainderArrrAmount: decimalFromJson(json['remainderArrrAmount']),
      limitPriceLtcPerArrr: json['limitPriceLtcPerArrr'] == null
          ? null
          : decimalFromJson(json['limitPriceLtcPerArrr']),
      slippageCap: decimalFromJson(json['slippageCap']),
      realizedSlippage: decimalFromJson(json['realizedSlippage']),
      appFeeArrrAmount: decimalFromJson(json['appFeeArrrAmount']),
      accountingVersion: json['accountingVersion'] as int? ?? 1,
      feeAssessment: json['feeAssessment'] == null
          ? null
          : SwapFeeAssessment.fromJson(
              Map<String, dynamic>.from(json['feeAssessment'] as Map),
            ),
      pair: SwapPair.parse(json['pair']),
      keepRelInSwapBalance: json['keepRelInSwapBalance'] == true,
      executionLegs: (json['executionLegs'] as List? ?? const [])
          .map(
            (value) => SwapExecutionLeg.fromJson(
              Map<String, dynamic>.from(value as Map),
            ),
          )
          .toList(growable: false),
      fills: (json['fills'] as List? ?? const [])
          .map(
            (value) => SwapMarketFill.fromJson(
              Map<String, dynamic>.from(value as Map),
            ),
          )
          .toList(),
    );
  }

  final SwapSide side;
  final Decimal referencePriceLtcPerArrr;
  final Decimal marketArrrAmount;
  final Decimal marketLtcAmount;
  final Decimal remainderLtcAmount;
  final Decimal remainderArrrAmount;
  final Decimal? limitPriceLtcPerArrr;
  final Decimal slippageCap;
  final Decimal realizedSlippage;
  final List<SwapMarketFill> fills;
  final Decimal appFeeArrrAmount;
  final int accountingVersion;
  final SwapFeeAssessment? feeAssessment;
  final SwapPair pair;

  final List<SwapExecutionLeg> executionLegs;
  final bool keepRelInSwapBalance;

  Decimal get takerPayAmount => executionLegs.isEmpty
      ? marketPayAmount
      : executionLegs
            .where((leg) => !leg.isMaker)
            .fold(Decimal.zero, (sum, leg) => sum + leg.payAmount(side));

  Decimal get plannedPayAmount =>
      marketPayAmount +
      (side == SwapSide.buyArrr ? remainderRelAmount : remainderArrrAmount);

  Decimal get executionPriceLimit =>
      limitPriceRelPerArrr ??
      referencePriceRelPerArrr *
          (side == SwapSide.buyArrr
              ? Decimal.one + slippageCap
              : Decimal.one - slippageCap);

  /// Whole receive-chain atoms at the limit price, before fees.
  Decimal limitReceiveForPay(Decimal payAmount) {
    final price = limitPriceRelPerArrr;
    if (price == null || price <= Decimal.zero || payAmount <= Decimal.zero) {
      return Decimal.zero;
    }
    final buy = side == SwapSide.buyArrr;
    return kdfAtomicAmount(
      buy
          ? payAmount.toRational() / price.toRational()
          : (payAmount * price).toRational(),
      decimals: (buy ? pair.baseAsset : pair.relAsset).decimals,
    );
  }

  SwapPlan withExecutionLegs(List<SwapExecutionLeg> legs) => SwapPlan(
    side: side,
    pair: pair,
    referencePriceLtcPerArrr: referencePriceLtcPerArrr,
    marketArrrAmount: marketArrrAmount,
    marketLtcAmount: marketLtcAmount,
    remainderLtcAmount: remainderLtcAmount,
    remainderArrrAmount: remainderArrrAmount,
    limitPriceLtcPerArrr: limitPriceLtcPerArrr,
    slippageCap: slippageCap,
    realizedSlippage: realizedSlippage,
    fills: fills,
    appFeeArrrAmount: appFeeArrrAmount,
    feeAssessment: feeAssessment,
    accountingVersion: accountingVersion,
    executionLegs: List.unmodifiable(legs),
    keepRelInSwapBalance: keepRelInSwapBalance,
  );

  bool get hasCurrentFeeAssessment {
    final terms = feeAssessment;
    if (accountingVersion != 2 || terms == null || !terms.isCurrentPolicy) {
      return false;
    }
    final expectedAsset = side == SwapSide.buyArrr
        ? pair.relAsset
        : SwapAsset.arrr;
    final principal = executionLegs.isNotEmpty
        ? plannedPayAmount
        : terms.isMaker
        ? (side == SwapSide.buyArrr ? remainderLtcAmount : remainderArrrAmount)
        : marketPayAmount;
    return terms.payAsset == expectedAsset &&
        terms.executedPayAmount == principal &&
        (executionLegs.isEmpty ||
            terms.takerPayAmount == takerPayAmount && _executionLegsValid) &&
        (executionLegs.isEmpty ||
            executionLegs.every(
              (leg) =>
                  leg.arrrAmount > Decimal.zero &&
                  leg.relAmount > Decimal.zero &&
                  leg.priceRelPerArrr > Decimal.zero &&
                  (leg.isMaker || (leg.orderId?.isNotEmpty ?? false)) &&
                  leg.feeAssessment?.isCurrentPolicy == true &&
                  leg.feeAssessment!.payAsset == expectedAsset &&
                  leg.feeAssessment!.executedPayAmount == leg.payAmount(side) &&
                  leg.feeAssessment!.isMaker == leg.isMaker,
            )) &&
        (executionLegs.isEmpty || _executionFeesMatch(terms)) &&
        terms.networkFees.every(
          (fee) => fee.asset == pair.baseAsset || fee.asset == pair.relAsset,
        );
  }

  bool get _executionLegsValid {
    if (executionLegs.isEmpty) return true;
    if (executionLegs.length > maxSwapTakerLegs + 1 ||
        accountingVersion != 2 ||
        keepRelInSwapBalance && side != SwapSide.sellArrr) {
      return false;
    }
    var arrr = Decimal.zero;
    var rel = Decimal.zero;
    final makers = executionLegs.where((leg) => leg.isMaker).toList();
    if (executionLegs.length - makers.length > maxSwapTakerLegs) return false;
    if (limitPriceRelPerArrr == null
        ? makers.isNotEmpty
        : makers.length != 1 ||
              !identical(makers.single, executionLegs.last) ||
              makers.single.payAmount(side) != plannedPayAmount ||
              makers.single.priceRelPerArrr != limitPriceRelPerArrr) {
      return false;
    }
    final identities = <String>{};
    for (final leg in executionLegs) {
      if (leg.arrrAmount <= Decimal.zero ||
          leg.relAmount <= Decimal.zero ||
          leg.priceRelPerArrr <= Decimal.zero ||
          leg.arrrAmount !=
              leg.arrrAmount.truncate(scale: pair.baseAsset.decimals) ||
          leg.relAmount !=
              leg.relAmount.truncate(scale: pair.relAsset.decimals)) {
        return false;
      }
      if (side == SwapSide.buyArrr
          ? leg.arrrAmount <
                (leg.relAmount / executionPriceLimit)
                    .toDecimal(scaleOnInfinitePrecision: 16)
                    .floor(scale: pair.baseAsset.decimals)
          : leg.relAmount <
                (leg.arrrAmount * executionPriceLimit).floor(
                  scale: pair.relAsset.decimals,
                )) {
        return false;
      }
      if (leg.matchAmounts case final matching?) {
        if (leg.isMaker ||
            kdfAtomicAmount(matching.arrr) != leg.arrrAmount ||
            kdfAtomicAmount(matching.rel) != leg.relAmount ||
            (side == SwapSide.buyArrr
                ? matching.price > executionPriceLimit.toRational()
                : matching.price < executionPriceLimit.toRational()) ||
            matching.price.toDecimal(scaleOnInfinitePrecision: 16) !=
                leg.priceRelPerArrr) {
          return false;
        }
      } else if (leg.isMaker) {
        if (side == SwapSide.buyArrr
            ? leg.arrrAmount !=
                  (leg.relAmount / leg.priceRelPerArrr)
                      .toDecimal(scaleOnInfinitePrecision: 16)
                      .floor(scale: pair.baseAsset.decimals)
            : leg.relAmount !=
                  (leg.arrrAmount * leg.priceRelPerArrr).floor(
                    scale: pair.relAsset.decimals,
                  )) {
          return false;
        }
      } else if (leg.relAmount !=
          (side == SwapSide.buyArrr
              ? (leg.arrrAmount * leg.priceRelPerArrr).ceil(
                  scale: pair.relAsset.decimals,
                )
              : (leg.arrrAmount * leg.priceRelPerArrr).floor(
                  scale: pair.relAsset.decimals,
                ))) {
        return false;
      }
      if (!leg.isMaker) {
        if (leg.orderId == null || !identities.add(leg.orderId!)) return false;
        arrr += leg.arrrAmount;
        rel += leg.relAmount;
      }
    }
    return arrr == marketArrrAmount && rel == marketRelAmount;
  }

  bool _executionFeesMatch(SwapFeeAssessment terms) {
    final children = executionLegs.map((leg) => leg.feeAssessment).toList();
    if (children.any((fee) => fee == null || !fee.isCurrentPolicy)) {
      return false;
    }
    if (children.fold(
          Decimal.zero,
          (sum, fee) => sum + fee!.protocolFee.amount,
        ) !=
        terms.protocolFee.amount) {
      return false;
    }
    for (final asset in [pair.baseAsset, pair.relAsset]) {
      for (final deducted in [false, true]) {
        final parentNetwork = terms.networkFees
            .where(
              (fee) =>
                  fee.source != 'delivery' &&
                  fee.source != 'app_fee_transfer' &&
                  fee.asset == asset &&
                  fee.paidFromTradingVolume == deducted,
            )
            .fold(Decimal.zero, (sum, fee) => sum + fee.amount);
        final childNetwork = children.fold(
          Decimal.zero,
          (sum, fee) =>
              sum + fee!.networkFeeFor(asset, paidFromTradingVolume: deducted),
        );
        if (parentNetwork != childNetwork) return false;
      }
    }
    final receive = side == SwapSide.buyArrr ? pair.baseAsset : pair.relAsset;
    return terms.networkFees.every(
      (fee) => switch (fee.source) {
        'delivery' =>
          !keepRelInSwapBalance &&
              fee.asset == receive &&
              fee.paidFromTradingVolume,
        'app_fee_transfer' =>
          terms.appFee.amount > Decimal.zero &&
              fee.asset == terms.payAsset &&
              !fee.paidFromTradingVolume,
        _ => true,
      },
    );
  }

  SwapPlan withFeeAssessment(SwapFeeAssessment assessment) {
    final expectedAsset = side == SwapSide.buyArrr
        ? pair.relAsset
        : SwapAsset.arrr;
    final principal = executionLegs.isNotEmpty
        ? plannedPayAmount
        : assessment.isMaker
        ? (side == SwapSide.buyArrr ? remainderLtcAmount : remainderArrrAmount)
        : marketPayAmount;
    if (!assessment.isCurrentPolicy ||
        (executionLegs.isNotEmpty &&
            (!_executionLegsValid ||
                assessment.takerPayAmount != takerPayAmount ||
                !_executionFeesMatch(assessment))) ||
        assessment.payAsset != expectedAsset ||
        assessment.executedPayAmount != principal ||
        assessment.networkFees.any(
          (fee) => fee.asset != pair.baseAsset && fee.asset != pair.relAsset,
        )) {
      throw ArgumentError('Fee terms do not match this swap plan.');
    }
    return SwapPlan(
      side: side,
      referencePriceLtcPerArrr: referencePriceLtcPerArrr,
      marketArrrAmount: marketArrrAmount,
      marketLtcAmount: marketLtcAmount,
      remainderLtcAmount: remainderLtcAmount,
      remainderArrrAmount: remainderArrrAmount,
      limitPriceLtcPerArrr: limitPriceLtcPerArrr,
      slippageCap: slippageCap,
      realizedSlippage: realizedSlippage,
      fills: fills,
      appFeeArrrAmount: assessment.payAsset == SwapAsset.arrr
          ? assessment.appFee.amount
          : Decimal.zero,
      feeAssessment: assessment,
      pair: pair,
      executionLegs: executionLegs,
      keepRelInSwapBalance: keepRelInSwapBalance,
    );
  }

  Decimal get referencePriceRelPerArrr => referencePriceLtcPerArrr;
  Decimal get marketRelAmount => marketLtcAmount;
  Decimal get remainderRelAmount => remainderLtcAmount;
  Decimal? get limitPriceRelPerArrr => limitPriceLtcPerArrr;

  Decimal get _feeMultiplier => Decimal.one - totalTakerFeeRate;

  Decimal get _sellMarketGrossArrrAmount {
    if (marketArrrAmount <= Decimal.zero || _feeMultiplier <= Decimal.zero) {
      return Decimal.zero;
    }
    return _divideSwapDecimal(marketArrrAmount, _feeMultiplier, scale: 12);
  }

  Decimal get takerFeeArrrBasis => switch (side) {
    SwapSide.buyArrr => marketArrrAmount,
    SwapSide.sellArrr =>
      accountingVersion == 1 ? _sellMarketGrossArrrAmount : marketArrrAmount,
  };

  Decimal get totalTakerFeeArrrAmount {
    if (accountingVersion == 2) {
      return feeAssessment?.payAsset == SwapAsset.arrr
          ? feeAssessment!.totalServiceFee.amount
          : Decimal.zero;
    }
    if (takerFeeArrrBasis <= Decimal.zero) return Decimal.zero;
    return _scaleSwapDecimal(takerFeeArrrBasis * totalTakerFeeRate);
  }

  Decimal get estimatedKdfTakerFeeArrrAmount {
    if (accountingVersion == 2) {
      return feeAssessment?.protocolFee.asset == SwapAsset.arrr
          ? feeAssessment!.protocolFee.amount
          : Decimal.zero;
    }
    final amount = totalTakerFeeArrrAmount - appFeeArrrAmount;
    return amount > Decimal.zero ? _scaleSwapDecimal(amount) : Decimal.zero;
  }

  Decimal get marketArrrAmountAfterTakerFees {
    if (accountingVersion == 2) {
      if (side == SwapSide.sellArrr) return marketArrrAmount;
      final amount =
          marketArrrAmount -
          (feeAssessment?.receiveDeduction(SwapAsset.arrr) ?? Decimal.zero);
      return amount > Decimal.zero ? amount : Decimal.zero;
    }
    if (side == SwapSide.sellArrr) return marketArrrAmount;
    final net = marketArrrAmount - totalTakerFeeArrrAmount;
    return net > Decimal.zero ? net : Decimal.zero;
  }

  Decimal get marketArrrAmountAfterAppFee => marketArrrAmountAfterTakerFees;

  Decimal get marketArrrAmountForEffectivePrice => switch (side) {
    SwapSide.buyArrr => marketArrrAmountAfterTakerFees,
    SwapSide.sellArrr =>
      accountingVersion == 1 ? _sellMarketGrossArrrAmount : marketArrrAmount,
  };

  Decimal? get effectiveMarketPriceRelPerArrr {
    if (accountingVersion == 2 && feeAssessment != null) {
      final pay = feeAssessment!.requiredPayAmount;
      final receive = expectedReceiveAmount;
      if (pay <= Decimal.zero || receive <= Decimal.zero) return null;
      return side == SwapSide.buyArrr
          ? _divideSwapDecimal(pay, receive, scale: 12)
          : _divideSwapDecimal(receive, pay, scale: 12);
    }
    final arrrAmount = marketArrrAmountForEffectivePrice;
    if (marketRelAmount <= Decimal.zero || arrrAmount <= Decimal.zero) {
      return null;
    }
    return _divideSwapDecimal(marketRelAmount, arrrAmount, scale: 12);
  }

  Decimal get requestedPayAmount => accountingVersion == 2
      ? feeAssessment?.requiredPayAmount ??
            (marketPayAmount +
                (side == SwapSide.buyArrr
                    ? remainderLtcAmount
                    : remainderArrrAmount))
      : switch (side) {
          SwapSide.buyArrr => marketLtcAmount + remainderLtcAmount,
          SwapSide.sellArrr => _scaleSwapDecimal(
            _sellMarketGrossArrrAmount + remainderArrrAmount,
          ),
        };

  Decimal get marketPayAmount =>
      side == SwapSide.buyArrr ? marketLtcAmount : marketArrrAmount;

  Decimal get expectedReceiveAmount => switch (side) {
    SwapSide.buyArrr =>
      accountingVersion == 2
          ? _nonnegativeReceive(
              marketArrrAmount +
                  remainderArrrAmount -
                  (feeAssessment?.receiveDeduction(SwapAsset.arrr) ??
                      Decimal.zero),
            )
          : marketArrrAmountAfterTakerFees + remainderArrrAmount,
    SwapSide.sellArrr =>
      marketLtcAmount +
          (accountingVersion == 2 && limitPriceLtcPerArrr != null
              ? (remainderArrrAmount * limitPriceLtcPerArrr!).floor(scale: 8)
              : remainderLtcAmount) -
          (accountingVersion == 2
              ? feeAssessment?.receiveDeduction(pair.relAsset) ?? Decimal.zero
              : Decimal.zero),
  };

  bool get hasAppFee => accountingVersion == 2
      ? (feeAssessment?.appFee.amount ?? Decimal.zero) > Decimal.zero
      : appFeeArrrAmount > Decimal.zero;
  bool get hasMarketFill => marketArrrAmount > Decimal.zero;
  bool get hasLimitRemainder =>
      remainderLtcAmount > Decimal.zero || remainderArrrAmount > Decimal.zero;

  Map<String, dynamic> toJson() => {
    'side': side.name,
    'referencePriceLtcPerArrr': decimalToJson(referencePriceLtcPerArrr),
    'marketArrrAmount': decimalToJson(marketArrrAmount),
    'marketLtcAmount': decimalToJson(marketLtcAmount),
    'remainderLtcAmount': decimalToJson(remainderLtcAmount),
    'remainderArrrAmount': decimalToJson(remainderArrrAmount),
    if (limitPriceLtcPerArrr != null)
      'limitPriceLtcPerArrr': decimalToJson(limitPriceLtcPerArrr!),
    'slippageCap': decimalToJson(slippageCap),
    'realizedSlippage': decimalToJson(realizedSlippage),
    'appFeeArrrAmount': decimalToJson(appFeeArrrAmount),
    'accountingVersion': accountingVersion,
    'pair': pair.name,
    if (executionLegs.isNotEmpty)
      'executionLegs': executionLegs.map((leg) => leg.toJson()).toList(),
    if (keepRelInSwapBalance) 'keepRelInSwapBalance': true,
    if (feeAssessment != null) 'feeAssessment': feeAssessment!.toJson(),
    'fills': fills.map((fill) => fill.toJson()).toList(),
  };
}

class SwapQuote {
  const SwapQuote({
    required this.walletId,
    required this.side,
    required this.baseAsset,
    required this.relAsset,
    required this.requestedLtcAmount,
    required this.plan,
    required this.fees,
    required this.createdAt,
    this.pair = SwapPair.arrrLtc,
    this.preimage,
    this.id = '',
    this.validFor = const Duration(seconds: 60),
    this.minimumReceiveOverride,
    this.fullAmountLimitPercent,
  });

  factory SwapQuote.fromJson(Map<String, dynamic> json) => SwapQuote(
    walletId: json['walletId'] as String,
    side: SwapSide.values.byName(json['side'] as String),
    pair: SwapPair.parse(json['pair']),
    baseAsset: SwapAsset.parse(json['baseAsset'] as String),
    relAsset: SwapAsset.parse(json['relAsset'] as String),
    requestedLtcAmount: decimalFromJson(json['requestedLtcAmount']),
    plan: SwapPlan.fromJson(Map<String, dynamic>.from(json['plan'] as Map)),
    fees: SwapFeeBreakdown.fromJson(
      Map<String, dynamic>.from(json['fees'] as Map),
    ),
    createdAt: DateTime.parse(json['createdAt'] as String),
    preimage: json['preimage'] == null
        ? null
        : Map<String, dynamic>.from(json['preimage'] as Map),
    id: json['id'] as String? ?? '',
    validFor: Duration(milliseconds: json['validForMs'] as int? ?? 60000),
    fullAmountLimitPercent: json['fullAmountLimitPercent'] == null
        ? null
        : decimalFromJson(json['fullAmountLimitPercent']),
    minimumReceiveOverride: json['minimumReceiveAmount'] == null
        ? null
        : decimalFromJson(json['minimumReceiveAmount']),
  );

  final String walletId;
  final SwapSide side;
  final SwapPair pair;
  final SwapAsset baseAsset;
  final SwapAsset relAsset;
  final Decimal requestedLtcAmount;
  final SwapPlan plan;
  final SwapFeeBreakdown fees;
  final DateTime createdAt;
  final Map<String, dynamic>? preimage;
  final String id;
  final Duration validFor;
  final Decimal? minimumReceiveOverride;

  /// An indicative price limit for the entire principal in this snapshot.
  /// Only partial market quotes have this hint. It never changes the plan.
  final Decimal? fullAmountLimitPercent;

  DateTime get expiresAt => createdAt.toUtc().add(validFor);
  bool isExpired(DateTime now) => !now.toUtc().isBefore(expiresAt);
  Decimal get minimumReceiveAmount =>
      minimumReceiveOverride ?? plan.expectedReceiveAmount;

  Map<String, dynamic> toJson() => {
    'walletId': walletId,
    'side': side.name,
    'pair': pair.name,
    'baseAsset': baseAsset.ticker,
    'relAsset': relAsset.ticker,
    'requestedLtcAmount': decimalToJson(requestedLtcAmount),
    'plan': plan.toJson(),
    'fees': fees.toJson(),
    'createdAt': createdAt.toIso8601String(),
    if (preimage != null) 'preimage': preimage,
    'id': id,
    'validForMs': validFor.inMilliseconds,
    'minimumReceiveAmount': minimumReceiveAmount.toString(),
    if (fullAmountLimitPercent != null)
      'fullAmountLimitPercent': fullAmountLimitPercent.toString(),
  };
}

class SwapIntent {
  static const recoveryDeliveryKey = 'recoveryDelivery';
  static const kdfRecoveryCandidatesKey = 'kdfRecoveryCandidates';
  static String kdfRecoveryKey(String fillUuid) => 'kdfRecovery-$fillUuid';
  const SwapIntent({
    required this.id,
    required this.walletId,
    required this.side,
    required this.status,
    required this.createdAt,
    required this.updatedAt,
    required this.plan,
    this.pair = SwapPair.arrrLtc,
    this.ltcDepositAddress,
    this.destinationLtcAddress,
    this.arrReceivingAddress,
    this.marketSwapUuid,
    this.limitOrderUuid,
    this.lastError,
    this.executionVersion = 2,
    this.acceptedQuote,
    this.journal = const {},
    this.childSwapUuids = const [],
    this.actualPayAmount,
    this.actualReceiveAmount,
  });

  factory SwapIntent.fromJson(Map<String, dynamic> json) {
    return SwapIntent(
      id: json['id'] as String,
      walletId: json['walletId'] as String,
      side: SwapSide.values.byName(json['side'] as String),
      status: SwapIntentStatus.values.byName(json['status'] as String),
      createdAt: DateTime.parse(json['createdAt'] as String),
      updatedAt: DateTime.parse(json['updatedAt'] as String),
      plan: SwapPlan.fromJson(Map<String, dynamic>.from(json['plan'] as Map)),
      pair: SwapPair.parse(json['pair']),
      ltcDepositAddress: json['ltcDepositAddress'] as String?,
      destinationLtcAddress: json['destinationLtcAddress'] as String?,
      arrReceivingAddress: json['arrReceivingAddress'] as String?,
      marketSwapUuid: json['marketSwapUuid'] as String?,
      limitOrderUuid: json['limitOrderUuid'] as String?,
      lastError: json['lastError'] as String?,
      executionVersion: json['executionVersion'] as int? ?? 1,
      acceptedQuote: json['acceptedQuote'] == null
          ? null
          : SwapQuote.fromJson(
              Map<String, dynamic>.from(json['acceptedQuote'] as Map),
            ),
      journal: Map<String, dynamic>.from(json['journal'] as Map? ?? const {}),
      childSwapUuids: List<String>.from(
        json['childSwapUuids'] as List? ?? const [],
      ),
      actualPayAmount: json['actualPayAmount'] == null
          ? null
          : decimalFromJson(json['actualPayAmount']),
      actualReceiveAmount: json['actualReceiveAmount'] == null
          ? null
          : decimalFromJson(json['actualReceiveAmount']),
    );
  }

  final String id;
  final String walletId;
  final SwapSide side;
  final SwapIntentStatus status;
  final DateTime createdAt;
  final DateTime updatedAt;
  final SwapPlan plan;
  final SwapPair pair;
  final String? ltcDepositAddress;
  final String? destinationLtcAddress;
  final String? arrReceivingAddress;
  final String? marketSwapUuid;
  final String? limitOrderUuid;
  final String? lastError;
  final int executionVersion;
  final SwapQuote? acceptedQuote;
  final Map<String, dynamic> journal;
  final List<String> childSwapUuids;
  final Decimal? actualPayAmount;
  final Decimal? actualReceiveAmount;

  bool get isRecoveryWithdrawal => journal['recoveryWithdrawal'] == true;

  Decimal? get withdrawalAmount {
    final delivery = journal[recoveryDeliveryKey];
    final amount = delivery is Map
        ? delivery['amount']
        : journal['withdrawalAmount'];
    return amount is String ? Decimal.tryParse(amount) : null;
  }

  String get withdrawalTicker => journal['asset'] as String? ?? '';

  bool get settlementStopped => journal['automaticSettlementAbandoned'] == true;

  /// Only new manual recoveries with a verified taker fee have this field.
  /// Never infer a charge from an older stopped order.
  Decimal? get manualServiceFee {
    final amount = journal['manualServiceFee'];
    return settlementStopped && amount is String ? Decimal.parse(amount) : null;
  }

  bool get hasPendingManualFee =>
      !status.isTerminal && (manualServiceFee ?? Decimal.zero) > Decimal.zero;

  bool get hasDispatchedOrder =>
      marketSwapUuid != null ||
      limitOrderUuid != null ||
      journal['orderDispatch'] != null;

  bool get canReprepare =>
      executionVersion == 2 &&
      !isRecoveryWithdrawal &&
      {
        SwapIntentStatus.prepared,
        SwapIntentStatus.waitingForDeposit,
        SwapIntentStatus.recoveryRequired,
      }.contains(status) &&
      !hasDispatchedOrder &&
      childSwapUuids.isEmpty &&
      journal['executionCancelled'] != true &&
      journal['remainderCancelled'] != true &&
      !settlementStopped &&
      !hasSignedSettlement;

  bool get canRequestManualSettlement =>
      executionVersion == 2 &&
      status == SwapIntentStatus.recoveryRequired &&
      !isRecoveryWithdrawal &&
      !hasSignedSettlement &&
      !settlementStopped &&
      hasDispatchedOrder &&
      childSwapUuids.isNotEmpty;

  bool get hasSignedSettlement => journal.keys.any(
    (key) => key.startsWith('fee-') || key.startsWith('payout-'),
  );

  List<String> get recoverableFillUuids {
    final candidates = journal[kdfRecoveryCandidatesKey];
    if (status.isTerminal || isRecoveryWithdrawal || candidates is! List) {
      return const [];
    }
    // A retry requires a fresh candidate from KDF. An acknowledged send
    // remains reserved until we verify the credit.
    return childSwapUuids
        .where((uuid) {
          final key = kdfRecoveryKey(uuid);
          final attempt = journal[key];
          return candidates.contains(uuid) &&
              (!journal.containsKey(key) || attempt is Map && attempt.isEmpty);
        })
        .toList(growable: false);
  }

  /// Version 2 never broadcasts a recovery withdrawal until the signed
  /// delivery is stored. A missing key in a saved draft means there was no send.
  bool get hasUnpreparedRecoveryWithdrawal =>
      executionVersion == 2 &&
      (status == SwapIntentStatus.recoveryRequired ||
          status == SwapIntentStatus.cancelled) &&
      isRecoveryWithdrawal &&
      !journal.containsKey(recoveryDeliveryKey) &&
      !journal.containsKey('orderDispatch') &&
      marketSwapUuid == null &&
      limitOrderUuid == null &&
      childSwapUuids.isEmpty;

  DateTime? get depositExpiresAt {
    if (status != SwapIntentStatus.waitingForDeposit) return null;
    return createdAt.toUtc().add(swapDepositWindow);
  }

  bool isDepositExpired(DateTime now) {
    final expiresAt = depositExpiresAt;
    if (expiresAt == null) return false;
    return !now.toUtc().isBefore(expiresAt);
  }

  Decimal get requestedPayAmount => plan.requestedPayAmount;

  String? get relDepositAddress => ltcDepositAddress;
  String? get destinationRelAddress => destinationLtcAddress;

  Decimal get expectedReceiveAmount => plan.expectedReceiveAmount;

  SwapIntent copyWith({
    SwapIntentStatus? status,
    DateTime? updatedAt,
    SwapPair? pair,
    String? ltcDepositAddress,
    String? destinationLtcAddress,
    String? arrReceivingAddress,
    String? marketSwapUuid,
    String? limitOrderUuid,
    String? lastError,
    int? executionVersion,
    SwapQuote? acceptedQuote,
    Map<String, dynamic>? journal,
    List<String>? childSwapUuids,
    Decimal? actualPayAmount,
    Decimal? actualReceiveAmount,
    SwapPlan? plan,
  }) {
    return SwapIntent(
      id: id,
      walletId: walletId,
      side: side,
      status: status ?? this.status,
      createdAt: createdAt,
      updatedAt: updatedAt ?? DateTime.now().toUtc(),
      plan: plan ?? this.plan,
      pair: pair ?? this.pair,
      ltcDepositAddress: ltcDepositAddress ?? this.ltcDepositAddress,
      destinationLtcAddress:
          destinationLtcAddress ?? this.destinationLtcAddress,
      arrReceivingAddress: arrReceivingAddress ?? this.arrReceivingAddress,
      marketSwapUuid: marketSwapUuid ?? this.marketSwapUuid,
      limitOrderUuid: limitOrderUuid ?? this.limitOrderUuid,
      lastError: lastError,
      executionVersion: executionVersion ?? this.executionVersion,
      acceptedQuote: acceptedQuote ?? this.acceptedQuote,
      journal: journal ?? this.journal,
      childSwapUuids: childSwapUuids ?? this.childSwapUuids,
      actualPayAmount: actualPayAmount ?? this.actualPayAmount,
      actualReceiveAmount: actualReceiveAmount ?? this.actualReceiveAmount,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'walletId': walletId,
    'side': side.name,
    'pair': pair.name,
    'status': status.name,
    'createdAt': createdAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
    'plan': plan.toJson(),
    if (ltcDepositAddress != null) 'ltcDepositAddress': ltcDepositAddress,
    if (destinationLtcAddress != null)
      'destinationLtcAddress': destinationLtcAddress,
    if (arrReceivingAddress != null) 'arrReceivingAddress': arrReceivingAddress,
    if (marketSwapUuid != null) 'marketSwapUuid': marketSwapUuid,
    if (limitOrderUuid != null) 'limitOrderUuid': limitOrderUuid,
    if (lastError != null) 'lastError': lastError,
    'executionVersion': executionVersion,
    if (acceptedQuote != null) 'acceptedQuote': acceptedQuote!.toJson(),
    'journal': journal,
    'childSwapUuids': childSwapUuids,
    if (actualPayAmount != null) 'actualPayAmount': actualPayAmount.toString(),
    if (actualReceiveAmount != null)
      'actualReceiveAmount': actualReceiveAmount.toString(),
  };
}

class SwapOrder {
  const SwapOrder({
    required this.uuid,
    required this.kind,
    required this.status,
    required this.baseAsset,
    required this.relAsset,
    required this.price,
    required this.volume,
    this.raw = const <String, dynamic>{},
  });

  final String uuid;
  final SwapOrderKind kind;
  final SwapOrderStatus status;
  final SwapAsset baseAsset;
  final SwapAsset relAsset;
  final Decimal price;
  final Decimal volume;
  final Map<String, dynamic> raw;
}

class SwapProgress {
  const SwapProgress({
    required this.intentId,
    required this.stage,
    required this.message,
    this.raw = const <String, dynamic>{},
  });

  final String intentId;
  final SwapProgressStage stage;
  final String message;
  final Map<String, dynamic> raw;
}
