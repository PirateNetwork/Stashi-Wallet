import 'package:material_ui/material_ui.dart';

import '../../../core/i18n/arb_text_localizer.dart';
import '../../../core/security/screenshot_protection.dart';
import '../../../design/tokens/colors.dart';
import '../../../ui/atoms/p_button.dart';
import '../../../ui/atoms/p_icon.dart';
import '../../../ui/molecules/p_dialog.dart';
import '../../../ui/molecules/p_list_tile.dart';

/// Device-wide opt-out from sensitive-screen protection, not from wallet locks.
class ScreenCaptureTile extends StatefulWidget {
  const ScreenCaptureTile({super.key});

  @override
  State<ScreenCaptureTile> createState() => _ScreenCaptureTileState();
}

class _ScreenCaptureTileState extends State<ScreenCaptureTile> {
  bool _busy = false;

  Future<void> _setAllowed(bool allowed) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      if (allowed) {
        final confirmed = await PDialog.show<bool>(
          context: context,
          title: 'Allow screen capture?'.tr,
          content: Text(
            'Screenshots and recordings may expose your recovery phrase, private keys and balances. Use a test wallet for promotional recordings, and turn this off when finished.'
                .tr,
          ),
          actions: [
            PDialogAction<bool>(
              label: 'Cancel'.tr,
              variant: PButtonVariant.secondary,
              result: false,
            ),
            PDialogAction<bool>(label: 'Allow capture'.tr, result: true),
          ],
        );
        if (confirmed != true || !mounted) return;
      }
      await ScreenshotProtection.setCaptureAllowed(allowed: allowed);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Could not update screen capture settings. Please try again.'.tr,
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: ScreenshotProtection.captureAllowedListenable,
      builder: (context, allowed, _) => MergeSemantics(
        child: PListTile(
          leading: PIcon(
            allowed ? Icons.photo_camera : Icons.no_photography_outlined,
            color: allowed ? AppColors.of(context).warning : null,
          ),
          title: 'Allow screenshots and recordings'.tr,
          subtitle: allowed
              ? 'Protection off on this device'.tr
              : 'Sensitive screens protected where supported'.tr,
          enabled: !_busy,
          onTap: () => _setAllowed(!allowed),
          trailing: Switch(
            value: allowed,
            onChanged: _busy ? null : _setAllowed,
          ),
        ),
      ),
    );
  }
}
