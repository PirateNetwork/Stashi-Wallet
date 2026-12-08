import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:url_launcher/url_launcher.dart';

import '../../features/settings/providers/preferences_providers.dart';
import '../../ui/molecules/p_snack.dart';
import '../i18n/arb_text_localizer.dart';
import '../logging/debug_event_log.dart';
import '../security/app_preference_storage.dart';
import '../services/desktop_update_service.dart';
import 'desktop_update_dialog.dart';

class DesktopUpdatePromptHost extends ConsumerStatefulWidget {
  const DesktopUpdatePromptHost({
    required this.child,
    required this.navigatorKey,
    required this.closeForUpdate,
    this.checkForUpdate,
    this.launchUpdate,
    super.key,
  });

  final Widget child;
  final GlobalKey<NavigatorState> navigatorKey;
  final Future<void> Function() closeForUpdate;
  final Future<DesktopUpdateCandidate?> Function()? checkForUpdate;
  final Future<DesktopUpdateLaunchResult> Function(
    DesktopUpdateCandidate, {
    ValueChanged<DesktopUpdateStage>? onStage,
  })?
  launchUpdate;

  @override
  ConsumerState<DesktopUpdatePromptHost> createState() =>
      _DesktopUpdatePromptHostState();
}

class _DesktopUpdatePromptHostState
    extends ConsumerState<DesktopUpdatePromptHost> {
  static const String _dismissedTagStorageKey =
      'ui_update_prompt_dismissed_tag_v1';
  static const Duration _initialDelay = Duration(seconds: 25);
  static const Duration _pollInterval = Duration(minutes: 30);

  final AppPreferenceStorage _storage = appPreferenceStorage;
  Timer? _initialTimer;
  Timer? _periodicTimer;
  bool _checkInProgress = false;
  bool _dialogVisible = false;

  bool get _isDesktop =>
      !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

  @override
  void initState() {
    super.initState();
    if (!_isDesktop) {
      return;
    }
    _initialTimer = Timer(_initialDelay, _runCheck);
    _periodicTimer = Timer.periodic(_pollInterval, (_) => _runCheck());
  }

  @override
  void dispose() {
    _initialTimer?.cancel();
    _periodicTimer?.cancel();
    super.dispose();
  }

  Future<void> _runCheck() async {
    if (!mounted || _checkInProgress || _dialogVisible) {
      return;
    }
    final allowChecks = ref.read(allowDesktopUpdateApisProvider);
    if (!allowChecks) {
      return;
    }

    _checkInProgress = true;
    try {
      final candidate =
          await (widget.checkForUpdate ??
              DesktopUpdateService.instance.checkForCurrentVersionUpdate)();
      if (!mounted || candidate == null) {
        return;
      }

      final dismissedTag = await _storage.read(key: _dismissedTagStorageKey);
      if (dismissedTag != null && dismissedTag == candidate.release.tagName) {
        return;
      }

      await _showUpdateDialog(candidate);
    } catch (e) {
      debugPrint('Desktop update check failed: $e');
    } finally {
      _checkInProgress = false;
    }
  }

  BuildContext? get _navigatorContext =>
      widget.navigatorKey.currentState?.overlay?.context;

  Future<void> _showUpdateDialog(DesktopUpdateCandidate candidate) async {
    final context = _navigatorContext;
    if (context == null || !context.mounted) return;
    _dialogVisible = true;
    try {
      final action = await showDialog<DesktopUpdateAction>(
        context: context,
        builder: (_) => DesktopUpdateDialog(
          currentVersion: candidate.currentVersion,
          newVersion: candidate.release.tagName,
          canInstallAutomatically: candidate.canInstallAutomatically,
        ),
      );
      if (!mounted) return;
      switch (action) {
        case DesktopUpdateAction.update:
          await _downloadAndInstall(candidate);
        case DesktopUpdateAction.skip:
          await _storage.write(
            key: _dismissedTagStorageKey,
            value: candidate.release.tagName,
          );
        case DesktopUpdateAction.changelog:
          await launchUrl(
            Uri.parse(candidate.release.releaseUrl),
            mode: LaunchMode.externalApplication,
          );
        case DesktopUpdateAction.later:
        case null:
          break;
      }
    } finally {
      _dialogVisible = false;
    }
  }

  Future<void> _downloadAndInstall(DesktopUpdateCandidate candidate) async {
    while (await _tryUpdate(candidate) == DesktopUpdateAction.update) {}
  }

  Future<DesktopUpdateAction?> _tryUpdate(
    DesktopUpdateCandidate candidate,
  ) async {
    final context = _navigatorContext;
    if (!mounted || context == null || !context.mounted) {
      return null;
    }
    final navigator = Navigator.of(context, rootNavigator: true);
    final stage = ValueNotifier(DesktopUpdateStage.downloading);
    final route = DialogRoute<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PopScope(
        canPop: false,
        child: AlertDialog(
          scrollable: true,
          content: Row(
            children: [
              const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2.2),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: ValueListenableBuilder(
                  valueListenable: stage,
                  builder: (_, value, _) => Semantics(
                    liveRegion: true,
                    child: Text(_updateStageLabel(value)),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    unawaited(navigator.push(route));

    DesktopUpdateLaunchResult? result;
    DesktopUpdateStage? failedStage;
    try {
      result =
          await (widget.launchUpdate ??
              DesktopUpdateService.instance.launchUpdate)(
            candidate,
            onStage: (value) => stage.value = value,
          );
    } catch (error) {
      failedStage = stage.value;
      final detail = error.toString().toLowerCase();
      unawaited(
        appendDebugEvent(
          id: 'log_desktop_update_failed',
          message: 'Desktop update failed',
          fields: {
            'stage': failedStage.name,
            'timed_out':
                detail.contains('timed out') ||
                detail.contains('stopped receiving data'),
          },
        ),
      );
    } finally {
      if (navigator.mounted && route.isActive) navigator.removeRoute(route);
      stage.dispose();
    }
    if (!mounted || !context.mounted) return null;
    if (result == null) {
      final action = await _showUpdateFailure(context, failedStage!);
      if (action == DesktopUpdateAction.changelog) {
        await launchUrl(
          Uri.parse(candidate.release.releaseUrl),
          mode: LaunchMode.externalApplication,
        );
      }
      return action;
    }
    switch (result) {
      case DesktopUpdateLaunchResult.installerStarted:
        PSnack.show(
          context: context,
          message: 'Installer launched. Closing app to finish update...'.tr,
          variant: PSnackVariant.success,
        );
        await widget.closeForUpdate();
      case DesktopUpdateLaunchResult.packageInstalled:
        await showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (context) => PopScope(
            canPop: false,
            child: AlertDialog(
              content: Text(
                'Update installed. Reopen Stashi Wallet to use the new version.'
                    .tr,
              ),
              actions: [
                FilledButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text('Exit'.tr),
                ),
              ],
            ),
          ),
        );
        if (mounted) await widget.closeForUpdate();
    }
    return null;
  }

  String _updateStageLabel(DesktopUpdateStage stage) => switch (stage) {
    DesktopUpdateStage.downloading => 'Downloading update...'.tr,
    DesktopUpdateStage.verifying => 'Verifying update signature...'.tr,
    DesktopUpdateStage.openingInstaller => 'Preparing update installer...'.tr,
    DesktopUpdateStage.installing => 'Installing update...'.tr,
  };

  Future<DesktopUpdateAction?> _showUpdateFailure(
    BuildContext context,
    DesktopUpdateStage stage,
  ) => showDialog<DesktopUpdateAction>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: Text('Automatic update failed'.tr),
      content: Text(switch (stage) {
        DesktopUpdateStage.downloading => 'Could not download the update.'.tr,
        DesktopUpdateStage.verifying =>
          'Could not verify the update signature or checksum.'.tr,
        DesktopUpdateStage.openingInstaller =>
          'Could not open the update installer.'.tr,
        DesktopUpdateStage.installing =>
          'The package manager did not install the update.'.tr,
      }),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text('Close'.tr),
        ),
        TextButton(
          onPressed: () =>
              Navigator.pop(context, DesktopUpdateAction.changelog),
          child: Text('Open Official Releases'.tr),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, DesktopUpdateAction.update),
          child: Text('Retry'.tr),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    return widget.child;
  }
}
