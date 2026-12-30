import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/errors/wallet_error_messages.dart';
import '../../../core/ffi/ffi_bridge.dart';
import '../../../core/ffi/generated/models.dart' show WalletMeta;
import '../../../core/i18n/arb_text_localizer.dart';
import '../../../core/logging/debug_log_writer.dart';
import '../../../core/providers/wallet_providers.dart';
import '../../../design/tokens/colors.dart';
import '../../../design/tokens/spacing.dart';
import '../../../design/tokens/typography.dart';
import '../../../ui/atoms/p_button.dart';
import '../../../ui/atoms/p_text_button.dart';
import '../../../ui/molecules/inline_explain.dart';

Future<void> _appendRescanLog({
  required String event,
  required int fromHeight,
  String? failureCategory,
}) async {
  try {
    final payload = jsonEncode({
      'id': 'log_dart_rescan',
      'timestamp': DateTime.now().millisecondsSinceEpoch,
      'event': event,
      'from_height': fromHeight,
      'failure_category': ?failureCategory,
    });
    await appendDebugLogLine(payload);
  } catch (_) {
    // Ignore debug log write failures.
  }
}

/// Optional checkpoint lookup override for widget tests exercising delayed
/// checkpoint suggestions without live FFI.
final walletRescanCheckpointLookupProvider =
    Provider<Future<int?> Function(WalletId walletId)>((ref) {
      return (WalletId walletId) async {
        final activeId = ref.read(activeWalletProvider);
        final checkpoint = activeId == walletId
            ? await ref.read(lastCheckpointProvider.future)
            : await FfiBridge.getLastCheckpoint(walletId);
        return checkpoint?.height;
      };
    });

/// Shows a wallet-scoped blockchain rescan confirmation dialog.
///
/// Purpose: Prompts the user for a starting block height, awaits backend
/// acceptance of the rescan on [wallet] (or the currently active wallet when
/// omitted), and shows a single success or sanitized failure notification.
/// Inputs: Surviving [context] and optional target [wallet] metadata.
/// Outputs: Completes after the dialog closes and any confirmed rescan request
/// has been accepted or rejected by the backend.
/// Side effects: May activate [wallet] and invoke `rescanWalletProvider`.
Future<void> showWalletRescanDialog(
  BuildContext context, {
  WalletMeta? wallet,
}) async {
  if (!context.mounted) return;

  final container = ProviderScope.containerOf(context, listen: false);
  final activeMeta = container.read(activeWalletMetaProvider);
  final activeId = container.read(activeWalletProvider);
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

  await showDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierColor: AppColors.of(context).backgroundOverlay,
    builder: (_) => _WalletRescanDialog(
      targetWalletId: targetWalletId,
      initialWallet: targetWallet,
    ),
  );
}

class _WalletRescanDialog extends ConsumerStatefulWidget {
  const _WalletRescanDialog({
    required this.targetWalletId,
    required this.initialWallet,
  });

  final WalletId targetWalletId;
  final WalletMeta? initialWallet;

  @override
  ConsumerState<_WalletRescanDialog> createState() =>
      _WalletRescanDialogState();
}

class _WalletRescanDialogState extends ConsumerState<_WalletRescanDialog> {
  late final TextEditingController _controller;
  int? _suggestedHeight;
  bool _userEdited = false;
  bool _applyingSuggested = false;
  bool _isSubmitting = false;
  String? _validationError;

  @override
  void initState() {
    super.initState();
    final initialHeight = (widget.initialWallet?.birthdayHeight ?? 1) > 0
        ? (widget.initialWallet?.birthdayHeight ?? 1)
        : 1;
    _controller = TextEditingController(text: initialHeight.toString());
    _controller.addListener(_onHeightChanged);
    unawaited(_loadSuggestedHeight());
  }

  @override
  void dispose() {
    _controller.removeListener(_onHeightChanged);
    _controller.dispose();
    super.dispose();
  }

  void _onHeightChanged() {
    if (_applyingSuggested) return;
    _userEdited = true;
    if (_validationError != null && mounted) {
      setState(() => _validationError = null);
    }
  }

  Future<void> _loadSuggestedHeight() async {
    final activeId = ref.read(activeWalletProvider);
    final isTargetActive = widget.targetWalletId == activeId;
    final repairPaused =
        isTargetActive &&
        (ref.read(syncProgressStreamProvider).asData?.value?.isRepairPaused ??
            false);

    final int? suggested;
    if (repairPaused) {
      suggested = widget.initialWallet?.birthdayHeight;
    } else {
      suggested = await ref
          .read(walletRescanCheckpointLookupProvider)(widget.targetWalletId)
          .timeout(const Duration(seconds: 2), onTimeout: () => null)
          .catchError((Object _) => null);
    }

    if (!mounted || suggested == null || suggested <= 0) return;

    setState(() {
      _suggestedHeight = suggested;
      if (!_userEdited) {
        _applyHeightText(suggested.toString());
      }
    });
  }

  void _applyHeightText(String text) {
    _applyingSuggested = true;
    _controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    _applyingSuggested = false;
  }

  Future<void> _submit() async {
    if (_isSubmitting) return;
    final fromHeight = int.tryParse(_controller.text.trim());
    if (fromHeight == null || fromHeight <= 0) {
      setState(
        () => _validationError = 'Enter a valid block height to rescan from.'
            .tr,
      );
      return;
    }

    final messenger = ScaffoldMessenger.maybeOf(context);
    final colors = AppColors.of(context);
    final container = ProviderScope.containerOf(context, listen: false);
    final navigator = Navigator.of(context);

    setState(() {
      _isSubmitting = true;
      _validationError = null;
    });

    await _appendRescanLog(
      event: 'rescan_requested',
      fromHeight: fromHeight,
    );

    try {
      await container.read(rescanWalletProvider)(
        widget.targetWalletId,
        fromHeight,
      );
      await _appendRescanLog(
        event: 'rescan_accepted',
        fromHeight: fromHeight,
      );
      if (mounted) {
        navigator.pop();
      }
      messenger?.showSnackBar(
        SnackBar(
          content: Text(
            'Rescan started from block {height}'.trArgs({'height': fromHeight}),
          ),
          backgroundColor: colors.success,
        ),
      );
    } catch (e) {
      final category = rescanFailureCategory(e);
      await _appendRescanLog(
        event: 'rescan_failed',
        fromHeight: fromHeight,
        failureCategory: category,
      );
      if (mounted) {
        navigator.pop();
      }
      messenger?.showSnackBar(
        SnackBar(
          content: Text(rescanErrorMessage(e)),
          backgroundColor: colors.error,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final resolvedWallet =
        ref.watch(walletMetaByIdProvider(widget.targetWalletId)) ??
        widget.initialWallet;
    final helperText = _suggestedHeight == null
        ? 'Enter a block height from before the earliest missing transaction.'
              .tr
        : 'Suggested: {height}'.trArgs({'height': _suggestedHeight});
    final showApplySuggestion =
        _suggestedHeight != null &&
        _userEdited &&
        _controller.text.trim() != _suggestedHeight.toString();

    final maxHeight = MediaQuery.of(context).size.height * 0.84;
    return PopScope(
      canPop: !_isSubmitting,
      child: Dialog(
        insetPadding: EdgeInsets.symmetric(
          horizontal: MediaQuery.sizeOf(context).width < 400 ? 16 : 40,
          vertical: 24,
        ),
        backgroundColor: colors.backgroundElevated,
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
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Rescan Blockchain'.tr,
                        style: PTypography.heading4(color: colors.textPrimary),
                      ),
                      SizedBox(height: PSpacing.md),
                      if (resolvedWallet != null) ...[
                        Text(
                          'Wallet: {walletName}'.trArgs({
                            'walletName': resolvedWallet.name,
                          }),
                          style: PTypography.labelMedium(
                            color: colors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: PSpacing.xs),
                      ],
                      Text(
                        'This will rebuild wallet state and may take a while.'
                            .tr,
                        style: PTypography.bodyMedium(
                          color: colors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: PSpacing.md),
                      TextField(
                        controller: _controller,
                        enabled: !_isSubmitting,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                        decoration: InputDecoration(
                          labelText: 'Start height'.tr,
                          hintText: 'e.g., 1'.tr,
                          helperText: helperText,
                          helperMaxLines: 2,
                          errorText: _validationError,
                        ),
                      ),
                      if (showApplySuggestion) ...[
                        const SizedBox(height: PSpacing.xs),
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: PTextButton(
                            label: 'Use suggested height ({height})'.trArgs({
                              'height': _suggestedHeight,
                            }),
                            variant: PTextButtonVariant.subtle,
                            compact: true,
                            onPressed: _isSubmitting
                                ? null
                                : () {
                                    setState(() {
                                      _applyHeightText(
                                        _suggestedHeight.toString(),
                                      );
                                      _validationError = null;
                                    });
                                  },
                          ),
                        ),
                      ],
                      const SizedBox(height: PSpacing.md),
                      InlineExplain(
                        text:
                            'Rescanning rechecks blocks against keys already in this wallet. Missing funds from another key or higher seed account (#6+) must be added in Keys & addresses.'
                                .tr,
                      ),
                    ],
                  ),
                ),
              ),
              SizedBox(height: PSpacing.lg),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: Wrap(
                  alignment: WrapAlignment.end,
                  spacing: PSpacing.sm,
                  runSpacing: PSpacing.sm,
                  children: [
                    PButton(
                      onPressed: _isSubmitting
                          ? null
                          : () => Navigator.of(context).pop(),
                      variant: PButtonVariant.outline,
                      child: Text('Cancel'.tr),
                    ),
                    PButton(
                      onPressed: _isSubmitting ? null : _submit,
                      loading: _isSubmitting,
                      child: Text('Rescan'.tr),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
