import 'package:decimal/decimal.dart';
import 'package:rational/rational.dart';

/// Read KDF's canonical MmNumber without rounding a matching boundary.
/// Its decimal rendering may be an approximation of the supplied fraction.
Rational? kdfExactNumber(Object? value) {
  if (value is Map) {
    final fraction = value['fraction'];
    if (fraction is Map) return kdfExactNumber(fraction);
    final numerator = value['numer'] ?? value['numerator'];
    final denominator = value['denom'] ?? value['denominator'];
    if (numerator != null || denominator != null) {
      final n = BigInt.tryParse(numerator.toString());
      final d = BigInt.tryParse(denominator.toString());
      if (n == null || d == null || d <= BigInt.zero) return null;
      return Rational(n, d);
    }
    return kdfExactNumber(value['decimal'] ?? value['amount']);
  }
  if (value is! String && value is! int && value is! Decimal) return null;
  return Decimal.tryParse(value.toString())?.toRational();
}

Map<String, String> kdfFraction(Rational value) => {
  'numer': value.numerator.toString(),
  'denom': value.denominator.toString(),
};

/// KDF's UTXO and shielded HTLC builders multiply by 10^decimals and truncate
/// to an unsigned integer (sat_from_big_decimal). Matching amounts themselves
/// remain exact fractions and must not be truncated before order matching.
Decimal kdfAtomicAmount(Rational value, {int decimals = 8}) {
  if (value < Rational.zero) {
    throw ArgumentError.value(value, 'value', 'Amount must be nonnegative.');
  }
  final scale = BigInt.from(10).pow(decimals);
  final atoms = value.numerator * scale ~/ value.denominator;
  return (Decimal.fromBigInt(atoms) / Decimal.fromBigInt(scale)).toDecimal();
}
