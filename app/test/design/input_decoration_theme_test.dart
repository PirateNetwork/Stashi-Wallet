import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/design/input_decorations.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/design/themes/onyx_palette.dart';

void main() {
  test('dark floating labels reflect their current field state', () {
    final style = PTheme.dark().inputDecorationTheme.floatingLabelStyle;

    expect(_resolve(style, const {}).color, onyxDarkPalette.textSecondary);
    expect(
      _resolve(style, const {WidgetState.focused}).color,
      onyxDarkPalette.focusRing,
    );
    expect(
      _resolve(style, const {WidgetState.disabled}).color,
      onyxDarkPalette.textDisabled,
    );
    expect(
      _resolve(style, const {WidgetState.error}).color,
      onyxDarkPalette.error,
    );
  });

  test('light floating labels reflect their current field state', () {
    final style = PTheme.light().inputDecorationTheme.floatingLabelStyle;

    expect(_resolve(style, const {}).color, onyxLightPalette.textSecondary);
    expect(
      _resolve(style, const {WidgetState.focused}).color,
      onyxLightPalette.focusRing,
    );
    expect(
      _resolve(style, const {WidgetState.disabled}).color,
      onyxLightPalette.textDisabled,
    );
    expect(
      _resolve(style, const {WidgetState.error}).color,
      onyxLightPalette.error,
    );
  });

  testWidgets('elevated dropdowns preserve inherited field geometry', (
    tester,
  ) async {
    late InputDecorationThemeData dropdownTheme;
    final theme = PTheme.dark();

    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Builder(
          builder: (context) {
            dropdownTheme = PInputDecorations.elevatedDropdown(context);
            return const SizedBox();
          },
        ),
      ),
    );

    final inherited = theme.inputDecorationTheme;
    expect(dropdownTheme.fillColor, onyxDarkPalette.backgroundElevated);
    expect(dropdownTheme.contentPadding, inherited.contentPadding);
    expect(dropdownTheme.enabledBorder, inherited.enabledBorder);
    expect(dropdownTheme.focusedBorder, inherited.focusedBorder);
    expect(
      _resolve(dropdownTheme.floatingLabelStyle, const {}).color,
      onyxDarkPalette.textSecondary,
    );
    expect(
      _resolve(dropdownTheme.floatingLabelStyle, const {
        WidgetState.focused,
      }).color,
      onyxDarkPalette.focusRing,
    );
  });
}

TextStyle _resolve(TextStyle? style, Set<WidgetState> states) {
  expect(style, isA<WidgetStateTextStyle>());
  return (style! as WidgetStateTextStyle).resolve(states);
}
