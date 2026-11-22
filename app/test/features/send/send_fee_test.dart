import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/features/send/send_fee.dart';
import 'package:pirate_wallet/features/send/send_fee_selector.dart';

void main() {
  test('custom zero survives recipient changes and backend fee refresh', () {
    var state = const SendFeeState().applySelection(
      const SendFeeSelection(
        preset: FeePreset.custom,
        feeArrrtoshis: 0,
        customFeeArrrtoshis: 0,
      ),
    );
    state = state.withFeeInfo(
      defaultFeeArrrtoshis: 10000,
      baseMinFeeArrrtoshis: 10000,
      minFeeArrrtoshis: 0,
      maxFeeArrrtoshis: 1000000,
    );
    for (final recipients in [1, 3, 1]) {
      state = state.recalculate(recipientCount: recipients);
      expect(state.selectedFeeArrrtoshis, 0);
      expect(state.customFeeArrrtoshis, 0);
      expect(state.preset, FeePreset.custom);
    }
  });

  test('default and preset fees retain their recommended floors', () {
    final single = const SendFeeState().recalculate(recipientCount: 1);
    expect(single.selectedFeeArrrtoshis, 10000);
    expect(single.feeForPreset(FeePreset.low), 10000);
    expect(single.feeForPreset(FeePreset.high), 20000);
    final multiple = single.recalculate(recipientCount: 3);
    expect(multiple.selectedFeeArrrtoshis, 20000);
    expect(multiple.feeForPreset(FeePreset.low), 20000);
    expect(multiple.feeForPreset(FeePreset.high), 40000);
  });

  test(
    'manual fee parsing preserves atomic units and rejects invalid input',
    () {
      expect(parseFeeArrrtoshis('0'), 0);
      expect(parseFeeArrrtoshis('0.00000001'), 1);
      expect(parseFeeArrrtoshis('.00000001'), 1);
      expect(parseFeeArrrtoshis('0.00009999'), 9999);
      expect(parseFeeArrrtoshis(' 0.01 '), 1000000);
      for (final input in [
        '',
        '.',
        '-1',
        'NaN',
        'Infinity',
        '1e-8',
        '0.000000001',
      ]) {
        expect(parseFeeArrrtoshis(input), isNull, reason: input);
      }
    },
  );

  testWidgets('fee sheet applies a manually entered zero fee', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 1200);
    addTearDown(tester.view.reset);
    SendFeeSelection? selected;
    await tester.pumpWidget(
      MaterialApp(
        theme: PTheme.dark(),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                selected = await showSendFeeSelectorSheet(
                  context: context,
                  feeState: const SendFeeState(),
                );
              },
              child: const Text('Edit fee'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Edit fee'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '0');
    await tester.pump();
    expect(find.text('0.00000000 ARRR'), findsOneWidget);
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    expect(selected?.preset, FeePreset.custom);
    expect(selected?.feeArrrtoshis, 0);
    expect(selected?.customFeeArrrtoshis, 0);
    expect(tester.takeException(), isNull);
  });
}
