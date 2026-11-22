import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/ui/molecules/privacy_status_chip.dart';

import '../../support/tooltip_finder.dart';

void main() {
  testWidgets('quiet connected dot has a named 44-pixel interactive target', (
    tester,
  ) async {
    var taps = 0;
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        theme: PTheme.dark(),
        home: Scaffold(
          body: Center(
            child: PrivacyStatusChip(
              status: PrivacyStatus.private,
              dotOnly: true,
              onTap: () => taps++,
            ),
          ),
        ),
      ),
    );
    final target = find.byType(InkWell);
    expect(tester.getSize(target), const Size(44, 44));
    expect(find.text('Connected - Secure'), findsNothing);
    expect(findMaterialTooltip('Connected - Secure'), findsOneWidget);
    expect(find.bySemanticsLabel('Connected - Secure'), findsOneWidget);
    final data = tester
        .getSemantics(find.bySemanticsLabel('Connected - Secure'))
        .getSemanticsData();
    expect(data.hasFlag(ui.SemanticsFlag.isButton), isTrue);
    expect(data.hasAction(ui.SemanticsAction.tap), isTrue);
    final slot = tester.widget<Container>(
      find.descendant(of: target, matching: find.byType(Container)).first,
    );
    expect(
      slot.decoration,
      isNull,
      reason: 'The secure indicator stays a quiet dot, not a pill.',
    );
    final rect = tester.getRect(target);
    await tester.tapAt(rect.topLeft + const Offset(2, 2));
    expect(
      taps,
      1,
      reason: 'The target includes space around the eight-pixel dot.',
    );
    semantics.dispose();
  });

  testWidgets('connection action retains keyboard activation', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: PTheme.dark(),
        home: Scaffold(
          body: Center(
            child: PrivacyStatusChip(
              status: PrivacyStatus.private,
              dotOnly: true,
              onTap: () => taps++,
            ),
          ),
        ),
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(taps, 1);
  });

  for (final sample in [
    (PrivacyStatus.limited, 'Connected - Limited'),
    (PrivacyStatus.connecting, 'Connecting'),
    (PrivacyStatus.offline, 'Offline'),
  ]) {
    testWidgets('${sample.$2} remains visible and named', (tester) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(
        MaterialApp(
          theme: PTheme.light(),
          home: Scaffold(
            body: Center(
              child: PrivacyStatusChip(
                status: sample.$1,
                compact: true,
                onTap: () {},
              ),
            ),
          ),
        ),
      );
      expect(find.text(sample.$2), findsOneWidget);
      expect(find.bySemanticsLabel(sample.$2), findsOneWidget);
      expect(
        tester.getSize(find.byType(InkWell)).height,
        greaterThanOrEqualTo(44),
      );
      expect(tester.takeException(), isNull);
      semantics.dispose();
    });
  }

  testWidgets('non-interactive status still has one accessible name', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        theme: PTheme.dark(),
        home: const Scaffold(
          body: Center(
            child: PrivacyStatusChip(
              status: PrivacyStatus.private,
              dotOnly: true,
            ),
          ),
        ),
      ),
    );
    final data = tester
        .getSemantics(find.bySemanticsLabel('Connected - Secure'))
        .getSemanticsData();
    expect(data.hasFlag(ui.SemanticsFlag.isButton), isFalse);
    expect(data.hasAction(ui.SemanticsAction.tap), isFalse);
    semantics.dispose();
  });
}
