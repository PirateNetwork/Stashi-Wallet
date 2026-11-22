import 'package:material_ui/material_ui.dart';

/// Market direction has a stronger visual role than ordinary wallet status.
/// Keep trading colors local so a market change cannot restyle wallet alerts.
enum SwapMarketColors {
  dark(
    buy: Color(0xFF24D39A),
    sell: Color(0xFFFF607A),
    actionForeground: Color(0xFF101715),
    chartBackground: Color(0xFF151B1E),
    chartGrid: Color(0xFF2B353A),
  ),
  light(
    buy: Color(0xFF087D58),
    sell: Color(0xFFC53550),
    actionForeground: Colors.white,
    chartBackground: Colors.white,
    chartGrid: Color(0xFFE4E9EC),
  );

  const SwapMarketColors({
    required this.buy,
    required this.sell,
    required this.actionForeground,
    required this.chartBackground,
    required this.chartGrid,
  });

  static SwapMarketColors of(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? dark : light;

  final Color buy;
  final Color sell;
  final Color actionForeground;
  final Color chartBackground;
  final Color chartGrid;
}
