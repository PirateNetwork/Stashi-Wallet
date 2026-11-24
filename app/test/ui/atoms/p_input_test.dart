import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/ui/atoms/p_input.dart';

void main() {
  testWidgets('shortening a controlled value keeps the selection in range', (
    tester,
  ) async {
    Widget field(String value) => MaterialApp(
      home: Scaffold(body: PInput(value: value)),
    );

    await tester.pumpWidget(field('351.2516'));
    final input = find.byType(TextField);
    await tester.showKeyboard(input);
    final controller = tester.widget<TextField>(input).controller!;
    controller.selection = const TextSelection(baseOffset: 1, extentOffset: 8);
    final edits = <TextEditingValue>[];
    controller.addListener(() => edits.add(controller.value));

    await tester.pumpWidget(field('27'));

    expect(tester.takeException(), isNull);
    expect(controller.text, '27');
    expect(controller.selection, const TextSelection.collapsed(offset: 2));
    expect(edits, [controller.value]);
  });

  testWidgets('revealed sensitive input never enables keyboard learning', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: PInput(sensitive: true, obscureText: false)),
      ),
    );
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.obscureText, isFalse);
    expect(field.autocorrect, isFalse);
    expect(field.enableSuggestions, isFalse);
    expect(field.enableIMEPersonalizedLearning, isFalse);
    expect(field.smartDashesType, SmartDashesType.disabled);
    expect(field.smartQuotesType, SmartQuotesType.disabled);
  });

  testWidgets('visible label is attached to text field semantics', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: PInput(label: 'Enter your passphrase', obscureText: true),
        ),
      ),
    );

    expect(find.bySemanticsLabel('Enter your passphrase'), findsOneWidget);
    semantics.dispose();
  });
}
