import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/i18n/arb_text_localizer.dart';
import '../../design/tokens/colors.dart';
import '../../design/tokens/spacing.dart';
import '../atoms/p_icon.dart';
import '../atoms/p_input.dart';
import 'p_help.dart';

/// Prefix recognition only. The native importer validates the full key.
enum ViewingKeyInputMatch { empty, unrecognized, saplingPrefix, ironwoodPrefix }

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
    super.key,
  });

  final TextEditingController saplingController;
  final TextEditingController ironwoodController;

  @override
  State<ViewingKeyFields> createState() => _ViewingKeyFieldsState();
}

class _ViewingKeyFieldsState extends State<ViewingKeyFields> {
  late final TextEditingController _controller;
  ViewingKeyInputMatch _match = ViewingKeyInputMatch.empty;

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
    if (notify && _match != prefixMatch) {
      setState(() => _match = prefixMatch);
    } else {
      _match = prefixMatch;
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
