import 'package:material_ui/material_ui.dart';
import '../models/ledger_models.dart';
import '../state/ledger_controller.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../widgets/ai_placeholder_widgets.dart';
import '../widgets/anchored_dropdown.dart';
import '../widgets/charts/category_chart.dart';
import '../widgets/charts/trend_line_chart.dart';
import '../widgets/money_text.dart';
import '../widgets/state_views.dart';
import '../widgets/transaction_detail_pane.dart';
import '../widgets/transaction_tile.dart';

class ReportsPage extends StatefulWidget {
  const ReportsPage({super.key});

  @override
  State<ReportsPage> createState() => _ReportsPageState();
}

class _ReportsPageState extends State<ReportsPage> {
  String _period = 'month'; // day | week | month | year | custom
  late DateTime _anchorDate;
  String? _customStart;
  String? _customEndExclusive;
  String? _walletFilter;
  String? _ledgerFilter;
  bool _ledgerFilterOverridden = false;
  String _trendKind = 'expense'; // expense | income
  String _categoryKind = 'expense'; // expense | income

  TrendReportData? _trend;
  CategoryReportData? _categories;
  CompareReportData? _compare;
  bool _loading = true;
  Object? _error;

  int _lastRev = -1;
  String _lastView = '';
  int _lastWeekStart = -1;
  String? _lastGlobalLedgerId;
  bool _anchorInitialized = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final ctrl = LedgerScope.of(context);
    if (!_anchorInitialized) {
      _anchorDate = LedgerFormat.parseYmd(ctrl.effectiveToday);
      _anchorInitialized = true;
    }
    final globalLedgerChanged = _lastGlobalLedgerId != ctrl.activeLedgerId;
    if (globalLedgerChanged) {
      _lastGlobalLedgerId = ctrl.activeLedgerId;
      if (!_ledgerFilterOverridden) {
        _ledgerFilter = ctrl.activeLedgerId;
      }
    }
    if (_lastRev != ctrl.dataRevision ||
        _lastView != ctrl.view ||
        _lastWeekStart != ctrl.weekStartsOn ||
        globalLedgerChanged) {
      _lastRev = ctrl.dataRevision;
      _lastView = ctrl.view;
      _lastWeekStart = ctrl.weekStartsOn;
      _loadReports();
    }
  }

  Map<String, dynamic> _queryParams(LedgerController ctrl) => {
        'view': ctrl.view,
        'period': _period,
        'weekStartsOn': ctrl.weekStartsOn,
        if (ctrl.fixedToday != null) 'asOfDate': ctrl.fixedToday,
        if (_period == 'custom' &&
            _customStart != null &&
            _customEndExclusive != null) ...{
          'startDate': _customStart,
          'endDateExclusive': _customEndExclusive,
        } else
          'anchorDate': LedgerFormat.dateYmd(_anchorDate),
        if (_walletFilter != null) 'walletId': _walletFilter,
        if (_ledgerFilter != null) 'ledgerId': _ledgerFilter,
      };

  Future<void> _loadReports() async {
    final ctrl = LedgerScope.of(context);
    if (!ctrl.isReady) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final params = _queryParams(ctrl);
      // Overview uses groupBy: 'parent' so parent sums already include all children cleanly.
      final res = await Future.wait([
        ctrl.ledger.call('reports.trend', params),
        ctrl.ledger.call('reports.categories', {
          ...params,
          'groupBy': 'parent',
        }),
        ctrl.ledger.call('reports.compare', {
          ...params,
          'groupBy': 'parent',
        }),
      ]);
      if (!mounted) return;
      setState(() {
        _trend = TrendReportData.fromJson(res[0]);
        _categories = CategoryReportData.fromJson(res[1]);
        _compare = CompareReportData.fromJson(res[2]);
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  void _stepPeriod(int delta) {
    setState(() {
      switch (_period) {
        case 'day':
          _anchorDate = _anchorDate.add(Duration(days: delta));
        case 'week':
          _anchorDate = _anchorDate.add(Duration(days: 7 * delta));
        case 'month':
          _anchorDate =
              DateTime(_anchorDate.year, _anchorDate.month + delta, 1);
        case 'year':
          _anchorDate = DateTime(_anchorDate.year + delta, 1, 1);
      }
    });
    _loadReports();
  }

  Future<void> _manualRefresh() async {
    final ctrl = LedgerScope.of(context);
    await ctrl.refreshAll();
    if (mounted) await _loadReports();
  }

  Future<void> _pickCustomRange() async {
    final base = _anchorDate;
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(2035),
      initialDateRange: DateTimeRange(
        start: DateTime(base.year, base.month, 1),
        end: base,
      ),
      locale: const Locale('zh', 'CN'),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _period = 'custom';
      _customStart = LedgerFormat.dateYmd(picked.start);
      _customEndExclusive =
          LedgerFormat.dateYmd(picked.end.add(const Duration(days: 1)));
    });
    _loadReports();
  }

  String _periodTitle() {
    if (_trend != null && _period == 'custom') {
      return '${_trend!.summary.startDate} 起';
    }
    return switch (_period) {
      'day' => LedgerFormat.dateYmd(_anchorDate),
      'week' => _trend != null
          ? '${_trend!.summary.startDate} 周'
          : LedgerFormat.dateYmd(_anchorDate),
      'year' => '${_anchorDate.year} 年',
      _ => '${_anchorDate.year} 年 ${_anchorDate.month} 月',
    };
  }

  void _openBreakdown({
    required String title,
    String? categoryId,
    String? singleDate,
    String? currency,
  }) {
    final ctrl = LedgerScope.of(context);
    final params = _queryParams(ctrl);
    if (categoryId != null) params['categoryId'] = categoryId;
    if (currency != null) params['currency'] = currency;
    if (singleDate != null) {
      params['period'] = 'day';
      params['anchorDate'] = singleDate;
      params.remove('startDate');
      params.remove('endDateExclusive');
    }
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => _ReportBreakdownPage(
          title: title,
          params: params,
          view: ctrl.view,
          showSubcategoryBreakdown: categoryId != null,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final lc = context.ledgerColors;
    final cs = Theme.of(context).colorScheme;
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final wallets = ctrl.allWallets?.items ?? const <WalletItem>[];

    return Scaffold(
      appBar: AppBar(
        title: Text(wide ? '图表统计' : '统计'),
        actions: [
          IconButton(
            tooltip: '视图口径说明',
            onPressed: () {
              showDialog<void>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: const Text('统计口径说明'),
                  content: const Text(
                    '资金收支：向不可提现余额账户充值时计入支出，使用其消费不重复计支出。\n\n实际消费：余额充值仅计手续费，使用不可提现余额消费及退款在此体现净消费。',
                  ),
                  actions: [
                    FilledButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      child: const Text('知道了'),
                    ),
                  ],
                ),
              );
            },
            icon: const Icon(Icons.help_outline_rounded, size: 20),
          ),
          if (ctrl.showAiPreviewSlots) ...[
            AskAiContextButton(
              pageName: '图表统计',
              compact: !wide,
              contextSummary:
                  '${_periodTitle()} · ${LedgerFormat.viewLabel(ctrl.view)}',
            ),
            const SizedBox(width: 4),
          ],
          IconButton(
            tooltip: '刷新报表',
            onPressed: _loading ? null : _manualRefresh,
            icon: const Icon(Icons.refresh_rounded),
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _manualRefresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.symmetric(
            horizontal: wide ? 24 : 16,
            vertical: 16,
          ),
          children: [
          // Period Selector + Anchor Stepper + Wallet Filter
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Wrap(
                spacing: 12,
                runSpacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                alignment: WrapAlignment.spaceBetween,
                children: [
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'day', label: Text('日')),
                      ButtonSegment(value: 'week', label: Text('周')),
                      ButtonSegment(value: 'month', label: Text('月')),
                      ButtonSegment(value: 'year', label: Text('年')),
                    ],
                    selected: _period == 'custom' ? const <String>{} : {_period},
                    emptySelectionAllowed: true,
                    onSelectionChanged: (s) {
                      if (s.isEmpty) return;
                      setState(() => _period = s.first);
                      _loadReports();
                    },
                    style: const ButtonStyle(
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 2,
                    runSpacing: 4,
                    children: [
                      if (_period != 'custom')
                        IconButton(
                          tooltip: '上一周期',
                          visualDensity: VisualDensity.compact,
                          onPressed: () => _stepPeriod(-1),
                          icon: const Icon(Icons.chevron_left_rounded),
                        ),
                      Text(
                        _periodTitle(),
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (_period != 'custom')
                        IconButton(
                          tooltip: '下一周期',
                          visualDensity: VisualDensity.compact,
                          onPressed: () => _stepPeriod(1),
                          icon: const Icon(Icons.chevron_right_rounded),
                        ),
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                        onPressed: _pickCustomRange,
                        icon: const Icon(Icons.date_range_rounded, size: 16),
                        label: const Text('自定义'),
                      ),
                    ],
                  ),
                  if (ctrl.allLedgers.length > 1 || _ledgerFilter != null)
                    SizedBox(
                      width: 170,
                      child: AnchoredDropdownField<String?>(
                        value: _ledgerFilter,
                        decoration: const InputDecoration(
                          labelText: '按账本筛选',
                          isDense: true,
                          contentPadding:
                              EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        ),
                        options: [
                          const AnchoredOption(value: null, label: '全部账本'),
                          for (final l in ctrl.allLedgers)
                            AnchoredOption(
                              value: l.id,
                              label: l.archived ? '${l.name}（已归档）' : l.name,
                            ),
                        ],
                        onChanged: (v) {
                          setState(() {
                            _ledgerFilter = v;
                            _ledgerFilterOverridden = v != ctrl.activeLedgerId;
                          });
                          _loadReports();
                        },
                      ),
                    ),
                  if (wallets.isNotEmpty)
                    SizedBox(
                      width: 190,
                      child: AnchoredDropdownField<String?>(
                        value: _walletFilter,
                        decoration: const InputDecoration(
                          labelText: '按钱包筛选',
                          isDense: true,
                          contentPadding:
                              EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        ),
                        options: [
                          const AnchoredOption(value: null, label: '全部钱包'),
                          for (final w in wallets)
                            AnchoredOption(value: w.id, label: w.name),
                        ],
                        onChanged: (v) {
                          setState(() => _walletFilter = v);
                          _loadReports();
                        },
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),

          if (_loading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 48),
              child: LoadingStateView(message: '正在汇总统计报表...'),
            )
          else if (_error != null)
            ErrorStateCard(error: _error!, onRetry: _loadReports)
          else if (_trend != null && _categories != null) ...[
            if (_trend!.summary.unconvertedCount > 0) ...[
              Container(
                padding: const EdgeInsets.all(12),
                margin: const EdgeInsets.only(bottom: 14),
                decoration: BoxDecoration(
                  color: lc.warningContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  '已汇总可折算部分，还有 ${_trend!.summary.unconvertedCount} 笔交易待补汇率。',
                  style:
                      TextStyle(color: lc.warning, fontWeight: FontWeight.w600),
                ),
              ),
            ],
            _ReportKpiGrid(
              summary: _trend!.summary,
              compare: _compare,
              wide: wide,
            ),
            if (_trend!.summary.hasForeignCurrency) ...[
              const SizedBox(height: 12),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.currency_exchange_rounded,
                            size: 16,
                            color: cs.primary,
                          ),
                          const SizedBox(width: 6),
                          const Text(
                            '分币种原币收支（点击查看明细）',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final item in _trend!.summary.byCurrency)
                            ActionChip(
                              key: Key('report_currency_chip_${item.currency}'),
                              avatar: CircleAvatar(
                                radius: 11,
                                backgroundColor:
                                    cs.primary.withValues(alpha: 0.12),
                                child: Text(
                                  LedgerFormat.currencySymbol(item.currency)
                                      .trim(),
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    color: cs.primary,
                                  ),
                                ),
                              ),
                              label: Text(
                                [
                                  item.currency,
                                  if (item.hasExpense)
                                    '支 ${LedgerFormat.money(item.expense, currency: item.currency, digits: item.digits)}',
                                  if (item.hasIncome)
                                    '收 ${LedgerFormat.money(item.income, currency: item.currency, digits: item.digits)}',
                                ].join(' · '),
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  fontFeatures: [FontFeature.tabularFigures()],
                                ),
                              ),
                              onPressed: () => _openBreakdown(
                                title:
                                    '${item.currency} 明细（${LedgerFormat.viewLabel(ctrl.view)}）',
                                currency: item.currency,
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
            const SizedBox(height: 16),

            // Trend Line Chart Card
            Card(
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: wide ? 18 : 12,
                  vertical: 14,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: double.infinity,
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Text(
                                '收支趋势',
                                style: TextStyle(
                                    fontSize: 16, fontWeight: FontWeight.w700),
                              ),
                              const SizedBox(width: 8),
                              TagBadge(
                                text: switch (_trend!.granularity) {
                                  'hour' => '按小时',
                                  'month' => '按月',
                                  _ => '按天',
                                },
                                color: cs.primary,
                              ),
                            ],
                          ),
                          SegmentedButton<String>(
                            key: const Key('trend_kind_selector'),
                            showSelectedIcon: false,
                            segments: const [
                              ButtonSegment(value: 'expense', label: Text('支出')),
                              ButtonSegment(value: 'income', label: Text('收入')),
                            ],
                            selected: {_trendKind},
                            onSelectionChanged: (s) =>
                                setState(() => _trendKind = s.first),
                            style: const ButtonStyle(
                              visualDensity: VisualDensity.compact,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    TrendLineChart(
                      report: _trend!,
                      kind: _trendKind,
                      onSelectPoint: (pt) => _openBreakdown(
                        title: '${pt.date} 明细',
                        singleDate: pt.date,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),

            // Parent-Rolled-Up Category Distribution & Ranked Breakdown Card
            Card(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: double.infinity,
                      child: Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            wide ? '分类构成（按父级汇总）' : '分类构成',
                            style: const TextStyle(
                                fontSize: 16, fontWeight: FontWeight.w700),
                          ),
                          SegmentedButton<String>(
                            showSelectedIcon: false,
                            segments: const [
                              ButtonSegment(value: 'expense', label: Text('支出')),
                              ButtonSegment(value: 'income', label: Text('收入')),
                            ],
                            selected: {_categoryKind},
                            onSelectionChanged: (s) =>
                                setState(() => _categoryKind = s.first),
                            style: const ButtonStyle(
                              visualDensity: VisualDensity.compact,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    CategoryDistributionSection(
                      items: _categories!.items,
                      kind: _categoryKind,
                      currency: _categories!.summary.currency,
                      onTapCategory: (cat) => _openBreakdown(
                        title:
                            '${cat.name}（${LedgerFormat.viewLabel(ctrl.view)}）',
                        categoryId: cat.categoryId,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (_compare != null) ...[
              const SizedBox(height: 16),
              _PeriodComparisonCard(
                compare: _compare!,
                kind: _categoryKind,
              ),
            ],
          ],
          const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }
}

class _ReportKpiGrid extends StatelessWidget {
  final SummaryMetrics summary;
  final CompareReportData? compare;
  final bool wide;

  const _ReportKpiGrid({
    required this.summary,
    this.compare,
    required this.wide,
  });

  String _deltaFooter(String fallback, String? delta, int? bps) {
    if (delta == null) return fallback;
    final sign = delta.startsWith('-') ? '' : '+';
    final pct = bps == null
        ? ''
        : ' (${bps >= 0 ? '+' : ''}${(bps / 100).toStringAsFixed(1)}%)';
    return '较上期 $sign¥$delta$pct';
  }

  @override
  Widget build(BuildContext context) {
    final lc = context.ledgerColors;
    final cs = Theme.of(context).colorScheme;
    final cards = [
      _KpiCard(
        title: '净支出',
        value: summary.expense,
        currency: summary.currency,
        color: summary.expense.startsWith('-') ? lc.refund : lc.expense,
        footer: compare != null
            ? _deltaFooter(
                '统计口径净额',
                compare!.expenseDelta,
                compare!.expenseChangeBps,
              )
            : (summary.expense.startsWith('-') ? '退款冲减大于支出' : '统计口径净额'),
      ),
      _KpiCard(
        title: '总收入',
        value: summary.income,
        currency: summary.currency,
        color: lc.income,
        footer: compare != null
            ? _deltaFooter(
                '日均收入 ${LedgerFormat.money(summary.dailyAvgIncome ?? '0.00')}',
                compare!.incomeDelta,
                compare!.incomeChangeBps,
              )
            : '日均收入 ${LedgerFormat.money(summary.dailyAvgIncome ?? '0.00')}',
      ),
      _KpiCard(
        title: '期间结余',
        value: summary.net,
        currency: summary.currency,
        color: summary.net.startsWith('-') ? lc.expense : cs.primary,
        footer: compare != null
            ? '较上期 ${compare!.netDelta.startsWith('-') ? '' : '+'}¥${compare!.netDelta}'
            : '${summary.transactionCount} 笔有效交易',
      ),
      _KpiCard(
        title: '日均支出',
        value: summary.dailyAvgExpense ?? '0.00',
        currency: summary.currency,
        color: lc.warning,
        footer: '按已过 ${summary.elapsedDays ?? 0} 自然日计算',
      ),
    ];

    if (wide) {
      return Row(
        children: [
          for (int i = 0; i < cards.length; i++) ...[
            if (i > 0) const SizedBox(width: 12),
            Expanded(child: cards[i]),
          ],
        ],
      );
    }

    return GridView.count(
      crossAxisCount: 2,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      crossAxisSpacing: 12,
      mainAxisSpacing: 12,
      childAspectRatio: 1.35,
      children: cards,
    );
  }
}

class _KpiCard extends StatelessWidget {
  final String title;
  final String value;
  final String currency;
  final Color color;
  final String footer;

  const _KpiCard({
    required this.title,
    required this.value,
    required this.currency,
    required this.color,
    required this.footer,
  });

  @override
  Widget build(BuildContext context) {
    final lc = context.ledgerColors;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(15),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(title, style: TextStyle(fontSize: 12, color: lc.textSecondary)),
            const SizedBox(height: 6),
            MoneyText(
              value,
              currency: currency,
              shrinkDecimals: true,
              color: color,
              style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 4),
            Text(
              footer,
              style: TextStyle(fontSize: 11.5, color: lc.textSecondary),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }
}

class _ReportBreakdownPage extends StatefulWidget {
  final String title;
  final Map<String, dynamic> params;
  final String view;
  final bool showSubcategoryBreakdown;

  const _ReportBreakdownPage({
    required this.title,
    required this.params,
    required this.view,
    this.showSubcategoryBreakdown = false,
  });

  @override
  State<_ReportBreakdownPage> createState() => _ReportBreakdownPageState();
}

class _ReportBreakdownPageState extends State<_ReportBreakdownPage> {
  TransactionPageData? _page;
  List<CategoryStatItem> _subItems = const [];
  String _sort = 'time_desc'; // time_desc | amount_desc | amount_asc
  bool _loading = true;
  Object? _error;
  int _lastRev = -1;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final rev = LedgerScope.of(context).dataRevision;
    if (_lastRev != rev) {
      _lastRev = rev;
      _load();
    }
  }

  Future<void> _manualRefresh() async {
    final ctrl = LedgerScope.of(context);
    await ctrl.refreshAll();
    if (!mounted) return;
    _lastRev = ctrl.dataRevision;
    await _load();
  }

  Future<void> _load() async {
    final ctrl = LedgerScope.of(context);
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final futures = <Future<dynamic>>[
        ctrl.ledger.call('reports.breakdown', {
          ...widget.params,
          'sort': _sort,
          'limit': 100,
        }),
        if (widget.showSubcategoryBreakdown)
          ctrl.ledger.call('reports.categories', widget.params),
      ];
      final res = await Future.wait(futures);
      if (!mounted) return;
      setState(() {
        _page = TransactionPageData.fromJson(
          Map<String, dynamic>.from(res[0] as Map),
        );
        if (widget.showSubcategoryBreakdown && res.length > 1) {
          _subItems = CategoryReportData.fromJson(
            Map<String, dynamic>.from(res[1] as Map),
          ).items;
        }
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final lc = context.ledgerColors;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        actions: [
          IconButton(
            key: const Key('drilldown_refresh_btn'),
            tooltip: '刷新明细',
            onPressed: _loading ? null : _manualRefresh,
            icon: const Icon(Icons.refresh_rounded),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: _loading && _page == null
          ? const LoadingStateView(message: '加载分类下钻明细...')
          : _error != null
              ? ErrorStateCard(error: _error!, onRetry: _manualRefresh)
              : RefreshIndicator(
                  onRefresh: _manualRefresh,
                  child: (_page == null || _page!.items.isEmpty)
                      ? ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: const EdgeInsets.all(16),
                          children: const [
                            EmptyStateCard(
                              icon: Icons.inbox_outlined,
                              title: '暂无命中交易',
                              subtitle: '该筛选条件下没有匹配的统计明细。',
                            ),
                          ],
                        )
                      : ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: const EdgeInsets.all(16),
                          children: [
                        if (_page!.summary != null)
                          Card(
                            color: lc.surfaceSubtle,
                            child: Padding(
                              padding: const EdgeInsets.all(14),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Text(
                                        '共 ${_page!.totalCount} 笔命中',
                                        style: const TextStyle(
                                            fontWeight: FontWeight.w700),
                                      ),
                                      const Spacer(),
                                      Text(
                                        '命中支出 ',
                                        style: TextStyle(
                                            fontSize: 12,
                                            color: lc.textSecondary),
                                      ),
                                      MoneyText(
                                        _page!.summary!.expense,
                                        color: lc.expense,
                                        style: const TextStyle(
                                            fontWeight: FontWeight.w700),
                                      ),
                                      const SizedBox(width: 12),
                                      Text(
                                        '命中收入 ',
                                        style: TextStyle(
                                            fontSize: 12,
                                            color: lc.textSecondary),
                                      ),
                                      MoneyText(
                                        _page!.summary!.income,
                                        color: lc.income,
                                        style: const TextStyle(
                                            fontWeight: FontWeight.w700),
                                      ),
                                    ],
                                  ),
                                  if (_page!.summary!.hasForeignCurrency) ...[
                                    const SizedBox(height: 8),
                                    Wrap(
                                      spacing: 8,
                                      runSpacing: 6,
                                      crossAxisAlignment:
                                          WrapCrossAlignment.center,
                                      children: [
                                        Text(
                                          '按原币：',
                                          style: TextStyle(
                                            fontSize: 11.5,
                                            color: lc.textSecondary,
                                          ),
                                        ),
                                        for (final c
                                            in _page!.summary!.byCurrency)
                                          Text(
                                            [
                                              c.currency,
                                              if (c.hasExpense)
                                                '支 ${LedgerFormat.money(c.expense, currency: c.currency, digits: c.digits)}',
                                              if (c.hasIncome)
                                                '收 ${LedgerFormat.money(c.income, currency: c.currency, digits: c.digits)}',
                                            ].join(' '),
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w600,
                                              color: c.currency == 'CNY'
                                                  ? lc.textSecondary
                                                  : Theme.of(context)
                                                      .colorScheme
                                                      .primary,
                                              fontFeatures: const [
                                                FontFeature.tabularFigures(),
                                              ],
                                            ),
                                          ),
                                      ],
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        if (_subItems.length > 1) ...[
                          const SizedBox(height: 12),
                          Card(
                            child: Padding(
                              padding: const EdgeInsets.all(14),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    '细分项分布（含直记与子分类）',
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  for (final s in _subItems)
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                          vertical: 4),
                                      child: Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              '${s.name}（${s.transactionCount} 笔）',
                                              style:
                                                  const TextStyle(fontSize: 13),
                                            ),
                                          ),
                                          MoneyText(
                                            s.amount,
                                            style: const TextStyle(
                                              fontSize: 13.5,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(height: 12),
                        SizedBox(
                          width: double.infinity,
                          child: SegmentedButton<String>(
                            key: const Key('report_breakdown_sort_bar'),
                            showSelectedIcon: false,
                            segments: const [
                              ButtonSegment(
                                value: 'time_desc',
                                label: Text('时间排序'),
                              ),
                              ButtonSegment(
                                value: 'amount_desc',
                                label: Text('价格由高到低'),
                              ),
                              ButtonSegment(
                                value: 'amount_asc',
                                label: Text('价格由低到高'),
                              ),
                            ],
                            selected: {_sort},
                            onSelectionChanged: (s) {
                              if (s.first == _sort) return;
                              setState(() => _sort = s.first);
                              _load();
                            },
                            style: const ButtonStyle(
                              visualDensity: VisualDensity.compact,
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Card(
                          child: Column(
                            children: [
                              for (int i = 0; i < _page!.items.length; i++) ...[
                                if (i > 0) const Divider(),
                                TransactionTile(
                                  tx: _page!.items[i],
                                  view: widget.view,
                                  dateOnlySubtitle: true,
                                  onTap: () {
                                    Navigator.of(context).push(
                                      MaterialPageRoute(
                                        builder: (_) => TransactionDetailPage(
                                          transactionId: _page!.items[i].id,
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                ),
    );
  }
}

class _PeriodComparisonCard extends StatelessWidget {
  final CompareReportData compare;
  final String kind;

  const _PeriodComparisonCard({
    required this.compare,
    required this.kind,
  });

  String _bpsText(int? bps) {
    if (bps == null) return '新增';
    final sign = bps >= 0 ? '+' : '';
    return '$sign${(bps / 100).toStringAsFixed(1)}%';
  }

  @override
  Widget build(BuildContext context) {
    final lc = context.ledgerColors;
    final cs = Theme.of(context).colorScheme;
    final rows = compare.categories.where((c) => c.kind == kind).toList();
    final prevStart = compare.previous.startDate ?? '';

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 10,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  '${kind == 'expense' ? '支出' : '收入'}环比上期',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (prevStart.isNotEmpty)
                  TagBadge(
                    text: '对比 $prevStart 起',
                    color: lc.textSecondary,
                    background: lc.surfaceSubtle,
                  ),
              ],
            ),
            const SizedBox(height: 12),
            if (rows.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  '本期与上期均无${kind == 'expense' ? '支出' : '收入'}分类记录',
                  style: TextStyle(fontSize: 13, color: lc.textSecondary),
                ),
              )
            else
              for (int i = 0; i < rows.length; i++) ...[
                if (i > 0) const Divider(height: 16),
                Builder(
                  builder: (_) {
                    final item = rows[i];
                    final isUp = !item.deltaAmount.startsWith('-') &&
                        item.deltaAmount != '0.00';
                    final isDown = item.deltaAmount.startsWith('-');
                    final badgeColor = kind == 'expense'
                        ? (isUp
                            ? lc.expense
                            : (isDown ? lc.income : lc.textSecondary))
                        : (isUp
                            ? lc.income
                            : (isDown ? lc.expense : lc.textSecondary));
                    final deltaSign = item.deltaAmount.startsWith('-') ? '' : '+';
                    return Row(
                      children: [
                        Container(
                          width: 30,
                          height: 30,
                          decoration: BoxDecoration(
                            color: LedgerIcons.parseColor(item.color)
                                .withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Icon(
                            LedgerIcons.forCategory(
                              item.icon,
                              item.categoryId,
                              item.kind,
                              name: item.name,
                            ),
                            size: 16,
                            color: item.color != null
                                ? LedgerIcons.parseColor(item.color)
                                : cs.primary,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                item.name,
                                style: const TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                '本期 ¥${item.currentAmount} · 上期 ¥${item.previousAmount}',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: lc.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              '$deltaSign¥${item.deltaAmount}',
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                color: badgeColor,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                            TagBadge(
                              text: _bpsText(item.changeBps),
                              color: badgeColor,
                              background: badgeColor.withValues(alpha: 0.1),
                            ),
                          ],
                        ),
                      ],
                    );
                  },
                ),
              ],
          ],
        ),
      ),
    );
  }
}
