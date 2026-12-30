/// Send screen - Send-to-Many ARRR with per-output memos
library;

import 'dart:async';
import 'dart:ui' as ui;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:zxing2/qrcode.dart';

import '../../ui/atoms/p_icon.dart';
import '../../design/deep_space_theme.dart';
import '../../design/tokens/spacing.dart';
import '../../design/tokens/typography.dart';
import '../../ui/atoms/p_button.dart';
import '../../ui/atoms/p_input.dart';
import '../../ui/atoms/p_text_button.dart';
import '../../ui/molecules/p_card.dart';
import '../../ui/molecules/p_bottom_sheet.dart';
import '../../ui/molecules/p_help.dart';
import '../../ui/organisms/primary_action_dock.dart';
import '../../ui/molecules/p_dialog.dart';
import '../../ui/molecules/wallet_switcher.dart';
import '../../ui/molecules/watch_only_banner.dart';
import '../../ui/organisms/p_app_bar.dart';
import '../../ui/organisms/p_scaffold.dart';
import '../../ui/organisms/p_page_body.dart';
import '../../ui/organisms/qr_scanner_screen.dart';
import '../../core/ffi/ffi_bridge.dart';
import '../../core/ffi/generated/models.dart' hide AddressBookEntryFfi;
import '../../core/providers/wallet_providers.dart';
import '../../core/providers/price_providers.dart';
import '../../core/errors/transaction_errors.dart';
import '../../core/security/transaction_authorization.dart';
import '../settings/providers/preferences_providers.dart';
import '../address_book/address_book_screen.dart';
import '../address_book/models/address_entry.dart';
import '../../core/i18n/arb_text_localizer.dart';
import 'send_draft.dart';
import 'send_fee.dart';
import 'send_amount.dart';
import 'send_fee_selector.dart';
import 'widgets/send_error_banner.dart';

/// Maximum memo length in bytes
const int kMaxMemoBytes = 512;

/// Maximum recipients per transaction
const int kMaxRecipients = 50;

const Duration _spendSourceLoadTimeout = Duration(seconds: 8);

class PiratePaymentRequest {
  final String address;
  final String? amount;
  final String? memo;

  const PiratePaymentRequest({required this.address, this.amount, this.memo});
}

PiratePaymentRequest? _parsePiratePaymentRequest(String input) {
  final raw = input.trim();
  if (raw.isEmpty) return null;
  final lower = raw.toLowerCase();
  if (!lower.startsWith('pirate:')) return null;

  var normalized = raw;
  if (lower.startsWith('pirate://')) {
    normalized = 'pirate:${raw.substring('pirate://'.length)}';
  }

  final schemeIndex = normalized.indexOf(':');
  final payload = normalized.substring(schemeIndex + 1);
  if (payload.isEmpty) return null;

  final parts = payload.split('?');
  var address = parts.first;
  if (address.endsWith('/')) {
    address = address.substring(0, address.length - 1);
  }
  if (address.isEmpty) return null;

  String? amount;
  String? memo;
  if (parts.length > 1) {
    final query = parts.sublist(1).join('?');
    if (query.isNotEmpty) {
      try {
        final params = Uri.splitQueryString(query);
        amount = _sanitizeRequestAmount(params['amount']);
        memo = params['memo'];
        if ((memo == null || memo.isEmpty) && params['message'] != null) {
          memo = params['message'];
        }
      } catch (_) {
        // Ignore malformed query strings.
      }
    }
  }

  return PiratePaymentRequest(address: address, amount: amount, memo: memo);
}

String? _sanitizeRequestAmount(String? value) {
  if (value == null) return null;
  final trimmed = value.trim();
  if (trimmed.isEmpty) return null;
  final normalized = trimmed.replaceAll(',', '');
  if (!RegExp(r'^\d+(\.\d{0,8})?$').hasMatch(normalized)) return null;
  return normalized;
}

class _RecipientSuggestion {
  const _RecipientSuggestion({
    required this.address,
    required this.isRecent,
    this.label,
  });

  final String address;
  final bool isRecent;
  final String? label;

  String get normalizedAddress => address.toLowerCase();
  String get normalizedLabel => (label ?? '').toLowerCase();
}

/// Output entry for send-to-many
class OutputEntry {
  String address;
  String amount;
  String memo;
  bool isValid;
  String? error;
  final TextEditingController addressController;
  final TextEditingController amountController;
  final TextEditingController memoController;

  OutputEntry()
    : address = '',
      amount = '',
      memo = '',
      isValid = false,
      error = null,
      addressController = TextEditingController(),
      amountController = TextEditingController(),
      memoController = TextEditingController();

  /// Get amount in arrrtoshis
  int get arrrtoshis {
    final value = double.tryParse(amount) ?? 0;
    return (value * 100000000).round();
  }

  /// Get memo byte length
  int get memoByteLength => memo.codeUnits.length;

  /// Check if memo is near limit
  bool get isMemoNearLimit => memoByteLength > 400;

  /// Sync from controllers
  void syncFromControllers() {
    address = addressController.text;
    amount = amountController.text;
    memo = memoController.text;
  }

  /// Dispose controllers
  void dispose() {
    addressController.dispose();
    amountController.dispose();
    memoController.dispose();
  }
}

class _KeySpendSources {
  const _KeySpendSources({
    required this.keyId,
    required this.balances,
    required this.externalAddresses,
  });

  final int keyId;
  final List<AddressBalanceInfo> balances;
  final Set<String> externalAddresses;
}

/// Send flow steps
enum SendStep {
  recipients, // Multi-output recipient list
  review,
  sending,
  complete,
  error,
}

enum _SendHeaderAction { addRecipient, resetForm }

/// Send screen with multi-output support
class SendScreen extends ConsumerStatefulWidget {
  const SendScreen({super.key, this.initialAddress, this.resumeDraft = false});

  final String? initialAddress;
  final bool resumeDraft;

  @override
  ConsumerState<SendScreen> createState() => _SendScreenState();
}

class _SendScreenState extends ConsumerState<SendScreen> {
  SendStep _currentStep = SendStep.recipients;

  // Multiple outputs for send-to-many
  final _sendFormKey = GlobalKey<FormState>();
  final List<OutputEntry> _outputs = [OutputEntry()];
  bool _isApplyingPaymentRequest = false;

  // Fee information
  SendFeeState _feeState = const SendFeeState();
  double _totalAmount = 0;
  bool _isValidating = false;
  bool _isSending = false;
  bool _isAuthorizing = false;
  bool _showFiatAmounts = false;
  ArrrPriceQuote? _lastKnownQuote;
  bool _isApplyingFiatFallback = false;
  String? _errorMessage;
  WalletId? _conflictWallet;
  bool _showActivity = false;
  String? _txId;
  PendingTx? _pendingTx;

  // Sending progress stages
  String _sendingStage = 'Building transaction...'.tr;

  // Watch-only check
  bool _isWatchOnly = false;
  BigInt? _cachedSpendable;

  WalletId? _walletId;
  WalletId? _resumedWalletId;
  SendDraftSource? _draftSpendSource;
  Future<void>? _spendSourcesLoadInFlight;
  List<KeyGroupInfo> _spendableKeys = [];
  List<KeyGroupInfo> _selectableKeys = [];
  List<AddressBalanceInfo> _addressBalances = [];
  Map<int, Set<String>> _externalAddressesByKey = const {};
  List<_RecipientSuggestion> _recipientSuggestions = const [];
  KeyGroupInfo? _selectedKey;
  List<AddressBalanceInfo> _selectedAddresses = [];
  List<int>? _pendingKeyIds;
  List<int>? _pendingAddressIds;
  bool _autoConsolidationPromptShown = false;
  bool _showInternalChangeAddresses = false;

  double get _calculatedFee => _feeState.selectedFeeArrr;
  int get _selectedFeeArrrtoshis => _feeState.selectedFeeArrrtoshis;
  FeePreset get _feePreset => _feeState.preset;

  @override
  void initState() {
    super.initState();
    final initialAddress = widget.initialAddress?.trim();
    if (initialAddress != null && initialAddress.isNotEmpty) {
      _outputs.first.addressController.text = initialAddress;
      _outputs.first.address = initialAddress;
    }
    if (widget.resumeDraft &&
        ref.read(appUnlockedProvider) &&
        !ref.read(decoyModeProvider)) {
      final draft = ref.read(sendDraftStoreProvider).take();
      final activeWallet = ref.read(activeWalletProvider);
      if (draft != null &&
          (activeWallet == null || activeWallet == draft.walletId)) {
        _restoreDraft(draft);
        final draftWalletId = draft.walletId;
        ref.listenManual(activeWalletProvider, (_, walletId) {
          if (walletId != null &&
              walletId != draftWalletId &&
              ref.read(appUnlockedProvider)) {
            context.go('/home');
          }
        });
      }
    }
    ref.listenManual(appUnlockedProvider, (wasUnlocked, unlocked) {
      if (wasUnlocked == true && !unlocked) _saveInterruptedDraft();
    });
    _checkWatchOnlyStatus();
    _updateFeePreview();
    _loadFeeInfo();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final walletId = ref.read(activeWalletProvider) ?? _resumedWalletId;
    if (_walletId != walletId) {
      _walletId = walletId;
      _autoConsolidationPromptShown = false;
      _loadSpendSources();
      _loadRecipientSuggestions();
    }
  }

  void _saveInterruptedDraft() {
    final activeRoute = ModalRoute.of(context);
    if (ref.read(decoyModeProvider) ||
        activeRoute?.isActive != true ||
        (_currentStep != SendStep.recipients &&
            _currentStep != SendStep.review)) {
      return;
    }
    final activeWallet = ref.read(activeWalletProvider);
    final walletId = _walletId ?? activeWallet;
    if (walletId == null ||
        (activeWallet != null && activeWallet != walletId)) {
      return;
    }

    final recipients = _outputs.map(
      (output) => (
        address: output.addressController.text,
        amount: output.amountController.text,
        memo: output.memoController.text,
      ),
    );
    if (recipients.every(
      (entry) =>
          entry.address.isEmpty && entry.amount.isEmpty && entry.memo.isEmpty,
    )) {
      return;
    }
    final fiatQuote = _showFiatAmounts ? _currentQuoteForInput() : null;
    if (_showFiatAmounts && fiatQuote == null) return;
    final source = _draftSpendSource ?? _selectedSpendSource;
    ref.read(sendDraftStoreProvider).pending = SendDraft(
      walletId: walletId,
      recipients: recipients,
      fee: SendFeeSelection(
        preset: _feePreset,
        feeArrrtoshis: _selectedFeeArrrtoshis,
        customFeeArrrtoshis: _feeState.customFeeArrrtoshis,
      ),
      fiatQuote: fiatQuote,
      source: source,
    );
  }

  SendDraftSource? get _selectedSpendSource {
    if (_selectedKey == null && _selectedAddresses.isEmpty) return null;
    return (
      keyId: _selectedKey?.id,
      addressIds: Set.unmodifiable(
        _selectedAddresses.map((address) => address.addressId),
      ),
    );
  }

  void _restoreDraft(SendDraft draft) {
    _resumedWalletId = draft.walletId;
    _outputs.first.dispose();
    _outputs
      ..clear()
      ..addAll(
        draft.recipients.map(
          (entry) => OutputEntry()
            ..addressController.text = entry.address
            ..amountController.text = entry.amount
            ..memoController.text = entry.memo
            ..syncFromControllers(),
        ),
      );
    _feeState = _feeState.applySelection(draft.fee);
    _draftSpendSource = draft.source;
    if (draft.fiatQuote case final quote?) {
      final currency = ref.read(currencyPreferenceProvider);
      if (currency == quote.currency) {
        _lastKnownQuote = quote;
        _showFiatAmounts = true;
      } else {
        _convertAmountInputs(
          fromFiat: true,
          toFiat: false,
          currency: currency,
          quote: quote,
        );
      }
    }
  }

  @override
  void dispose() {
    for (final output in _outputs) {
      output.dispose();
    }
    super.dispose();
  }

  /// Check if current wallet is watch-only
  Future<void> _checkWatchOnlyStatus() async {
    final walletId = ref.read(activeWalletProvider) ?? _resumedWalletId;
    if (walletId == null) return;

    try {
      final capabilities = await FfiBridge.getWatchOnlyCapabilities(walletId);
      if (!mounted) return;
      setState(() {
        _isWatchOnly = capabilities.isWatchOnly;
      });
    } catch (_) {
      // Ignore errors
    }
  }

  Future<void> _loadFeeInfo() async {
    try {
      final info = await FfiBridge.getFeeInfo();
      if (!mounted) return;
      final minFee = info.minFee.toInt();
      final maxFee = info.maxFee.toInt();
      final baseFee = info.defaultFee.toInt();

      setState(() {
        _feeState = _feeState.withFeeInfo(
          defaultFeeArrrtoshis: baseFee,
          baseMinFeeArrrtoshis: baseFee,
          minFeeArrrtoshis: minFee,
          maxFeeArrrtoshis: maxFee,
        );
        _updateFeePreview();
      });
    } catch (_) {
      // Ignore fee info errors.
    }
  }

  Future<void> _loadSpendSources() async {
    final existingLoad = _spendSourcesLoadInFlight;
    if (existingLoad != null) {
      return existingLoad;
    }

    final loadFuture = _loadSpendSourcesInner();
    _spendSourcesLoadInFlight = loadFuture;
    try {
      await loadFuture;
    } finally {
      if (identical(_spendSourcesLoadInFlight, loadFuture)) {
        _spendSourcesLoadInFlight = null;
      }
    }
  }

  Future<void> _loadSpendSourcesInner() async {
    final walletId = _walletId;
    if (walletId == null) return;
    try {
      final keys = await FfiBridge.listKeyGroups(walletId)
          .timeout(_spendSourceLoadTimeout);
      final spendableKeys = keys.where((k) => k.spendable).toList();
      final spendSourceChunks = await Future.wait(
        spendableKeys.map((key) async {
          try {
            final balances = await FfiBridge.listAddressBalances(
              walletId,
              keyId: key.id,
            ).timeout(_spendSourceLoadTimeout);
            Set<String> externalAddresses = <String>{};
            try {
              final keyAddresses = await FfiBridge.listAddressesForKey(
                walletId,
                key.id,
              ).timeout(_spendSourceLoadTimeout);
              externalAddresses = keyAddresses
                  .map((addr) => addr.address)
                  .toSet();
            } catch (_) {
              // Keep spend-source loading resilient; we can still spend if this lookup fails.
            }
            return _KeySpendSources(
              keyId: key.id,
              balances: balances,
              externalAddresses: externalAddresses,
            );
          } catch (_) {
            // Never fail the whole selector because one key source is slow or unavailable.
            return _KeySpendSources(
              keyId: key.id,
              balances: const [],
              externalAddresses: const <String>{},
            );
          }
        }),
      );

      final externalAddressesByKey = <int, Set<String>>{
        for (final chunk in spendSourceChunks)
          chunk.keyId: chunk.externalAddresses,
      };
      final addressBalances = spendSourceChunks.expand(
        (chunk) => chunk.balances,
      );
      final spendableKeyIds = spendableKeys.map((k) => k.id).toSet();
      final filteredAddresses =
          addressBalances
              .where(
                (addr) =>
                    addr.keyId != null && spendableKeyIds.contains(addr.keyId),
              )
              .toList()
            ..sort((a, b) => b.spendable.compareTo(a.spendable));

      final spendableByKey = <int, BigInt>{};
      for (final address in filteredAddresses) {
        final keyId = address.keyId;
        if (keyId == null) continue;
        spendableByKey[keyId] =
            (spendableByKey[keyId] ?? BigInt.zero) + address.spendable;
      }
      spendableKeys.sort(
        (a, b) => (spendableByKey[b.id] ?? BigInt.zero).compareTo(
          spendableByKey[a.id] ?? BigInt.zero,
        ),
      );
      final selectableKeys = spendableKeys.toList();

      if (!mounted || _walletId != walletId) return;
      setState(() {
        _spendableKeys = spendableKeys;
        _selectableKeys = selectableKeys;
        _addressBalances = filteredAddresses;
        _externalAddressesByKey = externalAddressesByKey;
        if (_draftSpendSource case final source?) {
          _selectedKey = selectableKeys
              .where((key) => key.id == source.keyId)
              .firstOrNull;
          _selectedAddresses = filteredAddresses
              .where((address) => source.addressIds.contains(address.addressId))
              .toList();
        }
      });

      if (_selectedKey != null &&
          !_selectableKeys.any((key) => key.id == _selectedKey!.id)) {
        _selectedKey = null;
      }
      if (_selectedAddresses.isNotEmpty) {
        final selectedIds = _selectedAddresses
            .map((addr) => addr.addressId)
            .toSet();
        _selectedAddresses = _addressBalances
            .where((addr) => selectedIds.contains(addr.addressId))
            .toList();
      }
    } catch (_) {
      // Ignore spend source load errors
    }
    await _maybeShowAutoConsolidationPrompt();
  }

  Future<void> _loadRecipientSuggestions() async {
    final walletId = _walletId;
    if (walletId == null) return;

    List<AddressBookEntryFfi> recent = const [];
    List<AddressBookEntryFfi> addressBook = const [];

    try {
      recent = await AddressBookEntryFfi.getRecentlyUsedAddresses(walletId, 24);
    } catch (_) {
      // Ignore recent lookup failures.
    }

    try {
      addressBook = await AddressBookEntryFfi.listAddressBook(walletId);
    } catch (_) {
      // Ignore address book lookup failures.
    }

    final merged = <String, _RecipientSuggestion>{};

    void addEntry(AddressBookEntryFfi entry, {required bool isRecent}) {
      final address = entry.address.trim();
      if (address.isEmpty) return;

      final normalizedLabel = entry.label.trim();
      final existing = merged[address];
      if (existing == null) {
        merged[address] = _RecipientSuggestion(
          address: address,
          isRecent: isRecent,
          label: normalizedLabel.isEmpty ? null : normalizedLabel,
        );
        return;
      }

      merged[address] = _RecipientSuggestion(
        address: address,
        isRecent: existing.isRecent || isRecent,
        label:
            (existing.label == null || existing.label!.isEmpty) &&
                normalizedLabel.isNotEmpty
            ? normalizedLabel
            : existing.label,
      );
    }

    for (final entry in recent) {
      addEntry(entry, isRecent: true);
    }
    for (final entry in addressBook) {
      addEntry(entry, isRecent: false);
    }

    final suggestions = merged.values.toList()
      ..sort((a, b) {
        final byRecent = (b.isRecent ? 1 : 0).compareTo(a.isRecent ? 1 : 0);
        if (byRecent != 0) return byRecent;
        final aLabel = (a.label ?? '').toLowerCase();
        final bLabel = (b.label ?? '').toLowerCase();
        final byLabel = aLabel.compareTo(bLabel);
        if (byLabel != 0) return byLabel;
        return a.normalizedAddress.compareTo(b.normalizedAddress);
      });

    if (!mounted) return;
    setState(() {
      _recipientSuggestions = suggestions;
    });
  }

  Future<void> _maybeShowAutoConsolidationPrompt() async {
    if (_resumedWalletId != null ||
        _autoConsolidationPromptShown ||
        _isWatchOnly) {
      return;
    }
    final walletId = _walletId;
    if (walletId == null || _spendableKeys.isEmpty) return;

    try {
      final enabled = await FfiBridge.getAutoConsolidationEnabled(walletId);
      if (enabled) return;
      final threshold = await FfiBridge.getAutoConsolidationThreshold();
      final candidateCount = await FfiBridge.getAutoConsolidationCandidateCount(
        walletId,
      );
      if (candidateCount < threshold) return;
      if (!mounted) return;

      _autoConsolidationPromptShown = true;
      final enable = await PDialog.show<bool>(
        context: context,
        title: 'Enable auto consolidation?'.tr,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'You have {count} untagged notes. Auto consolidation can combine them during sends to keep the wallet fast.'
                  .trArgs({'count': candidateCount}),
              style: AppTypography.body,
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              'Only unlabeled and untagged addresses are included.'.tr,
              style: AppTypography.bodySmall.copyWith(
                color: AppColors.textSecondary,
              ),
            ),
          ],
        ),
        actions: [
          PDialogAction(
            label: 'Not now'.tr,
            variant: PButtonVariant.outline,
            result: false,
          ),
          PDialogAction(
            label: 'Enable'.tr,
            variant: PButtonVariant.primary,
            result: true,
          ),
        ],
      );

      if ((enable ?? false) && mounted) {
        await FfiBridge.setAutoConsolidationEnabled(walletId, true);
        ref.invalidate(autoConsolidationEnabledProvider);
      }
    } catch (_) {
      // Ignore prompt errors.
    }
  }

  /// Get available balance from provider
  BigInt get _availableBalanceAtomic {
    final balanceAsync = ref.watch(balanceStreamProvider);
    return balanceAsync.when(
      data: (balance) {
        if (balance?.spendable == null) return BigInt.zero;
        final spendable = balance!.spendable;
        _cachedSpendable = spendable;
        return spendable;
      },
      loading: () => _cachedSpendable ?? BigInt.zero,
      error: (_, _) => _cachedSpendable ?? BigInt.zero,
    );
  }

  BigInt get _availableBalanceAtomicForSelection {
    final overall = _availableBalanceAtomic;
    if (_selectedAddresses.isNotEmpty) {
      return _selectedAddressSpendable();
    }
    if (_selectedKey != null) {
      return _spendableForKey(_selectedKey!.id);
    }
    return overall;
  }

  String? _maxArrrAmountInput(int index, BigInt available) {
    var remaining = available - BigInt.from(_selectedFeeArrrtoshis);
    for (var i = 0; i < _outputs.length; i++) {
      if (i == index) continue;
      final raw = _outputs[i].amountController.text.trim();
      if (raw.isEmpty) continue;
      final amount = parseArrrAmount(raw);
      if (amount == null) return null;
      remaining -= amount;
    }
    if (remaining <= BigInt.zero) return null;
    return formatArrrAmount(
      remaining,
      groupThousands: false,
      includeTicker: false,
    );
  }

  BigInt _spendableForKey(int keyId) {
    var total = BigInt.zero;
    for (final addr in _addressBalances) {
      if (addr.keyId == keyId) {
        total += addr.spendable;
      }
    }
    return total;
  }

  BigInt _pendingForKey(int keyId) {
    var total = BigInt.zero;
    for (final addr in _addressBalances) {
      if (addr.keyId == keyId) {
        total += addr.pending;
      }
    }
    return total;
  }

  BigInt _internalSpendableForKey(int keyId) {
    var total = BigInt.zero;
    for (final addr in _addressBalances) {
      if (addr.keyId == keyId && _isInternalAddress(addr)) {
        total += addr.spendable;
      }
    }
    return total;
  }

  BigInt _internalPendingForKey(int keyId) {
    var total = BigInt.zero;
    for (final addr in _addressBalances) {
      if (addr.keyId == keyId && _isInternalAddress(addr)) {
        total += addr.pending;
      }
    }
    return total;
  }

  bool _isInternalAddress(AddressBalanceInfo address) {
    final keyId = address.keyId;
    if (keyId == null) return false;
    final externalAddresses = _externalAddressesByKey[keyId];
    if (externalAddresses == null || externalAddresses.isEmpty) {
      return false;
    }
    return !externalAddresses.contains(address.address);
  }

  String _keyLabelForAddress(AddressBalanceInfo address) {
    final keyId = address.keyId;
    if (keyId == null) return 'Unknown key group'.tr;
    for (final key in _spendableKeys) {
      if (key.id == keyId) {
        return _displayKeyLabel(key);
      }
    }
    return 'Key group $keyId';
  }

  String get _spendFromLabel {
    if (_hasUnresolvedDraftSource) return 'Unavailable'.tr;
    if (_selectedAddresses.isNotEmpty) {
      final count = _selectedAddresses.length;
      final internalCount = _selectedAddresses.where(_isInternalAddress).length;
      final balance = _formatArrr(_selectedAddressSpendable());
      if (internalCount > 0) {
        return 'Addresses ($count, $internalCount change) - $balance';
      }
      return 'Addresses ($count) - $balance';
    }
    if (_selectedKey != null) {
      final label = _displayKeyLabel(_selectedKey!);
      final balance = _formatArrr(_spendableForKey(_selectedKey!.id));
      return '$label - $balance';
    }
    return 'Auto (all keys)'.tr;
  }

  bool get _hasUnresolvedDraftSource {
    final source = _draftSpendSource;
    if (source == null) return false;
    if (source.keyId != null) return _selectedKey?.id != source.keyId;
    return _selectedAddresses.length != source.addressIds.length;
  }

  Future<void> _openSpendFromSelector() async {
    if (!mounted) return;

    final loadFuture = _loadSpendSources();

    final sourceUnavailable = _hasUnresolvedDraftSource;
    KeyGroupInfo? pendingKey = sourceUnavailable ? null : _selectedKey;
    final pendingAddressIds = {
      if (!sourceUnavailable)
        for (final address in _selectedAddresses) address.addressId,
    };

    await PBottomSheet.showAdaptive<void>(
      context: context,
      backgroundColor: AppColors.backgroundBase,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            final screenWidth = MediaQuery.of(context).size.width;
            final gutter = PSpacing.responsiveGutter(screenWidth);
            void commitSelection() {
              final selectedAddresses = _addressBalances
                  .where((addr) => pendingAddressIds.contains(addr.addressId))
                  .toList();
              if (sourceUnavailable &&
                  pendingKey == null &&
                  selectedAddresses.isEmpty) {
                return;
              }
              setState(() {
                _draftSpendSource = null;
                _selectedKey = pendingKey;
                _selectedAddresses = selectedAddresses;
                _pendingTx = null;
                _pendingKeyIds = null;
                _pendingAddressIds = null;
              });
              Navigator.of(context).pop();
            }

            void toggleAddress(AddressBalanceInfo address) {
              setModalState(() {
                pendingKey = null;
                final id = address.addressId;
                if (!pendingAddressIds.remove(id)) {
                  pendingAddressIds.add(id);
                }
              });
            }

            void selectAuto() {
              setState(() {
                _draftSpendSource = null;
                _selectedKey = null;
                _selectedAddresses = [];
                _pendingTx = null;
                _pendingKeyIds = null;
                _pendingAddressIds = null;
              });
              Navigator.of(context).pop();
            }

            void selectKey(KeyGroupInfo key) {
              setState(() {
                _draftSpendSource = null;
                _selectedKey = key;
                _selectedAddresses = [];
                _pendingTx = null;
                _pendingKeyIds = null;
                _pendingAddressIds = null;
              });
              Navigator.of(context).pop();
            }

            return SafeArea(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  gutter,
                  AppSpacing.lg,
                  gutter,
                  AppSpacing.lg,
                ),
                child: FutureBuilder<void>(
                  future: loadFuture,
                  builder: (context, snapshot) {
                    final isRefreshing =
                        snapshot.connectionState == ConnectionState.waiting;
                    final showLoading =
                        isRefreshing &&
                        _spendableKeys.isEmpty &&
                        _addressBalances.isEmpty;

                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Spend from'.tr, style: AppTypography.h4),
                        const SizedBox(height: AppSpacing.md),
                        if (isRefreshing)
                          Semantics(
                            label: 'Refreshing spend sources'.tr,
                            value: 'In progress'.tr,
                            child: const LinearProgressIndicator(minHeight: 2),
                          ),
                        if (isRefreshing) const SizedBox(height: AppSpacing.md),
                        if (showLoading)
                          Padding(
                            padding: EdgeInsets.symmetric(
                              vertical: AppSpacing.lg,
                            ),
                            child: Center(
                              child: Semantics(
                                label:
                                    'Loading spendable keys and addresses'.tr,
                                value: 'In progress'.tr,
                                child: const CircularProgressIndicator(),
                              ),
                            ),
                          )
                        else
                          Builder(
                            builder: (context) {
                              final visibleAddresses =
                                  _showInternalChangeAddresses
                                  ? _addressBalances
                                  : _addressBalances
                                        .where(
                                          (address) =>
                                              !_isInternalAddress(address),
                                        )
                                        .toList();
                              final visibleAddressIds = visibleAddresses
                                  .map((address) => address.addressId)
                                  .toSet();
                              if (!_showInternalChangeAddresses) {
                                pendingAddressIds.removeWhere(
                                  (id) => !visibleAddressIds.contains(id),
                                );
                              }

                              final selectorItems = <Widget>[
                                _buildSpendOption(
                                  context,
                                  title: 'Auto (all keys)'.tr,
                                  subtitle: 'Let the wallet choose notes automatically.'
                                      .tr,
                                  selected:
                                      !sourceUnavailable &&
                                      pendingKey == null &&
                                      pendingAddressIds.isEmpty,
                                  onTap: selectAuto,
                                ),
                              ];

                              if (_selectableKeys.isNotEmpty) {
                                selectorItems.addAll([
                                  const SizedBox(height: AppSpacing.md),
                                  Text(
                                    'Keys'.tr,
                                    style: AppTypography.labelMedium,
                                  ),
                                  const SizedBox(height: AppSpacing.xs),
                                ]);
                                for (final key in _selectableKeys) {
                                  final spendable = _spendableForKey(key.id);
                                  final pending = _pendingForKey(key.id);
                                  final balance = _formatArrr(spendable);
                                  final pendingSuffix = pending > BigInt.zero
                                      ? ' • Pending {amount}'.trArgs({
                                          'amount': _formatArrr(pending),
                                        })
                                      : '';

                                  final changeSpendable =
                                      _internalSpendableForKey(key.id);
                                  final changePending = _internalPendingForKey(
                                    key.id,
                                  );
                                  String changeSuffix = '';
                                  if (changeSpendable > BigInt.zero &&
                                      changePending > BigInt.zero) {
                                    changeSuffix = ' • Change {spendable} (+{pending} pending)'
                                        .trArgs({
                                          'spendable': _formatArrr(
                                            changeSpendable,
                                          ),
                                          'pending': _formatArrr(changePending),
                                        });
                                  } else if (changeSpendable > BigInt.zero) {
                                    changeSuffix = ' • Change {amount}'.trArgs({
                                      'amount': _formatArrr(changeSpendable),
                                    });
                                  } else if (changePending > BigInt.zero) {
                                    changeSuffix = ' • Change pending {amount}'
                                        .trArgs({
                                          'amount': _formatArrr(changePending),
                                        });
                                  }
                                  selectorItems.add(
                                    _buildSpendOption(
                                      context,
                                      title: _displayKeyLabel(key),
                                      subtitle:
                                          'Spendable {balance}{pending}{change}'
                                              .trArgs({
                                                'balance': balance,
                                                'pending': pendingSuffix,
                                                'change': changeSuffix,
                                              }),
                                      selected:
                                          pendingKey?.id == key.id &&
                                          pendingAddressIds.isEmpty,
                                      onTap: () => selectKey(key),
                                    ),
                                  );
                                }
                              }

                              if (_addressBalances.isNotEmpty) {
                                selectorItems.addAll([
                                  const SizedBox(height: AppSpacing.md),
                                  Text(
                                    'Addresses'.tr,
                                    style: AppTypography.labelMedium,
                                  ),
                                  SwitchListTile.adaptive(
                                    contentPadding: EdgeInsets.zero,
                                    title: Text(
                                      'Show change (advanced)'.tr,
                                      style: AppTypography.bodySmall.copyWith(
                                        color: AppColors.textSecondary,
                                      ),
                                    ),
                                    value: _showInternalChangeAddresses,
                                    onChanged: (value) {
                                      setState(() {
                                        _showInternalChangeAddresses = value;
                                      });
                                      setModalState(() {});
                                    },
                                  ),
                                  const SizedBox(height: AppSpacing.xs),
                                ]);

                                for (final address in visibleAddresses) {
                                  final isInternal = _isInternalAddress(
                                    address,
                                  );
                                  final explicitLabel = address.label?.trim();
                                  final keyLabel = _keyLabelForAddress(address);
                                  final name =
                                      explicitLabel != null &&
                                          explicitLabel.isNotEmpty
                                      ? explicitLabel
                                      : isInternal
                                      ? 'Change {address}'.trArgs({
                                          'address': _truncateAddress(
                                            address.address,
                                          ),
                                        })
                                      : _truncateAddress(address.address);
                                  final balance = _formatArrr(
                                    address.spendable,
                                  );
                                  final pending = address.pending;
                                  final pendingSuffix = pending > BigInt.zero
                                      ? ' • Pending {amount}'.trArgs({
                                          'amount': _formatArrr(pending),
                                        })
                                      : '';
                                  final kind = isInternal
                                      ? 'Internal change'.tr
                                      : 'Receive'.tr;
                                  final selected = pendingAddressIds.contains(
                                    address.addressId,
                                  );
                                  selectorItems.add(
                                    _buildMultiSpendOption(
                                      context,
                                      title: name,
                                      titleTooltip: address.address,
                                      subtitle: 'Spendable {balance}{pending} - {kind} • {keyLabel} • {address}'
                                          .trArgs({
                                            'balance': balance,
                                            'pending': pendingSuffix,
                                            'kind': kind,
                                            'keyLabel': keyLabel,
                                            'address': _truncateAddress(
                                              address.address,
                                            ),
                                          }),
                                      selected: selected,
                                      onTap: () => toggleAddress(address),
                                    ),
                                  );
                                }
                              }

                              return Flexible(
                                child: ListView(children: selectorItems),
                              );
                            },
                          ),
                        const SizedBox(height: AppSpacing.md),
                        PButton(
                          onPressed:
                              sourceUnavailable &&
                                  pendingKey == null &&
                                  pendingAddressIds.isEmpty
                              ? null
                              : commitSelection,
                          variant: PButtonVariant.primary,
                          child: Text('Done'.tr),
                        ),
                      ],
                    );
                  },
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _openFeeSelector() async {
    final selection = await showSendFeeSelectorSheet(
      context: context,
      feeState: _feeState,
    );
    if (selection == null || !mounted) {
      return;
    }

    setState(() {
      _feeState = _feeState.applySelection(selection);
      _pendingTx = null;
      _pendingKeyIds = null;
      _pendingAddressIds = null;
      _updateFeePreview();
    });
  }

  Widget _buildSpendOption(
    BuildContext context, {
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
        padding: const EdgeInsets.all(AppSpacing.md),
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
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: AppTypography.bodyMedium),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: AppTypography.bodySmall.copyWith(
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

  Widget _buildMultiSpendOption(
    BuildContext context, {
    required String title,
    String? titleTooltip,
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
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Row(
          children: [
            PIcon(
              selected ? Icons.check_box : Icons.check_box_outline_blank,
              color: selected
                  ? AppColors.accentPrimary
                  : AppColors.textSecondary,
              size: 20,
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Tooltip(
                    message: titleTooltip ?? title,
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.bodyMedium,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: AppTypography.bodySmall.copyWith(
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

  String _formatArrr(BigInt value) {
    final amount = value.toDouble() / 100000000.0;
    return '${amount.toStringAsFixed(8)} ARRR';
  }

  double _toArrr(BigInt value) {
    return value.toDouble() / 100000000.0;
  }

  String _formatDisplayAmount({
    required double arrrAmount,
    required CurrencyPreference currency,
    required ArrrPriceQuote? quote,
    required bool showFiat,
  }) {
    if (showFiat && quote != null && quote.pricePerArrr > 0) {
      return ArrrPriceFormatter.formatCurrency(
        currency,
        arrrAmount * quote.pricePerArrr,
      );
    }
    return ArrrPriceFormatter.formatArrr(arrrAmount);
  }

  ArrrPriceQuote? _currentQuoteForInput() {
    final live = ref.read(arrrPriceQuoteProvider).asData?.value;
    return live ?? _lastKnownQuote;
  }

  double _parseInputAmountToArrr(String raw) {
    final normalized = raw.trim();
    if (normalized.isEmpty) return 0.0;
    final parsed = double.tryParse(normalized);
    if (parsed == null || parsed.isNaN || parsed.isInfinite || parsed <= 0) {
      return 0.0;
    }

    if (!_showFiatAmounts) {
      return parsed;
    }

    final quote = _currentQuoteForInput();
    if (quote == null || quote.pricePerArrr <= 0) {
      return 0.0;
    }
    return parsed / quote.pricePerArrr;
  }

  String _formatInputAmountFromArrr({
    required double arrrAmount,
    required CurrencyPreference currency,
    required ArrrPriceQuote? quote,
    required bool asFiat,
  }) {
    if (arrrAmount <= 0) return '';
    if (asFiat && quote != null && quote.pricePerArrr > 0) {
      final fiat = arrrAmount * quote.pricePerArrr;
      return fiat.toStringAsFixed(currency.fractionDigits);
    }
    final arrrtoshis = (arrrAmount * 100000000.0).floor();
    if (arrrtoshis <= 0) return '';
    return (arrrtoshis / 100000000.0).toStringAsFixed(8);
  }

  void _convertAmountInputs({
    required bool fromFiat,
    required bool toFiat,
    required CurrencyPreference currency,
    required ArrrPriceQuote quote,
  }) {
    if (quote.pricePerArrr <= 0) return;

    for (final output in _outputs) {
      final raw = output.amountController.text.trim();
      if (raw.isEmpty) continue;

      final parsed = double.tryParse(raw);
      if (parsed == null || parsed.isNaN || parsed.isInfinite || parsed <= 0) {
        continue;
      }

      final amountArrr = fromFiat ? (parsed / quote.pricePerArrr) : parsed;
      if (amountArrr <= 0 || amountArrr.isNaN || amountArrr.isInfinite) {
        continue;
      }

      final replacement = _formatInputAmountFromArrr(
        arrrAmount: amountArrr,
        currency: currency,
        quote: quote,
        asFiat: toFiat,
      );
      output.amountController.value = output.amountController.value.copyWith(
        text: replacement,
        selection: TextSelection.collapsed(offset: replacement.length),
      );
      output.syncFromControllers();
    }
  }

  void _toggleFiatAmountView({
    required CurrencyPreference currency,
    required ArrrPriceQuote? quote,
  }) {
    if (quote != null) {
      _lastKnownQuote = quote;
    }

    if (!_showFiatAmounts && quote == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Live {currency} price is unavailable right now. Showing ARRR amounts.'
                .trArgs({'currency': currency.code}),
          ),
        ),
      );
      return;
    }

    final nextShowFiat = !_showFiatAmounts;
    final effectiveQuote = quote ?? _lastKnownQuote;
    if (effectiveQuote != null && effectiveQuote.pricePerArrr > 0) {
      _convertAmountInputs(
        fromFiat: _showFiatAmounts,
        toFiat: nextShowFiat,
        currency: currency,
        quote: effectiveQuote,
      );
    }

    setState(() {
      _showFiatAmounts = nextShowFiat;
      _updateFeePreview();
    });
  }

  void _maybeFallbackFromFiatInput({
    required CurrencyPreference currency,
    required ArrrPriceQuote? quote,
  }) {
    if (!_showFiatAmounts ||
        quote != null ||
        _lastKnownQuote == null ||
        _isApplyingFiatFallback) {
      return;
    }
    _isApplyingFiatFallback = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      try {
        if (!mounted || !_showFiatAmounts) {
          return;
        }
        _convertAmountInputs(
          fromFiat: true,
          toFiat: false,
          currency: currency,
          quote: _lastKnownQuote!,
        );
        setState(() {
          _showFiatAmounts = false;
          _updateFeePreview();
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Live price is unavailable. Amount entry switched back to ARRR.'
                  .tr,
            ),
          ),
        );
      } finally {
        _isApplyingFiatFallback = false;
      }
    });
  }

  String _truncateAddress(String address) {
    if (address.length <= 16) return address;
    return '${address.substring(0, 8)}...${address.substring(address.length - 6)}';
  }

  String _displayKeyLabel(KeyGroupInfo key) {
    if (key.keyType == KeyTypeInfo.seed) {
      final accountIndex = key.seedAccountIndex;
      if (accountIndex != null && accountIndex > 0) {
        return 'Seed account {index}'.trArgs({'index': accountIndex});
      }
      final label = key.label?.trim();
      if (label == null || label.isEmpty || label == 'Seed') {
        return 'Default wallet keys'.tr;
      }
    }
    return key.label ?? _defaultKeyLabel(key);
  }

  String _defaultKeyLabel(KeyGroupInfo key) {
    switch (key.keyType) {
      case KeyTypeInfo.seed:
        return 'Default wallet keys'.tr;
      case KeyTypeInfo.importedSpending:
        return 'Imported spending key'.tr;
      case KeyTypeInfo.importedViewing:
        return 'Viewing key'.tr;
    }
  }

  BigInt _selectedAddressSpendable() {
    var total = BigInt.zero;
    for (final addr in _selectedAddresses) {
      total += addr.spendable;
    }
    return total;
  }

  /// Add new output entry
  void _addOutput() {
    if (_outputs.length >= kMaxRecipients) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Maximum {count} recipients allowed'.trArgs({
              'count': kMaxRecipients,
            }),
          ),
        ),
      );
      return;
    }
    setState(() {
      _outputs.add(OutputEntry());
      _updateFeePreview(); // Update fee when adding recipient
    });
  }

  bool get _supportsCameraScan {
    if (kIsWeb) return false;
    return defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
  }

  bool get _supportsImageImport {
    if (kIsWeb) return false;
    return defaultTargetPlatform == TargetPlatform.macOS ||
        defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.linux;
  }

  void _handleOutputChanged(int index) {
    if (index < 0 || index >= _outputs.length) return;
    _applyPiratePaymentRequest(index);
    _outputs[index].syncFromControllers();
    setState(_updateFeePreview);
  }

  void _resetSendFormFields() {
    if (_outputs.isEmpty) {
      _outputs.add(OutputEntry());
    }
    while (_outputs.length > 1) {
      _outputs.removeLast().dispose();
    }
    _outputs.first
      ..addressController.clear()
      ..amountController.clear()
      ..memoController.clear()
      ..syncFromControllers()
      ..isValid = false
      ..error = null;

    setState(() {
      _errorMessage = null;
      _currentStep = SendStep.recipients;
      _pendingTx = null;
      _pendingKeyIds = null;
      _pendingAddressIds = null;
      _totalAmount = 0;
      _isValidating = false;
      _isSending = false;
    });
    _updateFeePreview();
  }

  void _applyPiratePaymentRequest(int index) {
    if (_isApplyingPaymentRequest) return;
    final output = _outputs[index];
    final request = _parsePiratePaymentRequest(output.addressController.text);
    if (request == null) return;

    _isApplyingPaymentRequest = true;
    output.addressController.text = request.address;
    if (request.amount != null && request.amount!.isNotEmpty) {
      final requestedArrr = double.tryParse(request.amount!);
      final quote = _currentQuoteForInput();
      if (_showFiatAmounts &&
          quote != null &&
          quote.pricePerArrr > 0 &&
          requestedArrr != null &&
          requestedArrr > 0) {
        output.amountController.text = _formatInputAmountFromArrr(
          arrrAmount: requestedArrr,
          currency: ref.read(currencyPreferenceProvider),
          quote: quote,
          asFiat: true,
        );
      } else {
        output.amountController.text = request.amount!;
      }
    }
    if (request.memo != null && request.memo!.isNotEmpty) {
      output.memoController.text = request.memo!;
    }
    _isApplyingPaymentRequest = false;
  }

  Future<void> _openQrScanner(int index) async {
    if (!_supportsCameraScan) return;
    final result = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => const QrScannerScreen(),
        fullscreenDialog: true,
      ),
    );

    if (!mounted || result == null || result.isEmpty) return;
    _outputs[index].addressController.text = result;
    _handleOutputChanged(index);
  }

  Future<void> _importQrImage(int index) async {
    if (!_supportsImageImport) return;
    final file = await openFile(
      acceptedTypeGroups: [
        XTypeGroup(
          label: 'Images'.tr,
          extensions: ['png', 'jpg', 'jpeg', 'webp', 'bmp', 'gif'],
        ),
      ],
    );
    if (file == null) return;

    final bytes = await file.readAsBytes();
    final result = await _decodeQrFromImageBytes(bytes);
    bytes.fillRange(0, bytes.length, 0);

    if (!mounted) return;
    if (result == null || result.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('No QR code found in that image'.tr),
          duration: Duration(seconds: 2),
        ),
      );
      return;
    }

    _outputs[index].addressController.text = result;
    _handleOutputChanged(index);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('QR code imported'.tr),
        duration: Duration(seconds: 2),
      ),
    );
  }

  Future<String?> _decodeQrFromImageBytes(Uint8List bytes) async {
    try {
      final uiImage = await _decodeUiImage(bytes);
      final byteData = await uiImage.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      );
      if (byteData == null) {
        uiImage.dispose();
        return null;
      }

      final rgba = byteData.buffer.asUint8List(
        byteData.offsetInBytes,
        byteData.lengthInBytes,
      );
      final pixels = _rgbaToArgbPixels(rgba, uiImage.width, uiImage.height);
      uiImage.dispose();

      final source = RGBLuminanceSource(uiImage.width, uiImage.height, pixels);
      final bitmap = BinaryBitmap(HybridBinarizer(source));
      final reader = QRCodeReader();
      final result = reader.decode(bitmap);
      return result.text;
    } catch (_) {
      return null;
    }
  }

  Future<ui.Image> _decodeUiImage(Uint8List bytes) {
    final completer = Completer<ui.Image>();
    ui.decodeImageFromList(bytes, completer.complete);
    return completer.future;
  }

  Int32List _rgbaToArgbPixels(Uint8List rgbaBytes, int width, int height) {
    final pixels = Int32List(width * height);
    for (int i = 0; i < pixels.length; i++) {
      final offset = i * 4;
      final r = rgbaBytes[offset];
      final g = rgbaBytes[offset + 1];
      final b = rgbaBytes[offset + 2];
      final a = rgbaBytes[offset + 3];
      pixels[i] = (a << 24) | (r << 16) | (g << 8) | b;
    }
    return pixels;
  }

  /// Remove output entry
  void _removeOutput(int index) {
    if (_outputs.length <= 1) return;
    setState(() {
      _outputs[index].dispose();
      _outputs.removeAt(index);
      _updateFeePreview();
    });
  }

  /// Update fee preview using the selected fee.
  void _updateFeePreview() {
    _feeState = _feeState.recalculate(recipientCount: _outputs.length);
    _totalAmount = _outputs.fold(0.0, (sum, o) {
      return sum + _parseInputAmountToArrr(o.amountController.text);
    });
  }

  /// Validate all outputs with detailed error mapping
  bool _validateOutputs() {
    bool allValid = true;
    _errorMessage = null;

    for (int i = 0; i < _outputs.length; i++) {
      final output = _outputs[i]
        ..syncFromControllers()
        ..error = null
        ..isValid = true;

      // Validate address using error mapper
      final addressError = TransactionErrorMapper.validateAddress(
        output.address,
      );
      if (addressError != null) {
        output
          ..error = addressError.message
          ..isValid = false;
        allValid = false;
        continue; // Skip further validation for this output
      }

      // Validate amount
      final rawAmount = output.amountController.text.trim();
      if (rawAmount.isEmpty) {
        output
          ..error = 'Amount is required'.tr
          ..isValid = false;
        allValid = false;
      } else if (!_showFiatAmounts && parseArrrAmount(rawAmount) == null) {
        output
          ..error = 'Enter an ARRR amount with up to 8 decimal places.'.tr
          ..isValid = false;
        allValid = false;
      } else {
        final value = _parseInputAmountToArrr(rawAmount);
        if (value <= 0) {
          output
            ..error = 'Amount must be greater than zero'.tr
            ..isValid = false;
          allValid = false;
        } else if (value < 0.00000001) {
          output
            ..error = 'Amount too small (minimum 0.00000001 ARRR)'.tr
            ..isValid = false;
          allValid = false;
        }
      }

      // Validate memo using error mapper
      final memoError = TransactionErrorMapper.validateMemo(output.memo);
      if (memoError != null) {
        output
          ..error = memoError.message
          ..isValid = false;
        allValid = false;
      }
    }

    // Keep review totals fresh even when sync/spendability gating blocks send.
    _updateFeePreview();

    setState(() {});
    return allValid;
  }

  /// Proceed to review - builds transaction via FFI
  Future<void> _proceedToReview() async {
    // Check watch-only first
    if (_isWatchOnly) {
      await WatchOnlyWarningDialog.show(context);
      return;
    }

    setState(() => _isValidating = true);

    // Validate all outputs locally first
    final isValid = _validateOutputs();

    if (!isValid) {
      setState(() => _isValidating = false);
      return;
    }

    try {
      // Get active wallet
      final walletId = ref.read(activeWalletProvider);
      if (walletId == null ||
          (_resumedWalletId != null && _resumedWalletId != walletId)) {
        throw StateError('No active wallet');
      }

      // Key/address discovery may reconcile legacy note ownership. Wait for the
      // in-flight inventory pass so Auto and explicit source selection observe
      // the same key-group state.
      await _loadSpendSources();
      if (!mounted || !ref.read(appUnlockedProvider)) return;
      if (_hasUnresolvedDraftSource) {
        setState(() => _isValidating = false);
        return;
      }
      final spendability = await FfiBridge.getSpendabilityStatus(walletId);
      if (!mounted || !ref.read(appUnlockedProvider)) return;
      if (!spendability.spendable) {
        String message;
        switch (spendability.reasonCode) {
          case 'ERR_RESCAN_REQUIRED':
            message =
                'Wallet spendability requires a full rescan before sending.'.tr;
            break;
          case 'ERR_WITNESS_REPAIR_QUEUED':
            message =
                'Witness repair was queued. Let sync complete, then retry send.'
                    .tr;
            break;
          case 'ERR_SYNC_FINALIZING':
          default:
            message =
                'Sync is finalizing spendability. Please retry in a moment.'.tr;
            break;
        }
        setState(() {
          _errorMessage = message;
          _isValidating = false;
        });
        return;
      }

      // Convert outputs to FFI format
      final ffiOutputs = _outputs.map((o) {
        final amountArrr = _parseInputAmountToArrr(o.amountController.text);
        return Output(
          addr: o.address,
          // Fiat is an estimate converted using the selected quote. Direct
          // ARRR entry is already exact and must not pass through a double.
          amount: _showFiatAmounts
              ? BigInt.from((amountArrr * 100000000).round())
              : parseArrrAmount(o.amountController.text)!,
          memo: o.memo.isNotEmpty ? o.memo : null,
        );
      }).toList();

      final addressIds = _selectedAddresses.isNotEmpty
          ? _selectedAddresses.map((addr) => addr.addressId).toList()
          : null;
      final keyIds = addressIds != null
          ? null
          : (_selectedKey != null ? [_selectedKey!.id] : null);

      // Build transaction via FFI
      final pendingTx = await FfiBridge.buildTx(
        walletId: walletId,
        outputs: ffiOutputs,
        keyIds: keyIds,
        addressIds: addressIds,
        fee: _selectedFeeArrrtoshis,
      );

      if (!mounted || !ref.read(appUnlockedProvider)) return;
      // Store pending tx and update UI
      setState(() {
        _pendingTx = pendingTx;
        _pendingKeyIds = keyIds;
        _pendingAddressIds = addressIds;
        _feeState = _feeState.withSelectedFeeArrrtoshis(pendingTx.fee.toInt());
        _totalAmount = pendingTx.totalAmount.toDouble() / 100000000.0;
        _isValidating = false;
        _currentStep = SendStep.review;
      });
    } catch (e) {
      if (!mounted || !ref.read(appUnlockedProvider)) return;
      // Map error to human-readable message
      final txError = TransactionErrorMapper.mapError(e);
      setState(() {
        _errorMessage = txError.displayMessage;
        _isValidating = false;
      });
    }
  }

  Future<void> _authorizeAndSendTransaction() async {
    if (_isSending || _isAuthorizing) return;
    final walletId = ref.read(activeWalletProvider);
    final pending = _pendingTx;
    if (walletId == null || pending == null) return;
    _isAuthorizing = true;
    try {
      final authorized = await authorizeTransaction(context, ref);
      if (!mounted || !authorized) return;
      if (ref.read(activeWalletProvider) != walletId ||
          ref.read(decoyModeProvider) ||
          !identical(_pendingTx, pending)) {
        return;
      }
      await _sendTransaction();
    } finally {
      _isAuthorizing = false;
    }
  }

  /// Send transaction - sign and broadcast via FFI
  Future<void> _sendTransaction() async {
    if (_pendingTx == null) {
      setState(() {
        _conflictWallet = null;
        _showActivity = false;
        _errorMessage = 'Transaction not built. Please try again.'.tr;
        _currentStep = SendStep.error;
      });
      return;
    }

    setState(() {
      _currentStep = SendStep.sending;
      _isSending = true;
      _sendingStage = 'Signing transaction...'.tr;
    });

    final walletId = ref.read(activeWalletProvider);
    try {
      if (walletId == null) {
        throw StateError('No active wallet');
      }

      // Sign transaction via FFI
      setState(() => _sendingStage = 'Generating cryptographic proofs...'.tr);
      final signedTx = (_pendingKeyIds != null || _pendingAddressIds != null)
          ? await FfiBridge.signTxFiltered(
              walletId: walletId,
              pending: _pendingTx!,
              keyIds: _pendingKeyIds,
              addressIds: _pendingAddressIds,
            )
          : await FfiBridge.signTx(walletId, _pendingTx!);

      // Broadcast transaction via FFI
      if (mounted && ref.read(appUnlockedProvider)) {
        setState(() => _sendingStage = 'Broadcasting to network...'.tr);
      }
      final txId = await FfiBridge.broadcastTx(signedTx);

      if (!mounted || !ref.read(appUnlockedProvider)) return;
      // Success!
      _txId = txId;

      setState(() {
        _currentStep = SendStep.complete;
        _isSending = false;
      });

      // Refresh balance and transaction history
      ref
        ..invalidate(balanceProvider)
        ..invalidate(transactionsProvider)
        ..invalidate(activityHistoryProvider);

      // Show success dialog
      if (mounted) {
        await _showSuccessDialog();
      }
    } catch (e) {
      if (!mounted || !ref.read(appUnlockedProvider)) return;
      // Map error to human-readable message
      final txError = TransactionErrorMapper.mapError(e);
      final showActivity =
          txError.type == TransactionErrorType.reconciledSpend ||
          txError.type == TransactionErrorType.spendCheckQueued;
      if (showActivity) {
        ref
          ..invalidate(balanceProvider)
          ..invalidate(transactionsProvider)
          ..invalidate(activityHistoryProvider);
      }
      setState(() {
        _currentStep = SendStep.error;
        _showActivity = showActivity;
        _conflictWallet = txError.type == TransactionErrorType.spentInput
            ? walletId
            : null;
        _errorMessage = txError.displayMessage;
        _isSending = false;
      });
    }
  }

  /// Show success dialog
  Future<void> _showSuccessDialog() async {
    final goHome = await PDialog.show<bool>(
      context: context,
      barrierDismissible: false,
      title: 'Sent'.tr,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Your transaction is on its way.'.tr, style: AppTypography.body),
          if (_totalAmount > 0) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              'Amount: {amount} ARRR'.trArgs({
                'amount': _totalAmount.toStringAsFixed(8),
              }),
              style: AppTypography.bodySmall.copyWith(
                color: AppColors.textSecondary,
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.md),
          Text(
            'Transaction ID'.tr,
            style: AppTypography.caption.copyWith(
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          _SelectionAwareCopyBlock(
            helperText: 'Selection active. Press Ctrl+C (or Cmd+C) to copy.'.tr,
            child: SelectableText(
              _txId ?? '',
              style: AppTypography.mono.copyWith(
                fontSize: 12,
                color: AppColors.accentPrimary,
              ),
            ),
          ),
        ],
      ),
      actions: [
        PDialogAction(
          label: 'Copy transaction ID'.tr,
          variant: PButtonVariant.outline,
          onPressed: () {
            Clipboard.setData(ClipboardData(text: _txId ?? ''));
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(SnackBar(content: Text('Transaction ID copied'.tr)));
          },
        ),
        PDialogAction(
          label: 'Done'.tr,
          variant: PButtonVariant.primary,
          result: true,
        ),
      ],
    );
    if ((goHome ?? false) && mounted) {
      _exitSendFlowAfterSuccess();
    }
  }

  void _exitSendFlowAfterSuccess() {
    final currentRoute = ModalRoute.of(context);
    if (currentRoute?.isFirst ?? false) {
      context.go('/home');
      return;
    }
    Navigator.popUntilWithResult<String>(
      context,
      (route) => route.isFirst,
      _txId,
    );
  }

  void _handleBackNavigation() {
    if (_isSending) {
      return;
    }

    if (_currentStep == SendStep.review || _currentStep == SendStep.error) {
      setState(() {
        _currentStep = SendStep.recipients;
      });
      return;
    }

    if (_currentStep == SendStep.sending) {
      return;
    }

    if (context.canPop()) {
      context.pop();
    } else if (_resumedWalletId != null) {
      context.go('/home');
    }
  }

  void _handleHeaderAction(_SendHeaderAction action) {
    switch (action) {
      case _SendHeaderAction.addRecipient:
        _addOutput();
        return;
      case _SendHeaderAction.resetForm:
        _sendFormKey.currentState?.reset();
        return;
    }
  }

  Widget _buildMobileHeaderMenu() {
    return SizedBox.square(
      dimension: 44,
      child: PopupMenuButton<_SendHeaderAction>(
        tooltip: 'More actions'.tr,
        color: AppColors.backgroundElevated,
        padding: EdgeInsets.zero,
        icon: const PIcon(Icons.more_vert),
        onSelected: _handleHeaderAction,
        itemBuilder: (context) => [
          if (_outputs.length < kMaxRecipients)
            PopupMenuItem(
              value: _SendHeaderAction.addRecipient,
              child: Row(
                children: [
                  const PIcon(Icons.add_circle_outline),
                  const SizedBox(width: PSpacing.sm),
                  Text('Add recipient'.tr),
                ],
              ),
            ),
          PopupMenuItem(
            value: _SendHeaderAction.resetForm,
            enabled: !_isValidating && !_isSending,
            child: Row(
              children: [
                const PIcon(Icons.restart_alt),
                const SizedBox(width: PSpacing.sm),
                Text('Reset form'.tr),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final title = _currentStep == SendStep.review
        ? 'Review'.tr
        : _currentStep == SendStep.sending
        ? 'Sending'.tr
        : 'Send'.tr;
    final isMobile = PSpacing.isHandset(MediaQuery.sizeOf(context));

    return PopScope(
      canPop:
          !_isSending &&
          _currentStep == SendStep.recipients &&
          (_resumedWalletId == null || context.canPop()),
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || _isSending) {
          return;
        }
        _handleBackNavigation();
      },
      child: PScaffold(
        title: 'Send'.tr,
        appBar: PAppBar(
          title: title,
          subtitle: _isWatchOnly
              ? 'This is view only. Sending is off.'.tr
              : (_currentStep == SendStep.recipients
                    ? 'Paste an address.'.tr
                    : null),
          onBack: _isSending ? null : _handleBackNavigation,
          showBackButton: true,
          showThemeToggle: false,
          actions: [
            if (isMobile && _currentStep == SendStep.recipients)
              _buildMobileHeaderMenu(),
            if (!isMobile &&
                _currentStep == SendStep.recipients &&
                _outputs.length < kMaxRecipients)
              PIconButton(
                icon: const PIcon(Icons.add_circle_outline),
                tooltip: 'Add recipient'.tr,
                onPressed: _addOutput,
                shape: PIconButtonShape.circle,
              ),
            if (!isMobile && _currentStep == SendStep.recipients)
              PIconButton(
                icon: const PIcon(Icons.restart_alt),
                tooltip: 'Reset form'.tr,
                onPressed: _isValidating || _isSending
                    ? null
                    : () => _sendFormKey.currentState?.reset(),
                shape: PIconButtonShape.circle,
              ),
          ],
        ),
        body: _buildStepContent(),
      ),
    );
  }

  Widget _buildStepContent() {
    final currency = ref.watch(currencyPreferenceProvider);
    final quote = ref.watch(arrrPriceQuoteProvider).asData?.value;
    if (quote != null) {
      _lastKnownQuote = quote;
    }
    _maybeFallbackFromFiatInput(currency: currency, quote: quote);
    final showFiat = _showFiatAmounts && quote != null;
    final draftWalletReady =
        _resumedWalletId == null ||
        ref.watch(activeWalletProvider) == _resumedWalletId;

    switch (_currentStep) {
      case SendStep.recipients:
        final available = _availableBalanceAtomicForSelection;
        return Form(
          key: _sendFormKey,
          child: FormField<void>(
            onReset: _resetSendFormFields,
            builder: (_) => _RecipientsStep(
              isWatchOnly: _isWatchOnly,
              outputs: _outputs,
              addressSuggestions: _recipientSuggestions,
              availableBalance: _toArrr(available),
              exactMaxAmountInput: showFiat
                  ? null
                  : (index) => _maxArrrAmountInput(index, available),
              calculatedFee: _calculatedFee,
              totalAmount: _totalAmount,
              errorMessage: _errorMessage,
              isValidating: _isValidating,
              spendFromLabel: _spendFromLabel,
              feePreset: _feePreset,
              spendFromEnabled: !_isSending,
              onSelectSpendFrom: _openSpendFromSelector,
              onEditFee: _openFeeSelector,
              onRemoveOutput: _removeOutput,
              onAddOutput: _addOutput,
              onOutputChanged: _handleOutputChanged,
              onScan: _supportsCameraScan ? _openQrScanner : null,
              onImport: _supportsImageImport ? _importQrImage : null,
              showFiatAmounts: showFiat,
              canToggleFiatAmounts: quote != null,
              currency: currency,
              quote: quote,
              formatDisplayAmount: (amount) => _formatDisplayAmount(
                arrrAmount: amount,
                currency: currency,
                quote: quote,
                showFiat: showFiat,
              ),
              parseAmountInputToArrr: _parseInputAmountToArrr,
              formatAmountInput: (amountArrr) => _formatInputAmountFromArrr(
                arrrAmount: amountArrr,
                currency: currency,
                quote: quote,
                asFiat: showFiat,
              ),
              onToggleFiatAmounts: () =>
                  _toggleFiatAmountView(currency: currency, quote: quote),
              onContinue: !draftWalletReady || _hasUnresolvedDraftSource
                  ? null
                  : _proceedToReview,
            ),
          ),
        );

      case SendStep.review:
        return _ReviewStep(
          pendingTx: _pendingTx!,
          spendFromLabel: _spendFromLabel,
          showFiatAmounts: showFiat,
          formatDisplayAmount: (amount) => _formatDisplayAmount(
            arrrAmount: amount,
            currency: currency,
            quote: quote,
            showFiat: showFiat,
          ),
          onConfirm: _authorizeAndSendTransaction,
          onEdit: () => setState(() => _currentStep = SendStep.recipients),
        );

      case SendStep.sending:
        return _SendingStep(stage: _sendingStage);

      case SendStep.complete:
        return const SizedBox(); // Handled by dialog

      case SendStep.error:
        return _ErrorStep(
          error: _errorMessage ?? 'Unknown error'.tr,
          action: _showActivity
              ? PButton(
                  text: 'Activity'.tr,
                  onPressed: () => context.go('/activity'),
                  size: PButtonSize.large,
                )
              : _conflictWallet != null
              ? _SpendConflictRecovery(walletId: _conflictWallet!)
              : PButton(
                  text: 'Try Again'.tr,
                  onPressed: () =>
                      setState(() => _currentStep = SendStep.recipients),
                  variant: PButtonVariant.primary,
                  size: PButtonSize.large,
                ),
        );
    }
  }
}

/// Recipients input step with add/remove
class _RecipientsStep extends StatelessWidget {
  final bool isWatchOnly;
  final List<OutputEntry> outputs;
  final List<_RecipientSuggestion> addressSuggestions;
  final double availableBalance;
  final double calculatedFee;
  final double totalAmount;
  final String? errorMessage;
  final bool isValidating;
  final String spendFromLabel;
  final FeePreset feePreset;
  final bool spendFromEnabled;
  final VoidCallback onSelectSpendFrom;
  final VoidCallback onEditFee;
  final void Function(int) onRemoveOutput;
  final VoidCallback onAddOutput;
  final void Function(int) onOutputChanged;
  final void Function(int)? onScan;
  final void Function(int)? onImport;
  final bool showFiatAmounts;
  final bool canToggleFiatAmounts;
  final CurrencyPreference currency;
  final ArrrPriceQuote? quote;
  final String Function(double amountArrr) formatDisplayAmount;
  final double Function(String raw) parseAmountInputToArrr;
  final String Function(double amountArrr) formatAmountInput;
  final String? Function(int index)? exactMaxAmountInput;
  final VoidCallback onToggleFiatAmounts;
  final VoidCallback? onContinue;

  const _RecipientsStep({
    this.isWatchOnly = false,
    required this.outputs,
    required this.addressSuggestions,
    required this.availableBalance,
    required this.calculatedFee,
    required this.totalAmount,
    required this.errorMessage,
    required this.isValidating,
    required this.spendFromLabel,
    required this.feePreset,
    required this.spendFromEnabled,
    required this.onSelectSpendFrom,
    required this.onEditFee,
    required this.onRemoveOutput,
    required this.onAddOutput,
    required this.onOutputChanged,
    this.onScan,
    this.onImport,
    required this.showFiatAmounts,
    required this.canToggleFiatAmounts,
    required this.currency,
    required this.quote,
    required this.formatDisplayAmount,
    required this.parseAmountInputToArrr,
    required this.formatAmountInput,
    this.exactMaxAmountInput,
    required this.onToggleFiatAmounts,
    required this.onContinue,
  });

  double _parseAmount(TextEditingController controller) {
    return parseAmountInputToArrr(controller.text);
  }

  double _totalOtherAmounts(int excludeIndex) {
    var total = 0.0;
    for (var i = 0; i < outputs.length; i++) {
      if (i == excludeIndex) continue;
      total += _parseAmount(outputs[i].amountController);
    }
    return total;
  }

  double _maxAmountForOutput(int index) {
    final otherTotal = _totalOtherAmounts(index);
    final maxAmount = availableBalance - calculatedFee - otherTotal;
    if (maxAmount.isNaN || maxAmount.isInfinite) return 0.0;
    return maxAmount < 0 ? 0.0 : maxAmount;
  }

  @override
  Widget build(BuildContext context) {
    final total = totalAmount + calculatedFee;
    final estimateSuggestsEnough = total <= availableBalance;
    final availableText = formatDisplayAmount(availableBalance);
    final feeText = formatDisplayAmount(calculatedFee);
    final totalText = formatDisplayAmount(total);
    final fields = <Widget>[
      const WalletSwitcherButton(compact: true, fullWidth: true),
      const SizedBox(height: AppSpacing.md),
      if (isWatchOnly) ...[
        const WatchOnlyBanner(),
        const SizedBox(height: AppSpacing.md),
      ],
      Row(
        children: [
          Text('Available:'.tr, style: AppTypography.body),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerEnd,
              child: Text(
                availableText,
                maxLines: 1,
                softWrap: false,
                textAlign: TextAlign.end,
                style: AppTypography.bodyMedium.copyWith(
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [ui.FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
        ],
      ),
      const SizedBox(height: AppSpacing.md),
      ...outputs.asMap().entries.map((entry) {
        final index = entry.key;
        final output = entry.value;
        final scanHandler = onScan == null ? null : () => onScan!(index);
        final importHandler = onImport == null ? null : () => onImport!(index);
        return Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.md),
          child: _OutputCard(
            key: ObjectKey(output),
            index: index,
            output: output,
            addressSuggestions: addressSuggestions,
            maxAmountInput: exactMaxAmountInput != null
                ? exactMaxAmountInput!(index)
                : (_maxAmountForOutput(index) >= 0.00000001
                      ? formatAmountInput(_maxAmountForOutput(index))
                      : null),
            canRemove: outputs.length > 1,
            onRemove: () => onRemoveOutput(index),
            onChanged: () => onOutputChanged(index),
            onScan: scanHandler,
            onImport: importHandler,
            showFiatAmounts: showFiatAmounts,
            canToggleFiatAmounts: canToggleFiatAmounts,
            currency: currency,
            quote: quote,
            parseAmountInputToArrr: parseAmountInputToArrr,
            formatAmountInput: formatAmountInput,
            onToggleFiatAmounts: onToggleFiatAmounts,
          ),
        );
      }),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: PTextButton(
          label: 'Add recipient'.tr,
          onPressed: outputs.length < kMaxRecipients ? onAddOutput : null,
        ),
      ),
      const SizedBox(height: AppSpacing.sm),
      PCard(
        padding: EdgeInsets.zero,
        child: ExpansionTile(
          key: const PageStorageKey('send-options'),
          shape: const Border(),
          collapsedShape: const Border(),
          title: Text('Additional options'.tr, style: AppTypography.bodyMedium),
          subtitle: Text(spendFromLabel, style: AppTypography.caption),
          leading: PIcon(
            Icons.tune_rounded,
            color: AppColors.textSecondary,
            size: 20,
          ),
          childrenPadding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
          ),
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('Spend from'.tr),
              subtitle: Text(spendFromLabel),
              trailing: const PIcon(Icons.chevron_right),
              onTap: spendFromEnabled ? onSelectSpendFrom : null,
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('Network fee'.tr),
              subtitle: Text(feePreset.label),
              trailing: const PIcon(Icons.chevron_right),
              onTap: onEditFee,
            ),
            const SizedBox(height: AppSpacing.sm),
          ],
        ),
      ),
      if (errorMessage != null) ...[
        const SizedBox(height: AppSpacing.md),
        SendErrorBanner(message: errorMessage!),
      ],
    ];
    final summary = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Builder(
          builder: (context) {
            final label = Text(
              'Network fee'.tr,
              key: const Key('payment-compose-fee-label'),
              style: AppTypography.caption,
            );
            final value = Text(
              feeText,
              key: const Key('payment-compose-fee-value'),
              textAlign: TextAlign.end,
              style: AppTypography.mono.copyWith(fontSize: 12),
            );
            // At enlarged text sizes the amount needs the full reading width;
            // splitting it into half a row unnecessarily wraps its ARRR unit.
            if (MediaQuery.textScalerOf(context).scale(1) > 1.3) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  label,
                  const SizedBox(height: AppSpacing.xs),
                  value,
                ],
              );
            }
            return Row(
              children: [
                Expanded(child: label),
                Expanded(child: value),
              ],
            );
          },
        ),
        const SizedBox(height: AppSpacing.xs),
        Text('Total'.tr, style: AppTypography.labelMedium),
        const SizedBox(height: AppSpacing.xs),
        Text(
          totalText,
          textAlign: TextAlign.end,
          style: AppTypography.bodyMedium.copyWith(
            fontSize: 18,
            fontWeight: FontWeight.w600,
            fontFeatures: const [ui.FontFeature.tabularFigures()],
            color: estimateSuggestsEnough
                ? AppColors.textPrimary
                : AppColors.textSecondary,
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        PButton(
          text: isValidating ? 'Validating...'.tr : 'Review transaction'.tr,
          onPressed: isValidating ? null : onContinue,
          fullWidth: true,
          loading: isValidating,
        ),
      ],
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide =
            constraints.maxWidth >= 1000 &&
            MediaQuery.textScalerOf(context).scale(1) <= 1.3;
        final sideMargin = ((constraints.maxWidth - 1180) / 2).clamp(
          0.0,
          double.infinity,
        );
        // Let everything scroll when the keyboard or enlarged text leaves little
        // room. Otherwise keep the payment total and review action in view.
        final scrollSummary =
            constraints.maxHeight < 500 ||
            MediaQuery.textScalerOf(context).scale(1) > 1.3;
        // Preserve the fields' ancestry across both keyboard and width changes.
        // Only the Flex axis and the summary placement change; the editable
        // fields retain their focus nodes and scroll position when resized.
        return PPageBody(
          maxWidth: 860,
          padding: const EdgeInsets.all(AppSpacing.md),
          builder: (context, padding) => Flex(
            direction: wide ? Axis.horizontal : Axis.vertical,
            crossAxisAlignment: wide
                ? CrossAxisAlignment.start
                : CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: ListView(
                  padding: wide
                      ? EdgeInsetsDirectional.fromSTEB(
                          sideMargin + AppSpacing.lg,
                          AppSpacing.lg,
                          AppSpacing.lg,
                          AppSpacing.lg,
                        )
                      : padding,
                  children: [
                    ...fields,
                    if (!wide && scrollSummary) ...[
                      const SizedBox(height: AppSpacing.lg),
                      summary,
                    ],
                  ],
                ),
              ),
              if (wide)
                SizedBox(
                  width: 320 + sideMargin,
                  child: SingleChildScrollView(
                    padding: EdgeInsetsDirectional.fromSTEB(
                      0,
                      AppSpacing.lg,
                      sideMargin + AppSpacing.lg,
                      AppSpacing.lg,
                    ),
                    child: PCard(child: summary),
                  ),
                )
              else if (!scrollSummary)
                PrimaryActionDock(padding: padding, child: summary),
            ],
          ),
        );
      },
    );
  }
}

/// Individual output card
class _OutputCard extends StatelessWidget {
  final int index;
  final OutputEntry output;
  final List<_RecipientSuggestion> addressSuggestions;
  final String? maxAmountInput;
  final bool canRemove;
  final VoidCallback onRemove;
  final VoidCallback onChanged;
  final VoidCallback? onScan;
  final VoidCallback? onImport;
  final bool showFiatAmounts;
  final bool canToggleFiatAmounts;
  final CurrencyPreference currency;
  final ArrrPriceQuote? quote;
  final double Function(String raw) parseAmountInputToArrr;
  final String Function(double amountArrr) formatAmountInput;
  final VoidCallback onToggleFiatAmounts;

  const _OutputCard({
    super.key,
    required this.index,
    required this.output,
    required this.addressSuggestions,
    required this.maxAmountInput,
    required this.canRemove,
    required this.onRemove,
    required this.onChanged,
    this.onScan,
    this.onImport,
    required this.showFiatAmounts,
    required this.canToggleFiatAmounts,
    required this.currency,
    required this.quote,
    required this.parseAmountInputToArrr,
    required this.formatAmountInput,
    required this.onToggleFiatAmounts,
  });

  @override
  Widget build(BuildContext context) {
    final canMax = maxAmountInput?.isNotEmpty ?? false;
    final amountLabel = showFiatAmounts
        ? 'Amount ({currency})'.trArgs({'currency': currency.code})
        : 'Amount (ARRR)'.tr;
    final amountHint = showFiatAmounts
        ? (currency.fractionDigits == 0
              ? '0'
              : '0.${'0' * currency.fractionDigits}')
        : '0.00000000';

    return Padding(
      key: ValueKey('payment-compose-recipient-$index'),
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      child: Padding(
        padding: EdgeInsets.zero,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header
            if (canRemove)
              Row(
                children: [
                  CircleAvatar(
                    radius: 16,
                    backgroundColor: AppColors.accentPrimary.withValues(
                      alpha: 0.2,
                    ),
                    child: Text(
                      '${index + 1}',
                      style: AppTypography.labelMedium.copyWith(
                        color: AppColors.accentPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Text(
                    'Recipient {number}'.trArgs({'number': index + 1}),
                    style: AppTypography.labelMedium,
                  ),
                  const Spacer(),
                  if (canRemove)
                    IconButton(
                      icon: const PIcon(Icons.remove_circle_outline),
                      onPressed: onRemove,
                      color: AppColors.error,
                      iconSize: 20,
                      tooltip: 'Remove'.tr,
                    ),
                ],
              ),

            if (output.error != null) ...[
              const SizedBox(height: AppSpacing.sm),
              Container(
                padding: const EdgeInsets.all(AppSpacing.sm),
                decoration: BoxDecoration(
                  color: AppColors.error.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    PIcon(
                      Icons.error_outline,
                      size: 16,
                      color: AppColors.error,
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    Expanded(
                      child: Text(
                        output.error!,
                        style: AppTypography.caption.copyWith(
                          color: AppColors.error,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],

            if (canRemove) const SizedBox(height: AppSpacing.md),

            // Address input
            _RecipientAddressAutocompleteField(
              controller: output.addressController,
              suggestions: addressSuggestions,
              onChanged: (_) => onChanged(),
              onScan: onScan,
              onImport: onImport,
            ),

            const SizedBox(height: AppSpacing.md),

            // Amount input
            PInput(
              controller: output.amountController,
              label: amountLabel,
              hint: amountHint,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              onChanged: (_) => onChanged(),
              suffixIcon: _AmountInputSuffix(
                showFiatAmounts: showFiatAmounts,
                canToggleFiatAmounts: canToggleFiatAmounts,
                currencyCode: currency.code,
                onToggleFiatAmounts: onToggleFiatAmounts,
                canMax: canMax,
                onMaxTap: () {
                  if (!canMax) return;
                  output.amountController.text = maxAmountInput!;
                  onChanged();
                },
              ),
            ),

            const SizedBox(height: AppSpacing.md),
            ExpansionTile(
              key: ObjectKey(output.memoController),
              initiallyExpanded: output.memo.isNotEmpty,
              maintainState: true,
              tilePadding: EdgeInsets.zero,
              shape: const Border(),
              collapsedShape: const Border(),
              title: Text(
                'Memo (optional)'.tr,
                style: AppTypography.bodyMedium,
              ),
              leading: PIcon(
                Icons.edit_note_rounded,
                color: AppColors.textSecondary,
              ),
              children: [
                PInput(
                  controller: output.memoController,
                  hint: 'Add a private note'.tr,
                  maxLines: 2,
                  maxLength: kMaxMemoBytes,
                  onChanged: (_) => onChanged(),
                ),
                PHelpLabel(
                  label: 'Private note'.tr,
                  help:
                      'Encrypted on-chain. Visible to the recipient, holders of that address viewing key, or anyone shown a payment proof.'
                          .tr,
                ),
              ],
            ),

            if (output.isMemoNearLimit)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.xs),
                child: Text(
                  '{used}/{maximum} bytes'.trArgs({
                    'used': output.memoByteLength,
                    'maximum': kMaxMemoBytes,
                  }),
                  style: AppTypography.caption.copyWith(
                    color: output.memoByteLength > kMaxMemoBytes
                        ? AppColors.error
                        : AppColors.warning,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _RecipientAddressAutocompleteField extends StatefulWidget {
  const _RecipientAddressAutocompleteField({
    required this.controller,
    required this.suggestions,
    required this.onChanged,
    this.onScan,
    this.onImport,
  });

  final TextEditingController controller;
  final List<_RecipientSuggestion> suggestions;
  final ValueChanged<String> onChanged;
  final VoidCallback? onScan;
  final VoidCallback? onImport;

  @override
  State<_RecipientAddressAutocompleteField> createState() =>
      _RecipientAddressAutocompleteFieldState();
}

class _RecipientAddressAutocompleteFieldState
    extends State<_RecipientAddressAutocompleteField> {
  late final FocusNode _focusNode;

  @override
  void initState() {
    super.initState();
    _focusNode = FocusNode(debugLabel: 'recipientAddressAutocomplete');
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  Iterable<_RecipientSuggestion> _filterSuggestions(String query) {
    if (widget.suggestions.isEmpty) {
      return const Iterable<_RecipientSuggestion>.empty();
    }

    final normalizedQuery = query.trim().toLowerCase();
    if (normalizedQuery.isEmpty) {
      return widget.suggestions.take(8);
    }

    return widget.suggestions
        .where(
          (option) =>
              option.normalizedAddress.contains(normalizedQuery) ||
              option.normalizedLabel.contains(normalizedQuery),
        )
        .take(8);
  }

  void _applyValue(String value) {
    widget.controller
      ..text = value
      ..selection = TextSelection.collapsed(offset: value.length);
    widget.onChanged(value);
  }

  Future<void> _pickContact() async {
    _focusNode.unfocus();
    final entry = await Navigator.of(context).push<AddressEntry>(
      MaterialPageRoute(
        builder: (pickerContext) => AddressBookScreen(
          onSelectAddress: (entry) => Navigator.of(pickerContext).pop(entry),
        ),
      ),
    );
    if (!mounted || entry == null) return;
    _applyValue(entry.address);
  }

  @override
  Widget build(BuildContext context) {
    return RawAutocomplete<_RecipientSuggestion>(
      textEditingController: widget.controller,
      focusNode: _focusNode,
      optionsViewOpenDirection: OptionsViewOpenDirection.mostSpace,
      displayStringForOption: (option) => option.address,
      optionsBuilder: (textEditingValue) =>
          _filterSuggestions(textEditingValue.text),
      onSelected: (selection) => _applyValue(selection.address),
      fieldViewBuilder: (context, textController, focusNode, onFieldSubmitted) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Recipient address'.tr,
                    style: AppTypography.body,
                  ),
                ),
                IconButton(
                  onPressed: _pickContact,
                  tooltip: 'Address Book'.tr,
                  icon: const PIcon(Icons.contacts_outlined, size: 20),
                ),
              ],
            ),
            PInput(
              controller: textController,
              focusNode: focusNode,
              hint: 'Paste address'.tr,
              maxLines: 1,
              onChanged: widget.onChanged,
              onSubmitted: (_) => onFieldSubmitted(),
              suffixIcon: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    icon: const PIcon(Icons.content_paste, size: 20),
                    onPressed: () async {
                      final data = await Clipboard.getData('text/plain');
                      final pasted = data?.text?.trim();
                      if (pasted != null && pasted.isNotEmpty) {
                        _applyValue(pasted);
                      }
                    },
                    tooltip: 'Paste'.tr,
                  ),
                  if (widget.onImport != null)
                    IconButton(
                      icon: const PIcon(Icons.image_search, size: 20),
                      onPressed: widget.onImport,
                      tooltip: 'Import QR image'.tr,
                    ),
                  if (widget.onScan != null)
                    IconButton(
                      icon: const PIcon(Icons.qr_code_scanner, size: 20),
                      onPressed: widget.onScan,
                      tooltip: 'Scan QR'.tr,
                    ),
                ],
              ),
            ),
          ],
        );
      },
      optionsViewBuilder: (context, onSelected, options) {
        final optionList = options.toList(growable: false);
        if (optionList.isEmpty) {
          return const SizedBox.shrink();
        }

        return Align(
          alignment: Alignment.topLeft,
          child: Material(
            color: Colors.transparent,
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                minWidth: 280,
                maxWidth: 620,
                maxHeight: 260,
              ),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: AppColors.backgroundElevated,
                  borderRadius: BorderRadius.circular(PSpacing.radiusMD),
                  border: Border.all(color: AppColors.borderDefault),
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.shadowStrong,
                      blurRadius: 10,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
                  shrinkWrap: true,
                  itemCount: optionList.length,
                  separatorBuilder: (_, _) =>
                      Divider(height: 1, color: AppColors.borderSubtle),
                  itemBuilder: (context, index) {
                    final option = optionList[index];
                    final label = option.label;
                    return InkWell(
                      onTap: () => onSelected(option),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.sm,
                          vertical: AppSpacing.xs,
                        ),
                        child: Row(
                          children: [
                            PIcon(
                              option.isRecent
                                  ? Icons.history
                                  : Icons.bookmark_border,
                              size: 14,
                              color: AppColors.textSecondary,
                            ),
                            const SizedBox(width: AppSpacing.sm),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (label != null && label.isNotEmpty) ...[
                                    Text(
                                      label,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppTypography.labelSmall.copyWith(
                                        color: AppColors.textPrimary,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                  ],
                                  Text(
                                    option.address,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTypography.mono.copyWith(
                                      fontSize: 11,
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
                  },
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _AmountMaxButton extends StatelessWidget {
  final bool enabled;
  final VoidCallback onTap;

  const _AmountMaxButton({required this.enabled, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final background = enabled
        ? AppColors.selectedBackground
        : AppColors.backgroundSurface.withValues(alpha: 0.6);
    final border = enabled ? AppColors.selectedBorder : AppColors.borderSubtle;
    final textColor = enabled
        ? AppColors.accentPrimary
        : AppColors.textTertiary;

    return Padding(
      padding: const EdgeInsets.only(right: AppSpacing.xs),
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(PSpacing.radiusFull),
        child: Container(
          constraints: const BoxConstraints(minHeight: 36),
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.sm,
            vertical: AppSpacing.xs,
          ),
          decoration: BoxDecoration(
            color: background,
            borderRadius: BorderRadius.circular(PSpacing.radiusFull),
            border: Border.all(color: border),
          ),
          child: Center(
            child: Text(
              'MAX'.tr,
              textAlign: TextAlign.center,
              style: PTypography.labelSmall(color: textColor),
            ),
          ),
        ),
      ),
    );
  }
}

class _AmountInputSuffix extends StatelessWidget {
  final bool showFiatAmounts;
  final bool canToggleFiatAmounts;
  final String currencyCode;
  final VoidCallback onToggleFiatAmounts;
  final bool canMax;
  final VoidCallback onMaxTap;

  const _AmountInputSuffix({
    required this.showFiatAmounts,
    required this.canToggleFiatAmounts,
    required this.currencyCode,
    required this.onToggleFiatAmounts,
    required this.canMax,
    required this.onMaxTap,
  });

  @override
  Widget build(BuildContext context) {
    final iconColor = canToggleFiatAmounts
        ? AppColors.textSecondary
        : AppColors.textTertiary;
    final tooltip = showFiatAmounts
        ? 'Enter amount in ARRR'.tr
        : 'Enter amount in {currency}'.trArgs({'currency': currencyCode});

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          icon: const PIcon(Icons.swap_horiz, size: 20),
          color: iconColor,
          tooltip: tooltip,
          onPressed: canToggleFiatAmounts ? onToggleFiatAmounts : null,
        ),
        _AmountMaxButton(enabled: canMax, onTap: onMaxTap),
      ],
    );
  }
}

/// Review transaction step
class _ReviewStep extends StatelessWidget {
  final PendingTx pendingTx;
  final String spendFromLabel;
  final bool showFiatAmounts;
  final String Function(double amountArrr) formatDisplayAmount;
  final Future<void> Function() onConfirm;
  final VoidCallback onEdit;

  const _ReviewStep({
    required this.pendingTx,
    required this.spendFromLabel,
    required this.showFiatAmounts,
    required this.formatDisplayAmount,
    required this.onConfirm,
    required this.onEdit,
  });

  String? _approximateFiat(BigInt amount) => showFiatAmounts
      ? '≈ ${formatDisplayAmount(amount.toDouble() / 100000000)}'
      : null;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final outputs = pendingTx.outputs;
    final grandTotal = pendingTx.totalAmount + pendingTx.fee;
    return PPageBody(
      maxWidth: 808,
      padding: const EdgeInsets.all(AppSpacing.lg),
      builder: (context, padding) => SingleChildScrollView(
        padding: padding,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Check the recipient, amount and memo before sending.'.tr,
                  style: PTypography.bodySmall(color: colors.textSecondary),
                ),
                const SizedBox(height: AppSpacing.lg),
                // Output summaries
                ...outputs.asMap().entries.map((entry) {
                  final i = entry.key;
                  final output = entry.value;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: AppSpacing.md),
                    child: PCard(
                      child: Padding(
                        padding: EdgeInsets.zero,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            LayoutBuilder(
                              builder: (context, constraints) {
                                final stacked =
                                    constraints.maxWidth < 420 ||
                                    MediaQuery.textScalerOf(context).scale(1) >
                                        1.3;
                                final label = Text(
                                  'Recipient {number}'.trArgs({
                                    'number': i + 1,
                                  }),
                                  style: AppTypography.labelMedium,
                                );
                                final amounts = Column(
                                  crossAxisAlignment: stacked
                                      ? CrossAxisAlignment.start
                                      : CrossAxisAlignment.end,
                                  children: [
                                    Text(
                                      formatArrrAmount(output.amount),
                                      textAlign: stacked
                                          ? TextAlign.start
                                          : TextAlign.end,
                                      style:
                                          PTypography.heading4(
                                            color: colors.textPrimary,
                                          ).copyWith(
                                            fontFeatures: const [
                                              ui.FontFeature.tabularFigures(),
                                            ],
                                            height: 1.25,
                                          ),
                                    ),
                                    if (showFiatAmounts) ...[
                                      const SizedBox(height: AppSpacing.xs),
                                      Text(
                                        _approximateFiat(output.amount)!,
                                        textAlign: stacked
                                            ? TextAlign.start
                                            : TextAlign.end,
                                        style: PTypography.bodySmall(
                                          color: colors.textSecondary,
                                        ),
                                      ),
                                    ],
                                  ],
                                );
                                if (stacked) {
                                  return Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      label,
                                      const SizedBox(height: AppSpacing.sm),
                                      amounts,
                                    ],
                                  );
                                }
                                return Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(child: label),
                                    const SizedBox(width: AppSpacing.sm),
                                    Expanded(child: amounts),
                                  ],
                                );
                              },
                            ),
                            const SizedBox(height: AppSpacing.md),
                            _SelectionAwareCopyBlock(
                              child: SelectableText(
                                output.addr,
                                style: AppTypography.mono.copyWith(
                                  fontSize: 13,
                                  height: 1.6,
                                  color: colors.textSecondary,
                                ),
                              ),
                            ),
                            if (output.memo?.isNotEmpty ?? false) ...[
                              const SizedBox(height: AppSpacing.md),
                              Container(
                                padding: const EdgeInsets.all(AppSpacing.sm),
                                decoration: BoxDecoration(
                                  color: colors.backgroundSurface,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Memo'.tr,
                                      style: PTypography.labelSmall(
                                        color: colors.textSecondary,
                                      ),
                                    ),
                                    const SizedBox(height: AppSpacing.xs),
                                    SelectableText(
                                      output.memo!,
                                      style: PTypography.bodySmall(
                                        color: colors.textPrimary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  );
                }),

                // Totals
                PCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _DetailRow(
                        label: 'Payment amount'.tr,
                        value: formatArrrAmount(pendingTx.totalAmount),
                        secondaryValue: _approximateFiat(pendingTx.totalAmount),
                      ),
                      const SizedBox(height: AppSpacing.md),
                      _DetailRow(
                        label: 'Network fee'.tr,
                        value: formatArrrAmount(pendingTx.fee),
                        secondaryValue: _approximateFiat(pendingTx.fee),
                        valueColor: colors.textSecondary,
                      ),
                      const Divider(height: AppSpacing.xl),
                      _DetailRow(
                        label: 'Total leaving wallet'.tr,
                        value: formatArrrAmount(grandTotal),
                        valueKey: const Key('payment-review-total'),
                        secondaryValue: _approximateFiat(grandTotal),
                        prominent: true,
                      ),
                      const SizedBox(height: AppSpacing.lg),
                      _DetailRow(
                        label: 'Spend from'.tr,
                        value: spendFromLabel,
                        valueColor: colors.textSecondary,
                      ),
                    ],
                  ),
                ),

                // Transaction details
                const SizedBox(height: AppSpacing.md),
                _ReviewTechnicalDetails(
                  pending: pendingTx,
                  outputCount:
                      outputs.length + (pendingTx.change > BigInt.zero ? 1 : 0),
                  change: pendingTx.change,
                  approximateFiatChange: _approximateFiat(pendingTx.change),
                ),

                const SizedBox(height: AppSpacing.xl),

                // Warning
                Container(
                  padding: const EdgeInsets.all(AppSpacing.md),
                  decoration: BoxDecoration(
                    color: colors.error.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: colors.error.withValues(alpha: 0.3),
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      PIcon(
                        Icons.warning_amber_rounded,
                        color: colors.error,
                        size: 20,
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: Text(
                          "Transactions can't be undone.".tr,
                          style: AppTypography.caption.copyWith(
                            color: colors.textPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: AppSpacing.xl),

                // Buttons
                LayoutBuilder(
                  builder: (context, constraints) {
                    final edit = PButton(
                      text: 'Edit'.tr,
                      onPressed: onEdit,
                      variant: PButtonVariant.outline,
                      size: PButtonSize.large,
                    );
                    final confirm = PButton(
                      text: 'Unlock to send'.tr,
                      onPressed: onConfirm,
                      variant: PButtonVariant.primary,
                      size: PButtonSize.large,
                    );
                    if (constraints.maxWidth < 420 ||
                        MediaQuery.textScalerOf(context).scale(1) > 1.3) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          edit,
                          const SizedBox(height: AppSpacing.sm),
                          confirm,
                        ],
                      );
                    }
                    return Row(
                      children: [
                        Expanded(child: edit),
                        const SizedBox(width: AppSpacing.md),
                        Expanded(flex: 2, child: confirm),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Lower-priority mechanics stay available without competing with the payment.
class _ReviewTechnicalDetails extends StatefulWidget {
  const _ReviewTechnicalDetails({
    required this.pending,
    required this.outputCount,
    required this.change,
    this.approximateFiatChange,
  });

  final PendingTx pending;
  final int outputCount;
  final BigInt change;
  final String? approximateFiatChange;

  @override
  State<_ReviewTechnicalDetails> createState() =>
      _ReviewTechnicalDetailsState();
}

class _ReviewTechnicalDetailsState extends State<_ReviewTechnicalDetails> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return PCard(
      padding: EdgeInsets.zero,
      child: ExpansionTile(
        key: const Key('payment-review-technical-details'),
        onExpansionChanged: (expanded) => setState(() => _expanded = expanded),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        shape: const Border(),
        collapsedShape: const Border(),
        tilePadding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.xs,
        ),
        childrenPadding: const EdgeInsets.fromLTRB(
          AppSpacing.md,
          0,
          AppSpacing.md,
          AppSpacing.md,
        ),
        title: Text(
          'Technical details'.tr,
          style: PTypography.bodySmall(color: colors.textSecondary),
        ),
        trailing: AnimatedRotation(
          turns: _expanded ? 0.5 : 0,
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 180),
          child: PIcon(
            Icons.expand_more,
            size: 16,
            color: colors.textSecondary,
          ),
        ),
        children: [
          _DetailRow(label: 'Inputs'.tr, value: '${widget.pending.numInputs}'),
          const SizedBox(height: AppSpacing.md),
          _DetailRow(label: 'Outputs'.tr, value: '${widget.outputCount}'),
          const SizedBox(height: AppSpacing.md),
          _DetailRow(
            label: 'Expiry block'.tr,
            value: '${widget.pending.expiryHeight}',
          ),
          if (widget.change > BigInt.zero) ...[
            const SizedBox(height: AppSpacing.md),
            _DetailRow(
              label: 'Change (returned)'.tr,
              value: formatArrrAmount(widget.change),
              secondaryValue: widget.approximateFiatChange,
              valueColor: colors.textSecondary,
            ),
          ],
        ],
      ),
    );
  }
}

class _SelectionAwareCopyBlock extends StatefulWidget {
  const _SelectionAwareCopyBlock({required this.child, this.helperText});

  final Widget child;
  final String? helperText;

  @override
  State<_SelectionAwareCopyBlock> createState() =>
      _SelectionAwareCopyBlockState();
}

class _SelectionAwareCopyBlockState extends State<_SelectionAwareCopyBlock> {
  final SelectionListenerNotifier _selectionNotifier =
      SelectionListenerNotifier();
  bool _selectionActive = false;

  @override
  void initState() {
    super.initState();
    _selectionNotifier.addListener(_handleSelectionChanged);
  }

  @override
  void dispose() {
    _selectionNotifier
      ..removeListener(_handleSelectionChanged)
      ..dispose();
    super.dispose();
  }

  void _handleSelectionChanged() {
    if (!_selectionNotifier.registered) {
      return;
    }
    final details = _selectionNotifier.selection;
    final range = details.range;
    final nextActive = range != null && range.startOffset != range.endOffset;
    if (nextActive == _selectionActive || !mounted) {
      return;
    }
    setState(() => _selectionActive = nextActive);
  }

  @override
  Widget build(BuildContext context) {
    return SelectionArea(
      child: SelectionListener(
        selectionNotifier: _selectionNotifier,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AnimatedContainer(
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 140),
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.xs,
                vertical: AppSpacing.xxs,
              ),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(6),
                border: _selectionActive
                    ? Border.all(
                        color: AppColors.accentPrimary.withValues(alpha: 0.5),
                      )
                    : null,
              ),
              child: widget.child,
            ),
            if (_selectionActive) ...[
              const SizedBox(height: AppSpacing.xs),
              Text(
                widget.helperText ??
                    'Selection active. Press Ctrl+C (or Cmd+C) to copy.'.tr,
                style: AppTypography.caption.copyWith(
                  color: AppColors.textTertiary,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Detail row widget
class _DetailRow extends StatelessWidget {
  final String label;
  final String value;
  final Key? valueKey;
  final Color? valueColor;
  final String? secondaryValue;
  final bool prominent;

  const _DetailRow({
    required this.label,
    required this.value,
    this.valueKey,
    this.valueColor,
    this.secondaryValue,
    this.prominent = false,
  });

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final labelWidget = Text(
      label,
      style: prominent
          ? PTypography.labelMedium(color: colors.textSecondary)
          : PTypography.bodySmall(color: colors.textSecondary),
    );
    final valueStyle = prominent
        ? PTypography.heading3(color: colors.textPrimary).copyWith(
            height: 1.2,
            fontFeatures: const [ui.FontFeature.tabularFigures()],
          )
        : AppTypography.mono.copyWith(
            color: valueColor ?? colors.textPrimary,
            fontSize: 14,
            fontFeatures: const [ui.FontFeature.tabularFigures()],
          );
    return LayoutBuilder(
      builder: (context, constraints) {
        final stacked =
            constraints.maxWidth < 420 ||
            MediaQuery.textScalerOf(context).scale(1) > 1.3;
        final amounts = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: stacked
              ? CrossAxisAlignment.start
              : CrossAxisAlignment.end,
          children: [
            Text(
              value,
              key: valueKey,
              textAlign: stacked ? TextAlign.start : TextAlign.end,
              style: valueStyle,
            ),
            if (secondaryValue != null) ...[
              const SizedBox(height: AppSpacing.xs),
              Text(
                secondaryValue!,
                textAlign: stacked ? TextAlign.start : TextAlign.end,
                style: PTypography.caption(color: colors.textSecondary),
              ),
            ],
          ],
        );
        if (stacked) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              labelWidget,
              SizedBox(height: prominent ? AppSpacing.sm : AppSpacing.xs),
              amounts,
            ],
          );
        }
        return Row(
          crossAxisAlignment: prominent
              ? CrossAxisAlignment.center
              : CrossAxisAlignment.start,
          children: [
            Expanded(child: labelWidget),
            const SizedBox(width: AppSpacing.sm),
            // A loose Flexible only occupies the text's intrinsic width and
            // leaves unused space after it. Tight columns give every value the
            // same trailing edge, including the amount and its fiat estimate.
            Expanded(flex: prominent ? 2 : 1, child: amounts),
          ],
        );
      },
    );
  }
}

/// Sending step with progress stages
class _SendingStep extends StatelessWidget {
  final String stage;

  const _SendingStep({this.stage = 'Sending...'});

  @override
  Widget build(BuildContext context) {
    return PPageBody(
      maxWidth: 760,
      builder: (context, padding) => Center(
        child: SizedBox(
          width: double.infinity,
          child: SingleChildScrollView(
            padding: padding,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                // Animated progress indicator
                SizedBox(
                  width: 80,
                  height: 80,
                  child: Semantics(
                    label: 'Transaction send progress indicator'.tr,
                    value: stage,
                    liveRegion: true,
                    child: CircularProgressIndicator(
                      strokeWidth: 4,
                      valueColor: AlwaysStoppedAnimation<Color>(
                        AppColors.accentPrimary,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: AppSpacing.xxl),
                Semantics(
                  container: true,
                  liveRegion: true,
                  label: 'Transaction send stage'.tr,
                  value: stage,
                  child: Text(
                    stage,
                    style: AppTypography.h4.copyWith(
                      color: AppColors.textPrimary,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                Text(
                  'Please keep the app open.'.tr,
                  style: AppTypography.body.copyWith(
                    color: AppColors.textSecondary,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: AppSpacing.xl),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A remote rejection can suggest a rescan, but cannot authorize one or
/// establish which note was spent. Leave that decision to the scanner.
class _SpendConflictRecovery extends ConsumerStatefulWidget {
  const _SpendConflictRecovery({required this.walletId});

  final WalletId walletId;

  @override
  ConsumerState<_SpendConflictRecovery> createState() =>
      _SpendConflictRecoveryState();
}

class _SpendConflictRecoveryState
    extends ConsumerState<_SpendConflictRecovery> {
  bool _busy = false;

  Future<void> _confirm(int birthday) async {
    setState(() => _busy = true);
    try {
      final approved = await PDialog.show<bool>(
        context: context,
        title: 'Rescan now?'.tr,
        content: Text(
          'Rescan the wallet and check Activity before sending again.'.tr,
        ),
        actions: [
          PDialogAction(
            label: 'Cancel'.tr,
            variant: PButtonVariant.ghost,
            result: false,
          ),
          PDialogAction(label: 'Rescan'.tr, result: true),
        ],
      );
      if (approved != true ||
          !mounted ||
          !ref.read(appUnlockedProvider) ||
          ref.read(activeWalletProvider) != widget.walletId ||
          ref.read(activeWalletMetaProvider)?.birthdayHeight != birthday) {
        return;
      }
      // The backend lowers this bound to include every unspent note and
      // any required key replay. A birthday scan can be much longer.
      final status = await ref.refresh(syncStatusProvider.future);
      if (!mounted ||
          !ref.read(appUnlockedProvider) ||
          ref.read(activeWalletProvider) != widget.walletId ||
          ref.read(activeWalletMetaProvider)?.birthdayHeight != birthday) {
        return;
      }
      final height = status?.localHeight.toInt() ?? 0;
      await ref.read(rescanProvider)(height > birthday ? height : birthday);
      if (mounted && ref.read(activeWalletProvider) == widget.walletId) {
        context.go('/home');
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Rescan failed to start.'.tr)));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final wallet = ref.watch(activeWalletMetaProvider);
    if (wallet == null ||
        wallet.id != widget.walletId ||
        !ref.watch(appUnlockedProvider)) {
      return Text(
        'In Settings, go to Advanced and choose Rescan blockchain.'.tr,
      );
    }
    return PButton(
      text: 'Rescan blockchain'.tr,
      onPressed: _busy ? null : () => _confirm(wallet.birthdayHeight),
      size: PButtonSize.large,
    );
  }
}

/// Error step
class _ErrorStep extends StatelessWidget {
  final String error;
  final Widget action;

  const _ErrorStep({required this.error, required this.action});

  @override
  Widget build(BuildContext context) {
    return PPageBody(
      maxWidth: 760,
      builder: (context, padding) => Center(
        child: SizedBox(
          width: double.infinity,
          child: SingleChildScrollView(
            padding: padding,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                PIcon(Icons.error_outline, size: 64, color: AppColors.error),
                const SizedBox(height: AppSpacing.lg),
                Text(
                  'Send failed'.tr,
                  style: AppTypography.h3.copyWith(
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                Text(
                  error,
                  style: AppTypography.body.copyWith(
                    color: AppColors.textSecondary,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: AppSpacing.xxl),
                action,
              ],
            ),
          ),
        ),
      ),
    );
  }
}
