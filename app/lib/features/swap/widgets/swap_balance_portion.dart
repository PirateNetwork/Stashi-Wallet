import 'package:material_ui/material_ui.dart';

import '../../../core/i18n/arb_text_localizer.dart';
import '../../../design/tokens/colors.dart';
import '../../../design/tokens/spacing.dart';
import '../../../design/tokens/typography.dart';
import '../../../ui/atoms/p_icon.dart';
import '../swap_viewmodel.dart' show SwapBalanceShortfall;

class SwapBalancePortionButton extends StatelessWidget {
  const SwapBalancePortionButton({
    required this.percent,
    required this.onPressed,
    this.pending = false,
    this.suggested = false,
    this.selected = false,
    super.key,
  });

  final int percent;
  final VoidCallback? onPressed;
  final bool pending;
  final bool suggested;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      selected: selected || pending,
      child: TextButton(
        style: TextButton.styleFrom(
          minimumSize: const Size(44, 44),
          padding: EdgeInsets.zero,
          foregroundColor: suggested
              ? colors.warning
              : selected
              ? scheme.onPrimary
              : null,
          backgroundColor: suggested
              ? colors.warningBackground
              : selected
              ? scheme.primary
              : pending
              ? colors.backgroundElevated
              : null,
          side: suggested ? BorderSide(color: colors.warning) : null,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(PSpacing.radiusSM),
          ),
        ),
        onPressed: onPressed,
        child: Text(percent == 100 ? 'Max'.tr : '$percent%'),
      ),
    );
  }
}

class SwapBalanceShortfallNotice extends StatelessWidget {
  const SwapBalanceShortfallNotice({required this.shortfall, super.key});

  final SwapBalanceShortfall shortfall;

  @override
  Widget build(BuildContext context) {
    final warning = AppColors.of(context).warning;
    return Semantics(
      liveRegion: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PIcon(Icons.info_outline, size: 16, color: warning),
          const SizedBox(width: PSpacing.xs),
          Expanded(
            child: Text(switch (shortfall) {
              SwapBalanceShortfall.amount =>
                'This amount exceeds your swap balance.'.tr,
              SwapBalanceShortfall.fees =>
                'Fees put this amount over your balance.'.tr,
            }, style: PTypography.bodySmall(color: warning)),
          ),
        ],
      ),
    );
  }
}
