import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/ffi/ffi_bridge.dart';
import '../../../core/ffi/generated/models.dart' show WalletMeta;
import '../../../core/i18n/arb_text_localizer.dart';
import '../../../core/logging/debug_log_writer.dart';
import '../../../core/providers/wallet_providers.dart';
import '../../../design/tokens/colors.dart';
import '../../../design/tokens/spacing.dart';
import '../../../design/tokens/typography.dart';
import '../../../ui/atoms/p_button.dart';
import '../../../ui/molecules/inline_explain.dart';
import '../../../ui/molecules/p_dialog.dart';

Future<void> _appendRescanLog(String message) async {
  try {
    final payload = jsonEncode({
      'id': 'log_dart_rescan',
      'timestamp': DateTime.now().millisecondsSinceEpoch,
      'message': message,
    });
    await appendDebugLogLine(payload);
  } catch (_) {
    // Ignore debug log write failures.
  }
}

/// Shows a wallet-scoped blockchain rescan confirmation dialog.
///
/// Purpose: Prompts the user for a starting block height and starts a rescan
/// on [wallet] (or the currently active wallet when [wallet] is omitted).
/// Inputs: [context], [ref], and optional target [wallet] metadata.
/// Outputs: Completes when the dialog closes and any requested rescan starts.
/// Side effects: May switch active wallet and trigger `rescanWalletProvider`.
Future<void> showWalletRescanDialog(
  BuildContext context,
  WidgetRef ref, {
  WalletMeta? wallet,
}) async {
  if (!context.mounted) return;

  final activeMeta = ref.read(activeWalletMetaProvider);
  final activeId = ref.read(activeWalletProvider);
  final targetWallet = wallet ?? activeMeta;
  final targetWalletId = targetWallet?.id ?? activeId;
  if (targetWalletId == null) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('No active wallet'.tr),
        backgroundColor: AppColors.of(context).error,
      ),
    );
    return;
  }

  final isTargetActive = targetWalletId == activeId;
  final repairPaused =
      isTargetActive &&
      (ref.read(syncProgressStreamProvider).asData?.value?.isRepairPaused ??
          false);

  final suggestedFuture = repairPaused
      ? Future<int?>.value(targetWallet?.birthdayHeight)
      : (isTargetActive
                ? ref.read(lastCheckpointProvider.future)
                : FfiBridge.getLastCheckpoint(targetWalletId))
            .then((checkpoint) => checkpoint?.height)
            .timeout(const Duration(seconds: 2), onTimeout: () => null)
            .catchError((Object _) => null);

  final initialHeight = (targetWallet?.birthdayHeight ?? 1) > 0
      ? (targetWallet?.birthdayHeight ?? 1)
      : 1;
  final controller = TextEditingController(text: initialHeight.toString());
  int? suggestedHeight;
  var appliedSuggested = false;

  try {
    final confirmed = await PDialog.show<bool>(
      context: context,
      title: 'Rescan Blockchain'.tr,
      content: FutureBuilder<int?>(
        future: suggestedFuture,
        builder: (dialogContext, snapshot) {
          final colors = AppColors.of(dialogContext);
          final isLoading = snapshot.connectionState == ConnectionState.waiting;
          if (!isLoading && snapshot.hasData) {
            suggestedHeight = snapshot.data;
            if (!appliedSuggested && suggestedHeight != null) {
              appliedSuggested = true;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!dialogContext.mounted) return;
                controller.text = suggestedHeight.toString();
              });
            }
          }
          final helperText = suggestedHeight == null
              ? 'Enter a block height from before the earliest missing transaction.'
                    .tr
              : 'Suggested: {height}'.trArgs({'height': suggestedHeight});

          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (targetWallet != null) ...[
                Text(
                  'Wallet: {walletName}'.trArgs({
                    'walletName': targetWallet.name,
                  }),
                  style: PTypography.labelMedium(color: colors.textPrimary),
                ),
                const SizedBox(height: PSpacing.xs),
              ],
              Text(
                'This will rebuild wallet state and may take a while.'.tr,
                style: PTypography.bodyMedium(color: colors.textSecondary),
              ),
              const SizedBox(height: PSpacing.md),
              TextField(
                controller: controller,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: InputDecoration(
                  labelText: 'Start height'.tr,
                  hintText: 'e.g., 1'.tr,
                  helperText: helperText,
                  helperMaxLines: 2,
                ),
              ),
              const SizedBox(height: PSpacing.md),
              InlineExplain(
                text:
                    'Rescanning rechecks blocks against keys already in this wallet. Missing funds from another key or higher seed account (#6+) must be added in Keys & addresses.'
                        .tr,
              ),
            ],
          );
        },
      ),
      actions: [
        PDialogAction(label: 'Cancel'.tr, variant: PButtonVariant.outline),
        PDialogAction<bool>(label: 'Rescan'.tr, result: true),
      ],
    );

    if (!(confirmed ?? false)) {
      return;
    }

    final fromHeight = int.tryParse(controller.text.trim());
    if (fromHeight == null || fromHeight <= 0) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Enter a valid block height to rescan from.'.tr),
            backgroundColor: AppColors.of(context).error,
          ),
        );
      }
      return;
    }

    await _appendRescanLog('rescan requested from_height=$fromHeight');
    ref.invalidate(syncProgressStreamProvider);
    unawaited(
      ref
          .read(rescanWalletProvider)(targetWalletId, fromHeight)
          .then(
            (_) => _appendRescanLog(
              'rescan call completed from_height=$fromHeight',
            ),
          )
          .catchError((Object e) async {
            await _appendRescanLog(
              'rescan call failed from_height=$fromHeight error=$e',
            );
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    'Failed to start rescan: {error}'.trArgs({'error': e}),
                  ),
                  backgroundColor: AppColors.of(context).error,
                ),
              );
            }
          }),
    );

    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Rescan started from block {height}'.trArgs({'height': fromHeight}),
          ),
          backgroundColor: AppColors.of(context).success,
        ),
      );
    }
  } finally {
    controller.dispose();
  }
}
