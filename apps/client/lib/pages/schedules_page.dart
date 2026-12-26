import 'package:material_ui/material_ui.dart';
import '../models/ledger_models.dart';
import '../state/ledger_controller.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../widgets/adaptive_form_sheet.dart';
import '../widgets/amount_text_field.dart';
import '../widgets/anchored_dropdown.dart';
import '../widgets/anchored_category_picker.dart';
import '../widgets/confirm_button.dart';
import '../widgets/app_toast.dart';
import '../widgets/due_sync_dialog.dart';
import '../widgets/money_text.dart';
import '../widgets/state_views.dart';
import '../widgets/transaction_detail_pane.dart';
import 'sync_page.dart';

/// Phase 3 Recurring Schedules Management & Monthly Calendar Page.
class SchedulesPage extends StatefulWidget {
  const SchedulesPage({super.key});

  @override
  State<SchedulesPage> createState() => _SchedulesPageState();
}

class _SchedulesPageState extends State<SchedulesPage> {
  static const int _pageSize = 10;

  int _tab = 0; // 0 = calendar, 1 = rules
  String? _statusFilter; // null | active | paused | ended | archived
  String _period = 'month'; // week | month | quarter | year
  late DateTime _anchorDate;
  String? _selectedDay; // YYYY-MM-DD or null for whole period
  bool _overdueOnly = false;
  int _visibleCount = _pageSize;

  List<ScheduleItem> _schedules = const [];
  List<OccurrenceItem> _occurrences = const [];
  bool _loading = true;
  Object? _error;

  int _lastRev = -1;
  String? _lastLedgerId;
  bool _monthInit = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final ctrl = LedgerScope.of(context);
    if (!_monthInit) {
      _anchorDate = LedgerFormat.parseYmd(ctrl.effectiveToday);
      _monthInit = true;
    }
    if (_lastRev != ctrl.dataRevision || _lastLedgerId != ctrl.activeLedgerId) {
      _lastRev = ctrl.dataRevision;
      _lastLedgerId = ctrl.activeLedgerId;
      _load();
    }
  }

  ({DateTime start, DateTime endExcl, String title, String listTitle})
      _periodRange() {
    switch (_period) {
      case 'week':
        final start = DateTime(
          _anchorDate.year,
          _anchorDate.month,
          _anchorDate.day - (_anchorDate.weekday - 1),
        );
        final endExcl = start.add(const Duration(days: 7));
        final endIncl = endExcl.subtract(const Duration(days: 1));
        return (
          start: start,
          endExcl: endExcl,
          title:
              '${start.year} 年 ${start.month}/${start.day} - ${endIncl.month}/${endIncl.day}',
          listTitle: '本周计划清单',
        );
      case 'quarter':
        final q = (_anchorDate.month - 1) ~/ 3;
        final startMonth = q * 3 + 1;
        final start = DateTime(_anchorDate.year, startMonth, 1);
        final endExcl = DateTime(_anchorDate.year, startMonth + 3, 1);
        return (
          start: start,
          endExcl: endExcl,
          title: '${_anchorDate.year} 年第 ${q + 1} 季度',
          listTitle: '本季计划清单',
        );
      case 'year':
        final start = DateTime(_anchorDate.year, 1, 1);
        final endExcl = DateTime(_anchorDate.year + 1, 1, 1);
        return (
          start: start,
          endExcl: endExcl,
          title: '${_anchorDate.year} 年',
          listTitle: '本年计划清单',
        );
      case 'month':
      default:
        final start = DateTime(_anchorDate.year, _anchorDate.month, 1);
        final endExcl = DateTime(_anchorDate.year, _anchorDate.month + 1, 1);
        return (
          start: start,
          endExcl: endExcl,
          title: '${_anchorDate.year} 年 ${_anchorDate.month} 月',
          listTitle: '本月计划清单',
        );
    }
  }

  void _shiftPeriod(int delta) {
    setState(() {
      switch (_period) {
        case 'week':
          _anchorDate = _anchorDate.add(Duration(days: 7 * delta));
          break;
        case 'quarter':
          _anchorDate = DateTime(_anchorDate.year, _anchorDate.month + 3 * delta, 1);
          break;
        case 'year':
          _anchorDate = DateTime(_anchorDate.year + delta, 1, 1);
          break;
        case 'month':
        default:
          _anchorDate = DateTime(_anchorDate.year, _anchorDate.month + delta, 1);
          break;
      }
      _selectedDay = null;
      _visibleCount = _pageSize;
    });
    _load();
  }

  Future<void> _load() async {
    final ctrl = LedgerScope.of(context);
    if (!ctrl.isReady) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final range = _periodRange();
      final results = await Future.wait([
        ctrl.fetchSchedules(
          ledgerId: ctrl.activeLedgerId,
          status: _statusFilter,
        ),
        ctrl.fetchOccurrences(
          ledgerId: ctrl.activeLedgerId,
          startDate: _overdueOnly ? null : LedgerFormat.dateYmd(range.start),
          endDateExclusive:
              _overdueOnly ? null : LedgerFormat.dateYmd(range.endExcl),
          overdueOnly: _overdueOnly ? true : null,
          openOnly: _overdueOnly ? true : null,
        ),
      ]);
      if (!mounted) return;
      setState(() {
        _schedules = results[0] as List<ScheduleItem>;
        _occurrences = results[1] as List<OccurrenceItem>;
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

  Future<void> _syncDueNow() async {
    final ctrl = LedgerScope.of(context);
    if (ctrl.isCloudSchedulerManaged) {
      await ctrl.runBackgroundSync(ignoreCooldown: true);
      if (!mounted) return;
      await _load();
      if (!mounted) return;
      AppToast.show(
        context,
        '云端调度托管中，已同步最新计划状态',
        tone: ToastTone.info,
      );
      return;
    }
    final res = await ctrl.runDueSync(forceSurfaceAll: true);
    if (!mounted) return;
    await _load();
    if (!mounted || res == null) return;
    if (res.postedCount > 0) {
      AppToast.show(context, '已自动入账 ${res.postedCount} 笔到期计划');
    }
    if (res.pending.isNotEmpty) {
      await DueSyncDialog.show(context, items: res.pending);
      if (mounted) {
        ctrl.markUnseenDueHandled(res.pending);
        await _load();
      }
    } else if (res.postedCount == 0) {
      AppToast.show(context, '当前无到期或漏期计划', tone: ToastTone.info);
    }
  }

  Future<void> _openEditor({ScheduleItem? editing}) async {
    final ctrl = LedgerScope.of(context);
    final saved = await AdaptiveFormModal.show<ScheduleItem>(
      context,
      maxWidth: 520,
      builder: (_) => _ScheduleEditorModal(editing: editing),
    );
    if (saved != null && mounted) {
      await _load();
      if (!mounted) return;
      if (editing == null) {
        AppToast.showUndoable(
          context,
          '已创建周期计划“${saved.name}”',
          onUndo: () async {
            await ctrl.changeScheduleStatus('schedules.archive', saved);
            if (mounted) await _load();
          },
        );
      } else {
        final prev = editing;
        AppToast.showUndoable(
          context,
          '已更新周期计划“${saved.name}”',
          undoFeedback: '已还原周期计划“${prev.name}”',
          onUndo: () async {
            await ctrl.saveSchedule({
              'id': prev.id,
              'expectedVersion': saved.version,
              'effectiveFrom': prev.effectiveFrom,
              'name': prev.name,
              'startDate': prev.startDate,
              'mode': prev.mode,
              'rule': {
                'frequency': prev.rule.frequency,
                'interval': prev.rule.interval,
                if (prev.rule.weekdays.isNotEmpty) 'weekdays': prev.rule.weekdays,
                if (prev.rule.dayOfMonth != null) 'dayOfMonth': prev.rule.dayOfMonth,
                if (prev.rule.month != null) 'month': prev.rule.month,
                'shortMonth': prev.rule.shortMonth,
                if (prev.rule.endDate != null) 'endDate': prev.rule.endDate,
                if (prev.rule.count != null) 'count': prev.rule.count,
                'time': prev.rule.time,
                'offset': prev.rule.offset,
                'rateStrategy': prev.rule.rateStrategy,
              },
              'draft': prev.draft,
            });
            if (mounted) await _load();
          },
        );
      }
    }
  }

  Future<void> _changeStatus(String method, ScheduleItem s, String msg) async {
    final ctrl = LedgerScope.of(context);
    try {
      final updated = await ctrl.changeScheduleStatus(method, s);
      if (!mounted) return;
      await _load();
      if (!mounted) return;
      if (method == 'schedules.pause') {
        AppToast.showUndoable(
          context,
          msg,
          onUndo: () async {
            await ctrl.changeScheduleStatus('schedules.resume', updated);
            if (mounted) await _load();
          },
        );
      } else if (method == 'schedules.resume') {
        AppToast.showUndoable(
          context,
          msg,
          onUndo: () async {
            await ctrl.changeScheduleStatus('schedules.pause', updated);
            if (mounted) await _load();
          },
        );
      } else {
        AppToast.show(context, msg, tone: ToastTone.info);
      }
    } catch (e) {
      if (!mounted) return;
      AppToast.show(context, LedgerFormat.friendlyError(e),
          tone: ToastTone.error);
    }
  }

  Future<void> _executeOcc(OccurrenceItem occ) async {
    final ctrl = LedgerScope.of(context);
    final res = await ExecuteOccurrenceModal.show(context, occurrence: occ);
    if (res != null && mounted) {
      await _load();
      if (!mounted) return;
      final undoId = res.undoOperationId;
      if (undoId != null) {
        AppToast.showUndoable(
          context,
          '已确认入账“${occ.name}”',
          undoFeedback: '已撤销本期入账',
          onUndo: () async {
            await ctrl.undoRawOperation(undoId);
            if (mounted) await _load();
          },
        );
      } else {
        AppToast.show(context, '已确认入账“${occ.name}”');
      }
    }
  }

  Future<void> _matchOcc(OccurrenceItem occ) async {
    final ctrl = LedgerScope.of(context);
    final undoId = await MatchTransactionModal.show(context, occurrence: occ);
    if (undoId != null && mounted) {
      await _load();
      if (!mounted) return;
      if (undoId.isNotEmpty) {
        AppToast.showUndoable(
          context,
          '已匹配已有交易',
          undoFeedback: '已撤销交易匹配',
          onUndo: () async {
            await ctrl.undoRawOperation(undoId);
            if (mounted) await _load();
          },
        );
      } else {
        AppToast.show(context, '已匹配已有交易');
      }
    }
  }

  Future<void> _skipOcc(OccurrenceItem occ) async {
    final ctrl = LedgerScope.of(context);
    try {
      final skipped = await ctrl.skipOccurrence(occ);
      if (!mounted) return;
      await _load();
      if (!mounted) return;
      final undoId = skipped.undoOperationId;
      if (undoId != null) {
        AppToast.showUndoable(
          context,
          '已跳过 ${occ.scheduledDate} 的“${occ.name}”',
          undoFeedback: '已撤销跳过',
          onUndo: () async {
            await ctrl.undoRawOperation(undoId);
            if (mounted) await _load();
          },
        );
      } else {
        AppToast.show(context, '已跳过 ${occ.scheduledDate} 的“${occ.name}”',
            tone: ToastTone.info);
      }
    } catch (e) {
      if (!mounted) return;
      AppToast.show(context, LedgerFormat.friendlyError(e),
          tone: ToastTone.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final lc = context.ledgerColors;
    final cs = Theme.of(context).colorScheme;
    final narrow = MediaQuery.sizeOf(context).width < 600;

    return Scaffold(
      appBar: AppBar(
        title: Text(narrow ? '周期计划' : '周期记账与日历'),
        actions: [
          if (ctrl.syncStatus.cloudSchedulerEnabled) ...[
            InkWell(
              borderRadius: BorderRadius.circular(999),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const SyncPage()),
              ),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: cs.primaryContainer,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.cloud_done_rounded, size: 14, color: cs.primary),
                    const SizedBox(width: 5),
                    Text(
                      narrow ? '云端托管' : 'VPS 云端托管中',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: cs.primary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 6),
          ],
          IconButton(
            tooltip: '核对到期计划',
            onPressed: _loading ? null : _syncDueNow,
            icon: const Icon(Icons.event_repeat_rounded),
          ),
          const SizedBox(width: 4),
          FilledButton.icon(
            onPressed: () => _openEditor(),
            icon: const Icon(Icons.add_rounded, size: 18),
            label: Text(narrow ? '新建' : '新建计划'),
          ),
          const SizedBox(width: 12),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 960),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  alignment: WrapAlignment.spaceBetween,
                  children: [
                    SegmentedButton<int>(
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment(value: 0, label: Text('计划日历')),
                        ButtonSegment(value: 1, label: Text('周期规则')),
                      ],
                      selected: {_tab},
                      onSelectionChanged: (s) => setState(() => _tab = s.first),
                      style: const ButtonStyle(
                        visualDensity: VisualDensity.compact,
                      ),
                    ),
                    if (_tab == 0)
                      FilterChip(
                        label: const Text('仅看漏期'),
                        selected: _overdueOnly,
                        onSelected: (v) {
                          setState(() {
                            _overdueOnly = v;
                            _selectedDay = null;
                            _visibleCount = _pageSize;
                          });
                          _load();
                        },
                      )
                    else
                      Wrap(
                        spacing: 6,
                        children: [
                          for (final st in [
                            (null, '全部'),
                            ('active', '生效中'),
                            ('paused', '已暂停'),
                            ('ended', '已结束'),
                          ])
                            ChoiceChip(
                              label: Text(st.$2),
                              selected: _statusFilter == st.$1,
                              onSelected: (_) {
                                setState(() => _statusFilter = st.$1);
                                _load();
                              },
                            ),
                        ],
                      ),
                  ],
                ),
              ),
              Expanded(
                child: _loading
                    ? const LoadingStateView(message: '正在加载周期计划...')
                    : _error != null
                        ? ErrorStateCard(error: _error!, onRetry: _load)
                        : _tab == 0
                            ? _buildCalendarView(ctrl, lc, cs)
                            : _buildRulesView(ctrl, lc, cs),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCalendarView(
    LedgerController ctrl,
    LedgerColors lc,
    ColorScheme cs,
  ) {
    final range = _periodRange();
    final endIncl = range.endExcl.subtract(const Duration(days: 1));
    final byDay = <String, List<OccurrenceItem>>{};
    for (final o in _occurrences) {
      (byDay[o.scheduledDate] ??= []).add(o);
    }
    final filtered = _selectedDay == null
        ? _occurrences
        : (byDay[_selectedDay!] ?? const <OccurrenceItem>[]);
    final visible = filtered.take(_visibleCount).toList();
    final hasMore = filtered.length > visible.length;

    final calendarCard = Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<String>(
                key: const Key('schedules_period_selector'),
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: 'week', label: Text('周')),
                  ButtonSegment(value: 'month', label: Text('月')),
                  ButtonSegment(value: 'quarter', label: Text('季度')),
                  ButtonSegment(value: 'year', label: Text('年')),
                ],
                selected: {_period},
                onSelectionChanged: (s) {
                  setState(() {
                    _period = s.first;
                    _selectedDay = null;
                    _visibleCount = _pageSize;
                  });
                  _load();
                },
                style: const ButtonStyle(
                  visualDensity: VisualDensity.compact,
                ),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                IconButton(
                  tooltip: '上一周期',
                  onPressed: () => _shiftPeriod(-1),
                  icon: const Icon(Icons.chevron_left_rounded),
                ),
                Expanded(
                  child: Center(
                    child: Text(
                      range.title,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: '下一周期',
                  onPressed: () => _shiftPeriod(1),
                  icon: const Icon(Icons.chevron_right_rounded),
                ),
                if (_selectedDay != null)
                  TextButton(
                    onPressed: () => setState(() {
                      _selectedDay = null;
                      _visibleCount = _pageSize;
                    }),
                    child: const Text('看全月'),
                  ),
              ],
            ),
            if (_period == 'month') ...[
              const SizedBox(height: 6),
              _MonthCalendarGrid(
                month: DateTime(_anchorDate.year, _anchorDate.month, 1),
                todayYmd: ctrl.effectiveToday,
                selectedDay: _selectedDay,
                occurrencesByDay: byDay,
                onSelectDay: (d) => setState(() {
                  _selectedDay = _selectedDay == d ? null : d;
                  _visibleCount = _pageSize;
                }),
              ),
            ] else ...[
              const SizedBox(height: 6),
              Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: lc.surfaceSubtle,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    Icon(Icons.date_range_rounded,
                        size: 16, color: cs.primary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '${LedgerFormat.dateYmd(range.start)} 至 ${LedgerFormat.dateYmd(endIncl)} · 共 ${_occurrences.length} 项计划',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: lc.textSecondary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );

    final listChildren = <Widget>[
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
        child: Text(
          _overdueOnly
              ? '漏期计划（${filtered.length} 项）'
              : (_selectedDay != null
                  ? '$_selectedDay 计划明细（${filtered.length} 项）'
                  : '${range.listTitle}（${filtered.length} 项）'),
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: lc.textSecondary,
          ),
        ),
      ),
      if (filtered.isEmpty)
        EmptyStateCard(
          icon: Icons.event_available_rounded,
          title: _overdueOnly ? '暂无漏期计划' : '当前范围暂无周期计划',
          subtitle: '点击右上角“新建计划”设置每日、每周、间隔或月度定时任务。',
          primaryAction: FilledButton.icon(
            onPressed: () => _openEditor(),
            icon: const Icon(Icons.add_rounded, size: 18),
            label: const Text('新建周期计划'),
          ),
        )
      else ...[
        for (final occ in visible) ...[
          _OccurrenceCard(
            occ: occ,
            onExecute: () => _executeOcc(occ),
            onMatch: () => _matchOcc(occ),
            onSkip: () => _skipOcc(occ),
            onOpenTransaction: occ.transactionId != null
                ? () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => TransactionDetailPage(
                          transactionId: occ.transactionId!,
                        ),
                      ),
                    )
                : null,
          ),
          const SizedBox(height: 8),
        ],
        if (hasMore)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Center(
              child: OutlinedButton(
                key: const Key('schedules_load_more_btn'),
                onPressed: () =>
                    setState(() => _visibleCount += _pageSize),
                child: const Text('加载更多'),
              ),
            ),
          ),
      ],
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        if (!_overdueOnly && constraints.maxWidth >= 820) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 390,
                  child: SingleChildScrollView(child: calendarCard),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: RefreshIndicator(
                    onRefresh: _load,
                    child: ListView(
                      padding: const EdgeInsets.only(bottom: 24),
                      children: listChildren,
                    ),
                  ),
                ),
              ],
            ),
          );
        }
        return RefreshIndicator(
          onRefresh: _load,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            children: [
              if (!_overdueOnly) ...[
                calendarCard,
                const SizedBox(height: 14),
              ],
              ...listChildren,
            ],
          ),
        );
      },
    );
  }

  Widget _buildRulesView(
    LedgerController ctrl,
    LedgerColors lc,
    ColorScheme cs,
  ) {
    if (_schedules.isEmpty) {
      return EmptyStateCard(
        icon: Icons.repeat_rounded,
        title: '暂无周期规则',
        subtitle: '支持每天、工作日、指定星期、每隔 N 天/周、每月或每年定时记账。',
        primaryAction: FilledButton.icon(
          onPressed: () => _openEditor(),
          icon: const Icon(Icons.add_rounded, size: 18),
          label: const Text('新建周期计划'),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        itemCount: _schedules.length,
        separatorBuilder: (_, _) => const SizedBox(height: 10),
        itemBuilder: (_, i) {
          final s = _schedules[i];
          final money = s.displayMoney;
          final acctId =
              (s.draft['fromAccountId'] ?? s.draft['toAccountId']) as String?;
          return Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          s.name,
                          style: const TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      if (money != null)
                        MoneyText(
                          money.amount,
                          currency: money.currency,
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w800,
                            color: s.draftType == 'income'
                                ? lc.income
                                : lc.expense,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      TagBadge(
                        text: LedgerFormat.scheduleStatusLabel(s.status),
                        color: s.status == 'active'
                            ? cs.primary
                            : (s.status == 'paused'
                                ? lc.warning
                                : lc.textSecondary),
                        background: s.status == 'active'
                            ? cs.primary.withValues(alpha: 0.1)
                            : lc.surfaceSubtle,
                      ),
                      TagBadge(
                        text: LedgerFormat.scheduleFreqLabel(
                          s.rule.frequency,
                          interval: s.rule.interval,
                        ),
                        color: lc.textSecondary,
                        background: lc.surfaceSubtle,
                      ),
                      TagBadge(
                        text: LedgerFormat.scheduleModeLabel(s.mode),
                        color: lc.prepaid,
                        background: lc.prepaidContainer,
                      ),
                      if (s.isSubscriptionManaged)
                        TagBadge(
                          text: '订阅托管',
                          color: cs.primary,
                          background: cs.primary.withValues(alpha: 0.1),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '起始 ${s.startDate} · ${ctrl.accountDisplayName(acctId)} · ${ctrl.ledgerName(s.ledgerId)}',
                    style: TextStyle(fontSize: 12, color: lc.textSecondary),
                  ),
                  const SizedBox(height: 10),
                  if (!s.isSubscriptionManaged)
                    Row(
                      children: [
                        if (s.status == 'active' || s.status == 'paused') ...[
                          Expanded(
                            child: OutlinedButton(
                              onPressed: () => _openEditor(editing: s),
                              style: OutlinedButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 6, vertical: 8),
                                minimumSize: const Size(0, 36),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              child: const Text('修改',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis),
                            ),
                          ),
                          const SizedBox(width: 6),
                        ],
                        if (s.status == 'active') ...[
                          Expanded(
                            child: ConfirmButton(
                              key: Key('schedule_pause_${s.id}'),
                              label: '暂停',
                              confirmLabel: '确认暂停？',
                              compact: true,
                              idleColor: lc.warning,
                              onPressed: () => _changeStatus(
                                'schedules.pause',
                                s,
                                '已暂停计划“${s.name}”',
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                        ],
                        if (s.status == 'paused') ...[
                          Expanded(
                            child: FilledButton.tonal(
                              onPressed: () => _changeStatus(
                                'schedules.resume',
                                s,
                                '已恢复计划“${s.name}”',
                              ),
                              style: FilledButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 6, vertical: 8),
                                minimumSize: const Size(0, 36),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              child: const Text('恢复',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis),
                            ),
                          ),
                          const SizedBox(width: 6),
                        ],
                        if (s.status == 'active' || s.status == 'paused') ...[
                          Expanded(
                            child: ConfirmButton(
                              key: Key('schedule_end_${s.id}'),
                              label: '结束',
                              confirmLabel: '确认结束？',
                              compact: true,
                              idleColor: lc.expense,
                              onPressed: () => _changeStatus(
                                'schedules.end',
                                s,
                                '已结束计划“${s.name}”',
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                        ],
                        if (s.status != 'archived')
                          Expanded(
                            child: ConfirmButton(
                              key: Key('schedule_archive_${s.id}'),
                              label: '归档',
                              confirmLabel: '确认归档？',
                              compact: true,
                              idleColor: cs.primary,
                              onPressed: () => _changeStatus(
                                'schedules.archive',
                                s,
                                '已归档计划“${s.name}”',
                              ),
                            ),
                          ),
                      ],
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _MonthCalendarGrid extends StatelessWidget {
  final DateTime month;
  final String todayYmd;
  final String? selectedDay;
  final Map<String, List<OccurrenceItem>> occurrencesByDay;
  final ValueChanged<String> onSelectDay;

  const _MonthCalendarGrid({
    required this.month,
    required this.todayYmd,
    required this.selectedDay,
    required this.occurrencesByDay,
    required this.onSelectDay,
  });

  @override
  Widget build(BuildContext context) {
    final lc = context.ledgerColors;
    final cs = Theme.of(context).colorScheme;
    final firstWeekday = month.weekday; // 1=Mon .. 7=Sun
    final daysInMonth = DateTime(month.year, month.month + 1, 0).day;
    final leadingBlanks = firstWeekday - 1;
    final totalCells = ((leadingBlanks + daysInMonth + 6) ~/ 7) * 7;

    return Column(
      children: [
        Row(
          children: [
            for (final w in const ['一', '二', '三', '四', '五', '六', '日'])
              Expanded(
                child: Center(
                  child: Text(
                    w,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: lc.textSecondary,
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 7,
            childAspectRatio: 1.15,
            mainAxisSpacing: 4,
            crossAxisSpacing: 4,
          ),
          itemCount: totalCells,
          itemBuilder: (_, idx) {
            final dayNum = idx - leadingBlanks + 1;
            if (dayNum < 1 || dayNum > daysInMonth) {
              return const SizedBox.shrink();
            }
            final ymd = LedgerFormat.dateYmd(
              DateTime(month.year, month.month, dayNum),
            );
            final list = occurrencesByDay[ymd] ?? const <OccurrenceItem>[];
            final isToday = ymd == todayYmd;
            final isSelected = ymd == selectedDay;
            final hasOverdue = list.any((e) => e.isOverdue && e.isOpen);
            final hasOpen = list.any((e) => e.isOpen);
            final hasDone = list.any((e) => e.isDone);

            return InkWell(
              onTap: () => onSelectDay(ymd),
              borderRadius: BorderRadius.circular(10),
              child: Container(
                decoration: BoxDecoration(
                  color: isSelected
                      ? cs.primary
                      : (isToday
                          ? cs.primary.withValues(alpha: 0.1)
                          : Colors.transparent),
                  borderRadius: BorderRadius.circular(10),
                  border: isToday && !isSelected
                      ? Border.all(color: cs.primary, width: 1)
                      : null,
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      '$dayNum',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: isToday || isSelected
                            ? FontWeight.w700
                            : FontWeight.w500,
                        color: isSelected ? Colors.white : null,
                      ),
                    ),
                    if (list.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          if (hasOverdue) _dot(isSelected ? Colors.white : lc.expense),
                          if (hasOpen && !hasOverdue)
                            _dot(isSelected ? Colors.white : cs.primary),
                          if (hasDone) _dot(isSelected ? Colors.white70 : lc.income),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  Widget _dot(Color c) => Container(
        width: 5,
        height: 5,
        margin: const EdgeInsets.symmetric(horizontal: 1),
        decoration: BoxDecoration(color: c, shape: BoxShape.circle),
      );
}

class _OccurrenceCard extends StatelessWidget {
  final OccurrenceItem occ;
  final VoidCallback onExecute;
  final VoidCallback onMatch;
  final VoidCallback onSkip;
  final VoidCallback? onOpenTransaction;

  const _OccurrenceCard({
    required this.occ,
    required this.onExecute,
    required this.onMatch,
    required this.onSkip,
    this.onOpenTransaction,
  });

  @override
  Widget build(BuildContext context) {
    final lc = context.ledgerColors;
    final cs = Theme.of(context).colorScheme;
    final money = occ.displayMoney;
    final statusColor = switch (occ.status) {
      'posted' || 'matched' => lc.income,
      'skipped' => lc.textSecondary,
      _ => occ.isOverdue ? lc.expense : cs.primary,
    };

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    occ.name,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (money != null)
                  MoneyText(
                    money.amount,
                    currency: money.currency,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color:
                          occ.draftType == 'income' ? lc.income : lc.expense,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                TagBadge(
                  text: occ.scheduledDate,
                  color: lc.textSecondary,
                  background: lc.surfaceSubtle,
                ),
                TagBadge(
                  text: occ.isOverdue && occ.isOpen
                      ? '已漏期'
                      : LedgerFormat.occurrenceStatusLabel(occ.status),
                  color: statusColor,
                  background: statusColor.withValues(alpha: 0.1),
                ),
                TagBadge(
                  text: LedgerFormat.scheduleModeLabel(occ.mode),
                  color: lc.textSecondary,
                  background: lc.surfaceSubtle,
                ),
                if (occ.reason != null && occ.reason!.isNotEmpty)
                  TagBadge(
                    text: occ.reason == 'RATE_REQUIRED'
                        ? '缺汇率'
                        : (occ.reason == 'PREVIOUS_RULE'
                            ? '旧规则'
                            : occ.reason!),
                    color: lc.warning,
                    background: lc.warningContainer,
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                if (occ.isOpen) ...[
                  FilledButton.tonalIcon(
                    onPressed: onExecute,
                    icon: const Icon(Icons.check_rounded, size: 16),
                    label: Text(occ.isOverdue ? '补记入账' : '确认入账'),
                  ),
                  OutlinedButton.icon(
                    onPressed: onMatch,
                    icon: const Icon(Icons.link_rounded, size: 16),
                    label: const Text('匹配交易'),
                  ),
                  TextButton(
                    onPressed: onSkip,
                    child: const Text('跳过'),
                  ),
                ],
                if (onOpenTransaction != null)
                  OutlinedButton.icon(
                    onPressed: onOpenTransaction,
                    icon: const Icon(Icons.receipt_long_outlined, size: 16),
                    label: const Text('查看交易'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ScheduleEditorModal extends StatefulWidget {
  final ScheduleItem? editing;

  const _ScheduleEditorModal({this.editing});

  @override
  State<_ScheduleEditorModal> createState() => _ScheduleEditorModalState();
}

class _ScheduleEditorModalState extends State<_ScheduleEditorModal> {
  final _nameCtrl = TextEditingController();
  final _amountCtrl = TextEditingController();
  final _rateCtrl = TextEditingController();
  final _intervalCtrl = TextEditingController(text: '1');
  final _countCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();

  String _txType = 'expense'; // expense | income | merchant_topup | transfer
  String _currency = 'CNY';
  String? _fromAccountId;
  String? _toAccountId;
  String? _categoryId;
  String _ledgerId = 'ledger_daily';

  String _frequency = 'monthly';
  Set<int> _weekdays = {1};
  bool _isLastDay = false;
  int _dayOfMonth = 1;
  int _month = 1;
  String _shortMonth = 'last_day';
  String _mode = 'pending_confirmation';
  String _rateStrategy = 'cached';
  late String _startDate;
  late String _effectiveFrom;
  String? _endDate;
  String _time = '09:00';

  bool _saving = false;
  String? _error;
  bool _inited = false;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _amountCtrl.dispose();
    _rateCtrl.dispose();
    _intervalCtrl.dispose();
    _countCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_inited) return;
    _inited = true;
    final ctrl = LedgerScope.of(context);
    final e = widget.editing;
    final today = ctrl.effectiveToday;
    _startDate = e?.startDate ?? today;
    _effectiveFrom = today;
    _ledgerId = e?.ledgerId ?? ctrl.activeLedgerId ?? 'ledger_daily';

    final wallets = ctrl.wallets?.items ?? const <WalletItem>[];
    final regular = wallets.where((w) => !w.prepaid).toList();
    final prepaid = wallets.where((w) => w.prepaid).toList();
    final cats = ctrl.categories?.items ?? const <CategoryNode>[];

    if (e != null) {
      _nameCtrl.text = e.name;
      _mode = e.mode;
      _frequency = e.rule.frequency;
      _intervalCtrl.text = '${e.rule.interval}';
      _weekdays = e.rule.weekdays.isNotEmpty ? e.rule.weekdays.toSet() : {1};
      _isLastDay = e.rule.dayOfMonth == 'last_day';
      _dayOfMonth = e.rule.dayOfMonth is int ? e.rule.dayOfMonth as int : 1;
      _month = e.rule.month ?? 1;
      _shortMonth = e.rule.shortMonth;
      _endDate = e.rule.endDate;
      if (e.rule.count != null) _countCtrl.text = '${e.rule.count}';
      _time = e.rule.time;
      _rateStrategy = e.rule.rateStrategy;

      final d = e.draft;
      _txType = (d['type'] == 'prepaid_purchase')
          ? 'expense'
          : (d['type'] ?? 'expense') as String;
      _fromAccountId = d['fromAccountId'] as String?;
      _toAccountId = d['toAccountId'] as String?;
      _categoryId = d['categoryId'] as String?;
      _noteCtrl.text = (d['note'] ?? '') as String;
      final orig = MoneyValue.maybeFromJson(d['originalMoney']);
      if (orig != null && orig.currency != 'CNY') {
        _currency = orig.currency;
        _amountCtrl.text = orig.amount;
        if (d['rate'] != null) _rateCtrl.text = d['rate'].toString();
      } else {
        final m = MoneyValue.maybeFromJson(d['paid']) ??
            MoneyValue.maybeFromJson(d['received']) ??
            MoneyValue.maybeFromJson(d['principal']);
        if (m != null) _amountCtrl.text = m.amount;
      }
    } else {
      final parsed = LedgerFormat.parseYmd(today);
      _dayOfMonth = parsed.day;
      _month = parsed.month;
      _weekdays = {parsed.weekday};
      _fromAccountId = regular.firstOrNull?.accountId;
      _toAccountId = prepaid.firstOrNull?.accountId ?? regular.firstOrNull?.accountId;
      _categoryId = cats
          .where((c) => c.kind == 'expense' && !c.archived)
          .firstOrNull
          ?.id;
    }
  }

  Future<void> _pickDate(String current, ValueChanged<String> onPicked) async {
    final base = LedgerFormat.parseYmd(current);
    final picked = await showDatePicker(
      context: context,
      initialDate: base,
      firstDate: DateTime(2000),
      lastDate: DateTime(2040),
      locale: const Locale('zh', 'CN'),
    );
    if (picked != null && mounted) {
      setState(() => onPicked(LedgerFormat.dateYmd(picked)));
    }
  }

  Future<void> _save() async {
    final name = _nameCtrl.text.trim();
    final amt = _amountCtrl.text.trim();
    if (name.isEmpty) {
      setState(() => _error = '请输入计划名称');
      return;
    }
    if (amt.isEmpty) {
      setState(() => _error = '请输入金额');
      return;
    }
    final interval = int.tryParse(_intervalCtrl.text.trim()) ?? 1;
    if (interval < 1 || interval > 3650) {
      setState(() => _error = '间隔需为 1–3650 的整数');
      return;
    }

    final draft = <String, dynamic>{
      'type': _txType,
      'ledgerId': _ledgerId,
      if (_noteCtrl.text.trim().isNotEmpty) 'note': _noteCtrl.text.trim(),
    };
    if (_txType == 'expense') {
      draft['fromAccountId'] = _fromAccountId;
      draft['categoryId'] = _categoryId;
      if (_currency == 'CNY') {
        draft['paid'] = {'amount': amt, 'currency': 'CNY'};
      } else {
        draft['originalMoney'] = {'amount': amt, 'currency': _currency};
        if (_rateCtrl.text.trim().isNotEmpty) {
          draft['rate'] = _rateCtrl.text.trim();
        }
      }
    } else if (_txType == 'income') {
      draft['toAccountId'] = _toAccountId;
      draft['categoryId'] = _categoryId;
      if (_currency == 'CNY') {
        draft['received'] = {'amount': amt, 'currency': 'CNY'};
      } else {
        draft['originalMoney'] = {'amount': amt, 'currency': _currency};
        if (_rateCtrl.text.trim().isNotEmpty) {
          draft['rate'] = _rateCtrl.text.trim();
        }
      }
    } else {
      draft['fromAccountId'] = _fromAccountId;
      draft['toAccountId'] = _toAccountId;
      draft['paid'] = {'amount': amt, 'currency': 'CNY'};
    }

    final rule = <String, dynamic>{
      'frequency': _frequency,
      'interval': interval,
      if (_frequency == 'weekly')
        'weekdays': (_weekdays.isEmpty ? [1] : (_weekdays.toList()..sort())),
      if (_frequency == 'monthly') ...{
        'dayOfMonth': _isLastDay ? 'last_day' : _dayOfMonth,
        'shortMonth': _shortMonth,
      },
      if (_frequency == 'yearly') ...{
        'month': _month,
        'dayOfMonth': _isLastDay ? 'last_day' : _dayOfMonth,
        'shortMonth': _shortMonth,
      },
      if (_endDate != null) 'endDate': _endDate,
      if (_countCtrl.text.trim().isNotEmpty)
        'count': int.tryParse(_countCtrl.text.trim()),
      'time': _time,
      'offset': LedgerFormat.localOffset(),
      'rateStrategy': _rateStrategy,
    };

    final ctrl = LedgerScope.of(context);
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final saved = await ctrl.saveSchedule({
        if (widget.editing != null) ...{
          'id': widget.editing!.id,
          'expectedVersion': widget.editing!.version,
          'effectiveFrom': _effectiveFrom,
        },
        'name': name,
        'startDate': _startDate,
        'mode': _mode,
        'rule': rule,
        'draft': draft,
      });
      if (!mounted) return;
      Navigator.of(context).pop(saved);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = LedgerFormat.friendlyError(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final lc = context.ledgerColors;
    final wallets = ctrl.wallets?.items ?? const <WalletItem>[];
    final regular = wallets.where((w) => !w.prepaid).toList();
    final prepaid = wallets.where((w) => w.prepaid).toList();
    final cats = (ctrl.categories?.items ?? const <CategoryNode>[])
        .where((c) => !c.archived && c.kind == (_txType == 'income' ? 'income' : 'expense'))
        .toList();

    return AdaptiveFormScaffold(
      title: widget.editing == null ? '新建周期计划' : '编辑周期计划（修改未来）',
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _nameCtrl,
              decoration: const InputDecoration(
                labelText: '计划名称 *',
                hintText: '如 房租、每三天买菜、工资入账',
              ),
            ),
            const SizedBox(height: 12),
            SegmentedButton<String>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: 'expense', label: Text('支出')),
                ButtonSegment(value: 'income', label: Text('收入')),
                ButtonSegment(value: 'merchant_topup', label: Text('充值')),
                ButtonSegment(value: 'transfer', label: Text('转账')),
              ],
              selected: {_txType},
              onSelectionChanged: (s) {
                final next = s.first;
                setState(() {
                  _txType = next;
                  if (next == 'merchant_topup' || next == 'transfer') {
                    _currency = 'CNY';
                  }
                  if (next == 'income') {
                    _toAccountId = regular.firstOrNull?.accountId;
                    _categoryId = (ctrl.categories?.items ?? [])
                        .where((c) => c.kind == 'income' && !c.archived)
                        .firstOrNull
                        ?.id;
                  } else if (next == 'expense') {
                    _fromAccountId = wallets.firstOrNull?.accountId;
                    _categoryId = (ctrl.categories?.items ?? [])
                        .where((c) => c.kind == 'expense' && !c.archived)
                        .firstOrNull
                        ?.id;
                  } else if (next == 'merchant_topup') {
                    _fromAccountId = regular.firstOrNull?.accountId;
                    _toAccountId = prepaid.firstOrNull?.accountId;
                  } else {
                    _fromAccountId = regular.firstOrNull?.accountId;
                    _toAccountId =
                        regular.length > 1 ? regular[1].accountId : null;
                  }
                });
              },
              style: const ButtonStyle(visualDensity: VisualDensity.compact),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  flex: 2,
                  child: AmountTextField(
                    controller: _amountCtrl,
                    labelText: '计划金额 *',
                    prefixText:
                        '${ctrl.currencyByCode(_currency)?.symbol ?? '¥'} ',
                    hintText: '0.00',
                  ),
                ),
                if (_txType == 'expense' || _txType == 'income') ...[
                  const SizedBox(width: 10),
                  Expanded(
                    child: AnchoredDropdownField<String>(
                      value: _currency,
                      decoration: const InputDecoration(labelText: '币种'),
                      options: [
                        for (final c in ctrl.currencies)
                          AnchoredOption(value: c.code, label: c.code),
                      ],
                      onChanged: (v) {
                        if (v != null) setState(() => _currency = v);
                      },
                    ),
                  ),
                ],
              ],
            ),
            if (_currency != 'CNY') ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: AnchoredDropdownField<String>(
                      value: _rateStrategy,
                      decoration: const InputDecoration(labelText: '汇率策略'),
                      options: const [
                        AnchoredOption(value: 'cached', label: '按当日缓存'),
                        AnchoredOption(value: 'fixed', label: '固定参考汇率'),
                      ],
                      onChanged: (v) {
                        if (v != null) setState(() => _rateStrategy = v);
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: AmountTextField(
                      controller: _rateCtrl,
                      maxDecimals: 8,
                      labelText: '参考汇率（可选）',
                      hintText: '如 7.12',
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 12),
            if (_txType == 'expense' ||
                _txType == 'merchant_topup' ||
                _txType == 'transfer')
              AnchoredDropdownField<String>(
                value: (_txType == 'expense' ? wallets : regular)
                        .any((w) => w.accountId == _fromAccountId)
                    ? _fromAccountId
                    : null,
                decoration: const InputDecoration(labelText: '付款/转出账户'),
                options: [
                  for (final w in (_txType == 'expense' ? wallets : regular))
                    AnchoredOption(value: w.accountId, label: w.name),
                ],
                onChanged: (v) => setState(() => _fromAccountId = v),
              ),
            if (_txType == 'income' ||
                _txType == 'merchant_topup' ||
                _txType == 'transfer') ...[
              if (_txType != 'income') const SizedBox(height: 12),
              AnchoredDropdownField<String>(
                value: (_txType == 'merchant_topup' ? prepaid : regular)
                        .any((w) => w.accountId == _toAccountId)
                    ? _toAccountId
                    : null,
                decoration: InputDecoration(
                  labelText: _txType == 'merchant_topup'
                      ? '目标不可提现余额账户'
                      : '收款/转入账户',
                ),
                options: [
                  for (final w
                      in (_txType == 'merchant_topup' ? prepaid : regular))
                    AnchoredOption(value: w.accountId, label: w.name),
                ],
                onChanged: (v) => setState(() => _toAccountId = v),
              ),
            ],
            if (_txType == 'expense' || _txType == 'income') ...[
              const SizedBox(height: 12),
              AnchoredCategoryPicker(
                kind: _txType == 'income' ? 'income' : 'expense',
                selectedCategoryId:
                    cats.any((c) => c.id == _categoryId) ? _categoryId : null,
                labelText: '分类',
                toggleKey: const Key('schedule_category_picker_toggle'),
                panelKey: const Key('schedule_category_picker_panel'),
                onChanged: (v) => setState(() => _categoryId = v),
              ),
            ],
            if (ctrl.ledgers.length > 1) ...[
              const SizedBox(height: 12),
              AnchoredDropdownField<String>(
                value: ctrl.ledgers.any((l) => l.id == _ledgerId)
                    ? _ledgerId
                    : ctrl.ledgers.first.id,
                decoration: const InputDecoration(labelText: '所属账本'),
                options: [
                  for (final l in ctrl.ledgers)
                    AnchoredOption(value: l.id, label: l.name),
                ],
                onChanged: (v) {
                  if (v != null) setState(() => _ledgerId = v);
                },
              ),
            ],
            const SizedBox(height: 14),
            AnchoredDropdownField<String>(
              value: _frequency,
              decoration: const InputDecoration(labelText: '重复周期'),
              options: const [
                AnchoredOption(value: 'daily', label: '每天'),
                AnchoredOption(value: 'weekdays', label: '工作日（周一至周五）'),
                AnchoredOption(value: 'weekly', label: '每周指定星期'),
                AnchoredOption(value: 'interval_days', label: '每隔 N 天'),
                AnchoredOption(value: 'interval_weeks', label: '每隔 N 周'),
                AnchoredOption(value: 'monthly', label: '每月'),
                AnchoredOption(value: 'yearly', label: '每年'),
              ],
              onChanged: (v) {
                if (v == null) return;
                setState(() {
                  _frequency = v;
                  _intervalCtrl.text = v.startsWith('interval_') ? '3' : '1';
                });
              },
            ),
            if (_frequency == 'interval_days' ||
                _frequency == 'interval_weeks' ||
                _frequency == 'monthly' ||
                _frequency == 'yearly') ...[
              const SizedBox(height: 10),
              TextField(
                controller: _intervalCtrl,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: switch (_frequency) {
                    'interval_days' => '间隔天数 (N)',
                    'interval_weeks' => '间隔周数 (N)',
                    'monthly' => '每隔几个月',
                    _ => '每隔几年',
                  },
                ),
              ),
            ],
            if (_frequency == 'weekly') ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final entry in const [
                    (1, '周一'),
                    (2, '周二'),
                    (3, '周三'),
                    (4, '周四'),
                    (5, '周五'),
                    (6, '周六'),
                    (7, '周日'),
                  ])
                    FilterChip(
                      label: Text(entry.$2),
                      selected: _weekdays.contains(entry.$1),
                      onSelected: (sel) {
                        setState(() {
                          if (sel) {
                            _weekdays.add(entry.$1);
                          } else if (_weekdays.length > 1) {
                            _weekdays.remove(entry.$1);
                          }
                        });
                      },
                    ),
                ],
              ),
            ],
            if (_frequency == 'monthly' || _frequency == 'yearly') ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (_frequency == 'yearly')
                    SizedBox(
                      width: 110,
                      child: AnchoredDropdownField<int>(
                        value: _month,
                        decoration: const InputDecoration(labelText: '月份'),
                        options: [
                          for (int m = 1; m <= 12; m++)
                            AnchoredOption(value: m, label: '$m 月'),
                        ],
                        onChanged: (v) {
                          if (v != null) setState(() => _month = v);
                        },
                      ),
                    ),
                  FilterChip(
                    label: const Text('月末最后一天'),
                    selected: _isLastDay,
                    onSelected: (v) => setState(() => _isLastDay = v),
                  ),
                  if (!_isLastDay)
                    SizedBox(
                      width: 110,
                      child: AnchoredDropdownField<int>(
                        value: _dayOfMonth.clamp(1, 31),
                        decoration: const InputDecoration(labelText: '每月几日'),
                        options: [
                          for (int d = 1; d <= 31; d++)
                            AnchoredOption(value: d, label: '$d 日'),
                        ],
                        onChanged: (v) {
                          if (v != null) setState(() => _dayOfMonth = v);
                        },
                      ),
                    ),
                  if (!_isLastDay && _dayOfMonth >= 29)
                    SizedBox(
                      width: 150,
                      child: AnchoredDropdownField<String>(
                        value: _shortMonth,
                        decoration: const InputDecoration(labelText: '短月处理'),
                        options: const [
                          AnchoredOption(value: 'last_day', label: '取月末'),
                          AnchoredOption(value: 'skip', label: '短月跳过'),
                        ],
                        onChanged: (v) {
                          if (v != null) setState(() => _shortMonth = v);
                        },
                      ),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 12),
            AnchoredDropdownField<String>(
              value: _mode,
              decoration: const InputDecoration(labelText: '到期执行方式'),
              options: const [
                AnchoredOption(
                  value: 'pending_confirmation',
                  label: '生成待确认（不自动扣余额）',
                ),
                AnchoredOption(value: 'auto_post', label: '自动入账'),
                AnchoredOption(value: 'remind_only', label: '仅提醒'),
              ],
              onChanged: (v) {
                if (v != null) setState(() => _mode = v);
              },
            ),
            const SizedBox(height: 12),
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: OutlinedButton(
                      key: const Key('schedule_start_date_btn'),
                      onPressed: () =>
                          _pickDate(_startDate, (d) => _startDate = d),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 9,
                        ),
                        alignment: Alignment.centerLeft,
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.event_rounded, size: 17),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  '开始日',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: lc.textSecondary,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                                const SizedBox(height: 1),
                                Text(
                                  _startDate,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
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
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton(
                      key: const Key('schedule_end_date_btn'),
                      onPressed: () => _pickDate(
                        _endDate ?? _startDate,
                        (d) => _endDate = d,
                      ),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 9,
                        ),
                        alignment: Alignment.centerLeft,
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.event_busy_rounded, size: 17),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  '截止日',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: lc.textSecondary,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                                const SizedBox(height: 1),
                                Text(
                                  _endDate ?? '无期限',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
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
              ),
            ),
            if (widget.editing != null) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () =>
                    _pickDate(_effectiveFrom, (d) => _effectiveFrom = d),
                icon: const Icon(Icons.update_rounded, size: 16),
                label: Text('新规则生效日：$_effectiveFrom'),
              ),
            ],
            const SizedBox(height: 12),
            TextField(
              controller: _noteCtrl,
              decoration: const InputDecoration(labelText: '备注（可选）'),
            ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(_error!, style: TextStyle(color: lc.expense, fontSize: 12.5)),
            ],
          ],
        ),
      ),
      actions: [
        OutlinedButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(_saving ? '保存中...' : '保存计划'),
        ),
      ],
    );
  }
}
