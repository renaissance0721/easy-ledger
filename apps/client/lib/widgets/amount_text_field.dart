import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Shared numeric input field for money amounts and exchange rates.
///
/// Key UX guarantees:
/// - Never relies on literal `'0.00'` pre-filled text (use `hintText: '0.00'`).
/// - When pre-filled with an existing value (edit / settle / refund / rate),
///   gaining focus automatically selects all text so typing immediately replaces
///   the old number instead of appending to the end (e.g. no `22.0023.5`).
/// - Subsequent taps while already focused behave normally for cursor edits.
/// - Enforces clean numeric formatting (digits, single decimal point, optional `-`).
/// - Shows a compact clear (`×`) button while focused & non-empty unless a custom
///   `suffixIcon` is supplied.
class AmountTextField extends StatefulWidget {
  final TextEditingController controller;
  final FocusNode? focusNode;
  final String? labelText;
  final String? hintText;
  final String? prefixText;
  final String? helperText;
  final String? errorText;
  final Widget? suffixIcon;
  final bool enabled;
  final bool autofocus;
  final bool allowSigned;
  final int maxDecimals;
  final bool selectAllOnFocus;
  final bool showClearButton;
  final bool isDense;
  final TextStyle? style;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final TextInputAction? textInputAction;

  const AmountTextField({
    super.key,
    required this.controller,
    this.focusNode,
    this.labelText,
    this.hintText,
    this.prefixText,
    this.helperText,
    this.errorText,
    this.suffixIcon,
    this.enabled = true,
    this.autofocus = false,
    this.allowSigned = false,
    this.maxDecimals = 2,
    this.selectAllOnFocus = true,
    this.showClearButton = true,
    this.isDense = false,
    this.style,
    this.onChanged,
    this.onSubmitted,
    this.textInputAction,
  });

  /// Returns `true` when [raw] is empty or numerically zero (e.g. `0`, `0.00`, `-0.00`).
  static bool isBlankOrZero(String raw) {
    final s = raw.trim();
    if (s.isEmpty) return true;
    final n = double.tryParse(s);
    return n != null && n == 0;
  }

  /// Normalizes an optional amount string; empty becomes `'0.00'`.
  static String normalizeOrZero(String raw) {
    final s = raw.trim();
    return s.isEmpty ? '0.00' : s;
  }

  @override
  State<AmountTextField> createState() => _AmountTextFieldState();
}

class _AmountTextFieldState extends State<AmountTextField> {
  FocusNode? _ownedFocusNode;
  bool _hadFocus = false;
  bool _selectAllOnNextTap = false;

  FocusNode get _focusNode => widget.focusNode ?? _ownedFocusNode!;

  @override
  void initState() {
    super.initState();
    if (widget.focusNode == null) {
      _ownedFocusNode = FocusNode();
    }
    _focusNode.addListener(_handleFocusChange);
    widget.controller.addListener(_handleTextChange);
  }

  @override
  void didUpdateWidget(covariant AmountTextField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode != widget.focusNode) {
      (oldWidget.focusNode ?? _ownedFocusNode)
          ?.removeListener(_handleFocusChange);
      if (widget.focusNode != null) {
        _ownedFocusNode?.dispose();
        _ownedFocusNode = null;
      } else {
        _ownedFocusNode ??= FocusNode();
      }
      _focusNode.addListener(_handleFocusChange);
    }
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_handleTextChange);
      widget.controller.addListener(_handleTextChange);
    }
  }

  @override
  void dispose() {
    _focusNode.removeListener(_handleFocusChange);
    widget.controller.removeListener(_handleTextChange);
    _ownedFocusNode?.dispose();
    super.dispose();
  }

  void _handleTextChange() {
    if (mounted) setState(() {});
  }

  void _handleFocusChange() {
    final hasFocus = _focusNode.hasFocus;
    if (hasFocus && !_hadFocus && widget.selectAllOnFocus) {
      _selectAllOnNextTap = true;
      _scheduleSelectAll();
    } else if (!hasFocus) {
      _selectAllOnNextTap = false;
    }
    _hadFocus = hasFocus;
    if (mounted) setState(() {});
  }

  void _scheduleSelectAll() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_focusNode.hasFocus) return;
      final text = widget.controller.text;
      if (text.isNotEmpty) {
        widget.controller.selection = TextSelection(
          baseOffset: 0,
          extentOffset: text.length,
        );
      }
    });
  }

  void _handleTap() {
    if (_selectAllOnNextTap && widget.selectAllOnFocus) {
      _selectAllOnNextTap = false;
      _scheduleSelectAll();
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget? effectiveSuffix = widget.suffixIcon;
    if (effectiveSuffix == null &&
        widget.showClearButton &&
        widget.enabled &&
        _focusNode.hasFocus &&
        widget.controller.text.isNotEmpty) {
      effectiveSuffix = IconButton(
        tooltip: '清空',
        icon: const Icon(Icons.cancel_rounded, size: 18),
        onPressed: () {
          widget.controller.clear();
          widget.onChanged?.call('');
        },
      );
    }

    return TextField(
      controller: widget.controller,
      focusNode: _focusNode,
      enabled: widget.enabled,
      autofocus: widget.autofocus,
      style: widget.style,
      textInputAction: widget.textInputAction,
      keyboardType: TextInputType.numberWithOptions(
        decimal: widget.maxDecimals > 0,
        signed: widget.allowSigned,
      ),
      inputFormatters: [
        _DecimalInputFormatter(
          allowSigned: widget.allowSigned,
          maxDecimals: widget.maxDecimals,
        ),
      ],
      onTap: _handleTap,
      onChanged: widget.onChanged,
      onSubmitted: widget.onSubmitted,
      decoration: InputDecoration(
        labelText: widget.labelText,
        hintText: widget.hintText,
        prefixText: widget.prefixText,
        helperText: widget.helperText,
        errorText: widget.errorText,
        suffixIcon: effectiveSuffix,
        isDense: widget.isDense,
      ),
    );
  }
}

class _DecimalInputFormatter extends TextInputFormatter {
  final bool allowSigned;
  final int maxDecimals;

  const _DecimalInputFormatter({
    required this.allowSigned,
    required this.maxDecimals,
  });

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final text = newValue.text;
    if (text.isEmpty) return newValue;
    if (allowSigned && text == '-') return newValue;

    final pattern = maxDecimals == 0
        ? (allowSigned ? RegExp(r'^-?\d*$') : RegExp(r'^\d*$'))
        : (allowSigned
            ? RegExp('^\\-?\\d*(\\.\\d{0,$maxDecimals})?\$')
            : RegExp('^\\d*(\\.\\d{0,$maxDecimals})?\$'));

    if (!pattern.hasMatch(text)) {
      return oldValue;
    }
    return newValue;
  }
}
