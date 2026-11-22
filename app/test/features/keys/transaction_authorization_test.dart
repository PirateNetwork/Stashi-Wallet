import 'dart:async';
import 'dart:typed_data' show Uint8List;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show Int64List;
import 'package:flutter_test/flutter_test.dart';
import 'package:pirate_wallet/core/ffi/generated/frb_generated.dart';
import 'package:pirate_wallet/core/ffi/generated/models.dart';
import 'package:pirate_wallet/core/providers/wallet_providers.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/features/keys/consolidate_key_screen.dart';
import 'package:pirate_wallet/features/keys/sweep_key_screen.dart';
import 'package:pirate_wallet/features/settings/providers/preferences_providers.dart';
import 'package:pirate_wallet/ui/atoms/p_button.dart';

import '../../support/restored_wallet_api.dart';

class _Wallet extends ActiveWalletNotifier {
  @override
  String? build() => 'test-wallet';

  void switchWallet() => state = 'other-wallet';
}

class _Mode extends DecoyModeNotifier {
  @override
  bool build() => false;
}

class _NoBiometrics extends BiometricsPreferenceNotifier {
  @override
  bool build() => false;

  @override
  Future<bool> readPersistedValue() async => false;
}

class _Api extends RestoredWalletApi {
  int signatures = 0;
  int broadcasts = 0;
  int verifications = 0;
  bool verificationFails = false;
  Completer<bool>? verification;
  PendingTx? signedPending;
  Completer<PendingTx>? buildResult;
  Completer<String>? generatedAddress;
  BigInt amount = BigInt.from(100000000);
  bool addressRefreshFails = false;
  StateError? signingError;
  StateError? broadcastError;

  @override
  Future<List<AddressBalanceInfo>> crateApiListAddressBalances({
    required String walletId,
    int? keyId,
  }) async {
    if (addressRefreshFails) throw StateError('Address refresh unavailable');
    return super.crateApiListAddressBalances(walletId: walletId, keyId: keyId);
  }

  PendingTx preview(String target) => PendingTx(
    id: 'reviewed-transaction',
    outputs: [Output(addr: target, amount: amount, memo: null)],
    totalAmount: amount,
    fee: BigInt.from(10000),
    change: BigInt.zero,
    inputTotal: amount + BigInt.from(10000),
    numInputs: 2,
    expiryHeight: 500,
    createdAt: 1,
  );

  @override
  Future<PendingTx> crateApiBuildSweepTx({
    required String walletId,
    required String targetAddress,
    BigInt? feeOpt,
    Int64List? keyIdsFilter,
    Int64List? addressIdsFilter,
  }) async => buildResult?.future ?? preview(targetAddress);

  @override
  Future<PendingTx> crateApiBuildConsolidationTx({
    required String walletId,
    required int keyId,
    required String targetAddress,
    BigInt? feeOpt,
  }) async => buildResult?.future ?? preview(targetAddress);

  @override
  Future<String> crateApiGenerateAddressForKey({
    required String walletId,
    required int keyId,
    required bool useIronwood,
  }) async {
    final pendingAddress = generatedAddress;
    if (pendingAddress == null) {
      return super.crateApiGenerateAddressForKey(
        walletId: walletId,
        keyId: keyId,
        useIronwood: useIronwood,
      );
    }
    final address = await pendingAddress.future;
    addresses[keyId] = address;
    return address;
  }

  @override
  Future<bool> crateApiVerifyAppPassphrase({required String passphrase}) async {
    verifications++;
    if (verificationFails) throw StateError('Verification unavailable');
    return verification?.future ?? (passphrase == 'test-only-passphrase');
  }

  SignedTx sign(PendingTx pending) {
    signatures++;
    if (signingError case final error?) throw error;
    signedPending = pending;
    return SignedTx(txid: 'test-txid', raw: Uint8List(0), size: BigInt.zero);
  }

  @override
  Future<SignedTx> crateApiSignTxFiltered({
    required String walletId,
    required PendingTx pending,
    Int64List? keyIdsFilter,
    Int64List? addressIdsFilter,
  }) async => sign(pending);

  @override
  Future<SignedTx> crateApiSignTxForKey({
    required String walletId,
    required PendingTx pending,
    required int keyId,
  }) async => sign(pending);

  @override
  Future<String> crateApiBroadcastTx({required SignedTx signed}) async {
    broadcasts++;
    if (broadcastError case final error?) throw error;
    return signed.txid;
  }
}

void main() {
  for (final sweep in [true, false]) {
    group(sweep ? 'Sweep' : 'Consolidation', () {
      late _Api api;
      late ProviderContainer container;

      setUp(() {
        api = _Api();
        RustLib.initMock(api: api);
        container = ProviderContainer.test(
          overrides: [
            activeWalletProvider.overrideWith(_Wallet.new),
            decoyModeProvider.overrideWith(_Mode.new),
            biometricsEnabledProvider.overrideWith(_NoBiometrics.new),
            lockAppProvider.overrideWithValue(() async {}),
          ],
        );
        container.read(appUnlockedProvider.notifier).unlocked = true;
      });
      tearDown(RustLib.dispose);

      Future<void> open(
        WidgetTester tester, {
        Size size = const Size(1100, 1800),
        double textScale = 1,
      }) async {
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: PTheme.dark(),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(textScale)),
                child: child!,
              ),
              home: sweep
                  ? const SweepKeyScreen(keyId: 1)
                  : const ConsolidateKeyScreen(keyId: 1),
            ),
          ),
        );
        await tester.pumpAndSettle();
        if (sweep) {
          await tester.enterText(
            find.byType(TextField),
            'zs1external-test-destination',
          );
        }
      }

      Future<void> preview(WidgetTester tester) async {
        await tester.ensureVisible(
          find.text(sweep ? 'Preview sweep' : 'Preview consolidation'),
        );
        await tester.tap(
          find.text(sweep ? 'Preview sweep' : 'Preview consolidation'),
        );
        await tester.pumpAndSettle();
      }

      Future<PButton> confirm(WidgetTester tester) async {
        await open(tester);
        await preview(tester);
        await tester.ensureVisible(find.text('Confirm and send'));
        final confirmButton = tester.widget<PButton>(
          find.ancestor(
            of: find.text('Confirm and send'),
            matching: find.byType(PButton),
          ),
        );
        await tester.tap(find.text('Confirm and send'));
        // Simulate another queued callback before the disabled button rebuilds.
        confirmButton.onPressed!();
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsOneWidget);
        expect(api.signatures, 0);
        expect(api.broadcasts, 0);
        return confirmButton;
      }

      Future<void> enter(WidgetTester tester, String value) async {
        await tester.enterText(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.byType(TextField),
          ),
          value,
        );
        await tester.tap(find.text('Confirm'));
        await tester.pumpAndSettle();
      }

      testWidgets('cancel never signs or broadcasts', (tester) async {
        await confirm(tester);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(api.verifications, 0);
        expect(api.signatures, 0);
        expect(api.broadcasts, 0);
      });

      testWidgets('signing failures give safe guidance without broadcasting', (
        tester,
      ) async {
        api.signingError = StateError('native secret-private-key fixture');
        await confirm(tester);
        await enter(tester, 'test-only-passphrase');
        expect(api.signatures, 1);
        expect(api.broadcasts, 0);
        expect(
          find.text(
            'Could not prepare the transaction. Review the details and try again.',
          ),
          findsOneWidget,
        );
        expect(find.textContaining('secret-private-key'), findsNothing);
      });

      testWidgets(
        'uncertain broadcast clears confirmation and directs to Activity',
        (tester) async {
          api.broadcastError = StateError('connection timeout private-fixture');
          final staleConfirm = await confirm(tester);
          await enter(tester, 'test-only-passphrase');
          expect(api.signatures, 1);
          expect(api.broadcasts, 1);
          expect(
            find.text(
              'The send result could not be confirmed. Check Activity after synchronisation before sending again.',
            ),
            findsOneWidget,
          );
          expect(find.textContaining('private-fixture'), findsNothing);
          expect(find.text('Confirm and send'), findsNothing);
          staleConfirm.onPressed!();
          await tester.pumpAndSettle();
          expect(find.byType(AlertDialog), findsNothing);
          expect(api.signatures, 1);
          expect(api.broadcasts, 1);
        },
      );

      testWidgets('empty passphrase stays in the prompt without signing', (
        tester,
      ) async {
        await confirm(tester);
        await enter(tester, '');
        expect(find.text('Passphrase is required.'), findsOneWidget);
        expect(api.verifications, 0);
        expect(api.signatures, 0);
      });

      testWidgets('closing the screen during verification prevents signing', (
        tester,
      ) async {
        await confirm(tester);
        api.verification = Completer();
        await enter(tester, 'test-only-passphrase');
        await tester.pumpWidget(const SizedBox());
        api.verification!.complete(true);
        await tester.pumpAndSettle();
        expect(api.signatures, 0);
        expect(api.broadcasts, 0);
        expect(tester.takeException(), isNull);
      });

      testWidgets('screen lock invalidates an in-flight send approval', (
        tester,
      ) async {
        await confirm(tester);
        api.verification = Completer();
        await enter(tester, 'test-only-passphrase');
        final session = container.read(appUnlockedProvider.notifier);
        session.foreground = false;
        await tester.runAsync(session.lock);
        session.foreground = true;
        // A fresh app unlock must not authorize the old transaction dialog.
        session.unlocked = true;
        api.verification!.complete(true);
        await tester.pumpAndSettle();
        expect(api.signatures, 0);
        expect(api.broadcasts, 0);
        expect(tester.takeException(), isNull);
      });

      testWidgets('incorrect passphrase never signs or broadcasts', (
        tester,
      ) async {
        await confirm(tester);
        await enter(tester, 'incorrect');
        expect(api.verifications, 1);
        expect(api.signatures, 0);
        expect(api.broadcasts, 0);
        expect(find.text('Invalid passphrase.'), findsOneWidget);
      });

      testWidgets('verification errors fail closed', (tester) async {
        await confirm(tester);
        api.verificationFails = true;
        await enter(tester, 'test-only-passphrase');
        expect(api.signatures, 0);
        expect(api.broadcasts, 0);
      });

      testWidgets('verified passphrase signs reviewed transaction once', (
        tester,
      ) async {
        await confirm(tester);
        await enter(tester, 'test-only-passphrase');
        expect(api.signatures, 1);
        expect(api.broadcasts, 1);
        expect(api.signedPending!.id, 'reviewed-transaction');
        if (sweep) {
          expect(
            api.signedPending!.outputs.single.addr,
            'zs1external-test-destination',
          );
        }
      });

      testWidgets('wallet change during verification prevents signing', (
        tester,
      ) async {
        await confirm(tester);
        api.verification = Completer();
        await enter(tester, 'test-only-passphrase');
        (container.read(activeWalletProvider.notifier) as _Wallet)
            .switchWallet();
        api.verification!.complete(true);
        await tester.pumpAndSettle();
        expect(api.signatures, 0);
        expect(api.broadcasts, 0);
      });

      testWidgets(
        'successful send cannot reuse the already-broadcast preview',
        (tester) async {
          final oldConfirm = await confirm(tester);
          await enter(tester, 'test-only-passphrase');
          expect(api.signatures, 1);
          expect(api.broadcasts, 1);
          await tester.tap(find.text('Close'));
          await tester.pumpAndSettle();
          oldConfirm.onPressed!();
          await tester.pumpAndSettle();
          expect(find.text('Confirm and send'), findsNothing);
          expect(
            find.text(sweep ? 'Preview sweep' : 'Preview consolidation'),
            findsOneWidget,
          );
          expect(api.signatures, 1);
          expect(api.broadcasts, 1);
        },
      );

      testWidgets('generation immediately invalidates an existing preview', (
        tester,
      ) async {
        await open(tester);
        await preview(tester);
        final staleConfirm = tester.widget<PButton>(
          find.ancestor(
            of: find.text('Confirm and send'),
            matching: find.byType(PButton),
          ),
        );
        api.generatedAddress = Completer();
        await tester.tap(find.text('Generate new address'));
        await tester.pumpAndSettle();
        expect(find.text('Confirm and send'), findsNothing);
        staleConfirm.onPressed!();
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
        api.generatedAddress!.complete('zs1newly-generated-test-destination');
        await tester.pumpAndSettle();
        expect(find.text('Confirm and send'), findsNothing);
        expect(api.signatures, 0);
        expect(api.broadcasts, 0);
        await preview(tester);
        final destinations = tester.widgetList<SelectableText>(
          find.byType(SelectableText),
        );
        expect(
          destinations.any(
            (text) => text.data == 'zs1newly-generated-test-destination',
          ),
          isTrue,
        );
      });

      testWidgets('a mismatched asynchronous preview is never confirmable', (
        tester,
      ) async {
        api.buildResult = Completer();
        await open(tester);
        await tester.tap(
          find.text(sweep ? 'Preview sweep' : 'Preview consolidation'),
        );
        await tester.pumpAndSettle();
        api.buildResult!.complete(api.preview('zs1different-test-destination'));
        await tester.pumpAndSettle();
        expect(find.text('Confirm and send'), findsNothing);
        expect(api.signatures, 0);
        expect(api.broadcasts, 0);
      });

      testWidgets(
        'large preview values and complete destination remain readable',
        (tester) async {
          api.amount = BigInt.parse('10000000000000001');
          await open(tester, size: const Size(320, 844), textScale: 1.6);
          await preview(tester);
          expect(find.text('100,000,000.00000001 ARRR'), findsOneWidget);
          expect(find.text('100,000,000.00010001 ARRR'), findsOneWidget);
          expect(find.byType(SelectableText), findsOneWidget);
          await tester.ensureVisible(find.text('Confirm and send'));
          await tester.pumpAndSettle();
          expect(find.text('Confirm and send').hitTestable(), findsOneWidget);
          expect(tester.takeException(), isNull);
          expect(api.signatures, 0);
          expect(api.broadcasts, 0);
        },
      );

      if (sweep) {
        testWidgets(
          'editing destination requires a fresh preview before sending',
          (tester) async {
            await open(tester);
            await preview(tester);
            final staleConfirm = tester.widget<PButton>(
              find.ancestor(
                of: find.text('Confirm and send'),
                matching: find.byType(PButton),
              ),
            );
            await tester.enterText(
              find.byType(TextField),
              'zs1replacement-test-destination',
            );
            await tester.pumpAndSettle();
            expect(find.text('Confirm and send'), findsNothing);
            staleConfirm.onPressed!();
            await tester.pumpAndSettle();
            expect(find.byType(AlertDialog), findsNothing);
            expect(api.signatures, 0);
            await preview(tester);
            expect(
              tester
                  .widgetList<SelectableText>(find.byType(SelectableText))
                  .single
                  .data,
              'zs1replacement-test-destination',
            );
            await tester.tap(find.text('Confirm and send'));
            await tester.pumpAndSettle();
            await enter(tester, 'test-only-passphrase');
            expect(api.signatures, 1);
            expect(
              api.signedPending!.outputs.single.addr,
              'zs1replacement-test-destination',
            );
          },
        );

        testWidgets(
          'editing then restoring the target discards an old build result',
          (tester) async {
            api.buildResult = Completer();
            await open(tester);
            await tester.tap(find.text('Preview sweep'));
            await tester.pumpAndSettle();
            await tester.enterText(
              find.byType(TextField),
              'zs1temporary-test-destination',
            );
            await tester.enterText(
              find.byType(TextField),
              'zs1external-test-destination',
            );
            api.buildResult!.complete(
              api.preview('zs1external-test-destination'),
            );
            await tester.pumpAndSettle();
            expect(find.text('Confirm and send'), findsNothing);
            expect(api.signatures, 0);
            expect(api.broadcasts, 0);
          },
        );

        testWidgets(
          'a changed target invalidates in-flight transaction approval',
          (tester) async {
            await confirm(tester);
            api.verification = Completer();
            await enter(tester, 'test-only-passphrase');
            // Covers programmatic changes even though the field is disabled
            // while authorising, including a previously queued callback.
            tester.widget<TextField>(find.byType(TextField)).controller!.text =
                'zs1changed-during-approval';
            api.verification!.complete(true);
            await tester.pumpAndSettle();
            expect(api.signatures, 0);
            expect(api.broadcasts, 0);
            expect(find.text('Confirm and send'), findsNothing);
          },
        );
      } else {
        testWidgets(
          'failed generated-address refresh keeps the visible target coherent',
          (tester) async {
            await open(tester);
            await preview(tester);
            api.addressRefreshFails = true;
            await tester.tap(find.text('Generate new address'));
            await tester.pumpAndSettle();
            expect(
              find.text(
                'Could not create a new address. Your previous addresses still work. Please try again.',
              ),
              findsOneWidget,
            );
            expect(find.text('Confirm and send'), findsNothing);
            expect(
              tester
                  .widget<DropdownMenuFormField<AddressBalanceInfo>>(
                    find.byType(DropdownMenuFormField<AddressBalanceInfo>),
                  )
                  .initialValue!
                  .address,
              'zs1sampleprimaryaddressnotforpayments',
            );
            await preview(tester);
            expect(
              tester
                  .widgetList<SelectableText>(find.byType(SelectableText))
                  .single
                  .data,
              'zs1sampleprimaryaddressnotforpayments',
            );
            expect(api.signatures, 0);
            expect(api.broadcasts, 0);
          },
        );
      }
    });
  }
}
