import 'package:decimal/decimal.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../../ui/atoms/p_icon.dart';
import '../../../core/i18n/arb_text_localizer.dart';
import '../../../core/swaps/kdf_arrr_activation_progress.dart';
import '../../../core/swaps/ltc_address.dart';
import '../../../core/swaps/swap_amount_utils.dart';
import '../../../core/swaps/swap_models.dart';
import '../../../design/tokens/colors.dart';
import '../../../design/tokens/spacing.dart';
import '../../../design/tokens/typography.dart';
import '../../../ui/atoms/p_button.dart';
import '../../../ui/atoms/p_input.dart';
import '../../../ui/molecules/p_card.dart';
import 'swap_asset_icon.dart';

String arrrSwapActivationLabel(KdfArrrActivationPhase phase) => switch (phase) {
  KdfArrrActivationPhase.preparing => 'Preparing ARRR swap balance'.tr,
  KdfArrrActivationPhase.downloading => 'Downloading ARRR blocks'.tr,
  KdfArrrActivationPhase.scanning => 'Scanning ARRR blocks'.tr,
  KdfArrrActivationPhase.retrying => 'Retrying ARRR sync'.tr,
  KdfArrrActivationPhase.finishing => 'Checking ARRR swap balance'.tr,
  KdfArrrActivationPhase.failed => 'Could not prepare ARRR swap balance.'.tr,
};

String swapBalanceReadError(SwapAsset asset) =>
    'Could not read {ticker} swap balance.'.trArgs({'ticker': asset.ticker});

class _ArrrActivation extends StatelessWidget {
  const _ArrrActivation({required this.progress});

  final KdfArrrActivationProgress progress;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final label = arrrSwapActivationLabel(progress.phase);
    if (progress.phase == KdfArrrActivationPhase.failed) {
      return Semantics(
        liveRegion: true,
        child: _Notice(
          icon: Icons.warning_amber_outlined,
          text: label,
          color: colors.error,
        ),
      );
    }
    final percent = progress.percent;
    final number = percent == null
        ? null
        : MaterialLocalizations.of(context).formatDecimal(percent);
    final value = number == null
        ? null
        : '{percent}%'.trArgs({'percent': number});
    return Semantics(
      label: label,
      value: value,
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: PTypography.bodySmall(color: colors.textSecondary),
                ),
              ),
              if (value != null) ...[
                const SizedBox(width: PSpacing.xs),
                Text(
                  value,
                  style: PTypography.bodySmall(color: colors.textPrimary),
                ),
              ],
            ],
          ),
          const SizedBox(height: PSpacing.xs),
          LinearProgressIndicator(
            value: percent == null ? null : percent / 100,
            minHeight: 4,
            borderRadius: BorderRadius.circular(PSpacing.radiusFull),
            color: colors.gradientAStart,
            backgroundColor: colors.backgroundPanel,
          ),
        ],
      ),
    );
  }
}

class SwapFundingBalanceCard extends StatelessWidget {
  const SwapFundingBalanceCard({
    required this.ltcBalance,
    required this.arrrBalance,
    required this.varrrBalance,
    required this.isLoading,
    required this.isActionPending,
    required this.onRefresh,
    required this.onGetDepositAddress,
    required this.onWithdrawAsset,
    this.heldBalances = const {},
    this.hasReservations = false,
    this.controller,
    this.unavailableAssets = const {},
    this.arrrActivation,
    this.error,
    this.message,
    super.key,
  });

  static const _assets = [SwapAsset.arrr, SwapAsset.varrr, SwapAsset.ltc];

  final Decimal? ltcBalance;
  final Decimal? arrrBalance;
  final Decimal? varrrBalance;
  final ExpansibleController? controller;
  final Set<SwapAsset> unavailableAssets;
  final KdfArrrActivationProgress? arrrActivation;
  final bool isLoading;
  final bool isActionPending;
  final Map<SwapAsset, Decimal> heldBalances;
  final bool hasReservations;
  final VoidCallback onRefresh;
  final Future<String> Function(SwapAsset asset) onGetDepositAddress;

  /// A null amount represents an explicit Max selection.
  final Future<void> Function({
    required SwapAsset asset,
    required String address,
    required Decimal? amount,
  })
  onWithdrawAsset;
  final String? error;
  final String? message;

  bool get _hasFunds => _assets.any(
    (asset) => (_balanceFor(asset) ?? Decimal.zero) > Decimal.zero,
  );

  Decimal? _balanceFor(SwapAsset asset) {
    return switch (asset) {
      SwapAsset.arrr => arrrBalance,
      SwapAsset.varrr => varrrBalance,
      SwapAsset.ltc => ltcBalance,
    };
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final isMobile = PSpacing.isHandset(MediaQuery.sizeOf(context));
    final contentAlignment = isMobile
        ? WrapAlignment.center
        : WrapAlignment.start;
    final actionsAlignment = isMobile
        ? WrapAlignment.center
        : WrapAlignment.end;
    final spaciousText = MediaQuery.textScalerOf(context).scale(1) > 1.3;
    final currentActivation = arrrActivation;
    final activationFailed =
        currentActivation?.phase == KdfArrrActivationPhase.failed;
    final showActivation = currentActivation != null && !activationFailed;
    final canRefresh = !isLoading || activationFailed;
    final showRefreshSpinner = !canRefresh && !showActivation;
    final unreadBalances = _assets.where(
      (asset) =>
          unavailableAssets.contains(asset) &&
          (asset != SwapAsset.arrr || currentActivation == null),
    );
    final showRetry =
        activationFailed || (!isLoading && unreadBalances.isNotEmpty);
    final held = [
      for (final asset in _assets)
        if (_balanceFor(asset) != null &&
            (heldBalances[asset] ?? Decimal.zero) > Decimal.zero)
          '${_formatBalance(heldBalances[asset])} ${asset.ticker}',
    ];
    final description = Text(
      hasReservations || held.isNotEmpty
          ? 'Available balances exclude funds reserved for pending orders and withdrawals.'
                .tr
          : 'Add funds, withdraw, or recover an interrupted swap.'.tr,
      style: PTypography.bodySmall(color: AppColors.of(context).textSecondary),
    );
    final actions = Wrap(
      alignment: actionsAlignment,
      runAlignment: actionsAlignment,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: PSpacing.sm,
      runSpacing: PSpacing.sm,
      children: [
        PButton(
          text: 'Deposit'.tr,
          size: PButtonSize.small,
          variant: PButtonVariant.outline,
          onPressed: isActionPending ? null : () => _startDeposit(context),
        ),
        PButton(
          text: 'Withdraw'.tr,
          size: PButtonSize.small,
          variant: PButtonVariant.outline,
          loading: isActionPending,
          onPressed: isActionPending ? null : () => _startWithdraw(context),
        ),
      ],
    );

    return ExpansionTile(
      controller: controller,
      // Reveal the full panel before scrolling to it from the swap form.
      expansionAnimationStyle: AnimationStyle.noAnimation,
      tilePadding: const EdgeInsets.symmetric(horizontal: PSpacing.md),
      childrenPadding: const EdgeInsets.only(top: PSpacing.sm),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(PSpacing.radiusLG),
      ),
      collapsedShape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(PSpacing.radiusLG),
      ),
      clipBehavior: Clip.antiAlias,
      leading: PIcon(
        Icons.account_balance_wallet_outlined,
        color: colors.textSecondary,
      ),
      title: Text(
        'Manage swap funds'.tr,
        style: PTypography.titleSmall(color: AppColors.of(context).textPrimary),
      ),
      subtitle: Text(
        _hasFunds
            ? 'Available balances'.tr
            : 'Deposit, withdraw, or recover funds'.tr,
        style: PTypography.bodySmall(
          color: AppColors.of(context).textSecondary,
        ),
      ),
      children: [
        PCard(
          padding: const EdgeInsets.all(PSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (showRetry)
                description
              else ...[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: spaciousText
                          ? const SizedBox.shrink()
                          : Padding(
                              padding: const EdgeInsetsDirectional.only(
                                end: PSpacing.md,
                              ),
                              child: description,
                            ),
                    ),
                    SizedBox.square(
                      dimension: 48,
                      child: IconButton(
                        tooltip: canRefresh ? 'Refresh swap balances'.tr : null,
                        onPressed: canRefresh ? onRefresh : null,
                        style: IconButton.styleFrom(
                          foregroundColor: colors.textSecondary,
                          backgroundColor: colors.backgroundPanel,
                          disabledBackgroundColor: colors.backgroundPanel,
                          padding: EdgeInsets.zero,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(
                              PSpacing.radiusMD,
                            ),
                            side: BorderSide(color: colors.borderSubtle),
                          ),
                        ),
                        icon: showRefreshSpinner
                            ? SizedBox.square(
                                dimension: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: colors.gradientAStart,
                                  semanticsLabel: 'Refreshing swap balances'.tr,
                                ),
                              )
                            : const PIcon(Icons.refresh, size: 20),
                      ),
                    ),
                  ],
                ),
                if (spaciousText) ...[
                  const SizedBox(height: PSpacing.sm),
                  description,
                ],
              ],
              const SizedBox(height: PSpacing.md),
              Wrap(
                alignment: contentAlignment,
                runAlignment: contentAlignment,
                spacing: PSpacing.sm,
                runSpacing: PSpacing.sm,
                children: _assets
                    .map(
                      (asset) => _BalancePill(
                        asset: asset,
                        amount: _formatBalance(_balanceFor(asset)),
                        highlight:
                            (_balanceFor(asset) ?? Decimal.zero) > Decimal.zero,
                      ),
                    )
                    .toList(),
              ),
              if (held.isNotEmpty) ...[
                const SizedBox(height: PSpacing.sm),
                Text(
                  'On hold: {amounts}'.tr.replaceAll(
                    '{amounts}',
                    held.join(' · '),
                  ),
                  textAlign: isMobile ? TextAlign.center : TextAlign.start,
                  style: PTypography.bodySmall(color: colors.textSecondary),
                ),
              ],
              if (activationFailed || unreadBalances.isNotEmpty) ...[
                const SizedBox(height: PSpacing.md),
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: PSpacing.sm,
                        children: [
                          if (currentActivation != null && activationFailed)
                            _ArrrActivation(progress: currentActivation),
                          for (final asset in unreadBalances)
                            _Notice(
                              icon: Icons.warning_amber_outlined,
                              text: swapBalanceReadError(asset),
                              color: colors.error,
                            ),
                        ],
                      ),
                    ),
                    if (showRetry)
                      TextButton(
                        key: const ValueKey('swap-funding-details-retry'),
                        onPressed: onRefresh,
                        child: Text('Retry'.tr),
                      ),
                  ],
                ),
              ],
              if (error != null) ...[
                const SizedBox(height: PSpacing.md),
                _Notice(
                  icon: Icons.warning_amber_outlined,
                  text: error!,
                  color: AppColors.of(context).error,
                ),
              ] else if (message != null) ...[
                const SizedBox(height: PSpacing.md),
                _Notice(
                  icon: Icons.info_outline,
                  text: message!,
                  color: AppColors.of(context).info,
                ),
              ],
              const SizedBox(height: PSpacing.md),
              if (showActivation)
                LayoutBuilder(
                  builder: (context, constraints) {
                    final progress = _ArrrActivation(
                      progress: currentActivation,
                    );
                    if (isMobile ||
                        spaciousText ||
                        constraints.maxWidth < 410) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          progress,
                          const SizedBox(height: PSpacing.md),
                          actions,
                        ],
                      );
                    }
                    return Row(
                      children: [
                        Expanded(
                          child: Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 320),
                              child: progress,
                            ),
                          ),
                        ),
                        const SizedBox(width: PSpacing.lg),
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: constraints.maxWidth * 0.5,
                          ),
                          child: actions,
                        ),
                      ],
                    );
                  },
                )
              else
                actions,
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _startDeposit(BuildContext context) async {
    final asset = await _pickAsset(context, title: 'Deposit'.tr);
    if (asset == null || !context.mounted) return;

    await showSwapDepositAddressDialog(
      context,
      asset: asset,
      getAddress: () => onGetDepositAddress(asset),
    );
  }

  Future<void> _startWithdraw(BuildContext context) async {
    final asset = await _pickAsset(context, title: 'Withdraw'.tr);
    if (asset == null || !context.mounted) return;
    await _showWithdrawForm(context, asset);
  }

  Future<SwapAsset?> _pickAsset(BuildContext context, {required String title}) {
    return showDialog<SwapAsset>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: Text(title),
          contentPadding: const EdgeInsets.fromLTRB(24, 16, 24, 8),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: _assets.map((asset) {
              final balance = _balanceFor(asset);
              return ListTile(
                contentPadding: EdgeInsets.zero,
                leading: SwapAssetIcon(asset: asset),
                title: Text(asset.ticker),
                subtitle: Text(
                  '${'Balance'.tr}: ${_formatBalance(balance)} ${asset.ticker}',
                ),
                trailing: PIcon(
                  Icons.chevron_right,
                  color: AppColors.of(context).textTertiary,
                ),
                onTap: () => Navigator.of(dialogContext).pop(asset),
              );
            }).toList(),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text('Cancel'.tr),
            ),
          ],
        );
      },
    );
  }

  Future<void> _showWithdrawForm(BuildContext context, SwapAsset asset) async {
    final request = await showDialog<_WithdrawRequest>(
      context: context,
      barrierColor: AppColors.of(context).backgroundOverlay,
      builder: (_) =>
          _SwapWithdrawalDialog(asset: asset, balance: _balanceFor(asset)),
    );
    if (request == null || !context.mounted) return;
    await onWithdrawAsset(
      asset: asset,
      address: request.address,
      amount: request.amount,
    );
  }

  String _formatBalance(Decimal? value) {
    if (value == null) return '--';
    return formatSwapAmount(value, fractionDigits: 8);
  }
}

class _SwapWithdrawalDialog extends StatefulWidget {
  const _SwapWithdrawalDialog({required this.asset, required this.balance});

  final SwapAsset asset;
  final Decimal? balance;

  @override
  State<_SwapWithdrawalDialog> createState() => _SwapWithdrawalDialogState();
}

class _SwapWithdrawalDialogState extends State<_SwapWithdrawalDialog> {
  final _address = TextEditingController();
  final _amount = TextEditingController();
  bool _useMax = false;
  String? _addressError;
  String? _amountError;

  @override
  void dispose() {
    _address.dispose();
    _amount.dispose();
    super.dispose();
  }

  String? _validateAddress(String address) {
    if (address.isEmpty) {
      return '${'Enter a'.tr} ${widget.asset.ticker} ${'address'.tr}';
    }
    if (widget.asset != SwapAsset.ltc) return null;
    final check = checkLtcAddress(address);
    return check.isValid ? null : check.error ?? 'Invalid LTC address'.tr;
  }

  String? _validateAmount(Decimal? amount) {
    if (amount == null ||
        amount <= Decimal.zero ||
        amount != amount.truncate(scale: widget.asset.decimals)) {
      return 'Enter a withdrawal amount.'.tr;
    }
    final balance = widget.balance;
    if (balance != null && amount > balance) {
      return '${'Amount exceeds available'.tr} ${widget.asset.ticker} ${'balance'.tr}.';
    }
    return null;
  }

  void _submit() {
    final address = _address.text.trim();
    final amount = _useMax ? null : Decimal.tryParse(_amount.text.trim());
    final addressError = _validateAddress(address);
    final amountError = _useMax ? null : _validateAmount(amount);
    if (addressError != null || amountError != null) {
      setState(() {
        _addressError = addressError;
        _amountError = amountError;
      });
      return;
    }
    Navigator.of(context)
        .pop(_WithdrawRequest(address: address, amount: amount));
  }

  @override
  Widget build(BuildContext context) {
    final asset = widget.asset;
    final balance = widget.balance;
    final available = balance == null ? '--' : formatSwapAmount(balance);
    final colors = AppColors.of(context);
    return AlertDialog(
      key: const ValueKey('swap-withdrawal-dialog'),
      constraints: const BoxConstraints(maxWidth: 460),
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
      contentPadding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
      actionsPadding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
      scrollable: true,
      title: Row(
        children: [
          SwapAssetIcon(asset: asset, size: 32),
          const SizedBox(width: PSpacing.sm),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${'Withdraw'.tr} ${asset.ticker}',
                  style: PTypography.heading5(color: colors.textPrimary),
                ),
                const SizedBox(height: PSpacing.xxs),
                Text(
                  '${'Available'.tr}: $available ${asset.ticker}',
                  style: PTypography.bodySmall(color: colors.textSecondary),
                ),
              ],
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PInput(
              controller: _address,
              label: 'Recipient address'.tr,
              hint: 'Paste address'.tr,
              helperText: asset == SwapAsset.arrr && _address.text.isEmpty
                  ? 'Use a Sapling or Ironwood address.'.tr
                  : null,
              errorText: _addressError,
              monospace: true,
              minLines: 1,
              maxLines: null,
              textInputAction: TextInputAction.next,
              inputFormatters: [
                FilteringTextInputFormatter.singleLineFormatter,
              ],
              autocorrect: false,
              enableSuggestions: false,
              onChanged: (_) {
                if (asset == SwapAsset.arrr || _addressError != null) {
                  setState(() => _addressError = null);
                }
              },
            ),
            const SizedBox(height: PSpacing.md),
            PInput(
              controller: _amount,
              label: _useMax
                  ? 'Budget including fees'.tr
                  : '${'Amount'.tr} ${asset.ticker}',
              hint: '0.00',
              helperText: _useMax
                  ? 'The network fee is deducted from the available balance.'.tr
                  : null,
              errorText: _amountError,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              onChanged: (_) {
                if (!_useMax && _amountError == null) return;
                setState(() {
                  _useMax = false;
                  _amountError = null;
                });
              },
              suffixIcon: balance == null || balance <= Decimal.zero
                  ? null
                  : Padding(
                      padding: const EdgeInsetsDirectional.only(
                        top: 2,
                        end: 2,
                        bottom: 2,
                      ),
                      child: Semantics(
                        selected: _useMax,
                        child: PButton(
                          size: PButtonSize.small,
                          variant: _useMax
                              ? PButtonVariant.soft
                              : PButtonVariant.ghost,
                          onPressed: () {
                            _amount.text = available;
                            setState(() {
                              _useMax = true;
                              _amountError = null;
                            });
                          },
                          text: 'Max'.tr,
                        ),
                      ),
                    ),
            ),
          ],
        ),
      ),
      actions: [
        PButton(
          size: PButtonSize.small,
          variant: PButtonVariant.outline,
          onPressed: () => Navigator.of(context).pop(),
          text: 'Cancel'.tr,
        ),
        PButton(
          size: PButtonSize.small,
          onPressed: _submit,
          text: 'Withdraw'.tr,
        ),
      ],
    );
  }
}

class _WithdrawRequest {
  const _WithdrawRequest({required this.address, required this.amount});

  final String address;
  final Decimal? amount;
}

class _BalancePill extends StatelessWidget {
  const _BalancePill({
    required this.asset,
    required this.amount,
    required this.highlight,
  });

  final SwapAsset asset;
  final String amount;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: PSpacing.md,
        vertical: PSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: highlight
            ? AppColors.of(context).warning.withValues(alpha: 0.1)
            : AppColors.of(context).backgroundElevated,
        borderRadius: BorderRadius.circular(PSpacing.radiusMD),
        border: Border.all(
          color: highlight
              ? AppColors.of(context).warning.withValues(alpha: 0.28)
              : AppColors.of(context).borderSubtle,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SwapAssetIcon(asset: asset, size: 20),
          const SizedBox(width: PSpacing.sm),
          Flexible(
            child: Wrap(
              spacing: PSpacing.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  amount,
                  style: PTypography.labelMedium(
                    color: AppColors.of(context).textPrimary,
                  ),
                ),
                Text(
                  asset.ticker,
                  style: PTypography.labelSmall(
                    color: AppColors.of(context).textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.icon, required this.text, required this.color});

  final IconData icon;
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        PIcon(icon, size: 18, color: color),
        const SizedBox(width: PSpacing.sm),
        Expanded(
          child: Text(text, style: PTypography.bodySmall(color: color)),
        ),
      ],
    );
  }
}

/// Shows one coin's swap deposit address without exposing transport errors.
/// The same flow serves the trade ticket and the balance manager.
Future<void> showSwapDepositAddressDialog(
  BuildContext context, {
  required SwapAsset asset,
  required Future<String> Function() getAddress,
}) {
  Future<String> loadAddress() {
    // A failure can arrive before the new dialog route is built. Register an
    // error handler now; FutureBuilder still receives and presents the failure.
    return Future<String>.sync(getAddress).then((address) {
      if (address.trim().isEmpty) throw StateError('Deposit address is empty');
      return address;
    })..ignore();
  }

  var addressRequest = loadAddress();
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (dialogContext, setState) => FutureBuilder<String>(
        future: addressRequest,
        builder: (dialogContext, snapshot) {
          final colors = AppColors.of(dialogContext);
          final loaded = snapshot.connectionState == ConnectionState.done;
          final address = loaded ? snapshot.data : null;
          return AlertDialog(
            key: const ValueKey('swap-deposit-dialog'),
            constraints: const BoxConstraints(maxWidth: 500),
            scrollable: true,
            title: Row(
              children: [
                SwapAssetIcon(asset: asset, size: 28),
                const SizedBox(width: PSpacing.sm),
                Expanded(child: Text('${'Deposit'.tr} ${asset.ticker}')),
              ],
            ),
            content: address == null
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (loaded && snapshot.hasError) ...[
                        Text('Error loading address'.tr),
                        const SizedBox(height: PSpacing.md),
                        PButton(
                          text: 'Retry'.tr,
                          variant: PButtonVariant.outline,
                          onPressed: () => setState(() {
                            addressRequest = loadAddress();
                          }),
                        ),
                      ] else
                        Padding(
                          padding: const EdgeInsets.all(PSpacing.lg),
                          child: CircularProgressIndicator(
                            semanticsLabel: 'Loading'.tr,
                          ),
                        ),
                    ],
                  )
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: Container(
                          padding: const EdgeInsets.all(PSpacing.sm),
                          decoration: BoxDecoration(
                            color: colors.qrBackground,
                            borderRadius: BorderRadius.circular(
                              PSpacing.radiusMD,
                            ),
                          ),
                          child: Semantics(
                            label: '{ticker} receiving address'.trArgs({
                              'ticker': asset.ticker,
                            }),
                            image: true,
                            child: SizedBox.square(
                              dimension: 144,
                              child: QrImageView(
                                data: address,
                                size: 144,
                                backgroundColor: colors.qrBackground,
                                eyeStyle: QrEyeStyle(
                                  eyeShape: QrEyeShape.square,
                                  color: colors.qrForeground,
                                ),
                                dataModuleStyle: QrDataModuleStyle(
                                  dataModuleShape: QrDataModuleShape.square,
                                  color: colors.qrForeground,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: PSpacing.md),
                      DecoratedBox(
                        key: const ValueKey('swap-deposit-address-panel'),
                        decoration: BoxDecoration(
                          color: colors.backgroundPanel,
                          borderRadius: BorderRadius.circular(
                            PSpacing.radiusMD,
                          ),
                          border: Border.all(color: colors.borderDefault),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(PSpacing.md),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                '{ticker} receiving address'.trArgs({
                                  'ticker': asset.ticker,
                                }),
                                style: PTypography.labelSmall(
                                  color: colors.textSecondary,
                                ),
                              ),
                              const SizedBox(height: PSpacing.xs),
                              SelectableText(
                                address,
                                style: PTypography.codeMedium(
                                  color: colors.textPrimary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: PSpacing.md),
                      Text(
                        'Only send {ticker}. Your deposit stays in your swap balance until you approve a trade or withdraw it.'
                            .trArgs({'ticker': asset.ticker}),
                        style: PTypography.bodySmall(
                          color: colors.textSecondary,
                        ),
                      ),
                    ],
                  ),
            actions: [
              PButton(
                variant: PButtonVariant.outline,
                onPressed: () => Navigator.of(dialogContext).pop(),
                text: 'Close'.tr,
              ),
              PButton(
                onPressed: address == null
                    ? null
                    : () async {
                        String message;
                        try {
                          await Clipboard.setData(ClipboardData(text: address));
                          message = 'Address copied'.tr;
                        } catch (_) {
                          message =
                              'Could not copy the address. Please try again.'
                                  .tr;
                        }
                        if (dialogContext.mounted) {
                          ScaffoldMessenger.of(dialogContext)
                              .showSnackBar(SnackBar(content: Text(message)));
                        }
                      },
                icon: const PIcon(Icons.copy_outlined),
                text: 'Copy address'.tr,
              ),
            ],
          );
        },
      ),
    ),
  );
}
