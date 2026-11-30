import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/i18n/arb_text_localizer.dart';
import '../../core/swaps/kdf_reloaded_market_providers.dart';
import '../../core/swaps/kdf_reloaded_rpc.dart';
import '../../core/swaps/swap_models.dart';
import '../../design/tokens/colors.dart';
import '../../design/tokens/spacing.dart';
import '../../design/tokens/typography.dart';
import '../../ui/atoms/p_badge.dart';
import '../../ui/atoms/p_button.dart';
import '../../ui/molecules/p_card.dart';
import '../../ui/organisms/p_app_bar.dart';
import '../../ui/organisms/p_page_body.dart';
import '../../ui/organisms/p_scaffold.dart';
import 'widgets/swap_asset_icon.dart';
import 'widgets/swap_dropdown.dart';
import 'widgets/swap_market_chart.dart';
import 'widgets/swap_orderbook_panel.dart';

class KdfReloadedMarketScreen extends ConsumerStatefulWidget {
  const KdfReloadedMarketScreen({super.key});

  @override
  ConsumerState<KdfReloadedMarketScreen> createState() =>
      _KdfReloadedMarketScreenState();
}

class _KdfReloadedMarketScreenState
    extends ConsumerState<KdfReloadedMarketScreen> {
  var _pair = SwapPair.arrrLtc;

  @override
  Widget build(BuildContext context) {
    final blockReason = ref.watch(kdfReloadedBlockReasonProvider);
    final market = blockReason == null
        ? ref.watch(kdfReloadedMarketProvider(_pair))
        : null;
    return PScaffold(
      appBar: PAppBar(title: 'Swap markets'.tr, showBackButton: true),
      body: PPageBody(
        maxWidth: 1240,
        builder: (context, padding) => ListView(
          padding: padding,
          children: [
            Text(
              'KDF Reloaded beta'.tr,
              style: PTypography.labelMedium(
                color: AppColors.of(context).textSecondary,
              ),
            ),
            const SizedBox(height: PSpacing.sm),
            Wrap(
              spacing: PSpacing.md,
              runSpacing: PSpacing.sm,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SwapDropdown<SwapPair>(
                  label: 'Trading pair'.tr,
                  value: _pair,
                  items: [
                    for (final pair in SwapPair.values)
                      DropdownMenuItem(
                        value: pair,
                        child: _MarketPairLabel(pair),
                      ),
                  ],
                  onChanged: market == null
                      ? null
                      : (pair) => setState(() => _pair = pair),
                ),
                PBadge(label: 'View only'.tr),
                if (market != null)
                  PButton(
                    text: 'Refresh orders'.tr,
                    variant: PButtonVariant.secondary,
                    size: PButtonSize.small,
                    onPressed: market.isLoading
                        ? null
                        : () {
                            ref.invalidate(kdfReloadedMarketProvider(_pair));
                          },
                  ),
              ],
            ),
            const SizedBox(height: PSpacing.lg),
            if (blockReason != null)
              PCard(
                child: Text(switch (blockReason) {
                  KdfMarketBlockReason.transportChanging =>
                    'Swaps are paused while the network connection changes.'.tr,
                  KdfMarketBlockReason.unavailable =>
                    'The swap preview is unavailable in this session.'.tr,
                  KdfMarketBlockReason.apiDisabled =>
                    'Enable Komodo Swaps in Outbound API Calls to view orders.'
                        .tr,
                  KdfMarketBlockReason.nonDirect =>
                    'KDF Reloaded requires Direct networking.'.tr,
                }),
              )
            else
              market!.when(
                skipLoadingOnRefresh: false,
                data: _buildMarket,
                loading: () => PCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Loading orders…'.tr),
                      const SizedBox(height: PSpacing.md),
                      const LinearProgressIndicator(minHeight: 2),
                    ],
                  ),
                ),
                error: (error, _) => PCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Could not load the swap market.'.tr),
                      if (error is KdfReloadedException) Text(error.message),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildMarket(KdfMarketSnapshot snapshot) {
    final book = snapshot.book;
    final chart = SwapMarketChart(
      pair: _pair,
      asks: book.asks,
      bids: book.bids,
      updatedAt: snapshot.updatedAt,
    );
    final orders = SwapOrderBookPanel(
      pair: _pair,
      asks: book.asks,
      bids: book.bids,
      updatedAt: snapshot.updatedAt,
      isLoading: false,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 780 ||
            MediaQuery.textScalerOf(context).scale(1) > 1.3) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              orders,
              const SizedBox(height: PSpacing.md),
              chart,
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: chart),
            const SizedBox(width: PSpacing.md),
            SizedBox(width: 410, child: orders),
          ],
        );
      },
    );
  }
}

class _MarketPairLabel extends StatelessWidget {
  const _MarketPairLabel(this.pair);

  final SwapPair pair;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      SwapPairIcons(pair: pair),
      const SizedBox(width: PSpacing.sm),
      Flexible(child: Text(pair.displayName)),
    ],
  );
}
