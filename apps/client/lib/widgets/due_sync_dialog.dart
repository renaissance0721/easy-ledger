import 'package:easy_ledger/easy_ledger.dart';
import 'package:material_ui/material_ui.dart';
import '../models/ledger_models.dart';
import '../state/ledger_controller.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import 'adaptive_form_sheet.dart';
import 'amount_text_field.dart';
import 'app_toast.dart';
import 'money_text.dart';
import 'state_views.dart';
import 'transaction_detail_pane.dart';

/// Shared dialogs for handling overdue / pending schedule occurrences:
/// - Foreground catch-up dialog (`DueSyncDialog.show`)
/// - Execute / single-occurrence override modal (`ExecuteOccurrenceModal.show`)
/// - Manual transaction matching picker (`MatchTransactionModal.show`)
class DueSyncDialog extends StatefulWidget {
  final List<OccurrenceItem> initialItems;

  const DueSyncDialog({super.key, required this.initialItems});

  static Future<void> show(
    BuildContext context, {
    required List<OccurrenceItem> items,
  }) {
    return AdaptiveFormModal.show<void>(
      context,
      maxWidth: 560,
      builder: (_) => DueSyncDialog(initialItems: items),
    );
  }

  @override
  State<DueSyncDialog> createState() => _DueSyncDialogState();
}

class _DueSyncDialogState extends State<DueSyncDialog> {
  late List<OccurrenceItem> _items;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _items = List<OccurrenceItem>.from(widget.initialItems);
  }

  Future<void> _execute(OccurrenceItem occ) async {
    final ctrl = LedgerScope.of(context);
    final res = await ExecuteOccurrenceModal.show(context, occurrence: occ);
    if (res != null && mounted) {
      setState(() =>
          _items.removeWhere((e) => e.occurrenceId == occ.occurrenceId));
      final undoId = res.undoOperationId;
      if (undoId != null) {
        AppToast.showUndoable(
          context,
          '已确认入账“${occ.name}”',
          undoFeedback: '已撤销本期入账',
          onUndo: () => ctrl.undoRawOperation(undoId),
        );
      } else {
        AppToast.show(context, '已确认入账“${occ.name}”');
      }
      if (_items.isEmpty && mounted) {
        Navigator.of(context).pop();
      }
    }
  }

  Future<void> _match(OccurrenceItem occ) async {
    final ctrl = LedgerScope.of(context);
    final undoId = await MatchTransactionModal.show(
      context,
      occurrence: occ,
    );
    if (undoId != null && mounted) {
      setState(() =>
          _items.removeWhere((e) => e.occurrenceId == occ.occurrenceId));
      if (undoId.isNotEmpty) {
        AppToast.showUndoable(
          context,
          '已将“${occ.name}”匹配至已有交易',
          undoFeedback: '已撤销匹配',
          onUndo: () => ctrl.undoRawOperation(undoId),
        );
      } else {
        AppToast.show(context, '已将“${occ.name}”匹配至已有交易');
      }
      if (_items.isEmpty && mounted) {
        Navigator.of(context).pop();
      }
    }
  }

  Future<void> _skip(OccurrenceItem occ) async {
    if (_busy) return;
    final ctrl = LedgerScope.of(context);
    setState(() => _busy = true);
    try {
      final skipped = await ctrl.skipOccurrence(occ);
      if (!mounted) return;
      setState(() {
        _items.removeWhere((e) => e.occurrenceId == occ.occurrenceId);
        _busy = false;
      });
      final undoId = skipped.undoOperationId;
      if (undoId != null) {
        AppToast.showUndoable(
          context,
          '已跳过 ${occ.scheduledDate} 的“${occ.name}”',
          undoFeedback: '已撤销跳过',
          onUndo: () => ctrl.undoRawOperation(undoId),
        );
      } else {
        AppToast.show(context, '已跳过 ${occ.scheduledDate} 的“${occ.name}”',
            tone: ToastTone.info);
      }
      if (_items.isEmpty && mounted) {
        Navigator.of(context).pop();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      AppToast.show(context, LedgerFormat.friendlyError(e),
          tone: ToastTone.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final lc = context.ledgerColors;
    final cs = Theme.of(context).colorScheme;
    final overdueCount = _items.where((e) => e.isOverdue).length;

    return AdaptiveFormScaffold(
      title: overdueCount > 0 ? '到期与漏期计划处理' : '待确认周期计划',
      body: _items.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text('所有待处理计划均已完成'),
              ),
            )
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 20),
              itemCount: _items.length + 1,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (_, idx) {
                if (idx == 0) {
                  return Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: lc.warningContainer,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      overdueCount > 0
                          ? '检测到 ${_items.length} 条待处理计划（其中 $overdueCount 条已漏期）。未确认计划不会计入钱包余额或收支统计。'
                          : '有 ${_items.length} 条今日计划待确认。未确认计划不会计入钱包余额或收支统计。',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: lc.warning,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  );
                }
                final occ = _items[idx - 1];
                final money = occ.displayMoney;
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
                                  color: occ.draftType == 'income'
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
                              text: occ.scheduledDate,
                              color: occ.isOverdue ? lc.expense : cs.primary,
                              background: occ.isOverdue
                                  ? lc.expenseContainer
                                  : cs.primary.withValues(alpha: 0.1),
                            ),
                            if (occ.isOverdue)
                              TagBadge(
                                text: '已漏期',
                                color: lc.expense,
                                background: lc.expenseContainer,
                              ),
                            TagBadge(
                              text: LedgerFormat.scheduleModeLabel(occ.mode),
                              color: lc.textSecondary,
                              background: lc.surfaceSubtle,
                            ),
                            if (occ.reason == 'RATE_REQUIRED')
                              TagBadge(
                                text: '缺汇率 · 需填实付',
                                color: lc.warning,
                                background: lc.warningContainer,
                              )
                            else if (occ.reason == 'PREVIOUS_RULE')
                              TagBadge(
                                text: '按旧规则生成',
                                color: lc.prepaid,
                                background: lc.prepaidContainer,
                              )
                            else if (occ.reason != null &&
                                occ.reason!.isNotEmpty)
                              TagBadge(
                                text: occ.reason!,
                                color: lc.warning,
                                background: lc.warningContainer,
                              ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            FilledButton.tonalIcon(
                              onPressed: _busy ? null : () => _execute(occ),
                              icon: const Icon(Icons.check_rounded, size: 17),
                              label: Text(occ.isOverdue ? '补记入账' : '确认入账'),
                            ),
                            OutlinedButton.icon(
                              onPressed: _busy ? null : () => _match(occ),
                              icon: const Icon(Icons.link_rounded, size: 17),
                              label: const Text('匹配已有交易'),
                            ),
                            TextButton(
                              onPressed: _busy ? null : () => _skip(occ),
                              child: const Text('跳过本期'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
      actions: [
        OutlinedButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('稍后处理'),
        ),
      ],
    );
  }
}

/// Executes a single schedule occurrence (supports overriding date, actual amount, rate & note).
class ExecuteOccurrenceModal extends StatefulWidget {
  final OccurrenceItem occurrence;

  const ExecuteOccurrenceModal({super.key, required this.occurrence});

  static Future<OccurrenceItem?> show(
    BuildContext context, {
    required OccurrenceItem occurrence,
  }) {
    return AdaptiveFormModal.show<OccurrenceItem>(
      context,
      maxWidth: 460,
      builder: (_) => ExecuteOccurrenceModal(occurrence: occurrence),
    );
  }

  @override
  State<ExecuteOccurrenceModal> createState() => _ExecuteOccurrenceModalState();
}

class _ExecuteOccurrenceModalState extends State<ExecuteOccurrenceModal> {
  late String _date;
  final _cnyCtrl = TextEditingController();
  final _rateCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();
  bool _saving = false;
  String? _error;
  String? _alreadyPostedTxId;

  bool get _isIncome => widget.occurrence.draftType == 'income';
  MoneyValue? get _origMoney =>
      MoneyValue.maybeFromJson(widget.occurrence.draft['originalMoney']);
  bool get _isForeign => _origMoney != null && _origMoney!.currency != 'CNY';

  @override
  void initState() {
    super.initState();
    _date = widget.occurrence.scheduledDate;
    final cny = _isIncome
        ? MoneyValue.maybeFromJson(widget.occurrence.draft['received'])
        : MoneyValue.maybeFromJson(widget.occurrence.draft['paid']);
    if (cny != null) _cnyCtrl.text = cny.amount;
    if (widget.occurrence.draft['rate'] != null) {
      _rateCtrl.text = widget.occurrence.draft['rate'].toString();
    }
    _noteCtrl.text = (widget.occurrence.draft['note'] ?? '') as String;
  }

  @override
  void dispose() {
    _cnyCtrl.dispose();
    _rateCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final ctrl = LedgerScope.of(context);
    final today = LedgerFormat.parseYmd(ctrl.effectiveToday);
    final cur = LedgerFormat.parseYmd(_date);
    final picked = await showDatePicker(
      context: context,
      initialDate: cur.isAfter(today) ? today : cur,
      firstDate: DateTime(2000),
      lastDate: today,
      locale: const Locale('zh', 'CN'),
    );
    if (picked != null && mounted) {
      setState(() => _date = LedgerFormat.dateYmd(picked));
    }
  }

  Future<void> _submit() async {
    if (_saving) return;
    final ctrl = LedgerScope.of(context);
    // Clamp date if user executes an upcoming occurrence early (must be <= effectiveToday).
    final effectiveDate = _date.compareTo(ctrl.effectiveToday) > 0
        ? ctrl.effectiveToday
        : _date;

    final extra = <String, dynamic>{
      'date': effectiveDate,
      if (_noteCtrl.text.trim().isNotEmpty) 'note': _noteCtrl.text.trim(),
    };
    final amt = _cnyCtrl.text.trim();
    if (amt.isNotEmpty) {
      extra[_isIncome ? 'received' : 'paid'] = {
        'amount': amt,
        'currency': 'CNY',
      };
    } else if (_isForeign && _rateCtrl.text.trim().isNotEmpty) {
      extra['rate'] = _rateCtrl.text.trim();
    }

    setState(() {
      _saving = true;
      _error = null;
      _alreadyPostedTxId = null;
    });
    try {
      final result = await ctrl.executeOccurrence(
        widget.occurrence,
        extra: extra,
      );
      if (!mounted) return;
      Navigator.of(context).pop(result);
    } on LedgerException catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = LedgerFormat.friendlyError(e);
        if (e.code == 'OCCURRENCE_ALREADY_POSTED') {
          _alreadyPostedTxId = e.details['transactionId'] as String?;
        }
      });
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
    final occ = widget.occurrence;
    final isFuture = _date.compareTo(ctrl.effectiveToday) > 0;

    return AdaptiveFormScaffold(
      title: '执行本期计划',
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${occ.name}（计划日 ${occ.scheduledDate}）',
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
            ),
            if (_isForeign) ...[
              const SizedBox(height: 6),
              Text(
                '原币标价：${_origMoney!.currency} ${_origMoney!.amount}（可填实付人民币或本次汇率）',
                style: TextStyle(fontSize: 12.5, color: lc.prepaid),
              ),
            ],
            if (isFuture) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: lc.warningContainer,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '计划日在未来，提前入账将自动记在 ${ctrl.effectiveToday}。',
                  style: TextStyle(fontSize: 12, color: lc.warning),
                ),
              ),
            ],
            const SizedBox(height: 14),
            ListTile(
              dense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(color: lc.borderSubtle),
              ),
              leading: const Icon(Icons.event_rounded, size: 19),
              title: const Text('实际记账日期'),
              subtitle: Text(isFuture ? ctrl.effectiveToday : _date),
              trailing: const Icon(Icons.edit_calendar_rounded, size: 18),
              onTap: _pickDate,
            ),
            const SizedBox(height: 12),
            AmountTextField(
              controller: _cnyCtrl,
              labelText: _isIncome
                  ? (_isForeign ? '实收人民币 (CNY，可选)' : '实收金额 (CNY)')
                  : (_isForeign ? '实付人民币 (CNY，可选)' : '实付金额 (CNY)'),
              prefixText: '¥ ',
              hintText: _isForeign ? '留空则按汇率折算' : '0.00',
            ),
            if (_isForeign) ...[
              const SizedBox(height: 12),
              AmountTextField(
                controller: _rateCtrl,
                maxDecimals: 8,
                labelText: '本次参考汇率（1 ${_origMoney!.currency} = ? CNY，可选）',
                hintText: '留空使用缓存汇率',
              ),
            ],
            const SizedBox(height: 12),
            TextField(
              controller: _noteCtrl,
              decoration: const InputDecoration(
                labelText: '本次备注（可选）',
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, style: TextStyle(color: lc.expense, fontSize: 12.5)),
              if (_alreadyPostedTxId != null) ...[
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () {
                    final txId = _alreadyPostedTxId!;
                    Navigator.of(context).pop();
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            TransactionDetailPage(transactionId: txId),
                      ),
                    );
                  },
                  icon: const Icon(Icons.open_in_new_rounded, size: 16),
                  label: const Text('查看已入账原交易'),
                ),
              ],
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
          onPressed: _saving ? null : _submit,
          child: Text(_saving ? '入账中...' : '确认入账'),
        ),
      ],
    );
  }
}

/// Lets user pick an existing manual transaction to match against an occurrence
/// (or subscription occurrence), showing both amounts clearly before confirming.
class MatchTransactionModal extends StatefulWidget {
  final OccurrenceItem occurrence;
  final SubscriptionItem? subscription;

  const MatchTransactionModal({
    super.key,
    required this.occurrence,
    this.subscription,
  });

  static Future<String?> show(
    BuildContext context, {
    required OccurrenceItem occurrence,
    SubscriptionItem? subscription,
  }) {
    return AdaptiveFormModal.show<String>(
      context,
      maxWidth: 520,
      builder: (_) => MatchTransactionModal(
        occurrence: occurrence,
        subscription: subscription,
      ),
    );
  }

  @override
  State<MatchTransactionModal> createState() => _MatchTransactionModalState();
}

class _MatchTransactionModalState extends State<MatchTransactionModal> {
  List<TransactionRecord> _candidates = const [];
  bool _loading = true;
  bool _submitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadCandidates());
  }

  Future<void> _loadCandidates() async {
    final ctrl = LedgerScope.of(context);
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final raw = await ctrl.ledger.call('transactions.search', {
        'type': widget.occurrence.draftType,
        'ledgerId': widget.occurrence.draft['ledgerId'] ?? 'ledger_daily',
        'limit': 40,
      });
      final page = TransactionPageData.fromJson(raw);
      if (!mounted) return;
      setState(() {
        _candidates = page.items
            .where((t) => t.occurrenceId == null && !t.isDeleted)
            .toList();
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = LedgerFormat.friendlyError(e);
        _loading = false;
      });
    }
  }

  Future<void> _confirmAndMatch(TransactionRecord tx) async {
    final occ = widget.occurrence;
    final planMoney = occ.displayMoney;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('核对并匹配该笔交易？'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('本期计划：${occ.name}（${occ.scheduledDate}）'),
            if (planMoney != null)
              Text('计划金额：${planMoney.currency} ${planMoney.amount}'),
            const SizedBox(height: 8),
            Text('所选交易：${tx.displayTitle}（${tx.businessDate}）'),
            Text('交易实扣：${tx.principal.currency} ${tx.principal.amount}'),
            const SizedBox(height: 8),
            const Text(
              '匹配后本期将不再自动重复记账，外币估算与实际扣款允许存在差异。',
              style: TextStyle(fontSize: 12),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('确认匹配'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final ctrl = LedgerScope.of(context);
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final String? undoId;
      if (widget.subscription != null) {
        final subRes = await ctrl.matchSubscriptionTransaction(
          sub: widget.subscription!,
          occ: occ,
          tx: tx,
        );
        undoId = subRes.undoOperationId;
      } else {
        final occRes = await ctrl.matchOccurrenceTransaction(occ: occ, tx: tx);
        undoId = occRes.undoOperationId;
      }
      if (!mounted) return;
      Navigator.of(context).pop(undoId ?? '');
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = LedgerFormat.friendlyError(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final lc = context.ledgerColors;
    final ctrl = LedgerScope.of(context);
    return AdaptiveFormScaffold(
      title: '匹配已有交易',
      body: _loading
          ? const LoadingStateView(message: '正在加载可匹配的交易...')
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                    child: Text(
                      _error!,
                      style: TextStyle(color: lc.expense, fontSize: 12.5),
                    ),
                  ),
                Expanded(
                  child: _candidates.isEmpty
                      ? const EmptyStateCard(
                          icon: Icons.link_off_rounded,
                          title: '暂无可匹配的未绑定交易',
                          subtitle: '仅展示同类型、同账本且尚未绑定其他周期计划的有效交易。',
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.all(16),
                          itemCount: _candidates.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 8),
                          itemBuilder: (_, i) {
                            final tx = _candidates[i];
                            final acct = tx.fromAccountId ?? tx.toAccountId;
                            return Card(
                              child: ListTile(
                                enabled: !_submitting,
                                title: Text(
                                  tx.displayTitle,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                subtitle: Text(
                                  '${tx.businessDate} · ${ctrl.accountDisplayName(acct)}',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: lc.textSecondary,
                                  ),
                                ),
                                trailing: MoneyText(
                                  tx.principal.amount,
                                  currency: tx.principal.currency,
                                  style: const TextStyle(
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                onTap: () => _confirmAndMatch(tx),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
      actions: [
        OutlinedButton(
          onPressed: _submitting ? null : () => Navigator.of(context).pop(false),
          child: const Text('关闭'),
        ),
      ],
    );
  }
}
