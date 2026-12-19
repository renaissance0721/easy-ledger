import 'package:easy_ledger/easy_ledger.dart';
import 'package:material_ui/material_ui.dart';
import '../models/ledger_models.dart';
import '../state/ledger_controller.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../widgets/money_text.dart';
import '../widgets/state_views.dart';
import '../widgets/transaction_detail_pane.dart';
import '../widgets/transaction_tile.dart';

class TransactionsPage extends StatefulWidget {
  final VoidCallback onOpenNewTransaction;

  const TransactionsPage({super.key, required this.onOpenNewTransaction});

  @override
  State<TransactionsPage> createState() => _TransactionsPageState();
}

class _TransactionsPageState extends State<TransactionsPage> {
  final _queryCtrl = TextEditingController();
  String? _typeFilter;
  String? _walletFilter;
  String? _categoryFilter;
  String? _startDate;
  String? _endDateExclusive;

  List<TransactionRecord> _items = const [];
  SummaryMetrics? _summary;
  int _totalCount = 0;
  String? _nextCursor;

  bool _loading = true;
  bool _loadingMore = false;
  Object? _error;

  String? _selectedTxId;
  int _lastRev = -1;
  String _lastView = '';

  @override
  void dispose() {
    _queryCtrl.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final ctrl = LedgerScope.of(context);
    if (_lastRev != ctrl.dataRevision || _lastView != ctrl.view) {
      _lastRev = ctrl.dataRevision;
      _lastView = ctrl.view;
      _search(reset: true);
    }
  }

  Future<void> _search({required bool reset}) async {
    final ctrl = LedgerScope.of(context);
    if (!ctrl.isReady) return;
    if (!reset && (_nextCursor == null || _loadingMore)) return;

    setState(() {
      if (reset) {
        _loading = true;
        _error = null;
      } else {
        _loadingMore = true;
      }
    });

    try {
      final args = <String, dynamic>{
        'view': ctrl.view,
        'limit': 30,
        if (_queryCtrl.text.trim().isNotEmpty) 'query': _queryCtrl.text.trim(),
        if (_typeFilter != null) 'type': _typeFilter,
        if (_walletFilter != null) 'walletId': _walletFilter,
        if (_categoryFilter != null) 'categoryId': _categoryFilter,
        if (_startDate != null) 'startDate': _startDate,
        if (_endDateExclusive != null) 'endDateExclusive': _endDateExclusive,
        if (!reset && _nextCursor != null) 'cursor': _nextCursor,
      };
      final raw = await ctrl.ledger.call('transactions.search', args);
      final page = TransactionPageData.fromJson(raw);
      if (!mounted) return;
      setState(() {
        _items = reset ? page.items : [..._items, ...page.items];
        _totalCount = page.totalCount;
        _nextCursor = page.nextCursor;
        _summary = page.summary;
        _loading = false;
        _loadingMore = false;
        if (_selectedTxId == null && _items.isNotEmpty) {
          _selectedTxId = _items.first.id;
        }
      });
    } on LedgerException catch (e) {
      if (!mounted) return;
      if (e.code == 'CURSOR_STALE' && !reset) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('数据有变化，已自动刷新第一页')),
        );
        await _search(reset: true);
        return;
      }
      setState(() {
        _error = e;
        _loading = false;
        _loadingMore = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _loading = false;
        _loadingMore = false;
      });
    }
  }

  Future<void> _pickDateRange() async {
    final now = LedgerFormat.parseYmd(LedgerScope.of(context).effectiveToday);
    final initialStart =
        _startDate != null ? LedgerFormat.parseYmd(_startDate!) : DateTime(now.year, now.month, 1);
    final initialEnd = _endDateExclusive != null
        ? LedgerFormat.parseYmd(_endDateExclusive!).subtract(const Duration(days: 1))
        : now;

    final range = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(2035),
      initialDateRange: DateTimeRange(start: initialStart, end: initialEnd),
      locale: const Locale('zh', 'CN'),
    );
    if (range == null || !mounted) return;
    // UI selects inclusive range [start, end]; convert to SDK half-open [startDate, endDateExclusive).
    setState(() {
      _startDate = LedgerFormat.dateYmd(range.start);
      _endDateExclusive =
          LedgerFormat.dateYmd(range.end.add(const Duration(days: 1)));
    });
    _search(reset: true);
  }

  void _clearFilters() {
    _queryCtrl.clear();
    setState(() {
      _typeFilter = null;
      _walletFilter = null;
      _categoryFilter = null;
      _startDate = null;
      _endDateExclusive = null;
    });
    _search(reset: true);
  }

  bool get _hasFilters =>
      _queryCtrl.text.trim().isNotEmpty ||
      _typeFilter != null ||
      _walletFilter != null ||
      _categoryFilter != null ||
      _startDate != null;

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final lc = context.ledgerColors;
    final wide = MediaQuery.sizeOf(context).width >= 980;

    final wallets = ctrl.allWallets?.items ?? const <WalletItem>[];
    final categories = ctrl.allCategories?.items ?? const <CategoryNode>[];

    // Group items by backend-provided businessDate
    final grouped = <String, List<TransactionRecord>>{};
    for (final tx in _items) {
      (grouped[tx.businessDate] ??= []).add(tx);
    }

    final listColumn = Column(
      children: [
        // Search & Filter Bar
        Container(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: lc.borderSubtle)),
          ),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _queryCtrl,
                      onSubmitted: (_) => _search(reset: true),
                      decoration: InputDecoration(
                        hintText: '搜索标题、商家、备注、标签...',
                        prefixIcon: const Icon(Icons.search_rounded, size: 20),
                        isDense: true,
                        suffixIcon: _queryCtrl.text.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.close_rounded, size: 18),
                                onPressed: () {
                                  _queryCtrl.clear();
                                  _search(reset: true);
                                },
                              )
                            : null,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.tonal(
                    onPressed: () => _search(reset: true),
                    child: const Text('搜索'),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    // Type Filter
                    _FilterDropdownChip<String?>(
                      label: _typeFilter == null
                          ? '全部类型'
                          : LedgerFormat.txTypeLabel(_typeFilter!),
                      active: _typeFilter != null,
                      items: const [
                        DropdownMenuItem(value: null, child: Text('全部类型')),
                        DropdownMenuItem(value: 'expense', child: Text('普通支出')),
                        DropdownMenuItem(value: 'income', child: Text('普通收入')),
                        DropdownMenuItem(
                            value: 'merchant_topup', child: Text('商家充值')),
                        DropdownMenuItem(
                            value: 'prepaid_purchase', child: Text('预付消费')),
                        DropdownMenuItem(value: 'refund', child: Text('退款')),
                        DropdownMenuItem(value: 'transfer', child: Text('转账')),
                        DropdownMenuItem(
                            value: 'adjustment', child: Text('余额校正')),
                      ],
                      onChanged: (v) {
                        setState(() => _typeFilter = v);
                        _search(reset: true);
                      },
                    ),
                    const SizedBox(width: 8),
                    // Wallet Filter
                    _FilterDropdownChip<String?>(
                      label: _walletFilter == null
                          ? '全部钱包'
                          : (ctrl.walletById(_walletFilter)?.name ?? '钱包'),
                      active: _walletFilter != null,
                      items: [
                        const DropdownMenuItem(value: null, child: Text('全部钱包')),
                        for (final w in wallets)
                          DropdownMenuItem(value: w.id, child: Text(w.name)),
                      ],
                      onChanged: (v) {
                        setState(() => _walletFilter = v);
                        _search(reset: true);
                      },
                    ),
                    const SizedBox(width: 8),
                    // Category Filter
                    _FilterDropdownChip<String?>(
                      label: _categoryFilter == null
                          ? '全部分类'
                          : ctrl.categoryDisplayName(_categoryFilter),
                      active: _categoryFilter != null,
                      items: [
                        const DropdownMenuItem(value: null, child: Text('全部分类')),
                        for (final c in categories)
                          DropdownMenuItem(value: c.id, child: Text(c.name)),
                      ],
                      onChanged: (v) {
                        setState(() => _categoryFilter = v);
                        _search(reset: true);
                      },
                    ),
                    const SizedBox(width: 8),
                    ActionChip(
                      avatar: const Icon(Icons.date_range_rounded, size: 16),
                      label: Text(
                        _startDate != null
                            ? '$_startDate ~ ${LedgerFormat.dateYmd(LedgerFormat.parseYmd(_endDateExclusive!).subtract(const Duration(days: 1)))}'
                            : '日期范围',
                      ),
                      onPressed: _pickDateRange,
                    ),
                    if (_hasFilters) ...[
                      const SizedBox(width: 8),
                      TextButton(
                        onPressed: _clearFilters,
                        child: const Text('重置筛选'),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),

        // Complete Matching Summary Strip (spans all pages!)
        if (_summary != null && !_loading)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            color: lc.surfaceSubtle,
            child: Wrap(
              spacing: 16,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  '共匹配 $_totalCount 笔 · ${_summary!.recordedDays} 天（${LedgerFormat.viewLabel(ctrl.view)}）',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: lc.textSecondary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('支 ', style: TextStyle(fontSize: 12, color: lc.textSecondary)),
                    MoneyText(
                      _summary!.expense,
                      color: lc.expense,
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('收 ', style: TextStyle(fontSize: 12, color: lc.textSecondary)),
                    MoneyText(
                      _summary!.income,
                      color: lc.income,
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('结余 ', style: TextStyle(fontSize: 12, color: lc.textSecondary)),
                    MoneyText(
                      _summary!.net,
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
              ],
            ),
          ),

        // List Body
        Expanded(
          child: _loading
              ? const LoadingStateView(message: '正在检索交易明细...')
              : _error != null
                  ? ErrorStateCard(
                      error: _error!,
                      onRetry: () => _search(reset: true),
                    )
                  : _items.isEmpty
                      ? EmptyStateCard(
                          icon: Icons.receipt_long_outlined,
                          title: _hasFilters ? '没有匹配的交易记录' : '暂无交易记录',
                          subtitle: _hasFilters
                              ? '尝试放宽搜索关键词、分类或日期范围。'
                              : '点击“记一笔”创建第一笔支出、收入或商家充值记录。',
                          primaryAction: _hasFilters
                              ? OutlinedButton(
                                  onPressed: _clearFilters,
                                  child: const Text('清除全部筛选'),
                                )
                              : FilledButton.icon(
                                  onPressed: widget.onOpenNewTransaction,
                                  icon: const Icon(Icons.add_rounded, size: 18),
                                  label: const Text('记一笔'),
                                ),
                        )
                      : RefreshIndicator(
                          onRefresh: () => _search(reset: true),
                          child: ListView(
                            padding: const EdgeInsets.all(14),
                            children: [
                              for (final entry in grouped.entries) ...[
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(6, 10, 6, 6),
                                  child: Text(
                                    entry.key,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w700,
                                      color: lc.textSecondary,
                                    ),
                                  ),
                                ),
                                Card(
                                  child: Column(
                                    children: [
                                      for (int i = 0; i < entry.value.length; i++) ...[
                                        if (i > 0) const Divider(),
                                        TransactionTile(
                                          tx: entry.value[i],
                                          view: ctrl.view,
                                          selected: wide &&
                                              _selectedTxId == entry.value[i].id,
                                          onTap: () {
                                            if (wide) {
                                              setState(() =>
                                                  _selectedTxId = entry.value[i].id);
                                            } else {
                                              Navigator.of(context).push(
                                                MaterialPageRoute(
                                                  builder: (_) =>
                                                      TransactionDetailPage(
                                                    transactionId: entry.value[i].id,
                                                  ),
                                                ),
                                              );
                                            }
                                          },
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ],
                              if (_nextCursor != null) ...[
                                const SizedBox(height: 14),
                                Center(
                                  child: OutlinedButton(
                                    onPressed: _loadingMore
                                        ? null
                                        : () => _search(reset: false),
                                    child: Text(
                                      _loadingMore
                                          ? '加载中...'
                                          : '加载更多（已显示 ${_items.length}/$_totalCount）',
                                    ),
                                  ),
                                ),
                              ],
                              const SizedBox(height: 24),
                            ],
                          ),
                        ),
        ),
      ],
    );

    return Scaffold(
      appBar: AppBar(
        title: const Text('交易明细'),
        actions: [
          ViewModeSwitcher(
            view: ctrl.view,
            compact: !wide,
            onChanged: ctrl.setView,
          ),
          const SizedBox(width: 10),
          FilledButton.icon(
            onPressed: widget.onOpenNewTransaction,
            icon: const Icon(Icons.add_rounded, size: 18),
            label: const Text('记一笔'),
          ),
          const SizedBox(width: 14),
        ],
      ),
      body: wide
          ? Row(
              children: [
                Expanded(flex: 5, child: listColumn),
                VerticalDivider(width: 1, color: lc.borderSubtle),
                Expanded(
                  flex: 6,
                  child: _selectedTxId != null
                      ? TransactionDetailPane(
                          transactionId: _selectedTxId!,
                          onMutated: () => _search(reset: true),
                          onNavigateToTransaction: (id) =>
                              setState(() => _selectedTxId = id),
                        )
                      : Center(
                          child: Text(
                            '从左侧选择一笔交易查看详情与退款操作',
                            style: TextStyle(color: lc.textSecondary),
                          ),
                        ),
                ),
              ],
            )
          : listColumn,
    );
  }
}

class _FilterDropdownChip<T> extends StatelessWidget {
  final String label;
  final bool active;
  final List<DropdownMenuItem<T>> items;
  final ValueChanged<T?> onChanged;

  const _FilterDropdownChip({
    required this.label,
    required this.active,
    required this.items,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final lc = context.ledgerColors;
    return PopupMenuButton<T>(
      onSelected: onChanged,
      itemBuilder: (_) => [
        for (final item in items)
          PopupMenuItem<T>(
            value: item.value,
            child: item.child,
          ),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
        decoration: BoxDecoration(
          color: active ? cs.primary.withValues(alpha: 0.12) : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: active ? cs.primary : lc.borderSubtle,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                color: active ? cs.primary : null,
              ),
            ),
            const SizedBox(width: 4),
            Icon(
              Icons.arrow_drop_down_rounded,
              size: 18,
              color: active ? cs.primary : lc.textSecondary,
            ),
          ],
        ),
      ),
    );
  }
}
