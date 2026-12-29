import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirate_wallet/core/ffi/ffi_bridge.dart' show WalletId;
import 'package:pirate_wallet/core/ffi/generated/models.dart';
import 'package:pirate_wallet/core/providers/wallet_providers.dart';
import 'package:pirate_wallet/core/security/app_authentication_session.dart';
import 'package:pirate_wallet/features/onboarding/onboarding_flow.dart';

void main() {
  test('a locked session cannot reuse a setup passphrase to restore', () async {
    final api = _RecordingProvisioningApi();
    final container = ProviderContainer(
      overrides: [
        walletProvisioningApiProvider.overrideWithValue(api),
        lockAppProvider.overrideWithValue(() async {}),
        walletsExistProvider.overrideWith((ref) async => true),
        hasAppPassphraseProvider.overrideWith((ref) async => true),
      ],
    );
    addTearDown(container.dispose);
    final controller = container.read(onboardingControllerProvider.notifier)
      ..setMode(OnboardingMode.create)
      ..setMnemonic('test mnemonic')
      ..setPassphrase('synthetic setup passphrase')
      ..setBirthdayHeight(3_500_000);
    final session = container.read(appUnlockedProvider.notifier)
      ..unlocked = true;
    await session.lock();
    session.foreground = true;
    await expectLater(
      controller.complete('Resumed setup'),
      throwsA(isA<AppAuthenticationInterrupted>()),
    );
    expect(api.restoreCalls, 0);
    expect(container.read(appUnlockedProvider), isFalse);
  });

  test('locking during provisioning defers activation without repeating the restore', () async {
    final pending = Completer<WalletId>();
    final api = _RecordingProvisioningApi()..pendingRestore = pending;
    final activated = <WalletId>[];
    final container = ProviderContainer.test(
      overrides: [
        walletProvisioningApiProvider.overrideWithValue(api),
        finalizeWalletProvisioningProvider.overrideWithValue(
          (id) async => activated.add(id),
        ),
        lockAppProvider.overrideWithValue(() async {}),
        walletsExistProvider.overrideWith((ref) async => false),
        hasAppPassphraseProvider.overrideWith((ref) async => false),
      ],
    );
    final controller = container.read(onboardingControllerProvider.notifier)
      ..setMode(OnboardingMode.create)
      ..setPassphrase('fixture passphrase')
      ..setMnemonic('fixture words')
      ..setBirthdayHeight(3500000);
    final session = container.read(appUnlockedProvider.notifier);
    final attempt = controller.complete('Fixture wallet');
    expect(api.restoreCalls, 1);
    await session.lock();
    pending.complete('provisioned');
    await expectLater(attempt, throwsA(isA<AppAuthenticationInterrupted>()));
    expect(activated, isEmpty);
    expect(session.unlocked, isFalse);
    await expectLater(
      controller.complete('Fixture wallet'),
      throwsA(isA<AppAuthenticationInterrupted>()),
    );
    session.unlocked = true;
    await controller.complete('Fixture wallet');
    expect(api.restoreCalls, 1);
    expect(activated, ['provisioned']);
    final completed = container.read(onboardingControllerProvider);
    expect(completed.currentStep, OnboardingStep.complete);
    expect(completed.mnemonic, isNull);
    expect(completed.passphrase, isNull);
  });

  test('watch-only setup advances through security before key import', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    final controller = container.read(onboardingControllerProvider.notifier)
      ..reset()
      ..setMode(OnboardingMode.watchOnly)
      ..nextStep();

    expect(
      container.read(onboardingControllerProvider).currentStep,
      OnboardingStep.setupPassphrase,
    );
    controller.nextStep();
    expect(
      container.read(onboardingControllerProvider).currentStep,
      OnboardingStep.biometrics,
    );
    controller.nextStep();
    expect(
      container.read(onboardingControllerProvider).currentStep,
      OnboardingStep.viewingKeyImport,
    );
    controller.finishViewingKeyImport();
    expect(
      container.read(onboardingControllerProvider).currentStep,
      OnboardingStep.complete,
    );
  });

  test(
    'retry resumes finalization without creating a duplicate wallet',
    () async {
      final api = _RecordingProvisioningApi();
      var finalizationAttempts = 0;
      final container = ProviderContainer(
        overrides: [
          walletProvisioningApiProvider.overrideWithValue(api),
          finalizeWalletProvisioningProvider.overrideWithValue((
            walletId,
          ) async {
            finalizationAttempts += 1;
            if (finalizationAttempts == 1) {
              throw StateError('transient refresh failure');
            }
          }),
        ],
      );
      addTearDown(container.dispose);

      final controller = container.read(onboardingControllerProvider.notifier)
        ..setMode(OnboardingMode.create)
        ..setMnemonic('test mnemonic')
        ..setBirthdayHeight(3_500_000);

      await expectLater(
        controller.complete('My ARRR Wallet 1'),
        throwsStateError,
      );
      expect(api.restoreCalls, 1);

      await controller.complete('My ARRR Wallet 1');

      expect(api.restoreCalls, 1);
      expect(finalizationAttempts, 2);
      expect(
        container.read(onboardingControllerProvider).currentStep,
        OnboardingStep.complete,
      );
    },
  );
}

class _RecordingProvisioningApi extends WalletProvisioningApi {
  int restoreCalls = 0;
  Completer<WalletId>? pendingRestore;

  @override
  Future<WalletId> restoreWallet({
    required String name,
    required String mnemonic,
    int? birthday,
    MnemonicLanguage? mnemonicLanguage,
  }) async {
    restoreCalls += 1;
    if (pendingRestore != null) return pendingRestore!.future;
    return 'wallet-id';
  }

  @override
  Future<WalletId> createWallet({
    required String name,
    required int entropyLen,
    int? birthday,
    MnemonicLanguage? mnemonicLanguage,
  }) => throw UnimplementedError();

  @override
  Future<WalletId> importViewingWallet({
    required String name,
    String? saplingViewingKey,
    String? ironwoodViewingKey,
    required int birthday,
  }) => throw UnimplementedError();
}
