import 'package:flutter/widgets.dart';

import '../../../core/swaps/swap_models.dart';

/// Bundled project artwork keeps coin selection recognisable and works offline.
class SwapAssetIcon extends StatelessWidget {
  const SwapAssetIcon({required this.asset, this.size = 28, super.key});

  final SwapAsset asset;
  final double size;

  @override
  Widget build(BuildContext context) => Image.asset(
    'assets/icons/coins/${asset.name}.png',
    width: size,
    height: size,
    fit: BoxFit.contain,
    excludeFromSemantics: true,
    filterQuality: FilterQuality.medium,
  );
}

class SwapPairIcons extends StatelessWidget {
  const SwapPairIcons({required this.pair, this.size = 24, super.key});

  final SwapPair pair;
  final double size;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: size * 1.65,
    height: size,
    child: Stack(
      children: [
        SwapAssetIcon(asset: SwapAsset.arrr, size: size),
        Positioned(
          right: 0,
          child: SwapAssetIcon(asset: pair.relAsset, size: size),
        ),
      ],
    ),
  );
}
