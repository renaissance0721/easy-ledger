import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';

enum ToastTone { success, info, warning, error }

/// Global top-floating toast notification replacing bottom full-width SnackBar:
/// - Top-centered on both Windows (compact maxWidth 340) and Android.
/// - Smooth double-bounce entrance animation & fade-out exit.
/// - Right-side 3-second circular countdown ring (pauses on hover/drag; tap to dismiss).
/// - Free 4-direction drag/fling dismissal (up / down / left / right).
class AppToast {
  AppToast._();

  static OverlayEntry? _currentEntry;
  static VoidCallback? _currentDismiss;

  static void show(
    BuildContext context,
    String message, {
    ToastTone tone = ToastTone.success,
    String? actionLabel,
    VoidCallback? onAction,
    Duration duration = const Duration(seconds: 3),
  }) {
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;

    // Immediately replace any existing active toast without stacking.
    _removeCurrent();

    late OverlayEntry entry;
    entry = OverlayEntry(
      builder: (ctx) => _TopToastOverlay(
        message: message,
        tone: tone,
        actionLabel: actionLabel,
        onAction: onAction,
        duration: duration,
        onRegisterDismiss: (fn) => _currentDismiss = fn,
        onFinished: () {
          if (_currentEntry == entry) {
            _currentEntry = null;
            _currentDismiss = null;
          }
          if (entry.mounted) {
            entry.remove();
          }
        },
      ),
    );
    _currentEntry = entry;
    overlay.insert(entry);
  }

  /// Shows a top toast with a synchronized "撤销" button that reverts the
  /// just-executed step and reports confirmation or error via a fresh toast.
  static void showUndoable(
    BuildContext context,
    String message, {
    required Future<void> Function() onUndo,
    String undoFeedback = '已撤销上一步操作',
    ToastTone tone = ToastTone.success,
    Duration duration = const Duration(seconds: 3),
  }) {
    final rootCtx = Navigator.of(context, rootNavigator: true).context;
    show(
      context,
      message,
      tone: tone,
      duration: duration,
      actionLabel: '撤销',
      onAction: () async {
        try {
          await onUndo();
          if (rootCtx.mounted) {
            show(rootCtx, undoFeedback, tone: ToastTone.info);
          }
        } catch (e) {
          if (rootCtx.mounted) {
            show(
              rootCtx,
              LedgerFormat.friendlyError(e),
              tone: ToastTone.error,
            );
          }
        }
      },
    );
  }

  static void dismiss() {
    _currentDismiss?.call();
  }

  static void _removeCurrent() {
    final old = _currentEntry;
    _currentEntry = null;
    _currentDismiss = null;
    if (old != null && old.mounted) {
      old.remove();
    }
  }
}

class _TopToastOverlay extends StatefulWidget {
  final String message;
  final ToastTone tone;
  final String? actionLabel;
  final VoidCallback? onAction;
  final Duration duration;
  final ValueChanged<VoidCallback> onRegisterDismiss;
  final VoidCallback onFinished;

  const _TopToastOverlay({
    required this.message,
    required this.tone,
    this.actionLabel,
    this.onAction,
    required this.duration,
    required this.onRegisterDismiss,
    required this.onFinished,
  });

  @override
  State<_TopToastOverlay> createState() => _TopToastOverlayState();
}

class _TopToastOverlayState extends State<_TopToastOverlay>
    with TickerProviderStateMixin {
  late final AnimationController _enterCtrl;
  late final Animation<double> _enterY;
  late final Animation<double> _enterOpacity;

  late final AnimationController _exitCtrl;
  late final AnimationController _countdownCtrl;
  late final AnimationController _snapBackCtrl;

  Offset _dragOffset = Offset.zero;
  Offset _snapStart = Offset.zero;
  Offset _flyVelocityOffset = Offset.zero;
  bool _exiting = false;
  bool _hovered = false;
  bool _dragging = false;

  @override
  void initState() {
    super.initState();

    // Double-bounce drop-in entrance (480ms): drops down, bounces twice lightly, settles.
    _enterCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 480),
    );
    _enterY = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween(begin: -32.0, end: 7.0)
            .chain(CurveTween(curve: Curves.easeOutCubic)),
        weight: 42,
      ),
      TweenSequenceItem(
        tween: Tween(begin: 7.0, end: -4.0)
            .chain(CurveTween(curve: Curves.easeInOut)),
        weight: 22,
      ),
      TweenSequenceItem(
        tween: Tween(begin: -4.0, end: 2.5)
            .chain(CurveTween(curve: Curves.easeInOut)),
        weight: 18,
      ),
      TweenSequenceItem(
        tween: Tween(begin: 2.5, end: 0.0)
            .chain(CurveTween(curve: Curves.easeOut)),
        weight: 18,
      ),
    ]).animate(_enterCtrl);
    _enterOpacity = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(
        parent: _enterCtrl,
        curve: const Interval(0.0, 0.35, curve: Curves.easeOut),
      ),
    );

    // Smooth fade-out exit (220ms).
    _exitCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
    );

    // 3-second countdown progress (1.0 -> 0.0).
    _countdownCtrl = AnimationController(
      vsync: this,
      duration: widget.duration,
      value: 1.0,
    )..addStatusListener((status) {
        if (status == AnimationStatus.dismissed && !_exiting) {
          _startExit();
        }
      });

    // Spring-back when drag didn't pass threshold.
    _snapBackCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
    )..addListener(() {
        final t = Curves.easeOutBack.transform(_snapBackCtrl.value);
        setState(() {
          _dragOffset = Offset.lerp(_snapStart, Offset.zero, t) ?? Offset.zero;
        });
      });

    widget.onRegisterDismiss(() => _startExit());

    _enterCtrl.forward();
    _countdownCtrl.reverse(from: 1.0);
  }

  @override
  void dispose() {
    _enterCtrl.dispose();
    _exitCtrl.dispose();
    _countdownCtrl.dispose();
    _snapBackCtrl.dispose();
    super.dispose();
  }

  void _updateTimerPause() {
    if (_exiting) return;
    if (_hovered || _dragging) {
      _countdownCtrl.stop(canceled: false);
    } else if (!_countdownCtrl.isAnimating && _countdownCtrl.value > 0) {
      _countdownCtrl.reverse(from: _countdownCtrl.value);
    }
  }

  void _startExit({Offset flyOut = Offset.zero}) {
    if (_exiting) return;
    _exiting = true;
    _countdownCtrl.stop();
    _flyVelocityOffset = flyOut;
    _exitCtrl.forward().whenComplete(() {
      if (mounted) {
        widget.onFinished();
      }
    });
  }

  void _onPanStart(DragStartDetails details) {
    if (_exiting) return;
    _snapBackCtrl.stop();
    _dragging = true;
    _updateTimerPause();
  }

  void _onPanUpdate(DragUpdateDetails details) {
    if (_exiting) return;
    setState(() {
      _dragOffset += details.delta;
    });
  }

  void _onPanEnd(DragEndDetails details) {
    if (_exiting) return;
    _dragging = false;
    final v = details.velocity.pixelsPerSecond;
    final speed = v.distance;
    final dist = _dragOffset.distance;

    if (dist >= 48 || speed >= 420) {
      // Dismiss along the drag/fling direction (supports all 4 directions & diagonals).
      final dir = speed >= 420 && v.distance > 0
          ? v / v.distance
          : (dist > 0 ? _dragOffset / dist : const Offset(0, -1));
      _startExit(flyOut: dir * 110);
    } else {
      _snapStart = _dragOffset;
      _snapBackCtrl.forward(from: 0);
      _updateTimerPause();
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final lc = context.ledgerColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final isDesktop = screenWidth >= 680;

    final (IconData icon, Color accent) = switch (widget.tone) {
      ToastTone.success => (Icons.check_circle_rounded, cs.primary),
      ToastTone.info => (Icons.info_rounded, cs.primary),
      ToastTone.warning => (Icons.warning_amber_rounded, lc.warning),
      ToastTone.error => (Icons.error_rounded, lc.expense),
    };

    final bgColor = isDark
        ? Color.alphaBlend(
            accent.withValues(alpha: 0.12),
            const Color(0xFF1A2524),
          )
        : Colors.white;
    final borderColor = accent.withValues(alpha: isDark ? 0.35 : 0.25);

    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: SafeArea(
        bottom: false,
        child: IgnorePointer(
          ignoring: _exiting,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              16,
              isDesktop ? 14 : 10,
              16,
              0,
            ),
            child: Align(
              alignment: Alignment.topCenter,
              child: AnimatedBuilder(
                animation: Listenable.merge([_enterCtrl, _exitCtrl]),
                builder: (context, child) {
                  final exitT = Curves.easeIn.transform(_exitCtrl.value);
                  final dragFade = (1.0 - (_dragOffset.distance / 180.0))
                      .clamp(0.25, 1.0);
                  final opacity =
                      (_enterOpacity.value * (1.0 - exitT) * dragFade)
                          .clamp(0.0, 1.0);
                  final exitShift = _flyVelocityOffset == Offset.zero
                      ? Offset(0, -10.0 * exitT)
                      : _flyVelocityOffset * exitT;
                  final offset = Offset(
                    _dragOffset.dx + exitShift.dx,
                    _enterY.value + _dragOffset.dy + exitShift.dy,
                  );
                  final scale = 1.0 - 0.04 * exitT;

                  return Opacity(
                    opacity: opacity,
                    child: Transform.translate(
                      offset: offset,
                      child: Transform.scale(
                        scale: scale,
                        child: child,
                      ),
                    ),
                  );
                },
                child: MouseRegion(
                  onEnter: (_) {
                    _hovered = true;
                    _updateTimerPause();
                  },
                  onExit: (_) {
                    _hovered = false;
                    _updateTimerPause();
                  },
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onPanStart: _onPanStart,
                    onPanUpdate: _onPanUpdate,
                    onPanEnd: _onPanEnd,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minWidth: isDesktop ? 210 : 0,
                        maxWidth: isDesktop
                            ? (widget.actionLabel != null ? 390 : 340)
                            : 400,
                      ),
                      child: Material(
                        color: bgColor,
                        elevation: isDark ? 8 : 6,
                        shadowColor: Colors.black.withValues(alpha: 0.14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                          side: BorderSide(color: borderColor, width: 1),
                        ),
                        child: Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: isDesktop ? 12 : 14,
                            vertical: isDesktop ? 9 : 11,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(icon, size: 18, color: accent),
                              const SizedBox(width: 9),
                              Flexible(
                                child: Text(
                                  widget.message,
                                  style: TextStyle(
                                    fontSize: isDesktop ? 13 : 13.5,
                                    fontWeight: FontWeight.w600,
                                    color: cs.onSurface,
                                    height: 1.25,
                                  ),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              const SizedBox(width: 8),
                              GestureDetector(
                                onTap: () => _startExit(),
                                child: Tooltip(
                                  message: '点击关闭',
                                  child: AnimatedBuilder(
                                    animation: _countdownCtrl,
                                    builder: (context, _) {
                                      final remainingSec =
                                          (_countdownCtrl.value *
                                                  widget.duration.inMilliseconds /
                                                  1000)
                                              .ceil()
                                              .clamp(1, 9);
                                      return SizedBox(
                                        width: 22,
                                        height: 22,
                                        child: CustomPaint(
                                          painter: _CountdownRingPainter(
                                            progress: _countdownCtrl.value,
                                            color: accent,
                                            trackColor: lc.borderSubtle,
                                          ),
                                          child: Center(
                                            child: Text(
                                              '$remainingSec',
                                              style: TextStyle(
                                                fontSize: 10.5,
                                                fontWeight: FontWeight.w700,
                                                color: lc.textSecondary,
                                                fontFeatures: const [
                                                  FontFeature.tabularFigures(),
                                                ],
                                              ),
                                            ),
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                                ),
                              ),
                              if (widget.actionLabel != null &&
                                  widget.onAction != null) ...[
                                const SizedBox(width: 8),
                                Material(
                                  color: accent.withValues(alpha: 0.13),
                                  borderRadius: BorderRadius.circular(8),
                                  clipBehavior: Clip.antiAlias,
                                  child: InkWell(
                                    onTap: () {
                                      final fn = widget.onAction!;
                                      _startExit();
                                      fn();
                                    },
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 5,
                                      ),
                                      child: Text(
                                        widget.actionLabel!,
                                        strutStyle: const StrutStyle(
                                          fontSize: 12.5,
                                          height: 1.25,
                                          forceStrutHeight: true,
                                        ),
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          height: 1.25,
                                          fontWeight: FontWeight.w700,
                                          color: accent,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CountdownRingPainter extends CustomPainter {
  final double progress;
  final Color color;
  final Color trackColor;

  const _CountdownRingPainter({
    required this.progress,
    required this.color,
    required this.trackColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (math.min(size.width, size.height) - 2.4) / 2;
    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;
    final arcPaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round;

    canvas.drawCircle(center, radius, trackPaint);
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      2 * math.pi * progress.clamp(0.0, 1.0),
      false,
      arcPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _CountdownRingPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.color != color ||
      oldDelegate.trackColor != trackColor;
}
