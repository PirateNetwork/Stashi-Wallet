import 'dart:async';
import 'dart:convert';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'package:share_plus/share_plus.dart';

import '../../../ui/atoms/p_icon.dart';
import '../../../core/i18n/arb_text_localizer.dart';
import '../../../core/swaps/swap_amount_utils.dart';
import '../../../core/swaps/swap_execution_journal.dart';
import '../../../core/swaps/swap_history_csv.dart';
import '../../../core/swaps/swap_models.dart';
import '../../../core/swaps/swap_order_progress.dart';
import '../../../design/tokens/colors.dart';
import '../../../design/tokens/spacing.dart';
import '../../../design/tokens/typography.dart';
import '../../../ui/atoms/p_button.dart';
import '../../../ui/molecules/p_card.dart';
import '../swap_order_pause.dart';

class SwapOpenOrdersPanel extends StatefulWidget {
  const SwapOpenOrdersPanel({
    required this.intents,
    required this.onCancel,
    required this.onResume,
    super.key,
  });

  final List<SwapIntent> intents;
  final Future<void> Function(SwapIntent intent) onCancel;
  final void Function(SwapIntent intent) onResume;

  @override
  State<SwapOpenOrdersPanel> createState() => _SwapOpenOrdersPanelState();
}

class _SwapOpenOrdersPanelState extends State<SwapOpenOrdersPanel> {
  final _pending = <String>{};
  final _errors = <String, String>{};

  Future<void> _cancel(SwapIntent intent) async {
    if (_pending.contains(intent.id)) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Cancel unfilled order?'.tr),
        content: Text(
          'Only the unfilled portion can be cancelled. Any matched swaps will continue settling. Unused funds remain in your swap balance.'
              .tr,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text('Keep order'.tr),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text('Cancel order'.tr),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _pending.add(intent.id);
      _errors.remove(intent.id);
    });
    try {
      await widget.onCancel(intent);
    } catch (_) {
      if (mounted) {
        setState(
          () => _errors[intent.id] = 'The order could not be cancelled. Check its current status before trying again.'
              .tr,
        );
      }
    } finally {
      if (mounted) setState(() => _pending.remove(intent.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final intents = widget.intents;
    if (intents.isEmpty) return const SizedBox.shrink();

    return PCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Orders & settlement'.tr,
            style: PTypography.heading6(color: AppColors.textPrimary),
          ),
          const SizedBox(height: PSpacing.md),
          ...intents.map((intent) {
            final cancellation = SwapUnfilledCancellation.forIntent(intent);
            final status = _HistoryRow._statusFor(intent);
            final pauses = intent.makerPauses;
            return Padding(
              key: ValueKey(intent.id),
              padding: const EdgeInsets.only(bottom: PSpacing.sm),
              child: ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: Text(
                  intent.isRecoveryWithdrawal
                      ? 'Withdrawal'.tr
                      : '${intent.side == SwapSide.buyArrr ? 'Buy'.tr : 'Sell'.tr} ${intent.pair.displayName}',
                  style: PTypography.titleSmall(color: AppColors.textPrimary),
                ),
                subtitle: Text(
                  status.label,
                  style: PTypography.bodySmall(color: status.color),
                ),
                children: [
                  if (intent.isRecoveryWithdrawal)
                    _OrderDetail(
                      label: 'Amount'.tr,
                      value: _withdrawalSummary(intent),
                    )
                  else
                    _OrderDetail(
                      label: 'Trade amount'.tr,
                      value:
                          '${formatSwapAmount(intent.plan.plannedPayAmount)} ${intent.side == SwapSide.buyArrr ? intent.pair.relTicker : 'ARRR'}',
                    ),
                  if (intent.plan.limitPriceRelPerArrr != null)
                    _OrderDetail(
                      label: 'Limit price'.tr,
                      value:
                          '${intent.plan.limitPriceRelPerArrr} ${intent.pair.relTicker} / ARRR',
                    ),
                  _OrderDetail(
                    label: 'Created'.tr,
                    value: _HistoryRow._timeLabel(intent.createdAt),
                  ),
                  if (intent.actualPayAmount != null)
                    _OrderDetail(
                      label: 'Confirmed filled amount'.tr,
                      value:
                          '${formatSwapAmount(intent.actualPayAmount!)} ${intent.side == SwapSide.buyArrr ? intent.pair.relTicker : 'ARRR'}',
                    ),
                  if (intent.status == SwapIntentStatus.completed &&
                      intent.actualReceiveAmount != null)
                    _OrderDetail(
                      label: 'Confirmed received amount'.tr,
                      value:
                          '${formatSwapAmount(intent.actualReceiveAmount!)} ${intent.side == SwapSide.buyArrr ? 'ARRR' : intent.pair.relTicker}',
                    ),
                  if (intent.childSwapUuids.isNotEmpty)
                    _OrderDetail(
                      label: 'Matched swaps'.tr,
                      value: '${intent.childSwapUuids.length}',
                    ),
                  _OrderDetail(
                    label: 'Order ID'.tr,
                    value:
                        intent.limitOrderUuid ??
                        intent.marketSwapUuid ??
                        intent.id,
                  ),
                  if (pauses.isNotEmpty)
                    Text(
                      makerPauseMessage(pauses),
                      style: PTypography.bodySmall(
                        color: AppColors.textSecondary,
                      ),
                    ),
                  if (intent.status != SwapIntentStatus.limitOrderPlaced &&
                      intent.lastError != null)
                    Text(
                      intent.lastError!,
                      style: PTypography.bodySmall(color: AppColors.warning),
                    ),
                  if (intent.status == SwapIntentStatus.limitOrderPlaced &&
                      cancellation == SwapUnfilledCancellation.available) ...[
                    const SizedBox(height: PSpacing.sm),
                    Text(
                      'Matched proceeds are delivered when the order closes. Cancel the unfilled remainder to settle earlier.'
                          .tr,
                      style: PTypography.bodySmall(
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                  if (_errors[intent.id] != null)
                    Text(
                      _errors[intent.id]!,
                      style: PTypography.bodySmall(color: AppColors.error),
                    ),
                  const SizedBox(height: PSpacing.sm),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      PButton(
                        text: 'View details'.tr,
                        variant: PButtonVariant.outline,
                        onPressed: () => widget.onResume(intent),
                      ),
                      if (cancellation != SwapUnfilledCancellation.unavailable)
                        PButton(
                          text: 'Cancel order'.tr,
                          variant: PButtonVariant.ghost,
                          loading: _pending.contains(intent.id),
                          disabledTooltip:
                              cancellation ==
                                  SwapUnfilledCancellation.noneRemaining
                              ? 'No unfilled orders to cancel.'.tr
                              : null,
                          onPressed:
                              cancellation ==
                                      SwapUnfilledCancellation.available &&
                                  !_pending.contains(intent.id)
                              ? () => _cancel(intent)
                              : null,
                        ),
                    ],
                  ),
                  const SizedBox(height: PSpacing.md),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }
}

class _OrderDetail extends StatelessWidget {
  const _OrderDetail({required this.label, required this.value});
  final String label;
  final String value;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          label,
          style: PTypography.bodySmall(color: AppColors.textTertiary),
        ),
        const SizedBox(height: 2),
        SelectableText(
          value,
          style: PTypography.bodyMedium(color: AppColors.textPrimary),
        ),
      ],
    ),
  );
}

/// Compact list of recent swaps. Active rows can be resumed, and completed
/// rows can be reopened so users can inspect the final swap details later.
class SwapHistoryPanel extends StatefulWidget {
  const SwapHistoryPanel({
    required this.intents,
    required this.onResume,
    super.key,
  });

  final List<SwapIntent> intents;
  final void Function(SwapIntent intent) onResume;

  @override
  State<SwapHistoryPanel> createState() => _SwapHistoryPanelState();
}

class _SwapHistoryPanelState extends State<SwapHistoryPanel> {
  static const _pageSize = 5;

  _HistoryFilter _filter = _HistoryFilter.all;
  int _page = 0;
  bool _isExporting = false;

  @override
  void didUpdateWidget(SwapHistoryPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.intents != widget.intents) {
      final count = _filtered(widget.intents).length;
      final maxPage = _maxPage(count);
      if (_page > maxPage) _page = maxPage;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.intents.isEmpty) return const SizedBox.shrink();

    final filtered = _filtered(widget.intents);
    final maxPage = _maxPage(filtered.length);
    final page = _page.clamp(0, maxPage);
    final rows = filtered.skip(page * _pageSize).take(_pageSize).toList();

    return Padding(
      padding: const EdgeInsets.only(top: PSpacing.lg),
      child: PCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Recent swaps'.tr,
                    style: PTypography.heading6(color: AppColors.textPrimary),
                  ),
                ),
                IconButton(
                  tooltip: 'Export CSV'.tr,
                  icon: _isExporting
                      ? SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: AppColors.accentPrimary,
                          ),
                        )
                      : const PIcon(Icons.file_download_outlined),
                  onPressed: _isExporting
                      ? null
                      : () => unawaited(_exportCsv(context)),
                ),
                Text(
                  '${filtered.length}',
                  style: PTypography.labelMedium(
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: PSpacing.md),
            Wrap(
              spacing: PSpacing.sm,
              runSpacing: PSpacing.sm,
              children: [
                for (final filter in _HistoryFilter.values)
                  ChoiceChip(
                    label: Text(filter.label),
                    selected: _filter == filter,
                    onSelected: (_) {
                      setState(() {
                        _filter = filter;
                        _page = 0;
                      });
                    },
                  ),
              ],
            ),
            const SizedBox(height: PSpacing.md),
            if (rows.isEmpty)
              _EmptyHistoryFilter(filter: _filter)
            else
              for (final intent in rows)
                _HistoryRow(
                  intent: intent,
                  onResume: _canOpen(intent)
                      ? () => widget.onResume(intent)
                      : null,
                ),
            if (maxPage > 0) ...[
              const SizedBox(height: PSpacing.sm),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Text(
                    '${page + 1} / ${maxPage + 1}',
                    style: PTypography.labelSmall(
                      color: AppColors.textSecondary,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Previous'.tr,
                    icon: const PIcon(Icons.chevron_left),
                    onPressed: page == 0
                        ? null
                        : () => setState(() => _page = page - 1),
                  ),
                  IconButton(
                    tooltip: 'Next'.tr,
                    icon: const PIcon(Icons.chevron_right),
                    onPressed: page >= maxPage
                        ? null
                        : () => setState(() => _page = page + 1),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  List<SwapIntent> _filtered(List<SwapIntent> intents) {
    final sorted = intents.toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return switch (_filter) {
      _HistoryFilter.all => sorted,
      _HistoryFilter.active => sorted.where(_isActive).toList(),
      _HistoryFilter.completed =>
        sorted
            .where((intent) => intent.status == SwapIntentStatus.completed)
            .toList(),
      _HistoryFilter.failed =>
        sorted
            .where((intent) => intent.status == SwapIntentStatus.failed)
            .toList(),
      _HistoryFilter.cancelled =>
        sorted
            .where((intent) => intent.status == SwapIntentStatus.cancelled)
            .toList(),
    };
  }

  int _maxPage(int count) => count == 0 ? 0 : ((count - 1) ~/ _pageSize);

  Future<void> _exportCsv(BuildContext context) async {
    setState(() => _isExporting = true);
    try {
      final fileName = _csvFileName();
      final csv = buildSwapHistoryCsv(widget.intents);
      final file = XFile.fromData(
        Uint8List.fromList(utf8.encode(csv)),
        mimeType: 'text/csv',
        name: fileName,
      );

      if (_usesDesktopSaveDialog) {
        final location = await getSaveLocation(
          suggestedName: fileName,
          acceptedTypeGroups: [
            XTypeGroup(
              label: 'CSV',
              extensions: ['csv'],
              mimeTypes: ['text/csv'],
            ),
          ],
        );
        if (location == null) return;
        await file.saveTo(location.path);
        if (context.mounted) {
          _showExportSnack(context, 'Swap history exported.'.tr);
        }
      } else {
        await SharePlus.instance.share(
          ShareParams(files: [file], text: 'Stashi Wallet swap history'.tr),
        );
        if (context.mounted) {
          _showExportSnack(context, 'Swap history ready to share.'.tr);
        }
      }
    } catch (error) {
      if (context.mounted) {
        _showExportSnack(
          context,
          '${'Failed to export swap history'.tr}: $error',
          isError: true,
        );
      }
    } finally {
      if (mounted) setState(() => _isExporting = false);
    }
  }

  bool get _usesDesktopSaveDialog {
    if (kIsWeb) return false;
    return switch (defaultTargetPlatform) {
      TargetPlatform.linux ||
      TargetPlatform.macOS ||
      TargetPlatform.windows => true,
      _ => false,
    };
  }

  String _csvFileName() {
    final now = DateTime.now().toUtc();
    return 'pirate-swap-history-${now.year}${_two(now.month)}${_two(now.day)}-'
        '${_two(now.hour)}${_two(now.minute)}${_two(now.second)}.csv';
  }

  void _showExportSnack(
    BuildContext context,
    String message, {
    bool isError = false,
  }) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? AppColors.error : AppColors.success,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  static String _two(int value) => value.toString().padLeft(2, '0');

  static bool _isActive(SwapIntent intent) {
    return switch (intent.status) {
      SwapIntentStatus.prepared ||
      SwapIntentStatus.waitingForDeposit ||
      SwapIntentStatus.marketSwapStarted ||
      SwapIntentStatus.limitOrderPlaced ||
      SwapIntentStatus.settling ||
      SwapIntentStatus.refundPending ||
      SwapIntentStatus.recoveryRequired => true,
      _ => false,
    };
  }

  static bool _canOpen(SwapIntent intent) {
    return true;
  }
}

enum _HistoryFilter { all, active, completed, failed, cancelled }

extension _HistoryFilterLabel on _HistoryFilter {
  String get label {
    return switch (this) {
      _HistoryFilter.all => 'All'.tr,
      _HistoryFilter.active => 'Active'.tr,
      _HistoryFilter.completed => 'Completed'.tr,
      _HistoryFilter.failed => 'Failed'.tr,
      _HistoryFilter.cancelled => 'Cancelled'.tr,
    };
  }
}

class _EmptyHistoryFilter extends StatelessWidget {
  const _EmptyHistoryFilter({required this.filter});

  final _HistoryFilter filter;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(PSpacing.md),
      decoration: BoxDecoration(
        color: AppColors.backgroundElevated.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(PSpacing.radiusMD),
      ),
      child: Row(
        children: [
          PIcon(
            Icons.filter_list_off,
            color: AppColors.textSecondary,
            size: 18,
          ),
          const SizedBox(width: PSpacing.sm),
          Expanded(
            child: Text(
              'No {status} swaps yet.'.trArgs({
                'status': filter.label.toLowerCase(),
              }),
              style: PTypography.bodySmall(color: AppColors.textSecondary),
            ),
          ),
        ],
      ),
    );
  }
}

String _withdrawalSummary(SwapIntent intent) {
  final amount = intent.withdrawalAmount;
  return amount == null
      ? intent.withdrawalTicker
      : '${formatSwapAmount(amount, fractionDigits: 8)}\u00a0${intent.withdrawalTicker}';
}

class _HistoryRow extends StatelessWidget {
  const _HistoryRow({required this.intent, this.onResume});

  final SwapIntent intent;
  final VoidCallback? onResume;

  @override
  Widget build(BuildContext context) {
    final isBuy = intent.side == SwapSide.buyArrr;
    final status = _statusFor(intent);
    final payTicker = isBuy ? intent.pair.relTicker : 'ARRR';
    final receiveTicker = isBuy ? 'ARRR' : intent.pair.relTicker;
    final summary = intent.isRecoveryWithdrawal
        ? _withdrawalSummary(intent)
        : intent.status == SwapIntentStatus.completed &&
              intent.actualPayAmount != null &&
              intent.actualReceiveAmount != null
        ? '${formatSwapAmount(intent.actualPayAmount!)}\u00a0$payTicker → '
              '${formatSwapAmount(intent.actualReceiveAmount!)}\u00a0$receiveTicker'
        : '${'Trade amount'.tr} · ${formatSwapAmount(intent.plan.plannedPayAmount)}\u00a0$payTicker';
    final actionLabel = _actionLabel(intent.status);
    final canResume = onResume != null && actionLabel != null;

    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          intent.isRecoveryWithdrawal
              ? 'Withdrawal'.tr
              : isBuy
              ? 'Buy ARRR'.tr
              : 'Sell ARRR'.tr,
          style: PTypography.titleSmall(color: AppColors.textPrimary),
        ),
        const SizedBox(height: 2),
        Text(
          summary,
          style: PTypography.bodySmall(color: AppColors.textSecondary),
        ),
        const SizedBox(height: 2),
        Text(
          'Updated {time}'.trArgs({'time': _timeLabel(intent.updatedAt)}),
          style: PTypography.labelSmall(color: AppColors.textSecondary),
        ),
        if (intent.status == SwapIntentStatus.failed &&
            (intent.lastError?.isNotEmpty ?? false)) ...[
          const SizedBox(height: 2),
          Text(
            intent.lastError!,
            style: PTypography.labelSmall(color: AppColors.error),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ],
    );
    final badge = canResume
        ? _ResumeStatusPill(status: status, actionLabel: actionLabel)
        : _StatusBadge(status: status);
    final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final content = Padding(
      padding: const EdgeInsets.all(PSpacing.sm),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth < 360 * textScale) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                details,
                const SizedBox(height: PSpacing.sm),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(child: _StatusBadge(status: status)),
                    if (canResume) ...[
                      const SizedBox(width: PSpacing.xs),
                      Tooltip(
                        message: actionLabel,
                        child: PIcon(
                          Icons.chevron_right,
                          color: AppColors.accentPrimary,
                          size: 16,
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            );
          }
          return Row(
            children: [
              Expanded(child: details),
              const SizedBox(width: PSpacing.sm),
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: constraints.maxWidth * 0.6,
                ),
                child: badge,
              ),
            ],
          );
        },
      ),
    );

    if (onResume == null) return content;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(PSpacing.radiusMD),
        onTap: onResume,
        child: content,
      ),
    );
  }

  static ({Color color, String label}) _statusFor(SwapIntent intent) {
    return switch (intent.status) {
      SwapIntentStatus.prepared => (
        color: AppColors.warning,
        label: 'Prepared'.tr,
      ),
      SwapIntentStatus.waitingForDeposit => (
        color: AppColors.warning,
        label: 'Awaiting deposit'.tr,
      ),
      SwapIntentStatus.marketSwapStarted => (
        color: AppColors.accentPrimary,
        label: 'In progress'.tr,
      ),
      SwapIntentStatus.limitOrderPlaced when intent.makerPauses.isNotEmpty => (
        color: AppColors.warning,
        label: 'Order paused'.tr,
      ),
      SwapIntentStatus.limitOrderPlaced => (
        color: AppColors.accentPrimary,
        label: 'Limit open'.tr,
      ),
      SwapIntentStatus.completed => (
        color: AppColors.success,
        label: 'Completed'.tr,
      ),
      SwapIntentStatus.cancelled => (
        color: AppColors.textSecondary,
        label: intent.settlementStopped
            ? 'Automatic settlement stopped'.tr
            : 'Cancelled'.tr,
      ),
      SwapIntentStatus.failed => (color: AppColors.error, label: 'Failed'.tr),
      SwapIntentStatus.settling => (
        color: AppColors.accentPrimary,
        label: intent.isRecoveryWithdrawal
            ? 'Awaiting confirmation'.tr
            : 'Settling'.tr,
      ),
      SwapIntentStatus.refundPending => (
        color: AppColors.warning,
        label: 'Refund pending'.tr,
      ),
      SwapIntentStatus.refunded => (
        color: AppColors.textSecondary,
        label: 'Refunded'.tr,
      ),
      SwapIntentStatus.recoveryRequired => (
        color: AppColors.warning,
        label: SwapOrderProgress.fromIntent(intent).fillsSettled
            ? 'Final settlement pending'.tr
            : 'Needs attention'.tr,
      ),
    };
  }

  static String? _actionLabel(SwapIntentStatus status) {
    return switch (status) {
      SwapIntentStatus.waitingForDeposit => 'Resume'.tr,
      SwapIntentStatus.marketSwapStarted => 'Continue'.tr,
      SwapIntentStatus.limitOrderPlaced => 'View'.tr,
      SwapIntentStatus.prepared => 'View'.tr,
      SwapIntentStatus.completed => 'View'.tr,
      _ => 'View'.tr,
    };
  }

  static String _timeLabel(DateTime value) {
    final local = value.toLocal();
    return '${local.year}-${_two(local.month)}-${_two(local.day)} '
        '${_two(local.hour)}:${_two(local.minute)}';
  }

  static String _two(int value) => value.toString().padLeft(2, '0');
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({required this.status});

  final ({Color color, String label}) status;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: PSpacing.sm, vertical: 2),
      decoration: BoxDecoration(
        color: status.color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(PSpacing.radiusFull),
      ),
      child: Text(
        status.label,
        style: PTypography.labelSmall(color: status.color),
        textAlign: TextAlign.center,
      ),
    );
  }
}

class _ResumeStatusPill extends StatelessWidget {
  const _ResumeStatusPill({required this.status, required this.actionLabel});

  final ({Color color, String label}) status;
  final String actionLabel;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: PSpacing.sm,
        vertical: PSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: status.color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(PSpacing.radiusFull),
        border: Border.all(color: status.color.withValues(alpha: 0.18)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Flexible(
            child: Text(
              status.label,
              style: PTypography.labelSmall(color: status.color),
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(width: PSpacing.xs),
          Container(
            width: 3,
            height: 3,
            decoration: BoxDecoration(
              color: AppColors.textSecondary.withValues(alpha: 0.6),
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: PSpacing.xs),
          Text(
            actionLabel,
            style: PTypography.labelSmall(color: AppColors.accentPrimary),
            textAlign: TextAlign.center,
          ),
          const SizedBox(width: 2),
          PIcon(Icons.chevron_right, color: AppColors.accentPrimary, size: 16),
        ],
      ),
    );
  }
}
