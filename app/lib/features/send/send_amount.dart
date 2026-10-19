/// Parses a non-negative ARRR amount without a floating-point conversion.
///
/// The entry field uses a decimal point, not grouping or scientific notation.
/// Extra trailing zeroes are harmless; fractional atomic units are rejected.
BigInt? parseArrrAmount(String raw) {
  final text = raw.trim();
  if (!RegExp(r'^(?:\d+(?:\.\d*)?|\.\d+)$').hasMatch(text)) return null;
  final parts = text.split('.');
  final whole = parts[0].isEmpty ? BigInt.zero : BigInt.parse(parts[0]);
  final fraction = parts.length == 1 ? '' : parts[1];
  if (fraction.length > 8 && RegExp('[1-9]').hasMatch(fraction.substring(8))) {
    return null;
  }
  final atomicFraction = fraction.padRight(8, '0').substring(0, 8);
  return whole * BigInt.from(100000000) + BigInt.parse(atomicFraction);
}

/// Formats authoritative atomic units without losing a recipient's last digit.
String formatArrrAmount(
  BigInt atomic, {
  bool groupThousands = true,
  bool includeTicker = true,
}) {
  final magnitude = atomic.abs();
  var whole = (magnitude ~/ BigInt.from(100000000)).toString();
  if (groupThousands) {
    whole = whole.replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');
  }
  final fraction = (magnitude % BigInt.from(100000000)).toString().padLeft(
    8,
    '0',
  );
  return '${atomic.isNegative ? '-' : ''}$whole.$fraction${includeTicker ? ' ARRR' : ''}';
}
