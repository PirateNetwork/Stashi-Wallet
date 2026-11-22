import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/ui/molecules/transaction_row_v2.dart';

import '../../support/tooltip_finder.dart';

void main() {
  testWidgets('activity never reveals a memo in text or accessibility labels', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TransactionRowV2(
            isReceived: true,
            isConfirmed: true,
            amountText: '+1 ARRR',
            timestamp: DateTime(2026, 9, 1),
            memo: 'private-memo-fixture',
            compactHistory: true,
          ),
        ),
      ),
    );
    expect(find.textContaining('private-memo-fixture'), findsNothing);
    expect(find.bySemanticsLabel(RegExp('private-memo-fixture')), findsNothing);
    expect(find.text('Has memo'), findsNothing);
    // The presence of a memo remains discoverable without displaying or
    // announcing the memo content itself.
    expect(findMaterialTooltip('Has memo'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Has memo')), findsOneWidget);
    expect(find.text('Confirmed'), findsOneWidget);
    semantics.dispose();
  });
}
