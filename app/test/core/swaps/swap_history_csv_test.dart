import 'package:decimal/decimal.dart';
import 'package:pirate_wallet/core/swaps/swap_history_csv.dart';
import 'package:pirate_wallet/core/swaps/swap_fee_policy.dart';
import 'package:pirate_wallet/core/swaps/swap_models.dart';
import 'package:test/test.dart';

void main() {
  test('a withdrawal exports its own asset and amount without a trade', () {
    final withdrawal =
        _intent(
          id: 'withdrawal',
          updatedAt: DateTime.utc(2026, 12, 10),
          status: SwapIntentStatus.completed,
          lastError: '',
        ).copyWith(
          journal: {
            'recoveryWithdrawal': true,
            'asset': 'LTC',
            SwapIntent.recoveryDeliveryKey: {
              'amount': '0.01',
              'txHex': 'private',
            },
          },
        );
    final csv = buildSwapHistoryCsv([withdrawal]);
    expect(csv, contains(',,withdrawal,completed,'));
    expect(csv, contains(',0.01,LTC,,,'));
    expect(csv, isNot(contains('private')));
  });

  test('exports swap history as newest-first CSV with escaped cells', () {
    final older = _intent(
      id: 'older',
      updatedAt: DateTime.utc(2026, 6, 5, 9),
      status: SwapIntentStatus.completed,
      lastError: '',
    );
    final newer = _intent(
      id: 'newer',
      updatedAt: DateTime.utc(2026, 6, 5, 12),
      status: SwapIntentStatus.failed,
      lastError: 'Failed, because "network" dropped',
    );

    final csv = buildSwapHistoryCsv([older, newer]);
    final lines = csv.trimRight().split('\n');

    expect(lines.first, startsWith('id,wallet_id,pair,side,status'));
    expect(lines[1], startsWith('newer,wallet-1,ARRR/LTC,buyArrr,failed'));
    expect(lines[2], startsWith('older,wallet-1,ARRR/LTC,buyArrr,completed'));
    expect(csv, contains('"Failed, because ""network"" dropped"'));
  });

  test(
    'exports fees in their own assets without exposing the recovery journal',
    () {
      final fee = const SwapFeePolicy().assessExecuted(
        payAsset: SwapAsset.ltc,
        executedPayAmount: Decimal.one,
        protocolFee: SwapFeeAmount(
          asset: SwapAsset.ltc,
          amount: Decimal.parse('0.001287'),
          kind: SwapFeeKind.protocol,
        ),
        networkFees: [
          SwapFeeAmount(
            asset: SwapAsset.arrr,
            amount: Decimal.parse('0.0001'),
            source: 'delivery',
          ),
        ],
      );
      final original = _intent(
        id: 'settled',
        updatedAt: DateTime.utc(2026, 10, 26),
        status: SwapIntentStatus.completed,
        lastError: '',
      );
      final plan = SwapPlan.fromJson({
        ...original.plan.toJson(),
        'accountingVersion': 2,
      }).withFeeAssessment(fee);
      final intent = original.copyWith(
        plan: plan,
        actualPayAmount: Decimal.one,
        actualReceiveAmount: Decimal.parse('99.9999'),
        journal: {
          'fill-child': {
            'fees': fee.toJson(),
            'pay': '1',
            'receive': '99.9999',
          },
          'fee-child': {
            'broadcast': true,
            'txHash': 'private-recovery-id',
            'raw': 'secret-signed-transaction-bytes',
          },
        },
      );
      final lines = buildSwapHistoryCsv([intent]).trim().split('\n');
      final headers = lines.first.split(',');
      final cells = lines.last.split(',');
      String field(String key) => cells[headers.indexOf(key)];
      expect(field('quoted_fee_asset'), 'LTC');
      expect(field('quoted_app_fee'), '0.003713');
      expect(field('quoted_protocol_fee'), '0.001287');
      expect(field('quoted_total_service_fee'), '0.005');
      expect(field('quoted_network_fees_arrr'), '0.0001');
      expect(field('quoted_network_fees_ltc'), '0');
      expect(field('settled_fee_asset'), 'LTC');
      expect(field('settled_app_fee_broadcast'), '0.003713');
      expect(field('settled_protocol_fee'), '0.001287');
      expect(field('actual_pay_amount'), '1');
      expect(field('actual_receive_amount'), '99.9999');
      expect(lines.last, isNot(contains('secret-signed')));
      expect(lines.last, isNot(contains('private-recovery-id')));
    },
  );

  test(
    'unknown fee receipts remain blank and spreadsheet formulas are inert',
    () {
      final intent = _intent(
        id: 'bad-error',
        updatedAt: DateTime.utc(2026, 10, 26),
        status: SwapIntentStatus.recoveryRequired,
        lastError: '=HYPERLINK("https://example.invalid")',
      );
      final csv = buildSwapHistoryCsv([intent]);
      expect(csv, contains("'=HYPERLINK"));
      final headers = csv.split('\n').first.split(',');
      final cells = csv.split('\n')[1].split(',');
      expect(cells[headers.indexOf('settled_fee_asset')], isEmpty);
    },
  );
}

SwapIntent _intent({
  required String id,
  required DateTime updatedAt,
  required SwapIntentStatus status,
  required String lastError,
}) {
  return SwapIntent(
    id: id,
    walletId: 'wallet-1',
    side: SwapSide.buyArrr,
    status: status,
    createdAt: updatedAt.subtract(const Duration(minutes: 5)),
    updatedAt: updatedAt,
    marketSwapUuid: 'swap-$id',
    lastError: lastError,
    plan: SwapPlan(
      side: SwapSide.buyArrr,
      referencePriceLtcPerArrr: Decimal.parse('0.01'),
      marketArrrAmount: Decimal.parse('100'),
      marketLtcAmount: Decimal.parse('1'),
      remainderLtcAmount: Decimal.zero,
      remainderArrrAmount: Decimal.zero,
      slippageCap: Decimal.parse('0.05'),
      realizedSlippage: Decimal.parse('0.01'),
      fills: const [],
      appFeeArrrAmount: Decimal.parse('0.37'),
      accountingVersion: 1,
    ),
  );
}
