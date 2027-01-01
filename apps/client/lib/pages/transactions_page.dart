import 'package:easy_ledger/easy_ledger.dart';
import 'package:material_ui/material_ui.dart';
import '../models/ledger_models.dart';
import '../state/ledger_controller.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../widgets/amount_text_field.dart';
import '../widgets/anchored_dropdown.dart';
import '../widgets/app_toast.dart';
import '../widgets/batch_action_modal.dart';
import '../widgets/money_text.dart';
import '../widgets/state_views.dart';
import '../widgets/transaction_detail_pane.dart';
import '../widgets/transaction_tile.dart';

class TransactionsPage extends StatefulWidget {
  final VoidCallback onOpenNewTransaction;
  final void Function(bool active, VoidCallback exit)? onSelectionModeChanged;

  const TransactionsPage({
    super.key,
    required this.onOpenNewTransaction,
    this.onSelectionModeChanged,
  });

  @override
  State<TransactionsPage> createState() => _TransactionsPageState();
}

class _TransactionsPageState extends State<TransactionsPage> {
  final _queryCtrl = TextEditingController();
  final _minAmountCtrl = TextEditingController();
  final _maxAmountCtrl = TextEditingController();
  String? _ledgerFilter;
  bool _ledgerFilterOverridden = false;
  String? _typeFilter;
  String? _walletFilter;
  String? _categoryFilter;
  String? _currencyFilter; // null | CNY | FOREIGN | USD | ...
  String? _paymentChannelFilter; // null | direct | pch_...
  bool _hasRefundOnly = false;
  String _sort = 'time_desc'; // time_desc | time_asc | amount_desc | amount_asc
  String? _startDate;
  String? _endDateExclusive;
  bool _showAdvancedFilters = false;

  List<TransactionRecord> _items = const [];
  SummaryMetrics? _summary;
  int _totalCount = 0;
  String? _nextCursor;

  bool _loading = true;
  bool _loadingMore = false;
  Object? _error;

  String? _selectedTxId;
  bool _selectionMode = false;
  final Set<String> _selectedIds = {};
  bool _selectAllFiltered = false;
  int _lastRev = -1;
  String _lastView = '';
  String? _lastGlobalLedgerId;

  @override
  void dispose() {
    _queryCtrl.dispose();
    _minAmountCtrl.dispose();
    _maxAmountCtrl.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final ctrl = LedgerScope.of(context);
    final globalLedgerChanged = _lastGlobalLedgerId != ctrl.activeLedgerId;
    if (globalLedgerChanged) {
      _lastGlobalLedgerId = ctrl.activeLedgerId;
      if (!_ledgerFilterOverridden) {
        _ledgerFilter = ctrl.activeLedgerId;
      }
    }
    if (_lastRev != ctrl.dataRevision ||
        _lastView != ctrl.view ||
        globalLedgerChanged) {
      _lastRev = ctrl.dataRevision;
      _lastView = ctrl.view;
      _search(reset: true);
    }
  }

  Json _currentFilterArgs(LedgerController ctrl) {
    final minAmt = _minAmountCtrl.text.trim();
    final maxAmt = _maxAmountCtrl.text.trim();
    return <String, dynamic>{
      'view': ctrl.view,
      'sort': _sort,
      if (_ledgerFilter != null) 'ledgerId': _ledgerFilter,
      if (_queryCtrl.text.trim().isNotEmpty) 'query': _queryCtrl.text.trim(),
      if (_typeFilter != null) 'type': _typeFilter,
      if (_walletFilter != null) 'walletId': _walletFilter,
      if (_categoryFilter != null) 'categoryId': _categoryFilter,
      if (_currencyFilter != null) 'currency': _currencyFilter,
      if (_paymentChannelFilter != null)
        'paymentChannelId': _paymentChannelFilter,
      if (minAmt.isNotEmpty) 'minAmount': minAmt,
      if (maxAmt.isNotEmpty) 'maxAmount': maxAmt,
      if (_hasRefundOnly) 'hasRefund': true,
      if (_startDate != null) 'startDate': _startDate,
      if (_endDateExclusive != null) 'endDateExclusive': _endDateExclusive,
    };
  }

  void _setSelectionMode(bool active) {
    if (_selectionMode == active) return;
    _selectionMode = active;
    widget.onSelectionModeChanged?.call(active, _exitSelectionMode);
  }

  void _exitSelectionMode() {
    if (!_selectionMode && _selectedIds.isEmpty && !_selectAllFiltered) return;
    setState(() {
      _setSelectionMode(false);
      _selectedIds.clear();
      _selectAllFiltered = false;
    });
  }

  void _toggleSelectPage() {
    setState(() {
      final allPageSelected =
          _items.isNotEmpty && _selectedIds.length == _items.length;
      if (_selectAllFiltered || allPageSelected) {
        _selectAllFiltered = false;
        _selectedIds.clear();
      } else {
        _selectAllFiltered = false;
        _selectedIds
          ..clear()
          ..addAll(_items.map((e) => e.id));
      }
    });
  }

  void _toggleSelectItem(String id) {
    setState(() {
      _selectAllFiltered = false;
      if (_selectedIds.contains(id)) {
        _selectedIds.remove(id);
      } else {
        _selectedIds.add(id);
      }
    });
  }

  Future<void> _openBatchAction(String action) async {
    final ctrl = LedgerScope.of(context);
    final count = _selectAllFiltered ? _totalCount : _selectedIds.length;
    if (count == 0) {
      AppToast.show(context, '请先勾选至少一笔交易', tone: ToastTone.warning);
      return;
    }
    final res = await BatchActionModal.show(
      context,
      action: action,
      transactionIds: _selectAllFiltered ? null : _selectedIds.toList(),
      filter: _selectAllFiltered ? _currentFilterArgs(ctrl) : null,
      displayCount: count,
    );
    if (res == null || !mounted) return;
    _exitSelectionMode();
    await _search(reset: true);
    if (!mounted) return;
    final verb = switch (res.action) {
      'change_category' => '批量修改分类',
      'change_account' => '批量修改钱包',
      'change_ledger' => '批量迁移主账本',
      'link_ledgers' => '批量计入账本',
      'unlink_ledgers' => '批量移出关联',
      'delete' => '批量移入回收站',
      _ => '批量操作',
    };
    final msg =
        '已$verb ${res.affectedCount} 笔${res.skippedCount > 0 ? '（跳过 ${res.skippedCount} 笔）' : ''}';
    if (res.undoOperationId != null) {
      AppToast.showUndoable(
        context,
        msg,
        undoFeedback: '已整批撤销 $verb（${res.affectedCount} 笔）',
        onUndo: () async {
          await ctrl.undoRawOperation(res.undoOperationId!);
          if (mounted) await _search(reset: true);
        },
      );
    } else {
      AppToast.show(context, msg);
    }
  }

  bool get _isDefaultUnfiltered =>
      _sort == 'time_desc' &&
      _queryCtrl.text.trim().isEmpty &&
      _typeFilter == null &&
      _walletFilter == null &&
      _categoryFilter == null &&
      _currencyFilter == null &&
      _paymentChannelFilter == null &&
      _minAmountCtrl.text.trim().isEmpty &&
      _maxAmountCtrl.text.trim().isEmpty &&
      !_hasRefundOnly &&
      _startDate == null &&
      _endDateExclusive == null;

  Future<void> _search({required bool reset}) async {
    final ctrl = LedgerScope.of(context);
    if (!ctrl.isReady) return;
    if (!reset && (_nextCursor == null || _loadingMore)) return;

    if (reset && _isDefaultUnfiltered) {
      final cached = ctrl.cachedFirstTransactionsPage(
        view: ctrl.view,
        ledgerId: _ledgerFilter,
      );
      if (cached != null) {
        setState(() {
          _items = cached.items;
          _totalCount = cached.totalCount;
          _nextCursor = cached.nextCursor;
          _summary = cached.summary;
          _loading = false;
          _loadingMore = false;
          _error = null;
          if (_selectionMode) {
            _selectedIds.clear();
            _selectAllFiltered = false;
          }
          if (_selectedTxId == null && _items.isNotEmpty) {
            _selectedTxId = _items.first.id;
          }
        });
        return;
      }
    }

    setState(() {
      if (reset) {
        if (_items.isEmpty) {
          _loading = true;
        }
        _error = null;
        if (_selectionMode) {
          _selectedIds.clear();
          _selectAllFiltered = false;
        }
      } else {
        _loadingMore = true;
      }
    });

    try {
      final args = <String, dynamic>{
        ..._currentFilterArgs(ctrl),
        'limit': 30,
        if (!reset && _nextCursor != null) 'cursor': _nextCursor,
        if (!reset) 'skipSummary': true,
      };
      final raw = await ctrl.ledger.call('transactions.search', args);
      final page = TransactionPageData.fromJson(raw);
      if (reset && _isDefaultUnfiltered) {
        ctrl.cacheFirstTransactionsPage(
          page,
          view: ctrl.view,
          ledgerId: _ledgerFilter,
        );
      }
      if (!mounted) return;
      setState(() {
        _items = reset ? page.items : [..._items, ...page.items];
        _totalCount = page.totalCount;
        _nextCursor = page.nextCursor;
        if (reset || page.summary != null) {
          _summary = page.summary;
        }
        _loading = false;
        _loadingMore = false;
        if (_selectedTxId == null && _items.isNotEmpty) {
          _selectedTxId = _items.first.id;
        }
      });
    } on LedgerException catch (e) {
      if (!mounted) return;
      if (e.code == 'CURSOR_STALE' && !reset) {
        AppToast.show(context, '数据有变化，已自动刷新第一页', tone: ToastTone.info);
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
    final ctrl = LedgerScope.of(context);
    _queryCtrl.clear();
    _minAmountCtrl.clear();
    _maxAmountCtrl.clear();
    setState(() {
      _ledgerFilter = ctrl.activeLedgerId;
      _ledgerFilterOverridden = false;
      _typeFilter = null;
      _walletFilter = null;
      _categoryFilter = null;
      _currencyFilter = null;
      _paymentChannelFilter = null;
      _hasRefundOnly = false;
      _sort = 'time_desc';
      _startDate = null;
      _endDateExclusive = null;
    });
    _search(reset: true);
  }

  int get _advancedFilterCount {
    var n = 0;
    if (_minAmountCtrl.text.trim().isNotEmpty ||
        _maxAmountCtrl.text.trim().isNotEmpty) {
      n++;
    }
    if (_currencyFilter != null) n++;
    if (_paymentChannelFilter != null) n++;
    if (_hasRefundOnly) n++;
    if (_sort != 'time_desc') n++;
    return n;
  }

  bool get _hasFilters =>
      _queryCtrl.text.trim().isNotEmpty ||
      _ledgerFilterOverridden ||
      _typeFilter != null ||
      _walletFilter != null ||
      _categoryFilter != null ||
      _startDate != null ||
      _advancedFilterCount > 0;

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

    final hasSelection = _selectAllFiltered || _selectedIds.isNotEmpty;
    final allPageSelected =
        _items.isNotEmpty && _selectedIds.length == _items.length;
    final showSelectAllFilteredBanner = _selectionMode &&
        !_loading &&
        _items.isNotEmpty &&
        (_selectAllFiltered || (allPageSelected && _totalCount > _items.length));

    final listColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Search & Filter Bar
        Container(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: lc.borderSubtle)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _queryCtrl,
                      textInputAction: TextInputAction.search,
                      onChanged: (_) => setState(() {}),
                      onSubmitted: (_) => _search(reset: true),
                      decoration: InputDecoration(
                        hintText: '搜索分类、备注...',
                        prefixIcon: wide
                            ? const Icon(Icons.search_rounded, size: 20)
                            : IconButton(
                                tooltip: '搜索',
                                icon: const Icon(Icons.search_rounded, size: 20),
                                onPressed: () => _search(reset: true),
                              ),
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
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
                  if (wide) ...[
                    const SizedBox(width: 8),
                    FilledButton.tonal(
                      onPressed: () => _search(reset: true),
                      child: const Text('搜索'),
                    ),
                  ],
                  const SizedBox(width: 8),
                  FilterChip(
                    avatar: const Icon(Icons.tune_rounded, size: 16),
                    showCheckmark: false,
                    label: Text(
                      wide
                          ? (_advancedFilterCount > 0
                              ? '高级筛选 ($_advancedFilterCount)'
                              : '高级筛选')
                          : (_advancedFilterCount > 0
                              ? '筛选 ($_advancedFilterCount)'
                              : '筛选'),
                    ),
                    selected: _showAdvancedFilters || _advancedFilterCount > 0,
                    onSelected: (_) => setState(
                      () => _showAdvancedFilters = !_showAdvancedFilters,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    // Ledger Filter (shown when multiple ledgers exist or filtered)
                    if (ctrl.allLedgers.length > 1 || _ledgerFilter != null) ...[
                      _FilterDropdownChip<String?>(
                        label: _ledgerFilter == null
                            ? '全部账本'
                            : ctrl.ledgerName(_ledgerFilter),
                        value: _ledgerFilter,
                        active: _ledgerFilter != null,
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
                          _search(reset: true);
                        },
                      ),
                      const SizedBox(width: 8),
                    ],
                    // Type Filter
                    _FilterDropdownChip<String?>(
                      label: _typeFilter == null
                          ? '全部类型'
                          : LedgerFormat.txTypeLabel(_typeFilter!),
                      value: _typeFilter,
                      active: _typeFilter != null,
                      options: const [
                        AnchoredOption(value: null, label: '全部类型'),
                        AnchoredOption(value: 'expense', label: '普通支出'),
                        AnchoredOption(value: 'income', label: '普通收入'),
                        AnchoredOption(
                            value: 'merchant_topup', label: '余额充值'),
                        AnchoredOption(
                            value: 'prepaid_purchase', label: '预付消费'),
                        AnchoredOption(value: 'refund', label: '退款'),
                        AnchoredOption(value: 'transfer', label: '转账'),
                        AnchoredOption(value: 'adjustment', label: '余额校正'),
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
                      value: _walletFilter,
                      active: _walletFilter != null,
                      options: [
                        const AnchoredOption(value: null, label: '全部钱包'),
                        for (final w in wallets)
                          AnchoredOption(value: w.id, label: w.name),
                      ],
                      onChanged: (v) {
                        setState(() => _walletFilter = v);
                        _search(reset: true);
                      },
                    ),
                    const SizedBox(width: 8),
                    // Category Filter
                    _FilterDropdownChip<String?>(
                      toggleKey: const Key('tx_category_filter_chip'),
                      panelKey: const Key('tx_category_filter_panel'),
                      label: _categoryFilter == null
                          ? '全部分类'
                          : ctrl.categoryDisplayName(_categoryFilter),
                      value: _categoryFilter,
                      active: _categoryFilter != null,
                      minMenuWidth: 210,
                      options: [
                        const AnchoredOption(
                          key: Key('tx_category_filter_opt_all'),
                          value: null,
                          label: '全部分类',
                          leading: Icon(Icons.apps_rounded, size: 17),
                        ),
                        for (final c in categories)
                          AnchoredOption(
                            key: Key('tx_category_filter_opt_${c.id}'),
                            value: c.id,
                            label: ctrl.categoryPath(c.id),
                            leading: Icon(
                              LedgerIcons.forCategory(
                                c.icon,
                                c.id,
                                c.kind,
                                name: c.name,
                              ),
                              size: 17,
                              color: c.color != null
                                  ? LedgerIcons.parseColor(c.color)
                                  : LedgerIcons.defaultCategoryColor(
                                      c.id, c.kind),
                            ),
                          ),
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
              if (_showAdvancedFilters) ...[
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: lc.surfaceSubtle,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: lc.borderSubtle),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: AmountTextField(
                              controller: _minAmountCtrl,
                              labelText: '最小金额 (CNY)',
                              hintText: '0.00',
                              onChanged: (_) {},
                            ),
                          ),
                          const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 8),
                            child: Text('~'),
                          ),
                          Expanded(
                            child: AmountTextField(
                              controller: _maxAmountCtrl,
                              labelText: '最大金额 (CNY)',
                              hintText: '不限',
                              onChanged: (_) {},
                            ),
                          ),
                          const SizedBox(width: 8),
                          FilledButton.tonal(
                            onPressed: () => _search(reset: true),
                            child: const Text('应用'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          _FilterDropdownChip<String?>(
                            label: switch (_currencyFilter) {
                              null => '全部币种',
                              'CNY' => '仅人民币 (CNY)',
                              'FOREIGN' => '全部外币',
                              final code => '币种：$code',
                            },
                            value: _currencyFilter,
                            active: _currencyFilter != null,
                            options: [
                              const AnchoredOption(value: null, label: '全部币种'),
                              const AnchoredOption(
                                  value: 'CNY', label: '仅人民币 (CNY)'),
                              const AnchoredOption(
                                  value: 'FOREIGN', label: '全部外币'),
                              for (final c in ctrl.currencies
                                  .where((e) => e.code != 'CNY'))
                                AnchoredOption(
                                  value: c.code,
                                  label: '${c.code} · ${c.name}',
                                ),
                            ],
                            onChanged: (v) {
                              setState(() => _currencyFilter = v);
                              _search(reset: true);
                            },
                          ),
                          if (ctrl.allPaymentChannels.isNotEmpty)
                            _FilterDropdownChip<String?>(
                              label: switch (_paymentChannelFilter) {
                                null => '全部支付渠道',
                                'direct' => '账户直付',
                                final id =>
                                  '渠道：${ctrl.paymentChannelName(id)}',
                              },
                              value: _paymentChannelFilter,
                              active: _paymentChannelFilter != null,
                              options: [
                                const AnchoredOption(
                                    value: null, label: '全部支付渠道'),
                                const AnchoredOption(
                                    value: 'direct', label: '账户直付'),
                                for (final ch in ctrl.allPaymentChannels)
                                  AnchoredOption(
                                    value: ch.id,
                                    label: ch.archived
                                        ? '${ch.name}（已归档）'
                                        : ch.name,
                                  ),
                              ],
                              onChanged: (v) {
                                setState(() => _paymentChannelFilter = v);
                                _search(reset: true);
                              },
                            ),
                          _FilterDropdownChip<String>(
                            label: switch (_sort) {
                              'time_asc' => '排序：时间最早',
                              'amount_desc' => '排序：金额从高到低',
                              'amount_asc' => '排序：金额从低到高',
                              _ => '排序：时间最新',
                            },
                            value: _sort,
                            active: _sort != 'time_desc',
                            options: const [
                              AnchoredOption(value: 'time_desc', label: '时间最新'),
                              AnchoredOption(value: 'time_asc', label: '时间最早'),
                              AnchoredOption(
                                  value: 'amount_desc', label: '金额从高到低'),
                              AnchoredOption(
                                  value: 'amount_asc', label: '金额从低到高'),
                            ],
                            onChanged: (v) {
                              if (v == null) return;
                              setState(() => _sort = v);
                              _search(reset: true);
                            },
                          ),
                          FilterChip(
                            label: const Text('仅看退款相关'),
                            selected: _hasRefundOnly,
                            onSelected: (v) {
                              setState(() => _hasRefundOnly = v);
                              _search(reset: true);
                            },
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),

        // Complete Matching Summary Strip (collapsed in mobile selection mode to maximize list area)
        if (_summary != null && !_loading && !(_selectionMode && !wide))
          Container(
            width: double.infinity,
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
                if (_summary!.hasForeignCurrency)
                  SizedBox(
                    width: double.infinity,
                    child: Wrap(
                      spacing: 10,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          '原币统计：',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: lc.textSecondary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        for (final c in _summary!.byCurrency)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: Theme.of(context)
                                  .colorScheme
                                  .primary
                                  .withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              [
                                c.currency,
                                if (c.hasExpense)
                                  '支 ${LedgerFormat.money(c.expense, currency: c.currency, digits: c.digits)}',
                                if (c.hasIncome)
                                  '收 ${LedgerFormat.money(c.income, currency: c.currency, digits: c.digits)}',
                              ].join(' '),
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: c.currency == 'CNY'
                                    ? lc.textSecondary
                                    : Theme.of(context).colorScheme.primary,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),

        // Full-width cross-page select-all banner (only shown after selecting full page or locking all filtered)
        if (showSelectAllFilteredBanner)
          Container(
            key: const Key('tx_select_all_filtered_banner'),
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.08),
              border: Border(bottom: BorderSide(color: lc.borderSubtle)),
            ),
            child: Row(
              children: [
                Icon(
                  _selectAllFiltered
                      ? Icons.check_circle_rounded
                      : Icons.select_all_rounded,
                  size: 16,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _selectAllFiltered
                        ? '已选中全部筛选结果 $_totalCount 笔'
                        : '已选本页 ${_items.length} 笔，共匹配 $_totalCount 笔',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 8),
                TextButton(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  onPressed: () {
                    setState(() {
                      _selectAllFiltered = !_selectAllFiltered;
                      if (_selectAllFiltered) {
                        _selectedIds
                          ..clear()
                          ..addAll(_items.map((e) => e.id));
                      } else {
                        _selectedIds.clear();
                      }
                    });
                  },
                  child: Text(
                    _selectAllFiltered ? '取消全选' : '选中全部 $_totalCount 笔',
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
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
                              : '点击“记一笔”创建第一笔支出、收入或余额充值记录。',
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
                                  clipBehavior: Clip.antiAlias,
                                  child: Column(
                                    children: [
                                      for (int i = 0; i < entry.value.length; i++) ...[
                                        if (i > 0) const Divider(),
                                        TransactionTile(
                                          tx: entry.value[i],
                                          view: ctrl.view,
                                          selectionMode: _selectionMode,
                                          checked: _selectAllFiltered ||
                                              _selectedIds
                                                  .contains(entry.value[i].id),
                                          selected: wide &&
                                              !_selectionMode &&
                                              _selectedTxId ==
                                                  entry.value[i].id,
                                          onLongPress: () {
                                            if (!_selectionMode) {
                                              setState(() {
                                                _setSelectionMode(true);
                                                _selectAllFiltered = false;
                                                _selectedIds
                                                  ..clear()
                                                  ..add(entry.value[i].id);
                                              });
                                            }
                                          },
                                          onTap: () {
                                            if (_selectionMode) {
                                              _toggleSelectItem(
                                                  entry.value[i].id);
                                              return;
                                            }
                                            if (wide) {
                                              setState(() => _selectedTxId =
                                                  entry.value[i].id);
                                            } else {
                                              Navigator.of(context).push(
                                                MaterialPageRoute(
                                                  builder: (_) =>
                                                      TransactionDetailPage(
                                                    transactionId:
                                                        entry.value[i].id,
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
                                      _loadingMore ? '加载中...' : '加载更多',
                                    ),
                                  ),
                                ),
                              ],
                              const SizedBox(height: 24),
                            ],
                          ),
                        ),
        ),

        // Bottom Batch Action Bar (clean equal-width icon+label toolbar; replaces mobile bottom nav)
        if (_selectionMode)
          Container(
            key: const Key('tx_batch_action_bar'),
            width: double.infinity,
            decoration: BoxDecoration(
              color: Theme.of(context).cardTheme.color ??
                  Theme.of(context).colorScheme.surface,
              border: Border(top: BorderSide(color: lc.borderSubtle)),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.05),
                  blurRadius: 10,
                  offset: const Offset(0, -2),
                ),
              ],
            ),
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                child: Row(
                  children: [
                    _BatchBarAction(
                      icon: Icons.category_outlined,
                      label: '改分类',
                      enabled: hasSelection,
                      onTap: () => _openBatchAction('change_category'),
                    ),
                    _BatchBarAction(
                      icon: Icons.account_balance_wallet_outlined,
                      label: '改钱包',
                      enabled: hasSelection,
                      onTap: () => _openBatchAction('change_account'),
                    ),
                    if (ctrl.ledgers.length > 1) ...[
                      _BatchBarAction(
                        icon: Icons.menu_book_outlined,
                        label: '改账本',
                        enabled: hasSelection,
                        onTap: () => _openBatchAction('change_ledger'),
                      ),
                      _BatchBarAction(
                        icon: Icons.link_rounded,
                        label: wide ? '跨账本关联' : '关联',
                        enabled: hasSelection,
                        onTap: () => _openBatchAction('link_ledgers'),
                      ),
                    ],
                    _BatchBarAction(
                      icon: Icons.delete_outline_rounded,
                      label: '删除',
                      enabled: hasSelection,
                      destructive: true,
                      onTap: () => _openBatchAction('delete'),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );

    return Scaffold(
      appBar: AppBar(
        leading: _selectionMode
            ? IconButton(
                key: const Key('tx_batch_exit_btn'),
                tooltip: '退出批量管理',
                onPressed: _exitSelectionMode,
                icon: const Icon(Icons.close_rounded),
              )
            : null,
        title: _selectionMode
            ? Text(
                _selectAllFiltered
                    ? '已选全部 $_totalCount 笔'
                    : '已选 ${_selectedIds.length} 笔',
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                ),
              )
            : Text(wide ? '交易明细' : '明细'),
        actions: [
          if (_selectionMode) ...[
            if (_items.isNotEmpty)
              TextButton(
                key: const Key('tx_batch_select_page_btn'),
                onPressed: _toggleSelectPage,
                child: Text(
                  (_selectAllFiltered || allPageSelected) ? '取消全选' : '全选本页',
                ),
              ),
            const SizedBox(width: 6),
          ] else ...[
            if (_items.isNotEmpty)
              TextButton.icon(
                key: const Key('tx_batch_enter_btn'),
                onPressed: () => setState(() => _setSelectionMode(true)),
                icon: const Icon(Icons.checklist_rounded, size: 18),
                label: const Text('批量管理'),
              ),
            if (wide) ...[
              const SizedBox(width: 6),
              FilledButton.icon(
                onPressed: widget.onOpenNewTransaction,
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('记一笔'),
              ),
              const SizedBox(width: 12),
            ] else
              const SizedBox(width: 6),
          ],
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
                          onConvertedToPending: () {
                            setState(() => _selectedTxId = null);
                            _search(reset: true);
                          },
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

class _BatchBarAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool enabled;
  final bool destructive;
  final VoidCallback onTap;

  const _BatchBarAction({
    required this.icon,
    required this.label,
    required this.enabled,
    this.destructive = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final lc = context.ledgerColors;
    final activeColor = destructive ? lc.expense : cs.onSurface;
    final color = enabled
        ? activeColor
        : lc.textSecondary.withValues(alpha: 0.42);

    return Expanded(
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 2),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 21, color: color),
              const SizedBox(height: 3),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FilterDropdownChip<T> extends StatelessWidget {
  final String label;
  final T? value;
  final bool active;
  final List<AnchoredOption<T>> options;
  final ValueChanged<T?> onChanged;
  final double minMenuWidth;
  final Key? toggleKey;
  final Key? panelKey;

  const _FilterDropdownChip({
    required this.label,
    required this.value,
    required this.active,
    required this.options,
    required this.onChanged,
    this.minMenuWidth = 176,
    this.toggleKey,
    this.panelKey,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final lc = context.ledgerColors;
    return AnchoredPopover(
      minWidth: minMenuWidth,
      maxWidth: 260,
      maxHeight: 300,
      panelKey: panelKey,
      anchorBuilder: (ctx, isOpen, toggle) => InkWell(
        key: toggleKey,
        onTap: toggle,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
          decoration: BoxDecoration(
            color: (active || isOpen)
                ? cs.primary.withValues(alpha: 0.12)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: (active || isOpen) ? cs.primary : lc.borderSubtle,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: (active || isOpen)
                      ? FontWeight.w600
                      : FontWeight.w500,
                  color: (active || isOpen) ? cs.primary : null,
                ),
              ),
              const SizedBox(width: 4),
              Icon(
                isOpen
                    ? Icons.keyboard_arrow_up_rounded
                    : Icons.keyboard_arrow_down_rounded,
                size: 17,
                color: (active || isOpen) ? cs.primary : lc.textSecondary,
              ),
            ],
          ),
        ),
      ),
      panelBuilder: (ctx, close) => SingleChildScrollView(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final opt in options)
              InkWell(
                key: opt.key,
                onTap: () {
                  close();
                  onChanged(opt.value);
                },
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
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
                        child: Text(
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
                      ),
                      if (opt.value == value)
                        Icon(Icons.check_rounded, size: 17, color: cs.primary),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
