import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/design/tokens/colors.dart';
import 'package:pirate_wallet/features/swap/widgets/swap_market_colors.dart';

double _contrast(Color first, Color second) {
  final a = first.computeLuminance();
  final b = second.computeLuminance();
  return (math.max(a, b) + 0.05) / (math.min(a, b) + 0.05);
}

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('market colors remain readable in ${brightness.name}', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: brightness == Brightness.dark ? PTheme.dark() : PTheme.light(),
          home: Builder(
            builder: (context) {
              final market = SwapMarketColors.of(context);
              final wallet = AppColors.of(context);
              for (final direction in [market.buy, market.sell]) {
                expect(
                  _contrast(direction, wallet.backgroundSurface),
                  greaterThanOrEqualTo(4.5),
                );
                expect(
                  _contrast(direction, market.chartBackground),
                  greaterThanOrEqualTo(3),
                );
                expect(
                  _contrast(direction, market.actionForeground),
                  greaterThanOrEqualTo(4.5),
                );
              }
              expect(market.buy, isNot(wallet.success));
              expect(market.sell, isNot(wallet.error));
              return const SizedBox.shrink();
            },
          ),
        ),
      );
    });
  }
}
