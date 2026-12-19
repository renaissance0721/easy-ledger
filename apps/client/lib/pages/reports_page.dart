import 'package:material_ui/material_ui.dart';
import '../models/ledger_models.dart';
import '../state/ledger_controller.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../widgets/ai_placeholder_widgets.dart';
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
  String _categoryKind = 'expense'; // expense | income

  TrendReportData? _trend;
  CategoryReportData? _categories;
  bool _loading = true;
  Object? _error;

  int _lastRev = -1;
  String _lastView = '';
  int _lastWeekStart = -1;
  bool _anchorInitialized = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final ctrl = LedgerScope.of(context);
    if (!_anchorInitialized) {
      _anchorDate = LedgerFormat.parseYmd(ctrl.effectiveToday);
      _anchorInitialized = true;
    }
    if (_lastRev != ctrl.dataRevision ||
        _lastView != ctrl.view ||
        _lastWeekStart != ctrl.weekStartsOn) {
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
        if (_period == 'custom' && _customStart != null && _customEndExclusive != null) ...{
          'startDate': _customStart,
          'endDateExclusive': _customEndExclusive,
        } else
          'anchorDate': LedgerFormat.dateYmd(_anchorDate),
        if (_walletFilter != null) 'walletId': _walletFilter,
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
      final res = await Future.wait([
        ctrl.ledger.call('reports.trend', params),
        ctrl.ledger.call('reports.categories', params),
      ]);
      if (!mounted) return;
      setState(() {
        _trend = TrendReportData.fromJson(res[0]);
        _categories = CategoryReportData.fromJson(res[1]);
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
          _anchorDate = DateTime(_anchorDate.year, _anchorDate.month + delta, 1);
        case 'year':
          _anchorDate = DateTime(_anchorDate.year + delta, 1, 1);
      }
    });
    _loadReports();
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
  }) {
    final ctrl = LedgerScope.of(context);
    final params = _queryParams(ctrl);
    if (categoryId != null) params['categoryId'] = categoryId;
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
        title: const Text('双视图统计'),
        actions: [
          ViewModeSwitcher(
            view: ctrl.view,
            compact: !wide,
            onChanged: ctrl.setView,
          ),
          const SizedBox(width: 8),
          if (ctrl.showAiPreviewSlots) ...[
            AskAiContextButton(
              pageName: '双视图统计',
              contextSummary:
                  '${_periodTitle()} · ${LedgerFormat.viewLabel(ctrl.view)}',
            ),
            const SizedBox(width: 8),
          ],
          IconButton(
            tooltip: '刷新报表',
            onPressed: _loading ? null : _loadReports,
            icon: const Icon(Icons.refresh_rounded),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: ListView(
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
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_period != 'custom')
                        IconButton(
                          tooltip: '上一周期',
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
                          onPressed: () => _stepPeriod(1),
                          icon: const Icon(Icons.chevron_right_rounded),
                        ),
                      TextButton.icon(
                        onPressed: _pickCustomRange,
                        icon: const Icon(Icons.date_range_rounded, size: 16),
                        label: const Text('自定义'),
                      ),
                    ],
                  ),
                  if (wallets.isNotEmpty)
                    SizedBox(
                      width: 190,
                      child: DropdownButtonFormField<String?>(
                        initialValue: _walletFilter,
                        isDense: true,
                        decoration: const InputDecoration(
                          labelText: '按钱包筛选',
                          contentPadding:
                              EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        ),
                        items: [
                          const DropdownMenuItem(value: null, child: Text('全部钱包')),
                          for (final w in wallets)
                            DropdownMenuItem(value: w.id, child: Text(w.name)),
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

          // Dual-view semantic hint strip
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: (ctrl.view == 'cash'
                      ? cs.primary.withValues(alpha: 0.08)
                      : lc.prepaidContainer.withValues(alpha: 0.65)),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Icon(
                  ctrl.view == 'cash'
                      ? Icons.account_balance_rounded
                      : Icons.shopping_bag_outlined,
                  size: 17,
                  color: ctrl.view == 'cash' ? cs.primary : lc.prepaid,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    ctrl.view == 'cash'
                        ? '资金收支视图 (cash)：不可提现商家充值计入支出（拆分为充值本金与手续费），消费商家余额记为 0。'
                        : '实际消费视图 (consumption)：商家充值仅计真实手续费，使用商家余额购买服务及退款在此视图体现净消费。',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                      color: ctrl.view == 'cash' ? cs.primary : lc.prepaid,
                    ),
                  ),
                ),
              ],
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
            // Unconverted currency warning if applicable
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
                  style: TextStyle(color: lc.warning, fontWeight: FontWeight.w600),
                ),
              ),
            ],

            // KPI Summary Cards
            _ReportKpiGrid(summary: _trend!.summary, wide: wide),
            const SizedBox(height: 16),

            // Trend Line Chart Card
            Card(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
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
                        const Spacer(),
                        Text(
                          '已过 ${_trend!.summary.elapsedDays ?? 0} 天 · 有记账 ${_trend!.summary.recordedDays} 天',
                          style: TextStyle(fontSize: 12, color: lc.textSecondary),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    TrendLineChart(
                      report: _trend!,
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

            // Category Distribution & Ranked Breakdown Card
            Card(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Text(
                          '分类构成与排行',
                          style: TextStyle(
                              fontSize: 16, fontWeight: FontWeight.w700),
                        ),
                        const Spacer(),
                        SegmentedButton<String>(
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
                    const SizedBox(height: 6),
                    Text(
                      '点击任意分类下钻查看命中的统计明细',
                      style: TextStyle(fontSize: 12, color: lc.textSecondary),
                    ),
                    const SizedBox(height: 16),
                    CategoryDistributionSection(
                      items: _categories!.items,
                      kind: _categoryKind,
                      currency: _categories!.summary.currency,
                      onTapCategory: (cat) => _openBreakdown(
                        title: '${cat.name}（${LedgerFormat.viewLabel(ctrl.view)}）',
                        categoryId: cat.categoryId,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}

class _ReportKpiGrid extends StatelessWidget {
  final SummaryMetrics summary;
  final bool wide;

  const _ReportKpiGrid({required this.summary, required this.wide});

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
        footer: summary.expense.startsWith('-') ? '退款冲减大于支出' : '统计口径净额',
      ),
      _KpiCard(
        title: '总收入',
        value: summary.income,
        currency: summary.currency,
        color: lc.income,
        footer: '日均收入 ${LedgerFormat.money(summary.dailyAvgIncome ?? '0.00')}',
      ),
      _KpiCard(
        title: '期间结余',
        value: summary.net,
        currency: summary.currency,
        color: summary.net.startsWith('-') ? lc.expense : cs.primary,
        footer: '${summary.transactionCount} 笔有效交易',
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
      childAspectRatio: 1.55,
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

  const _ReportBreakdownPage({
    required this.title,
    required this.params,
    required this.view,
  });

  @override
  State<_ReportBreakdownPage> createState() => _ReportBreakdownPageState();
}

class _ReportBreakdownPageState extends State<_ReportBreakdownPage> {
  TransactionPageData? _page;
  bool _loading = true;
  Object? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final ctrl = LedgerScope.of(context);
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final raw = await ctrl.ledger.call('reports.breakdown', {
        ...widget.params,
        'limit': 100,
      });
      if (!mounted) return;
      setState(() {
        _page = TransactionPageData.fromJson(raw);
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
      appBar: AppBar(title: Text(widget.title)),
      body: _loading
          ? const LoadingStateView(message: '加载分类下钻明细...')
          : _error != null
              ? ErrorStateCard(error: _error!, onRetry: _load)
              : (_page == null || _page!.items.isEmpty)
                  ? const EmptyStateCard(
                      icon: Icons.inbox_outlined,
                      title: '暂无命中交易',
                      subtitle: '该筛选条件下没有匹配的统计明细。',
                    )
                  : ListView(
                      padding: const EdgeInsets.all(16),
                      children: [
                        if (_page!.summary != null)
                          Card(
                            color: lc.surfaceSubtle,
                            child: Padding(
                              padding: const EdgeInsets.all(14),
                              child: Row(
                                children: [
                                  Text(
                                    '共 ${_page!.totalCount} 笔命中',
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w700),
                                  ),
                                  const Spacer(),
                                  Text('命中支出 ',
                                      style: TextStyle(
                                          fontSize: 12, color: lc.textSecondary)),
                                  MoneyText(
                                    _page!.summary!.expense,
                                    color: lc.expense,
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w700),
                                  ),
                                  const SizedBox(width: 12),
                                  Text('命中收入 ',
                                      style: TextStyle(
                                          fontSize: 12, color: lc.textSecondary)),
                                  MoneyText(
                                    _page!.summary!.income,
                                    color: lc.income,
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w700),
                                  ),
                                ],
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
    );
  }
}
