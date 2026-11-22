library;

import 'package:material_ui/material_ui.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/crypto/mnemonic_language.dart';
import '../../../core/i18n/arb_text_localizer.dart';
import '../../../ui/molecules/p_card.dart';
import '../../../ui/organisms/p_app_bar.dart';
import '../../../ui/organisms/p_page_body.dart';
import '../../../ui/organisms/p_scaffold.dart';
import '../providers/preferences_providers.dart';
import '../../../design/deep_space_theme.dart';

class SeedPhraseLanguageScreen extends ConsumerWidget {
  const SeedPhraseLanguageScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = ref.watch(seedPhraseLanguagePreferenceProvider);
    return PScaffold(
      title: 'Seed phrase language'.tr,
      appBar: PAppBar(
        title: 'Seed phrase language'.tr,
        subtitle: 'Choose the language used for seed phrases'.tr,
        showBackButton: true,
      ),
      body: PPageBody(
        maxWidth: 760,
        builder: (context, padding) => ListView(
          padding: padding,
          children: [
            PCard(
              child: Column(
                children: supportedMnemonicLanguages
                    .map((option) {
                      return InkWell(
                        onTap: () {
                          ref
                              .read(
                                seedPhraseLanguagePreferenceProvider.notifier,
                              )
                              .setLanguage(option);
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
                                  option.nativeLabel,
                                  style: AppTypography.body.copyWith(
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                              ),
                              RadioGroup(
                                groupValue: selected,
                                onChanged: (_) {
                                  ref
                                      .read(
                                        seedPhraseLanguagePreferenceProvider
                                            .notifier,
                                      )
                                      .setLanguage(option);
                                },
                                child: Radio(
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
          ],
        ),
      ),
    );
  }
}
