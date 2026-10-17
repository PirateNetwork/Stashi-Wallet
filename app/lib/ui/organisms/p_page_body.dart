import 'package:flutter/widgets.dart';

import '../../design/tokens/spacing.dart';

/// Centres page content without narrowing its scrolling viewport.
///
/// Apply [padding] in the builder to the ListView, SingleChildScrollView or
/// SliverPadding, not around the scroll view. This keeps scrollbars at the edge
/// of the available pane and makes its empty margins scroll with the page.
class PPageBody extends StatelessWidget {
  const PPageBody({
    required this.maxWidth,
    required this.builder,
    this.padding,
    super.key,
  }) : assert(
         maxWidth > 0 && maxWidth < double.infinity,
         'Page content width must be positive and finite',
       );

  /// Maximum width including the content's ordinary edge padding.
  final double maxWidth;

  /// Ordinary edge padding; defaults to the content width's responsive gutter.
  final EdgeInsets? padding;

  final Widget Function(BuildContext context, EdgeInsets padding) builder;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final viewportWidth = constraints.hasBoundedWidth
          ? constraints.maxWidth
          : MediaQuery.sizeOf(context).width;
      final contentWidth = viewportWidth.clamp(0.0, maxWidth);
      // Continuous gutters avoid reducing the usable width when a window
      // crosses a breakpoint (for example, 599 to 600 logical pixels).
      final gutter = (contentWidth / 25).clamp(
        PSpacing.gutterMobile,
        PSpacing.gutterDesktop,
      );
      final basePadding =
          padding ??
          EdgeInsets.symmetric(horizontal: gutter, vertical: PSpacing.lg);
      final sideMargin = (viewportWidth - contentWidth) / 2;
      return builder(
        context,
        basePadding.copyWith(
          left: basePadding.left + sideMargin,
          right: basePadding.right + sideMargin,
        ),
      );
    },
  );
}
