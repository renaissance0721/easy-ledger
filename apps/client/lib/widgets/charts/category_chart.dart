import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import '../../models/ledger_models.dart';
import '../../state/ledger_controller.dart';
import '../../theme/app_theme.dart';
import '../../utils/formatters.dart';
import '../money_text.dart';

/// Smart category visualization:
/// - Renders a clean Donut Chart + ranked breakdown when all items are non-negative and have shareBps.
/// - Automatically switches to a Diverging Positive/Negative Bar Chart when any item is negative or shareBps is null.
class CategoryDistributionSection extends StatelessWidget {
  final List<CategoryStatItem> items;
  final String kind; // 'expense' | 'income'
  final String currency;
  final ValueChanged<CategoryStatItem> onTapCategory;

  const CategoryDistributionSection({
    super.key,
    required this.items,
    required this.kind,
    required this.currency,
    required this.onTapCategory,
  });

  @override
  Widget build(BuildContext context) {
    final lc = context.ledgerColors;
    final filtered = items.where((i) => i.kind == kind).toList();
    if (filtered.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 28),
        child: Center(
          child: Text(
            kind == 'expense' ? '当前范围暂无支出分类记录' : '当前范围暂无收入分类记录',
            style: TextStyle(color: lc.textSecondary, fontSize: 13.5),
          ),
        ),
      );
    }

    final hasNegativeOrNullShare =
        filtered.any((e) => e.isNegative || e.shareBps == null);

    if (hasNegativeOrNullShare) {
      return _DivergingBarList(
        items: filtered,
        currency: currency,
        onTapCategory: onTapCategory,
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 560;
        final donut = _CategoryDonutChart(
          items: filtered,
          currency: currency,
          kind: kind,
        );
        final list = _CategoryRankedList(
          items: filtered,
          currency: currency,
          onTapCategory: onTapCategory,
        );
        if (wide) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              SizedBox(width: 210, height: 210, child: donut),
              const SizedBox(width: 24),
              Expanded(child: list),
            ],
          );
        }
        return Column(
          children: [
            SizedBox(width: 186, height: 186, child: donut),
            const SizedBox(height: 18),
            list,
          ],
        );
      },
    );
  }
}

class _CategoryDonutChart extends StatelessWidget {
  final List<CategoryStatItem> items;
  final String currency;
  final String kind;

  const _CategoryDonutChart({
    required this.items,
    required this.currency,
    required this.kind,
  });

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final lc = context.ledgerColors;
    final colors = [
      for (int i = 0; i < items.length; i++) _colorForItem(items[i], i, ctrl),
    ];
    final top = items.first;

    return Stack(
      alignment: Alignment.center,
      children: [
        CustomPaint(
          size: const Size.square(200),
          painter: _DonutPainter(
            shares: items.map((e) => (e.shareBps ?? 0) / 10000.0).toList(),
            colors: colors,
            gapColor: Theme.of(context).cardTheme.color ?? Colors.white,
          ),
        ),
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '最高${kind == 'expense' ? '支出' : '收入'}',
              style: TextStyle(fontSize: 11, color: lc.textSecondary),
            ),
            const SizedBox(height: 2),
            Text(
              top.name,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            Text(
              LedgerFormat.sharePercent(top.shareBps),
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: colors.first,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _DonutPainter extends CustomPainter {
  final List<double> shares;
  final List<Color> colors;
  final Color gapColor;

  _DonutPainter({
    required this.shares,
    required this.colors,
    required this.gapColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = math.min(size.width, size.height) / 2 - 14;
    const strokeW = 24.0;
    final rect = Rect.fromCircle(center: center, radius: radius);

    double startAngle = -math.pi / 2;
    for (int i = 0; i < shares.length; i++) {
      final sweep = shares[i].clamp(0.0, 1.0) * math.pi * 2;
      if (sweep <= 0.001) continue;
      final paint = Paint()
        ..color = colors[i]
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeW
        ..strokeCap = StrokeCap.butt;
      canvas.drawArc(rect, startAngle, sweep, false, paint);
      if (shares.length > 1) {
        final sepAngle = startAngle;
        final p1 = Offset(
          center.dx + (radius - strokeW / 2) * math.cos(sepAngle),
          center.dy + (radius - strokeW / 2) * math.sin(sepAngle),
        );
        final p2 = Offset(
          center.dx + (radius + strokeW / 2) * math.cos(sepAngle),
          center.dy + (radius + strokeW / 2) * math.sin(sepAngle),
        );
        canvas.drawLine(
          p1,
          p2,
          Paint()
            ..color = gapColor
            ..strokeWidth = 2,
        );
      }
      startAngle += sweep;
    }
  }

  @override
  bool shouldRepaint(covariant _DonutPainter old) => old.shares != shares;
}

class _CategoryRankedList extends StatelessWidget {
  final List<CategoryStatItem> items;
  final String currency;
  final ValueChanged<CategoryStatItem> onTapCategory;

  const _CategoryRankedList({
    required this.items,
    required this.currency,
    required this.onTapCategory,
  });

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final lc = context.ledgerColors;

    return Column(
      children: [
        for (int i = 0; i < items.length; i++) ...[
          if (i > 0) const SizedBox(height: 10),
          _CategoryRow(
            item: items[i],
            color: _colorForItem(items[i], i, ctrl),
            currency: currency,
            onTap: () => onTapCategory(items[i]),
            lc: lc,
          ),
        ],
      ],
    );
  }
}

class _CategoryRow extends StatelessWidget {
  final CategoryStatItem item;
  final Color color;
  final String currency;
  final VoidCallback onTap;
  final LedgerColors lc;

  const _CategoryRow({
    required this.item,
    required this.color,
    required this.currency,
    required this.onTap,
    required this.lc,
  });

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final cat = ctrl.categoryById(item.categoryId);
    final iconKey = item.icon ?? cat?.icon;
    final fraction = ((item.shareBps ?? 0) / 10000.0).clamp(0.0, 1.0);

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        child: Column(
          children: [
            Row(
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Icon(
                    LedgerIcons.forCategory(iconKey, item.categoryId, item.kind),
                    color: color,
                    size: 17,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.archived ? '${item.name}（已归档）' : item.name,
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        '${item.transactionCount} 笔 · 占比 ${LedgerFormat.sharePercent(item.shareBps)}',
                        style: TextStyle(fontSize: 11.5, color: lc.textSecondary),
                      ),
                    ],
                  ),
                ),
                MoneyText(
                  item.amount,
                  currency: currency,
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                ),
                const SizedBox(width: 4),
                Icon(Icons.chevron_right_rounded,
                    size: 18, color: lc.textSecondary),
              ],
            ),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: fraction,
                minHeight: 5,
                backgroundColor: lc.borderSubtle.withValues(alpha: 0.6),
                valueColor: AlwaysStoppedAnimation(color),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Positive/Negative diverging bar chart when refunds exceed expenses (shareBps is null).
class _DivergingBarList extends StatelessWidget {
  final List<CategoryStatItem> items;
  final String currency;
  final ValueChanged<CategoryStatItem> onTapCategory;

  const _DivergingBarList({
    required this.items,
    required this.currency,
    required this.onTapCategory,
  });

  @override
  Widget build(BuildContext context) {
    final lc = context.ledgerColors;
    final maxAbs = items.fold<double>(
      1.0,
      (m, e) => math.max(m, e.chartValue.abs()),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: lc.refundContainer,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            children: [
              Icon(Icons.bar_chart_rounded, size: 18, color: lc.refund),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '存在退款冲减或净额为负的分类，已自动切换为正负条形图（避免环形图误导）。',
                  style: TextStyle(
                    fontSize: 12,
                    color: lc.refund,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        for (final item in items) ...[
          InkWell(
            onTap: () => onTapCategory(item),
            borderRadius: BorderRadius.circular(10),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
              child: Column(
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${item.name}（${item.transactionCount} 笔）',
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      MoneyText(
                        item.amount,
                        currency: currency,
                        color: item.isNegative ? lc.refund : lc.expense,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(Icons.chevron_right_rounded,
                          size: 18, color: lc.textSecondary),
                    ],
                  ),
                  const SizedBox(height: 6),
                  SizedBox(
                    height: 10,
                    child: LayoutBuilder(
                      builder: (context, c) {
                        final half = c.maxWidth / 2;
                        final ratio =
                            (item.chartValue.abs() / maxAbs).clamp(0.0, 1.0);
                        final barW = half * ratio;
                        return Stack(
                          children: [
                            Container(
                              decoration: BoxDecoration(
                                color: lc.borderSubtle.withValues(alpha: 0.45),
                                borderRadius: BorderRadius.circular(5),
                              ),
                            ),
                            Positioned(
                              left: half - 0.5,
                              top: 0,
                              bottom: 0,
                              child:
                                  Container(width: 1, color: lc.textSecondary),
                            ),
                            if (item.isNegative)
                              Positioned(
                                right: half,
                                top: 0,
                                bottom: 0,
                                width: barW,
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: lc.refund,
                                    borderRadius: const BorderRadius.horizontal(
                                      left: Radius.circular(5),
                                    ),
                                  ),
                                ),
                              )
                            else
                              Positioned(
                                left: half,
                                top: 0,
                                bottom: 0,
                                width: barW,
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: lc.expense,
                                    borderRadius: const BorderRadius.horizontal(
                                      right: Radius.circular(5),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

Color _colorForItem(CategoryStatItem item, int idx, LedgerController ctrl) {
  final rawHex = item.color ?? ctrl.categoryById(item.categoryId)?.color;
  if (rawHex != null && rawHex.isNotEmpty) {
    return LedgerIcons.parseColor(rawHex);
  }
  final preset = LedgerIcons.defaultCategoryColor(item.categoryId, item.kind);
  if (preset != const Color(0xFF475569)) return preset;
  return LedgerIcons.palette[idx % LedgerIcons.palette.length];
}
