// Unlock Screen - Enter passphrase to unlock wallet

import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../ui/atoms/p_icon.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../design/deep_space_theme.dart';
import '../../core/ffi/ffi_bridge.dart';
import '../../ui/atoms/p_button.dart';
import '../../ui/atoms/p_input.dart';
import '../../ui/organisms/p_app_bar.dart';
import '../../ui/organisms/p_scaffold.dart';
import '../../ui/organisms/p_page_body.dart';
import '../../core/providers/wallet_providers.dart';
import '../../features/settings/providers/preferences_providers.dart';
import '../../core/security/biometric_auth.dart';
import '../../core/security/passphrase_cache.dart';
import '../../core/security/app_authentication_session.dart';
import '../../core/i18n/arb_text_localizer.dart';
import '../send/send_draft.dart';

/// Unlock screen for entering passphrase
class UnlockScreen extends ConsumerStatefulWidget {
  const UnlockScreen({super.key, this.redirectTo});

  final String? redirectTo;

  @override
  ConsumerState<UnlockScreen> createState() => _UnlockScreenState();
}

class _UnlockScreenState extends ConsumerState<UnlockScreen> {
  final _passphraseController = TextEditingController();
  final _formKey = GlobalKey<FormState>();
  bool _obscurePassphrase = true;
  bool _isUnlocking = false;
  bool _isBiometricUnlocking = false;
  String? _error;
  bool _biometricAttempted = false;

  bool get _isAuthenticating => _isUnlocking || _isBiometricUnlocking;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _tryAutoBiometricUnlock();
    });
  }

  @override
  void dispose() {
    _passphraseController.dispose();
    super.dispose();
  }

  Future<void> _unlock() async {
    // Keyboard submission must not start another attempt behind a native prompt.
    if (_isAuthenticating) return;
    if (!_formKey.currentState!.validate()) {
      return;
    }

    final session = ref.read(appUnlockedProvider.notifier);
    int generation;
    try {
      generation = session.beginAuthentication();
    } on AppAuthenticationInterrupted {
      return;
    }
    setState(() {
      _isUnlocking = true;
      _error = null;
    });

    try {
      final unlockApp = ref.read(unlockAppProvider);
      await unlockApp(
        _passphraseController.text,
        sessionGeneration: generation,
      );
      if (!mounted || !session.isCurrentAuthentication(generation)) return;
      final isDecoy = await FfiBridge.isDecoyMode();
      if (!mounted || !session.isCurrentAuthentication(generation)) return;
      if (isDecoy) {
        try {
          await PassphraseCache.clear();
        } catch (e) {
          debugPrint('Failed to clear passphrase cache in decoy mode: $e');
        }
      } else {
        final biometricsEnabled = await _resolveBiometricsEnabled();
        if (!mounted || !session.isCurrentAuthentication(generation)) return;
        if (biometricsEnabled) {
          final hasWrapped = await PassphraseCache.exists();
          if (!mounted || !session.isCurrentAuthentication(generation)) return;
          if (!hasWrapped) {
            try {
              await PassphraseCache.store(_passphraseController.text);
            } catch (e) {
              debugPrint('Failed to initialize biometric passphrase cache: $e');
              try {
                await ref
                    .read(biometricsEnabledProvider.notifier)
                    .setEnabled(enabled: false);
              } catch (disableError) {
                debugPrint(
                  'Failed to disable biometrics after cache init failure: $disableError',
                );
              }
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      'Biometrics were turned off because secure setup failed. '
                              'Re-enable in Settings after retrying.'
                          .tr,
                    ),
                    behavior: SnackBarBehavior.floating,
                  ),
                );
              }
            }
          }
        }
      }

      await _navigateAfterUnlock(generation);
    } on AppAuthenticationInterrupted {
      // Screen locking cancels this attempt; it is not a bad passphrase.
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = 'Invalid passphrase. Please try again.'.tr;
          _isUnlocking = false;
        });
      }
    } finally {
      if (mounted) {
        setState(() => _isUnlocking = false);
        if (!_biometricAttempted && ref.read(appAuthenticationReadyProvider)) {
          unawaited(_tryAutoBiometricUnlock());
        }
      }
    }
  }

  Future<void> _tryAutoBiometricUnlock() async {
    if (_biometricAttempted ||
        _isUnlocking ||
        _isBiometricUnlocking ||
        ref.read(appUnlockedProvider) ||
        !ref.read(appAuthenticationReadyProvider)) {
      return;
    }
    final session = ref.read(appUnlockedProvider.notifier);
    int generation;
    try {
      generation = session.beginAuthentication();
    } on AppAuthenticationInterrupted {
      return;
    }

    // Resolve both checks in parallel so the auth prompt can appear sooner.
    final biometricsEnabledFuture = _resolveBiometricsEnabled();
    final hasWrappedFuture = PassphraseCache.exists();

    if (!await biometricsEnabledFuture) {
      return;
    }

    final hasWrapped = await hasWrappedFuture;
    if (!mounted || !session.isCurrentAuthentication(generation)) return;
    if (!hasWrapped) {
      debugPrint(
        'Biometrics enabled but no cached passphrase is available for auto-unlock.',
      );
      return;
    }

    _biometricAttempted = true;
    await _unlockWithBiometrics(
      silentFailure: true,
      sessionGeneration: generation,
    );
  }

  Future<bool> _resolveBiometricsEnabled() async {
    if (ref.read(biometricsEnabledProvider)) {
      return true;
    }
    try {
      return await ref
          .read(biometricsEnabledProvider.notifier)
          .readPersistedValue();
    } catch (e) {
      debugPrint('Failed to resolve persisted biometrics preference: $e');
      return false;
    }
  }

  Future<void> _unlockWithBiometrics({
    bool silentFailure = false,
    int? sessionGeneration,
  }) async {
    if (_isAuthenticating) return;
    final session = ref.read(appUnlockedProvider.notifier);
    int generation;
    try {
      generation = sessionGeneration ?? session.beginAuthentication();
    } on AppAuthenticationInterrupted {
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _isBiometricUnlocking = true;
      if (!silentFailure) {
        _error = null;
      }
    });

    try {
      if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
        final authenticated = await BiometricAuth.authenticate(
          reason: 'Unlock your wallet'.tr,
          biometricOnly: true,
        );
        if (!authenticated) {
          return;
        }
      }
      if (!mounted || !session.isCurrentAuthentication(generation)) return;

      String? cached;
      try {
        cached = await PassphraseCache.read();
      } catch (e) {
        debugPrint('Failed to read cached passphrase for biometric unlock: $e');
        if (mounted && !silentFailure) {
          setState(() {
            _error =
                'Secure biometric data is unavailable. Use passphrase unlock.'
                    .tr;
          });
        }
        return;
      }
      if (!mounted || !session.isCurrentAuthentication(generation)) return;

      if (cached == null || cached.isEmpty) {
        return;
      }

      final unlockApp = ref.read(unlockAppProvider);
      await unlockApp(cached, sessionGeneration: generation);

      await _navigateAfterUnlock(generation);
    } on AppAuthenticationInterrupted {
      // A native biometric reply from an older lock session is discarded.
    } catch (e) {
      if (mounted && !silentFailure) {
        setState(() {
          _error = 'Biometric unlock failed. Use your passphrase instead.'.tr;
        });
      }
    } finally {
      if (mounted) {
        setState(() => _isBiometricUnlocking = false);
        if (!_biometricAttempted && ref.read(appAuthenticationReadyProvider)) {
          unawaited(_tryAutoBiometricUnlock());
        }
      }
    }
  }

  Future<void> _navigateAfterUnlock(int generation) async {
    final session = ref.read(appUnlockedProvider.notifier);
    bool stillAuthenticated() =>
        mounted &&
        session.isCurrentAuthentication(generation) &&
        session.unlocked;
    if (!mounted || !stillAuthenticated()) return;
    bool hasWallets = true;
    try {
      ref.invalidate(walletsProvider);
      final wallets = await ref.read(walletsProvider.future);
      if (!mounted || !stillAuthenticated()) return;
      hasWallets = wallets.isNotEmpty;
    } catch (e) {
      debugPrint('Failed to read wallets after unlock: $e');
    }

    if (!mounted || !stillAuthenticated()) return;
    if (!hasWallets) {
      // Fall back to coarse existence check if wallet listing is empty or
      // unavailable right after unlock to avoid false onboarding redirects.
      ref.invalidate(walletsExistProvider);
      hasWallets = await ref.read(walletsExistProvider.future);
    }

    if (!mounted || !stillAuthenticated()) return;

    final drafts = ref.read(sendDraftStoreProvider);
    if (!hasWallets) {
      drafts.pending = null;
      final redirect = widget.redirectTo;
      if (redirect != null &&
          redirect.isNotEmpty &&
          redirect.startsWith('/onboarding/') &&
          !ref.read(decoyModeProvider)) {
        context.go(redirect);
      } else {
        context.go('/onboarding/welcome');
      }
      return;
    }

    final redirect = widget.redirectTo;
    // Provisioning may have finished while the app was locked. Do not
    // offer to create another wallet from the same backup.
    if (redirect != null &&
        redirect.isNotEmpty &&
        redirect != '/onboarding/seed-confirm' &&
        redirect != '/onboarding/seed-display') {
      drafts.pending = null;
      context.go(redirect);
      return;
    }

    final draft = drafts.pending;
    if (draft != null && !ref.read(decoyModeProvider)) {
      WalletId? walletId;
      try {
        walletId = await FfiBridge.getActiveWallet();
      } catch (_) {
        // A draft can only be restored once its wallet has been identified.
      }
      if (!mounted || !stillAuthenticated()) return;
      if (identical(drafts.pending, draft) &&
          !ref.read(decoyModeProvider) &&
          walletId == draft.walletId) {
        context.go('/send', extra: resumeSendDraft);
        return;
      }
    }
    drafts.pending = null;

    ref.invalidate(walletsExistProvider);
    final walletsExist = await ref.read(walletsExistProvider.future);
    if (!mounted || !stillAuthenticated()) return;
    context.go(walletsExist ? '/home' : '/onboarding/welcome');
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<bool>(appAuthenticationReadyProvider, (_, ready) {
      if (ready) {
        _tryAutoBiometricUnlock();
      } else {
        _passphraseController.clear();
        _biometricAttempted = false;
      }
    });
    // Listen for biometrics changes
    ref.listen<bool>(biometricsEnabledProvider, (previous, next) {
      if (next && !_biometricAttempted) {
        _tryAutoBiometricUnlock();
      }
    });

    return PScaffold(
      title: 'Unlock Wallet'.tr,
      appBar: PAppBar(
        title: 'Unlock Wallet'.tr,
        subtitle: 'Enter your passphrase to access your wallets'.tr,
        showBackButton: false,
      ),
      body: PPageBody(
        maxWidth: 600,
        builder: (context, pagePadding) => LayoutBuilder(
          builder: (context, constraints) {
            final isCompactHeight = constraints.maxHeight < 760;
            final verticalPadding = isCompactHeight
                ? AppSpacing.lg
                : AppSpacing.xl;
            final contentPadding = pagePadding.copyWith(
              top: verticalPadding,
              bottom: verticalPadding,
            );
            final minContentHeight =
                constraints.maxHeight > contentPadding.vertical
                ? constraints.maxHeight - contentPadding.vertical
                : 0.0;
            final iconSize = isCompactHeight ? 52.0 : 64.0;
            final iconSpacing = isCompactHeight ? AppSpacing.lg : AppSpacing.xl;
            final titleSpacing = isCompactHeight
                ? AppSpacing.xs
                : AppSpacing.sm;
            final sectionSpacing = isCompactHeight
                ? AppSpacing.lg
                : AppSpacing.xl;
            return SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.manual,
              padding: contentPadding,
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: minContentHeight),
                child: Form(
                  key: _formKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        height: isCompactHeight ? AppSpacing.lg : AppSpacing.xl,
                      ),

                      Semantics(
                        image: true,
                        label: 'Stashi Wallet logo'.tr,
                        child: Image.asset(
                          'assets/icons/stashi-wallet-logo.png',
                          width: iconSize,
                          height: iconSize,
                          fit: BoxFit.contain,
                          color: AppColors.textPrimary,
                          colorBlendMode: BlendMode.srcIn,
                          excludeFromSemantics: true,
                        ),
                      ),

                      SizedBox(height: iconSpacing),

                      // Title
                      Text(
                        'Enter Passphrase'.tr,
                        style: AppTypography.h2.copyWith(
                          color: AppColors.textPrimary,
                          letterSpacing: -0.7,
                        ),
                        textAlign: TextAlign.center,
                      ),

                      SizedBox(height: titleSpacing),

                      // Subtitle
                      Text(
                        'Enter your passphrase to unlock and access your wallets'
                            .tr,
                        style: AppTypography.body.copyWith(
                          color: AppColors.textSecondary,
                        ),
                        textAlign: TextAlign.center,
                      ),

                      SizedBox(height: sectionSpacing),

                      // Passphrase input
                      PInput(
                        controller: _passphraseController,
                        label: 'Passphrase'.tr,
                        hint: 'Enter your passphrase'.tr,
                        obscureText: _obscurePassphrase,
                        enabled: !_isAuthenticating,
                        sensitive: true,
                        autocorrect: false,
                        enableSuggestions: false,
                        textInputAction: TextInputAction.done,
                        onSubmitted: _isAuthenticating
                            ? null
                            : (_) => _unlock(),
                        suffixIcon: IconButton(
                          tooltip: _obscurePassphrase
                              ? 'Show passphrase'.tr
                              : 'Hide passphrase'.tr,
                          icon: PIcon(
                            _obscurePassphrase
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                            color: AppColors.textSecondary,
                          ),
                          onPressed: _isAuthenticating
                              ? null
                              : () {
                                  setState(() {
                                    _obscurePassphrase = !_obscurePassphrase;
                                  });
                                },
                        ),
                        validator: (value) {
                          if (value == null || value.isEmpty) {
                            return 'Please enter your passphrase'.tr;
                          }
                          return null;
                        },
                      ),

                      const SizedBox(height: AppSpacing.md),

                      // Error message
                      if (_error != null)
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
                                size: 20,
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

                      SizedBox(height: sectionSpacing),

                      // Unlock button
                      // The operating system owns the authentication prompt.
                      // Keep feedback inline rather than darkening only the
                      // constrained form behind the native dialog.
                      Semantics(
                        liveRegion: _isBiometricUnlocking,
                        child: PButton(
                          text: _isBiometricUnlocking
                              ? 'Authenticating...'.tr
                              : 'Unlock'.tr,
                          onPressed: _isAuthenticating ? null : _unlock,
                          variant: PButtonVariant.primary,
                          size: PButtonSize.large,
                          isLoading: _isAuthenticating,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
