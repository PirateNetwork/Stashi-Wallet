import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/ui/molecules/viewing_key_fields.dart';

void main() {
  group('detectViewingKeyPrefix', () {
    test(
      'distinguishes empty, unrecognized, Sapling, and Ironwood prefixes',
      () {
        expect(detectViewingKeyPrefix(''), ViewingKeyInputMatch.empty);
        expect(detectViewingKeyPrefix('   '), ViewingKeyInputMatch.empty);

        expect(
          detectViewingKeyPrefix('abc'),
          ViewingKeyInputMatch.unrecognized,
        );
        expect(
          detectViewingKeyPrefix('zxview'),
          ViewingKeyInputMatch.unrecognized,
        );
        expect(
          detectViewingKeyPrefix('pirate-extended-viewing-key'),
          ViewingKeyInputMatch.unrecognized,
        );

        expect(
          detectViewingKeyPrefix('zxviews1sample'),
          ViewingKeyInputMatch.saplingPrefix,
        );
        expect(
          detectViewingKeyPrefix('zxviewtestsapling1sample'),
          ViewingKeyInputMatch.saplingPrefix,
        );
        expect(
          detectViewingKeyPrefix('zxviewregtestsapling1sample'),
          ViewingKeyInputMatch.saplingPrefix,
        );

        expect(
          detectViewingKeyPrefix('pirate-extended-viewing-key1sample'),
          ViewingKeyInputMatch.ironwoodPrefix,
        );
        expect(
          detectViewingKeyPrefix('pirate-test-extended-viewing-key1sample'),
          ViewingKeyInputMatch.ironwoodPrefix,
        );
        expect(
          detectViewingKeyPrefix('pirate-regtest-extended-viewing-key1sample'),
          ViewingKeyInputMatch.ironwoodPrefix,
        );
      },
    );
  });

  testWidgets('one field detects the pool and clears the previous pool', (
    tester,
  ) async {
    final sapling = TextEditingController();
    final ironwood = TextEditingController();
    addTearDown(sapling.dispose);
    addTearDown(ironwood.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ViewingKeyFields(
            saplingController: sapling,
            ironwoodController: ironwood,
          ),
        ),
      ),
    );
    final field = find.byType(TextField);
    expect(field, findsOneWidget);

    await tester.enterText(field, 'zxviews1sample');
    await tester.pump();
    expect(sapling.text, 'zxviews1sample');
    expect(ironwood.text, isEmpty);
    expect(
      find.text(
        'Sapling viewing key prefix recognized. Full validation runs on import.',
      ),
      findsOneWidget,
    );

    await tester.enterText(field, 'pirate-extended-viewing-key1sample');
    await tester.pump();
    expect(sapling.text, isEmpty);
    expect(ironwood.text, 'pirate-extended-viewing-key1sample');
    expect(
      find.text(
        'Ironwood viewing key prefix recognized. Full validation runs on import.',
      ),
      findsOneWidget,
    );

    await tester.enterText(field, '');
    await tester.pump();
    expect(sapling.text, isEmpty);
    expect(ironwood.text, isEmpty);
    expect(
      find.text(
        'Sapling starts with zxviews1… · Ironwood starts with pirate-extended-viewing-key1…',
      ),
      findsOneWidget,
    );
  });

  testWidgets(
    'unrecognized or incomplete input shows neutral helper text instead of falsely reporting Sapling',
    (tester) async {
      final sapling = TextEditingController();
      final ironwood = TextEditingController();
      addTearDown(sapling.dispose);
      addTearDown(ironwood.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ViewingKeyFields(
              saplingController: sapling,
              ironwoodController: ironwood,
            ),
          ),
        ),
      );
      final field = find.byType(TextField);

      for (final invalid in ['z', 'zxview', 'random-text-123', 'pirate1addr']) {
        await tester.enterText(field, invalid);
        await tester.pump();
        // Raw input is preserved for authoritative native validation on submit.
        expect(sapling.text, invalid);
        expect(ironwood.text, isEmpty);
        expect(find.textContaining('Detected:'), findsNothing);
        expect(find.textContaining('prefix recognized'), findsNothing);
        expect(find.textContaining('Validated'), findsNothing);
        expect(
          find.text(
            'Enter a complete Sapling (zxviews1…) or Ironwood (pirate-extended-viewing-key1…) viewing key. Format is verified on import.',
          ),
          findsOneWidget,
        );
      }
    },
  );
}
