import 'package:decimal/decimal.dart';

import '../../../core/swaps/swap_amount_utils.dart';

final _scales = [
  (Decimal.fromInt(1000000000), Decimal.fromInt(1000000000), 'B'),
  (Decimal.fromInt(1000000), Decimal.fromInt(1000000), 'M'),
  (Decimal.fromInt(10000), Decimal.fromInt(1000), 'K'),
];
final _hundredth = Decimal.parse('0.01');
final _tenThousandth = Decimal.parse('0.0001');

/// Display-only truncation keeps book rows compact; selection and hover
/// statistics always use the unmodified decimal amounts.
String swapBookQuantity(Decimal value) {
  for (final (threshold, divisor, suffix) in _scales) {
    if (value >= threshold) {
      final scaled = (value / divisor).toDecimal();
      return '${formatSwapAmount(scaled, fractionDigits: 2)}$suffix';
    }
  }
  final precision = value >= Decimal.one
      ? 2
      : value >= _hundredth
      ? 4
      : value >= _tenThousandth
      ? 6
      : 8;
  final shown = formatSwapAmount(
    value.floor(scale: precision),
    fractionDigits: precision,
  );
  return value > Decimal.zero && Decimal.parse(shown) == Decimal.zero
      ? '<0.00000001'
      : shown;
}
