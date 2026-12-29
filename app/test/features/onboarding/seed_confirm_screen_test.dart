import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/core/ffi/generated/models.dart';
import 'package:pirate_wallet/core/providers/wallet_providers.dart';
import 'package:pirate_wallet/features/onboarding/onboarding_flow.dart';
import 'package:pirate_wallet/features/onboarding/screens/seed_confirm_screen.dart';

class _ProvisioningApi extends Fake implements WalletProvisioningApi {
  final pending = Completer<String>();
  final attempts = <String>[];

  @override
  Future<String> restoreWallet({
    required String name,
    required String mnemonic,
    int? birthday,
    MnemonicLanguage? mnemonicLanguage,
  }) {
    attempts.add(mnemonic);
    return pending.future;
  }
}

void main() {
  testWidgets('keyboard confirmation submits the displayed phrase only once', (
    tester,
  ) async {
    final api = _ProvisioningApi();
    final container = ProviderContainer.test(
      overrides: [
        walletsProvider.overrideWith((ref) async => const []),
        walletProvisioningApiProvider.overrideWithValue(api),
      ],
    );
    // Repeated fixture words keep the test independent of challenge positions.
    const word = '的';
    final phrase = List.filled(24, word).join(' ');
    container.read(onboardingControllerProvider.notifier)
      ..setMode(OnboardingMode.create)
      ..setMnemonic(
        phrase,
        mnemonicLanguage: MnemonicLanguage.chineseSimplified,
      )
      ..setBirthdayHeight(3500000);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: SeedConfirmScreen()),
      ),
    );
    await tester.pumpAndSettle();
    final fields = find.byType(TextField);
    expect(fields, findsNWidgets(4));
    for (var i = 1; i < 4; i++) {
      await tester.enterText(fields.at(i), word);
    }
    final submit = tester.widget<TextField>(fields.last).onSubmitted!;
    submit(word);
    submit(word);
    expect(api.attempts, [phrase]);

    api.pending.completeError(StateError('database or disk is full'));
    await tester.pumpAndSettle();
    expect(find.textContaining('run out of storage'), findsOneWidget);
    expect(find.textContaining('database or disk'), findsNothing);
  });
}
