import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/core/ffi/generated/frb_generated.dart';
import 'package:pirate_wallet/core/providers/wallet_providers.dart';
import 'package:pirate_wallet/core/security/transaction_authorization.dart';
import 'package:pirate_wallet/features/settings/providers/preferences_providers.dart';

import '../../support/restored_wallet_api.dart';

class _NoBiometrics extends BiometricsPreferenceNotifier {
  @override
  bool build() => false;

  @override
  Future<bool> readPersistedValue() async => false;
}

class _PassphraseApi extends RestoredWalletApi {
  _PassphraseApi(this.expected);

  final String expected;
  final verified = <String>[];

  @override
  Future<bool> crateApiVerifyAppPassphrase({required String passphrase}) async {
    verified.add(passphrase);
    return passphrase == expected;
  }
}

void main() {
  for (final credential in ['  passphrase é😀  ', 'old']) {
    testWidgets(
      'transaction verification preserves raw credential $credential',
      (tester) async {
        final api = _PassphraseApi(credential);
        RustLib.initMock(api: api);
        addTearDown(RustLib.dispose);
        final container = ProviderContainer.test(
          overrides: [
            biometricsEnabledProvider.overrideWith(_NoBiometrics.new),
          ],
        );
        container.read(appUnlockedProvider.notifier).unlocked = true;
        bool? result;
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              home: Consumer(
                builder: (context, ref, _) => Scaffold(
                  body: TextButton(
                    onPressed: () async {
                      result = await authorizeTransaction(context, ref);
                    },
                    child: const Text('Authorise'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Authorise'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), credential);
        await tester.tap(find.text('Confirm'));
        await tester.pumpAndSettle();
        expect(api.verified, [credential]);
        expect(result, isTrue);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
