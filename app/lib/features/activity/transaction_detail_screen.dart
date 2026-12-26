// ignore_for_file: noop_primitive_operations

import 'package:material_ui/material_ui.dart';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../ui/atoms/p_icon.dart';
import '../../core/ffi/generated/models.dart';
import '../../core/providers/wallet_providers.dart';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';

import '../../design/tokens/colors.dart';
import '../../design/tokens/spacing.dart';
import '../../design/tokens/typography.dart';
import '../../ui/molecules/p_card.dart';
import '../../core/formatting/arrr_amount.dart';
import '../../ui/organisms/p_app_bar.dart';
import '../../ui/organisms/p_page_body.dart';
import '../../ui/organisms/p_scaffold.dart';
import '../../ui/organisms/p_skeleton.dart';
import '../../core/i18n/arb_text_localizer.dart';
import 'payment_disclosures_provider.dart';

/// Transaction detail screen.
class TransactionDetailScreen extends ConsumerStatefulWidget {
  const TransactionDetailScreen({
    super.key,
    required this.txid,
    this.amount,
    this.transaction,
  });

  final String txid;
  final int? amount;
  final TxInfo? transaction;

  @override
  ConsumerState<TransactionDetailScreen> createState() =>
      _TransactionDetailScreenState();
}

class _TransactionDetailScreenState
    extends ConsumerState<TransactionDetailScreen> {
  late final _wallet = ref.read(activeWalletProvider);

  @override
  Widget build(BuildContext context) {
    final txid = widget.txid;
    final amount = widget.amount;
    final transaction = widget.transaction;
    if (_wallet != ref.watch(activeWalletProvider)) {
      return PScaffold(
        appBar: PAppBar(title: 'Transaction'.tr, showBackButton: true),
        body: Center(child: Text('Transaction not found'.tr)),
      );
    }

    TxInfo? findTransaction(Iterable<TxInfo> transactions) {
      if (amount != null) {
        for (final item in transactions) {
          if (item.txid == txid && item.amount.toInt() == amount) {
            return item;
          }
        }
      }
      return transactions.where((item) => item.txid == txid).firstOrNull;
    }

    final routedTransaction = transaction != null
        ? findTransaction([transaction])
        : null;
    final Widget content;
    if (routedTransaction != null) {
      content = _TransactionDetails(tx: routedTransaction);
    } else {
      content = ref
          .watch(transactionsProvider)
          .when(
            data: (txs) {
              final tx = findTransaction(txs);
              if (tx == null) {
                return _TransactionMissing(txid: txid);
              }
              return _TransactionDetails(tx: tx);
            },
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (error, _) => _TransactionError(message: error.toString()),
          );
    }

    return PScaffold(
      title: 'Transaction'.tr,
      appBar: PAppBar(title: 'Transaction'.tr, showBackButton: true),
      body: content,
    );
  }
}

class _TransactionDetails extends ConsumerWidget {
  const _TransactionDetails({required this.tx});

  final TxInfo tx;
  static const _transactionIdStorageKey = PageStorageKey('transaction-id-text');

  /// Convert PlatformInt64 timestamp to DateTime
  DateTime _convertTimestamp(PlatformInt64 timestamp) {
    final timestampValue = timestamp.toInt();
    return DateTime.fromMillisecondsSinceEpoch(timestampValue * 1000);
  }

  int _confirmationsFor({required int? txHeight, required int? currentHeight}) {
    if (txHeight == null || txHeight <= 0 || currentHeight == null) {
      return 0;
    }
    if (currentHeight < txHeight) {
      return 0;
    }
    return (currentHeight - txHeight) + 1;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final memo = ref.watch(transactionMemosProvider.select(tx.displayMemo));
    final isReceived = tx.amount >= 0;
    final walletId = ref.watch(activeWalletProvider);
    final lookup = memo == null && walletId != null
        ? transactionMemoProvider((walletId: walletId, key: tx.memoRequest))
        : null;
    final memoFailed = lookup != null && ref.watch(lookup).hasError;
    final showNetworkFee = !isReceived;
    final amountArrr = _formatArrr(tx.amount.abs());
    // The backend resolves missing historical fees; zero can be an exact fee.
    final displayFeeArrrtoshis = tx.fee.toInt();
    final feeArrr = _formatArrr(displayFeeArrrtoshis);
    final syncProgressStatus = ref
        .watch(syncProgressStreamProvider)
        .asData
        ?.value;
    final syncStatus = ref.watch(syncStatusProvider).asData?.value;
    final currentHeight =
        (syncProgressStatus?.targetHeight ??
                syncProgressStatus?.localHeight ??
                syncStatus?.targetHeight ??
                syncStatus?.localHeight)
            ?.toInt();
    final confirmations = _confirmationsFor(
      txHeight: tx.height,
      currentHeight: currentHeight,
    );
    final isConfirmed = tx.confirmed || confirmations >= 1;
    final statusText = tx.expired
        ? 'Expired'.tr
        : isConfirmed
        ? 'Confirmed'.tr
        : 'Pending'.tr;
    final statusColor = tx.expired
        ? AppColors.error
        : isConfirmed
        ? AppColors.success
        : AppColors.warning;
    final timestamp = _convertTimestamp(tx.timestamp);
    final localizations = MaterialLocalizations.of(context);
    final dateText = localizations.formatFullDate(timestamp);
    final timeText = localizations.formatTimeOfDay(
      TimeOfDay.fromDateTime(timestamp),
    );

    return PPageBody(
      maxWidth: 760,
      builder: (context, padding) => ListView(
        padding: padding,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: PSpacing.lg),
            child: Column(
              children: [
                Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: 0.10),
                    shape: BoxShape.circle,
                  ),
                  child: PIcon(
                    tx.expired
                        ? Icons.timer_off_outlined
                        : (isReceived
                              ? Icons.south_west_rounded
                              : Icons.north_east_rounded),
                    color: statusColor,
                    size: 26,
                  ),
                ),
                const SizedBox(height: PSpacing.md),
                Text(
                  isReceived ? 'Received'.tr : 'Sent'.tr,
                  style: PTypography.bodyMedium(color: AppColors.textSecondary),
                ),
                const SizedBox(height: PSpacing.xs),
                Semantics(
                  label: amountArrr,
                  excludeSemantics: true,
                  child: Column(
                    children: [
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          formatArrrAtomic(
                            BigInt.from(tx.amount.toInt()).abs(),
                            minimumFractionDigits: 0,
                            groupThousands: true,
                          ),
                          maxLines: 1,
                          softWrap: false,
                          style:
                              PTypography.displaySmall(
                                color: AppColors.textPrimary,
                              ).copyWith(
                                fontSize: 40,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                        ),
                      ),
                      const SizedBox(height: PSpacing.xxs),
                      Text(
                        'ARRR',
                        style: PTypography.bodyMedium(
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: PSpacing.md),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: PSpacing.sm,
                    vertical: PSpacing.xs,
                  ),
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(PSpacing.radiusFull),
                  ),
                  child: Text(
                    statusText,
                    style: PTypography.labelSmall(color: statusColor),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: PSpacing.md),
          PCard(
            padding: const EdgeInsets.all(PSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _DetailRow(label: 'Date'.tr, value: dateText),
                const SizedBox(height: PSpacing.md),
                _DetailRow(label: 'Time'.tr, value: timeText),
                if (showNetworkFee) ...[
                  const SizedBox(height: PSpacing.md),
                  _DetailRow(
                    label: tx.feeIsEstimate
                        ? 'Estimated fee'.tr
                        : 'Network fee'.tr,
                    value: feeArrr,
                  ),
                ],
              ],
            ),
          ),
          if (tx.expired) ...[
            const SizedBox(height: PSpacing.lg),
            PCard(
              child: Padding(
                padding: const EdgeInsets.all(PSpacing.md),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(PSpacing.sm),
                      decoration: BoxDecoration(
                        color: AppColors.error.withValues(alpha: 0.12),
                        shape: BoxShape.circle,
                      ),
                      child: PIcon(
                        Icons.timer_off_outlined,
                        color: AppColors.error,
                        size: PSpacing.iconMD,
                      ),
                    ),
                    const SizedBox(width: PSpacing.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Transaction expired'.tr,
                            style: PTypography.titleMedium(
                              color: AppColors.textPrimary,
                            ),
                          ),
                          const SizedBox(height: PSpacing.xs),
                          Text(
                            'Stashi did not find a confirmation before expiry. Check with the recipient before sending again to avoid paying twice.'
                                .tr,
                            style: PTypography.bodySmall(
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
          if (tx.netDebit &&
              !tx.feeIsEstimate &&
              displayFeeArrrtoshis > 0 &&
              tx.amount.abs() == displayFeeArrrtoshis) ...[
            const SizedBox(height: PSpacing.lg),
            PCard(
              child: Padding(
                padding: const EdgeInsets.all(PSpacing.md),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    PIcon(
                      Icons.swap_horiz,
                      color: AppColors.textSecondary,
                      size: 20,
                    ),
                    const SizedBox(width: PSpacing.sm),
                    Expanded(
                      child: Text(
                        'Internal transfer between your addresses. Net change equals the network fee.'
                            .tr,
                        style: PTypography.bodySmall(
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
          if (memo != null && memo.isNotEmpty) ...[
            const SizedBox(height: PSpacing.lg),
            _MemoCard(memo: memo),
          ] else if (memoFailed) ...[
            const SizedBox(height: PSpacing.sm),
            TextButton.icon(
              icon: const PIcon(Icons.refresh, size: 18),
              label: Text('${'Memo'.tr} · ${'Retry'.tr}'),
              onPressed: () => ref.invalidate(lookup),
            ),
          ],
          const SizedBox(height: PSpacing.lg),
          PCard(
            padding: EdgeInsets.zero,
            child: ExpansionTile(
              key: const PageStorageKey('transaction-technical-details'),
              shape: const Border(),
              collapsedShape: const Border(),
              tilePadding: const EdgeInsets.symmetric(
                horizontal: PSpacing.lg,
                vertical: PSpacing.xs,
              ),
              title: Text(
                'Technical details'.tr,
                style: PTypography.bodyMedium(color: AppColors.textPrimary),
              ),
              childrenPadding: const EdgeInsets.fromLTRB(
                PSpacing.lg,
                0,
                PSpacing.lg,
                PSpacing.lg,
              ),
              children: [
                if (tx.height != null) ...[
                  _DetailRow(
                    label: 'Block height'.tr,
                    value: tx.height.toString(),
                  ),
                  const SizedBox(height: PSpacing.md),
                  _DetailRow(
                    label: 'Confirmations'.tr,
                    value: confirmations.toString(),
                  ),
                  const SizedBox(height: PSpacing.md),
                ],
                if (tx.expiryHeight != null) ...[
                  _DetailRow(
                    label: 'Expiry'.tr,
                    value: tx.expiryHeight.toString(),
                  ),
                  const SizedBox(height: PSpacing.md),
                ],
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Transaction ID'.tr,
                        style: PTypography.bodySmall(
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: tx.txid));
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('Transaction ID copied'.tr)),
                        );
                      },
                      icon: const PIcon(Icons.copy, size: 18),
                      tooltip: 'Copy transaction ID'.tr,
                    ),
                  ],
                ),
                SelectableText(
                  key: _transactionIdStorageKey,
                  tx.txid,
                  style: PTypography.codeMedium(color: AppColors.textPrimary),
                ),
              ],
            ),
          ),
          if (walletId != null && !isReceived && !tx.expired) ...[
            const SizedBox(height: PSpacing.lg),
            _PaymentProof(request: (walletId: walletId, txid: tx.txid)),
          ],
        ],
      ),
    );
  }

  String _formatArrr(int arrrtoshis) {
    return '${formatArrrAtomic(BigInt.from(arrrtoshis), minimumFractionDigits: 0, groupThousands: true)} ARRR';
  }
}

/// Recovery may require a full transaction request. Only initiate it
/// when the user asks for a proof of this payment.
class _PaymentProof extends ConsumerStatefulWidget {
  _PaymentProof({required this.request}) : super(key: ValueKey(request));

  final DisclosureRequest request;

  @override
  ConsumerState<_PaymentProof> createState() => _PaymentProofState();
}

class _PaymentProofState extends ConsumerState<_PaymentProof> {
  bool _requested = false;

  @override
  Widget build(BuildContext context) {
    if (!_requested) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          OutlinedButton.icon(
            icon: const PIcon(Icons.receipt_long_outlined, size: 18),
            label: Text('Payment proof'.tr),
            onPressed: () => setState(() => _requested = true),
          ),
          const SizedBox(height: PSpacing.xs),
          Text(
            'Generate a shareable proof for one payment output. Reveals only the recipient, amount, and memo, never your keys or wallet balance.'
                .tr,
            style: PTypography.bodySmall(color: AppColors.textSecondary),
            textAlign: TextAlign.center,
          ),
        ],
      );
    }
    final provider = paymentDisclosuresProvider(widget.request);
    final unavailable = _PaymentDisclosureUnavailableCard(
      onRetry: () => ref.invalidate(provider),
    );
    return ref
        .watch(provider)
        .when(
          loading: () => const _PaymentDisclosureLoadingCard(),
          error: (_, _) => unavailable,
          data: (items) {
            final outputs = items
                .where((item) => item.amount > BigInt.zero)
                .toList();
            return outputs.isEmpty
                ? unavailable
                : _PaymentDisclosureCard(disclosures: outputs);
          },
        );
  }
}

class _PaymentDisclosureCard extends StatelessWidget {
  const _PaymentDisclosureCard({required this.disclosures});

  final List<PaymentDisclosure> disclosures;

  @override
  Widget build(BuildContext context) {
    final hasPayment = disclosures.any(
      (item) => item.walletScope != DepositAddressScope.internal,
    );
    return PCard(
      child: Padding(
        padding: const EdgeInsets.all(PSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Payment proof'.tr,
              style: PTypography.titleMedium(color: AppColors.textPrimary),
            ),
            const SizedBox(height: PSpacing.sm),
            Text(
              hasPayment
                  ? 'Only outputs recoverable with this wallet’s viewing keys are shown.'
                        .tr
                  : 'Only change was recovered. No recipient proof is available.'
                        .tr,
              style: PTypography.bodySmall(color: AppColors.textSecondary),
            ),
            if (hasPayment) ...[
              const SizedBox(height: PSpacing.sm),
              Text(
                'Share a payment proof only when you want someone to verify this payment. It reveals the recipient, amount and memo, not your full wallet history.'
                    .tr,
                style: PTypography.bodySmall(color: AppColors.textSecondary),
              ),
            ],
            const SizedBox(height: PSpacing.md),
            for (var i = 0; i < disclosures.length; i++) ...[
              if (i > 0) const SizedBox(height: PSpacing.md),
              _PaymentDisclosureTile(disclosure: disclosures[i]),
            ],
          ],
        ),
      ),
    );
  }
}

class _PaymentDisclosureTile extends StatelessWidget {
  const _PaymentDisclosureTile({required this.disclosure});

  final PaymentDisclosure disclosure;

  @override
  Widget build(BuildContext context) {
    final isChange = disclosure.walletScope == DepositAddressScope.internal;
    final pool = _titleCase(disclosure.disclosureType);
    final amount = _formatArrr(disclosure.amount.toInt());
    final label = '$pool #${disclosure.outputIndex}';

    return Container(
      padding: const EdgeInsets.all(PSpacing.sm),
      decoration: BoxDecoration(
        color: AppColors.surfaceElevated.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(PSpacing.radiusMD),
        border: Border.all(color: AppColors.border.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(switch (disclosure.walletScope) {
            DepositAddressScope.internal => 'Change (returned)'.tr,
            DepositAddressScope.external_ => 'Your receiving address'.tr,
            _ => 'Recipient'.tr,
          }, style: PTypography.bodySmall(color: AppColors.textSecondary)),
          Row(
            children: [
              Expanded(
                child: Text(
                  '$label · $amount',
                  style: PTypography.labelMedium(color: AppColors.textPrimary),
                ),
              ),
              if (!isChange)
                IconButton(
                  onPressed: () {
                    Clipboard.setData(
                      ClipboardData(text: disclosure.disclosure),
                    );
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Payment proof copied'.tr)),
                    );
                  },
                  icon: const PIcon(Icons.copy, size: 18),
                  tooltip: 'Copy payment proof'.tr,
                  color: AppColors.textSecondary,
                ),
            ],
          ),
          if (!isChange) ...[
            const SizedBox(height: PSpacing.xxs),
            SelectableText(
              disclosure.address,
              style: PTypography.bodySmall(color: AppColors.textTertiary),
            ),
            const SizedBox(height: PSpacing.xs),
            SelectableText(
              disclosure.disclosure,
              style: PTypography.codeMedium(color: AppColors.textSecondary),
            ),
          ],
        ],
      ),
    );
  }

  String _formatArrr(int arrrtoshis) {
    return '${formatArrrAtomic(BigInt.from(arrrtoshis), minimumFractionDigits: 0, groupThousands: true)} ARRR';
  }

  String _titleCase(String value) {
    if (value.isEmpty) {
      return value;
    }
    return '${value[0].toUpperCase()}${value.substring(1)}';
  }
}

class _PaymentDisclosureLoadingCard extends StatelessWidget {
  const _PaymentDisclosureLoadingCard();

  @override
  Widget build(BuildContext context) {
    return PCard(
      child: Padding(
        padding: const EdgeInsets.all(PSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: const [
            PSkeleton(width: 150, height: 18),
            SizedBox(height: PSpacing.sm),
            PSkeleton(width: double.infinity, height: 14),
            SizedBox(height: PSpacing.md),
            PSkeleton(width: double.infinity, height: 72),
          ],
        ),
      ),
    );
  }
}

class _PaymentDisclosureUnavailableCard extends StatelessWidget {
  const _PaymentDisclosureUnavailableCard({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return PCard(
      child: Padding(
        padding: const EdgeInsets.all(PSpacing.md),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PIcon(Icons.info_outline, color: AppColors.textTertiary, size: 20),
            const SizedBox(width: PSpacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Payment proof unavailable'.tr,
                    style: PTypography.titleSmall(color: AppColors.textPrimary),
                  ),
                  const SizedBox(height: PSpacing.xxs),
                  Text(
                    'Try again after the transaction is confirmed and the wallet is synced.'
                        .tr,
                    style: PTypography.bodySmall(
                      color: AppColors.textSecondary,
                    ),
                  ),
                  TextButton(onPressed: onRetry, child: Text('Retry'.tr)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Text(
            label,
            style: PTypography.bodySmall(color: AppColors.textSecondary),
          ),
        ),
        const SizedBox(width: PSpacing.sm),
        Expanded(
          child: Text(
            value,
            textAlign: TextAlign.right,
            style: PTypography.bodySmall(color: AppColors.textPrimary),
          ),
        ),
      ],
    );
  }
}

class _MemoCard extends StatelessWidget {
  const _MemoCard({required this.memo});

  final String memo;

  @override
  Widget build(BuildContext context) {
    return PCard(
      child: Padding(
        padding: const EdgeInsets.all(PSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  'Memo'.tr,
                  style: PTypography.titleMedium(color: AppColors.textPrimary),
                ),
                const Spacer(),
                IconButton(
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: memo));
                    ScaffoldMessenger.of(
                      context,
                    ).showSnackBar(SnackBar(content: Text('Memo copied'.tr)));
                  },
                  icon: const PIcon(Icons.copy, size: 18),
                  tooltip: 'Copy memo'.tr,
                  color: AppColors.textSecondary,
                ),
              ],
            ),
            const SizedBox(height: PSpacing.sm),
            SelectableText(
              memo,
              style: PTypography.bodySmall(color: AppColors.textSecondary),
            ),
          ],
        ),
      ),
    );
  }
}

class _TransactionMissing extends StatelessWidget {
  const _TransactionMissing({required this.txid});

  final String txid;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: PSpacing.screenPadding(
          MediaQuery.of(context).size.width,
          vertical: PSpacing.xl,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            PIcon(Icons.receipt_long, size: 48, color: AppColors.textTertiary),
            const SizedBox(height: PSpacing.md),
            Text(
              'Transaction not found'.tr,
              style: PTypography.titleMedium(color: AppColors.textPrimary),
            ),
            const SizedBox(height: PSpacing.xs),
            SelectableText(
              txid,
              style: PTypography.bodySmall(color: AppColors.textSecondary),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

class _TransactionError extends StatelessWidget {
  const _TransactionError({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: PSpacing.screenPadding(
          MediaQuery.of(context).size.width,
          vertical: PSpacing.xl,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            PIcon(Icons.error_outline, size: 48, color: AppColors.error),
            const SizedBox(height: PSpacing.md),
            Text(
              'Unable to load transaction'.tr,
              style: PTypography.titleMedium(color: AppColors.textPrimary),
            ),
            const SizedBox(height: PSpacing.xs),
            Text(
              message,
              style: PTypography.bodySmall(color: AppColors.textSecondary),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}
