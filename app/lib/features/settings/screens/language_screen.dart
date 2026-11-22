library;

import 'package:material_ui/material_ui.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/i18n/arb_text_localizer.dart';
import '../../../design/deep_space_theme.dart';
import '../../../ui/molecules/p_card.dart';
import '../../../ui/organisms/p_app_bar.dart';
import '../../../ui/organisms/p_page_body.dart';
import '../../../ui/organisms/p_scaffold.dart';
import '../providers/preferences_providers.dart';

class LanguageScreen extends ConsumerWidget {
  const LanguageScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = ref.watch(localePreferenceProvider);
    return PScaffold(
      title: 'Language'.tr,
      appBar: PAppBar(
        title: 'Language'.tr,
        subtitle: 'Select application language'.tr,
        showBackButton: true,
      ),
      body: PPageBody(
        maxWidth: 760,
        builder: (context, padding) => ListView(
          padding: padding,
          children: [
            PCard(
              child: Column(
                children: AppLocalePreference.values
                    .map((option) {
                      final label = option.label;
                      return InkWell(
                        onTap: () {
                          ref
                              .read(localePreferenceProvider.notifier)
                              .setLocale(option);
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.md,
                            vertical: AppSpacing.sm,
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  label,
                                  style: AppTypography.body.copyWith(
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                              ),
                              RadioGroup<AppLocalePreference>(
                                groupValue: selected,
                                onChanged: (_) {
                                  ref
                                      .read(localePreferenceProvider.notifier)
                                      .setLocale(option);
                                },
                                child: Radio<AppLocalePreference>(
                                  value: option,
                                  activeColor: AppColors.accentPrimary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    })
                    .toList(growable: false),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            PCard(
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.md),
                child: Text(
                  'More languages are coming soon.'.tr,
                  style: AppTypography.caption.copyWith(
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
