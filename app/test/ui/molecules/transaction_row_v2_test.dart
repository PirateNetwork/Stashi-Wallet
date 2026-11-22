import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/ui/molecules/transaction_row_v2.dart';

Widget _testApp({
  required double width,
  required double textScale,
  String amountText = '+77999.9997 ARRR',
  String? addressLabel,
  bool isExpired = false,
  bool compactHistory = false,
  bool amountHidden = false,
  bool groupedByDay = false,
  DateTime? timestamp,
  VoidCallback? onTap,
}) {
  return MaterialApp(
    theme: PTheme.dark(),
    home: MediaQuery(
      data: MediaQueryData(
        size: Size(width, 800),
        textScaler: TextScaler.linear(textScale),
      ),
      child: Scaffold(
        body: Align(
          alignment: Alignment.topCenter,
          child: SizedBox(
            width: width,
            child: TransactionRowV2(
              isReceived: true,
              isConfirmed: true,
              isExpired: isExpired,
              compactHistory: compactHistory,
              amountHidden: amountHidden,
              groupedByDay: groupedByDay,
              amountText: amountText,
              timestamp:
                  timestamp ?? DateTime.now().subtract(const Duration(days: 3)),
              memo: 'Thank you',
              addressLabel: addressLabel,
              onTap: onTap,
            ),
          ),
        ),
      ),
    ),
  );
}

void _expectVerticalHierarchy(WidgetTester tester) {
  final direction = tester.getRect(find.byKey(TransactionRowV2.directionKey));
  final amount = tester.getRect(find.byKey(TransactionRowV2.amountKey));
  final metadata = tester.getRect(find.byKey(TransactionRowV2.metadataKey));
  final row = tester.getRect(find.byType(TransactionRowV2));

  expect(amount.top, greaterThanOrEqualTo(direction.bottom));
  expect(metadata.top, greaterThanOrEqualTo(amount.bottom));
  expect(amount.left, greaterThanOrEqualTo(row.left));
  expect(amount.right, lessThanOrEqualTo(row.right));
  expect(metadata.right, lessThanOrEqualTo(row.right));
}

void main() {
  setUpAll(() async {
    await (FontLoader(
      'Inter',
    )..addFont(rootBundle.load('assets/fonts/Inter/Inter.ttf'))).load();
  });

  testWidgets('standalone older history shows the date rather than midnight', (
    tester,
  ) async {
    final date = DateTime(2026, 8, 30);
    await tester.pumpWidget(
      _testApp(width: 390, textScale: 1, compactHistory: true, timestamp: date),
    );
    final context = tester.element(find.byType(TransactionRowV2));
    final localizations = MaterialLocalizations.of(context);
    expect(find.text(localizations.formatShortDate(date)), findsOneWidget);
    expect(
      find.text(
        localizations.formatTimeOfDay(const TimeOfDay(hour: 0, minute: 0)),
      ),
      findsNothing,
    );
  });

  for (final scale in [1.0, 1.6, 2.0]) {
    testWidgets('compact history preserves long values at scale $scale', (
      tester,
    ) async {
      await tester.pumpWidget(
        _testApp(
          width: 320,
          textScale: scale,
          compactHistory: true,
          amountText: '+123456789.12345678 ARRR',
          addressLabel: 'Primary shielded savings account',
        ),
      );
      final row = tester.getRect(find.byType(TransactionRowV2));
      final amount = tester.getRect(find.byKey(TransactionRowV2.amountKey));
      expect(amount.left, greaterThanOrEqualTo(row.left));
      expect(amount.right, lessThanOrEqualTo(row.right));
      expect(find.text('+123456789.12345678 ARRR'), findsOneWidget);
      final status = tester.renderObject<RenderParagraph>(
        find.text('Confirmed'),
      );
      final boxes = status.getBoxesForSelection(
        const TextSelection(baseOffset: 0, extentOffset: 9),
      );
      expect(boxes.map((box) => box.top).toSet(), hasLength(1));
      expect(tester.takeException(), isNull);
    });
  }

  for (final compact in [false, true]) {
    testWidgets('mask removes the actual amount from compact=$compact', (
      tester,
    ) async {
      await tester.pumpWidget(
        _testApp(
          width: 320,
          textScale: 1,
          compactHistory: compact,
          amountHidden: true,
        ),
      );
      expect(find.text('+77999.9997 ARRR'), findsNothing);
      expect(find.text('•••• ARRR'), findsOneWidget);
      final summary = tester.widget<Semantics>(
        find.byKey(TransactionRowV2.semanticsKey),
      );
      expect(summary.properties.label, contains('•••• ARRR'));
      expect(summary.properties.label, isNot(contains('77999')));
      expect(tester.takeException(), isNull);
    });
  }

  for (final scale in [1.6, 2.0]) {
    testWidgets(
      'enlarged compact history gives money the full width at scale $scale',
      (tester) async {
        var taps = 0;
        const exactAmount = '+1.23456789 ARRR';
        // Home's 320px surface has outer and card gutters. Test the actual
        // remaining row width, rather than an unrealistically edge-to-edge row.
        await tester.pumpWidget(
          _testApp(
            width: 236,
            textScale: scale,
            compactHistory: true,
            amountText: exactAmount,
            onTap: () => taps++,
          ),
        );
        _expectVerticalHierarchy(tester);
        final row = tester.getRect(find.byType(TransactionRowV2));
        final moneySurface = tester.getRect(
          find.byKey(TransactionRowV2.amountSurfaceKey),
        );
        final heading = tester.getRect(
          find.byKey(TransactionRowV2.directionKey),
        );
        final icon = tester.getRect(
          find.byKey(TransactionRowV2.directionIconKey),
        );
        expect(moneySurface.width, closeTo(row.width - 8, 0.01));
        expect(moneySurface.left, closeTo(row.left + 4, 0.01));
        expect(moneySurface.left, lessThan(heading.left));
        expect(icon.center.dy, closeTo(heading.center.dy, 0.01));
        final metadata = tester.getRect(
          find.byKey(TransactionRowV2.metadataKey),
        );
        expect(metadata.left, moneySurface.left);

        final amount = tester.renderObject<RenderParagraph>(
          find.byKey(TransactionRowV2.amountKey),
        );
        final amountStyle = tester
            .widget<Text>(find.byKey(TransactionRowV2.amountKey))
            .style!;
        final paintedFontSize =
            amount.textScaler.scale(amountStyle.fontSize!) *
            amount.getTransformTo(null).getMaxScaleOnAxis();
        final direction = tester.renderObject<RenderParagraph>(
          find.byKey(TransactionRowV2.directionKey),
        );
        final directionStyle = tester
            .widget<Text>(find.byKey(TransactionRowV2.directionKey))
            .style!;
        final directionFontSize = direction.textScaler.scale(
          directionStyle.fontSize!,
        );
        expect(paintedFontSize, greaterThanOrEqualTo(directionFontSize));
        expect(paintedFontSize, greaterThanOrEqualTo(22));
        final glyphs = amount
            .getBoxesForSelection(
              TextSelection(
                baseOffset: 0,
                extentOffset: exactAmount.length,
              ),
            )
            .map((box) => box.toRect())
            .reduce((a, b) => a.expandToInclude(b));
        final paintedBounds = MatrixUtils.transformRect(
          amount.getTransformTo(null),
          glyphs,
        );
        expect(paintedBounds.left, greaterThanOrEqualTo(moneySurface.left));
        expect(
          paintedBounds.right,
          lessThanOrEqualTo(moneySurface.right + .01),
        );
        expect(amount.didExceedMaxLines, isFalse);
        expect(find.text(exactAmount), findsOneWidget);
        expect(direction.getTransformTo(null).getMaxScaleOnAxis(), 1);
        final summary = tester.widget<Semantics>(
          find.byKey(TransactionRowV2.semanticsKey),
        );
        expect(summary.properties.label, contains(exactAmount));
        await tester.tapAt(moneySurface.center);
        expect(taps, 1);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('enlarged transaction layout keeps every long amount digit', (
    tester,
  ) async {
    const exactAmount = '+123456789.12345678 ARRR';
    await tester.pumpWidget(
      _testApp(
        width: 236,
        textScale: 2,
        compactHistory: true,
        amountText: exactAmount,
        addressLabel: 'Primary shielded savings account',
        isExpired: true,
      ),
    );
    _expectVerticalHierarchy(tester);
    final amount = tester.renderObject<RenderParagraph>(
      find.byKey(TransactionRowV2.amountKey),
    );
    expect(amount.text.toPlainText(), exactAmount);
    expect(amount.didExceedMaxLines, isFalse);
    final glyphs = amount
        .getBoxesForSelection(
          TextSelection(baseOffset: 0, extentOffset: exactAmount.length),
        )
        .map((box) => box.toRect())
        .reduce((a, b) => a.expandToInclude(b));
    final paintedBounds = MatrixUtils.transformRect(
      amount.getTransformTo(null),
      glyphs,
    );
    final surface = tester.getRect(
      find.byKey(TransactionRowV2.amountSurfaceKey),
    );
    expect(paintedBounds.left, greaterThanOrEqualTo(surface.left));
    expect(paintedBounds.right, lessThanOrEqualTo(surface.right + .01));
    final summary = tester.widget<Semantics>(
      find.byKey(TransactionRowV2.semanticsKey),
    );
    expect(summary.properties.label, contains(exactAmount));
    expect(summary.properties.label, contains('Expired'));
    expect(summary.properties.label, contains('Has memo'));
    expect(find.text('Expired'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('stacks long amounts below transaction identity on phones', (
    tester,
  ) async {
    await tester.pumpWidget(
      _testApp(
        width: 320,
        textScale: 1,
        addressLabel: 'Primary shielded savings account',
      ),
    );

    _expectVerticalHierarchy(tester);
    expect(find.text('+77999.9997 ARRR'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('preserves the mobile hierarchy at large text scales', (
    tester,
  ) async {
    await tester.pumpWidget(
      _testApp(
        width: 320,
        textScale: 2,
        amountText: '+123456789.1234 ARRR',
        addressLabel: 'Long localized account label',
      ),
    );

    _expectVerticalHierarchy(tester);
    expect(find.text('+123456789.1234 ARRR'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('keeps amount and metadata in separate columns when wide', (
    tester,
  ) async {
    await tester.pumpWidget(_testApp(width: 760, textScale: 1));

    final direction = tester.getRect(find.byKey(TransactionRowV2.directionKey));
    final metadata = tester.getRect(find.byKey(TransactionRowV2.metadataKey));
    final amount = tester.getRect(find.byKey(TransactionRowV2.amountKey));

    expect(direction.overlaps(amount), isFalse);
    expect(metadata.overlaps(amount), isFalse);
    expect(amount.left, greaterThan(direction.left));
    expect(tester.takeException(), isNull);
  });

  testWidgets('announces one actionable transaction summary', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      _testApp(width: 320, textScale: 1, onTap: () => taps += 1),
    );

    final summary = find.byKey(TransactionRowV2.semanticsKey);
    expect(summary, findsOneWidget);
    final semantics = tester.widget<Semantics>(summary);
    expect(
      semantics.properties.label,
      matches(RegExp(r'Received, \+77999\.9997 ARRR, Confirmed, .*Has memo')),
    );
    expect(semantics.container, isTrue);
    expect(semantics.excludeSemantics, isTrue);
    expect(semantics.properties.button, isTrue);
    expect(semantics.properties.onTap, isNotNull);

    semantics.properties.onTap!();
    expect(taps, 1);
  });

  testWidgets('announces an expired transaction as expired', (tester) async {
    await tester.pumpWidget(
      _testApp(width: 320, textScale: 1, isExpired: true),
    );

    expect(find.text('Expired'), findsOneWidget);
    final semantics = tester.widget<Semantics>(
      find.byKey(TransactionRowV2.semanticsKey),
    );
    expect(semantics.properties.label, contains('Expired'));
    expect(semantics.properties.label, isNot(contains('Confirmed')));
    expect(tester.takeException(), isNull);
  });
}
