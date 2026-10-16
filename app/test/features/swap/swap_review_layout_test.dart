import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirate_wallet/core/swaps/swap_models.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/features/swap/widgets/swap_review_sheet.dart';

void main() {
  for (final scale in [1.0, 1.6, 2.0]) {
    testWidgets(
      'swap review preserves complete values at narrow scale $scale',
      (tester) async {
        tester.view.physicalSize = const Size(320, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(
            theme: PTheme.dark(),
            home: Scaffold(
              body: MediaQuery(
                data: MediaQueryData(textScaler: TextScaler.linear(scale)),
                child: const SingleChildScrollView(
                  child: Padding(
                    padding: EdgeInsets.all(16),
                    child: SwapReviewSheet(
                      side: SwapSide.sellArrr,
                      pair: SwapPair.arrrLtc,
                      payAmount: '123456.12345678',
                      receiveAmount: '1234.12345678',
                      rateLabel: '1 ARRR ≈ 0.123456 LTC',
                      feeLabel: '0.00010000 ARRR network fee',
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('123456.12345678 ARRR'), findsOneWidget);
        expect(find.text('1234.12345678 LTC'), findsOneWidget);
        expect(find.text('0.00010000 ARRR network fee'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
