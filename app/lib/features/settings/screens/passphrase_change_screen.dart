// Passphrase change screen

import 'package:material_ui/material_ui.dart';

import '../../../ui/atoms/p_icon.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/ffi/ffi_bridge.dart';
import '../../../core/providers/wallet_providers.dart';
import '../../../core/security/app_authentication_session.dart';
import '../../../core/security/biometric_auth.dart';
import '../../../core/security/passphrase_cache.dart';
import '../../../core/security/passphrase_policy.dart';
import '../../../design/deep_space_theme.dart';
import '../../../features/settings/providers/preferences_providers.dart';
import '../../../ui/atoms/p_button.dart';
import '../../../ui/atoms/p_input.dart';
import '../../../ui/molecules/p_card.dart';
import '../../../ui/molecules/passphrase_feedback.dart';
import '../../../ui/organisms/p_app_bar.dart';
import '../../../ui/organisms/p_page_body.dart';
import '../../../ui/organisms/p_scaffold.dart';
import '../../../core/i18n/arb_text_localizer.dart';

enum _AuthMethod { passphrase, biometrics }

class PassphraseChangeScreen extends ConsumerStatefulWidget {
  const PassphraseChangeScreen({super.key});

  @override
  ConsumerState<PassphraseChangeScreen> createState() =>
      _PassphraseChangeScreenState();
}

class _PassphraseChangeScreenState
    extends ConsumerState<PassphraseChangeScreen> {
  final _currentController = TextEditingController();
  final _newController = TextEditingController();
  final _confirmController = TextEditingController();

  bool _authenticated = false;
  _AuthMethod? _authMethod;
  bool _isVerifying = false;
  bool _isSaving = false;
  bool _obscureCurrent = true;
  bool _obscureNew = true;
  bool _obscureConfirm = true;
  String? _error;
  bool _passwordsMatch = false;

  @override
  void initState() {
    super.initState();
    _newController.addListener(_onNewPassphraseChanged);
    _confirmController.addListener(_onConfirmChanged);
  }

  @override
  void dispose() {
    _currentController.dispose();
    _newController.dispose();
    _confirmController.dispose();
    super.dispose();
  }

  void _onNewPassphraseChanged() {
    setState(() {
      _passwordsMatch = _newController.text == _confirmController.text;
    });
  }

  void _onConfirmChanged() {
    setState(() {
      _passwordsMatch = _newController.text == _confirmController.text;
    });
  }

  bool get _canSave {
    return AppPassphrasePolicy.acceptsNewPassphrase(_newController.text) &&
        _passwordsMatch;
  }

  Future<void> _verifyCurrentPassphrase() async {
    if (_isVerifying) return;
    if (_currentController.text.trim().isEmpty) {
      setState(() => _error = 'Enter your current passphrase.'.tr);
      return;
    }

    setState(() {
      _isVerifying = true;
      _error = null;
    });

    try {
      final isValid = await FfiBridge.verifyAppPassphrase(
        _currentController.text,
      );
      if (!isValid) {
        setState(() => _error = 'Current passphrase is incorrect.'.tr);
        return;
      }

      setState(() {
        _authenticated = true;
        _authMethod = _AuthMethod.passphrase;
      });
    } catch (e) {
      setState(() => _error = 'Unable to verify passphrase.'.tr);
    } finally {
      if (mounted) {
        setState(() => _isVerifying = false);
      }
    }
  }

  Future<void> _authenticateBiometric() async {
    if (_isVerifying) return;
    setState(() {
      _isVerifying = true;
      _error = null;
    });

    try {
      final authenticated = await BiometricAuth.authenticate(
        reason: 'Authorize passphrase change'.tr,
        biometricOnly: true,
      );
      if (!authenticated) {
        setState(() => _error = 'Biometric authentication was cancelled.'.tr);
        return;
      }

      setState(() {
        _authenticated = true;
        _authMethod = _AuthMethod.biometrics;
      });
    } on BiometricException catch (e) {
      setState(() => _error = e.message);
    } catch (_) {
      setState(() => _error = 'Unable to verify passphrase.'.tr);
    } finally {
      if (mounted) {
        setState(() => _isVerifying = false);
      }
    }
  }

  Future<void> _savePassphrase() async {
    if (!_canSave || _isSaving || !ref.read(appAuthenticationReadyProvider)) {
      return;
    }

    final session = ref.read(appUnlockedProvider.notifier);
    if (!session.unlocked) return;
    final generation = session.beginAuthentication();
    final currentPassphrase = _currentController.text;
    final newPassphrase = _newController.text;
    final biometricsEnabled = ref.read(biometricsEnabledProvider);
    final biometrics = ref.read(biometricsEnabledProvider.notifier);

    setState(() {
      _isSaving = true;
      _error = null;
    });

    try {
      // Rekeying is already authorized and may finish after a screen lock.
      // Include its credential/cache publication in the same cleanup ordering
      // as unlock, without aborting a database rekey halfway through.
      await session.authenticate(generation, () async {
        if (_authMethod == _AuthMethod.biometrics) {
          await FfiBridge.changeAppPassphraseWithCached(
            newPassphrase: newPassphrase,
          );
        } else {
          await FfiBridge.changeAppPassphrase(
            currentPassphrase: currentPassphrase,
            newPassphrase: newPassphrase,
          );
        }

        if (biometricsEnabled) {
          try {
            await PassphraseCache.store(newPassphrase);
          } catch (e) {
            debugPrint(
              'Failed to refresh wrapped passphrase cache after passphrase change: $e',
            );
            try {
              await biometrics.setEnabled(enabled: false);
            } catch (disableError) {
              debugPrint(
                'Failed to disable biometrics after cache refresh failure: $disableError',
              );
            }
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    'Passphrase updated. Biometrics were turned off because secure setup failed.'
                        .tr,
                  ),
                  behavior: SnackBarBehavior.floating,
                ),
              );
            }
          }
        }
      });

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Passphrase updated.'.tr),
            backgroundColor: AppColors.successBackground,
            behavior: SnackBarBehavior.floating,
          ),
        );
        context.pop();
      }
    } on AppAuthenticationInterrupted {
      // The new passphrase may be saved; the locked app requires fresh auth.
    } catch (e) {
      if (mounted) setState(() => _error = 'Passphrase update failed.'.tr);
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  Widget _actionButton({required Widget child, required bool isDesktop}) {
    if (!isDesktop) {
      return child;
    }
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: child,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final biometricsEnabled = ref.watch(biometricsEnabledProvider);
    final biometricAvailable = ref
        .watch(biometricAvailabilityProvider)
        .maybeWhen(data: (available) => available, orElse: () => false);
    final showBiometric = biometricsEnabled && biometricAvailable;
    final isDesktop = AppSpacing.isDesktop(MediaQuery.of(context).size.width);

    return PScaffold(
      title: 'Change passphrase'.tr,
      appBar: PAppBar(
        title: 'Change passphrase'.tr,
        subtitle: 'Update your app unlock passphrase'.tr,
        showBackButton: true,
      ),
      body: PPageBody(
        maxWidth: 760,
        builder: (context, padding) => SingleChildScrollView(
          padding: padding.copyWith(
            top: AppSpacing.xl,
            bottom: AppSpacing.xl + MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: isDesktop ? 760 : 640),
              child: PCard(
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.lg),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (!_authenticated) ...[
                        Text(
                          'Verify your identity'.tr,
                          style: AppTypography.h2.copyWith(
                            color: AppColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.sm),
                        Text(
                          'Confirm with biometrics or your current passphrase.'
                              .tr,
                          style: AppTypography.body.copyWith(
                            color: AppColors.textSecondary,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.xl),
                        if (showBiometric) ...[
                          _actionButton(
                            isDesktop: isDesktop,
                            child: PButton(
                              text: 'Use biometrics'.tr,
                              onPressed: _isVerifying
                                  ? null
                                  : _authenticateBiometric,
                              variant: PButtonVariant.primary,
                              size: PButtonSize.large,
                              isLoading: _isVerifying,
                            ),
                          ),
                          const SizedBox(height: AppSpacing.lg),
                          Text(
                            'Or verify with passphrase'.tr,
                            style: AppTypography.caption.copyWith(
                              color: AppColors.textSecondary,
                            ),
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: AppSpacing.md),
                        ],
                        PInput(
                          controller: _currentController,
                          label: 'Current passphrase'.tr,
                          hint: 'Enter your current passphrase'.tr,
                          obscureText: _obscureCurrent,
                          sensitive: true,
                          suffixIcon: IconButton(
                            tooltip: _obscureCurrent
                                ? 'Show passphrase'.tr
                                : 'Hide passphrase'.tr,
                            icon: PIcon(
                              _obscureCurrent
                                  ? Icons.visibility_outlined
                                  : Icons.visibility_off_outlined,
                              color: AppColors.textSecondary,
                            ),
                            onPressed: () {
                              setState(
                                () => _obscureCurrent = !_obscureCurrent,
                              );
                            },
                          ),
                        ),
                        const SizedBox(height: AppSpacing.md),
                        _actionButton(
                          isDesktop: isDesktop,
                          child: PButton(
                            text: 'Continue'.tr,
                            onPressed: _isVerifying
                                ? null
                                : _verifyCurrentPassphrase,
                            variant: PButtonVariant.primary,
                            size: PButtonSize.large,
                            isLoading: _isVerifying,
                          ),
                        ),
                      ] else ...[
                        Text(
                          'Choose a new passphrase'.tr,
                          style: AppTypography.h2.copyWith(
                            color: AppColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.sm),
                        Text(
                          'Use a new passphrase that you do not use elsewhere.'
                              .tr,
                          style: AppTypography.body.copyWith(
                            color: AppColors.textSecondary,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.xl),
                        PInput(
                          controller: _newController,
                          label: 'New passphrase'.tr,
                          hint: 'Enter a new passphrase'.tr,
                          obscureText: _obscureNew,
                          sensitive: true,
                          enabled: !_isSaving,
                          suffixIcon: IconButton(
                            tooltip: _obscureNew
                                ? 'Show passphrase'.tr
                                : 'Hide passphrase'.tr,
                            icon: PIcon(
                              _obscureNew
                                  ? Icons.visibility_outlined
                                  : Icons.visibility_off_outlined,
                              color: AppColors.textSecondary,
                            ),
                            onPressed: () {
                              setState(() => _obscureNew = !_obscureNew);
                            },
                          ),
                        ),
                        const SizedBox(height: AppSpacing.sm),
                        PassphraseFeedback(passphrase: _newController.text),
                        const SizedBox(height: AppSpacing.lg),
                        PInput(
                          controller: _confirmController,
                          label: 'Confirm new passphrase'.tr,
                          hint: 'Re-enter to confirm'.tr,
                          obscureText: _obscureConfirm,
                          sensitive: true,
                          enabled: !_isSaving,
                          errorText:
                              _confirmController.text.isNotEmpty &&
                                  !_passwordsMatch
                              ? 'Passphrases do not match'.tr
                              : null,
                          suffixIcon: IconButton(
                            tooltip: _obscureConfirm
                                ? 'Show passphrase'.tr
                                : 'Hide passphrase'.tr,
                            icon: PIcon(
                              _obscureConfirm
                                  ? Icons.visibility_outlined
                                  : Icons.visibility_off_outlined,
                              color: AppColors.textSecondary,
                            ),
                            onPressed: () {
                              setState(
                                () => _obscureConfirm = !_obscureConfirm,
                              );
                            },
                          ),
                        ),
                        const SizedBox(height: AppSpacing.lg),
                        _actionButton(
                          isDesktop: isDesktop,
                          child: PButton(
                            text: 'Update passphrase'.tr,
                            onPressed: _canSave && !_isSaving
                                ? _savePassphrase
                                : null,
                            variant: PButtonVariant.primary,
                            size: PButtonSize.large,
                            isLoading: _isSaving,
                          ),
                        ),
                      ],
                      if (_error != null) ...[
                        const SizedBox(height: AppSpacing.lg),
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
            ),
          ),
        ),
      ),
    );
  }
}
