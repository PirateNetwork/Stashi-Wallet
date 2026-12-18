import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:decimal/decimal.dart';
import 'package:pirate_wallet/core/swaps/swap_fee_policy.dart';
import 'package:pirate_wallet/core/swaps/swap_models.dart';
import 'package:test/test.dart';

Map<String, dynamic> _fee(
  String asset,
  String amount, {
  bool fromVolume = false,
}) => {'coin': asset, 'amount': amount, 'paid_from_trading_vol': fromVolume};

Map<String, dynamic> _preimage({
  String pay = 'LTC',
  String protocol = '0.001287001287001287',
  String base = '0.0001',
  String rel = '0.00002',
  String feeSend = '0.00001',
  bool baseFromVolume = true,
}) => {
  'result': {
    'taker_fee': _fee(pay, protocol),
    'base_coin_fee': _fee('ARRR', base, fromVolume: baseFromVolume),
    'rel_coin_fee': _fee(pay == 'ARRR' ? 'LTC' : pay, rel),
    'fee_to_send_taker_fee': _fee(pay, feeSend),
    'total_fees': [_fee(pay, '12345')],
  },
};

void main() {
  const policy = SwapFeePolicy();

  for (final asset in [SwapAsset.ltc, SwapAsset.varrr]) {
    test(
      '${asset.ticker} buy combines exact protocol fee with the remainder',
      () {
        final assessment = policy.assessTaker(
          payAsset: asset,
          executedPayAmount: Decimal.one,
          preimage: _preimage(pay: asset.ticker),
          pair: asset == SwapAsset.ltc ? SwapPair.arrrLtc : SwapPair.arrrVarrr,
        );
        expect(assessment.protocolFee.amount, Decimal.parse('0.001287'));
        expect(assessment.appFee.amount, Decimal.parse('0.003713'));
        expect(assessment.totalServiceFee.amount, Decimal.parse('0.005'));
        expect(assessment.requiredPayAmount, Decimal.parse('1.00503'));
        expect(
          assessment.receiveDeduction(SwapAsset.arrr),
          Decimal.parse('0.0001'),
        );
        expect(assessment.isCurrentPolicy, isTrue);
        expect(assessment.appFeeRecipient, asset.appFeeRecipient);
      },
    );
  }

  test('sell assesses the fee against traded ARRR, not received LTC', () {
    final terms = policy.assessTaker(
      payAsset: SwapAsset.arrr,
      executedPayAmount: Decimal.fromInt(100),
      preimage: _preimage(
        pay: 'ARRR',
        protocol: '0.128700128700',
        baseFromVolume: false,
      ),
      pair: SwapPair.arrrLtc,
    );
    expect(terms.protocolFee.amount, Decimal.parse('0.12870012'));
    expect(terms.appFee.amount, Decimal.parse('0.37129988'));
    expect(terms.totalServiceFee.amount, Decimal.parse('0.5'));
    expect(terms.requiredPayAmount, Decimal.parse('100.50011'));
    expect(
      terms.additionalBalanceRequired(SwapAsset.ltc),
      Decimal.parse('0.00002'),
    );
  });

  test('minimum protocol fee above the cap is refused, not silently added', () {
    expect(
      () => policy.assessTaker(
        payAsset: SwapAsset.ltc,
        executedPayAmount: Decimal.parse('0.001'),
        preimage: _preimage(protocol: '0.0001'),
      ),
      throwsA(isA<SwapFeePolicyException>()),
    );
  });

  test('a new taker must leave a transferable service fee', () {
    SwapFeeAssessment quote(String protocol) => policy.assessTaker(
      payAsset: SwapAsset.ltc,
      executedPayAmount: Decimal.one,
      preimage: _preimage(protocol: protocol),
    );
    expect(() => quote('0.005'), throwsA(isA<UncollectibleTakerFee>()));
    expect(() => quote('0.00494541'), throwsA(isA<UncollectibleTakerFee>()));
    expect(quote('0.00494540').appFee.amount, Decimal.parse('0.00005460'));
  });

  test('previously executed zero-share fills still reconcile', () {
    final terms = policy.assessExecuted(
      payAsset: SwapAsset.ltc,
      executedPayAmount: Decimal.one,
      protocolFee: SwapFeeAmount(
        asset: SwapAsset.ltc,
        kind: SwapFeeKind.protocol,
        amount: Decimal.parse('0.005'),
      ),
      networkFees: const [],
    );
    expect(terms.appFee.amount, Decimal.zero);
    expect(terms.totalServiceFee.amount, Decimal.parse('0.005'));
  });

  test(
    'actual partial fill is charged only on successful executed principal',
    () {
      final terms = policy.assessExecuted(
        payAsset: SwapAsset.ltc,
        executedPayAmount: Decimal.parse('0.4'),
        protocolFee: SwapFeeAmount(
          asset: SwapAsset.ltc,
          amount: Decimal.parse('0.0005148'),
          kind: SwapFeeKind.protocol,
        ),
        networkFees: const [],
      );
      expect(terms.totalServiceFee.amount, Decimal.parse('0.002'));
      expect(terms.appFee.amount, Decimal.parse('0.0014852'));
    },
  );

  test('maker quotes have no service fee but retain blockchain reserves', () {
    final makerPreimage = _preimage();
    (makerPreimage['result'] as Map<String, dynamic>)
      ..remove('taker_fee')
      ..remove('fee_to_send_taker_fee');
    final terms = policy.assessMaker(
      payAsset: SwapAsset.ltc,
      executedPayAmount: Decimal.one,
      preimage: makerPreimage,
      pair: SwapPair.arrrLtc,
    );
    expect(terms.isMaker, isTrue);
    expect(terms.appFee.amount, Decimal.zero);
    expect(terms.protocolFee.amount, Decimal.zero);
    expect(terms.requiredPayAmount, Decimal.parse('1.00002'));
    expect(terms.isCurrentPolicy, isTrue);
  });

  test(
    'a maker response containing a nonzero taker fee is not labelled free',
    () {
      expect(
        () => policy.assessMaker(
          payAsset: SwapAsset.ltc,
          executedPayAmount: Decimal.one,
          preimage: _preimage(),
        ),
        throwsA(isA<SwapFeePolicyException>()),
      );
    },
  );

  test('unknown, missing and floating point fee estimates fail closed', () {
    final validResult = _preimage()['result'] as Map<String, dynamic>;
    for (final malformed in <Map<String, dynamic>>[
      {},
      {'result': <String, dynamic>{}},
      {'error': 'unfunded', 'result': validResult},
      {
        'result': {...validResult, 'taker_fee': _fee('BTC', '0.001')},
      },
      {
        'result': {
          ...validResult,
          'taker_fee': {
            'coin': 'LTC',
            'amount': 0.001,
            'paid_from_trading_vol': false,
          },
        },
      },
      {
        'result': {...validResult, 'taker_fee': _fee('LTC', '-0.001')},
      },
      {
        'result': {
          ...validResult,
          'taker_fee': _fee('LTC', '0.001', fromVolume: true),
        },
      },
    ]) {
      expect(
        () => policy.assessTaker(
          payAsset: SwapAsset.ltc,
          executedPayAmount: Decimal.one,
          preimage: malformed,
        ),
        throwsA(isA<SwapFeePolicyException>()),
      );
    }
  });

  test(
    'fractions are quantized with integer arithmetic at one-unit boundaries',
    () {
      final data = _preimage();
      final result = data['result'] as Map<String, dynamic>;
      result['taker_fee'] = {
        ..._fee('LTC', '0.001287001287'),
        'amount_fraction': {'numer': '1', 'denom': '777'},
      };
      result['fee_to_send_taker_fee'] = {
        ..._fee('LTC', '0.000000010001'),
        'amount_fraction': {'numer': '10001', 'denom': '1000000000000'},
      };
      final terms = policy.assessTaker(
        payAsset: SwapAsset.ltc,
        executedPayAmount: Decimal.one,
        preimage: data,
      );
      expect(terms.protocolFee.amount, Decimal.parse('0.001287'));
      expect(terms.networkFees.last.amount, Decimal.parse('0.00000002'));
      expect(
        terms.appFee.amount + terms.protocolFee.amount,
        terms.totalServiceFee.amount,
      );
    },
  );

  test('service cap rounds down and never exceeds 0.5 percent', () {
    final terms = policy.assessExecuted(
      payAsset: SwapAsset.ltc,
      executedPayAmount: Decimal.parse('1.00000001'),
      protocolFee: SwapFeeAmount(
        asset: SwapAsset.ltc,
        amount: Decimal.parse('0.001287'),
        kind: SwapFeeKind.protocol,
      ),
      networkFees: const [],
    );
    expect(terms.totalServiceFee.amount, Decimal.parse('0.005'));
    expect(
      terms.totalServiceFee.amount <=
          terms.executedPayAmount * totalTakerFeeRate,
      isTrue,
    );
  });

  test('durable fee terms retain asset, recipient and precision', () {
    final terms = policy.assessTaker(
      payAsset: SwapAsset.varrr,
      executedPayAmount: Decimal.one,
      preimage: _preimage(pay: 'vARRR'),
    );
    final restored = SwapFeeAssessment.fromJson(terms.toJson());
    expect(restored.toJson(), terms.toJson());
    expect(restored.isCurrentPolicy, isTrue);
    final altered = SwapFeeAssessment.fromJson({
      ...terms.toJson(),
      'appFeeRecipient': appTakerFeeRecipientLtcAddress,
    });
    expect(altered.isCurrentPolicy, isFalse);
  });

  test(
    'hardcoded transparent fee addresses have valid checksums and prefixes',
    () {
      expect(_base58Payload(appTakerFeeRecipientLtcAddress).first, 48);
      expect(_base58Payload(appTakerFeeRecipientVarrrAddress).first, 60);
      expect(
        appTakerFeeRecipientArrrAddress,
        'zs14sk0j58tl0pp3geamszpyc376em6uuvrezhsr2zuxmnefryx6nptjwl7rydtr9rdn73e6da36gv',
      );
    },
  );
}

List<int> _base58Payload(String address) {
  const alphabet = '123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz';
  var value = BigInt.zero;
  for (final char in address.split('')) {
    final digit = alphabet.indexOf(char);
    expect(digit, greaterThanOrEqualTo(0));
    value = value * BigInt.from(58) + BigInt.from(digit);
  }
  final bytes = <int>[];
  while (value > BigInt.zero) {
    bytes.insert(0, (value & BigInt.from(255)).toInt());
    value >>= 8;
  }
  for (final char in address.split('')) {
    if (char != '1') break;
    bytes.insert(0, 0);
  }
  expect(bytes.length, 25);
  final payload = bytes.sublist(0, bytes.length - 4);
  final expected = sha256
      .convert(sha256.convert(Uint8List.fromList(payload)).bytes)
      .bytes
      .sublist(0, 4);
  expect(bytes.sublist(bytes.length - 4), expected);
  return payload;
}
