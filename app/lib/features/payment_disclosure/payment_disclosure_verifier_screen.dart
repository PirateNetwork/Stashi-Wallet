import 'package:flutter/material.dart';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../ui/atoms/p_icon.dart';
import '../../core/ffi/ffi_bridge.dart';
import '../../core/ffi/generated/models.dart';
import '../../core/i18n/arb_text_localizer.dart';
import '../../core/providers/wallet_providers.dart';
import '../../design/tokens/colors.dart';
import '../../design/tokens/spacing.dart';
import '../../design/tokens/typography.dart';
import '../../ui/atoms/p_button.dart';
import '../../ui/atoms/p_input.dart';
import '../../ui/molecules/connection_status_indicator.dart';
import '../../ui/molecules/p_card.dart';
import '../../ui/molecules/p_snack.dart';
import '../../ui/molecules/wallet_switcher.dart';
import '../../ui/organisms/p_app_bar.dart';
import '../../ui/organisms/p_page_body.dart';
import '../../ui/organisms/p_scaffold.dart';

/// Verifies a Stashi Wallet payment disclosure.
class PaymentDisclosureVerifierScreen extends ConsumerStatefulWidget {
  const PaymentDisclosureVerifierScreen({super.key, this.useScaffold = true});

  final bool useScaffold;

  @override
  ConsumerState<PaymentDisclosureVerifierScreen> createState() =>
      _PaymentDisclosureVerifierScreenState();
}

class _PaymentDisclosureVerifierScreenState
    extends ConsumerState<PaymentDisclosureVerifierScreen> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();

  bool _isVerifying = false;
  String? _error;
  PaymentDisclosureVerification? _result;

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted || _isVerifying) return;
    final text = data?.text?.trim();
    if (text == null || text.isEmpty) {
      if (!mounted) return;
      PSnack.show(
        context: context,
        message: 'Clipboard does not contain a payment proof'.tr,
        variant: PSnackVariant.warning,
      );
      return;
    }

    final disclosure = _extractDisclosure(text);
    setState(() {
      _controller.text = disclosure;
      _controller.selection = TextSelection.collapsed(
        offset: _controller.text.length,
      );
      _error = null;
      _result = null;
    });
  }

  Future<void> _verify(String walletId) async {
    final disclosure = _extractDisclosure(_controller.text);
    if (disclosure.isEmpty) {
      setState(() {
        _error = 'Paste a payment proof first.'.tr;
        _result = null;
      });
      _focusNode.requestFocus();
      return;
    }

    setState(() {
      _controller.text = disclosure;
      _controller.selection = TextSelection.collapsed(
        offset: disclosure.length,
      );
      _isVerifying = true;
      _error = null;
      _result = null;
    });

    try {
      final result = await FfiBridge.verifyPaymentDisclosure(
        walletId: walletId,
        disclosure: disclosure,
      );
      if (!mounted) return;
      setState(() {
        _result = result;
        _isVerifying = false;
      });
      PSnack.show(
        context: context,
        message: 'Verification complete'.tr,
        variant: PSnackVariant.success,
      );
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = _friendlyError(error);
        _isVerifying = false;
      });
    }
  }

  void _clear() {
    setState(() {
      _controller.clear();
      _error = null;
      _result = null;
    });
    _focusNode.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final walletId = ref.watch(activeWalletProvider);
    final screenSize = MediaQuery.sizeOf(context);
    final isMobile = PSpacing.isHandset(screenSize);
    final content = _VerifierContent(
      controller: _controller,
      focusNode: _focusNode,
      walletId: walletId,
      isVerifying: _isVerifying,
      error: _error,
      result: _result,
      onPaste: _pasteFromClipboard,
      onClear: _clear,
      onVerify: walletId == null ? null : () => _verify(walletId),
      onInputChanged: () => setState(() {
        _error = null;
        _result = null;
      }),
      onCopy: _copyText,
      onErrorDismissed: () => setState(() => _error = null),
    );

    if (!widget.useScaffold) {
      return content;
    }

    return PScaffold(
      title: 'Verify payment'.tr,
      appBar: PAppBar(
        title: 'Verify payment'.tr,
        subtitle: 'Check a proof shared with you'.tr,
        actions: [
          ConnectionStatusIndicator(full: !isMobile),
          if (!isMobile) const WalletSwitcherButton(compact: true),
        ],
      ),
      body: content,
    );
  }

  Future<void> _copyText(String text, String label) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    PSnack.show(
      context: context,
      message: '{label} copied'.trArgs({'label': label}),
      variant: PSnackVariant.success,
      duration: const Duration(seconds: 2),
    );
  }

  String _friendlyError(Object error) {
    final message = error.toString().replaceFirst('Exception: ', '').trim();
    if (message.contains('network') ||
        message.contains('connect') ||
        message.contains('lightwalletd')) {
      return 'Could not reach your configured server. Check network settings and try again.'
          .tr;
    }
    if (message.contains('Unsupported payment disclosure prefix') ||
        message.contains('Invalid payment disclosure')) {
      return 'This does not look like a supported Pirate payment proof.'.tr;
    }
    if (message.contains('Failed to decrypt')) {
      return 'The proof could not reveal the selected payment. Check that it was copied completely.'
          .tr;
    }
    return message.isEmpty ? 'Verification failed. Try again.'.tr : message;
  }
}

class _VerifierContent extends StatelessWidget {
  const _VerifierContent({
    required this.controller,
    required this.focusNode,
    required this.walletId,
    required this.isVerifying,
    required this.error,
    required this.result,
    required this.onPaste,
    required this.onClear,
    required this.onVerify,
    required this.onInputChanged,
    required this.onCopy,
    required this.onErrorDismissed,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String? walletId;
  final bool isVerifying;
  final String? error;
  final PaymentDisclosureVerification? result;
  final VoidCallback onPaste;
  final VoidCallback onClear;
  final VoidCallback? onVerify;
  final VoidCallback onInputChanged;
  final Future<void> Function(String text, String label) onCopy;
  final VoidCallback onErrorDismissed;

  @override
  Widget build(BuildContext context) {
    final inputCard = _DisclosureInputCard(
      controller: controller,
      focusNode: focusNode,
      walletId: walletId,
      isVerifying: isVerifying,
      onPaste: onPaste,
      onClear: onClear,
      onVerify: onVerify,
      onInputChanged: onInputChanged,
    );
    final resultPanel = _ResultPanel(
      error: error,
      result: result,
      onCopy: onCopy,
      onErrorDismissed: onErrorDismissed,
    );

    return PPageBody(
      maxWidth: 760,
      builder: (context, padding) => ListView(
        padding: padding,
        children: [
          const _DisclosureHero(),
          const SizedBox(height: PSpacing.lg),
          inputCard,
          const SizedBox(height: PSpacing.lg),
          resultPanel,
          const SizedBox(height: PSpacing.lg),
          const _HowProofWorks(),
        ],
      ),
    );
  }
}

class _DisclosureHero extends StatelessWidget {
  const _DisclosureHero();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: PSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: AppColors.selectedBackground,
                  borderRadius: BorderRadius.circular(PSpacing.radiusSM),
                ),
                child: PIcon(
                  Icons.fact_check_outlined,
                  color: AppColors.focusRing,
                  size: 22,
                ),
              ),
              const SizedBox(width: PSpacing.md),
              Expanded(
                child: Text(
                  'Verify a payment proof'.tr,
                  style: PTypography.heading4(color: AppColors.textPrimary),
                ),
              ),
            ],
          ),
          const SizedBox(height: PSpacing.md),
          Text(
            'Check the recipient, amount and memo for one payment, without a viewing key.'
                .tr,
            style: PTypography.bodyMedium(color: AppColors.textSecondary),
          ),
        ],
      ),
    );
  }
}

class _DisclosureInputCard extends StatelessWidget {
  const _DisclosureInputCard({
    required this.controller,
    required this.focusNode,
    required this.walletId,
    required this.isVerifying,
    required this.onPaste,
    required this.onClear,
    required this.onVerify,
    required this.onInputChanged,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String? walletId;
  final bool isVerifying;
  final VoidCallback onPaste;
  final VoidCallback onClear;
  final VoidCallback? onVerify;
  final VoidCallback onInputChanged;

  @override
  Widget build(BuildContext context) {
    return PCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final title = Text(
                'Payment proof'.tr,
                style: PTypography.titleLarge(color: AppColors.textPrimary),
              );
              final paste = PButton(
                text: 'Paste'.tr,
                size: PButtonSize.small,
                variant: PButtonVariant.ghost,
                onPressed: isVerifying ? null : onPaste,
                icon: const PIcon(Icons.content_paste_outlined),
              );
              final textScale = MediaQuery.textScalerOf(context).scale(16) / 16;
              if (constraints.maxWidth < 280 * textScale) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    title,
                    const SizedBox(height: PSpacing.xs),
                    paste,
                  ],
                );
              }
              return Row(
                children: [
                  Expanded(child: title),
                  paste,
                ],
              );
            },
          ),
          const SizedBox(height: PSpacing.sm),
          PInput(
            controller: controller,
            focusNode: focusNode,
            label: 'Proof shared by the sender'.tr,
            hint: 'Paste a payment proof'.tr,
            helperText:
                'Paste the proof itself or the message containing it.'.tr,
            maxLines: 4,
            autocorrect: false,
            enableSuggestions: false,
            sensitive: true,
            keyboardType: TextInputType.multiline,
            textInputAction: TextInputAction.newline,
            monospace: true,
            enabled: !isVerifying,
            onChanged: (_) => onInputChanged(),
          ),
          const SizedBox(height: PSpacing.lg),
          Wrap(
            spacing: PSpacing.sm,
            runSpacing: PSpacing.sm,
            children: [
              PButton(
                text: 'Verify proof'.tr,
                onPressed: walletId == null || isVerifying ? null : onVerify,
                loading: isVerifying,
                icon: const PIcon(Icons.verified_outlined),
              ),
              PButton(
                text: 'Clear'.tr,
                variant: PButtonVariant.ghost,
                onPressed: isVerifying ? null : onClear,
                icon: const PIcon(Icons.close),
              ),
            ],
          ),
          if (walletId == null) ...[
            const SizedBox(height: PSpacing.md),
            _InlineNotice(
              icon: Icons.account_balance_wallet_outlined,
              title: 'No active wallet'.tr,
              message: 'Choose a wallet so Stashi can use its configured server to look up the payment.'
                  .tr,
              color: AppColors.warning,
              background: AppColors.warningBackground,
              border: AppColors.warningBorder,
            ),
          ],
        ],
      ),
    );
  }
}

class _HowProofWorks extends StatefulWidget {
  const _HowProofWorks();

  @override
  State<_HowProofWorks> createState() => _HowProofWorksState();
}

class _HowProofWorksState extends State<_HowProofWorks> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    return PCard(
      padding: EdgeInsets.zero,
      child: ExpansionTile(
        onExpansionChanged: (expanded) => setState(() => _expanded = expanded),
        tilePadding: const EdgeInsets.symmetric(
          horizontal: PSpacing.cardPadding,
        ),
        childrenPadding: const EdgeInsets.fromLTRB(
          PSpacing.cardPadding,
          0,
          PSpacing.cardPadding,
          PSpacing.cardPadding,
        ),
        shape: const Border(),
        collapsedShape: const Border(),
        title: Text(
          'How this works'.tr,
          style: PTypography.bodyMedium(color: AppColors.textPrimary),
        ),
        trailing: AnimatedRotation(
          key: const Key('proof-explanation-chevron'),
          turns: _expanded ? 0.5 : 0,
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 180),
          child: PIcon(
            Icons.expand_more,
            size: 18,
            color: AppColors.textTertiary,
          ),
        ),
        children: [
          Text(
            "Stashi checks a payment disclosure key against the transaction from your configured server. Supported proofs reveal one Sapling output or one Ironwood action. They do not verify the whole transaction, confirm its settlement or reveal anyone's wallet balance or history."
                .tr,
            style: PTypography.bodySmall(color: AppColors.textSecondary),
          ),
          const SizedBox(height: PSpacing.sm),
          Text(
            'Supported mainnet proofs begin with pirate-sapling-payment-disclosure1 or pirate-ironwood-payment-disclosure1. Use a wallet on the same network as the payment.'
                .tr,
            style: PTypography.bodySmall(color: AppColors.textSecondary),
          ),
        ],
      ),
    );
  }
}

class _ResultPanel extends StatelessWidget {
  const _ResultPanel({
    required this.error,
    required this.result,
    required this.onCopy,
    required this.onErrorDismissed,
  });

  final String? error;
  final PaymentDisclosureVerification? result;
  final Future<void> Function(String text, String label) onCopy;
  final VoidCallback onErrorDismissed;

  @override
  Widget build(BuildContext context) {
    if (result != null) {
      return _VerifiedResultCard(result: result!, onCopy: onCopy);
    }
    if (error != null) {
      return _VerificationErrorCard(
        message: error!,
        onDismissed: onErrorDismissed,
      );
    }
    return const _VerificationEmptyCard();
  }
}

class _VerificationEmptyCard extends StatelessWidget {
  const _VerificationEmptyCard();

  @override
  Widget build(BuildContext context) {
    return PCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _ResultIconHeader(
            icon: Icons.manage_search_outlined,
            color: AppColors.textTertiary,
            title: 'Verification result'.tr,
          ),
          const SizedBox(height: PSpacing.md),
          Text(
            'The decoded payment details will appear here after verification.'
                .tr,
            style: PTypography.bodyMedium(color: AppColors.textSecondary),
          ),
          const SizedBox(height: PSpacing.lg),
          _InfoStep(
            index: '1',
            text: 'Paste a payment proof shared by the sender.'.tr,
          ),
          _InfoStep(index: '2', text: 'Verify it against the transaction.'.tr),
          _InfoStep(
            index: '3',
            text: 'Review the amount, recipient, memo and transaction ID.'.tr,
          ),
        ],
      ),
    );
  }
}

class _VerificationErrorCard extends StatelessWidget {
  const _VerificationErrorCard({
    required this.message,
    required this.onDismissed,
  });

  final String message;
  final VoidCallback onDismissed;

  @override
  Widget build(BuildContext context) {
    return PCard(
      backgroundColor: AppColors.errorBackground,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _ResultIconHeader(
            icon: Icons.error_outline,
            color: AppColors.error,
            title: 'Verification failed'.tr,
            trailing: IconButton(
              tooltip: 'Dismiss'.tr,
              onPressed: onDismissed,
              icon: const PIcon(Icons.close),
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: PSpacing.md),
          Text(
            message,
            style: PTypography.bodyMedium(color: AppColors.textPrimary),
          ),
          const SizedBox(height: PSpacing.md),
          Text(
            'Check that the proof was copied completely and that this wallet is connected to the matching Pirate network.'
                .tr,
            style: PTypography.bodySmall(color: AppColors.textSecondary),
          ),
        ],
      ),
    );
  }
}

class _VerifiedResultCard extends StatelessWidget {
  const _VerifiedResultCard({required this.result, required this.onCopy});

  final PaymentDisclosureVerification result;
  final Future<void> Function(String text, String label) onCopy;

  @override
  Widget build(BuildContext context) {
    final summary = _verificationSummary(result);
    final memo = result.memo?.trim();
    return PCard(
      elevated: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _ResultIconHeader(
            icon: Icons.check_circle_outline,
            color: AppColors.success,
            title: 'Payment proof verified'.tr,
            trailing: IconButton(
              tooltip: 'Copy summary'.tr,
              onPressed: () => onCopy(summary, 'Verification summary'.tr),
              icon: const PIcon(Icons.copy_all_outlined),
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: PSpacing.sm),
          Text(
            "Only this payment is verified. This does not confirm settlement, verify the whole transaction or reveal the sender's balance."
                .tr,
            style: PTypography.bodySmall(color: AppColors.textSecondary),
          ),
          const SizedBox(height: PSpacing.lg),
          _AmountBadge(amount: _formatArrr(result.amount)),
          const SizedBox(height: PSpacing.lg),
          _ProofField(
            label: 'Recipient'.tr,
            value: result.address,
            onCopy: () => onCopy(result.address, 'Recipient address'.tr),
          ),
          _ProofField(
            label: 'Transaction ID'.tr,
            value: result.txid,
            onCopy: () => onCopy(result.txid, 'Transaction ID'.tr),
          ),
          _ProofField(
            label: result.disclosureType == 'ironwood'
                ? 'Ironwood action'.tr
                : 'Sapling output'.tr,
            value: '#${result.outputIndex}',
            compact: true,
          ),
          _ProofField(
            label: 'Memo'.tr,
            value: memo == null || memo.isEmpty ? 'No memo disclosed'.tr : memo,
            onCopy: memo == null || memo.isEmpty
                ? null
                : () => onCopy(memo, 'Memo'.tr),
          ),
          const SizedBox(height: PSpacing.md),
          PButton(
            text: 'Copy verification summary'.tr,
            variant: PButtonVariant.outline,
            fullWidth: true,
            icon: const PIcon(Icons.copy_all_outlined),
            onPressed: () => onCopy(summary, 'Verification summary'.tr),
          ),
        ],
      ),
    );
  }
}

class _ResultIconHeader extends StatelessWidget {
  const _ResultIconHeader({
    required this.icon,
    required this.color,
    required this.title,
    this.trailing,
  });

  final IconData icon;
  final Color color;
  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final indicator = Container(
      padding: const EdgeInsets.all(PSpacing.xs),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(PSpacing.radiusSM),
      ),
      child: PIcon(icon, color: color, size: 20),
    );
    final heading = Text(
      title,
      style: PTypography.titleLarge(color: AppColors.textPrimary),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 300 ||
            MediaQuery.textScalerOf(context).scale(1) > 1.3) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [indicator, const Spacer(), ?trailing]),
              const SizedBox(height: PSpacing.sm),
              heading,
            ],
          );
        }
        return Row(
          children: [
            indicator,
            const SizedBox(width: PSpacing.sm),
            Expanded(child: heading),
            ?trailing,
          ],
        );
      },
    );
  }
}

class _AmountBadge extends StatelessWidget {
  const _AmountBadge({required this.amount});

  final String amount;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(PSpacing.md),
      decoration: BoxDecoration(
        color: AppColors.successBackground,
        borderRadius: BorderRadius.circular(PSpacing.radiusLG),
        border: Border.all(color: AppColors.successBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Verified amount'.tr,
            style: PTypography.labelSmall(color: AppColors.success),
          ),
          const SizedBox(height: PSpacing.xxs),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: SelectableText(
              amount,
              maxLines: 1,
              style: PTypography.heading4(color: AppColors.textPrimary),
            ),
          ),
        ],
      ),
    );
  }
}

class _ProofField extends StatelessWidget {
  const _ProofField({
    required this.label,
    required this.value,
    this.onCopy,
    this.compact = false,
  });

  final String label;
  final String value;
  final VoidCallback? onCopy;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: PSpacing.md),
      child: Container(
        width: double.infinity,
        padding: EdgeInsets.all(compact ? PSpacing.sm : PSpacing.md),
        decoration: BoxDecoration(
          color: AppColors.backgroundElevated.withValues(alpha: 0.72),
          borderRadius: BorderRadius.circular(PSpacing.radiusMD),
          border: Border.all(color: AppColors.borderSubtle),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    style: PTypography.labelSmall(
                      color: AppColors.textTertiary,
                    ),
                  ),
                ),
                if (onCopy != null)
                  IconButton(
                    tooltip: 'Copy {label}'.trArgs({'label': label}),
                    visualDensity: VisualDensity.compact,
                    onPressed: onCopy,
                    icon: const PIcon(Icons.copy, size: 18),
                    color: AppColors.textSecondary,
                  ),
              ],
            ),
            const SizedBox(height: PSpacing.xxs),
            SelectableText(
              value,
              style: compact
                  ? PTypography.bodyMedium(color: AppColors.textPrimary)
                  : PTypography.codeMedium(color: AppColors.textSecondary),
            ),
          ],
        ),
      ),
    );
  }
}

class _InfoStep extends StatelessWidget {
  const _InfoStep({required this.index, required this.text});

  final String index;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: PSpacing.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 24,
            height: 24,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: AppColors.infoBackground,
              shape: BoxShape.circle,
              border: Border.all(color: AppColors.infoBorder),
            ),
            child: Text(
              index,
              style: PTypography.labelSmall(color: AppColors.info),
            ),
          ),
          const SizedBox(width: PSpacing.sm),
          Expanded(
            child: Text(
              text,
              style: PTypography.bodySmall(color: AppColors.textSecondary),
            ),
          ),
        ],
      ),
    );
  }
}

class _InlineNotice extends StatelessWidget {
  const _InlineNotice({
    required this.icon,
    required this.title,
    required this.message,
    required this.color,
    required this.background,
    required this.border,
  });

  final IconData icon;
  final String title;
  final String message;
  final Color color;
  final Color background;
  final Color border;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(PSpacing.md),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(PSpacing.radiusMD),
        border: Border.all(color: border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PIcon(icon, color: color, size: 20),
          const SizedBox(width: PSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: PTypography.labelLarge(color: AppColors.textPrimary),
                ),
                const SizedBox(height: PSpacing.xxs),
                Text(
                  message,
                  style: PTypography.bodySmall(color: AppColors.textSecondary),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

String _extractDisclosure(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) {
    return '';
  }

  final match = RegExp(
    '(?:zpd:)?(?:pirate-sapling-payment-disclosure|pirate-ironwood-payment-disclosure|zdisctest|idisctest|zdiscregtest|idiscregtest)1[023456789acdefghjklmnpqrstuvwxyz]+',
    caseSensitive: false,
  ).firstMatch(trimmed);
  return match?.group(0)?.trim() ?? trimmed;
}

String _formatArrr(BigInt arrrtoshis) {
  final sign = arrrtoshis.isNegative ? '-' : '';
  final absolute = arrrtoshis.abs();
  final whole = absolute ~/ BigInt.from(100000000);
  final fraction = (absolute % BigInt.from(100000000)).toString().padLeft(
    8,
    '0',
  );
  return '$sign$whole.$fraction ARRR';
}

String _verificationSummary(PaymentDisclosureVerification result) {
  final memo = result.memo?.trim();
  return [
    'Payment proof verified'.tr,
    "Only this payment is verified. This does not confirm settlement, verify the whole transaction or reveal the sender's balance."
        .tr,
    'Type: {type}'.trArgs({'type': result.disclosureType}),
    'Amount: {amount}'.trArgs({'amount': _formatArrr(result.amount)}),
    'Recipient: {address}'.trArgs({'address': result.address}),
    'Transaction ID: {txid}'.trArgs({'txid': result.txid}),
    'Output/action index: {index}'.trArgs({'index': result.outputIndex}),
    if (memo != null && memo.isNotEmpty) 'Memo: {memo}'.trArgs({'memo': memo}),
  ].join('\n');
}
