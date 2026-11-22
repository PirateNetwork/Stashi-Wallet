import 'package:material_ui/material_ui.dart';

import '../../core/platform/platform_utils.dart';
import '../../design/tokens/colors.dart';
import '../../design/tokens/spacing.dart';
import '../../design/tokens/typography.dart';
import '../atoms/p_icon.dart';

/// One visual language, with touch targets and reading order appropriate to
/// each platform. The Wallets destination is a page, not a disguised action.
class PNav extends StatelessWidget {
  static const Key mobileNavigationKey = Key('mobile-navigation-bar');
  const PNav({
    required this.currentIndex,
    required this.onDestinationSelected,
    required this.destinations,
    this.onPayTap,
    this.payIndex,
    super.key,
  });
  final int currentIndex;
  final ValueChanged<int> onDestinationSelected;
  final List<PNavDestination> destinations;
  final VoidCallback? onPayTap;
  final int? payIndex;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final desktop =
        isDesktopPlatform && !PSpacing.isHandset(MediaQuery.sizeOf(context));
    final compactLandscape = PSpacing.isCompactLandscape(
      MediaQuery.sizeOf(context),
    );
    void activate(int index) {
      if (index == payIndex && onPayTap != null) {
        onPayTap!();
      } else {
        onDestinationSelected(index);
      }
    }

    if (desktop) {
      return SizedBox(
        key: const ValueKey('desktop-navigation-rail'),
        width: PSpacing.desktopSidebarWidth,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 28, 20, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.only(left: 8, bottom: 36),
                child: Row(
                  children: [
                    ColorFiltered(
                      colorFilter: ColorFilter.mode(
                        colors.textPrimary,
                        BlendMode.srcIn,
                      ),
                      child: Image.asset(
                        'assets/icons/stashi-wallet-logo.png',
                        width: 28,
                        height: 28,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Flexible(
                      child: Text(
                        'stashi',
                        style: PTypography.heading3(color: colors.textPrimary)
                            .copyWith(letterSpacing: -1.2),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView.separated(
                  padding: EdgeInsets.zero,
                  itemCount: destinations.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 6),
                  itemBuilder: (context, index) => _NavItem(
                    key: ValueKey('desktop-nav-item-$index'),
                    destination: destinations[index],
                    selected: index == currentIndex,
                    desktop: true,
                    onTap: () => activate(index),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.hasBoundedWidth
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width;
        final safePadding = MediaQuery.paddingOf(context);
        final slotWidth =
            (width - safePadding.horizontal - 24) / destinations.length;
        final textScaler = MediaQuery.textScalerOf(context);
        final direction = Directionality.of(context);
        final expandedNavigation = destinations.any((destination) {
          final painter = TextPainter(
            text: TextSpan(
              text: destination.label,
              style: PTypography.caption().copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            textDirection: direction,
            textScaler: textScaler,
            maxLines: 1,
          )..layout();
          final fits = painter.width <= slotWidth - 16;
          painter.dispose();
          return !fits;
        });

        Widget destination(int index) => _NavItem(
          key: ValueKey('mobile-nav-item-$index'),
          destination: destinations[index],
          selected: index == currentIndex,
          desktop: false,
          compact: compactLandscape,
          expandedMobile: expandedNavigation,
          onTap: () => activate(index),
        );

        return Material(
          color: colors.backgroundBase,
          child: SafeArea(
            top: false,
            child: Container(
              key: mobileNavigationKey,
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: colors.borderSubtle)),
              ),
              padding: EdgeInsets.symmetric(
                horizontal: 12,
                vertical: compactLandscape ? 2 : 6,
              ),
              // Enlarged labels get room, not a smaller effective font. All
              // destinations remain visible and use the same typography.
              child: expandedNavigation
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (
                          var start = 0;
                          start < destinations.length;
                          start += 2
                        )
                          IntrinsicHeight(
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Expanded(child: destination(start)),
                                Expanded(
                                  child: start + 1 < destinations.length
                                      ? destination(start + 1)
                                      : const SizedBox.shrink(),
                                ),
                              ],
                            ),
                          ),
                      ],
                    )
                  : Row(
                      children: [
                        for (
                          var index = 0;
                          index < destinations.length;
                          index++
                        )
                          Expanded(child: destination(index)),
                      ],
                    ),
            ),
          ),
        );
      },
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    super.key,
    required this.destination,
    required this.selected,
    required this.desktop,
    required this.onTap,
    this.compact = false,
    this.expandedMobile = false,
  });
  final PNavDestination destination;
  final bool selected;
  final bool desktop;
  final bool compact;
  final bool expandedMobile;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final foreground = selected ? colors.textPrimary : colors.textSecondary;
    final icon = PIcon(destination.icon, size: 21, color: foreground);
    final label = Text(
      destination.label,
      maxLines: expandedMobile ? null : 1,
      softWrap: expandedMobile,
      textAlign: expandedMobile ? TextAlign.start : TextAlign.center,
      style: (desktop ? PTypography.bodyMedium : PTypography.caption)(
        color: foreground,
      ).copyWith(fontWeight: selected ? FontWeight.w600 : FontWeight.w400),
    );
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: (desktop || expandedMobile) && selected
            ? colors.backgroundSurface
            : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: expandedMobile ? 56 : 0),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: desktop ? 14 : (expandedMobile ? 8 : 2),
                vertical: compact ? 4 : 10,
              ),
              child: desktop
                  ? Row(
                      children: [
                        icon,
                        const SizedBox(width: 14),
                        Expanded(
                          child: Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: AlignmentDirectional.centerStart,
                              child: label,
                            ),
                          ),
                        ),
                      ],
                    )
                  : expandedMobile
                  ? Row(
                      children: [
                        icon,
                        const SizedBox(width: 8),
                        Expanded(
                          child: Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: label,
                          ),
                        ),
                      ],
                    )
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        DecoratedBox(
                          decoration: BoxDecoration(
                            color: selected
                                ? colors.backgroundSurface
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(18),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 5,
                            ),
                            child: icon,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Padding(
                          // The navigation reflows before labels outgrow these
                          // slots; never scale individual destination text down.
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          child: SizedBox(width: double.infinity, child: label),
                        ),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

class PNavDestination {
  const PNavDestination({
    required this.icon,
    required this.label,
    this.selectedIcon,
    this.isPay = false,
  });
  final IconData icon;
  final IconData? selectedIcon;
  final String label;
  final bool isPay;
}
