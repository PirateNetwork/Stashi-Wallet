import 'package:material_ui/material_ui.dart';

import '../../ui/atoms/p_icon.dart';

import '../i18n/arb_text_localizer.dart';

enum DesktopUpdateAction { update, later, skip, changelog }

class DesktopUpdateDialog extends StatelessWidget {
  const DesktopUpdateDialog({
    required this.currentVersion,
    required this.newVersion,
    this.canInstallAutomatically = true,
    super.key,
  });
  final String currentVersion;
  final String newVersion;
  final bool canInstallAutomatically;

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    icon: const PIcon(Icons.download_rounded, size: 32),
    title: Text('A new Stashi Wallet is ready'.tr),
    content: SizedBox(
      width: 460,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                currentVersion,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 12),
                child: PIcon(Icons.arrow_forward_rounded, size: 22),
              ),
              Text(newVersion, style: Theme.of(context).textTheme.titleLarge),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            canInstallAutomatically
                ? 'Download the official release. Its signed checksum will be verified before the installer opens.'
                      .tr
                : 'Open the release page to install this update manually.'.tr,
          ),
          if (canInstallAutomatically) ...[
            const SizedBox(height: 12),
            Text(
              'Your wallet stays open while the download is prepared.'.tr,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            TextButton.icon(
              onPressed: () =>
                  Navigator.pop(context, DesktopUpdateAction.changelog),
              icon: const PIcon(Icons.open_in_new, size: 18),
              label: Text('Release notes'.tr),
            ),
          ],
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context, DesktopUpdateAction.skip),
        child: Text('Skip this version'.tr),
      ),
      TextButton(
        onPressed: () => Navigator.pop(context, DesktopUpdateAction.later),
        child: Text('Later'.tr),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(
          context,
          canInstallAutomatically
              ? DesktopUpdateAction.update
              : DesktopUpdateAction.changelog,
        ),
        child: Text(
          canInstallAutomatically
              ? 'Download update'.tr
              : 'Open Official Releases'.tr,
          textAlign: TextAlign.center,
        ),
      ),
    ],
  );
}
