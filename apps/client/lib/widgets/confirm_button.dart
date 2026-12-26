import 'dart:async';
import 'package:material_ui/material_ui.dart';
import '../theme/app_theme.dart';

/// Two-tap confirmation button for secondary destructive actions.
/// First tap arms the button and switches to a red highlighted capsule;
/// a second tap within 4 seconds executes [onPressed]. Losing focus or
/// waiting 4 seconds automatically resets to the idle state.
class ConfirmButton extends StatefulWidget {
  final String label;
  final String confirmLabel;
  final FutureOr<void> Function()? onPressed;
  final IconData? icon;
  final bool outlined;
  final bool compact;
  final bool iconOnly;
  final String? tooltip;
  final Color? idleColor;
  final Color? armedColor;
  final Key? buttonKey;

  const ConfirmButton({
    super.key,
    required this.label,
    this.confirmLabel = '再次点击确认',
    required this.onPressed,
    this.icon,
    this.outlined = true,
    this.compact = false,
    this.iconOnly = false,
    this.tooltip,
    this.idleColor,
    this.armedColor,
    this.buttonKey,
  });

  @override
  State<ConfirmButton> createState() => _ConfirmButtonState();
}

class _ConfirmButtonState extends State<ConfirmButton> {
  bool _armed = false;
  bool _busy = false;
  Timer? _resetTimer;
  final FocusNode _focusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_onFocusChanged);
  }

  void _onFocusChanged() {
    if (!_focusNode.hasFocus) _reset();
  }

  @override
  void dispose() {
    _resetTimer?.cancel();
    _focusNode.removeListener(_onFocusChanged);
    _focusNode.dispose();
    super.dispose();
  }

  void _reset() {
    _resetTimer?.cancel();
    if (mounted && _armed) {
      setState(() => _armed = false);
    }
  }

  void _arm() {
    _resetTimer?.cancel();
    setState(() => _armed = true);
    _resetTimer = Timer(const Duration(seconds: 4), _reset);
  }

  Future<void> _handleTap() async {
    if (_busy || widget.onPressed == null) return;
    if (!_armed) {
      _arm();
      return;
    }
    _resetTimer?.cancel();
    setState(() {
      _armed = false;
      _busy = true;
    });
    try {
      await widget.onPressed!();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final lc = context.ledgerColors;
    final cs = Theme.of(context).colorScheme;
    final enabled = widget.onPressed != null && !_busy;
    final armedColor = widget.armedColor ?? lc.expense;
    final onArmed = cs.onError;
    final iconSize = widget.compact ? 16.0 : 17.0;

    final child = _busy
        ? SizedBox(
            width: iconSize,
            height: iconSize,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: _armed ? onArmed : null,
            ),
          )
        : widget.iconOnly && !_armed
        ? Icon(widget.icon ?? Icons.delete_outline_rounded,
            size: iconSize, color: widget.idleColor ?? lc.expense)
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.icon != null && !widget.iconOnly) ...[
                Icon(
                  widget.icon,
                  size: iconSize,
                  color: _armed
                      ? onArmed
                      : (widget.idleColor ??
                          (widget.outlined ? lc.expense : cs.primary)),
                ),
                const SizedBox(width: 6),
              ],
              Flexible(
                child: Text(
                  _armed ? widget.confirmLabel : widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          );

    final padding = widget.compact
        ? const EdgeInsets.symmetric(horizontal: 8, vertical: 6)
        : const EdgeInsets.symmetric(horizontal: 12, vertical: 8);
    final minimumSize = widget.compact ? const Size(0, 32) : const Size(0, 36);

    Widget button;
    if (widget.iconOnly && !_armed) {
      button = IconButton(
        key: widget.buttonKey,
        tooltip: widget.tooltip ?? widget.label,
        focusNode: _focusNode,
        visualDensity: VisualDensity.compact,
        onPressed: enabled ? _handleTap : null,
        icon: child,
      );
    } else {
      final style = ButtonStyle(
        visualDensity: widget.compact
            ? VisualDensity.compact
            : VisualDensity.standard,
        minimumSize: WidgetStatePropertyAll(minimumSize),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: WidgetStatePropertyAll(padding),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ),
        backgroundColor: _armed ? WidgetStatePropertyAll(armedColor) : null,
        foregroundColor: _armed
            ? WidgetStatePropertyAll(onArmed)
            : WidgetStatePropertyAll(
                widget.idleColor ??
                    (widget.outlined ? lc.expense : cs.primary),
              ),
        side: _armed
            ? WidgetStatePropertyAll(BorderSide(color: armedColor))
            : null,
      );
      button = widget.outlined
          ? OutlinedButton(
              key: widget.buttonKey,
              focusNode: _focusNode,
              onPressed: enabled ? _handleTap : null,
              style: style,
              child: child,
            )
          : TextButton(
              key: widget.buttonKey,
              focusNode: _focusNode,
              onPressed: enabled ? _handleTap : null,
              style: style,
              child: child,
            );
    }

    return Focus(
      canRequestFocus: false,
      onFocusChange: (focused) {
        if (!focused) _reset();
      },
      child: button,
    );
  }
}
