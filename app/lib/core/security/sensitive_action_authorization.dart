import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/tokens/colors.dart';
import '../../design/tokens/spacing.dart';
import '../../design/tokens/typography.dart';
import '../../features/settings/providers/preferences_providers.dart';
import '../../ui/atoms/p_button.dart';
import '../../ui/atoms/p_input.dart';
import '../ffi/ffi_bridge.dart';
import '../i18n/arb_text_localizer.dart';
import '../providers/wallet_providers.dart';
import 'app_authentication_session.dart';
import 'biometric_auth.dart';

/// Authorization token bound to the unlocked app session generation and decoy
/// mode that were active when the user approved a sensitive operation.
///
/// Callers must revalidate this token across asynchronous boundaries and
/// immediately before presenting sensitive material or mutating keys.
class SensitiveActionAuthorization {
  const SensitiveActionAuthorization._({
    required this.isDecoy,
    required this.sessionGeneration,
  });

  /// Whether the app was in decoy mode when authorization succeeded.
  final bool isDecoy;

  /// Authentication session generation active when authorization succeeded.
  final int sessionGeneration;

  /// Returns `true` only if the app remains unlocked, foregrounded, on the
  /// same authentication generation, and in the same real/decoy mode.
  bool isStillValid(ProviderContainer container) {
    final session = container.read(appUnlockedProvider.notifier);
    if (!session.unlocked) return false;
    if (!session.isCurrentAuthentication(sessionGeneration)) return false;
    if (container.read(decoyModeProvider) != isDecoy) return false;
    return true;
  }

  /// Returns `true` when [isStillValid] holds and, for non-decoy sessions,
  /// [walletId] has not been removed from the loaded wallet registry snapshot.
  bool isStillValidForWallet(ProviderContainer container, WalletId walletId) {
    if (!isStillValid(container)) return false;
    if (isDecoy) return true;
    final wallets = container.read(walletsProvider);
    if (wallets case AsyncData(:final value)) {
      if (!value.any((wallet) => wallet.id == walletId)) {
        return false;
      }
    }
    return true;
  }
}

/// Authorizes a sensitive wallet or key operation using biometrics (if enabled
/// and available) or the local app passphrase.
///
/// Purpose: Single shared gate for sensitive key export and key removal flows,
/// owning biometric fallback, passphrase verification, decoy behavior, and
/// session-generation binding.
/// Inputs: Surviving [context] and localized biometric prompt [reason].
/// Outputs: A session-bound [SensitiveActionAuthorization] on success, or
/// `null` if cancelled, denied, or interrupted by lock/mode change.
/// Side effects: Prompts OS biometric dialog or modal passphrase dialog.
Future<SensitiveActionAuthorization?> authorizeSensitiveAction(
  BuildContext context, {
  required String reason,
}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final session = container.read(appUnlockedProvider.notifier);
  if (!session.unlocked) return null;

  final initialDecoy = container.read(decoyModeProvider);
  int generation;
  try {
    generation = session.beginAuthentication();
  } on AppAuthenticationInterrupted {
    return null;
  }

  bool stillAuthorized() =>
      context.mounted &&
      session.unlocked &&
      session.isCurrentAuthentication(generation) &&
      container.read(decoyModeProvider) == initialDecoy;

  if (initialDecoy) {
    return stillAuthorized()
        ? SensitiveActionAuthorization._(
            isDecoy: true,
            sessionGeneration: generation,
          )
        : null;
  }

  var biometricsEnabled = container.read(biometricsEnabledProvider);
  if (!biometricsEnabled) {
    try {
      biometricsEnabled = await container
          .read(biometricsEnabledProvider.notifier)
          .readPersistedValue();
    } catch (_) {
      // Preference read failures fall back to passphrase verification.
    }
  }
  if (!stillAuthorized()) return null;

  var biometricAvailable = false;
  if (biometricsEnabled) {
    try {
      biometricAvailable = await container.read(
        biometricAvailabilityProvider.future,
      );
    } catch (_) {
      biometricAvailable = false;
    }
  }
  if (!stillAuthorized()) return null;

  if (biometricsEnabled && biometricAvailable) {
    try {
      final authenticated = await BiometricAuth.authenticate(
        reason: reason,
        biometricOnly: true,
      );
      if (!stillAuthorized()) return null;
      if (authenticated) {
        return SensitiveActionAuthorization._(
          isDecoy: false,
          sessionGeneration: generation,
        );
      }
    } catch (_) {
      // Fall back to passphrase verification dialog.
    }
  }

  if (!context.mounted || !stillAuthorized()) return null;
  final verified = await showDialog<bool>(
    context: context,
    barrierDismissible: true,
    barrierColor: AppColors.of(context).backgroundOverlay,
    builder: (_) => _SensitiveActionPassphraseDialog(
      sessionGeneration: generation,
      initialDecoy: initialDecoy,
    ),
  );
  if (verified != true || !context.mounted || !stillAuthorized()) return null;
  return SensitiveActionAuthorization._(
    isDecoy: false,
    sessionGeneration: generation,
  );
}

class _SensitiveActionPassphraseDialog extends ConsumerStatefulWidget {
  const _SensitiveActionPassphraseDialog({
    required this.sessionGeneration,
    required this.initialDecoy,
  });

  final int sessionGeneration;
  final bool initialDecoy;

  @override
  ConsumerState<_SensitiveActionPassphraseDialog> createState() =>
      _SensitiveActionPassphraseDialogState();
}

class _SensitiveActionPassphraseDialogState
    extends ConsumerState<_SensitiveActionPassphraseDialog> {
  final _controller = TextEditingController();
  bool _isVerifying = false;
  bool _closed = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  bool _sessionStillValid() {
    final session = ref.read(appUnlockedProvider.notifier);
    return session.unlocked &&
        session.isCurrentAuthentication(widget.sessionGeneration) &&
        ref.read(decoyModeProvider) == widget.initialDecoy;
  }

  void _closeWith(bool result) {
    if (_closed || !mounted) return;
    _closed = true;
    _controller.clear();
    Navigator.of(context).pop(result);
  }

  Future<void> _verify() async {
    if (!_sessionStillValid()) {
      _closeWith(false);
      return;
    }
    // Credentials are byte-exact; preserve leading/trailing spaces.
    final passphrase = _controller.text;
    if (passphrase.isEmpty) {
      setState(() => _error = 'Enter your passphrase'.tr);
      return;
    }
    setState(() {
      _isVerifying = true;
      _error = null;
    });
    try {
      final ok = await FfiBridge.verifyAppPassphrase(passphrase);
      if (!mounted) return;
      if (!_sessionStillValid()) {
        _closeWith(false);
        return;
      }
      if (ok) {
        _closeWith(true);
        return;
      }
      setState(() {
        _error = 'Passphrase is incorrect'.tr;
        _isVerifying = false;
      });
    } catch (_) {
      if (!mounted) return;
      if (!_sessionStillValid()) {
        _closeWith(false);
        return;
      }
      setState(() {
        _error = 'Unable to verify passphrase'.tr;
        _isVerifying = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<bool>(appUnlockedProvider, (_, unlocked) {
      if (!unlocked) _closeWith(false);
    });
    ref.listen<bool>(decoyModeProvider, (_, isDecoy) {
      if (isDecoy != widget.initialDecoy) _closeWith(false);
    });

    final colors = AppColors.of(context);
    return Dialog(
      backgroundColor: colors.backgroundElevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(PSpacing.radiusXL),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Padding(
          padding: const EdgeInsets.all(PSpacing.dialogPadding),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Verify passphrase'.tr,
                style: PTypography.heading4(color: colors.textPrimary),
              ),
              const SizedBox(height: PSpacing.sm),
              Text(
                'Enter your app passphrase to continue.'.tr,
                style: PTypography.bodySmall(color: colors.textSecondary),
              ),
              const SizedBox(height: PSpacing.md),
              PInput(
                controller: _controller,
                label: 'Passphrase'.tr,
                hint: 'Enter your wallet passphrase'.tr,
                obscureText: true,
                sensitive: true,
                autofocus: true,
                enabled: !_isVerifying,
                errorText: _error,
                onSubmitted: (_) => _verify(),
              ),
              const SizedBox(height: PSpacing.lg),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: PSpacing.sm,
                runSpacing: PSpacing.sm,
                children: [
                  PButton(
                    onPressed: _isVerifying ? null : () => _closeWith(false),
                    variant: PButtonVariant.outline,
                    text: 'Cancel'.tr,
                  ),
                  PButton(
                    onPressed: _isVerifying ? null : _verify,
                    loading: _isVerifying,
                    text: 'Verify'.tr,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
