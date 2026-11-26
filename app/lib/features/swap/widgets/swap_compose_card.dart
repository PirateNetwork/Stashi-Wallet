import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../ui/atoms/p_icon.dart';
import '../../../core/i18n/arb_text_localizer.dart';
import '../../../core/swaps/swap_amount_utils.dart';
import '../../../core/swaps/swap_models.dart';
import '../../../design/tokens/colors.dart';
import '../../../design/tokens/spacing.dart';
import '../../../design/tokens/typography.dart';
import '../swap_viewmodel.dart' show SwapQuickAmountPreview;
import 'swap_advanced_panel.dart';
import 'swap_asset_icon.dart';
import 'swap_receiving_address.dart';

typedef SwapAssetSelectionCallback = void Function({
  required bool isPayRow,
  required SwapAsset asset,
});

class SwapComposeCard extends StatelessWidget {
  const SwapComposeCard({
    required this.pair,
    required this.side,
    required this.payAmount,
    required this.receiveAmount,
    required this.isQuoting,
    required this.quoteError,
    required this.walletBalance,
    required this.ltcPayoutAddress,
    required this.slippagePercent,
    required this.onPayAmountChanged,
    required this.onReceiveAmountChanged,
    required this.onFlip,
    required this.onLtcAddressChanged,
    required this.onSlippageChanged,
    this.onBalancePortion,
    this.balancePortionsEnabled = false,
    this.pendingQuickAmount,
    this.onAssetSelected,
    this.capNotice,
    this.feeLabel,
    this.rateLabel,
    this.minimumReceiveLabel,
    this.onUseAvailableLiquidity,
    this.totalDebitLabel,
    this.paymentTotalTitle,
    this.fundingControl,
    this.useSwapReceivingAddress = false,
    this.onUseSwapReceivingAddressChanged,
    super.key,
  });

  final SwapPair pair;
  final SwapSide side;
  final String payAmount;
  final String receiveAmount;
  final bool isQuoting;
  final String? quoteError;
  final String? capNotice;
  final String? walletBalance;
  final String ltcPayoutAddress;
  final double slippagePercent;
  final ValueChanged<String> onPayAmountChanged;
  final ValueChanged<String> onReceiveAmountChanged;
  final VoidCallback onFlip;
  final ValueChanged<String> onLtcAddressChanged;
  final ValueChanged<double> onSlippageChanged;
  final ValueChanged<int>? onBalancePortion;
  final bool balancePortionsEnabled;
  final SwapQuickAmountPreview? pendingQuickAmount;
  final SwapAssetSelectionCallback? onAssetSelected;
  final String? feeLabel;
  final String? rateLabel;
  final String? minimumReceiveLabel;
  final VoidCallback? onUseAvailableLiquidity;
  final String? totalDebitLabel;
  final String? paymentTotalTitle;
  final Widget? fundingControl;
  final bool useSwapReceivingAddress;
  final ValueChanged<bool>? onUseSwapReceivingAddressChanged;

  bool get isBuy => side == SwapSide.buyArrr;

  Future<void> _showAssetPicker(
    BuildContext context, {
    required bool isPayRow,
    required SwapAsset currentAsset,
  }) async {
    final selected = await showModalBottomSheet<SwapAsset>(
      context: context,
      backgroundColor: AppColors.of(context).backgroundSurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(PSpacing.radiusXL),
        ),
      ),
      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(PSpacing.lg),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Select coin'.tr,
                  style: PTypography.titleMedium(
                    color: AppColors.of(context).textPrimary,
                  ),
                ),
                const SizedBox(height: PSpacing.md),
                for (final candidate in SwapAsset.values.where(
                  (asset) => asset != currentAsset,
                ))
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: SwapAssetIcon(asset: candidate, size: 36),
                    title: Text(candidate.ticker),
                    subtitle: Text(_assetPickerSubtitle(candidate)),
                    onTap: () => Navigator.of(sheetContext).pop(candidate),
                  ),
              ],
            ),
          ),
        );
      },
    );
    if (selected != null && selected != currentAsset) {
      onAssetSelected?.call(isPayRow: isPayRow, asset: selected);
    }
  }

  String _assetPickerSubtitle(SwapAsset asset) {
    return switch (asset) {
      SwapAsset.arrr => 'Pirate Chain',
      SwapAsset.ltc => 'Litecoin',
      SwapAsset.varrr => 'Pirate Chain on Verus'.tr,
    };
  }

  Widget _receivingAddressField(BuildContext context) => SwapReceivingAddress(
    asset: pair.relAsset,
    useSwapBalance: useSwapReceivingAddress,
    address: ltcPayoutAddress,
    enabled: !isQuoting,
    onUseSwapBalanceChanged: onUseSwapReceivingAddressChanged ?? (_) {},
    onAddressChanged: onLtcAddressChanged,
  );

  @override
  Widget build(BuildContext context) {
    final pending = pendingQuickAmount;
    final grossReceive = pending?.grossReceive;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            color: AppColors.of(context).backgroundSurface,
            borderRadius: BorderRadius.circular(PSpacing.radiusXL),
            border: Border.all(color: AppColors.of(context).borderSubtle),
          ),
          child: Column(
            children: [
              _PremiumAssetInput(
                label: pending == null
                    ? 'Swap amount'.tr
                    : 'Budget including fees'.tr,
                asset: isBuy ? pair.relAsset : SwapAsset.arrr,
                amount: pending == null
                    ? payAmount
                    : formatSwapAmount(pending.budget),
                readOnly: pending != null,
                hint: '0',
                balanceLabel: isBuy || walletBalance == null
                    ? 'Swap balance'.tr
                    : '$walletBalance ARRR',
                onChanged: onPayAmountChanged,
                onAssetTap: onAssetSelected == null
                    ? null
                    : () => _showAssetPicker(
                        context,
                        isPayRow: true,
                        currentAsset: isBuy ? pair.relAsset : SwapAsset.arrr,
                      ),
                isTop: true,
                fundingControl: fundingControl,
                balancePortions: onBalancePortion == null
                    ? null
                    : _BalancePortions(
                        onSelected: balancePortionsEnabled
                            ? onBalancePortion
                            : null,
                        pendingPercent: pending?.percent,
                      ),
              ),
              SizedBox(
                height: 44,
                child: Stack(
                  clipBehavior: Clip.none,
                  alignment: Alignment.center,
                  children: [
                    Positioned(
                      left: 0,
                      right: 0,
                      top: 22,
                      child: Divider(
                        height: 1,
                        color: AppColors.of(context).borderSubtle,
                      ),
                    ),
                    Positioned(
                      top: 0,
                      child: IconButton(
                        tooltip: 'Swap direction'.tr,
                        onPressed: onFlip,
                        style: IconButton.styleFrom(
                          backgroundColor: AppColors.of(context)
                              .backgroundElevated,
                          side: BorderSide(
                            color: AppColors.of(context).borderSubtle,
                          ),
                          fixedSize: const Size(44, 44),
                        ),
                        icon: PIcon(
                          Icons.swap_vert,
                          size: 20,
                          color: AppColors.of(context).textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              _PremiumAssetInput(
                label: grossReceive == null
                    ? 'You receive'.tr
                    : 'Estimated receive before fees'.tr,
                asset: isBuy ? SwapAsset.arrr : pair.relAsset,
                amount: grossReceive == null
                    ? receiveAmount
                    : formatSwapAmount(grossReceive),
                hint: isQuoting ? '...' : '0',
                readOnly: pending != null,
                balanceLabel: isBuy
                    ? 'To Stashi Wallet'.tr
                    : useSwapReceivingAddress
                    ? 'Swap balance'.tr
                    : 'To external wallet'.tr,
                onChanged: onReceiveAmountChanged,
                onAssetTap: onAssetSelected == null
                    ? null
                    : () => _showAssetPicker(
                        context,
                        isPayRow: false,
                        currentAsset: isBuy ? SwapAsset.arrr : pair.relAsset,
                      ),
                isTop: false,
                fundingControl: isBuy ? null : _receivingAddressField(context),
              ),
            ],
          ),
        ),

        if (rateLabel != null ||
            feeLabel != null ||
            totalDebitLabel != null ||
            minimumReceiveLabel != null) ...[
          const SizedBox(height: PSpacing.md),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: PSpacing.sm),
            child: Column(
              children: [
                if (totalDebitLabel != null)
                  _SwapDetailRow(
                    label: paymentTotalTitle ?? 'Total you pay'.tr,
                    value: totalDebitLabel!,
                  ),
                ExpansionTile(
                  key: PageStorageKey('swap-fees-${pair.name}-${side.name}'),
                  maintainState: true,
                  tilePadding: EdgeInsets.zero,
                  childrenPadding: const EdgeInsets.only(bottom: 12),
                  shape: const Border(),
                  collapsedShape: const Border(),
                  title: Text(
                    'Rate and fees'.tr,
                    style: PTypography.bodySmall(
                      color: AppColors.of(context).textSecondary,
                    ),
                  ),
                  children: [
                    if (rateLabel != null)
                      _SwapDetailRow(label: 'Rate'.tr, value: rateLabel!),
                    if (rateLabel != null && feeLabel != null)
                      const SizedBox(height: PSpacing.xs),
                    if (feeLabel != null)
                      _SwapDetailRow(label: 'Costs'.tr, value: feeLabel!),
                    if (minimumReceiveLabel != null) ...[
                      const SizedBox(height: PSpacing.sm),
                      _SwapDetailRow(
                        label: 'Minimum receive'.tr,
                        value: minimumReceiveLabel!,
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ],

        Align(
          alignment: Alignment.centerRight,
          child: SwapPriceProtection(
            percent: slippagePercent,
            onChanged: onSlippageChanged,
          ),
        ),

        if (capNotice != null) ...[
          const SizedBox(height: PSpacing.lg),
          Container(
            padding: const EdgeInsets.all(PSpacing.md),
            decoration: BoxDecoration(
              color: AppColors.of(context).warning.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(PSpacing.radiusMD),
              border: Border.all(
                color: AppColors.of(context).warning.withValues(alpha: 0.3),
              ),
            ),
            child: Row(
              children: [
                PIcon(
                  Icons.info_outline,
                  color: AppColors.of(context).warning,
                  size: 20,
                ),
                const SizedBox(width: PSpacing.sm),
                Expanded(
                  child: Text(
                    capNotice!,
                    style: PTypography.bodySmall(
                      color: AppColors.of(context).warning,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (onUseAvailableLiquidity != null)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: onUseAvailableLiquidity,
                child: Text('Use available amount'.tr),
              ),
            ),
        ],

        if (quoteError != null) ...[
          const SizedBox(height: PSpacing.lg),
          Container(
            padding: const EdgeInsets.all(PSpacing.md),
            decoration: BoxDecoration(
              color: AppColors.of(context).error.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(PSpacing.radiusMD),
            ),
            child: Row(
              children: [
                PIcon(
                  Icons.error_outline,
                  color: AppColors.of(context).error,
                  size: 20,
                ),
                const SizedBox(width: PSpacing.sm),
                Expanded(
                  child: Text(
                    quoteError!,
                    style: PTypography.bodySmall(
                      color: AppColors.of(context).error,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _SwapDetailRow extends StatelessWidget {
  const _SwapDetailRow({required this.label, required this.value});
  final String label;
  final String value;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final labelText = Text(
        label,
        style: PTypography.bodySmall(
          color: AppColors.of(context).textSecondary,
        ),
      );
      final valueText = Text(
        value,
        textAlign: TextAlign.end,
        style: PTypography.bodySmall(color: AppColors.of(context).textPrimary),
      );
      if (constraints.maxWidth < 280 ||
          MediaQuery.textScalerOf(context).scale(1) > 1.3) {
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [labelText, const SizedBox(height: 4), valueText],
          ),
        );
      }
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: labelText),
            const SizedBox(width: 16),
            Expanded(flex: 2, child: valueText),
          ],
        ),
      );
    },
  );
}

class _BalancePortions extends StatelessWidget {
  const _BalancePortions({required this.onSelected, this.pendingPercent});

  final ValueChanged<int>? onSelected;
  final int? pendingPercent;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.backgroundBase,
        border: Border.all(color: colors.borderSubtle),
        borderRadius: BorderRadius.circular(PSpacing.radiusMD),
      ),
      child: Padding(
        padding: const EdgeInsets.all(PSpacing.xxs),
        child: LayoutBuilder(
          builder: (context, constraints) {
            const gap = PSpacing.xxs;
            final columns =
                constraints.maxWidth < 4 * 44 + 3 * gap ||
                    MediaQuery.textScalerOf(context).scale(1) > 1.3
                ? 2
                : 4;
            final width =
                (constraints.maxWidth - gap * (columns - 1)) / columns;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (final portion in [25, 50, 75, 100])
                  SizedBox(
                    width: width,
                    child: Semantics(
                      selected: pendingPercent == portion,
                      child: TextButton(
                        style: TextButton.styleFrom(
                          minimumSize: const Size(44, 44),
                          padding: EdgeInsets.zero,
                          backgroundColor: pendingPercent == portion
                              ? colors.backgroundElevated
                              : null,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(
                              PSpacing.radiusSM,
                            ),
                          ),
                        ),
                        onPressed: onSelected == null
                            ? null
                            : () => onSelected!(portion),
                        child: Text(portion == 100 ? 'Max'.tr : '$portion%'),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _PremiumAssetInput extends StatefulWidget {
  const _PremiumAssetInput({
    required this.label,
    required this.asset,
    required this.amount,
    required this.hint,
    required this.balanceLabel,
    required this.onChanged,
    required this.isTop,
    this.onAssetTap,
    this.fundingControl,
    this.balancePortions,
    this.readOnly = false,
  });

  final String label;
  final SwapAsset asset;
  final String amount;
  final String hint;
  final String balanceLabel;
  final ValueChanged<String> onChanged;
  final bool isTop;
  final VoidCallback? onAssetTap;
  final Widget? fundingControl;
  final Widget? balancePortions;
  final bool readOnly;

  @override
  State<_PremiumAssetInput> createState() => _PremiumAssetInputState();
}

class _PremiumAssetInputState extends State<_PremiumAssetInput> {
  late TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.amount);
  }

  @override
  void didUpdateWidget(_PremiumAssetInput oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.amount != widget.amount &&
        _controller.text != widget.amount) {
      final selection = _controller.selection;
      _controller.text = widget.amount;
      if (selection.isValid && selection.baseOffset <= widget.amount.length) {
        _controller.selection = selection;
      } else {
        _controller.selection = TextSelection.collapsed(
          offset: widget.amount.length,
        );
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
      decoration: BoxDecoration(
        color: widget.isTop
            ? Colors.transparent
            : AppColors.of(context).backgroundBase.withValues(alpha: 0.3),
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(widget.isTop ? PSpacing.radiusXL : 0),
          bottom: Radius.circular(widget.isTop ? 0 : PSpacing.radiusXL),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.label,
            style: PTypography.labelMedium(
              color: AppColors.of(context).textSecondary,
            ),
          ),
          const SizedBox(height: 8),
          Flex(
            direction: MediaQuery.textScalerOf(context).scale(1) > 1.3
                ? Axis.vertical
                : Axis.horizontal,
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: MediaQuery.textScalerOf(context).scale(1) > 1.3
                ? CrossAxisAlignment.stretch
                : CrossAxisAlignment.center,
            children: [
              Flexible(
                fit: MediaQuery.textScalerOf(context).scale(1) > 1.3
                    ? FlexFit.loose
                    : FlexFit.tight,
                child: Semantics(
                  label: widget.label,
                  textField: true,
                  child: TextField(
                    controller: _controller,
                    readOnly: widget.readOnly,
                    onChanged: widget.onChanged,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(
                        RegExp(r'^\d*\.?\d{0,8}'),
                      ),
                    ],
                    style: TextStyle(
                      fontSize: widget.amount.length > 10 ? 24 : 34,
                      fontWeight: FontWeight.w600,
                      color: AppColors.of(context).textPrimary,
                      letterSpacing: -1,
                      height: 1.2,
                    ),
                    decoration: InputDecoration(
                      hintText: widget.hint,
                      hintStyle: TextStyle(
                        fontSize: 34,
                        fontWeight: FontWeight.w600,
                        color: AppColors.of(context).textSecondary
                            .withValues(alpha: 0.3),
                        letterSpacing: -1,
                        height: 1.2,
                      ),
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      disabledBorder: InputBorder.none,
                      focusedBorder: UnderlineInputBorder(
                        borderSide: BorderSide(
                          color: AppColors.of(context).focusRing,
                        ),
                      ),
                      filled: false,
                      isDense: true,
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                ),
              ),
              if (MediaQuery.textScalerOf(context).scale(1) > 1.3)
                const SizedBox(height: PSpacing.sm)
              else
                const SizedBox(width: PSpacing.md),
              Align(
                alignment: Alignment.centerRight,
                widthFactor: MediaQuery.textScalerOf(context).scale(1) > 1.3
                    ? null
                    : 1,
                child: Semantics(
                  button: widget.onAssetTap != null,
                  label: widget.asset.ticker,
                  child: Material(
                    color: Colors.transparent,
                    child: InkWell(
                      onTap: widget.onAssetTap,
                      borderRadius: BorderRadius.circular(100),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: PSpacing.md,
                          vertical: PSpacing.sm,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.of(context).backgroundElevated,
                          borderRadius: BorderRadius.circular(100),
                          border: Border.all(
                            color: AppColors.of(context).borderSubtle,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SwapAssetIcon(asset: widget.asset),
                            const SizedBox(width: PSpacing.sm),
                            Text(
                              widget.asset.ticker,
                              style: PTypography.titleMedium(
                                color: AppColors.of(context).textPrimary,
                              ),
                            ),
                            if (widget.onAssetTap != null) ...[
                              const SizedBox(width: 2),
                              PIcon(
                                Icons.keyboard_arrow_down,
                                size: 18,
                                color: AppColors.of(context).textSecondary,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (widget.fundingControl != null)
            widget.fundingControl!
          else
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                PIcon(
                  Icons.account_balance_wallet_outlined,
                  size: 14,
                  color: AppColors.of(context).textSecondary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    widget.balanceLabel,
                    style: PTypography.bodySmall(
                      color: AppColors.of(context).textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          if (widget.balancePortions case final portions?) ...[
            const SizedBox(height: PSpacing.xxs),
            portions,
          ],
        ],
      ),
    );
  }
}
