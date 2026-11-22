import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

// The SDK finder does not recognize the standalone Material Tooltip.
Finder findMaterialTooltip(String message) {
  return find.byWidgetPredicate(
    (widget) =>
        widget is Tooltip &&
        (widget.message ?? widget.richMessage?.toPlainText()) == message,
    description: 'Material tooltip "$message"',
  );
}
