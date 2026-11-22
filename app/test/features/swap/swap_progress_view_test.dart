import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/core/swaps/swap_models.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/features/swap/widgets/swap_progress_view.dart';

Widget _app(Widget child, double scale) => MaterialApp(
  theme: PTheme.dark(),
  home: Scaffold(
    body: MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(scale)),
      child: SingleChildScrollView(
        child: Padding(padding: const EdgeInsets.all(16), child: child),
      ),
    ),
  ),
);

void main() {
  testWidgets('engine completion alone does not claim delivery completed', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        SwapProgressView(
          stage: SwapProgressStage.complete,
          intentStatus: SwapIntentStatus.settling,
          message: 'Waiting for delivery confirmation.',
          isError: false,
          onDone: () {},
        ),
        1,
      ),
    );
    await tester.pump();
    expect(find.text('Swap complete'), findsNothing);
    expect(find.text('Swap in progress'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final scale in [1.0, 1.6, 2.0]) {
    for (final outcome in [
      (status: SwapIntentStatus.refundPending, title: 'Refund pending'),
      (status: SwapIntentStatus.refunded, title: 'Swap refunded'),
      (
        status: SwapIntentStatus.recoveryRequired,
        title: 'Funds need attention',
      ),
    ]) {
      testWidgets('${outcome.status.name} remains readable at scale $scale', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(320, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          _app(
            SwapProgressView(
              stage: SwapProgressStage.failed,
              intentStatus: outcome.status,
              message:
                  'Your swap is saved. Check the confirmed on-chain outcome.',
              isError: true,
              onDone: () {},
              onRetry: () {},
              transactionIds: {'Delivery': List.filled(64, 'a').join()},
            ),
            scale,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text(outcome.title), findsOneWidget);
        expect(find.text('Swap complete'), findsNothing);
        expect(find.text('Send deposit'), findsNothing);
        expect(
          find.text('Check recovery'),
          outcome.status == SwapIntentStatus.refunded
              ? findsNothing
              : findsOneWidget,
        );
        final receipts = find.text('Transaction receipts');
        await tester.ensureVisible(receipts);
        await tester.tap(receipts);
        await tester.pumpAndSettle();
        expect(find.text(List.filled(64, 'a').join()), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  }
}
