import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import '../../models/ledger_models.dart';
import '../../theme/app_theme.dart';
import '../../utils/formatters.dart';

/// Clean full-width single-series trend chart:
/// - Switchable single series ('expense' or 'income') to avoid scale flattening
/// - Full horizontal plot width (no left Y-axis tick column)
/// - Top max-value line & label + dashed average reference line & value
/// - Dynamic full-width X-axis spanning actual period points (no early-month cramming)
/// - Sparse collision-free X-axis date labels
/// - Adaptive non-overflowing tap/drag point inspector
class TrendLineChart extends StatefulWidget {
  final TrendReportData report;
  final String kind; // 'expense' | 'income'
  final ValueChanged<TrendPoint>? onSelectPoint;

  const TrendLineChart({
    super.key,
    required this.report,
    this.kind = 'expense',
    this.onSelectPoint,
  });

  @override
  State<TrendLineChart> createState() => _TrendLineChartState();
}

class _TrendLineChartState extends State<TrendLineChart> {
  int? _selectedIndex;

  bool get _isExpense => widget.kind != 'income';

  @override
  void didUpdateWidget(covariant TrendLineChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.report.points.length != widget.report.points.length ||
        oldWidget.report.summary.startDate != widget.report.summary.startDate ||
        oldWidget.report.summary.view != widget.report.summary.view ||
        oldWidget.kind != widget.kind) {
      _selectedIndex = null;
    }
  }

  void _handlePointer(Offset localPos, double chartWidth) {
    final points = widget.report.points;
    if (points.isEmpty) return;
    const hPad = 12.0;
    final plotW = math.max(1.0, chartWidth - hPad * 2);
    final count = points.length;
    final idx = count <= 1
        ? 0
        : (((localPos.dx - hPad) / plotW).clamp(0.0, 1.0) * (count - 1)).round();
    if (idx >= 0 && idx < count && idx != _selectedIndex) {
      setState(() => _selectedIndex = idx);
    }
  }

  double _valueOf(TrendPoint pt) =>
      _isExpense ? pt.expenseDouble : pt.incomeDouble;

  String _rawAmountOf(TrendPoint pt) => _isExpense ? pt.expense : pt.income;

  @override
  Widget build(BuildContext context) {
    final lc = context.ledgerColors;
    final points = widget.report.points;
    final seriesColor = _isExpense ? lc.expense : lc.income;
    final seriesLabel = _isExpense ? '支出' : '收入';

    if (points.isEmpty) {
      return SizedBox(
        height: 180,
        child: Center(
          child: Text(
            '当前周期暂无收支数据',
            style: TextStyle(color: lc.textSecondary, fontSize: 13),
          ),
        ),
      );
    }

    final values = points.map(_valueOf).toList();
    final totalRaw = _isExpense
        ? widget.report.summary.expense
        : widget.report.summary.income;

    // Average matches the granularity: dailyAvg for day granularity; per-slot average for month/hour.
    final double avgVal;
    final String avgText;
    final String avgCaption;
    if (widget.report.granularity == 'day') {
      final rawAvg = _isExpense
          ? widget.report.summary.dailyAvgExpense
          : widget.report.summary.dailyAvgIncome;
      avgVal = double.tryParse(rawAvg ?? '') ??
          (values.fold<double>(0.0, (a, b) => a + b) / values.length);
      avgText = LedgerFormat.money(rawAvg ?? avgVal.toStringAsFixed(2));
      avgCaption = '日均$seriesLabel';
    } else {
      final sum = values.fold<double>(0.0, (a, b) => a + b);
      avgVal = values.isEmpty ? 0.0 : sum / values.length;
      avgText = LedgerFormat.money(avgVal.toStringAsFixed(2));
      avgCaption =
          widget.report.granularity == 'month' ? '月均$seriesLabel' : '时均$seriesLabel';
    }

    final selectedPoint = (_selectedIndex != null && _selectedIndex! < points.length)
        ? points[_selectedIndex!]
        : null;

    final sameMonth = widget.report.granularity == 'day' &&
        points.length >= 2 &&
        points.first.date.length >= 7 &&
        points.last.date.length >= 7 &&
        points.first.date.substring(0, 7) == points.last.date.substring(0, 7);
    final crossYear = points.length >= 2 &&
        points.first.date.length >= 4 &&
        points.last.date.length >= 4 &&
        points.first.date.substring(0, 4) != points.last.date.substring(0, 4);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Top summary block (Total + Average, wrap-safe for narrow screens & large text scale)
        Wrap(
          spacing: 12,
          runSpacing: 4,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.end,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '总$seriesLabel：${LedgerFormat.money(totalRaw)}',
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: 2),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _DashedMiniSwatch(color: lc.warning),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        '$avgCaption：$avgText',
                        style: TextStyle(
                          fontSize: 12,
                          color: lc.textSecondary,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
            if (widget.report.summary.elapsedDays != null)
              Text(
                '${widget.report.summary.recordedDays}/${widget.report.summary.elapsedDays} 天有记账',
                style: TextStyle(
                  fontSize: 11.5,
                  color: lc.textSecondary,
                ),
              ),
          ],
        ),

        // Compact non-overflowing point inspector when user taps/drags
        if (selectedPoint != null) ...[
          const SizedBox(height: 10),
          Container(
            key: const Key('trend_selected_inspector'),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: lc.surfaceSubtle,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: lc.borderSubtle),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 2,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        _friendlyDateLabel(
                          selectedPoint.date,
                          widget.report.granularity,
                        ),
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        '$seriesLabel ${LedgerFormat.money(_rawAmountOf(selectedPoint))}',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: seriesColor,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      Text(
                        '${selectedPoint.transactionCount} 笔',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: lc.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                if (widget.onSelectPoint != null &&
                    widget.report.granularity == 'day' &&
                    selectedPoint.transactionCount > 0) ...[
                  const SizedBox(width: 6),
                  TextButton(
                    onPressed: () => widget.onSelectPoint!(selectedPoint),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: const Text('查看明细', style: TextStyle(fontSize: 12)),
                  ),
                ],
              ],
            ),
          ),
        ],

        const SizedBox(height: 8),
        LayoutBuilder(
          builder: (context, constraints) {
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (d) =>
                  _handlePointer(d.localPosition, constraints.maxWidth),
              onHorizontalDragUpdate: (d) =>
                  _handlePointer(d.localPosition, constraints.maxWidth),
              child: MouseRegion(
                onHover: (e) =>
                    _handlePointer(e.localPosition, constraints.maxWidth),
                child: SizedBox(
                  height: 205,
                  width: double.infinity,
                  child: CustomPaint(
                    key: const Key('trend_line_chart_canvas'),
                    painter: _SingleSeriesTrendPainter(
                      points: points,
                      values: values,
                      granularity: widget.report.granularity,
                      sameMonth: sameMonth,
                      crossYear: crossYear,
                      selectedIndex: _selectedIndex,
                      avgVal: avgVal,
                      seriesColor: seriesColor,
                      avgColor: lc.warning,
                      gridColor: lc.borderSubtle,
                      labelColor: lc.textSecondary,
                      surfaceColor:
                          Theme.of(context).cardTheme.color ?? Colors.white,
                      fontFamily:
                          DefaultTextStyle.of(context).style.fontFamily,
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

class _DashedMiniSwatch extends StatelessWidget {
  final Color color;

  const _DashedMiniSwatch({required this.color});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(width: 5, height: 1.8, color: color),
        const SizedBox(width: 2),
        Container(width: 5, height: 1.8, color: color),
      ],
    );
  }
}

class _SingleSeriesTrendPainter extends CustomPainter {
  final List<TrendPoint> points;
  final List<double> values;
  final String granularity;
  final bool sameMonth;
  final bool crossYear;
  final int? selectedIndex;
  final double avgVal;
  final Color seriesColor;
  final Color avgColor;
  final Color gridColor;
  final Color labelColor;
  final Color surfaceColor;
  final String? fontFamily;

  _SingleSeriesTrendPainter({
    required this.points,
    required this.values,
    required this.granularity,
    required this.sameMonth,
    required this.crossYear,
    required this.selectedIndex,
    required this.avgVal,
    required this.seriesColor,
    required this.avgColor,
    required this.gridColor,
    required this.labelColor,
    required this.surfaceColor,
    this.fontFamily,
  });

  @override
  void paint(Canvas canvas, Size size) {
    const leftPad = 12.0;
    const rightPad = 12.0;
    const topPad = 24.0;
    const bottomPad = 26.0;

    final plotRect = Rect.fromLTWH(
      leftPad,
      topPad,
      math.max(1.0, size.width - leftPad - rightPad),
      math.max(1.0, size.height - topPad - bottomPad),
    );

    double dataMax = values.first;
    double dataMin = values.first;
    for (final v in values) {
      if (v > dataMax) dataMax = v;
      if (v < dataMin) dataMin = v;
    }

    double minVal = math.min(0.0, math.min(dataMin, avgVal));
    double maxVal = math.max(0.0, math.max(dataMax, avgVal));
    if (maxVal == minVal) {
      maxVal = 100.0;
    } else if (minVal < 0) {
      minVal -= (maxVal - minVal) * 0.08;
    }
    final range = math.max(1e-6, maxVal - minVal);

    double yFor(double v) =>
        plotRect.bottom - ((v - minVal) / range) * plotRect.height;

    final count = points.length;
    final denom = math.max(1, count - 1);
    double xFor(int i) => count <= 1
        ? plotRect.center.dx
        : plotRect.left + (i / denom) * plotRect.width;

    // 1. Top reference line & peak value label (handles positive, zero, and all-negative series)
    final linePaint = Paint()
      ..color = gridColor
      ..strokeWidth = 1;
    canvas.drawLine(
      Offset(plotRect.left, plotRect.top),
      Offset(plotRect.right, plotRect.top),
      linePaint,
    );
    if (dataMax < 0) {
      // All values are negative: keep 0 reference at top and explicitly label actual peak value.
      _drawText(
        canvas,
        '0',
        Offset(plotRect.right, plotRect.top - 16),
        alignRight: true,
        color: labelColor,
        fontSize: 10.5,
      );
      final peakY = yFor(dataMax).clamp(plotRect.top + 14, plotRect.bottom - 14);
      _drawText(
        canvas,
        '高 ${_fmtPeak(dataMax)}',
        Offset(plotRect.left, peakY - 13),
        color: seriesColor,
        fontSize: 10.5,
        weight: FontWeight.w600,
      );
    } else {
      final peakText = dataMax > 0 ? _fmtPeak(dataMax) : '0';
      _drawText(
        canvas,
        peakText,
        Offset(plotRect.right, plotRect.top - 16),
        alignRight: true,
        color: labelColor,
        fontSize: 11,
        weight: FontWeight.w600,
      );
    }

    // 2. Bottom baseline & zero line
    final zeroY = yFor(0.0);
    canvas.drawLine(
      Offset(plotRect.left, plotRect.bottom),
      Offset(plotRect.right, plotRect.bottom),
      linePaint,
    );
    if (minVal < 0 && (zeroY - plotRect.bottom).abs() > 2) {
      canvas.drawLine(
        Offset(plotRect.left, zeroY),
        Offset(plotRect.right, zeroY),
        Paint()
          ..color = labelColor.withValues(alpha: 0.45)
          ..strokeWidth = 1.0,
      );
    }

    // 3. Horizontal dashed average line + inline average value label
    final ay = yFor(avgVal).clamp(plotRect.top, plotRect.bottom);
    final dashPaint = Paint()
      ..color = avgColor.withValues(alpha: 0.85)
      ..strokeWidth = 1.3;
    const dashW = 5.0;
    const gapW = 4.0;
    double cx = plotRect.left;
    while (cx < plotRect.right) {
      final next = math.min(cx + dashW, plotRect.right);
      canvas.drawLine(Offset(cx, ay), Offset(next, ay), dashPaint);
      cx += dashW + gapW;
    }
    if (avgVal != 0) {
      // Place average label neatly near right end without colliding with peak label
      final avgLabelY = (ay - plotRect.top) < 18 ? ay + 3 : ay - 14;
      _drawText(
        canvas,
        '均 ${_fmtPeak(avgVal)}',
        Offset(plotRect.right, avgLabelY),
        alignRight: true,
        color: avgColor,
        fontSize: 10,
        weight: FontWeight.w600,
      );
    }

    // 4. Series line, subtle gradient fill & circular point markers
    final pts = [
      for (int i = 0; i < count; i++) Offset(xFor(i), yFor(values[i])),
    ];
    _drawSeries(canvas, plotRect, zeroY, pts, seriesColor);

    // 5. Selected vertical guide & focus halo
    if (selectedIndex != null && selectedIndex! < count) {
      final i = selectedIndex!;
      final sx = pts[i].dx;
      canvas.drawLine(
        Offset(sx, plotRect.top),
        Offset(sx, plotRect.bottom),
        Paint()
          ..color = seriesColor.withValues(alpha: 0.45)
          ..strokeWidth = 1.2,
      );
      canvas.drawCircle(pts[i], 6.5, Paint()..color = surfaceColor);
      canvas.drawCircle(pts[i], 4.8, Paint()..color = seriesColor);
    }

    // 6. Sparse collision-free X-axis date labels
    _drawSparseXLabels(canvas, plotRect, xFor);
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
      canvas.drawCircle(pts.first, 5, Paint()..color = surfaceColor);
      canvas.drawCircle(pts.first, 3.6, Paint()..color = color);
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
            color.withValues(alpha: 0.14),
            color.withValues(alpha: 0.01),
          ],
        ).createShader(plotRect),
    );

    canvas.drawPath(
      linePath,
      Paint()
        ..color = color
        ..strokeWidth = 1.9
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );

    // Crisp bordered node dots (matches clean Shark-style visual density)
    final borderPaint = Paint()
      ..color = color
      ..strokeWidth = 1.4
      ..style = PaintingStyle.stroke;
    final fillZeroPaint = Paint()..color = surfaceColor;
    final fillActivePaint = Paint()..color = color.withValues(alpha: 0.28);

    final showAllDots = pts.length <= 35;
    for (int i = 0; i < pts.length; i++) {
      final nonZero = values[i].abs() > 1e-6;
      if (!showAllDots && !nonZero && i != 0 && i != pts.length - 1) continue;
      final r = pts.length > 24 ? 2.6 : 3.2;
      canvas.drawCircle(pts[i], r, fillZeroPaint);
      if (nonZero) {
        canvas.drawCircle(pts[i], r, fillActivePaint);
      }
      canvas.drawCircle(pts[i], r, borderPaint);
    }
  }

  void _drawSparseXLabels(
    Canvas canvas,
    Rect plotRect,
    double Function(int) xFor,
  ) {
    final count = points.length;
    if (count == 0) return;
    const minSpacingPx = 44.0;
    final maxTicks = (plotRect.width / minSpacingPx).floor().clamp(2, 7);

    final indices = <int>[];
    if (count <= maxTicks) {
      for (int i = 0; i < count; i++) {
        indices.add(i);
      }
    } else {
      indices.add(0);
      final interiorSlots = maxTicks - 2;
      for (int s = 1; s <= interiorSlots; s++) {
        final idx = ((count - 1) * s / (maxTicks - 1)).round();
        if (idx > indices.last && idx < count - 1) {
          indices.add(idx);
        }
      }
      indices.add(count - 1);
    }

    // Final pixel-distance guard so labels never overlap even on very narrow widths
    double? lastPaintedRight;
    final lastIdx = indices.last;
    for (int k = 0; k < indices.length; k++) {
      final i = indices[k];
      final text = _xLabel(points[i].date);
      final tp = _layoutText(text, color: labelColor, fontSize: 10.5);
      final rawX = xFor(i);
      double dx;
      if (count == 1) {
        dx = rawX - tp.width / 2;
      } else if (i == 0) {
        dx = plotRect.left;
      } else if (i == lastIdx) {
        dx = plotRect.right - tp.width;
      } else {
        dx = (rawX - tp.width / 2)
            .clamp(plotRect.left, plotRect.right - tp.width);
      }

      if (lastPaintedRight != null && dx < lastPaintedRight + 8) {
        // Always prioritize keeping the last label; skip only interior collisions
        if (i != lastIdx) continue;
      }
      // If an interior label would collide with the final right-edge label, skip it
      if (i != lastIdx && count > 1) {
        final lastTp = _layoutText(_xLabel(points[lastIdx].date),
            color: labelColor, fontSize: 10.5);
        final lastLeft = plotRect.right - lastTp.width;
        if (dx + tp.width + 8 > lastLeft) continue;
      }

      tp.paint(canvas, Offset(dx, plotRect.bottom + 8));
      lastPaintedRight = dx + tp.width;
    }
  }

  TextPainter _layoutText(
    String text, {
    required Color color,
    double fontSize = 10.5,
    FontWeight weight = FontWeight.normal,
  }) {
    return TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontFamily: fontFamily,
          fontSize: fontSize,
          fontWeight: weight,
          color: color,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
  }

  void _drawText(
    Canvas canvas,
    String text,
    Offset pos, {
    required Color color,
    bool alignRight = false,
    double fontSize = 10.5,
    FontWeight weight = FontWeight.normal,
  }) {
    final tp = _layoutText(
      text,
      color: color,
      fontSize: fontSize,
      weight: weight,
    );
    final dx = alignRight ? pos.dx - tp.width : pos.dx;
    tp.paint(canvas, Offset(dx, pos.dy));
  }

  String _fmtPeak(double v) {
    final rounded = (v * 100).round() / 100;
    if ((rounded - rounded.roundToDouble()).abs() < 1e-6) {
      return rounded.toStringAsFixed(0);
    }
    return rounded.toStringAsFixed(2).replaceFirst(RegExp(r'0$'), '');
  }

  String _xLabel(String raw) {
    if (granularity == 'hour' && raw.length >= 13) {
      return raw.substring(11, 13);
    }
    if (granularity == 'month' && raw.length >= 7) {
      if (crossYear) return '${raw.substring(0, 4)}/${raw.substring(5, 7)}';
      return '${int.tryParse(raw.substring(5, 7)) ?? raw}月';
    }
    if (raw.length >= 10) {
      if (sameMonth) return raw.substring(8, 10);
      if (crossYear) {
        return '${raw.substring(2, 4)}/${raw.substring(5, 7)}/${raw.substring(8, 10)}';
      }
      return raw.substring(5, 10);
    }
    return raw;
  }

  @override
  bool shouldRepaint(covariant _SingleSeriesTrendPainter old) =>
      old.points != points ||
      old.values != values ||
      old.selectedIndex != selectedIndex ||
      old.avgVal != avgVal ||
      old.seriesColor != seriesColor ||
      old.sameMonth != sameMonth ||
      old.crossYear != crossYear;
}
