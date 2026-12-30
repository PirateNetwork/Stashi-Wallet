library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/i18n/arb_text_localizer.dart';
import '../../../design/deep_space_theme.dart';
import '../../../ui/molecules/p_card.dart';
import '../../../ui/molecules/p_help.dart';
import '../../../ui/organisms/p_app_bar.dart';
import '../../../ui/organisms/p_page_body.dart';
import '../../../ui/organisms/p_scaffold.dart';
import '../providers/preferences_providers.dart';

class OutboundApiScreen extends ConsumerWidget {
  const OutboundApiScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final masterEnabled = ref.watch(externalApiMasterProvider);
    final priceEnabled = ref.watch(externalPriceApiProvider);
    final githubEnabled = ref.watch(externalGithubApiProvider);
    final desktopUpdateEnabled = ref.watch(externalDesktopUpdateApiProvider);
    final komodoSwapEnabled = ref.watch(externalKomodoSwapApiProvider);
    final platform = Theme.of(context).platform;
    final isDesktop =
        platform == TargetPlatform.windows ||
        platform == TargetPlatform.macOS ||
        platform == TargetPlatform.linux;

    return PScaffold(
      title: 'External connections'.tr,
      appBar: PAppBar(
        title: 'External connections'.tr,
        subtitle: 'Control non-lightserver internet requests'.tr,
        showBackButton: true,
      ),
      body: PPageBody(
        maxWidth: 760,
        builder: (context, padding) => ListView(
          padding: padding,
          children: [
            PCard(
              padding: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.md),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Allow external services'.tr,
                            style: AppTypography.bodyBold,
                          ),
                          const SizedBox(height: AppSpacing.xs),
                          Text(
                            'Allow prices, updates and swap services. Your wallet can still connect to its node when this is off.'
                                .tr,
                            style: AppTypography.caption.copyWith(
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: AppSpacing.md),
                    Switch.adaptive(
                      value: masterEnabled,
                      onChanged: (value) {
                        ref
                            .read(externalApiMasterProvider.notifier)
                            .setEnabled(enabled: value);
                      },
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            _ApiToggleCard(
              title: 'Live Price Feeds'.tr,
              summary:
                  'Fetches fiat ARRR exchange rates and swap chart history. Turning this off hides fiat estimates without affecting ARRR funds.'
                      .tr,
              subtitle:
                  'ARRR prices use CoinGecko, with CoinPaprika and CoinMarketCap as backups. Chart history uses CoinGecko, with Gate as a backup.'
                      .tr,
              enabled: priceEnabled,
              available: masterEnabled,
              disabledReason: 'Disabled by master switch'.tr,
              onChanged: (value) {
                ref
                    .read(externalPriceApiProvider.notifier)
                    .setEnabled(enabled: value);
              },
            ),
            const SizedBox(height: AppSpacing.md),
            _ApiToggleCard(
              title: 'Verify Build GitHub Checks'.tr,
              summary:
                  'Downloads signed release manifests from GitHub when you run Verify Build.'
                      .tr,
              subtitle:
                  'When enabled, Verify Build fetches releases and checksum files from GitHub over your selected transport.'
                      .tr,
              enabled: githubEnabled,
              available: masterEnabled,
              disabledReason: 'Disabled by master switch'.tr,
              onChanged: (value) {
                ref
                    .read(externalGithubApiProvider.notifier)
                    .setEnabled(enabled: value);
              },
            ),
            const SizedBox(height: AppSpacing.md),
            _ApiToggleCard(
              title: 'Komodo Swaps'.tr,
              summary:
                  'Runs the local KDF atomic swap engine for market quotes and trades. Swap traffic connects directly, even when wallet sync uses Tor or I2P.'
                      .tr,
              subtitle:
                  'Enables the local KDF swap engine, order books, swap quotes, and funding-balance checks when the selected wallet networking mode supports swaps.'
                      .tr,
              enabled: komodoSwapEnabled,
              available: masterEnabled,
              disabledReason: 'Disabled by master switch'.tr,
              onChanged: (value) {
                ref
                    .read(externalKomodoSwapApiProvider.notifier)
                    .setEnabled(enabled: value);
              },
            ),
            if (isDesktop) ...[
              const SizedBox(height: AppSpacing.md),
              _ApiToggleCard(
                title: 'Desktop Update Checks'.tr,
                summary:
                    'Checks GitHub for signed desktop app updates over your selected transport.'
                        .tr,
                subtitle:
                    'When enabled, periodically checks GitHub for desktop updates over your selected transport.'
                        .tr,
                enabled: desktopUpdateEnabled,
                available: masterEnabled && githubEnabled,
                disabledReason: !masterEnabled
                    ? 'Disabled by master switch'.tr
                    : 'Requires Verify Build GitHub Checks'.tr,
                onChanged: (value) {
                  ref
                      .read(externalDesktopUpdateApiProvider.notifier)
                      .setEnabled(enabled: value);
                },
              ),
            ],
            const SizedBox(height: AppSpacing.md),
          ],
        ),
      ),
    );
  }
}

class _ApiToggleCard extends StatelessWidget {
  const _ApiToggleCard({
    required this.title,
    required this.summary,
    required this.subtitle,
    required this.enabled,
    required this.available,
    required this.disabledReason,
    required this.onChanged,
  });

  final String title;
  final String summary;
  final String subtitle;
  final bool enabled;
  final bool available;
  final String disabledReason;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final effectiveEnabled = available && enabled;

    return PCard(
      padding: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  PHelpLabel(label: title, help: subtitle),
                  Text(
                    summary,
                    style: AppTypography.caption.copyWith(
                      color: AppColors.textSecondary,
                    ),
                  ),
                  if (!available) ...[
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      disabledReason,
                      style: AppTypography.caption.copyWith(
                        color: AppColors.warning,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Switch.adaptive(
              value: effectiveEnabled,
              onChanged: available ? onChanged : null,
            ),
          ],
        ),
      ),
    );
  }
}
