import 'package:material_ui/material_ui.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../ui/atoms/p_icon.dart';
import '../../core/errors/wallet_error_messages.dart';
import '../../core/ffi/ffi_bridge.dart';
import '../../core/ffi/generated/models.dart';
import '../../core/providers/wallet_providers.dart';
import '../../core/security/transaction_authorization.dart';
import '../../design/tokens/colors.dart';
import '../../design/tokens/spacing.dart';
import '../../design/tokens/typography.dart';
import '../../ui/atoms/p_button.dart';
import '../../ui/atoms/p_input.dart';
import '../../ui/molecules/p_bottom_sheet.dart';
import '../../ui/molecules/p_card.dart';
import '../../ui/molecules/p_dialog.dart';
import '../../ui/organisms/p_app_bar.dart';
import '../../ui/organisms/p_page_body.dart';
import '../../ui/organisms/p_scaffold.dart';
import '../../core/i18n/arb_text_localizer.dart';
import '../send/send_amount.dart';

class SweepKeyScreen extends ConsumerStatefulWidget {
  const SweepKeyScreen({
    super.key,
    required this.keyId,
    this.walletId,
  });

  final int keyId;
  final WalletId? walletId;

  @override
  ConsumerState<SweepKeyScreen> createState() => _SweepKeyScreenState();
}

class _SweepKeyScreenState extends ConsumerState<SweepKeyScreen> {
  final _addressController = TextEditingController();
  WalletId? _walletId;
  KeyGroupInfo? _key;
  List<AddressBalanceInfo> _addresses = [];
  Set<int> _selectedAddressIds = {};
  bool _useIronwood = false;
  bool _isLoading = true;
  bool _isBuilding = false;
  bool _isGenerating = false;
  bool _isSending = false;
  bool _isAuthorizing = false;
  String? _error;
  PendingTx? _pending;
  List<int>? _pendingKeyIds;
  List<int>? _pendingAddressIds;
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
    _pendingKeyIds = null;
    _pendingAddressIds = null;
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
  void didUpdateWidget(covariant SweepKeyScreen oldWidget) {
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
      final key = keys.firstWhere((k) => k.id == widget.keyId);
      final addresses = await FfiBridge.listAddressBalances(
        walletId,
        keyId: widget.keyId,
      );
      if (!mounted || _walletId != walletId) return;
      addresses.sort((a, b) => b.spendable.compareTo(a.spendable));
      _key = key;
      _addresses = addresses;
      _useIronwood = key.hasIronwood && !key.hasSapling;
      final addressIds = _addresses.map((addr) => addr.addressId).toSet();
      _selectedAddressIds.removeWhere((id) => !addressIds.contains(id));
      if (_addressController.text.trim().isEmpty) {
        try {
          final address = await FfiBridge.currentReceiveAddress(walletId);
          if (!mounted || _walletId != walletId) return;
          _addressController.text = address;
        } catch (_) {
          // Ignore target address fallback errors.
        }
      }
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
      _addressController.text = address;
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

  Future<void> _buildSweep() async {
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
      final addressIds = _selectedAddressIds.isNotEmpty
          ? _selectedAddressIds.toList()
          : null;
      final keyIds = addressIds == null ? [widget.keyId] : null;
      final pending = await FfiBridge.buildSweepTx(
        walletId: walletId,
        targetAddress: target,
        keyIds: keyIds,
        addressIds: addressIds,
      );
      if (!mounted ||
          !_isStillBoundTo(walletId) ||
          generation != _previewGeneration ||
          !_matchesTarget(pending)) {
        return;
      }
      setState(() {
        _pending = pending;
        _pendingKeyIds = keyIds;
        _pendingAddressIds = addressIds;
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
      final signed = await FfiBridge.signTxFiltered(
        walletId: walletId,
        pending: pending,
        keyIds: _pendingKeyIds,
        addressIds: _pendingAddressIds,
      );
      broadcastAttempted = true;
      final txid = await FfiBridge.broadcastTx(signed);
      if (!mounted) return;
      setState(_clearPreview);
      await PDialog.show<void>(
        context: context,
        title: 'Sweep sent'.tr,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Your sweep transaction has been broadcast.'.tr,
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

  BigInt _selectedSpendable() {
    if (_selectedAddressIds.isNotEmpty) {
      var total = BigInt.zero;
      for (final addr in _addresses) {
        if (_selectedAddressIds.contains(addr.addressId)) {
          total += addr.spendable;
        }
      }
      return total;
    }
    var total = BigInt.zero;
    for (final addr in _addresses) {
      total += addr.spendable;
    }
    return total;
  }

  @override
  Widget build(BuildContext context) {
    final targetWalletId = widget.walletId ?? _walletId;
    final resolvedWalletName = targetWalletId == null
        ? null
        : ref.watch(walletMetaByIdProvider(targetWalletId))?.name;
    return PScaffold(
      appBar: PAppBar(
        title: 'Sweep balance'.tr,
        subtitle: resolvedWalletName != null && resolvedWalletName.isNotEmpty
            ? 'Wallet: {walletName}'.trArgs({'walletName': resolvedWalletName})
            : 'Send all funds to a chosen address'.tr,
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
                    _buildSweepSourceSelector(),
                    SizedBox(height: PSpacing.md),
                    PInput(
                      controller: _addressController,
                      label: 'Target address'.tr,
                      hint: 'Any address (external or wallet)'.tr,
                      maxLines: 2,
                      enabled: !_isSending && !_isAuthorizing,
                      autocorrect: false,
                      enableSuggestions: false,
                    ),
                    SizedBox(height: PSpacing.sm),
                    PCard(
                      backgroundColor: AppColors.warningBackground,
                      child: Padding(
                        padding: EdgeInsets.all(PSpacing.sm),
                        child: Row(
                          children: [
                            PIcon(
                              Icons.warning_amber_rounded,
                              color: AppColors.warning,
                              size: 18,
                            ),
                            SizedBox(width: PSpacing.sm),
                            Expanded(
                              child: Text(
                                'Sweep can send funds to addresses not owned by this wallet.'
                                    .tr,
                                style: PTypography.bodySmall(
                                  color: AppColors.warning,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    SizedBox(height: PSpacing.sm),
                    PButton(
                      onPressed: _controlsBusy ? null : _generateAddress,
                      variant: PButtonVariant.soft,
                      child: Text('Generate new address'.tr),
                    ),
                    SizedBox(height: PSpacing.md),
                    PButton(
                      onPressed: _controlsBusy ? null : _buildSweep,
                      variant: PButtonVariant.primary,
                      child: Text(
                        _isBuilding ? 'Building...'.tr : 'Preview sweep'.tr,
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
          'Spendable {amount}'.trArgs({
            'amount': _formatArrr(_selectedSpendable()),
          }),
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

  String get _sweepFromLabel {
    if (_selectedAddressIds.isEmpty) {
      return 'All addresses'.tr;
    }
    final count = _selectedAddressIds.length;
    final balance = _formatArrr(_selectedSpendable());
    return 'Addresses ($count) - $balance';
  }

  Future<void> _openSweepSourceSelector() async {
    if (_addresses.isEmpty || _controlsBusy) return;
    final pendingIds = Set<int>.from(_selectedAddressIds);

    await PBottomSheet.showAdaptive<void>(
      context: context,
      backgroundColor: AppColors.backgroundBase,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            void toggleAddress(AddressBalanceInfo address) {
              setModalState(() {
                if (!pendingIds.remove(address.addressId)) {
                  pendingIds.add(address.addressId);
                }
              });
            }

            void commitSelection() {
              setState(() {
                _selectedAddressIds = Set<int>.from(pendingIds);
                _clearPreview();
              });
            }

            final gutter = PSpacing.responsiveGutter(
              MediaQuery.of(context).size.width,
            );

            return SafeArea(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  gutter,
                  PSpacing.lg,
                  gutter,
                  PSpacing.lg,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Sweep from'.tr, style: PTypography.heading3()),
                    const SizedBox(height: PSpacing.md),
                    Flexible(
                      child: ListView.builder(
                        itemCount: () {
                          var count = 1;
                          if (_addresses.isNotEmpty) {
                            count += 3 + _addresses.length;
                          }
                          return count;
                        }(),
                        itemBuilder: (context, index) {
                          var cursor = 0;
                          if (index == cursor) {
                            return _buildSweepOption(
                              title: 'All addresses'.tr,
                              subtitle: 'Sweep every spendable note.'.tr,
                              selected: pendingIds.isEmpty,
                              onTap: () => setModalState(pendingIds.clear),
                            );
                          }
                          cursor += 1;

                          if (_addresses.isNotEmpty) {
                            if (index == cursor) {
                              return const SizedBox(height: PSpacing.md);
                            }
                            cursor += 1;
                            if (index == cursor) {
                              return Text(
                                'Addresses'.tr,
                                style: PTypography.labelMedium(),
                              );
                            }
                            cursor += 1;
                            if (index == cursor) {
                              return const SizedBox(height: PSpacing.xs);
                            }
                            cursor += 1;
                            final addressIndex = index - cursor;
                            if (addressIndex >= 0 &&
                                addressIndex < _addresses.length) {
                              final address = _addresses[addressIndex];
                              final name =
                                  address.label ?? _truncate(address.address);
                              final balance = _formatArrr(address.spendable);
                              final selected = pendingIds.contains(
                                address.addressId,
                              );
                              return _buildMultiSweepOption(
                                title: name,
                                subtitle:
                                    '$balance - ${_truncate(address.address)}',
                                selected: selected,
                                onTap: () => toggleAddress(address),
                              );
                            }
                          }

                          return const SizedBox.shrink();
                        },
                      ),
                    ),
                    const SizedBox(height: PSpacing.md),
                    PButton(
                      onPressed: () {
                        commitSelection();
                        Navigator.of(context).pop();
                      },
                      variant: PButtonVariant.primary,
                      child: Text('Done'.tr),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildSweepSourceSelector() {
    if (_addresses.isEmpty) {
      return Text(
        'No addresses available for this key.'.tr,
        style: PTypography.bodySmall(color: AppColors.textSecondary),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Sweep from'.tr, style: PTypography.labelMedium()),
        SizedBox(height: PSpacing.xs),
        PCard(
          onTap: _controlsBusy ? null : _openSweepSourceSelector,
          backgroundColor: AppColors.surfaceElevated,
          child: Padding(
            padding: EdgeInsets.all(PSpacing.md),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(_sweepFromLabel, style: PTypography.bodyMedium()),
                      SizedBox(height: 2),
                      Text(
                        'Tap to choose addresses'.tr,
                        style: PTypography.bodySmall(
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                PIcon(Icons.expand_more, color: AppColors.textSecondary),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSweepOption({
    required String title,
    required String subtitle,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return PCard(
      onTap: onTap,
      backgroundColor: selected
          ? AppColors.selectedBackground
          : AppColors.backgroundSurface,
      child: Padding(
        padding: EdgeInsets.all(PSpacing.md),
        child: Row(
          children: [
            PIcon(
              selected
                  ? Icons.check_circle
                  : Icons.account_balance_wallet_outlined,
              color: selected
                  ? AppColors.accentPrimary
                  : AppColors.textSecondary,
              size: 20,
            ),
            SizedBox(width: PSpacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: PTypography.bodyMedium()),
                  SizedBox(height: 2),
                  Text(
                    subtitle,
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
    );
  }

  Widget _buildMultiSweepOption({
    required String title,
    required String subtitle,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return PCard(
      onTap: onTap,
      backgroundColor: selected
          ? AppColors.selectedBackground
          : AppColors.backgroundSurface,
      child: Padding(
        padding: EdgeInsets.all(PSpacing.md),
        child: Row(
          children: [
            PIcon(
              selected ? Icons.check_box : Icons.check_box_outline_blank,
              color: selected
                  ? AppColors.accentPrimary
                  : AppColors.textSecondary,
              size: 20,
            ),
            SizedBox(width: PSpacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: PTypography.bodyMedium()),
                  SizedBox(height: 2),
                  Text(
                    subtitle,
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
    );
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
    if (address.length <= 18) return address;
    return '${address.substring(0, 10)}...${address.substring(address.length - 6)}';
  }
}
