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

/// Approval for one wallet in the current authentication session.
///
/// Revalidate after asynchronous work and before displaying or mutating keys.
final class SensitiveActionAuthorization {
  const SensitiveActionAuthorization._({
    required this.walletId,
    required this.isDecoy,
    required this.sessionGeneration,
  });

  final WalletId walletId;
  final bool isDecoy;
  final int sessionGeneration;

  bool isStillValidForWallet(ProviderContainer container, WalletId target) {
    if (target != walletId) return false;
    final session = container.read(appUnlockedProvider.notifier);
    if (!session.unlocked ||
        !session.isCurrentAuthentication(sessionGeneration)) {
      return false;
    }
    if (container.read(decoyModeProvider) != isDecoy) return false;
    if (isDecoy) return true;

    // Refreshing and failed lookups can retain an earlier list of wallets.
    final wallets = container.read(walletsProvider);
    return !wallets.isLoading &&
        !wallets.hasError &&
        wallets.value?.any((wallet) => wallet.id == target) == true;
  }
}

/// Authorizes a key export or removal for [walletId] in the current session.
Future<SensitiveActionAuthorization?> authorizeSensitiveAction(
  BuildContext context, {
  required WalletId walletId,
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

  final authorization = SensitiveActionAuthorization._(
    walletId: walletId,
    isDecoy: initialDecoy,
    sessionGeneration: generation,
  );
  bool stillAuthorized() =>
      context.mounted &&
      authorization.isStillValidForWallet(container, walletId);

  if (initialDecoy) return stillAuthorized() ? authorization : null;

  // A cold registry must resolve before we can establish wallet membership.
  try {
    await container.read(walletsProvider.future);
  } catch (_) {
    if (context.mounted &&
        session.isCurrentAuthentication(generation) &&
        !container.read(decoyModeProvider)) {
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text('Could not load wallets.'.tr)));
    }
    return null;
  }
  if (!stillAuthorized()) return null;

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
      if (authenticated) return authorization;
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
  return verified == true && stillAuthorized() ? authorization : null;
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
