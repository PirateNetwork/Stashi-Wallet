import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show AnyhowException;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/core/ffi/ffi_bridge.dart' show TorStatusDetails;
import 'package:pirate_wallet/core/ffi/generated/frb_generated.dart';
import 'package:pirate_wallet/core/ffi/generated/models.dart';
import 'package:pirate_wallet/core/providers/price_providers.dart';
import 'package:pirate_wallet/core/providers/rust_init_provider.dart';
import 'package:pirate_wallet/core/providers/wallet_providers.dart';
import 'package:pirate_wallet/core/providers/connection_status_provider.dart';
import 'package:pirate_wallet/core/services/address_rotation_service.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/design/tokens/colors.dart';
import 'package:pirate_wallet/features/send/send_screen.dart';
import 'package:pirate_wallet/features/send/send_draft.dart';
import 'package:pirate_wallet/features/settings/providers/preferences_providers.dart';
import 'package:pirate_wallet/features/settings/providers/transport_providers.dart';
import 'package:pirate_wallet/features/unlock/unlock_screen.dart';
import 'package:pirate_wallet/routes/app_router.dart';
import 'package:pirate_wallet/ui/atoms/p_button.dart';
import 'package:pirate_wallet/ui/molecules/p_card.dart';

import '../../support/restored_wallet_api.dart';
import '../../support/tooltip_finder.dart';

const _recipient =
    'zs1stashi9x4y0ku3z7g5m2r8e6p0q4w7t9n3c5v8b2x6a0s4d7f9h3j5k8l2p6q0w4e7r9t';
const _memo = 'October studio rent. Please retain this complete private note.';
const _walletId = 'review-wallet';
const _appPassphrase = 'wallet passphrase used only in tests';
const _decoyPassphrase = 'decoy passphrase used only in tests';

class _Wallet extends ActiveWalletNotifier {
  @override
  String? build() => _walletId;
}

class _NormalMode extends DecoyModeNotifier {
  @override
  bool build() => false;
}

class _NoBiometrics extends BiometricsPreferenceNotifier {
  @override
  bool build() => false;

  @override
  Future<bool> readPersistedValue() async => false;
}

class _ReadyTor extends TorStatusNotifier {
  @override
  TorStatusDetails build() => const TorStatusDetails(status: 'ready');
}

class _Api extends RestoredWalletApi {
  BigInt spendable = BigInt.from(5000000000000);
  ArrrPriceQuote? quote;
  PendingTx? built;
  String activeWallet = _walletId;
  bool decoy = false;
  int builds = 0;
  int signatures = 0;
  int broadcasts = 0;
  bool rejectSpentInput = false;
  bool restoredSpend = false;
  bool queuedSpendCheck = false;
  final rescans = <int>[];
  Completer<void>? allowSignature;

  @override
  Future<String?> crateApiGetActiveWallet() async => activeWallet;

  @override
  Future<bool> crateApiIsDecoyMode() async => decoy;

  @override
  Future<void> crateApiUnlockApp({required String passphrase}) async {
    if (passphrase != _appPassphrase) throw StateError('Invalid passphrase');
    decoy = false;
  }

  @override
  Future<bool> crateApiHasDuressPassphrase() async => true;

  @override
  Future<bool> crateApiVerifyDuressPassphrase({
    required String passphrase,
  }) async {
    decoy = passphrase == _decoyPassphrase;
    return decoy;
  }

  @override
  Future<SpendabilityStatus> crateApiGetSpendabilityStatus({
    required String walletId,
  }) async => SpendabilityStatus(
    spendable: true,
    rescanRequired: false,
    targetHeight: BigInt.from(4111871),
    anchorHeight: BigInt.from(4111871),
    validatedAnchorHeight: BigInt.from(4111871),
    repairQueued: false,
    reasonCode: '',
  );

  @override
  Future<PendingTx> crateApiBuildTx({
    required String walletId,
    required List<Output> outputs,
    BigInt? feeOpt,
  }) async {
    builds++;
    final amount = outputs.fold(
      BigInt.zero,
      (sum, output) => sum + output.amount,
    );
    final fee = feeOpt ?? BigInt.from(10000);
    return built = PendingTx(
      id: 'unsigned-payment-review',
      outputs: outputs,
      totalAmount: amount,
      fee: fee,
      change: BigInt.from(250000000),
      inputTotal: amount + fee + BigInt.from(250000000),
      numInputs: 2,
      expiryHeight: 4111891,
      createdAt: 1788134400,
    );
  }

  @override
  Future<SignedTx> crateApiSignTx({
    required String walletId,
    required PendingTx pending,
  }) async {
    signatures++;
    await allowSignature?.future;
    return SignedTx(
      txid: 'not-broadcast',
      raw: Uint8List(0),
      size: BigInt.zero,
    );
  }

  @override
  Future<String> crateApiBroadcastTx({required SignedTx signed}) async {
    broadcasts++;
    if (queuedSpendCheck) throw AnyhowException('ERR_SPEND_CHECK_QUEUED');
    if (restoredSpend) throw AnyhowException('ERR_SPEND_RECONCILED');
    if (rejectSpentInput) {
      throw StateError(
        'Broadcast failed: 18: bad-txns-sapling-duplicate-nullifier (code -26)',
      );
    }
    return signed.txid;
  }

  @override
  Future<bool> crateApiVerifyAppPassphrase({
    required String passphrase,
  }) async => passphrase == _appPassphrase;
}

void main() {
  late _Api api;
  late ProviderContainer container;

  setUp(() {
    api = _Api();
    RustLib.initMock(api: api);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
          (_) async => null,
        );
    container = ProviderContainer.test(
      overrides: [
        rustInitProvider.overrideWith((ref) async {}),
        lockAppProvider.overrideWithValue(() async {}),
        hasAppPassphraseProvider.overrideWith((ref) async => true),
        walletsExistProvider.overrideWith((ref) async => true),
        walletsProvider.overrideWith(
          (ref) async => [
            const WalletMeta(
              id: _walletId,
              name: 'Test wallet',
              createdAt: 0,
              watchOnly: false,
              birthdayHeight: 1,
            ),
          ],
        ),
        activeWalletProvider.overrideWith(_Wallet.new),
        rescanProvider.overrideWithValue((height) async {
          api.rescans.add(height);
        }),
        connectionStatusLevelProvider.overrideWithValue(
          ConnectionStatusLevel.secure,
        ),
        syncStatusProvider.overrideWith(
          (ref) async => SyncStatus(
            localHeight: BigInt.from(4200000),
            targetHeight: BigInt.from(4200000),
            percent: 100,
            stage: SyncStage.notes,
            blocksPerSecond: 0,
            notesDecrypted: BigInt.zero,
            lastBatchMs: BigInt.zero,
          ),
        ),
        syncProgressStreamProvider.overrideWith((ref) => const Stream.empty()),
        transactionStreamProvider.overrideWith((ref) => const Stream.empty()),
        torStatusProvider.overrideWith(_ReadyTor.new),
        walletInitRotationWatcherProvider.overrideWithValue(null),
        decoyModeProvider.overrideWith(_NormalMode.new),
        biometricsEnabledProvider.overrideWith(_NoBiometrics.new),
        balanceStreamProvider.overrideWith(
          (ref) => Stream.value(
            Balance(
              total: api.spendable,
              spendable: api.spendable,
              pending: BigInt.zero,
            ),
          ),
        ),
        arrrPriceQuoteProvider.overrideWith(
          (ref) => api.quote == null
              ? const Stream.empty()
              : Stream.value(api.quote),
        ),
      ],
    );
  });

  tearDown(RustLib.dispose);

  Future<void> review(
    WidgetTester tester, {
    Size size = const Size(390, 844),
    double textScale = 1,
    bool light = false,
    bool withMemo = false,
    String amount = '12.12345678',
    bool useMax = false,
    bool expectBuilt = true,
    bool useFiat = false,
    bool openReview = true,
    bool routed = false,
  }) async {
    container.read(appUnlockedProvider.notifier).unlocked = true;
    if (routed) {
      // The app shell selects its navigation layout from the view size.
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
    } else {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
    }
    final theme = light ? PTheme.light() : PTheme.dark();
    Widget builder(BuildContext context, Widget? child) {
      AppColors.syncWithTheme(Theme.of(context).brightness);
      return MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      );
    }

    final router = routed
        ? (container.read(appRouterProvider)..go('/send'))
        : null;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: router != null
            ? MaterialApp.router(
                theme: theme,
                builder: builder,
                routerConfig: router,
              )
            : MaterialApp(
                theme: theme,
                builder: builder,
                home: const SendScreen(),
              ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(0), _recipient);
    if (useFiat) {
      await tester.tap(findMaterialTooltip('Enter amount in USD'));
      await tester.pumpAndSettle();
    }
    await tester.enterText(find.byType(TextField).at(1), amount);
    if (useMax) {
      await tester.tap(find.text('MAX'));
      await tester.pumpAndSettle();
    }
    if (withMemo) {
      await tester.ensureVisible(find.text('Memo (optional)'));
      await tester.tap(find.text('Memo (optional)'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).at(2), _memo);
    }
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.scrollUntilVisible(
      find.text('Review transaction'),
      160,
      scrollable: find
          .byWidgetPredicate(
            (widget) =>
                widget is Scrollable &&
                widget.axisDirection == AxisDirection.down,
          )
          .first,
    );
    await tester.pumpAndSettle();
    if (!openReview) {
      expect(api.built, isNull);
      expect(api.signatures, 0);
      expect(api.broadcasts, 0);
      return;
    }
    await tester.tap(find.text('Review transaction'));
    await tester.pumpAndSettle();
    expect(api.built, expectBuilt ? isNotNull : isNull);
    expect(api.signatures, 0);
    expect(api.broadcasts, 0);
  }

  Future<void> unlockAfterInterrupt(
    WidgetTester tester,
    String passphrase,
  ) async {
    final locking = container.read(appUnlockedProvider.notifier).lock();
    await tester.pumpAndSettle();
    await locking;
    expect(container.read(sendDraftStoreProvider).pending, isNotNull);
    expect(find.byType(UnlockScreen), findsOneWidget);
    expect(find.byType(SendScreen), findsNothing);
    expect(find.text(_recipient), findsNothing);
    expect(find.text('Confirm send'), findsNothing);
    await tester.enterText(find.byType(TextField), passphrase);
    await tester.ensureVisible(find.widgetWithText(PButton, 'Unlock'));
    await tester.tap(find.widgetWithText(PButton, 'Unlock'));
    await tester.pumpAndSettle();
  }

  Future<void> authorizeSend(WidgetTester tester) async {
    await tester.ensureVisible(find.text('Unlock to send'));
    await tester.tap(find.text('Unlock to send'));
    await tester.pumpAndSettle();
    final authorization = find.widgetWithText(AlertDialog, 'Confirm send');
    await tester.enterText(
      find.descendant(of: authorization, matching: find.byType(TextField)),
      _appPassphrase,
    );
    await tester.tap(
      find.descendant(of: authorization, matching: find.text('Confirm')),
    );
    await tester.pump();
  }

  testWidgets(
    'a recovered spend leads to Activity without repeating the send',
    (tester) async {
      api.restoredSpend = true;
      await review(tester, routed: true);
      await authorizeSend(tester);
      await tester.pumpAndSettle();
      expect(find.textContaining('Balance updated'), findsOneWidget);
      expect(find.text('Try Again'), findsNothing);
      expect(find.text('Rescan blockchain'), findsNothing);
      await tester.tap(find.widgetWithText(PButton, 'Activity'));
      await tester.pumpAndSettle();
      expect(container.read(appRouterProvider).state.uri.path, '/activity');
      expect(api.rescans, isEmpty);
      expect(api.broadcasts, 1);
    },
  );

  testWidgets('queued recovery offers Activity without claiming a repair', (
    tester,
  ) async {
    api.queuedSpendCheck = true;
    await review(tester, routed: true);
    await authorizeSend(tester);
    await tester.pumpAndSettle();
    expect(
      find.textContaining('check your balance during sync'),
      findsOneWidget,
    );
    expect(find.textContaining('Balance updated'), findsNothing);
    expect(find.text('Try Again'), findsNothing);
    expect(find.text('Rescan blockchain'), findsNothing);
    await tester.tap(find.widgetWithText(PButton, 'Activity'));
    await tester.pumpAndSettle();
    expect(container.read(appRouterProvider).state.uri.path, '/activity');
    expect(api.rescans, isEmpty);
    expect(api.broadcasts, 1);
  });

  testWidgets('a spent input offers a rescan without repeating the payment', (
    tester,
  ) async {
    api.rejectSpentInput = true;
    await review(tester, routed: true);
    await authorizeSend(tester);
    await tester.pumpAndSettle();
    expect(find.text('Try Again'), findsNothing);
    expect(find.textContaining('already spent'), findsOneWidget);
    expect(api.rescans, isEmpty);
    await tester.tap(find.text('Rescan blockchain'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(api.rescans, isEmpty);
    await tester.tap(find.text('Rescan blockchain'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rescan'));
    await tester.pumpAndSettle();
    expect(api.rescans, [4200000]);
    expect(api.signatures, 1);
    expect(api.broadcasts, 1);
    expect(container.read(appRouterProvider).state.uri.path, '/home');
  });

  testWidgets(
    'same-wallet unlock restores the form and requires a new review',
    (tester) async {
      await review(tester, routed: true, withMemo: true);
      await tester.ensureVisible(find.text('Unlock to send'));
      await tester.tap(find.text('Unlock to send'));
      await tester.pumpAndSettle();
      expect(find.text('Confirm send'), findsOneWidget);

      await unlockAfterInterrupt(tester, _appPassphrase);
      expect(container.read(appRouterProvider).state.uri.path, '/send');
      expect(find.text(_recipient), findsOneWidget);
      expect(find.text('12.12345678'), findsOneWidget);
      expect(find.text('Unlock to send'), findsNothing);
      expect(api.builds, 1);
      expect(api.signatures, 0);
      expect(api.broadcasts, 0);

      await tester.ensureVisible(find.text('Review transaction'));
      await tester.tap(find.text('Review transaction'));
      await tester.pumpAndSettle();
      expect(api.builds, 2);
      expect(api.built!.outputs.single.memo, _memo);
      expect(api.built!.outputs.single.amount, BigInt.from(1212345678));
      expect(api.signatures, 0);
      expect(api.broadcasts, 0);
      expect(find.text('Unlock to send'), findsOneWidget);
      expect(container.read(sendDraftStoreProvider).pending, isNull);

      await authorizeSend(tester);
      await tester.pumpAndSettle();
      expect(api.signatures, 1);
      expect(api.broadcasts, 1);
    },
  );

  testWidgets(
    'locking during signing does not restore the payment as a draft',
    (tester) async {
      final signing = api.allowSignature = Completer<void>();
      await review(tester, routed: true);
      await authorizeSend(tester);
      expect(api.signatures, 1);
      expect(api.broadcasts, 0);

      final locking = container.read(appUnlockedProvider.notifier).lock();
      await tester.pumpAndSettle();
      await locking;
      expect(find.byType(UnlockScreen), findsOneWidget);
      expect(container.read(sendDraftStoreProvider).pending, isNull);

      signing.complete();
      await tester.pumpAndSettle();
      expect(find.byType(UnlockScreen), findsOneWidget);
      expect(api.broadcasts, 1);
      expect(tester.takeException(), isNull);
    },
  );

  for (final (name, passphrase, otherWallet) in [
    ('decoy unlock', _decoyPassphrase, false),
    ('different wallet', _appPassphrase, true),
  ]) {
    testWidgets('$name discards the interrupted payment', (tester) async {
      await review(tester, routed: true, openReview: false);
      if (otherWallet) api.activeWallet = 'different-wallet';
      await unlockAfterInterrupt(tester, passphrase);

      expect(container.read(appRouterProvider).state.uri.path, '/home');
      expect(container.read(sendDraftStoreProvider).pending, isNull);
      expect(find.byType(SendScreen), findsNothing);
      expect(find.text(_recipient), findsNothing);
      expect(api.builds, 0);
      expect(api.signatures, 0);
      expect(api.broadcasts, 0);
    });
  }

  testWidgets('a missing draft spend source requires an explicit selection', (
    tester,
  ) async {
    await review(
      tester,
      routed: true,
      openReview: false,
      size: const Size(960, 1000),
    );
    await tester.ensureVisible(find.text('Additional options'));
    await tester.tap(find.text('Additional options'));
    await tester.pumpAndSettle();
    final selector = find.widgetWithText(ListTile, 'Spend from');
    await tester.ensureVisible(selector);
    tester.widget<ListTile>(selector).onTap!();
    await tester.pumpAndSettle();
    final key = find.text('Seed account 2');
    await tester.scrollUntilVisible(
      key,
      100,
      scrollable: find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byType(Scrollable),
      ),
    );
    await Scrollable.ensureVisible(tester.element(key), alignment: 0.3);
    await tester.pumpAndSettle();
    await tester.tap(key.hitTestable());
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);

    api.visibleKeyCount = 1;
    await unlockAfterInterrupt(tester, _appPassphrase);

    expect(find.text(_recipient), findsOneWidget);
    expect(find.text('Unavailable'), findsOneWidget);
    final reviewButton = find.ancestor(
      of: find.text('Review transaction'),
      matching: find.byType(PButton),
    );
    await tester.ensureVisible(reviewButton);
    expect(tester.widget<PButton>(reviewButton).onPressed, isNull);
    expect(api.builds, 0);
    expect(api.signatures, 0);
    expect(api.broadcasts, 0);

    final options = find.text('Additional options');
    if (selector.evaluate().isEmpty) {
      await tester.ensureVisible(options);
      await tester.tap(options);
      await tester.pumpAndSettle();
    }
    tester.widget<ListTile>(selector).onTap!();
    await tester.pumpAndSettle();
    expect(
      tester.widget<PButton>(find.widgetWithText(PButton, 'Done')).onPressed,
      isNull,
    );
    await tester.tap(find.text('Auto (all keys)').hitTestable());
    await tester.pumpAndSettle();
    expect(tester.widget<PButton>(reviewButton).onPressed, isNotNull);
  });

  testWidgets('large ARRR payment keeps its final atomic unit through review', (
    tester,
  ) async {
    api.spendable = BigInt.parse('15000000000000000');
    await review(tester, amount: '100000000.00000001');
    expect(api.built!.outputs.single.amount, BigInt.parse('10000000000000001'));
    expect(find.text('100,000,000.00000001 ARRR'), findsNWidgets(2));
    expect(
      tester.widget<Text>(find.byKey(const Key('payment-review-total'))).data,
      '100,000,000.00010001 ARRR',
    );
  });

  testWidgets('ARRR Max subtracts the fee in exact atomic units', (
    tester,
  ) async {
    api.spendable = BigInt.parse('15000000000000001');
    await review(tester, amount: '', useMax: true);
    expect(api.built!.outputs.single.amount, BigInt.parse('14999999999990001'));
    expect(api.built!.totalAmount + api.built!.fee, api.spendable);
    expect(
      tester.widget<Text>(find.byKey(const Key('payment-review-total'))).data,
      '150,000,000.00000001 ARRR',
    );
  });

  testWidgets('unrepresentable fractional atomic units never build a payment', (
    tester,
  ) async {
    await review(tester, amount: '10.123456789', expectBuilt: false);
    expect(
      find.text('Enter an ARRR amount with up to 8 decimal places.'),
      findsOneWidget,
    );
    expect(api.signatures, 0);
    expect(api.broadcasts, 0);
  });

  testWidgets(
    'fiat entry retains its estimate beside authoritative ARRR values',
    (tester) async {
      api.quote = ArrrPriceQuote(
        currency: CurrencyPreference.usd,
        pricePerArrr: 0.25,
        fetchedAt: DateTime(2026, 10, 17),
        source: ArrrPriceSource.coingecko,
      );
      await review(tester, amount: '3.25', useFiat: true);
      expect(api.built!.outputs.single.amount, BigInt.from(1300000000));
      expect(find.text('13.00000000 ARRR'), findsNWidgets(2));
      expect(find.text(r'≈ USD $3.25'), findsNWidgets(3));
      expect(find.text('0.00010000 ARRR'), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(const Key('payment-review-total'))).data,
        '13.00010000 ARRR',
      );
      expect(api.signatures, 0);
      expect(api.broadcasts, 0);
    },
  );

  testWidgets(
    'review exposes complete destination, memo, fee and wallet debit',
    (tester) async {
      await review(tester, withMemo: true);
      expect(find.text(_recipient), findsOneWidget);
      expect(find.text(_memo), findsOneWidget);
      expect(find.text('Payment amount'), findsOneWidget);
      expect(find.text('12.12345678 ARRR'), findsNWidgets(2));
      expect(find.text('Network fee'), findsOneWidget);
      expect(find.text('0.00010000 ARRR'), findsOneWidget);
      expect(find.text('Total leaving wallet'), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(const Key('payment-review-total'))).data,
        '12.12355678 ARRR',
      );
      // Input change belongs to this wallet; it is not part of the outgoing total.
      expect(find.text('Change (returned)'), findsNothing);
      expect(find.text("Transactions can't be undone."), findsOneWidget);
      expect(find.text('Unlock to send'), findsOneWidget);
      expect(api.signatures, 0);
      expect(api.broadcasts, 0);
    },
  );

  for (final width in [600.0, 1280.0]) {
    testWidgets(
      'payment values share the card trailing edge at ${width.toInt()}px',
      (tester) async {
        api.quote = ArrrPriceQuote(
          currency: CurrencyPreference.usd,
          pricePerArrr: 0.25,
          fetchedAt: DateTime(2026, 10, 17),
          source: ArrrPriceSource.coingecko,
        );
        await review(
          tester,
          size: Size(width, 1000),
          amount: '3.25',
          useFiat: true,
        );

        final label = find.text('Payment amount');
        final card = find.ancestor(of: label, matching: find.byType(PCard));
        final cardRect = tester.getRect(card);
        final contentInset = tester.getRect(label).left - cardRect.left;
        final expectedRight = cardRect.right - contentInset;

        // Compare rendered geometry, not just TextAlign.end: a loose flex can
        // right-align inside a narrow box while leaving half the card unused.
        final values = [
          find.text('13.00000000 ARRR').at(0),
          find.text('13.00000000 ARRR').at(1),
          find.text('0.00010000 ARRR'),
          find.byKey(const Key('payment-review-total')),
          find.text('Auto (all keys)'),
          ...List.generate(3, (index) => find.text(r'≈ USD $3.25').at(index)),
        ];
        for (final value in values) {
          expect(
            tester.getRect(value).right,
            closeTo(expectedRight, 0.5),
            reason: '$value should meet the card trailing edge',
          );
        }

        await tester.ensureVisible(find.text('Technical details'));
        await tester.tap(find.text('Technical details'));
        await tester.pumpAndSettle();
        for (final value in [
          find.text('4111891'),
          find.text('2.50000000 ARRR'),
        ]) {
          final row = find
              .ancestor(of: value, matching: find.byType(Row))
              .first;
          expect(
            tester.getRect(value).right,
            closeTo(tester.getRect(row).right, 0.5),
          );
        }
        expect(tester.takeException(), isNull);
        expect(api.signatures, 0);
        expect(api.broadcasts, 0);
      },
    );
  }

  testWidgets('narrow enlarged payment values remain stacked and readable', (
    tester,
  ) async {
    await review(tester, size: const Size(320, 1000), textScale: 1.6);
    final labelRect = tester.getRect(find.text('Payment amount'));
    final valueRect = tester.getRect(find.text('12.12345678 ARRR').at(1));
    expect(valueRect.top, greaterThan(labelRect.bottom));
    expect(valueRect.left, closeTo(labelRect.left, 0.5));

    final totalLabelRect = tester.getRect(find.text('Total leaving wallet'));
    final totalRect = tester.getRect(
      find.byKey(const Key('payment-review-total')),
    );
    expect(totalRect.top, greaterThan(totalLabelRect.bottom));
    expect(totalRect.left, closeTo(totalLabelRect.left, 0.5));
    expect(tester.takeException(), isNull);
    expect(api.signatures, 0);
    expect(api.broadcasts, 0);
  });

  testWidgets('narrow enlarged technical details use the card leading edge', (
    tester,
  ) async {
    await review(tester, size: const Size(320, 1000), textScale: 1.6);
    final tile = find.byKey(const Key('payment-review-technical-details'));
    await tester.ensureVisible(tile);
    await tester.tap(find.text('Technical details'));
    await tester.pumpAndSettle();
    // The tile declares the same horizontal padding for title and details. A
    // centred shrink-wrapped child must not defeat that shared leading edge.
    final contentLeft = tester.getRect(find.text('Technical details')).left;
    // This fixture uses two inputs and two outputs (recipient plus change).
    final counts = find.descendant(of: tile, matching: find.text('2'));
    expect(counts, findsNWidgets(2));
    for (final value in [
      find.text('Inputs'),
      counts.at(0),
      find.text('Outputs'),
      counts.at(1),
      find.text('Expiry block'),
      find.text('4111891'),
      find.text('Change (returned)'),
      find.text('2.50000000 ARRR'),
    ]) {
      expect(tester.getRect(value).left, closeTo(contentLeft, 0.5));
    }
    expect(tester.takeException(), isNull);
    expect(api.signatures, 0);
    expect(api.broadcasts, 0);
  });

  testWidgets(
    'narrow enlarged compose fee has a full-width single-line amount',
    (tester) async {
      await review(
        tester,
        size: const Size(320, 1000),
        textScale: 1.6,
        openReview: false,
      );
      final label = find.byKey(const Key('payment-compose-fee-label'));
      final value = find.byKey(const Key('payment-compose-fee-value'));
      final labelRect = tester.getRect(label);
      final valueRect = tester.getRect(value);
      expect(valueRect.top, greaterThan(labelRect.bottom));
      expect(valueRect.left, closeTo(labelRect.left, 0.5));
      expect(valueRect.width, greaterThan(280));
      expect(tester.widget<Text>(value).data, '0.00010000 ARRR');
      // Its 12px font at 160% should occupy one line, with number and unit intact.
      expect(valueRect.height, lessThan(35));
      expect(tester.takeException(), isNull);
      expect(api.signatures, 0);
      expect(api.broadcasts, 0);
    },
  );

  for (final width in [2560.0, 3440.0]) {
    testWidgets('wide compose stays grouped within one column at $width', (
      tester,
    ) async {
      await review(tester, size: Size(width, 1000), openReview: false);
      final recipientCard = find.byKey(
        const ValueKey('payment-compose-recipient-0'),
      );
      final summaryCard = find
          .ancestor(
            of: find.text('Review transaction'),
            matching: find.byType(PCard),
          )
          .first;
      final formRect = tester.getRect(recipientCard);
      final summaryRect = tester.getRect(summaryCard);
      final group = formRect.expandToInclude(summaryRect);
      expect(group.center.dx, closeTo(width / 2, 0.5));
      expect(group.width, inInclusiveRange(1080, 1180));
      expect(summaryRect.left - formRect.right, inInclusiveRange(16, 40));
      expect(summaryRect.width, inInclusiveRange(280, 320));
      expect(formRect.width, inInclusiveRange(760, 860));
      expect(find.text('Review transaction').hitTestable(), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField).at(0)).controller!.text,
        _recipient,
      );
      expect(
        tester.widget<TextField>(find.byType(TextField).at(1)).controller!.text,
        '12.12345678',
      );
      expect(tester.takeException(), isNull);
      expect(api.built, isNull);
      expect(api.signatures, 0);
      expect(api.broadcasts, 0);
    });
  }

  testWidgets('compose resize keeps address and amount focus and selection', (
    tester,
  ) async {
    await review(tester, size: const Size(960, 900), openReview: false);
    final screenState = tester.state(find.byType(SendScreen));
    for (final fieldIndex in [0, 1]) {
      final field = find.byType(TextField).at(fieldIndex);
      await tester.ensureVisible(field);
      await tester.tap(field);
      await tester.pumpAndSettle();
      final editable = find.descendant(
        of: field,
        matching: find.byType(EditableText),
      );
      final editableState = tester.state<EditableTextState>(editable);
      final controller = tester.widget<TextField>(field).controller!;
      final focus = tester.widget<EditableText>(editable).focusNode;
      const selection = TextSelection(baseOffset: 2, extentOffset: 6);
      controller.selection = selection;
      await tester.pumpAndSettle();
      expect(focus.hasFocus, isTrue);

      for (final size in const [
        Size(1024, 900),
        Size(3440, 1000),
        Size(768, 1024),
        Size(1280, 900),
        Size(960, 900),
      ]) {
        await tester.binding.setSurfaceSize(size);
        await tester.pumpAndSettle();
        final currentField = find.byType(TextField).at(fieldIndex);
        final currentEditable = find.descendant(
          of: currentField,
          matching: find.byType(EditableText),
        );
        expect(tester.state(find.byType(SendScreen)), same(screenState));
        expect(
          tester.state<EditableTextState>(currentEditable),
          same(editableState),
        );
        expect(
          tester.widget<TextField>(currentField).controller,
          same(controller),
        );
        expect(
          tester.widget<EditableText>(currentEditable).focusNode,
          same(focus),
        );
        expect(focus.hasFocus, isTrue);
        expect(controller.selection, selection);
        expect(
          tester
              .widget<TextField>(find.byType(TextField).at(0))
              .controller!
              .text,
          _recipient,
        );
        expect(
          tester
              .widget<TextField>(find.byType(TextField).at(1))
              .controller!
              .text,
          '12.12345678',
        );
        expect(tester.takeException(), isNull);
      }
    }
    expect(api.built, isNull);
    expect(api.signatures, 0);
    expect(api.broadcasts, 0);
  });

  testWidgets('wide compose scrolls from its otherwise empty outside margin', (
    tester,
  ) async {
    await review(tester, size: const Size(2560, 600), openReview: false);
    final fields = find
        .ancestor(
          of: find.byType(TextField).at(0),
          matching: find.byType(ListView),
        )
        .first;
    final scrollable = find
        .descendant(of: fields, matching: find.byType(Scrollable))
        .first;
    final scrollState = tester.state<ScrollableState>(scrollable);
    final viewport = tester.getRect(fields);
    expect(viewport.left, 0);
    expect(viewport.width, greaterThan(1180));
    expect(scrollState.position.maxScrollExtent, greaterThan(0));
    scrollState.position.jumpTo(0);
    await tester.pumpAndSettle();
    // This is deliberately left of the centred form, not on a field or card.
    await tester.dragFrom(
      Offset(viewport.left + 12, viewport.center.dy),
      const Offset(0, -180),
    );
    await tester.pumpAndSettle();
    expect(scrollState.position.pixels, greaterThan(0));
    expect(tester.takeException(), isNull);
    expect(api.signatures, 0);
    expect(api.broadcasts, 0);
  });

  testWidgets(
    'technical details reveal real expiry block without authorisation',
    (tester) async {
      await review(tester);
      expect(find.text('Inputs'), findsNothing);
      expect(find.text('Outputs'), findsNothing);
      expect(find.text('Expiry block'), findsNothing);
      await tester.ensureVisible(find.text('Technical details'));
      await tester.tap(find.text('Technical details'));
      await tester.pumpAndSettle();
      expect(find.text('Inputs'), findsOneWidget);
      expect(find.text('Outputs'), findsOneWidget);
      expect(find.text('Expiry block'), findsOneWidget);
      expect(find.text('4111891'), findsOneWidget);
      expect(find.text('~30 min'), findsNothing);
      expect(find.text('Change (returned)'), findsOneWidget);
      expect(find.text('2.50000000 ARRR'), findsOneWidget);
      expect(api.signatures, 0);
      expect(api.broadcasts, 0);
    },
  );

  testWidgets('cancelled unlock leaves the reviewed payment unsigned', (
    tester,
  ) async {
    await review(tester);
    await tester.ensureVisible(find.text('Unlock to send'));
    await tester.tap(find.text('Unlock to send'));
    await tester.pumpAndSettle();
    expect(find.text('Confirm send'), findsOneWidget);
    expect(api.signatures, 0);
    expect(api.broadcasts, 0);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Unlock to send'), findsOneWidget);
    expect(api.signatures, 0);
    expect(api.broadcasts, 0);
  });

  for (final light in [false, true]) {
    for (final narrow in [false, true]) {
      testWidgets(
        'payment review fits ${narrow ? '320px enlarged text' : 'desktop'} ${light ? 'light' : 'dark'}',
        (tester) async {
          await review(
            tester,
            size: narrow ? const Size(320, 844) : const Size(1280, 900),
            textScale: narrow ? 1.6 : 1,
            light: light,
            withMemo: true,
          );
          await tester.ensureVisible(find.text('Technical details'));
          await tester.tap(find.text('Technical details'));
          await tester.pumpAndSettle();
          await tester.ensureVisible(find.text('Unlock to send'));
          await tester.pumpAndSettle();
          expect(find.text('Unlock to send').hitTestable(), findsOneWidget);
          expect(tester.takeException(), isNull);
          expect(api.signatures, 0);
          expect(api.broadcasts, 0);
        },
      );
    }
  }
}
