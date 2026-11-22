import 'package:material_ui/material_ui.dart';

import '../../core/i18n/arb_text_localizer.dart';
import '../../core/security/passphrase_policy.dart';
import '../../design/deep_space_theme.dart';
import '../atoms/p_icon.dart';

/// Shared advice for choosing a new credential, never for unlocking a wallet.
class PassphraseFeedback extends StatelessWidget {
  const PassphraseFeedback({required this.passphrase, super.key});

  final String passphrase;

  @override
  Widget build(BuildContext context) {
    final strength = AppPassphrasePolicy.strength(passphrase);
    final (colour, label) = switch (strength) {
      PassphraseStrength.weak => (AppColors.error, 'Weak'.tr),
      PassphraseStrength.fair => (AppColors.warning, 'Fair'.tr),
      PassphraseStrength.good => (AppColors.accentSecondary, 'Good'.tr),
      PassphraseStrength.strong => (AppColors.success, 'Strong'.tr),
      PassphraseStrength.veryStrong => (
        AppColors.accentPrimary,
        'Very strong'.tr,
      ),
    };
    final guidance = passphrase.isEmpty
        ? 'Use several unrelated words or a long, unique passphrase.'.tr
        : !AppPassphrasePolicy.hasMinimumLength(passphrase)
        ? 'Make it longer to meet the minimum length.'.tr
        : AppPassphrasePolicy.isPalindrome(passphrase)
        ? 'Choose a passphrase that does not read the same backwards.'.tr
        : 'Minimum requirements met. A longer, unpredictable passphrase is safer.'
              .tr;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (passphrase.isNotEmpty) ...[
          Row(
            children: [
              Expanded(
                child: Semantics(
                  label: 'Passphrase strength'.tr,
                  value: label,
                  excludeSemantics: true,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: (strength.index + 1) / 5,
                      backgroundColor: AppColors.surfaceElevated,
                      valueColor: AlwaysStoppedAnimation<Color>(colour),
                      minHeight: 6,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Flexible(
                child: Text(
                  label,
                  style: AppTypography.caption.copyWith(
                    color: colour,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
        ],
        Text(
          guidance,
          style: AppTypography.bodySmall.copyWith(
            color: AppColors.textSecondary,
          ),
        ),
        const _PassphraseGuidance(),
      ],
    );
  }
}

class _PassphraseGuidance extends StatefulWidget {
  const _PassphraseGuidance();

  @override
  State<_PassphraseGuidance> createState() => _PassphraseGuidanceState();
}

class _PassphraseGuidanceState extends State<_PassphraseGuidance> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    return ExpansionTile(
      onExpansionChanged: (expanded) => setState(() => _expanded = expanded),
      tilePadding: EdgeInsets.zero,
      childrenPadding: const EdgeInsets.only(bottom: AppSpacing.sm),
      shape: const Border(),
      collapsedShape: const Border(),
      title: Text(
        'Passphrase guidance'.tr,
        style: AppTypography.bodySmall.copyWith(color: AppColors.textSecondary),
      ),
      trailing: AnimatedRotation(
        key: const Key('passphrase-guidance-chevron'),
        turns: _expanded ? 0.5 : 0,
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 180),
        child: PIcon(
          Icons.expand_more,
          size: 18,
          color: AppColors.textTertiary,
        ),
      ),
      children: [
        Text(
          'Aim for at least 16 characters or several unrelated words. Do not reuse a password from another service. The strength rating is guidance, not a guarantee of security.'
              .tr,
          style: AppTypography.bodySmall.copyWith(
            color: AppColors.textSecondary,
          ),
        ),
      ],
    );
  }
}
