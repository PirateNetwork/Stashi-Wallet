import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../design/tokens/spacing.dart';
import '../../../ui/molecules/connection_status_indicator.dart';
import '../../../ui/molecules/wallet_switcher.dart';
import '../../../core/providers/connection_status_provider.dart';

class HomeHeaderControls extends ConsumerWidget {
  const HomeHeaderControls({
    required this.onConnectionTap,
    this.showConnectionStatus = true,
    super.key,
  });

  static const double stackedBreakpoint = 640.0;
  static const Key walletControlKey = Key('home-header-wallet-control');
  static const Key connectionControlKey = Key('home-header-connection-control');

  final VoidCallback onConnectionTap;
  final bool showConnectionStatus;

  static bool shouldStack(double availableWidth) {
    return availableWidth < stackedBreakpoint;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!showConnectionStatus) {
      return const Align(
        alignment: AlignmentDirectional.centerStart,
        child: WalletSwitcherButton(key: walletControlKey),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final connectionStatus = ConnectionStatusIndicator(
          full:
              ref.watch(connectionStatusLevelProvider) !=
              ConnectionStatusLevel.secure,
          compact: true,
          onTap: onConnectionTap,
        );

        // A compact secure-state dot needs only its touch target. Keep it
        // beside the selector even at enlarged text; give actual warnings a
        // separate, readable row instead of creating an orphan dot row.
        if (shouldStack(constraints.maxWidth) &&
            ref.watch(connectionStatusLevelProvider) !=
                ConnectionStatusLevel.secure) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const WalletSwitcherButton(
                key: walletControlKey,
                fullWidth: true,
              ),
              const SizedBox(height: PSpacing.xs),
              Align(
                alignment: Alignment.centerLeft,
                child: KeyedSubtree(
                  key: connectionControlKey,
                  child: connectionStatus,
                ),
              ),
            ],
          );
        }

        return Row(
          children: [
            const Expanded(child: WalletSwitcherButton(key: walletControlKey)),
            const SizedBox(width: PSpacing.md),
            KeyedSubtree(key: connectionControlKey, child: connectionStatus),
          ],
        );
      },
    );
  }
}
