import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import '../../models/ledger_models.dart';
import '../../theme/app_theme.dart';
import '../../utils/formatters.dart';

/// Dual-line trend chart supporting:
/// - hour (day period), day (week/month), month (year)
/// - zero-filled past points, empty future slots
/// - negative net expense axis adaptation
/// - daily average dashed reference line ONLY on day granularity (never mixed onto year/month bars)
/// - interactive selection tooltip + drill-down callback
class TrendLineChart extends StatefulWidget {
  final TrendReportData report;
  final ValueChanged<TrendPoint>? onSelectPoint;

  const TrendLineChart({
    super.key,
    required this.report,
    this.onSelectPoint,
  });

  @override
  State<TrendLineChart> createState() => _TrendLineChartState();
}

class _TrendLineChartState extends State<TrendLineChart> {
  int? _selectedIndex;

  @override
  void didUpdateWidget(covariant TrendLineChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.report.points.length != widget.report.points.length ||
        oldWidget.report.summary.startDate != widget.report.summary.startDate ||
        oldWidget.report.summary.view != widget.report.summary.view) {
      _selectedIndex = null;
    }
  }

  /// Computes total slot count including future empty dates in current period.
  int _totalSlots() {
    final g = widget.report.granularity;
    if (g == 'hour') return 24;
    if (g == 'month') return 12;
    final startStr = widget.report.summary.startDate;
    final endStr = widget.report.summary.endDateExclusive;
    if (startStr != null && endStr != null) {
      final start = LedgerFormat.parseYmd(startStr);
      final end = LedgerFormat.parseYmd(endStr);
      final days = end.difference(start).inDays;
      if (days > 0 && days <= 366) return math.max(days, widget.report.points.length);
    }
    return math.max(1, widget.report.points.length);
  }

  void _handlePointer(Offset localPos, double chartWidth) {
    final points = widget.report.points;
    if (points.isEmpty) return;
    const leftPad = 54.0;
    const rightPad = 14.0;
    final plotW = math.max(1.0, chartWidth - leftPad - rightPad);
    final slots = _totalSlots();
    final ratio = ((localPos.dx - leftPad) / plotW).clamp(0.0, 1.0);
    final idx = (ratio * math.max(1, slots - 1)).round();
    if (idx >= 0 && idx < points.length) {
      setState(() => _selectedIndex = idx);
    }
  }

  @override
  Widget build(BuildContext context) {
    final lc = context.ledgerColors;
    final points = widget.report.points;
    final showDailyAvgLine = widget.report.granularity == 'day' &&
        widget.report.summary.dailyAvgExpense != null;
    final dailyAvg =
        double.tryParse(widget.report.summary.dailyAvgExpense ?? '') ?? 0.0;

    if (points.isEmpty) {
      return SizedBox(
        height: 190,
        child: Center(
          child: Text(
            '当前周期暂无已过日期数据（未来周期留空）',
            style: TextStyle(color: lc.textSecondary, fontSize: 13),
          ),
        ),
      );
    }

    final selectedPoint = (_selectedIndex != null && _selectedIndex! < points.length)
        ? points[_selectedIndex!]
        : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Legend & selected point inspector
        Wrap(
          spacing: 14,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _LegendDot(color: lc.expense, label: '支出'),
            _LegendDot(color: lc.income, label: '收入'),
            if (showDailyAvgLine)
              _LegendDot(
                color: lc.warning,
                label:
                    '日均支出 ${LedgerFormat.money(widget.report.summary.dailyAvgExpense!)}',
                dashed: true,
              ),
            if (widget.report.granularity == 'month')
              Text(
                '按月汇总 · 日均见上方指标卡',
                style: TextStyle(fontSize: 11.5, color: lc.textSecondary),
              ),
          ],
        ),
        if (selectedPoint != null) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: lc.surfaceSubtle,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: lc.borderSubtle),
            ),
            child: Row(
              children: [
                Text(
                  _friendlyDateLabel(selectedPoint.date, widget.report.granularity),
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                ),
                const SizedBox(width: 12),
                Text(
                  '支 ${LedgerFormat.money(selectedPoint.expense)}',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: lc.expense,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  '收 ${LedgerFormat.money(selectedPoint.income)}',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: lc.income,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  '${selectedPoint.transactionCount} 笔',
                  style: TextStyle(fontSize: 12, color: lc.textSecondary),
                ),
                const Spacer(),
                if (widget.onSelectPoint != null &&
                    widget.report.granularity == 'day' &&
                    selectedPoint.transactionCount > 0)
                  TextButton(
                    onPressed: () => widget.onSelectPoint!(selectedPoint),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: const Text('查看明细', style: TextStyle(fontSize: 12)),
                  ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, constraints) {
            return GestureDetector(
              onTapDown: (d) => _handlePointer(d.localPosition, constraints.maxWidth),
              onHorizontalDragUpdate: (d) =>
                  _handlePointer(d.localPosition, constraints.maxWidth),
              child: MouseRegion(
                onHover: (e) => _handlePointer(e.localPosition, constraints.maxWidth),
                child: SizedBox(
                  height: 220,
                  width: double.infinity,
                  child: CustomPaint(
                    painter: _TrendPainter(
                      points: points,
                      totalSlots: _totalSlots(),
                      granularity: widget.report.granularity,
                      selectedIndex: _selectedIndex,
                      showDailyAvgLine: showDailyAvgLine,
                      dailyAvg: dailyAvg,
                      expenseColor: lc.expense,
                      incomeColor: lc.income,
                      avgColor: lc.warning,
                      gridColor: lc.borderSubtle,
                      labelColor: lc.textSecondary,
                      surfaceColor: Theme.of(context).cardTheme.color ?? Colors.white,
                      fontFamily: DefaultTextStyle.of(context).style.fontFamily,
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  String _friendlyDateLabel(String raw, String granularity) {
    if (granularity == 'hour' && raw.length >= 13) {
      return '${raw.substring(11, 13)}:00';
    }
    return raw;
  }
}

class _LegendDot extends StatelessWidget {
  final Color color;
  final String label;
  final bool dashed;

  const _LegendDot({
    required this.color,
    required this.label,
    this.dashed = false,
  });

  @override
  Widget build(BuildContext context) {
    final lc = context.ledgerColors;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (dashed)
          Row(
            children: [
              Container(width: 5, height: 2, color: color),
              const SizedBox(width: 2),
              Container(width: 5, height: 2, color: color),
            ],
          )
        else
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
        const SizedBox(width: 6),
        Text(label, style: TextStyle(fontSize: 12, color: lc.textSecondary)),
      ],
    );
  }
}

class _TrendPainter extends CustomPainter {
  final List<TrendPoint> points;
  final int totalSlots;
  final String granularity;
  final int? selectedIndex;
  final bool showDailyAvgLine;
  final double dailyAvg;
  final Color expenseColor;
  final Color incomeColor;
  final Color avgColor;
  final Color gridColor;
  final Color labelColor;
  final Color surfaceColor;
  final String? fontFamily;

  _TrendPainter({
    required this.points,
    required this.totalSlots,
    required this.granularity,
    required this.selectedIndex,
    required this.showDailyAvgLine,
    required this.dailyAvg,
    required this.expenseColor,
    required this.incomeColor,
    required this.avgColor,
    required this.gridColor,
    required this.labelColor,
    required this.surfaceColor,
    this.fontFamily,
  });

  @override
  void paint(Canvas canvas, Size size) {
    const leftPad = 54.0;
    const rightPad = 14.0;
    const topPad = 14.0;
    const bottomPad = 28.0;

    final plotRect = Rect.fromLTWH(
      leftPad,
      topPad,
      math.max(1, size.width - leftPad - rightPad),
      math.max(1, size.height - topPad - bottomPad),
    );

    double minVal = 0.0;
    double maxVal = 0.0;
    for (final p in points) {
      minVal = math.min(minVal, math.min(p.expenseDouble, p.incomeDouble));
      maxVal = math.max(maxVal, math.max(p.expenseDouble, p.incomeDouble));
    }
    if (showDailyAvgLine) {
      minVal = math.min(minVal, dailyAvg);
      maxVal = math.max(maxVal, dailyAvg);
    }
    if (maxVal == minVal) {
      maxVal = 100.0;
    } else {
      final pad = (maxVal - minVal) * 0.14;
      maxVal += pad;
      if (minVal < 0) minVal -= pad;
    }
    final range = math.max(1e-6, maxVal - minVal);

    double yFor(double v) =>
        plotRect.bottom - ((v - minVal) / range) * plotRect.height;

    final denom = math.max(1, totalSlots - 1);
    double xFor(int i) =>
        totalSlots <= 1 ? plotRect.center.dx : plotRect.left + (i / denom) * plotRect.width;

    // Grid lines & Y-axis labels
    final gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 1;
    const ticks = 4;
    for (int t = 0; t <= ticks; t++) {
      final v = minVal + (range * t / ticks);
      final y = yFor(v);
      canvas.drawLine(Offset(plotRect.left, y), Offset(plotRect.right, y), gridPaint);
      _drawText(
        canvas,
        _shortAxisVal(v),
        Offset(plotRect.left - 8, y - 6),
        alignRight: true,
      );
    }

    // Stronger zero baseline when negative values exist
    final zeroY = yFor(0);
    if (minVal < 0) {
      canvas.drawLine(
        Offset(plotRect.left, zeroY),
        Offset(plotRect.right, zeroY),
        Paint()
          ..color = labelColor.withValues(alpha: 0.5)
          ..strokeWidth = 1.2,
      );
    }

    // Future shaded region if current period hasn't ended
    if (points.length < totalSlots && totalSlots > 1) {
      final futureStartX = xFor(points.length - 1);
      canvas.drawRect(
        Rect.fromLTRB(futureStartX, plotRect.top, plotRect.right, plotRect.bottom),
        Paint()..color = gridColor.withValues(alpha: 0.22),
      );
    }

    // Daily average dashed reference line (day granularity only)
    if (showDailyAvgLine) {
      final ay = yFor(dailyAvg);
      final dashPaint = Paint()
        ..color = avgColor.withValues(alpha: 0.85)
        ..strokeWidth = 1.5;
      const dashW = 6.0;
      const gapW = 4.0;
      double cx = plotRect.left;
      while (cx < plotRect.right) {
        final next = math.min(cx + dashW, plotRect.right);
        canvas.drawLine(Offset(cx, ay), Offset(next, ay), dashPaint);
        cx += dashW + gapW;
      }
    }

    // Draw series (income then expense so expense stays crisp on top)
    _drawSeries(
      canvas,
      plotRect,
      zeroY,
      points.asMap().entries.map((e) => Offset(xFor(e.key), yFor(e.value.incomeDouble))).toList(),
      incomeColor,
    );
    _drawSeries(
      canvas,
      plotRect,
      zeroY,
      points.asMap().entries.map((e) => Offset(xFor(e.key), yFor(e.value.expenseDouble))).toList(),
      expenseColor,
    );

    // Selected vertical guide & highlight dots
    if (selectedIndex != null && selectedIndex! < points.length) {
      final i = selectedIndex!;
      final sx = xFor(i);
      canvas.drawLine(
        Offset(sx, plotRect.top),
        Offset(sx, plotRect.bottom),
        Paint()
          ..color = labelColor.withValues(alpha: 0.45)
          ..strokeWidth = 1.2,
      );
      _drawFocusDot(canvas, Offset(sx, yFor(points[i].incomeDouble)), incomeColor);
      _drawFocusDot(canvas, Offset(sx, yFor(points[i].expenseDouble)), expenseColor);
    }

    // X-axis labels
    final labelStep = math.max(1, (totalSlots / 6).ceil());
    for (int i = 0; i < points.length; i++) {
      if (i == 0 || i == points.length - 1 || i % labelStep == 0) {
        final label = _xLabel(points[i].date, granularity);
        _drawText(
          canvas,
          label,
          Offset(xFor(i), plotRect.bottom + 8),
          centerX: true,
        );
      }
    }
  }

  void _drawSeries(
    Canvas canvas,
    Rect plotRect,
    double zeroY,
    List<Offset> pts,
    Color color,
  ) {
    if (pts.isEmpty) return;
    if (pts.length == 1) {
      canvas.drawCircle(pts.first, 4, Paint()..color = color);
      return;
    }
    final linePath = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (int i = 1; i < pts.length; i++) {
      linePath.lineTo(pts[i].dx, pts[i].dy);
    }
    final fillPath = Path.from(linePath)
      ..lineTo(pts.last.dx, zeroY)
      ..lineTo(pts.first.dx, zeroY)
      ..close();

    canvas.drawPath(
      fillPath,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            color.withValues(alpha: 0.16),
            color.withValues(alpha: 0.01),
          ],
        ).createShader(plotRect),
    );

    canvas.drawPath(
      linePath,
      Paint()
        ..color = color
        ..strokeWidth = 2.2
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );

    // Draw subtle point markers for sparse series or non-zero points
    final dotPaint = Paint()..color = color;
    for (int i = 0; i < pts.length; i++) {
      if (pts.length <= 14 ||
          (pts[i].dy - zeroY).abs() > 1.5 ||
          i == pts.length - 1) {
        canvas.drawCircle(pts[i], 3, dotPaint);
      }
    }
  }

  void _drawFocusDot(Canvas canvas, Offset center, Color color) {
    canvas.drawCircle(center, 6, Paint()..color = surfaceColor);
    canvas.drawCircle(
      center,
      4.5,
      Paint()..color = color,
    );
  }

  void _drawText(
    Canvas canvas,
    String text,
    Offset pos, {
    bool alignRight = false,
    bool centerX = false,
  }) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontFamily: fontFamily,
          fontSize: 10.5,
          color: labelColor,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    var dx = pos.dx;
    if (alignRight) dx -= tp.width;
    if (centerX) dx -= tp.width / 2;
    tp.paint(canvas, Offset(dx, pos.dy));
  }

  String _shortAxisVal(double v) {
    if (v.abs() >= 10000) return '${(v / 10000).toStringAsFixed(1)}万';
    if (v.abs() >= 1000) return '${(v / 1000).toStringAsFixed(1)}k';
    return v.toStringAsFixed(v == v.roundToDouble() ? 0 : 1);
  }

  String _xLabel(String raw, String granularity) {
    if (granularity == 'hour' && raw.length >= 13) return '${raw.substring(11, 13)}时';
    if (granularity == 'month' && raw.length >= 7) return '${int.tryParse(raw.substring(5, 7)) ?? raw}月';
    if (raw.length >= 10) return raw.substring(5, 10);
    return raw;
  }

  @override
  bool shouldRepaint(covariant _TrendPainter old) =>
      old.points != points ||
      old.selectedIndex != selectedIndex ||
      old.dailyAvg != dailyAvg ||
      old.showDailyAvgLine != showDailyAvgLine ||
      old.totalSlots != totalSlots;
}
