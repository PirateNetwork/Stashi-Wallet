import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/wallet_error_messages.dart';
import '../../core/ffi/ffi_bridge.dart';
import '../../core/ffi/generated/models.dart' hide AddressBookColorTag;
import '../../core/providers/wallet_providers.dart';
import '../../core/security/transaction_authorization.dart';
import '../../design/input_decorations.dart';
import '../../design/tokens/colors.dart';
import '../../design/tokens/spacing.dart';
import '../../design/tokens/typography.dart';
import '../../ui/atoms/p_button.dart';
import '../../ui/molecules/p_dialog.dart';
import '../../ui/organisms/p_app_bar.dart';
import '../../ui/organisms/p_page_body.dart';
import '../../ui/organisms/p_scaffold.dart';
import '../../core/i18n/arb_text_localizer.dart';
import '../send/send_amount.dart';

class ConsolidateKeyScreen extends ConsumerStatefulWidget {
  const ConsolidateKeyScreen({
    super.key,
    required this.keyId,
    this.walletId,
  });

  final int keyId;
  final WalletId? walletId;

  @override
  ConsumerState<ConsolidateKeyScreen> createState() =>
      _ConsolidateKeyScreenState();
}

class _ConsolidateKeyScreenState extends ConsumerState<ConsolidateKeyScreen> {
  final _addressController = TextEditingController();
  WalletId? _walletId;
  KeyGroupInfo? _key;
  List<AddressBalanceInfo> _addresses = [];
  AddressBalanceInfo? _selectedTargetAddress;
  bool _useIronwood = false;
  bool _isLoading = true;
  bool _isBuilding = false;
  bool _isGenerating = false;
  bool _isSending = false;
  bool _isAuthorizing = false;
  String? _error;
  PendingTx? _pending;
  int _previewGeneration = 0;
  String _targetValue = '';

  bool get _controlsBusy =>
      _isBuilding || _isGenerating || _isSending || _isAuthorizing;

  @override
  void initState() {
    super.initState();
    _addressController.addListener(_targetChanged);
  }

  void _clearPreview() {
    _previewGeneration++;
    _pending = null;
  }

  void _targetChanged() {
    if (_targetValue == _addressController.text) return;
    _targetValue = _addressController.text;
    if (mounted) setState(_clearPreview);
  }

  bool _matchesTarget(PendingTx pending) =>
      pending.outputs.length == 1 &&
      pending.outputs.single.addr == _addressController.text.trim();

  @override
  void dispose() {
    _addressController.removeListener(_targetChanged);
    _addressController.dispose();
    super.dispose();
  }

  bool _isStillBoundTo(WalletId walletId) {
    if (_walletId != walletId) return false;
    if (widget.walletId != null) {
      return widget.walletId == walletId;
    }
    return ref.read(activeWalletProvider) == walletId;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final walletId = widget.walletId ?? ref.read(activeWalletProvider);
    if (_walletId != walletId) {
      _clearPreview();
      _walletId = walletId;
      _loadKey();
    }
  }

  @override
  void didUpdateWidget(covariant ConsolidateKeyScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.walletId != widget.walletId ||
        oldWidget.keyId != widget.keyId) {
      final walletId = widget.walletId ?? ref.read(activeWalletProvider);
      _clearPreview();
      _walletId = walletId;
      _loadKey();
    }
  }

  Future<void> _loadKey() async {
    final walletId = _walletId;
    if (walletId == null) return;

    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final keys = await FfiBridge.listKeyGroups(walletId);
      if (!mounted || _walletId != walletId) return;
      final key = keys.firstWhere((k) => k.id == widget.keyId);
      _key = key;
      _useIronwood = key.hasIronwood && !key.hasSapling;
      await _loadAddresses();
    } catch (e) {
      if (mounted) {
        setState(
          () => _error = walletOperationErrorMessage(
            e,
            fallback: 'Could not load the key balances. Reopen this page to try again.'
                .tr,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _generateAddress() async {
    final walletId = _walletId;
    if (walletId == null || _controlsBusy) return;
    setState(() {
      _clearPreview();
      _isGenerating = true;
    });
    final generation = _previewGeneration;
    try {
      final address = await FfiBridge.generateAddressForKey(
        walletId: walletId,
        keyId: widget.keyId,
        useIronwood: _useIronwood,
      );
      if (!mounted ||
          !_isStillBoundTo(walletId) ||
          generation != _previewGeneration) {
        return;
      }
      await _loadAddresses(selectAddress: address);
    } catch (e) {
      if (mounted && generation == _previewGeneration) {
        setState(
          () => _error = walletOperationErrorMessage(
            e,
            fallback: 'Could not create a new address. Your previous addresses still work. Please try again.'
                .tr,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isGenerating = false);
    }
  }

  Future<void> _loadAddresses({String? selectAddress}) async {
    final walletId = _walletId;
    if (walletId == null) return;
    final addresses = await FfiBridge.listAddressBalances(
      walletId,
      keyId: widget.keyId,
    );
    if (!mounted || _walletId != walletId) return;
    addresses.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    if (addresses.isEmpty) {
      if (mounted) {
        setState(() {
          _addresses = [];
          _selectedTargetAddress = null;
          _addressController.text = '';
        });
      }
      return;
    }
    AddressBalanceInfo selected = _selectedTargetAddress ?? addresses.first;
    if (selectAddress != null) {
      selected = addresses.firstWhere(
        (addr) => addr.address == selectAddress,
        orElse: () => selected,
      );
    } else if (_selectedTargetAddress != null) {
      selected = addresses.firstWhere(
        (addr) => addr.addressId == selected.addressId,
        orElse: () => selected,
      );
    }
    final resolved = selected;
    if (mounted) {
      setState(() {
        _addresses = addresses;
        _selectedTargetAddress = resolved;
        _addressController.text = resolved.address;
      });
    }
  }

  Future<void> _buildConsolidation() async {
    final walletId = _walletId;
    if (walletId == null || _controlsBusy) return;
    final target = _addressController.text.trim();
    if (target.isEmpty) {
      setState(() => _error = 'Enter a target address'.tr);
      return;
    }

    setState(() {
      _clearPreview();
      _isBuilding = true;
      _error = null;
    });
    final generation = _previewGeneration;

    try {
      final pending = await FfiBridge.buildConsolidationTx(
        walletId: walletId,
        keyId: widget.keyId,
        targetAddress: target,
      );
      if (!mounted ||
          !_isStillBoundTo(walletId) ||
          generation != _previewGeneration ||
          !_matchesTarget(pending)) {
        return;
      }
      setState(() {
        _pending = pending;
      });
    } catch (e) {
      if (mounted && generation == _previewGeneration) {
        setState(() => _error = transactionPreparationErrorMessage(e));
      }
    } finally {
      if (mounted) {
        setState(() => _isBuilding = false);
      }
    }
  }

  Future<void> _send() async {
    final walletId = _walletId;
    final pending = _pending;
    if (_controlsBusy ||
        walletId == null ||
        pending == null ||
        !_matchesTarget(pending)) {
      return;
    }
    final keyId = widget.keyId;

    setState(() {
      _isAuthorizing = true;
      _error = null;
    });

    var broadcastAttempted = false;
    try {
      final authorized = await authorizeTransaction(context, ref);
      if (!mounted || !authorized) return;
      if (!_isStillBoundTo(walletId) ||
          ref.read(decoyModeProvider) ||
          widget.keyId != keyId ||
          !identical(_pending, pending) ||
          !_matchesTarget(pending)) {
        return;
      }
      setState(() {
        _isAuthorizing = false;
        _isSending = true;
      });
      final signed = await FfiBridge.signTxForKey(
        walletId: walletId,
        pending: pending,
        keyId: widget.keyId,
      );
      broadcastAttempted = true;
      final txid = await FfiBridge.broadcastTx(signed);
      if (!mounted) return;
      setState(_clearPreview);
      await PDialog.show<void>(
        context: context,
        title: 'Consolidation sent'.tr,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Your consolidation transaction has been broadcast.'.tr,
              style: PTypography.bodyMedium(),
            ),
            SizedBox(height: PSpacing.sm),
            Text(
              txid,
              style: PTypography.bodySmall(color: AppColors.textSecondary),
            ),
          ],
        ),
        actions: [PDialogAction(label: 'Close'.tr)],
      );
    } catch (e) {
      if (mounted) {
        setState(() {
          if (broadcastAttempted) _clearPreview();
          _error = broadcastAttempted
              ? unconfirmedBroadcastMessage
              : transactionPreparationErrorMessage(e);
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _isSending = false;
          _isAuthorizing = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final targetWalletId = widget.walletId ?? _walletId;
    final resolvedWalletName = targetWalletId == null
        ? null
        : ref.watch(walletMetaByIdProvider(targetWalletId))?.name;
    return PScaffold(
      appBar: PAppBar(
        title: 'Consolidate balances'.tr,
        subtitle: resolvedWalletName != null && resolvedWalletName.isNotEmpty
            ? 'Wallet: {walletName}'.trArgs({'walletName': resolvedWalletName})
            : 'Repack funds into a wallet address'.tr,
        showBackButton: true,
      ),
      body: PPageBody(
        maxWidth: 760,
        builder: (context, padding) => _isLoading
            ? const Center(child: CircularProgressIndicator())
            : SingleChildScrollView(
                padding: padding,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_key != null) _buildKeySummary(_key!),
                    SizedBox(height: PSpacing.md),
                    if (_key != null && _key!.hasSapling && _key!.hasIronwood)
                      _buildPoolToggle(),
                    if (_key != null && _key!.hasSapling && _key!.hasIronwood)
                      SizedBox(height: PSpacing.md),
                    _buildTargetAddressSelector(),
                    SizedBox(height: PSpacing.sm),
                    PButton(
                      onPressed: _controlsBusy ? null : _generateAddress,
                      variant: PButtonVariant.soft,
                      child: Text('Generate new address'.tr),
                    ),
                    SizedBox(height: PSpacing.md),
                    PButton(
                      onPressed: _controlsBusy ? null : _buildConsolidation,
                      variant: PButtonVariant.primary,
                      child: Text(
                        _isBuilding
                            ? 'Building...'.tr
                            : 'Preview consolidation'.tr,
                      ),
                    ),
                    if (_pending != null) ...[
                      SizedBox(height: PSpacing.lg),
                      _buildSummary(_pending!),
                      SizedBox(height: PSpacing.md),
                      PButton(
                        onPressed: _controlsBusy ? null : _send,
                        variant: PButtonVariant.primary,
                        child: Text(
                          _isAuthorizing
                              ? 'Verifying...'.tr
                              : _isSending
                              ? 'Sending...'.tr
                              : 'Confirm and send'.tr,
                        ),
                      ),
                    ],
                    if (_error != null) ...[
                      SizedBox(height: PSpacing.md),
                      Text(
                        _error!,
                        style: PTypography.bodySmall(color: AppColors.error),
                      ),
                    ],
                  ],
                ),
              ),
      ),
    );
  }

  Widget _buildKeySummary(KeyGroupInfo key) {
    final label = _displayKeyLabel(key);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: PTypography.heading3()),
        SizedBox(height: PSpacing.xs),
        Text(
          'Birthday {height}'.trArgs({'height': key.birthdayHeight}),
          style: PTypography.bodySmall(color: AppColors.textSecondary),
        ),
      ],
    );
  }

  Widget _buildPoolToggle() {
    return Row(
      children: [
        Expanded(
          child: PButton(
            onPressed: _controlsBusy || _useIronwood
                ? null
                : () => _setPool(true),
            variant: _useIronwood
                ? PButtonVariant.primary
                : PButtonVariant.soft,
            child: Text('Ironwood'.tr),
          ),
        ),
        SizedBox(width: PSpacing.sm),
        Expanded(
          child: PButton(
            onPressed: _controlsBusy || !_useIronwood
                ? null
                : () => _setPool(false),
            variant: _useIronwood
                ? PButtonVariant.soft
                : PButtonVariant.primary,
            child: Text('Sapling'.tr),
          ),
        ),
      ],
    );
  }

  void _setPool(bool useIronwood) {
    if (_controlsBusy) return;
    setState(() {
      _useIronwood = useIronwood;
      _clearPreview();
    });
    _generateAddress();
  }

  Widget _buildTargetAddressSelector() {
    if (_addresses.isEmpty) {
      return Text(
        'No wallet addresses available yet.'.tr,
        style: PTypography.bodySmall(color: AppColors.textSecondary),
      );
    }

    return DropdownMenuFormField<AddressBalanceInfo>(
      key: ValueKey(_selectedTargetAddress?.addressId),
      initialSelection: _selectedTargetAddress,
      enabled: !_controlsBusy,
      width: double.infinity,
      label: Text('Target wallet address'.tr),
      inputDecorationTheme: PInputDecorations.elevatedDropdown(context),
      dropdownMenuEntries: _addresses
          .map(
            (address) => DropdownMenuEntry<AddressBalanceInfo>(
              value: address,
              label: _dropdownLabel(address),
            ),
          )
          .toList(),
      onSelected: (value) {
        if (value == null || _controlsBusy) return;
        setState(() {
          _selectedTargetAddress = value;
          _addressController.text = value.address;
          _clearPreview();
        });
      },
    );
  }

  String _dropdownLabel(AddressBalanceInfo address) {
    final label = address.label?.trim();
    if (label != null && label.isNotEmpty) {
      return '$label • ${_truncate(address.address)}';
    }
    return _truncate(address.address);
  }

  Widget _buildSummary(PendingTx pending) {
    return Container(
      padding: EdgeInsets.all(PSpacing.md),
      decoration: BoxDecoration(
        color: AppColors.backgroundPanel,
        borderRadius: BorderRadius.circular(PSpacing.radiusCard),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Preview'.tr, style: PTypography.heading4()),
          SizedBox(height: PSpacing.sm),
          Text('Target address'.tr, style: PTypography.labelMedium()),
          SizedBox(height: PSpacing.xs),
          for (final output in pending.outputs)
            SelectableText(
              output.addr,
              style: PTypography.codeMedium(
                color: AppColors.of(context).textPrimary,
              ),
            ),
          SizedBox(height: PSpacing.md),
          _summaryRow('Amount'.tr, _formatArrr(pending.totalAmount)),
          _summaryRow('Network fee'.tr, _formatArrr(pending.fee)),
          _summaryRow(
            'Total leaving wallet'.tr,
            _formatArrr(pending.totalAmount + pending.fee),
          ),
          _summaryRow('Inputs'.tr, '${pending.numInputs}'),
        ],
      ),
    );
  }

  Widget _summaryRow(String label, String value) {
    final colors = AppColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: PSpacing.sm),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final stacked =
              constraints.maxWidth < 420 ||
              MediaQuery.textScalerOf(context).scale(1) > 1.3;
          final labelWidget = Text(
            label,
            style: PTypography.bodySmall(color: colors.textSecondary),
          );
          final valueWidget = Text(
            value,
            textAlign: stacked ? TextAlign.start : TextAlign.end,
            style: PTypography.bodyMedium(color: colors.textPrimary),
          );
          if (stacked) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                labelWidget,
                const SizedBox(height: PSpacing.xs),
                valueWidget,
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: labelWidget),
              const SizedBox(width: PSpacing.sm),
              Flexible(child: valueWidget),
            ],
          );
        },
      ),
    );
  }

  String _formatArrr(BigInt value) {
    return formatArrrAmount(value);
  }

  String _displayKeyLabel(KeyGroupInfo key) {
    if (key.keyType == KeyTypeInfo.seed) {
      final label = key.label?.trim();
      if (label == null || label.isEmpty || label == 'Seed') {
        return 'Default wallet keys'.tr;
      }
    }
    return key.label ?? 'Key ${key.id}';
  }

  String _truncate(String address) {
    if (address.length <= 20) return address;
    return '${address.substring(0, 10)}...${address.substring(address.length - 10)}';
  }
}
