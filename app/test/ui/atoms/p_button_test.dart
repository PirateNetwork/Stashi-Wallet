import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/design/tokens/spacing.dart';
import 'package:pirate_wallet/design/tokens/colors.dart';
import 'package:pirate_wallet/ui/atoms/p_button.dart';

void main() {
  testWidgets('loading indicator is spaced from its label', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: PTheme.dark(),
        home: Scaffold(
          body: Center(
            child: PButton(
              text: 'Saving...',
              onPressed: () => taps++,
              loading: true,
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));

    final indicator = tester.getRect(find.byType(CircularProgressIndicator));
    final label = tester.getRect(find.text('Saving...'));
    expect(label.left - indicator.right, PSpacing.iconTextGap);
    final surface = tester.widget<AnimatedContainer>(
      find.descendant(
        of: find.byType(PButton),
        matching: find.byType(AnimatedContainer),
      ),
    );
    expect((surface.decoration! as BoxDecoration).gradient, isNull);
    expect(
      (surface.decoration! as BoxDecoration).color,
      AppColors.gradientAStart,
    );
    expect(
      tester
          .widget<CircularProgressIndicator>(
            find.byType(CircularProgressIndicator),
          )
          .color,
      AppColors.textOnAccent,
    );
    await tester.tap(find.text('Saving...'));
    expect(taps, 0);
  });

  testWidgets('circular icon button keeps a clipped square surface', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: PIconButton(
              icon: const Icon(Icons.arrow_back),
              onPressed: () {},
              shape: PIconButtonShape.circle,
            ),
          ),
        ),
      ),
    );

    final surfaceFinder = find.descendant(
      of: find.byType(PIconButton),
      matching: find.byType(AnimatedContainer),
    );
    final surface = tester.widget<AnimatedContainer>(surfaceFinder);
    final decoration = surface.decoration! as BoxDecoration;

    expect(tester.getSize(surfaceFinder), const Size.square(48));
    expect(surface.clipBehavior, Clip.antiAlias);
    expect(decoration.shape, BoxShape.circle);
    expect(decoration.borderRadius, isNull);
  });

  testWidgets('compact icon button fits a desktop utility bar', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: PIconButton(
              icon: const Icon(Icons.settings_outlined),
              onPressed: () {},
              size: PIconButtonSize.compact,
            ),
          ),
        ),
      ),
    );

    final surfaceFinder = find.descendant(
      of: find.byType(PIconButton),
      matching: find.byType(AnimatedContainer),
    );

    expect(tester.getSize(surfaceFinder), const Size.square(36));
    expect(
      tester.widget<IconButton>(find.byType(IconButton)).iconSize,
      PSpacing.iconSM,
    );
  });

  testWidgets('icon button exposes its tooltip as an accessible label', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PIconButton(
            icon: const Icon(Icons.light_mode_outlined),
            onPressed: () {},
            tooltip: 'Switch to light mode',
          ),
        ),
      ),
    );

    expect(find.bySemanticsLabel('Switch to light mode'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('labelled icon button exposes one actionable semantic control', (
    tester,
  ) async {
    var activations = 0;
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PIconButton(
            icon: const Icon(Icons.visibility_outlined),
            onPressed: () => activations++,
            tooltip: 'Hide balance',
          ),
        ),
      ),
    );
    final target = find.bySemanticsLabel('Hide balance');
    expect(target, findsOneWidget);
    final node = tester.getSemantics(target);
    expect(node.hasFlag(ui.SemanticsFlag.isButton), isTrue);
    expect(node.getSemanticsData().hasAction(ui.SemanticsAction.tap), isTrue);
    tester.binding.pipelineOwner.semanticsOwner!.performAction(
      node.id,
      ui.SemanticsAction.tap,
    );
    await tester.pump();
    expect(activations, 1);
    semantics.dispose();
  });

  testWidgets('disabled icon button has no semantic tap action', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: PIconButton(
            icon: Icon(Icons.visibility_outlined),
            onPressed: null,
            tooltip: 'Hide balance',
          ),
        ),
      ),
    );
    final data = tester
        .getSemantics(find.bySemanticsLabel('Hide balance'))
        .getSemanticsData();
    expect(data.hasAction(ui.SemanticsAction.tap), isFalse);
    expect(data.hasFlag(ui.SemanticsFlag.isEnabled), isFalse);
    semantics.dispose();
  });
}
