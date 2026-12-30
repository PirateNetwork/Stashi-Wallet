/// Settings screen - Wallet configuration
library;

import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart' show getSaveLocation;

import 'package:material_ui/material_ui.dart';

import '../../ui/atoms/p_icon.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:share_plus/share_plus.dart';

import '../../design/deep_space_theme.dart';
import '../../core/ffi/ffi_bridge.dart';
import '../../core/crypto/mnemonic_language.dart';
import '../../core/providers/wallet_providers.dart';
import '../../core/providers/app_version_provider.dart';
import '../../core/platform/platform_utils.dart';
import '../keys/key_capabilities.dart';
import 'providers/preferences_providers.dart';
import 'providers/theme_preferences.dart';
import 'providers/transport_providers.dart';
import 'widgets/screen_capture_tile.dart';
import 'widgets/wallet_rescan_dialog.dart';
import '../../ui/molecules/p_list_tile.dart';
import '../../ui/molecules/connection_status_indicator.dart';
import '../../ui/molecules/wallet_switcher.dart';
import '../../ui/organisms/p_app_bar.dart';
import '../../ui/organisms/p_page_body.dart';
import '../../ui/organisms/p_scaffold.dart';
import '../../core/logging/debug_log_controller.dart';
import '../../core/i18n/arb_text_localizer.dart';

export '../../core/providers/app_version_provider.dart' show appVersionProvider;

/// Settings screen
class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key, this.useScaffold = true});

  final bool useScaffold;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(localePreferenceProvider);
    final size = MediaQuery.of(context).size;
    final isMobile = AppSpacing.isHandset(size);
    final isDesktop = isDesktopPlatform && !isMobile;
    final content = PPageBody(
      maxWidth: 760,
      padding: EdgeInsets.zero,
      builder: (context, padding) => ListView(
        padding: padding,
        children: [
          _SettingsSection(
            title: 'Appearance'.tr,
            children: [
              Consumer(
                builder: (context, ref, _) {
                  final themeMode = ref.watch(appThemeModeProvider);
                  final theme = ref.watch(walletThemeProvider);
                  return PListTile(
                    leading: const PIcon(Icons.dark_mode_outlined),
                    title: 'Theme'.tr,
                    subtitle: '${theme.name} · ${themeMode.label}',
                    onTap: () => context.push('/settings/theme'),
                    trailing: const PIcon(Icons.chevron_right),
                  );
                },
              ),
              Consumer(
                builder: (context, ref, _) {
                  final currency = ref.watch(currencyPreferenceProvider);
                  return PListTile(
                    leading: const PIcon(Icons.currency_bitcoin),
                    title: 'Currency'.tr,
                    subtitle: currency.code,
                    onTap: () => context.push('/settings/currency'),
                    trailing: const PIcon(Icons.chevron_right),
                  );
                },
              ),
              Consumer(
                builder: (context, ref, _) {
                  final locale = ref.watch(localePreferenceProvider);
                  final subtitle = locale.label;
                  return PListTile(
                    leading: const PIcon(Icons.language_outlined),
                    title: 'Language'.tr,
                    subtitle: subtitle,
                    onTap: () => context.push('/settings/language'),
                    trailing: const PIcon(Icons.chevron_right),
                  );
                },
              ),
              Consumer(
                builder: (context, ref, _) {
                  final language = ref.watch(
                    seedPhraseLanguagePreferenceProvider,
                  );
                  return PListTile(
                    leading: const PIcon(Icons.key_outlined),
                    title: 'Seed phrase language'.tr,
                    subtitle: language.nativeLabel,
                    onTap: () => context.push('/settings/seed-language'),
                    trailing: const PIcon(Icons.chevron_right),
                  );
                },
              ),
            ],
          ),

          _SettingsSection(
            title: 'Security'.tr,
            topPadding: isMobile ? AppSpacing.lg : AppSpacing.xl,
            children: [
              Consumer(
                builder: (context, ref, _) {
                  final enabled = ref.watch(biometricsEnabledProvider);
                  final resolved = ref.watch(resolvedBiometricsEnabledProvider);
                  final availability = ref.watch(biometricAvailabilityProvider);
                  final subtitle = resolved.when(
                    data: (resolvedEnabled) => availability.when(
                      data: (available) {
                        if (!available) return 'Unavailable';
                        return resolvedEnabled ? 'On' : 'Off';
                      },
                      loading: () => 'Checking...'.tr,
                      error: (_, _) => enabled ? 'On'.tr : 'Off'.tr,
                    ),
                    loading: () => 'Checking...'.tr,
                    error: (_, _) => enabled ? 'On'.tr : 'Off'.tr,
                  );
                  return PListTile(
                    leading: const PIcon(Icons.fingerprint),
                    title: 'Biometrics'.tr,
                    subtitle: subtitle,
                    onTap: () => context.push('/settings/biometrics'),
                    trailing: const PIcon(Icons.chevron_right),
                  );
                },
              ),
              PListTile(
                leading: const PIcon(Icons.lock_reset_outlined),
                title: 'Change passphrase'.tr,
                subtitle: 'Update your app unlock passphrase'.tr,
                onTap: () => context.push('/settings/passphrase'),
                trailing: const PIcon(Icons.chevron_right),
              ),
              const ScreenCaptureTile(),
              PListTile(
                leading: PIcon(Icons.emergency, color: AppColors.warning),
                title: 'Duress passphrase'.tr,
                subtitle: 'Decoy wallet access'.tr,
                onTap: () => context.push('/settings/panic-pin'),
                trailing: const PIcon(Icons.chevron_right),
              ),
            ],
          ),

          _SettingsSection(
            title: 'Backups'.tr,
            children: [
              Consumer(
                builder: (context, ref, _) {
                  final wallet = ref.watch(activeWalletMetaProvider);
                  final inventoryAsync = wallet == null || wallet.watchOnly
                      ? null
                      : ref.watch(walletKeyGroupsProvider(wallet.id));
                  final inventoryState = wallet == null
                      ? null
                      : WalletKeyInventoryState.resolve(
                          wallet: wallet,
                          inventory: inventoryAsync,
                        );
                  final (
                    String subtitle,
                    VoidCallback? onTap,
                    Widget? trailing,
                  ) = switch (inventoryState) {
                    null => ('No active wallet'.tr, null, null),
                    WalletKeyInventoryLoading() => (
                      'Checking keys...'.tr,
                      null,
                      null,
                    ),
                    WalletKeyInventoryError() => (
                      'Could not load key details. Tap to retry.'.tr,
                      () => ref.invalidate(walletKeyGroupsProvider(wallet!.id)),
                      const PIcon(Icons.refresh_outlined),
                    ),
                    WalletKeyInventoryReady(:final capabilities)
                        when capabilities.isWatchOnly =>
                      ('Unavailable for view-only wallets'.tr, null, null),
                    WalletKeyInventoryReady(:final capabilities)
                        when !capabilities.hasSeed =>
                      (
                        'No recovery phrase. Export keys under Keys & addresses.'
                            .tr,
                        null,
                        null,
                      ),
                    WalletKeyInventoryReady(:final capabilities) => (
                      capabilities.hasImportedSpendingKeys
                          ? 'View your recovery phrase (imported keys need separate backup)'
                                .tr
                          : 'View your recovery phrase'.tr,
                      () => context.push(
                        Uri(
                          path: '/settings/export-seed',
                          queryParameters: {'walletId': wallet!.id},
                        ).toString(),
                      ),
                      const PIcon(Icons.chevron_right),
                    ),
                  };
                  return PListTile(
                    leading: PIcon(
                      Icons.key_outlined,
                      color: AppColors.warning,
                    ),
                    title: 'Backup seed phrase'.tr,
                    subtitle: subtitle,
                    onTap: onTap,
                    trailing: trailing,
                  );
                },
              ),
            ],
          ),

          _SettingsSection(
            title: 'Privacy and Network'.tr,
            children: [
              Consumer(
                builder: (context, ref, _) {
                  final endpointAsync = ref.watch(lightdEndpointConfigProvider);
                  final subtitle = endpointAsync.when(
                    data: (config) => config.displayString,
                    loading: () => 'Loading...'.tr,
                    error: (_, _) => FfiBridge.defaultLightdUrl,
                  );
                  return PListTile(
                    leading: const PIcon(Icons.dns_outlined),
                    title: 'Node'.tr,
                    subtitle: subtitle,
                    onTap: () => context.push('/settings/node-picker'),
                    trailing: const PIcon(Icons.chevron_right),
                  );
                },
              ),
              Consumer(
                builder: (context, ref, _) {
                  final config = ref.watch(transportConfigProvider);
                  final subtitle = switch (config.mode) {
                    'tor' => 'Current: Tor'.tr,
                    'direct' => 'Current: Direct'.tr,
                    'socks5' => 'Current: SOCKS5'.tr,
                    'i2p' => 'Current: I2P'.tr,
                    _ => 'Current: {mode}'.trArgs({'mode': config.mode}),
                  };
                  return PListTile(
                    leading: const PIcon(Icons.shield_outlined),
                    title: 'Transport'.tr,
                    subtitle: subtitle,
                    onTap: () => context.push('/settings/privacy-shield'),
                    trailing: const PIcon(Icons.chevron_right),
                  );
                },
              ),
              PListTile(
                leading: const PIcon(Icons.wifi_tethering_off_outlined),
                title: 'External connections'.tr,
                subtitle: 'Prices, updates and swap services'.tr,
                onTap: () => context.push('/settings/outbound-apis'),
                trailing: const PIcon(Icons.chevron_right),
              ),
            ],
          ),

          _SettingsSection(
            title: 'Wallet'.tr,
            children: [
              PListTile(
                leading: const PIcon(Icons.contacts_outlined),
                title: 'Address Book'.tr,
                onTap: () => context.push('/settings/address-book'),
                trailing: const PIcon(Icons.chevron_right),
              ),
              PListTile(
                leading: const PIcon(Icons.vpn_key_outlined),
                title: 'Keys & addresses'.tr,
                subtitle: 'Manage imported keys and addresses'.tr,
                onTap: () => context.push('/settings/keys'),
                trailing: const PIcon(Icons.chevron_right),
              ),
              Consumer(
                builder: (context, ref, _) {
                  final walletId = ref.watch(activeWalletProvider);
                  final walletMeta = ref.watch(activeWalletMetaProvider);
                  final isWatchOnly = walletMeta?.watchOnly ?? false;
                  final enabledAsync = ref.watch(
                    autoConsolidationEnabledProvider,
                  );
                  Widget buildTile({
                    required bool enabled,
                    required bool loading,
                  }) {
                    final status = enabled ? 'On'.tr : 'Off'.tr;
                    final subtitle = walletId == null
                        ? 'No active wallet'.tr
                        : isWatchOnly
                        ? 'Unavailable for view-only wallets'.tr
                        : loading
                        ? 'Loading...'.tr
                        : '{status} - Combine unlabeled notes during sends'
                              .trArgs({'status': status});
                    return PListTile(
                      leading: const PIcon(Icons.merge_type_outlined),
                      title: 'Auto consolidation'.tr,
                      subtitle: subtitle,
                      trailing: Switch(
                        value: !isWatchOnly && enabled,
                        onChanged: walletId == null || isWatchOnly || loading
                            ? null
                            : (value) async {
                                await FfiBridge.setAutoConsolidationEnabled(
                                  walletId,
                                  value,
                                );
                                ref.invalidate(
                                  autoConsolidationEnabledProvider,
                                );
                              },
                      ),
                    );
                  }

                  return enabledAsync.when(
                    data: (enabled) =>
                        buildTile(enabled: enabled, loading: false),
                    loading: () => buildTile(enabled: false, loading: true),
                    error: (_, _) => buildTile(enabled: false, loading: false),
                  );
                },
              ),
            ],
          ),

          _SettingsSection(
            title: 'Advanced'.tr,
            children: [
              Consumer(
                builder: (context, ref, _) {
                  final meta = ref.watch(activeWalletMetaProvider);
                  final subtitle = meta == null
                      ? 'Not set'.tr
                      : 'Block {height}'.trArgs({
                          'height': _formatHeight(meta.birthdayHeight),
                        });
                  return PListTile(
                    leading: const PIcon(Icons.cake_outlined),
                    title: 'Birthday height'.tr,
                    subtitle: subtitle,
                    onTap: () => context.push('/settings/birthday-height'),
                    trailing: const PIcon(Icons.chevron_right),
                  );
                },
              ),
              Consumer(
                builder: (context, ref, _) {
                  return PListTile(
                    leading: const PIcon(Icons.refresh_outlined),
                    title: 'Rescan blockchain'.tr,
                    subtitle: 'Rebuild wallet state'.tr,
                    onTap: () {
                      unawaited(showWalletRescanDialog(context));
                    },
                    trailing: const PIcon(Icons.chevron_right),
                  );
                },
              ),
              Consumer(
                builder: (context, ref, _) {
                  final enabled = ref.watch(debugLoggingProvider);
                  return PListTile(
                    leading: const PIcon(Icons.bug_report_outlined),
                    title: 'Debug logging'.tr,
                    subtitle: enabled ? 'On'.tr : 'Off'.tr,
                    onTap: () => enabled
                        ? _showDebugLogActions(context, ref)
                        : _setDebugLogging(context, ref, true),
                    trailing: Switch(
                      value: enabled,
                      onChanged: (value) =>
                          _setDebugLogging(context, ref, value),
                    ),
                  );
                },
              ),
            ],
          ),

          _SettingsSection(
            title: 'About'.tr,
            children: [
              Consumer(
                builder: (context, ref, _) {
                  final versionAsync = ref.watch(appVersionProvider);
                  final subtitle = versionAsync.when(
                    data: (value) => value == 'Unknown' ? 'Unknown'.tr : value,
                    loading: () => 'Loading...'.tr,
                    error: (_, _) => 'Unknown'.tr,
                  );
                  return PListTile(
                    leading: const PIcon(Icons.info_outlined),
                    title: 'Version'.tr,
                    subtitle: subtitle,
                    trailing: null,
                  );
                },
              ),
              PListTile(
                leading: const PIcon(Icons.verified_user),
                title: 'Verify build'.tr,
                subtitle: 'Reproducible build check'.tr,
                onTap: () => context.push('/settings/verify-build'),
                trailing: const PIcon(Icons.chevron_right),
              ),
              PListTile(
                leading: const PIcon(Icons.article_outlined),
                title: 'Terms and privacy'.tr,
                onTap: () => context.push('/settings/terms'),
                trailing: const PIcon(Icons.chevron_right),
              ),
              PListTile(
                leading: const PIcon(Icons.code_outlined),
                title: 'Open source licenses'.tr,
                onTap: () => context.push('/settings/licenses'),
                trailing: const PIcon(Icons.chevron_right),
              ),
            ],
          ),

          const SizedBox(height: AppSpacing.xxl),
        ],
      ),
    );

    final appBarActions = [
      ConnectionStatusIndicator(
        full: !isMobile,
        onTap: () => context.push('/settings/privacy-shield'),
      ),
      if (!isMobile) const WalletSwitcherButton(compact: true),
    ];

    if (!useScaffold) {
      if (isDesktop) {
        return content;
      }
      return PScaffold(
        title: 'Settings'.tr,
        useSafeArea: false,
        appBar: PAppBar(
          title: 'Settings'.tr,
          subtitle: 'Security and privacy controls.'.tr,
          actions: appBarActions,
          onBack: () {
            // The Settings tab replaces the previous tab. Settings opened
            // over an existing task can still return to that task.
            if (context.canPop()) {
              context.pop();
            } else {
              context.go('/home');
            }
          },
        ),
        body: content,
      );
    }

    return PScaffold(
      title: 'Settings'.tr,
      appBar: isDesktop
          ? null
          : PAppBar(
              title: 'Settings'.tr,
              subtitle: 'Security and privacy controls.'.tr,
              actions: appBarActions,
            ),
      body: content,
    );
  }

  Future<void> _setDebugLogging(
    BuildContext context,
    WidgetRef ref,
    bool enabled,
  ) async {
    if (enabled) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          backgroundColor: AppColors.surface,
          title: Text('Enable debug logging?'.tr),
          content: Text(
            'Debug logs can contain troubleshooting metadata. Exported logs are redacted, but only enable this while reproducing an issue.'
                .tr,
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text('Cancel'.tr),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text('Enable'.tr),
            ),
          ],
        ),
      );
      if (confirmed != true) {
        return;
      }
    }

    await ref.read(debugLoggingProvider.notifier).setEnabled(enabled: enabled);
    if (!context.mounted) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          enabled ? 'Debug logging enabled'.tr : 'Debug logs cleared'.tr,
        ),
        backgroundColor: enabled
            ? AppColors.successBackground
            : AppColors.infoBackground,
      ),
    );
  }

  Future<void> _showDebugLogActions(BuildContext context, WidgetRef ref) async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        scrollable: true,
        backgroundColor: AppColors.surface,
        title: Text('Debug logging'.tr),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Share a redacted copy or clear the current log.'.tr),
              const SizedBox(height: AppSpacing.md),
              if (isDesktopPlatform)
                ListTile(
                  onTap: () async {
                    Navigator.of(dialogContext).pop();
                    try {
                      await DebugLogController.openLogFolder();
                    } catch (_) {
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('Could not open log folder'.tr)),
                      );
                    }
                  },
                  leading: const PIcon(Icons.folder_open_outlined),
                  contentPadding: EdgeInsets.zero,
                  title: Text('Open log folder'.tr),
                ),
              ListTile(
                onTap: () async {
                  Navigator.of(dialogContext).pop();
                  await DebugLogController.clearAllLogs();
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text('Debug logs cleared'.tr),
                        backgroundColor: AppColors.infoBackground,
                      ),
                    );
                  }
                },
                leading: const PIcon(Icons.delete_outline),
                contentPadding: EdgeInsets.zero,
                title: Text('Clear'.tr),
              ),
              const _DebugLogExport(),
              ListTile(
                onTap: () async {
                  Navigator.of(dialogContext).pop();
                  await _setDebugLogging(context, ref, false);
                },
                leading: const PIcon(Icons.power_settings_new),
                contentPadding: EdgeInsets.zero,
                title: Text('Disable'.tr),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text('Close'.tr),
          ),
        ],
      ),
    );
  }

  String _formatHeight(int height) {
    return height.toString().replaceAllMapped(
      RegExp(r'(\\d{1,3})(?=(\\d{3})+(?!\\d))'),
      (m) => '${m[1]},',
    );
  }
}

class _DebugLogExport extends ConsumerStatefulWidget {
  const _DebugLogExport();

  @override
  ConsumerState<_DebugLogExport> createState() => _DebugLogExportState();
}

class _DebugLogExportState extends ConsumerState<_DebugLogExport> {
  bool _busy = false;

  Future<void> _export() async {
    setState(() => _busy = true);
    try {
      final file = await DebugLogController.exportRedactedDebugLogFile();
      if (file == null) {
        if (mounted) _notify('No debug log found'.tr);
        return;
      }
      try {
        if (!mounted || !ref.read(appUnlockedProvider)) return;
        // share_plus cannot share files on Linux.
        if (Platform.isLinux) {
          final location = await getSaveLocation(
            suggestedName: 'pirate-debug-log-redacted.txt',
          );
          if (location == null || !mounted || !ref.read(appUnlockedProvider)) {
            return;
          }
          await file.copy(location.path);
        } else {
          await SharePlus.instance.share(
            ShareParams(
              files: [XFile(file.path)],
              text: 'Stashi Wallet debug log'.tr,
            ),
          );
        }
        if (mounted) Navigator.of(context).pop();
      } finally {
        if (Platform.isLinux) {
          await file.delete();
          await file.parent.delete();
        }
      }
    } catch (_) {
      if (mounted) _notify('Could not export the debug log.'.tr);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _notify(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) => ListTile(
    onTap: _busy ? null : _export,
    leading: _busy
        ? const SizedBox.square(
            dimension: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : PIcon(
            Platform.isLinux ? Icons.file_download_outlined : Icons.ios_share,
          ),
    contentPadding: EdgeInsets.zero,
    title: Text(Platform.isLinux ? 'Export'.tr : 'Share'.tr),
  );
}

/// Settings section widget
class _SettingsSection extends StatelessWidget {
  final String title;
  final List<Widget> children;
  final double? topPadding;

  const _SettingsSection({
    required this.title,
    required this.children,
    this.topPadding,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
            AppSpacing.lg,
            topPadding ?? AppSpacing.xl,
            AppSpacing.lg,
            AppSpacing.md,
          ),
          child: Semantics(
            header: true,
            child: Text(
              title,
              style: AppTypography.caption.copyWith(
                color: AppColors.textSecondary,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.1,
              ),
            ),
          ),
        ),
        ...children,
      ],
    );
  }
}
