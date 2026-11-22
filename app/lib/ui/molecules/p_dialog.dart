import 'package:material_ui/material_ui.dart';

import '../../design/tokens/colors.dart';
import '../../design/tokens/spacing.dart';
import '../../design/tokens/typography.dart';
import '../atoms/p_button.dart';

/// Stashi Wallet Dialog
class PDialog extends StatelessWidget {
  const PDialog({
    super.key,
    required this.title,
    required this.content,
    this.actions,
    this.barrierDismissible = true,
  });

  final String title;
  final Widget content;
  final List<PDialogAction<dynamic>>? actions;
  final bool barrierDismissible;

  @override
  Widget build(BuildContext context) {
    final maxHeight = MediaQuery.of(context).size.height * 0.84;
    return Dialog(
      insetPadding: EdgeInsets.symmetric(
        horizontal: MediaQuery.sizeOf(context).width < 400 ? 16 : 40,
        vertical: 24,
      ),
      backgroundColor: AppColors.of(context).backgroundElevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(PSpacing.radiusXL),
      ),
      child: Container(
        constraints: BoxConstraints(maxWidth: 500, maxHeight: maxHeight),
        padding: EdgeInsets.all(PSpacing.dialogPadding),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Flexible(
              child: SelectionArea(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        style: PTypography.heading4(
                          color: AppColors.of(context).textPrimary,
                        ),
                      ),
                      SizedBox(height: PSpacing.md),
                      DefaultTextStyle(
                        style: PTypography.bodyMedium(
                          color: AppColors.of(context).textSecondary,
                        ),
                        child: content,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (actions != null && actions!.isNotEmpty) ...[
              SizedBox(height: PSpacing.lg),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: Wrap(
                  alignment: WrapAlignment.end,
                  spacing: PSpacing.sm,
                  runSpacing: PSpacing.sm,
                  children: actions!.map((action) {
                    return PButton(
                      onPressed: () {
                        action.onPressed?.call();
                        Navigator.of(context).pop(action.result);
                      },
                      variant: action.variant,
                      child: Text(action.label),
                    );
                  }).toList(),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  static Future<T?> show<T>({
    required BuildContext context,
    required String title,
    required Widget content,
    List<PDialogAction<dynamic>>? actions,
    bool barrierDismissible = true,
  }) {
    return showDialog<T>(
      context: context,
      barrierDismissible: barrierDismissible,
      barrierColor: AppColors.of(context).backgroundOverlay,
      builder: (context) => PDialog(
        title: title,
        content: content,
        actions: actions,
        barrierDismissible: barrierDismissible,
      ),
    );
  }
}

class PDialogAction<T> {
  const PDialogAction({
    required this.label,
    this.onPressed,
    this.variant = PButtonVariant.primary,
    this.result,
  });

  final String label;
  final VoidCallback? onPressed;
  final PButtonVariant variant;
  final T? result;
}
