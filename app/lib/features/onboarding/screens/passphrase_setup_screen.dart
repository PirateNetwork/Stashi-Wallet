// Passphrase setup screen

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../ui/atoms/p_icon.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../design/deep_space_theme.dart';
import '../../../core/ffi/ffi_bridge.dart';
import '../../../core/providers/wallet_providers.dart';
import '../../../core/security/app_authentication_session.dart';
import '../../../core/security/passphrase_policy.dart';
import '../../../core/security/screenshot_protection.dart';
import '../../../ui/atoms/p_button.dart';
import '../../../ui/atoms/p_input.dart';
import '../../../ui/molecules/passphrase_feedback.dart';
import '../../../ui/organisms/p_app_bar.dart';
import '../../../ui/organisms/p_scaffold.dart';
import '../../../ui/organisms/p_page_body.dart';
import '../onboarding_flow.dart';
import '../widgets/onboarding_progress_indicator.dart';
import '../../../core/i18n/arb_text_localizer.dart';
import '../../../core/errors/wallet_error_messages.dart';

/// Passphrase setup screen
class PassphraseSetupScreen extends ConsumerStatefulWidget {
  const PassphraseSetupScreen({super.key});

  @override
  ConsumerState<PassphraseSetupScreen> createState() =>
      _PassphraseSetupScreenState();
}

class _PassphraseSetupScreenState extends ConsumerState<PassphraseSetupScreen> {
  final _passphraseController = TextEditingController();
  final _confirmController = TextEditingController();
  bool _obscurePassphrase = true;
  bool _obscureConfirm = true;
  bool _isSaving = false;
  String? _error;
  ScreenProtection? _screenProtection;

  bool _passwordsMatch = false;

  @override
  void initState() {
    super.initState();
    _passphraseController.addListener(_onPassphraseChanged);
    _confirmController.addListener(_onConfirmChanged);
    _disableScreenshots();
  }

  @override
  void dispose() {
    _passphraseController.dispose();
    _confirmController.dispose();
    _enableScreenshots();
    super.dispose();
  }

  void _disableScreenshots() {
    if (_screenProtection != null) return;
    _screenProtection = ScreenshotProtection.protect();
  }

  void _enableScreenshots() {
    _screenProtection?.dispose();
    _screenProtection = null;
  }

  void _onPassphraseChanged() {
    setState(() {
      _passwordsMatch = _passphraseController.text == _confirmController.text;
    });
  }

  void _onConfirmChanged() {
    setState(() {
      _passwordsMatch = _passphraseController.text == _confirmController.text;
    });
  }

  bool _canProceed() {
    return AppPassphrasePolicy.acceptsNewPassphrase(
          _passphraseController.text,
        ) &&
        _passwordsMatch;
  }

  Future<void> _proceed() async {
    if (!_canProceed() || _isSaving) return;
    final passphrase = _passphraseController.text;

    setState(() {
      _isSaving = true;
      _error = null;
    });

    try {
      final session = ref.read(appUnlockedProvider.notifier);
      final generation = session.beginAuthentication();
      // Setting the passphrase also installs a native credential. Order it
      // with lock cleanup just like an unlock.
      await session.authenticate(
        generation,
        () => FfiBridge.setAppPassphrase(passphrase),
      );
      if (!mounted) return;
      ref.read(onboardingControllerProvider.notifier)
        ..setPassphrase(passphrase)
        ..nextStep();
      unawaited(context.push('/onboarding/biometrics'));
    } on AppAuthenticationInterrupted {
      if (!mounted) return;
      ref.invalidate(hasAppPassphraseProvider);
      final installed = await ref.read(hasAppPassphraseProvider.future);
      if (mounted && installed) context.go('/unlock');
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = walletOperationErrorMessage(
          e,
          fallback: 'Could not save your passphrase. Please try again.'.tr,
        );
      });
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final onboardingState = ref.watch(onboardingControllerProvider);
    final isImport = onboardingState.mode == OnboardingMode.import;
    final isWatchOnly = onboardingState.mode == OnboardingMode.watchOnly;
    final totalSteps = isWatchOnly ? 4 : (isImport ? 5 : 6);
    final currentStep = isWatchOnly ? 2 : (isImport ? 3 : 2);

    return PScaffold(
      title: 'Set a passphrase'.tr,
      appBar: PAppBar(
        title: 'Set a passphrase'.tr,
        subtitle: 'Protect access on this device'.tr,
        showBackButton: true,
      ),
      body: PPageBody(
        maxWidth: 760,
        builder: (context, pagePadding) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: pagePadding.copyWith(
                  top: AppSpacing.xl,
                  bottom: AppSpacing.xl,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    OnboardingProgressIndicator(
                      currentStep: currentStep,
                      totalSteps: totalSteps,
                    ),
                    const SizedBox(height: AppSpacing.xl),
                    LayoutBuilder(
                      builder: (context, constraints) => Text(
                        'Your device passphrase'.tr,
                        style: AppTypography.h2.copyWith(
                          color: AppColors.textPrimary,
                          fontSize: constraints.maxWidth < 360 ? 24 : 32,
                        ),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.md),
                    Text(
                      isWatchOnly
                          ? 'Use this passphrase to unlock Stashi on this device. It is separate from your viewing key.'
                                .tr
                          : 'Use this passphrase to unlock Stashi on this device. It is separate from your recovery phrase.'
                                .tr,
                      style: AppTypography.body.copyWith(
                        color: AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.lg),

                    // Passphrase input
                    PInput(
                      controller: _passphraseController,
                      label: 'Passphrase'.tr,
                      hint: 'Enter a passphrase'.tr,
                      obscureText: _obscurePassphrase,
                      sensitive: true,
                      enabled: !_isSaving,
                      autocorrect: false,
                      enableSuggestions: false,
                      textInputAction: TextInputAction.next,
                      suffixIcon: IconButton(
                        icon: PIcon(
                          _obscurePassphrase
                              ? Icons.visibility
                              : Icons.visibility_off,
                        ),
                        onPressed: () {
                          setState(() {
                            _obscurePassphrase = !_obscurePassphrase;
                          });
                        },
                        tooltip: _obscurePassphrase
                            ? 'Show passphrase'.tr
                            : 'Hide passphrase'.tr,
                      ),
                    ),

                    const SizedBox(height: AppSpacing.sm),

                    PassphraseFeedback(passphrase: _passphraseController.text),
                    const SizedBox(height: AppSpacing.lg),

                    // Confirm passphrase input
                    PInput(
                      controller: _confirmController,
                      label: 'Confirm passphrase'.tr,
                      hint: 'Re-enter to confirm'.tr,
                      obscureText: _obscureConfirm,
                      sensitive: true,
                      enabled: !_isSaving,
                      autocorrect: false,
                      enableSuggestions: false,
                      enableInteractiveSelection: false,
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) => _proceed(),
                      errorText:
                          _confirmController.text.isNotEmpty && !_passwordsMatch
                          ? 'Passphrases do not match'.tr
                          : null,
                      suffixIcon: IconButton(
                        icon: PIcon(
                          _obscureConfirm
                              ? Icons.visibility
                              : Icons.visibility_off,
                        ),
                        onPressed: () {
                          setState(() {
                            _obscureConfirm = !_obscureConfirm;
                          });
                        },
                        tooltip: _obscureConfirm
                            ? 'Show passphrase'.tr
                            : 'Hide passphrase'.tr,
                      ),
                    ),

                    const SizedBox(height: AppSpacing.md),
                    Text(
                      'Keep your passphrase private. Stashi cannot reset it.'
                          .tr,
                      style: AppTypography.bodySmall.copyWith(
                        color: AppColors.textSecondary,
                      ),
                    ),

                    if (_error != null) ...[
                      const SizedBox(height: AppSpacing.md),
                      Container(
                        padding: const EdgeInsets.all(AppSpacing.md),
                        decoration: BoxDecoration(
                          color: AppColors.error.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: AppColors.error.withValues(alpha: 0.3),
                          ),
                        ),
                        child: Row(
                          children: [
                            PIcon(
                              Icons.error_outline,
                              color: AppColors.error,
                              size: 18,
                            ),
                            const SizedBox(width: AppSpacing.sm),
                            Expanded(
                              child: Text(
                                _error!,
                                style: AppTypography.body.copyWith(
                                  color: AppColors.error,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            // Keep the next step reachable, including with the keyboard open.
            // The scaffold already resizes the body for the keyboard.
            Container(
              padding: EdgeInsets.fromLTRB(
                pagePadding.left,
                AppSpacing.md,
                pagePadding.right,
                AppSpacing.md,
              ),
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: AppColors.borderSubtle)),
              ),
              child: PButton(
                text: _isSaving ? 'Saving...'.tr : 'Continue'.tr,
                onPressed: _canProceed() && !_isSaving ? _proceed : null,
                variant: PButtonVariant.primary,
                size: PButtonSize.large,
                isLoading: _isSaving,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
