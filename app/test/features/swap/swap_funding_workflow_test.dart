import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/features/swap/widgets/swap_deposit_panel.dart';

void main() {
  for (final scale in [1.0, 1.6, 2.0]) {
    testWidgets(
      'funding explains consent and keeps every action at scale $scale',
      (tester) async {
        tester.view.physicalSize = const Size(320, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        var checked = 0;
        var continued = 0;
        var cancelled = 0;
        const address = 'LckspuMTMDyT7sRnNefKEtiT3rXoy4RLY3';
        await tester.pumpWidget(
          MaterialApp(
            theme: PTheme.dark(),
            home: Scaffold(
              body: MediaQuery(
                data: MediaQueryData(textScaler: TextScaler.linear(scale)),
                child: SingleChildScrollView(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: SwapDepositPanel(
                      ltcAmount: '0.25131',
                      assetTicker: 'LTC',
                      depositAddress: address,
                      depositExpiresAt: DateTime.now().toUtc().add(
                        const Duration(hours: 1),
                      ),
                      progressMessage: 'Waiting for a confirmed deposit.',
                      isExecuting: false,
                      depositDetected: false,
                      onContinue: () => continued++,
                      onCancel: () => cancelled++,
                      onExpired: () {},
                      onRecheck: () => checked++,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Add LTC'), findsOneWidget);
        expect(find.textContaining('No trade starts yet.'), findsOneWidget);
        expect(
          find.textContaining('Deposits remain yours after it closes.'),
          findsOneWidget,
        );
        expect(find.textContaining('Funding session'), findsNothing);
        expect(find.byType(QrImageView), findsOneWidget);
        expect(find.text(address), findsOneWidget);

        for (final label in [
          'Check now',
          'Check for deposit',
          'Cancel funding request',
        ]) {
          final action = find.text(label);
          await tester.ensureVisible(action);
          await tester.tap(action);
          await tester.pump();
        }
        expect(checked, 1);
        expect(continued, 1);
        expect(cancelled, 1);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}
