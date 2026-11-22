// Create or Import wallet screen

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../ui/atoms/p_icon.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../design/deep_space_theme.dart';
import '../../../ui/molecules/p_card.dart';
import '../../../ui/organisms/p_app_bar.dart';
import '../../../ui/organisms/p_scaffold.dart';
import '../../../ui/organisms/p_page_body.dart';
import '../../../core/providers/wallet_providers.dart';
import '../onboarding_flow.dart';
import '../onboarding_security.dart';
import '../widgets/onboarding_progress_indicator.dart';
import '../../../core/i18n/arb_text_localizer.dart';

/// Create or Import screen
class CreateOrImportScreen extends ConsumerStatefulWidget {
  const CreateOrImportScreen({
    super.key,
    this.securityServices = const OnboardingSecurityServices(),
  });

  final OnboardingSecurityServices securityServices;

  @override
  ConsumerState<CreateOrImportScreen> createState() =>
      _CreateOrImportScreenState();
}

class _CreateOrImportScreenState extends ConsumerState<CreateOrImportScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref
          .read(onboardingControllerProvider.notifier)
          .reset(startAt: OnboardingStep.createOrImport);
    });
  }

  @override
  Widget build(BuildContext context) {
    final onboardingState = ref.watch(onboardingControllerProvider);
    final totalSteps = onboardingState.mode == OnboardingMode.import ? 5 : 6;

    return PScaffold(
      title: 'New wallet'.tr,
      appBar: PAppBar(
        title: 'New wallet'.tr,
        subtitle: 'Create or import a wallet'.tr,
        onBack: () {
          ref.read(onboardingControllerProvider.notifier).previousStep();
          context.pop();
        },
      ),
      body: PPageBody(
        maxWidth: 760,
        builder: (context, padding) => SingleChildScrollView(
          padding: padding.copyWith(top: AppSpacing.xl, bottom: AppSpacing.xl),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              OnboardingProgressIndicator(
                currentStep: 1,
                totalSteps: totalSteps,
              ),
              const SizedBox(height: AppSpacing.xxl),
              _SetupOption(
                icon: Icons.add_circle_outline,
                title: 'Create new wallet'.tr,
                subtitle: 'Generate a new secure wallet'.tr,
                primary: true,
                onTap: () async {
                  ref.read(onboardingControllerProvider.notifier)
                    ..reset(startAt: OnboardingStep.createOrImport)
                    ..setMode(OnboardingMode.create)
                    ..nextStep();
                  final hasPassphrase = await widget.securityServices
                      .hasAppPassphrase();
                  final isUnlocked = ref.read(appUnlockedProvider);
                  if (!context.mounted) return;
                  if (hasPassphrase && !isUnlocked) {
                    unawaited(
                      context.push(
                        '/unlock?redirect=/onboarding/backup-warning',
                      ),
                    );
                    return;
                  }
                  if (hasPassphrase) {
                    unawaited(context.push('/onboarding/backup-warning'));
                    return;
                  }
                  unawaited(context.push('/onboarding/passphrase'));
                },
              ),
              const SizedBox(height: AppSpacing.lg),
              _SetupOption(
                icon: Icons.file_download_outlined,
                title: 'Import existing wallet'.tr,
                subtitle: 'Restore from a 12- or 24-word seed phrase'.tr,
                primary: false,
                onTap: () async {
                  ref.read(onboardingControllerProvider.notifier)
                    ..reset(startAt: OnboardingStep.createOrImport)
                    ..setMode(OnboardingMode.import)
                    ..nextStep();
                  final hasPassphrase = await widget.securityServices
                      .hasAppPassphrase();
                  final isUnlocked = ref.read(appUnlockedProvider);
                  if (!context.mounted) return;
                  if (hasPassphrase && !isUnlocked) {
                    unawaited(
                      context.push('/unlock?redirect=/onboarding/import-seed'),
                    );
                    return;
                  }
                  unawaited(context.push('/onboarding/import-seed'));
                },
              ),
              const SizedBox(height: AppSpacing.lg),
              _SetupOption(
                icon: Icons.visibility_outlined,
                title: 'View only'.tr,
                subtitle: 'Import viewing key'.tr,
                primary: false,
                onTap: () async {
                  final controller =
                      ref.read(onboardingControllerProvider.notifier)
                        ..reset(startAt: OnboardingStep.createOrImport)
                        ..setMode(OnboardingMode.watchOnly);
                  final hasPassphrase = await widget.securityServices
                      .hasAppPassphrase();
                  final isUnlocked = ref.read(appUnlockedProvider);
                  if (!context.mounted) return;
                  switch (resolveWalletSetupSecurity(
                    hasAppPassphrase: hasPassphrase,
                    appUnlocked: isUnlocked,
                  )) {
                    case WalletSetupSecurityRequirement.ready:
                      controller.beginViewingKeyImport();
                      unawaited(context.push('/onboarding/import-ivk'));
                      break;
                    case WalletSetupSecurityRequirement.createPassphrase:
                      controller.nextStep();
                      unawaited(context.push('/onboarding/passphrase'));
                      break;
                    case WalletSetupSecurityRequirement.unlock:
                      unawaited(
                        context.push('/unlock?redirect=/onboarding/import-ivk'),
                      );
                      break;
                  }
                },
              ),
              const SizedBox(height: AppSpacing.xxl),
              Container(
                padding: const EdgeInsets.all(AppSpacing.md),
                decoration: BoxDecoration(
                  color: AppColors.warning.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: AppColors.warning.withValues(alpha: 0.3),
                  ),
                ),
                child: Row(
                  children: [
                    PIcon(
                      Icons.info_outline,
                      color: AppColors.warning,
                      size: 20,
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Text(
                        'Your seed phrase is the only way to recover your wallet. Keep it safe!'
                            .tr,
                        style: AppTypography.caption.copyWith(
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.xl),
            ],
          ),
        ),
      ),
    );
  }
}

/// A single, readable setup decision with one hover/focus/touch target.
class _SetupOption extends StatelessWidget {
  const _SetupOption({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.primary = false,
  });
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final bool primary;

  @override
  Widget build(BuildContext context) => PCard(
    onTap: onTap,
    child: LayoutBuilder(
      builder: (context, constraints) {
        final compact =
            constraints.maxWidth < 250 ||
            MediaQuery.textScalerOf(context).scale(16) > 20;
        return Row(
          children: [
            if (!compact) ...[
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: primary
                      ? AppColors.accentPrimary.withValues(alpha: 0.10)
                      : AppColors.backgroundElevated,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: PIcon(
                  icon,
                  size: 22,
                  color: primary
                      ? AppColors.accentPrimary
                      : AppColors.textSecondary,
                ),
              ),
              const SizedBox(width: AppSpacing.md),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: AppTypography.bodyBold.copyWith(
                      color: AppColors.textPrimary,
                      fontSize: 18,
                      height: 1.3,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    subtitle,
                    style: AppTypography.bodySmall.copyWith(
                      color: AppColors.textSecondary,
                      height: 1.5,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            PIcon(Icons.chevron_right, size: 18, color: AppColors.textTertiary),
          ],
        );
      },
    ),
  );
}
