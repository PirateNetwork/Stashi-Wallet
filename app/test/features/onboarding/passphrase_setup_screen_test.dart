import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/features/onboarding/onboarding_flow.dart';
import 'package:pirate_wallet/features/onboarding/screens/passphrase_setup_screen.dart';
import 'package:pirate_wallet/ui/atoms/p_button.dart';

import '../../support/tooltip_finder.dart';

Future<void> _pumpSetup(
  WidgetTester tester, {
  Size size = const Size(1180, 760),
  double textScale = 1,
  double keyboardHeight = 0,
  OnboardingMode mode = OnboardingMode.create,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.view.viewInsets = FakeViewPadding(bottom: keyboardHeight);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetViewInsets);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        onboardingControllerProvider.overrideWith(() => _Onboarding(mode)),
      ],
      child: MaterialApp(
        theme: PTheme.dark(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: const PassphraseSetupScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

class _Onboarding extends OnboardingController {
  _Onboarding(this.mode);
  final OnboardingMode mode;

  @override
  OnboardingState build() => OnboardingState(mode: mode);
}

PButton _continueButton(WidgetTester tester) => tester.widget<PButton>(
  find.byWidgetPredicate(
    (widget) => widget is PButton && widget.text == 'Continue',
  ),
);

void main() {
  testWidgets('confirmation passphrase blocks paste actions', (tester) async {
    await _pumpSetup(tester);

    final fields = tester
        .widgetList<TextField>(find.byType(TextField))
        .toList();
    expect(fields, hasLength(2));
    expect(fields.first.enableInteractiveSelection, isTrue);
    expect(fields.last.enableInteractiveSelection, isFalse);
  });

  testWidgets('setup distinguishes device access from wallet recovery', (
    tester,
  ) async {
    await _pumpSetup(tester);
    expect(
      find.textContaining('It is separate from your recovery phrase.'),
      findsOneWidget,
    );
    expect(_continueButton(tester).onPressed, isNull);
    expect(find.text('Passphrase guidance'), findsOneWidget);
    expect(find.textContaining('Aim for at least 16 characters'), findsNothing);
    await tester.tap(find.text('Passphrase guidance'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<AnimatedRotation>(
            find.byKey(const Key('passphrase-guidance-chevron')),
          )
          .turns,
      0.5,
    );
    expect(
      find.textContaining('Aim for at least 16 characters'),
      findsOneWidget,
    );
    await tester.tap(find.text('Passphrase guidance'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<AnimatedRotation>(
            find.byKey(const Key('passphrase-guidance-chevron')),
          )
          .turns,
      0,
    );
  });

  testWidgets('view-only setup refers to the viewing key, not a seed', (
    tester,
  ) async {
    await _pumpSetup(tester, mode: OnboardingMode.watchOnly);
    expect(
      find.textContaining('It is separate from your viewing key.'),
      findsOneWidget,
    );
    expect(find.textContaining('recovery phrase'), findsNothing);
  });

  testWidgets('matching and non-palindrome policy still gates continuation', (
    tester,
  ) async {
    await _pumpSetup(tester);
    final first = find.byType(TextField).first;
    final confirm = find.byType(TextField).last;
    await tester.enterText(first, 'abcdefgh1234');
    await tester.enterText(confirm, 'abcdefgh1234');
    await tester.pumpAndSettle();
    expect(_continueButton(tester).onPressed, isNotNull);

    // Strength is advice, never an extra policy distinct from the native core.
    await tester.enterText(first, 'Abcdefgh1234');
    await tester.enterText(confirm, 'Abcdefgh1234');
    await tester.pumpAndSettle();
    expect(_continueButton(tester).onPressed, isNotNull);

    await tester.enterText(confirm, 'Abcdefgh1235');
    await tester.pumpAndSettle();
    expect(_continueButton(tester).onPressed, isNull);
    expect(find.text('Passphrases do not match'), findsOneWidget);

    for (final palindrome in ['Abc123!!321cbA', 'Ab1!😀!1bA']) {
      await tester.enterText(first, palindrome);
      await tester.enterText(confirm, palindrome);
      await tester.pumpAndSettle();
      expect(_continueButton(tester).onPressed, isNull);
      expect(
        find.text('Choose a passphrase that does not read the same backwards.'),
        findsOneWidget,
      );
    }
  });

  testWidgets('revealing either passphrase keeps keyboard privacy enabled', (
    tester,
  ) async {
    await _pumpSetup(tester);
    for (var index = 0; index < 2; index++) {
      await tester.tap(findMaterialTooltip('Show passphrase').first);
      await tester.pumpAndSettle();
    }
    for (final field in tester.widgetList<TextField>(find.byType(TextField))) {
      expect(field.obscureText, isFalse);
      expect(field.enableIMEPersonalizedLearning, isFalse);
      expect(field.autocorrect, isFalse);
      expect(field.enableSuggestions, isFalse);
    }
  });

  testWidgets('native minimum rejects short mixed ASCII before saving', (
    tester,
  ) async {
    await _pumpSetup(tester);
    await tester.enterText(find.byType(TextField).first, 'Abcd123!');
    await tester.enterText(find.byType(TextField).last, 'Abcd123!');
    await tester.pumpAndSettle();
    expect(find.text('Good'), findsOneWidget);
    expect(_continueButton(tester).onPressed, isNull);
    expect(
      find.text('Make it longer to meet the minimum length.'),
      findsOneWidget,
    );
  });

  testWidgets('minimum length uses the same UTF-8 byte boundary as Rust', (
    tester,
  ) async {
    await _pumpSetup(tester);
    for (final entry in {
      'Ab1!xééé': false, // Eight UTF-16 units, eleven UTF-8 bytes.
      'Ab1!éééé': true, // Eight UTF-16 units, twelve UTF-8 bytes.
    }.entries) {
      await tester.enterText(find.byType(TextField).first, entry.key);
      await tester.enterText(find.byType(TextField).last, entry.key);
      await tester.pumpAndSettle();
      expect(find.text('Good'), findsOneWidget);
      expect(_continueButton(tester).onPressed != null, entry.value);
    }
  });

  testWidgets('native-valid lowercase and Unicode choices are accepted', (
    tester,
  ) async {
    await _pumpSetup(tester);
    for (final passphrase in [
      'abcdefghijkl',
      '😀😃😄', // Three scalar values, twelve UTF-8 bytes.
      '海洋星空', // Four scalar values, twelve UTF-8 bytes.
      '  passphrase  ',
    ]) {
      await tester.enterText(find.byType(TextField).first, passphrase);
      await tester.enterText(find.byType(TextField).last, passphrase);
      await tester.pumpAndSettle();
      expect(_continueButton(tester).onPressed, isNotNull);
      expect(
        find.text(
          'Minimum requirements met. A longer, unpredictable passphrase is safer.',
        ),
        findsOneWidget,
      );
    }
  });

  testWidgets(
    'Continue stays reachable on narrow enlarged text with keyboard',
    (tester) async {
      await _pumpSetup(
        tester,
        size: const Size(320, 844),
        textScale: 1.6,
        keyboardHeight: 260,
      );
      final continueFinder = find.text('Continue');
      expect(continueFinder.hitTestable(), findsOneWidget);
      expect(tester.getBottomLeft(continueFinder).dy, lessThanOrEqualTo(584));
      await tester.ensureVisible(find.byType(TextField).last);
      await tester.pumpAndSettle();
      expect(continueFinder.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
