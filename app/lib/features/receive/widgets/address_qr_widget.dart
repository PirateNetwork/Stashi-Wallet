import 'package:material_ui/material_ui.dart';

import 'package:qr_flutter/qr_flutter.dart';

import '../../../ui/atoms/p_icon.dart';
import '../../../design/tokens/colors.dart';
import '../../../design/tokens/spacing.dart';
import '../../../design/tokens/typography.dart';
import '../../../ui/atoms/p_button.dart';
import '../../../core/i18n/arb_text_localizer.dart';

/// Widget displaying address as QR code
class AddressQRWidget extends StatelessWidget {
  final String address;
  final String? qrData;
  final VoidCallback onCopy;
  final VoidCallback onShare;
  final String? copyTooltip;
  final String? shareTooltip;

  const AddressQRWidget({
    super.key,
    required this.address,
    required this.onCopy,
    required this.onShare,
    this.qrData,
    this.copyTooltip,
    this.shareTooltip,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: PSpacing.xs,
        vertical: PSpacing.lg,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  PIcon(
                    Icons.lock_outlined,
                    size: 15,
                    color: AppColors.textSecondary,
                  ),
                  const SizedBox(width: PSpacing.xs),
                  Flexible(
                    child: Text(
                      'Shielded address'.tr,
                      style: PTypography.bodySmall(
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: PSpacing.lg),
              // QR Code
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 272),
                child: AspectRatio(
                  aspectRatio: 1,
                  child: Container(
                    key: const Key('receive-qr-frame'),
                    padding: EdgeInsets.all(PSpacing.md),
                    decoration: BoxDecoration(
                      color: AppColors.qrBackground,
                      borderRadius: BorderRadius.circular(24),
                    ),
                    child: QrImageView(
                      data: qrData ?? address,
                      version: QrVersions.auto,
                      size: 240,
                      backgroundColor: AppColors.qrBackground,
                      padding: EdgeInsets.all(PSpacing.sm),
                      errorCorrectionLevel: QrErrorCorrectLevel.H,
                    ),
                  ),
                ),
              ),

              SizedBox(height: PSpacing.lg),

              // Address Display
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: PSpacing.sm),
                child: SelectableText(
                  address,
                  style: PTypography.codeMedium().copyWith(
                    fontSize: 12,
                    color: AppColors.textPrimary,
                  ),
                  textAlign: TextAlign.center,
                ),
              ),

              SizedBox(height: PSpacing.lg),

              // Quick Actions
              LayoutBuilder(
                builder: (context, constraints) {
                  final copy = Tooltip(
                    message: copyTooltip ?? 'Copy address'.tr,
                    child: PButton(
                      onPressed: onCopy,
                      icon: const PIcon(Icons.copy, size: 20),
                      text: qrData != null ? 'Copy request'.tr : 'Copy'.tr,
                      fullWidth: true,
                    ),
                  );
                  final share = Tooltip(
                    message: shareTooltip ?? 'Share address'.tr,
                    child: PButton(
                      onPressed: onShare,
                      icon: const PIcon(Icons.share, size: 20),
                      text: qrData != null ? 'Share request'.tr : 'Share'.tr,
                      fullWidth: true,
                      variant: PButtonVariant.outline,
                    ),
                  );
                  if (constraints.maxWidth < (qrData != null ? 400 : 300) ||
                      MediaQuery.textScalerOf(context).scale(1) > 1.3) {
                    return Column(
                      children: [
                        copy,
                        const SizedBox(height: PSpacing.sm),
                        share,
                      ],
                    );
                  }
                  return Row(
                    children: [
                      Expanded(child: copy),
                      const SizedBox(width: PSpacing.sm),
                      Expanded(child: share),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}
