import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/core/ffi/generated/frb_generated.dart';
import 'package:pirate_wallet/core/ffi/generated/models.dart';
import 'package:pirate_wallet/core/providers/wallet_providers.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/features/onboarding/onboarding_flow.dart';
import 'package:pirate_wallet/features/onboarding/screens/birthday_picker_screen.dart';
import 'package:pirate_wallet/ui/atoms/p_button.dart';

void main() {
  testWidgets('unknown restore age defaults to a full scan, even offline', (
    tester,
  ) async {
    final fixture = await _pumpBirthday(tester);

    expect(_selectedMode(tester), BirthdayInputMode.fullHistory);
    expect(find.text('I do not know — scan full history'), findsOneWidget);
    expect(find.byKey(const Key('birthday-height-input')), findsNothing);

    await tester.tap(find.text('Restore wallet'));
    await tester.pumpAndSettle();

    expect(fixture.provisioning.restoreBirthdays, [1]);
    expect(find.text('Wallet home'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('network arrival never moves a restore to a recent birthday', (
    tester,
  ) async {
    final pendingTip = Completer<NodeTestResult>();
    final fixture = await _pumpBirthday(tester, pendingTip: pendingTip);

    expect(_selectedMode(tester), BirthdayInputMode.fullHistory);
    pendingTip.complete(_networkResult(4_000_000));
    await tester.pumpAndSettle();
    expect(_selectedMode(tester), BirthdayInputMode.fullHistory);

    await tester.tap(find.text('Restore wallet'));
    await tester.pumpAndSettle();
    expect(fixture.provisioning.restoreBirthdays, [1]);
  });

  testWidgets(
    'date and exact choices remain available and full history wins again',
    (tester) async {
      final fixture = await _pumpBirthday(tester, latestHeight: 4_000_000);

      await _select(tester, 'birthday-approximate-date');
      expect(_selectedMode(tester), BirthdayInputMode.approxDate);
      expect(find.byType(DropdownMenuFormField<int>), findsNWidgets(2));

      await _select(tester, 'birthday-exact-height');
      await tester.ensureVisible(
        find.byKey(const Key('birthday-height-input')),
      );
      await tester.enterText(
        find.descendant(
          of: find.byKey(const Key('birthday-height-input')),
          matching: find.byType(TextField),
        ),
        '3500000',
      );
      expect(_selectedMode(tester), BirthdayInputMode.exactHeight);

      await _select(tester, 'birthday-full-history');
      expect(find.byKey(const Key('birthday-height-input')), findsNothing);
      await tester.tap(find.text('Restore wallet'));
      await tester.pumpAndSettle();

      expect(fixture.provisioning.restoreBirthdays, [1]);
    },
  );

  testWidgets('an explicitly chosen exact height reaches wallet restoration', (
    tester,
  ) async {
    final fixture = await _pumpBirthday(tester, latestHeight: 4_000_000);
    await _enterHeight(tester, '3500000');

    await tester.tap(find.text('Restore wallet'));
    await tester.pumpAndSettle();

    expect(fixture.provisioning.restoreBirthdays, [3_500_000]);
    expect(find.text('Wallet home'), findsOneWidget);
  });

  testWidgets('a restore date cannot silently use the present month', (
    tester,
  ) async {
    final fixture = await _pumpBirthday(tester, latestHeight: 4_000_000);
    await _select(tester, 'birthday-approximate-date');
    final fields = tester.widgetList<DropdownMenuFormField<int>>(
      find.byType(DropdownMenuFormField<int>),
    );
    expect(fields.map((field) => field.initialValue), [null, null]);

    await tester.tap(find.text('Restore wallet'));
    await tester.pumpAndSettle();

    expect(fixture.provisioning.restoreBirthdays, isEmpty);
    expect(
      find.text('Choose a month and year before your first transaction.'),
      findsOneWidget,
    );
  });

  testWidgets('explicit approximate date uses the existing safe estimator', (
    tester,
  ) async {
    final fixture = await _pumpBirthday(tester, latestHeight: 4_000_000);
    await _select(tester, 'birthday-approximate-date');
    final fields = tester
        .widgetList<DropdownMenuFormField<int>>(
          find.byType(DropdownMenuFormField<int>),
        )
        .toList();
    fields[0].onSelected!(1);
    fields[1].onSelected!(2020);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Restore wallet'));
    await tester.pumpAndSettle();

    // January 2020 checkpoint, minus the existing one-day safety margin.
    expect(fixture.provisioning.restoreBirthdays, [695062 - 1440]);
  });

  for (final invalid in ['', '0', '4000001']) {
    testWidgets('invalid or future exact height "$invalid" cannot restore', (
      tester,
    ) async {
      final fixture = await _pumpBirthday(tester, latestHeight: 4_000_000);
      await _enterHeight(tester, invalid);

      await tester.tap(find.text('Restore wallet'));
      await tester.pumpAndSettle();

      expect(fixture.provisioning.restoreBirthdays, isEmpty);
      expect(find.text('Wallet home'), findsNothing);
      expect(
        find.text(
          invalid == '4000001'
              ? 'Block height cannot be higher than the network tip.'
              : 'Enter a valid block height.',
        ),
        findsOneWidget,
      );
    });
  }

  testWidgets('new-wallet setup retains its recent-date default', (
    tester,
  ) async {
    await _pumpBirthday(
      tester,
      mode: OnboardingMode.create,
      latestHeight: 4_000_000,
    );

    expect(_selectedMode(tester), BirthdayInputMode.approxDate);
    expect(find.byType(DropdownMenuFormField<int>), findsNWidgets(2));
    expect(find.byKey(const Key('birthday-full-history')), findsNothing);
    expect(find.text('Create wallet'), findsOneWidget);
  });

  testWidgets('full-history restore fits a narrow screen with enlarged text', (
    tester,
  ) async {
    await _pumpBirthday(tester, size: const Size(320, 844), textScale: 1.6);
    await _select(tester, 'birthday-exact-height');
    await _select(tester, 'birthday-full-history');

    expect(_selectedMode(tester), BirthdayInputMode.fullHistory);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'repeated activation during the security lookup provisions once',
    (tester) async {
      final pendingPassphrase = Completer<bool>();
      final fixture = await _pumpBirthday(
        tester,
        pendingPassphrase: pendingPassphrase,
      );
      final start = tester.widget<PButton>(find.byType(PButton)).onPressed!;
      start();
      start();
      await tester.pump();
      expect(fixture.api.passphraseLookups, 1);
      expect(fixture.provisioning.restoreBirthdays, isEmpty);

      pendingPassphrase.complete(true);
      await tester.pumpAndSettle();

      expect(fixture.provisioning.restoreBirthdays, [1]);
      expect(find.text('Wallet home'), findsOneWidget);
    },
  );

  testWidgets('security lookup failure is recoverable without provisioning', (
    tester,
  ) async {
    final fixture = await _pumpBirthday(tester, failPassphraseLookup: true);
    await tester.tap(find.text('Restore wallet'));
    await tester.pumpAndSettle();

    expect(fixture.provisioning.restoreBirthdays, isEmpty);
    expect(
      find.text('Could not continue wallet setup. Try again.'),
      findsOneWidget,
    );
    expect(tester.widget<PButton>(find.byType(PButton)).onPressed, isNotNull);
    expect(tester.takeException(), isNull);

    fixture.api.failPassphraseLookup = false;
    await tester.tap(find.text('Restore wallet'));
    await tester.pumpAndSettle();
    expect(fixture.provisioning.restoreBirthdays, [1]);
  });
}

BirthdayInputMode _selectedMode(WidgetTester tester) => tester
    .widgetList<RadioGroup<BirthdayInputMode>>(
      find.byType(RadioGroup<BirthdayInputMode>),
    )
    .first
    .groupValue!;

Future<void> _select(WidgetTester tester, String key) async {
  final target = find.byKey(Key(key));
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _enterHeight(WidgetTester tester, String height) async {
  await _select(tester, 'birthday-exact-height');
  final input = find.byKey(const Key('birthday-height-input'));
  await tester.ensureVisible(input);
  await tester.pumpAndSettle();
  await tester.enterText(
    find.descendant(of: input, matching: find.byType(TextField)),
    height,
  );
  await tester.pumpAndSettle();
}

Future<_Fixture> _pumpBirthday(
  WidgetTester tester, {
  OnboardingMode mode = OnboardingMode.import,
  int? latestHeight,
  Completer<NodeTestResult>? pendingTip,
  Completer<bool>? pendingPassphrase,
  bool failPassphraseLookup = false,
  Size size = const Size(1180, 900),
  double textScale = 1,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final api = _BirthdayApi(
    latestHeight,
    pendingTip,
    pendingPassphrase,
    failPassphraseLookup: failPassphraseLookup,
  );
  RustLib.initMock(api: api);
  addTearDown(RustLib.dispose);

  final provisioning = _ProvisioningApi();
  final container = ProviderContainer(
    overrides: [
      onboardingControllerProvider.overrideWith(() => _InitialOnboarding(mode)),
      walletsProvider.overrideWith((ref) async => const <WalletMeta>[]),
      walletProvisioningApiProvider.overrideWithValue(provisioning),
      finalizeWalletProvisioningProvider.overrideWithValue((_) async {}),
      appUnlockedProvider.overrideWith(_Unlocked.new),
    ],
  );
  addTearDown(container.dispose);
  final router = GoRouter(
    routes: [
      GoRoute(path: '/', builder: (_, _) => const BirthdayPickerScreen()),
      GoRoute(
        path: '/home',
        builder: (_, _) => const Scaffold(body: Text('Wallet home')),
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(
        theme: PTheme.dark(),
        routerConfig: router,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return _Fixture(provisioning, api);
}

NodeTestResult _networkResult(int? height) => NodeTestResult(
  success: height != null,
  latestBlockHeight: height == null ? null : BigInt.from(height),
  transportMode: 'tor',
  tlsEnabled: true,
  responseTimeMs: BigInt.zero,
);

class _Fixture {
  const _Fixture(this.provisioning, this.api);
  final _ProvisioningApi provisioning;
  final _BirthdayApi api;
}

class _InitialOnboarding extends OnboardingController {
  _InitialOnboarding(this.mode);
  final OnboardingMode mode;
  @override
  OnboardingState build() => OnboardingState(
    mode: mode,
    currentStep: OnboardingStep.birthdayPicker,
    mnemonic: 'synthetic test phrase',
  );
}

class _Unlocked extends AppUnlockedNotifier {
  @override
  bool build() => true;
}

class _BirthdayApi extends Fake implements RustLibApi {
  _BirthdayApi(
    this.latestHeight,
    this.pendingTip,
    this.pendingPassphrase, {
    required this.failPassphraseLookup,
  });
  final int? latestHeight;
  final Completer<NodeTestResult>? pendingTip;
  final Completer<bool>? pendingPassphrase;
  bool failPassphraseLookup;
  int passphraseLookups = 0;

  @override
  Future<TunnelMode> crateApiGetTunnel() async => const TunnelMode.tor();

  @override
  Future<NodeTestResult> crateApiTestNode({
    required String url,
    String? tlsPin,
  }) async => pendingTip?.future ?? _networkResult(latestHeight);

  @override
  Future<bool> crateApiHasAppPassphrase() async {
    passphraseLookups += 1;
    if (failPassphraseLookup) {
      throw StateError('synthetic security lookup failure');
    }
    return pendingPassphrase?.future ?? true;
  }
}

class _ProvisioningApi extends Fake implements WalletProvisioningApi {
  final restoreBirthdays = <int?>[];

  @override
  Future<String> restoreWallet({
    required String name,
    required String mnemonic,
    int? birthday,
    MnemonicLanguage? mnemonicLanguage,
  }) async {
    restoreBirthdays.add(birthday);
    return 'restored-wallet';
  }
}
