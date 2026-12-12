import 'package:flutter/gestures.dart';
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
  testWidgets('hover and long press explain recovery without acting', (
    tester,
  ) async {
    final actions = <String>[];
    await tester.pumpWidget(
      _app(
        SwapProgressView(
          stage: SwapProgressStage.failed,
          intentStatus: SwapIntentStatus.refundPending,
          message: 'Network fees may apply.',
          isError: true,
          backLabel: 'Back to Swap',
          onDone: () => actions.add('back'),
          onRetry: () => actions.add('check'),
          onRecoverFunds: () => actions.add('review'),
          onCancelUnfilled: () => actions.add('cancel'),
        ),
        1,
      ),
    );
    await tester.pumpAndSettle();
    final review = find.text('Review recovery');
    await tester.ensureVisible(review);
    await tester.longPress(review);
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.textContaining('Nothing is sent yet.'), findsOneWidget);
    expect(actions, isEmpty);
    await tester.pump(const Duration(seconds: 5));
    final check = find.byTooltip(
      'Check for updates and continue previously approved transfers.',
    );
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(check));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('previously approved transfers'),
      findsOneWidget,
    );
    await mouse.removePointer();
    await tester.pumpAndSettle();
    expect(actions, isEmpty);
    for (final button in [
      review,
      check,
      find.byTooltip('More actions'),
      find.text('Cancel unfilled order'),
      find.byTooltip('More actions'),
      find.text('Back to Swap'),
    ]) {
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
    }
    expect(actions, ['review', 'check', 'cancel', 'back']);
  });

  testWidgets(
    'a pending status check prevents competing recovery actions at large text sizes',
    (tester) async {
      tester.view.physicalSize = const Size(320, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        _app(
          SwapProgressView(
            stage: SwapProgressStage.failed,
            intentStatus: SwapIntentStatus.refundPending,
            message: 'Network fees may apply.',
            isError: true,
            isCheckingRecovery: true,
            onDone: () {},
            onRetry: () => fail('Duplicate check'),
            onRecoverFunds: () => fail('Review while checking'),
            onCancelUnfilled: () => fail('Cancellation while checking'),
          ),
          2,
        ),
      );
      await tester.pump();
      for (final button in [
        find.text('Review recovery'),
        find.byTooltip('Checking status'),
        find.byTooltip('More actions'),
      ]) {
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pump(const Duration(milliseconds: 400));
      }
      final cancel = find.ancestor(
        of: find.text('Cancel unfilled order'),
        matching: find.bySubtype<PopupMenuItem<Object>>(),
      );
      expect(tester.widget<PopupMenuItem<Object>>(cancel).enabled, isFalse);
      expect(tester.takeException(), isNull);
    },
  );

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
