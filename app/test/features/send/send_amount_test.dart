import 'package:flutter_test/flutter_test.dart';
import 'package:pirate_wallet/features/send/send_amount.dart';

void main() {
  test('ARRR decimal entry preserves all atomic units without doubles', () {
    final examples = {
      '0': '0',
      '0.00000001': '1',
      '.00000001': '1',
      ' 12.12345678 ': '1212345678',
      '12.12345678000': '1212345678',
      '100000000.00000001': '10000000000000001',
      '200000000.00000000': '20000000000000000',
      '01.': '100000000',
    };
    for (final entry in examples.entries) {
      expect(
        parseArrrAmount(entry.key),
        BigInt.parse(entry.value),
        reason: entry.key,
      );
    }
  });

  test('unrepresentable and non-decimal payment amounts are rejected', () {
    for (final value in [
      '',
      '.',
      '-1',
      '-0.00000001',
      '+1',
      'NaN',
      'Infinity',
      '1e-8',
      '1E2',
      '1,25',
      '1,000.00',
      '0.000000001',
      '10.123456789',
      '100000000.000000011',
    ]) {
      expect(parseArrrAmount(value), isNull, reason: value);
    }
  });

  test('exact formatting keeps a large payment last digit and grouping', () {
    final atomic = BigInt.parse('10000000000000001');
    expect(formatArrrAmount(atomic), '100,000,000.00000001 ARRR');
    final input = formatArrrAmount(
      atomic,
      groupThousands: false,
      includeTicker: false,
    );
    expect(input, '100000000.00000001');
    expect(parseArrrAmount(input), atomic);
    expect(formatArrrAmount(BigInt.one), '0.00000001 ARRR');
    expect(formatArrrAmount(-BigInt.one), '-0.00000001 ARRR');
  });
}
