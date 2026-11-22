import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/i18n/arb_text_localizer.dart';
import '../../../core/swaps/ltc_address.dart';
import '../../../core/swaps/swap_models.dart';
import '../../../design/tokens/colors.dart';
import '../../../design/tokens/typography.dart';
import '../../../ui/atoms/p_input.dart';
import 'swap_dropdown.dart';

/// Selecting a destination changes delivery policy; editing its text does not
/// change the trading amount, price, or funding source.
class SwapReceivingAddress extends StatelessWidget {
  const SwapReceivingAddress({
    required this.asset,
    required this.useSwapBalance,
    required this.address,
    required this.onUseSwapBalanceChanged,
    required this.onAddressChanged,
    this.enabled = true,
    super.key,
  });

  final SwapAsset asset;
  final bool useSwapBalance;
  final String address;
  final ValueChanged<bool> onUseSwapBalanceChanged;
  final ValueChanged<String> onAddressChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 4,
        children: [
          Text(
            'Receiving address'.tr,
            style: PTypography.bodySmall(
              color: AppColors.of(context).textSecondary,
            ),
          ),
          SwapDropdown<bool>(
            label: 'Receiving address'.tr,
            value: useSwapBalance,
            onChanged: enabled ? onUseSwapBalanceChanged : null,
            items: [
              DropdownMenuItem(value: true, child: Text('Swap balance'.tr)),
              DropdownMenuItem(value: false, child: Text('Another wallet'.tr)),
            ],
          ),
        ],
      ),
      if (!useSwapBalance) ...[
        const SizedBox(height: 8),
        PInput(
          hint: '{ticker} receiving address'.trArgs({'ticker': asset.ticker}),
          value: address,
          onChanged: onAddressChanged,
          enabled: enabled,
          monospace: true,
          autocorrect: false,
          enableSuggestions: false,
          errorText: asset == SwapAsset.ltc && address.isNotEmpty
              ? checkLtcAddress(address).error
              : null,
          suffixIcon: IconButton(
            tooltip: 'Paste'.tr,
            icon: const Icon(Icons.content_paste, size: 18),
            onPressed: !enabled
                ? null
                : () async {
                    final value = (await Clipboard.getData('text/plain'))?.text
                        ?.trim();
                    if (context.mounted && value != null && value.isNotEmpty) {
                      onAddressChanged(value);
                    }
                  },
          ),
        ),
      ],
    ],
  );
}
