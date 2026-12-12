import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/i18n/arb_text_localizer.dart';
import '../../../core/swaps/swap_amount_utils.dart';
import '../../../core/swaps/swap_models.dart';
import '../../../design/tokens/colors.dart';
import '../../../design/tokens/spacing.dart';
import '../../../design/tokens/typography.dart';
import '../../../ui/atoms/p_button.dart';
import '../../../ui/atoms/p_icon.dart';
import '../swap_viewmodel.dart';

class SwapPriceProtection extends StatelessWidget {
  const SwapPriceProtection({
    required this.percent,
    required this.onChanged,
    this.notice,
    required this.payAsset,
    required this.onPayAmountChanged,
    this.compact = false,
    super.key,
  });
  final double percent;
  final ValueChanged<double> onChanged;
  final bool compact;
  final SwapDepthNotice? notice;
  final String payAsset;
  final ValueChanged<String> onPayAmountChanged;

  Future<void> _edit(BuildContext context) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final value = await showDialog<double>(
      barrierColor: AppColors.of(context).backgroundOverlay,
      context: context,
      builder: (context) => _PriceProtectionDialog(
        percent: percent,
        fullAmountLimit: notice?.fullAmountLimitPercent?.toDouble(),
      ),
    );
    if (context.mounted && value != null) onChanged(value);
  }

  @override
  Widget build(BuildContext context) {
    final depth = notice;
    final limit = percent.toStringAsFixed(1);
    if (depth == null) {
      return Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: () => _edit(context),
          icon: const PIcon(Icons.tune_rounded, size: 16),
          label: Text(
            (compact
                    ? 'Slippage · {percent}%'
                    : 'Price protection · {percent}%')
                .trArgs({'percent': limit}),
          ),
        ),
      );
    }

    final amount = formatSwapAmount(depth.payAmount);
    return _DepthNotice(
      depth: depth,
      payAsset: payAsset,
      limit: limit,
      onUse: () {
        FocusManager.instance.primaryFocus?.unfocus();
        onPayAmountChanged(amount);
      },
      onAdjust: () => _edit(context),
    );
  }
}

class _DepthNotice extends StatefulWidget {
  const _DepthNotice({
    required this.depth,
    required this.payAsset,
    required this.limit,
    required this.onUse,
    required this.onAdjust,
  });
  final SwapDepthNotice depth;
  final String payAsset;
  final String limit;
  final VoidCallback onUse;
  final VoidCallback onAdjust;

  @override
  State<_DepthNotice> createState() => _DepthNoticeState();
}

class _DepthNoticeState extends State<_DepthNotice> {
  @override
  void initState() {
    super.initState();
    // Keep the keyboard and caret in place as the quote arrives. Only move
    // the viewport when the new actions would otherwise be obscured.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || View.of(context).viewInsets.bottom == 0) return;
      Scrollable.ensureVisible(
        context,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 180),
        curve: Curves.easeOut,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final depth = widget.depth;
    final amount = formatSwapAmount(depth.payAmount);
    final fullLimit = depth.fullAmountLimitPercent;
    return Container(
      margin: const EdgeInsets.only(top: PSpacing.sm),
      padding: const EdgeInsets.all(PSpacing.sm),
      decoration: BoxDecoration(
        color: colors.selectedBackground,
        borderRadius: BorderRadius.circular(PSpacing.radiusMD),
        border: Border.all(color: colors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              PIcon(Icons.tune_rounded, size: 18, color: colors.textPrimary),
              const SizedBox(width: PSpacing.sm),
              Expanded(
                child: Text(
                  '{amount} within your {percent}% limit'.trArgs({
                    'amount': '$amount ${widget.payAsset}',
                    'percent': widget.limit,
                  }),
                  style: PTypography.bodyMedium(color: colors.textPrimary)
                      .copyWith(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          const SizedBox(height: PSpacing.sm),
          Text(
            fullLimit != null
                ? 'Try {percent}% for the full amount. You may get a worse price.'
                      .trArgs({'percent': fullLimit.toStringAsFixed(1)})
                : depth.balancePercent != null
                ? 'Amount reduced to what the order book can fill within your slippage limit.'
                      .tr
                : 'No full quote is available within the allowed limits. Try a smaller amount.'
                      .tr,
            style: PTypography.bodySmall(color: colors.textSecondary),
          ),
          const SizedBox(height: PSpacing.md),
          Wrap(
            spacing: PSpacing.sm,
            runSpacing: PSpacing.sm,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (depth.balancePercent == null)
                PButton(
                  size: PButtonSize.small,
                  onPressed: widget.onUse,
                  text: 'Use available amount'.tr,
                ),
              PButton(
                size: PButtonSize.small,
                variant: PButtonVariant.outline,
                onPressed: widget.onAdjust,
                text: 'Adjust limit'.tr,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PriceProtectionDialog extends StatefulWidget {
  const _PriceProtectionDialog({required this.percent, this.fullAmountLimit});
  final double percent;
  final double? fullAmountLimit;

  @override
  State<_PriceProtectionDialog> createState() => _PriceProtectionDialogState();
}

class _PriceProtectionDialogState extends State<_PriceProtectionDialog> {
  late final _controller = TextEditingController(
    text: widget.percent.toStringAsFixed(1),
  );
  static const _presets = [0.5, 1.0, 2.0, 5.0];

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _select(double value) {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _controller.text = value.toStringAsFixed(1));
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final suggestion = widget.fullAmountLimit;
    final value = double.tryParse(_controller.text.replaceAll(',', '.'));
    final valid =
        value != null && value >= 0.5 && value <= maxSwapSlippagePercent;
    final largeText = MediaQuery.textScalerOf(context).scale(1) > 1.3;
    final warning = valid && value >= 5;
    return Dialog(
      backgroundColor: colors.backgroundSurface,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      constraints: const BoxConstraints(maxWidth: 428),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(PSpacing.radiusXL),
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(PSpacing.cardPadding),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: colors.selectedBackground,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(PSpacing.sm),
                    child: PIcon(
                      Icons.tune_rounded,
                      size: 20,
                      color: colors.textPrimary,
                    ),
                  ),
                ),
                const SizedBox(width: PSpacing.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Price protection'.tr,
                        style: PTypography.heading4(color: colors.textPrimary),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Current limit: {percent}%'.trArgs({
                          'percent': widget.percent.toStringAsFixed(1),
                        }),
                        style: PTypography.bodySmall(
                          color: colors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: PSpacing.md),
            Text(
              'A higher limit lets you match more offers at a worse price.'.tr,
              style: PTypography.bodySmall(color: colors.textSecondary),
            ),
            if (suggestion != null) ...[
              const SizedBox(height: PSpacing.md),
              Semantics(
                selected: value == suggestion,
                button: true,
                child: Material(
                  color: colors.selectedBackground,
                  borderRadius: BorderRadius.circular(PSpacing.radiusMD),
                  child: InkWell(
                    onTap: () => _select(suggestion),
                    borderRadius: BorderRadius.circular(PSpacing.radiusMD),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: PSpacing.sm,
                        vertical: 14,
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              'For the full amount'.tr,
                              style: PTypography.labelLarge(
                                color: colors.textPrimary,
                              ),
                            ),
                          ),
                          const SizedBox(width: PSpacing.xs),
                          Text(
                            '{percent}%'.trArgs({
                              'percent': suggestion.toStringAsFixed(1),
                            }),
                            style: PTypography.heading5(
                              color: colors.textPrimary,
                            ),
                          ),
                          const SizedBox(width: PSpacing.xs),
                          PIcon(
                            value == suggestion
                                ? Icons.check
                                : Icons.chevron_right,
                            size: 18,
                            color: colors.textPrimary,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
            const SizedBox(height: PSpacing.md),
            LayoutBuilder(
              builder: (context, constraints) {
                final count = largeText || constraints.maxWidth < 260 ? 2 : 4;
                final width = (constraints.maxWidth - (count - 1) * 6) / count;
                return Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final preset in _presets)
                      SizedBox(
                        width: width,
                        child: Semantics(
                          selected: value == preset,
                          child: PButton(
                            size: PButtonSize.small,
                            variant: value == preset
                                ? PButtonVariant.primary
                                : PButtonVariant.secondary,
                            onPressed: () => _select(preset),
                            text: '{percent}%'.trArgs({
                              'percent': preset.toStringAsFixed(1),
                            }),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
            const SizedBox(height: PSpacing.md),
            TextField(
              controller: _controller,
              onChanged: (_) => setState(() {}),
              onTap: () => _controller.selection = TextSelection(
                baseOffset: 0,
                extentOffset: _controller.text.length,
              ),
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              textInputAction: TextInputAction.done,
              style: PTypography.heading5(color: colors.textPrimary),
              decoration: InputDecoration(
                labelText: 'Custom limit'.tr,
                suffixText: '%',
                errorMaxLines: 3,
                errorText: valid ? null : 'Enter a value from 0.5 to 25.'.tr,
              ),
              inputFormatters: [
                TextInputFormatter.withFunction(
                  (old, next) => RegExp(r'^\d*([.,]\d?)?$').hasMatch(next.text)
                      ? next
                      : old,
                ),
              ],
            ),
            if (warning) ...[
              const SizedBox(height: PSpacing.sm),
              Text(
                'Large limits expose you to worse execution prices. Consider a limit order instead.'
                    .tr,
                style: PTypography.bodySmall(color: colors.warning),
              ),
            ],
            const SizedBox(height: PSpacing.lg),
            OverflowBar(
              alignment: MainAxisAlignment.spaceBetween,
              overflowAlignment: OverflowBarAlignment.center,
              spacing: PSpacing.xs,
              overflowSpacing: PSpacing.xs,
              children: [
                PButton(
                  variant: PButtonVariant.ghost,
                  onPressed: () => Navigator.pop(context),
                  text: 'Cancel'.tr,
                ),
                PButton(
                  onPressed: valid ? () => Navigator.pop(context, value) : null,
                  text: 'Apply limit'.tr,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
