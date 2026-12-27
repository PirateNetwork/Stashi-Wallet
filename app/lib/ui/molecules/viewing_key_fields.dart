import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/i18n/arb_text_localizer.dart';
import '../../design/tokens/colors.dart';
import '../../design/tokens/spacing.dart';
import '../atoms/p_icon.dart';
import '../atoms/p_input.dart';
import 'p_help.dart';

/// Recognition and validation state for a pasted or typed viewing key.
enum ViewingKeyInputMatch {
  /// No input entered yet.
  empty,

  /// Non-empty input that does not match a recognized Sapling or Ironwood prefix.
  unrecognized,

  /// Input begins with a recognized Sapling viewing key prefix (not yet validated natively).
  saplingPrefix,

  /// Input begins with a recognized Ironwood viewing key prefix (not yet validated natively).
  ironwoodPrefix,

  /// Input was validated by the native parser as a Sapling viewing key.
  validatedSapling,

  /// Input was validated by the native parser as an Ironwood viewing key.
  validatedIronwood,
}

/// Classifies the prefix of [rawInput] without claiming full native validation.
///
/// Purpose: Distinguishes empty, unrecognized/incomplete, and recognized Sapling
/// or Ironwood viewing key prefixes while leaving authoritative parsing to the
/// native validator on import.
ViewingKeyInputMatch detectViewingKeyPrefix(String rawInput) {
  final trimmed = rawInput.trim();
  if (trimmed.isEmpty) return ViewingKeyInputMatch.empty;
  final lower = trimmed.toLowerCase();
  if (lower.startsWith('pirate-extended-viewing-key1') ||
      lower.startsWith('pirate-test-extended-viewing-key1') ||
      lower.startsWith('pirate-regtest-extended-viewing-key1')) {
    return ViewingKeyInputMatch.ironwoodPrefix;
  }
  if (lower.startsWith('zxviews1') ||
      lower.startsWith('zxviewtestsapling1') ||
      lower.startsWith('zxviewregtestsapling1')) {
    return ViewingKeyInputMatch.saplingPrefix;
  }
  return ViewingKeyInputMatch.unrecognized;
}

/// The same supported viewing-key formats in setup and wallet management.
class ViewingKeyFields extends StatefulWidget {
  const ViewingKeyFields({
    required this.saplingController,
    required this.ironwoodController,
    this.nativeValidator,
    super.key,
  });

  final TextEditingController saplingController;
  final TextEditingController ironwoodController;

  /// Optional authoritative native parser hook. When it returns
  /// [ViewingKeyInputMatch.validatedSapling] or
  /// [ViewingKeyInputMatch.validatedIronwood], the helper upgrades from a prefix
  /// hint to a validated indicator; otherwise the native parser remains
  /// authoritative on submit.
  final Future<ViewingKeyInputMatch?> Function(String input)? nativeValidator;

  @override
  State<ViewingKeyFields> createState() => _ViewingKeyFieldsState();
}

class _ViewingKeyFieldsState extends State<ViewingKeyFields> {
  late final TextEditingController _controller;
  ViewingKeyInputMatch _match = ViewingKeyInputMatch.empty;
  int _validationSeq = 0;

  @override
  void initState() {
    super.initState();
    final initialText = widget.ironwoodController.text.isNotEmpty
        ? widget.ironwoodController.text
        : widget.saplingController.text;
    _controller = TextEditingController(text: initialText)
      ..addListener(_detectPool);
    _applyDetection(initialText, notify: false);
  }

  void _detectPool() {
    _applyDetection(_controller.text, notify: true);
  }

  void _applyDetection(String raw, {required bool notify}) {
    final text = raw.trim();
    final prefixMatch = detectViewingKeyPrefix(text);
    final isIronwood = prefixMatch == ViewingKeyInputMatch.ironwoodPrefix;
    // Unknown formats still reach the native validator; never discard input.
    widget.saplingController.text = isIronwood ? '' : text;
    widget.ironwoodController.text = isIronwood ? text : '';
    _match = prefixMatch;
    final seq = ++_validationSeq;
    if (notify && mounted) {
      setState(() {});
    }

    final validator = widget.nativeValidator;
    if (validator != null && text.isNotEmpty) {
      unawaited(_runNativeValidation(validator, text, seq));
    }
  }

  Future<void> _runNativeValidation(
    Future<ViewingKeyInputMatch?> Function(String input) validator,
    String text,
    int seq,
  ) async {
    try {
      final result = await validator(text);
      if (!mounted || seq != _validationSeq) return;
      if (result == ViewingKeyInputMatch.validatedIronwood) {
        widget.saplingController.text = '';
        widget.ironwoodController.text = text;
        setState(() => _match = result!);
      } else if (result == ViewingKeyInputMatch.validatedSapling) {
        widget.saplingController.text = text;
        widget.ironwoodController.text = '';
        setState(() => _match = result!);
      }
    } catch (_) {
      // Keep neutral/prefix helper text; native import parser stays authoritative.
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String _helperText() => switch (_match) {
    ViewingKeyInputMatch.empty =>
      'Sapling starts with zxviews1… · Ironwood starts with pirate-extended-viewing-key1…'
          .tr,
    ViewingKeyInputMatch.unrecognized =>
      'Enter a complete Sapling (zxviews1…) or Ironwood (pirate-extended-viewing-key1…) viewing key. Format is verified on import.'
          .tr,
    ViewingKeyInputMatch.saplingPrefix =>
      'Sapling viewing key prefix recognized. Full validation runs on import.'
          .tr,
    ViewingKeyInputMatch.ironwoodPrefix =>
      'Ironwood viewing key prefix recognized. Full validation runs on import.'
          .tr,
    ViewingKeyInputMatch.validatedSapling => 'Validated Sapling viewing key.'.tr,
    ViewingKeyInputMatch.validatedIronwood =>
      'Validated Ironwood viewing key.'.tr,
  };

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      PHelpLabel(
        label: 'Viewing key'.tr,
        help: 'Sapling: zxviews1…\nIronwood: pirate-extended-viewing-key1…'.tr,
      ),
      const SizedBox(height: PSpacing.xs),
      _field(
        context,
        _controller,
        'Enter a Sapling or Ironwood viewing key'.tr,
      ),
    ],
  );

  Widget _field(
    BuildContext context,
    TextEditingController controller,
    String hint,
  ) => PInput(
    controller: controller,
    hint: hint,
    helperText: _helperText(),
    sensitive: true,
    maxLines: 3,
    suffixIcon: IconButton(
      tooltip: 'Paste from clipboard'.tr,
      icon: const PIcon(Icons.content_paste),
      color: AppColors.textSecondary,
      onPressed: () async {
        final value = await Clipboard.getData(Clipboard.kTextPlain);
        if (context.mounted && value?.text != null) {
          controller.text = value!.text!.trim();
        }
      },
    ),
  );
}
