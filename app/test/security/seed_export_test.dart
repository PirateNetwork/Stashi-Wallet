import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/core/ffi/generated/frb_generated.dart';
import 'package:pirate_wallet/core/ffi/generated/models.dart';
import 'package:pirate_wallet/core/providers/wallet_providers.dart';
import 'package:pirate_wallet/features/settings/export_seed_screen.dart';
import 'package:pirate_wallet/ui/molecules/seed_phrase_grid.dart';

const _walletId = 'fixture-wallet';
const _passphrase = 'disposable fixture passphrase';
final _fixtureWords = List.filled(12, 'fixture');

class _SeedExportApi extends Fake implements RustLibApi {
  final calls = <String>[];
  Completer<String>? pendingStart;

  @override
  Future<String> crateApiStartSeedExport({required String walletId}) async {
    expect(walletId, _walletId);
    calls.add('start');
    return await pendingStart?.future ?? 'Warning';
  }

  @override
  Future<String> crateApiAcknowledgeSeedWarning() async {
    calls.add('acknowledge');
    return 'Biometric';
  }

  @override
  Future<String> crateApiSkipSeedBiometric() async {
    calls.add('passphrase required');
    return 'Passphrase';
  }

  @override
  Future<void> crateApiCancelSeedExport() async {
    calls.add('cancel');
  }

  @override
  Future<List<String>> crateApiExportSeedWithPassphrase({
    required String walletId,
    required String passphrase,
    MnemonicLanguage? mnemonicLanguage,
  }) async {
    expect(walletId, _walletId);
    calls.add('export');
    if (passphrase != _passphrase) throw StateError('Incorrect passphrase');
    return _fixtureWords;
  }

  @override
  Future<List<KeyGroupInfo>> crateApiListKeyGroups({
    required String walletId,
  }) async => const [
    KeyGroupInfo(
      id: 1,
      label: 'Primary account',
      keyType: KeyTypeInfo.seed,
      spendable: true,
      hasSapling: true,
      hasIronwood: true,
      seedAccountIndex: 0,
      birthdayHeight: 1,
      createdAt: 0,
    ),
  ];

  @override
  Future<MnemonicInspection> crateApiInspectMnemonic({
    required String mnemonic,
  }) async => const MnemonicInspection(
    isValid: true,
    detectedLanguage: MnemonicLanguage.english,
    ambiguousLanguages: [],
    wordCount: 12,
  );
}

Future<void> _tap(WidgetTester tester, String label) async {
  final button = find.text(label);
  await tester.ensureVisible(button);
  await tester.tap(button);
  await tester.pumpAndSettle();
}

Future<void> _open(
  WidgetTester tester, {
  Future<List<KeyGroupInfo>> Function()? inventory,
}) async {
  const biometrics = MethodChannel('plugins.flutter.io/local_auth');
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(biometrics, (_) async => false);
  addTearDown(() => messenger.setMockMethodCallHandler(biometrics, null));

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        if (inventory != null)
          walletKeyGroupsProvider.overrideWith((ref, id) => inventory()),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => const ExportSeedScreen(
                    walletId: _walletId,
                    walletName: 'Fixture wallet',
                  ),
                ),
              ),
              child: const Text('Open export'),
            ),
          ),
        ),
      ),
    ),
  );
  await _tap(tester, 'Open export');
}

void main() {
  late _SeedExportApi api;

  setUp(() {
    api = _SeedExportApi();
    RustLib.initMock(api: api);
  });
  tearDown(RustLib.dispose);

  testWidgets('a failed key lookup still explains the limits of seed backup', (
    tester,
  ) async {
    await _open(tester, inventory: () async => throw StateError('unavailable'));
    expect(
      find.textContaining(
        'Separately imported spending keys are not backed up',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('This wallet also holds'), findsNothing);
    expect(api.calls, isEmpty);
    await _tap(tester, 'Cancel and go back');
  });

  testWidgets('seed backup identifies known imported spending keys', (
    tester,
  ) async {
    await _open(
      tester,
      inventory: () async => [
        ...await api.crateApiListKeyGroups(walletId: _walletId),
        const KeyGroupInfo(
          id: 2,
          label: 'Imported',
          keyType: KeyTypeInfo.importedSpending,
          spendable: true,
          hasSapling: true,
          hasIronwood: false,
          birthdayHeight: 1,
          createdAt: 0,
        ),
      ],
    );
    expect(find.textContaining('This wallet also holds'), findsOneWidget);
    await _tap(tester, 'Cancel and go back');
  });

  testWidgets('the warning can be cancelled without opening a seed export', (
    tester,
  ) async {
    await _open(tester);
    expect(find.text('Never share your phrase'), findsOneWidget);
    expect(find.byType(SeedPhraseGrid), findsNothing);
    expect(api.calls, isEmpty);

    await _tap(tester, 'Cancel and go back');
    expect(find.text('Open export'), findsOneWidget);
    expect(api.calls, isEmpty);
  });

  testWidgets('leaving while the native export opens cancels the session', (
    tester,
  ) async {
    final pendingStart = Completer<String>();
    api.pendingStart = pendingStart;
    await _open(tester);
    final continueButton = find.text('Continue to recovery phrase');
    await tester.ensureVisible(continueButton);
    await tester.tap(continueButton);
    await tester.pump();
    expect(api.calls, ['start']);

    await tester.pumpWidget(const SizedBox.shrink());
    pendingStart.complete('Warning');
    await tester.pumpAndSettle();

    expect(api.calls, ['start', 'cancel']);
  });

  testWidgets('a rejected passphrase leaves the phrase hidden', (tester) async {
    await _open(tester);
    await _tap(tester, 'Continue to recovery phrase');
    expect(find.text('Confirm with biometrics'), findsOneWidget);
    await _tap(tester, 'Use passphrase instead');

    await tester.enterText(find.byType(TextField), 'incorrect');
    await _tap(tester, 'Reveal recovery phrase');
    expect(find.textContaining('Failed to verify passphrase'), findsOneWidget);
    expect(find.byType(SeedPhraseGrid), findsNothing);
    expect(api.calls, [
      'start',
      'acknowledge',
      'passphrase required',
      'export',
    ]);

    await _tap(tester, 'Cancel');
    expect(find.text('Open export'), findsOneWidget);
    expect(api.calls.last, 'cancel');
  });

  testWidgets('an accepted passphrase reveals only the returned phrase', (
    tester,
  ) async {
    await _open(tester);
    await _tap(tester, 'Continue to recovery phrase');
    await _tap(tester, 'Use passphrase instead');

    await tester.enterText(find.byType(TextField), _passphrase);
    await _tap(tester, 'Reveal recovery phrase');
    final grid = tester.widget<SeedPhraseGrid>(find.byType(SeedPhraseGrid));
    expect(grid.words, _fixtureWords);
    expect(find.byType(TextField), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    expect(api.calls.last, 'cancel');
  });
}
