import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/tokens/colors.dart';
import '../../design/tokens/spacing.dart';
import '../../design/tokens/typography.dart';

/// Stashi Wallet Input Field
class PInput extends StatefulWidget {
  const PInput({
    this.controller,
    this.value,
    this.label,
    this.hint,
    this.helperText,
    this.errorText,
    this.prefixIcon,
    this.suffixIcon,
    this.obscureText = false,
    this.sensitive = false,
    this.enabled = true,
    this.readOnly = false,
    this.minLines,
    this.maxLines = 1,
    this.maxLength,
    this.autocorrect = true,
    this.enableSuggestions = true,
    this.enableInteractiveSelection = true,
    this.keyboardType,
    this.textInputAction,
    this.onChanged,
    this.onSubmitted,
    this.validator,
    this.inputFormatters,
    this.focusNode,
    this.autofocus = false,
    this.monospace = false,
    this.textAlignVertical,
    super.key,
  }) : assert(
         controller == null || value == null,
         'Cannot provide both controller and value',
       );

  final TextEditingController? controller;
  final String? value;
  final String? label;
  final String? hint;
  final String? helperText;
  final String? errorText;
  final Widget? prefixIcon;
  final Widget? suffixIcon;
  final bool obscureText;

  /// Keeps keyboard learning and text substitutions off, even while revealed.
  final bool sensitive;
  final bool enabled;
  final bool readOnly;
  final int? minLines;
  final int? maxLines;
  final int? maxLength;
  final bool autocorrect;
  final bool enableSuggestions;
  final bool enableInteractiveSelection;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final FormFieldValidator<String>? validator;
  final List<TextInputFormatter>? inputFormatters;
  final FocusNode? focusNode;
  final bool autofocus;
  final bool monospace;
  final TextAlignVertical? textAlignVertical;

  @override
  State<PInput> createState() => _PInputState();
}

class _PInputState extends State<PInput> {
  // Editable text must not read an ancestor ExpansionTile's bool from
  // PageStorage as if it were a saved scroll offset.
  final _scrollController = ScrollController(keepScrollOffset: false);
  late FocusNode _focusNode;
  bool _ownsFocusNode = false;
  late TextEditingController _internalController;
  bool _isInternalController = false;

  @override
  void initState() {
    super.initState();
    if (widget.focusNode != null) {
      _focusNode = widget.focusNode!;
    } else {
      _focusNode = FocusNode();
      _ownsFocusNode = true;
    }
    if (widget.controller == null && widget.value != null) {
      _internalController = TextEditingController(text: widget.value);
      _isInternalController = true;
    } else if (widget.controller == null) {
      _internalController = TextEditingController();
      _isInternalController = true;
    }
  }

  @override
  void didUpdateWidget(PInput oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_isInternalController && widget.value != oldWidget.value) {
      final newValue = widget.value ?? '';
      if (_internalController.text != newValue) {
        final selection = _internalController.selection;
        _internalController.value = TextEditingValue(
          text: newValue,
          selection: selection.isValid && selection.end <= newValue.length
              ? selection
              : TextSelection.collapsed(offset: newValue.length),
        );
      }
    }
    if (oldWidget.focusNode != widget.focusNode) {
      if (_ownsFocusNode) {
        _focusNode.dispose();
      }
      if (widget.focusNode != null) {
        _focusNode = widget.focusNode!;
        _ownsFocusNode = false;
      } else {
        _focusNode = FocusNode();
        _ownsFocusNode = true;
      }
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    if (_isInternalController) {
      _internalController.dispose();
    }
    if (_ownsFocusNode) {
      _focusNode.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final privateInput = widget.obscureText || widget.sensitive;
    final autocorrect = !privateInput && widget.autocorrect;
    final enableSuggestions = !privateInput && widget.enableSuggestions;
    final effectiveKeyboardType =
        widget.keyboardType ??
        (widget.obscureText ? TextInputType.visiblePassword : null);
    final textField = Semantics(
      label: widget.label,
      textField: true,
      enabled: widget.enabled,
      readOnly: widget.readOnly,
      child: TextField(
        scrollController: _scrollController,
        controller:
            widget.controller ??
            (_isInternalController ? _internalController : null),
        focusNode: _focusNode,
        obscureText: widget.obscureText,
        enabled: widget.enabled,
        readOnly: widget.readOnly,
        minLines: widget.minLines,
        maxLines: widget.maxLines,
        maxLength: widget.maxLength,
        autocorrect: autocorrect,
        enableSuggestions: enableSuggestions,
        enableInteractiveSelection: widget.enableInteractiveSelection,
        enableIMEPersonalizedLearning: !privateInput,
        smartDashesType: privateInput
            ? SmartDashesType.disabled
            : SmartDashesType.enabled,
        smartQuotesType: privateInput
            ? SmartQuotesType.disabled
            : SmartQuotesType.enabled,
        keyboardType: effectiveKeyboardType,
        textInputAction: widget.textInputAction,
        onChanged: widget.onChanged,
        onSubmitted: widget.onSubmitted,
        inputFormatters: widget.inputFormatters,
        autofocus: widget.autofocus,
        textAlignVertical:
            widget.textAlignVertical ??
            (widget.maxLines == 1 ? TextAlignVertical.center : null),
        style: widget.monospace
            ? PTypography.codeMedium(color: AppColors.of(context).textPrimary)
            : PTypography.bodyMedium(color: AppColors.of(context).textPrimary),
        cursorColor: AppColors.of(context).focusRing,
        decoration: InputDecoration(
          hintText: widget.hint,
          errorText: widget.errorText,
          prefixIcon: widget.prefixIcon,
          suffixIcon: widget.suffixIcon,
          filled: true,
          fillColor: widget.enabled
              ? AppColors.of(context).backgroundSurface
              : AppColors.of(context).backgroundBase,
        ),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.label != null) ...[
          ExcludeSemantics(
            child: Text(
              widget.label!,
              style: PTypography.labelMedium(
                color: AppColors.of(context).textSecondary,
              ),
            ),
          ),
          SizedBox(height: PSpacing.xs),
        ],
        textField,
        if (widget.helperText != null) ...[
          SizedBox(height: PSpacing.xxs),
          Text(
            widget.helperText!,
            style: PTypography.caption(
              color: AppColors.of(context).textTertiary,
            ),
          ),
        ],
      ],
    );
  }
}
