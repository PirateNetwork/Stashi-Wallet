import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/core/swaps/swap_models.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/features/swap/widgets/swap_receiving_address.dart';
import 'package:pirate_wallet/ui/atoms/p_input.dart';

void main() {
  for (final asset in [SwapAsset.ltc, SwapAsset.varrr]) {
    testWidgets(
      '${asset.ticker} defaults to swap balance and allows a custom address',
      (tester) async {
        var useDefault = true;
        var address = '';
        await tester.pumpWidget(
          MaterialApp(
            theme: PTheme.dark(),
            home: Scaffold(
              body: StatefulBuilder(
                builder: (context, setState) => SwapReceivingAddress(
                  asset: asset,
                  useSwapBalance: useDefault,
                  address: address,
                  onUseSwapBalanceChanged: (value) =>
                      setState(() => useDefault = value),
                  onAddressChanged: (value) => setState(() => address = value),
                ),
              ),
            ),
          ),
        );
        expect(find.byType(PInput), findsNothing);
        await tester.tap(find.text('Swap balance'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Another wallet'));
        await tester.pumpAndSettle();
        expect(useDefault, isFalse);
        expect(find.byType(PInput), findsOneWidget);
        await tester.enterText(find.byType(TextField), 'custom-address');
        expect(address, 'custom-address');
        await tester.tap(find.text('Another wallet'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Swap balance'));
        await tester.pumpAndSettle();
        expect(useDefault, isTrue);
        expect(find.byType(PInput), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
