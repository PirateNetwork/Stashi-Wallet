import 'package:decimal/decimal.dart';

import 'swap_models.dart';

const List<String> _swapHistoryCsvHeaders = [
  'id',
  'wallet_id',
  'pair',
  'side',
  'status',
  'created_at_utc',
  'updated_at_utc',
  'pay_amount',
  'pay_asset',
  'receive_amount',
  'receive_asset',
  'reference_price_rel_per_arrr',
  'market_arrr_amount',
  'market_rel_amount',
  'remainder_arrr_amount',
  'remainder_rel_amount',
  'app_fee_arrr',
  'total_taker_fee_arrr',
  'kdf_taker_fee_arrr_estimate',
  'slippage_cap',
  'realized_slippage',
  'market_swap_uuid',
  'limit_order_uuid',
  'deposit_address',
  'destination_address',
  'arrr_receiving_address',
  'last_error',
  'fee_accounting_version',
  'quoted_fee_asset',
  'quoted_app_fee',
  'quoted_protocol_fee',
  'quoted_total_service_fee',
  'quoted_network_fees_arrr',
  'quoted_network_fees_ltc',
  'quoted_network_fees_varrr',
  'settled_fee_asset',
  'settled_app_fee_broadcast',
  'settled_protocol_fee',
  'actual_pay_amount',
  'actual_receive_amount',
];

String buildSwapHistoryCsv(List<SwapIntent> intents) {
  final sorted = intents.toList()
    ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
  final rows = [
    _swapHistoryCsvHeaders,
    for (final intent in sorted) _swapHistoryCsvRow(intent),
  ];
  return '${rows.map(_csvLine).join('\n')}\n';
}

List<String> _swapHistoryCsvRow(SwapIntent intent) {
  final isBuy = intent.side == SwapSide.buyArrr;
  final plan = intent.plan;
  final quoted = plan.feeAssessment;
  final settled = _settledFees(intent);
  final withdrawal = intent.isRecoveryWithdrawal;
  return [
    intent.id,
    intent.walletId,
    if (withdrawal) ...[
      '',
      'withdrawal',
    ] else ...[
      intent.pair.displayName,
      intent.side.name,
    ],
    if (intent.settlementStopped)
      'automaticSettlementStopped'
    else
      intent.status.name,
    intent.createdAt.toUtc().toIso8601String(),
    intent.updatedAt.toUtc().toIso8601String(),
    if (withdrawal) ...[
      intent.withdrawalAmount?.toString() ?? '',
      intent.withdrawalTicker,
      '',
      '',
    ] else ...[
      intent.requestedPayAmount.toString(),
      if (isBuy) intent.pair.relTicker else intent.pair.baseTicker,
      intent.expectedReceiveAmount.toString(),
      if (isBuy) intent.pair.baseTicker else intent.pair.relTicker,
    ],
    plan.referencePriceRelPerArrr.toString(),
    plan.marketArrrAmount.toString(),
    plan.marketRelAmount.toString(),
    plan.remainderArrrAmount.toString(),
    plan.remainderRelAmount.toString(),
    plan.appFeeArrrAmount.toString(),
    plan.totalTakerFeeArrrAmount.toString(),
    plan.estimatedKdfTakerFeeArrrAmount.toString(),
    plan.slippageCap.toString(),
    plan.realizedSlippage.toString(),
    intent.marketSwapUuid ?? '',
    intent.limitOrderUuid ?? '',
    intent.relDepositAddress ?? '',
    intent.destinationRelAddress ?? '',
    intent.arrReceivingAddress ?? '',
    intent.lastError ?? '',
    plan.accountingVersion.toString(),
    quoted?.payAsset.ticker ?? '',
    quoted?.appFee.amount.toString() ?? '',
    quoted?.protocolFee.amount.toString() ?? '',
    quoted?.totalServiceFee.amount.toString() ?? '',
    quoted?.networkFeeFor(SwapAsset.arrr).toString() ?? '',
    quoted?.networkFeeFor(SwapAsset.ltc).toString() ?? '',
    quoted?.networkFeeFor(SwapAsset.varrr).toString() ?? '',
    settled?.asset.ticker ?? '',
    settled?.app.toString() ?? '',
    settled?.protocol.toString() ?? '',
    intent.actualPayAmount?.toString() ?? '',
    intent.actualReceiveAmount?.toString() ?? '',
  ];
}

/// Export only accounting fields. Signed transaction bytes in the recovery
/// journal and raw RPC responses must never become part of a CSV export.
({SwapAsset asset, Decimal app, Decimal protocol})? _settledFees(
  SwapIntent intent,
) {
  SwapAsset? asset;
  var app = Decimal.zero;
  var protocol = Decimal.zero;
  var found = false;
  try {
    for (final entry in intent.journal.entries) {
      if (!entry.key.startsWith('fill-')) continue;
      if (entry.value is! Map) return null;
      final fill = Map<String, dynamic>.from(entry.value as Map);
      final rawFees = fill['fees'];
      if (rawFees is! Map) return null;
      final fee = SwapFeeAssessment.fromJson(
        Map<String, dynamic>.from(rawFees),
      );
      if (!fee.isCurrentPolicy || (asset != null && fee.payAsset != asset)) {
        return null;
      }
      asset = fee.payAsset;
      protocol += fee.protocolFee.amount;
      final child = entry.key.substring('fill-'.length);
      final payment = intent.journal['fee-$child'];
      if (fee.appFee.amount > Decimal.zero) {
        if (payment is! Map || payment['broadcast'] != true) return null;
        app += fee.appFee.amount;
      }
      found = true;
    }
  } catch (_) {
    // An incomplete receipt is unknown, never an invented zero paid fee.
    return null;
  }
  return found && asset != null
      ? (asset: asset, app: app, protocol: protocol)
      : null;
}

String _csvLine(List<String> values) {
  return values.map(_csvCell).join(',');
}

String _csvCell(String value) {
  // Pair names, RPC errors and user labels are untrusted spreadsheet input.
  // CSV quoting alone does not stop Excel/LibreOffice formula interpretation.
  final safeValue =
      (RegExp(r'^\s*[=+\-@]').hasMatch(value) ||
          value.startsWith('\t') ||
          value.startsWith('\r'))
      ? "'$value"
      : value;
  if (!safeValue.contains(',') &&
      !safeValue.contains('"') &&
      !safeValue.contains('\n') &&
      !safeValue.contains('\r')) {
    return safeValue;
  }
  return '"${safeValue.replaceAll('"', '""')}"';
}
