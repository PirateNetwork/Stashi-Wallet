import 'package:flutter/foundation.dart';

import '../../core/i18n/arb_text_localizer.dart';

/// Additional fee per extra output in arrrtoshis.
const int kAdditionalOutputFeeArrrtoshis = 5000;

enum FeePreset { low, standard, high, custom }

extension FeePresetLabel on FeePreset {
  String get label {
    switch (this) {
      case FeePreset.low:
        return 'Low'.tr;
      case FeePreset.standard:
        return 'Standard'.tr;
      case FeePreset.high:
        return 'High'.tr;
      case FeePreset.custom:
        return 'Custom'.tr;
    }
  }
}

@immutable
class SendFeeSelection {
  const SendFeeSelection({
    required this.preset,
    required this.feeArrrtoshis,
    required this.customFeeArrrtoshis,
  });

  final FeePreset preset;
  final int feeArrrtoshis;
  final int? customFeeArrrtoshis;
}

@immutable
class SendFeeState {
  const SendFeeState({
    this.selectedFeeArrrtoshis = 10000,
    this.defaultFeeArrrtoshis = 10000,
    this.baseMinFeeArrrtoshis = 10000,
    this.minFeeArrrtoshis = 0,
    this.baseFeeArrrtoshis = 10000,
    this.maxFeeArrrtoshis = 1000000,
    this.preset = FeePreset.standard,
    this.customFeeArrrtoshis,
  });

  final int selectedFeeArrrtoshis;
  final int defaultFeeArrrtoshis;

  /// Recommended floor for presets; custom fees use [minFeeArrrtoshis].
  final int baseMinFeeArrrtoshis;
  final int minFeeArrrtoshis;
  final int baseFeeArrrtoshis;
  final int maxFeeArrrtoshis;
  final FeePreset preset;
  final int? customFeeArrrtoshis;

  double get selectedFeeArrr => feeArrrFromArrrtoshis(selectedFeeArrrtoshis);

  int feeForPreset(FeePreset preset) {
    final fee = feeForPresetWithBase(preset, baseFeeArrrtoshis);
    return clampFee(
      fee,
      minFee: preset == FeePreset.custom ? minFeeArrrtoshis : baseFeeArrrtoshis,
    );
  }

  int clampFee(int fee, {int? minFee, int? maxFee}) {
    final minValue = minFee ?? minFeeArrrtoshis;
    final maxValue = maxFee ?? maxFeeArrrtoshis;
    return fee.clamp(minValue, maxValue);
  }

  SendFeeState withFeeInfo({
    required int defaultFeeArrrtoshis,
    required int baseMinFeeArrrtoshis,
    required int minFeeArrrtoshis,
    required int maxFeeArrrtoshis,
  }) {
    return SendFeeState(
      selectedFeeArrrtoshis: selectedFeeArrrtoshis,
      defaultFeeArrrtoshis: defaultFeeArrrtoshis,
      baseMinFeeArrrtoshis: baseMinFeeArrrtoshis,
      minFeeArrrtoshis: minFeeArrrtoshis,
      baseFeeArrrtoshis: baseFeeArrrtoshis,
      maxFeeArrrtoshis: maxFeeArrrtoshis,
      preset: preset,
      customFeeArrrtoshis: customFeeArrrtoshis,
    );
  }

  SendFeeState applySelection(SendFeeSelection selection) {
    return SendFeeState(
      selectedFeeArrrtoshis: selection.feeArrrtoshis,
      defaultFeeArrrtoshis: defaultFeeArrrtoshis,
      baseMinFeeArrrtoshis: baseMinFeeArrrtoshis,
      minFeeArrrtoshis: minFeeArrrtoshis,
      baseFeeArrrtoshis: baseFeeArrrtoshis,
      maxFeeArrrtoshis: maxFeeArrrtoshis,
      preset: selection.preset,
      customFeeArrrtoshis: selection.customFeeArrrtoshis,
    );
  }

  SendFeeState withSelectedFeeArrrtoshis(int feeArrrtoshis) {
    return SendFeeState(
      selectedFeeArrrtoshis: feeArrrtoshis,
      defaultFeeArrrtoshis: defaultFeeArrrtoshis,
      baseMinFeeArrrtoshis: baseMinFeeArrrtoshis,
      minFeeArrrtoshis: minFeeArrrtoshis,
      baseFeeArrrtoshis: baseFeeArrrtoshis,
      maxFeeArrrtoshis: maxFeeArrrtoshis,
      preset: preset,
      customFeeArrrtoshis: customFeeArrrtoshis,
    );
  }

  SendFeeState recalculate({required int recipientCount}) {
    final presetMinFee = _currentMinFeeArrrtoshis(
      recipientCount: recipientCount,
    );
    final baseFee = _currentBaseFeeArrrtoshis(
      recipientCount: recipientCount,
      minFee: presetMinFee,
    );
    var selectedFee = preset == FeePreset.custom
        ? (customFeeArrrtoshis ?? selectedFeeArrrtoshis)
        : feeForPresetWithBase(preset, baseFee);
    selectedFee = clampFee(
      selectedFee,
      minFee: preset == FeePreset.custom ? minFeeArrrtoshis : presetMinFee,
      maxFee: maxFeeArrrtoshis,
    );

    return SendFeeState(
      selectedFeeArrrtoshis: selectedFee,
      defaultFeeArrrtoshis: defaultFeeArrrtoshis,
      baseMinFeeArrrtoshis: baseMinFeeArrrtoshis,
      minFeeArrrtoshis: minFeeArrrtoshis,
      baseFeeArrrtoshis: baseFee,
      maxFeeArrrtoshis: maxFeeArrrtoshis,
      preset: preset,
      customFeeArrrtoshis: preset == FeePreset.custom
          ? selectedFee
          : customFeeArrrtoshis,
    );
  }

  int feeForPresetWithBase(FeePreset preset, int baseFee) {
    switch (preset) {
      case FeePreset.low:
        return (baseFee * 0.5).round();
      case FeePreset.standard:
        return baseFee;
      case FeePreset.high:
        return baseFee * 2;
      case FeePreset.custom:
        return customFeeArrrtoshis ?? baseFee;
    }
  }

  int _currentMinFeeArrrtoshis({required int recipientCount}) {
    final fee =
        baseMinFeeArrrtoshis +
        (_extraOutputCount(recipientCount) * kAdditionalOutputFeeArrrtoshis);
    return fee.clamp(baseMinFeeArrrtoshis, maxFeeArrrtoshis);
  }

  int _currentBaseFeeArrrtoshis({
    required int recipientCount,
    required int minFee,
  }) {
    final fee =
        defaultFeeArrrtoshis +
        (_extraOutputCount(recipientCount) * kAdditionalOutputFeeArrrtoshis);
    return fee.clamp(minFee, maxFeeArrrtoshis);
  }

  int _extraOutputCount(int recipientCount) {
    if (recipientCount <= 1) return 0;
    return recipientCount - 1;
  }
}

double feeArrrFromArrrtoshis(int feeArrrtoshis) {
  return feeArrrtoshis / 100000000.0;
}

String formatFeeArrrtoshis(int feeArrrtoshis) {
  return '${feeArrrFromArrrtoshis(feeArrrtoshis).toStringAsFixed(8)} ARRR';
}

/// Parse an ARRR fee exactly, without floating-point rounding or truncation.
int? parseFeeArrrtoshis(String raw) {
  final text = raw.trim();
  if (!RegExp(r'^(?:\d+(?:\.\d{0,8})?|\.\d{1,8})$').hasMatch(text)) {
    return null;
  }
  final parts = text.split('.');
  final whole = parts[0].isEmpty ? BigInt.zero : BigInt.parse(parts[0]);
  final fractional = parts.length == 1 ? '' : parts[1];
  final atomic =
      whole * BigInt.from(100000000) +
      BigInt.parse(fractional.padRight(8, '0'));
  // Fees larger than the wallet's safety limit are rejected by the selector.
  // Avoid converting arbitrarily large pasted numbers to a platform int.
  if (atomic > BigInt.from(0x7fffffffffffffff)) return null;
  return atomic.toInt();
}
