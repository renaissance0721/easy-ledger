import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import '../theme/app_theme.dart';

/// Controller allowing external code to open/close an [AnchoredPopover].
class AnchoredPopoverController {
  VoidCallback? _open;
  VoidCallback? _close;
  VoidCallback? _toggle;
  bool Function()? _isShowing;

  bool get isShowing => _isShowing?.call() ?? false;

  void open() => _open?.call();
  void close() => _close?.call();
  void toggle() => _toggle?.call();

  void _attach({
    required VoidCallback open,
    required VoidCallback close,
    required VoidCallback toggle,
    required bool Function() isShowing,
  }) {
    _open = open;
    _close = close;
    _toggle = toggle;
    _isShowing = isShowing;
  }

  void _detach() {
    _open = null;
    _close = null;
    _toggle = null;
    _isShowing = null;
  }
}

/// Anchored floating popover that opens strictly BELOW its anchor widget (never covering
/// the anchor and never pushing content beneath it). Automatically adapts height to
/// remaining screen space and flips upward only when bottom space is critically tight.
class AnchoredPopover extends StatefulWidget {
  final AnchoredPopoverController? controller;
  final double maxHeight;
  final double? minWidth;
  final double? maxWidth;
  final bool alignEnd;
  final Key? panelKey;
  final VoidCallback? onOpenChanged;
  final Widget Function(BuildContext context, bool isOpen, VoidCallback toggle)
      anchorBuilder;
  final Widget Function(BuildContext context, VoidCallback close) panelBuilder;

  const AnchoredPopover({
    super.key,
    this.controller,
    this.maxHeight = 280,
    this.minWidth,
    this.maxWidth,
    this.alignEnd = false,
    this.panelKey,
    this.onOpenChanged,
    required this.anchorBuilder,
    required this.panelBuilder,
  });

  @override
  State<AnchoredPopover> createState() => _AnchoredPopoverState();
}

class _AnchoredPopoverState extends State<AnchoredPopover> {
  final OverlayPortalController _portalCtrl = OverlayPortalController();
  final LayerLink _layerLink = LayerLink();
  final GlobalKey _anchorKey = GlobalKey();

  double _panelWidth = 240;
  double _panelMaxHeight = 260;
  bool _openAbove = false;
  double _dxShift = 0;

  @override
  void initState() {
    super.initState();
    widget.controller?._attach(
      open: _open,
      close: _close,
      toggle: _toggle,
      isShowing: () => _portalCtrl.isShowing,
    );
  }

  @override
  void didUpdateWidget(covariant AnchoredPopover oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller?._detach();
      widget.controller?._attach(
        open: _open,
        close: _close,
        toggle: _toggle,
        isShowing: () => _portalCtrl.isShowing,
      );
    }
  }

  @override
  void dispose() {
    widget.controller?._detach();
    super.dispose();
  }

  void _measureAndPosition() {
    final render = _anchorKey.currentContext?.findRenderObject();
    if (render is! RenderBox || !render.hasSize) return;
    final mq = MediaQuery.of(context);
    final screen = mq.size;
    final topPad = mq.padding.top + 12;
    final bottomPad = mq.viewInsets.bottom + mq.padding.bottom + 14;
    final origin = render.localToGlobal(Offset.zero);
    final anchorSize = render.size;

    final availBelow = screen.height - bottomPad - (origin.dy + anchorSize.height) - 6;
    final availAbove = origin.dy - topPad - 6;

    final flipUp = availBelow < 150 && availAbove > availBelow;
    final rawAvail = flipUp ? availAbove : availBelow;
    final resolvedMaxH = math.max(110.0, math.min(widget.maxHeight, rawAvail));

    final maxAllowedW = math.min(
      widget.maxWidth ?? (screen.width - 24),
      screen.width - 24,
    );
    final desiredW = math.max(anchorSize.width, widget.minWidth ?? 0);
    final resolvedW = math.min(desiredW, maxAllowedW);

    double dx = widget.alignEnd ? (anchorSize.width - resolvedW) : 0;
    final rightEdge = origin.dx + dx + resolvedW;
    if (rightEdge > screen.width - 12) {
      dx = (screen.width - 12) - origin.dx - resolvedW;
    }
    if (origin.dx + dx < 12) {
      dx = 12 - origin.dx;
    }

    _panelWidth = resolvedW;
    _panelMaxHeight = resolvedMaxH;
    _openAbove = flipUp;
    _dxShift = dx;
  }

  void _open() {
    if (_portalCtrl.isShowing) return;
    FocusManager.instance.primaryFocus?.unfocus();
    _measureAndPosition();
    _portalCtrl.show();
    setState(() {});
    widget.onOpenChanged?.call();
  }

  void _close() {
    if (!_portalCtrl.isShowing) return;
    _portalCtrl.hide();
    if (mounted) {
      setState(() {});
      widget.onOpenChanged?.call();
    }
  }

  void _toggle() {
    if (_portalCtrl.isShowing) {
      _close();
    } else {
      _open();
    }
  }

  @override
  Widget build(BuildContext context) {
    final lc = context.ledgerColors;
    final cs = Theme.of(context).colorScheme;
    final cardColor = Theme.of(context).cardTheme.color ?? cs.surface;

    return OverlayPortal(
      controller: _portalCtrl,
      overlayChildBuilder: (overlayCtx) {
        return Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: _close,
              ),
            ),
            CompositedTransformFollower(
              link: _layerLink,
              showWhenUnlinked: false,
              targetAnchor:
                  _openAbove ? Alignment.topLeft : Alignment.bottomLeft,
              followerAnchor:
                  _openAbove ? Alignment.bottomLeft : Alignment.topLeft,
              offset: Offset(_dxShift, _openAbove ? -6 : 6),
              child: TweenAnimationBuilder<double>(
                tween: Tween(begin: 0.0, end: 1.0),
                duration: const Duration(milliseconds: 140),
                curve: Curves.easeOutCubic,
                builder: (_, t, child) => Opacity(
                  opacity: t,
                  child: Transform.translate(
                    offset: Offset(0, (_openAbove ? 6 : -6) * (1 - t)),
                    child: child,
                  ),
                ),
                child: SizedBox(
                  width: _panelWidth,
                  child: Material(
                    key: widget.panelKey,
                    elevation: 10,
                    shadowColor: Colors.black.withValues(alpha: 0.14),
                    color: cardColor,
                    surfaceTintColor: Colors.transparent,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: BorderSide(color: lc.borderSubtle),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxHeight: _panelMaxHeight),
                      child: widget.panelBuilder(overlayCtx, _close),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
      child: CompositedTransformTarget(
        link: _layerLink,
        child: KeyedSubtree(
          key: _anchorKey,
          child: widget.anchorBuilder(context, _portalCtrl.isShowing, _toggle),
        ),
      ),
    );
  }
}

/// Option model for [AnchoredDropdownField].
class AnchoredOption<T> {
  final T value;
  final String label;
  final Widget? leading;
  final String? subtitle;
  final Key? key;

  const AnchoredOption({
    required this.value,
    required this.label,
    this.leading,
    this.subtitle,
    this.key,
  });
}

/// Unified floating downward-anchored dropdown field replacing native dropdown fields.
/// Never covers its anchor input box and never pushes form content below it.
class AnchoredDropdownField<T> extends StatelessWidget {
  final T? value;
  final List<AnchoredOption<T>> options;
  final ValueChanged<T?>? onChanged;
  final InputDecoration? decoration;
  final bool enabled;
  final double maxMenuHeight;
  final double? minMenuWidth;
  final Key? toggleKey;
  final Key? panelKey;

  const AnchoredDropdownField({
    super.key,
    required this.value,
    required this.options,
    required this.onChanged,
    this.decoration,
    this.enabled = true,
    this.maxMenuHeight = 260,
    this.minMenuWidth,
    this.toggleKey,
    this.panelKey,
  });

  @override
  Widget build(BuildContext context) {
    final lc = context.ledgerColors;
    final cs = Theme.of(context).colorScheme;
    final isEnabled = enabled && onChanged != null;

    AnchoredOption<T>? selectedOpt;
    for (final o in options) {
      if (o.value == value) {
        selectedOpt = o;
        break;
      }
    }

    final baseDeco = decoration ?? const InputDecoration();
    final isDense = baseDeco.isDense ?? false;

    return AnchoredPopover(
      maxHeight: maxMenuHeight,
      minWidth: minMenuWidth,
      panelKey: panelKey,
      anchorBuilder: (ctx, isOpen, toggle) {
        return InkWell(
          key: toggleKey,
          onTap: isEnabled ? toggle : null,
          borderRadius: BorderRadius.circular(12),
          child: InputDecorator(
            isFocused: isOpen,
            isEmpty: selectedOpt == null &&
                (baseDeco.hintText == null || baseDeco.hintText!.isEmpty),
            decoration: baseDeco.copyWith(
              enabled: isEnabled,
              suffixIcon: Icon(
                isOpen
                    ? Icons.keyboard_arrow_up_rounded
                    : Icons.keyboard_arrow_down_rounded,
                size: isDense ? 19 : 22,
                color: isEnabled
                    ? (isOpen ? cs.primary : lc.textSecondary)
                    : lc.textSecondary.withValues(alpha: 0.45),
              ),
            ),
            child: Row(
              children: [
                if (selectedOpt?.leading != null) ...[
                  selectedOpt!.leading!,
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: Text(
                    selectedOpt?.label ?? (baseDeco.hintText ?? ''),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: isDense ? 13.5 : 14.5,
                      fontWeight: selectedOpt != null
                          ? FontWeight.w500
                          : FontWeight.w400,
                      color: selectedOpt != null
                          ? (isEnabled ? null : lc.textSecondary)
                          : lc.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
      panelBuilder: (ctx, close) {
        if (options.isEmpty) {
          return Padding(
            padding: const EdgeInsets.all(14),
            child: Text(
              '暂无可选项',
              style: TextStyle(fontSize: 13, color: lc.textSecondary),
            ),
          );
        }
        return SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final opt in options)
                InkWell(
                  key: opt.key,
                  onTap: () {
                    close();
                    onChanged?.call(opt.value);
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 10),
                    color: opt.value == value
                        ? cs.primary.withValues(alpha: 0.08)
                        : null,
                    child: Row(
                      children: [
                        if (opt.leading != null) ...[
                          opt.leading!,
                          const SizedBox(width: 10),
                        ],
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                opt.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: opt.value == value
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  color: opt.value == value ? cs.primary : null,
                                ),
                              ),
                              if (opt.subtitle != null &&
                                  opt.subtitle!.isNotEmpty)
                                Text(
                                  opt.subtitle!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: lc.textSecondary,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        if (opt.value == value)
                          Icon(Icons.check_rounded,
                              size: 18, color: cs.primary),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// Single action item inside an [AnchoredActionMenu].
class AnchoredMenuAction {
  final String label;
  final String? subtitle;
  final IconData? icon;
  final Widget? leading;
  final Color? color;
  final bool selected;
  final bool dividerBefore;
  final VoidCallback onTap;
  final Key? key;

  const AnchoredMenuAction({
    required this.label,
    required this.onTap,
    this.subtitle,
    this.icon,
    this.leading,
    this.color,
    this.selected = false,
    this.dividerBefore = false,
    this.key,
  });
}

/// Unified floating downward-anchored action menu replacing native popup menus.
/// Opens strictly below its trigger (aligned to the right edge by default for `⋮` icons),
/// never covering the trigger button and never pushing content below it.
class AnchoredActionMenu extends StatelessWidget {
  final List<AnchoredMenuAction> actions;
  final Widget Function(BuildContext context, bool isOpen, VoidCallback toggle)?
      anchorBuilder;
  final String? tooltip;
  final double iconSize;
  final Color? iconColor;
  final double minWidth;
  final double maxWidth;
  final double maxHeight;
  final bool alignEnd;
  final Key? toggleKey;
  final Key? panelKey;

  const AnchoredActionMenu({
    super.key,
    required this.actions,
    this.anchorBuilder,
    this.tooltip = '更多操作',
    this.iconSize = 20,
    this.iconColor,
    this.minWidth = 164,
    this.maxWidth = 248,
    this.maxHeight = 320,
    this.alignEnd = true,
    this.toggleKey,
    this.panelKey,
  });

  @override
  Widget build(BuildContext context) {
    final lc = context.ledgerColors;
    final cs = Theme.of(context).colorScheme;

    return AnchoredPopover(
      minWidth: minWidth,
      maxWidth: maxWidth,
      maxHeight: maxHeight,
      alignEnd: alignEnd,
      panelKey: panelKey,
      anchorBuilder: anchorBuilder ??
          (ctx, isOpen, toggle) => IconButton(
                key: toggleKey,
                tooltip: tooltip,
                onPressed: toggle,
                padding: EdgeInsets.zero,
                visualDensity: VisualDensity.compact,
                icon: Icon(
                  Icons.more_vert_rounded,
                  size: iconSize,
                  color: isOpen ? cs.primary : (iconColor ?? lc.textSecondary),
                ),
              ),
      panelBuilder: (ctx, close) => SingleChildScrollView(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final action in actions) ...[
              if (action.dividerBefore)
                Divider(height: 9, thickness: 1, color: lc.borderSubtle),
              InkWell(
                key: action.key,
                onTap: () {
                  close();
                  action.onTap();
                },
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  color: action.selected
                      ? cs.primary.withValues(alpha: 0.08)
                      : null,
                  child: Row(
                    children: [
                      if (action.leading != null) ...[
                        action.leading!,
                        const SizedBox(width: 10),
                      ] else if (action.icon != null) ...[
                        Icon(
                          action.icon,
                          size: 18,
                          color: action.color ??
                              (action.selected ? cs.primary : lc.textSecondary),
                        ),
                        const SizedBox(width: 10),
                      ],
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              action.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: action.selected
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: action.color ??
                                    (action.selected ? cs.primary : null),
                              ),
                            ),
                            if (action.subtitle != null &&
                                action.subtitle!.isNotEmpty)
                              Text(
                                action.subtitle!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: lc.textSecondary,
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (action.selected)
                        Icon(Icons.check_rounded, size: 17, color: cs.primary),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
