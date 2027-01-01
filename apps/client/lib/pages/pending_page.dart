import 'package:easy_ledger/easy_ledger.dart';
import 'package:material_ui/material_ui.dart';
import '../models/ledger_models.dart';
import '../state/ledger_controller.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../widgets/adaptive_form_sheet.dart';
import '../widgets/amount_text_field.dart';
import '../widgets/confirm_button.dart';
import '../widgets/anchored_dropdown.dart';
import '../widgets/app_toast.dart';
import '../widgets/currency_rate_dialog.dart';
import '../widgets/money_text.dart';
import '../widgets/state_views.dart';
import '../widgets/transaction_detail_pane.dart';
import 'transaction_form_page.dart';
import 'trash_page.dart';

/// Dedicated Pending Charges (预付 / 待扣款) management page.
/// Separate from posted Transactions to prevent double-counting settled history.
class PendingPage extends StatefulWidget {
  const PendingPage({super.key});

  @override
  State<PendingPage> createState() => _PendingPageState();
}

class _PendingPageState extends State<PendingPage> {
  String _statusFilter = 'pending'; // pending | settled | cancelled | all
  String? _accountFilter;

  List<PendingOrder> _items = const [];
  PendingSummary _summary = PendingSummary.empty;
  bool _loading = true;
  Object? _error;
  int _lastRev = -1;
  String? _lastLedgerId;
  int _loadSeq = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final ctrl = LedgerScope.of(context);
    if (_lastRev != ctrl.dataRevision || _lastLedgerId != ctrl.activeLedgerId) {
      _lastRev = ctrl.dataRevision;
      _lastLedgerId = ctrl.activeLedgerId;
      _load();
    }
  }

  Future<void> _load() async {
    final ctrl = LedgerScope.of(context);
    if (!ctrl.isReady) return;
    final seq = ++_loadSeq;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await Future.wait([
        ctrl.fetchPendingList(
          status: _statusFilter,
          fromAccountId: _accountFilter,
          ledgerId: ctrl.activeLedgerId,
        ),
        ctrl.fetchPendingSummary(
          fromAccountId: _accountFilter,
          ledgerId: ctrl.activeLedgerId,
        ),
      ]);
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _items = results[0] as List<PendingOrder>;
        _summary = results[1] as PendingSummary;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  Future<void> _openCreatePending() async {
    final ctrl = LedgerScope.of(context);
    final result = await Navigator.of(context).push<Object>(
      MaterialPageRoute(
        builder: (_) => const TransactionFormPage(
          initialType: 'expense',
          initialAsPending: true,
        ),
      ),
    );
    if (result != null && mounted) {
      await _load();
      if (!mounted) return;
      if (result is PendingOrder) {
        AppToast.showUndoable(
          context,
          result.estimatedPaid != null
              ? '已保存待扣款（预计 ${LedgerFormat.money(result.estimatedPaid!.amount)}）'
              : '已保存未折算外币待扣款',
          onUndo: () async {
            await ctrl.cancelPending(
              id: result.id,
              expectedVersion: result.version,
            );
            if (mounted) await _load();
          },
        );
      }
    }
  }

  Future<void> _openSettle(PendingOrder order) async {
    final ctrl = LedgerScope.of(context);
    final settled = await AdaptiveFormModal.show<TransactionRecord>(
      context,
      maxWidth: 460,
      builder: (_) => _SettlePendingDialog(order: order),
    );
    if (settled != null && mounted) {
      await _load();
      if (!mounted) return;
      final msg = '已确认实扣 ${LedgerFormat.money(settled.principal.amount)}';
      if (settled.undoOperationId != null) {
        AppToast.showUndoable(
          context,
          msg,
          undoFeedback: '已撤销实扣并退回待扣款',
          onUndo: () async {
            await ctrl.undoRawOperation(settled.undoOperationId!);
            if (mounted) await _load();
          },
        );
      } else {
        AppToast.show(context, msg);
      }
    }
  }

  Future<void> _openEdit(PendingOrder order) async {
    final ctrl = LedgerScope.of(context);
    final updated = await AdaptiveFormModal.show<PendingOrder>(
      context,
      maxWidth: 460,
      builder: (_) => _EditPendingDialog(order: order),
    );
    if (updated != null && mounted) {
      await _load();
      if (!mounted) return;
      AppToast.showUndoable(
        context,
        '待扣款已更新',
        onUndo: () async {
          await ctrl.updatePending({
            'id': order.id,
            'expectedVersion': updated.version,
            'operationId': EasyLedger.operationId(),
            'fromAccountId': order.fromAccountId,
            'categoryId': order.categoryId,
            'ledgerId': order.ledgerId,
            'orderedAt': order.orderedAt,
            'note': order.note ?? '',
            if (order.originalMoney != null)
              'originalMoney': order.originalMoney!.toJson(),
            if (order.estimatedPaid != null)
              'estimatedPaid': order.estimatedPaid!.toJson()
            else ...{
              'estimatedPaid': null,
              'unpriced': true,
            },
          });
          if (mounted) await _load();
        },
      );
    }
  }

  Future<void> _refreshOrderRate(PendingOrder order) async {
    final ctrl = LedgerScope.of(context);
    final code = order.originalMoney?.currency;
    if (code == null || code == 'CNY') return;

    // 1. Try online refresh first, fall back to cached or manual prompt if offline.
    String? manualRate;
    bool onlineOk = false;
    try {
      await ctrl.refreshRate(code);
      onlineOk = true;
    } catch (_) {
      onlineOk = false;
    }

    if (!onlineOk && mounted) {
      final cached = await ctrl.getCachedRate(code);
      if (!mounted) return;
      final choice = await showDialog<String?>(
        context: context,
        builder: (ctx) {
          final rateCtrl = TextEditingController(text: cached?.rate ?? '');
          return AlertDialog(
            title: Text('刷新 $code 估算汇率'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  cached != null
                      ? '在线报价暂不可用，可使用本地缓存汇率（${cached.rate} · ${cached.date}）或手动输入新汇率：'
                      : '在线报价暂不可用且无本地缓存，请输入手动汇率：',
                  style: const TextStyle(fontSize: 13),
                ),
                const SizedBox(height: 12),
                AmountTextField(
                  controller: rateCtrl,
                  maxDecimals: 8,
                  labelText: '1 $code = ? CNY',
                  hintText: '如 7.12',
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(null),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(rateCtrl.text.trim()),
                child: const Text('按此汇率重估'),
              ),
            ],
          );
        },
      );
      if (choice == null || choice.isEmpty || !mounted) return;
      manualRate = choice;
    }

    try {
      await ctrl.refreshPendingRate(
        id: order.id,
        expectedVersion: order.version,
        rate: manualRate,
      );
      await _load();
      if (!mounted) return;
      AppToast.show(context, '已刷新估算金额');
    } catch (e) {
      if (!mounted) return;
      AppToast.show(context, LedgerFormat.friendlyError(e),
          tone: ToastTone.error);
    }
  }

  Future<void> _unsettleOrder(PendingOrder order) async {
    final txId = order.transactionId;
    if (txId == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('退回待扣款？'),
        content: const Text(
          '退回后将撤销对应的正式支出交易、回补账户余额，并将该订单恢复为「待扣款」状态。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('确认退回'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final ctrl = LedgerScope.of(context);
    try {
      int txVer = order.transactionVersion ?? 0;
      if (txVer <= 0) {
        final rawTx = await ctrl.ledger.call('transactions.detail', {'id': txId});
        txVer = (rawTx['version'] as num).toInt();
      }
      final reverted = await ctrl.convertTransactionToPending(
        id: txId,
        expectedVersion: txVer,
      );
      await _load();
      if (!mounted) return;
      if (reverted.undoOperationId != null) {
        AppToast.showUndoable(
          context,
          '已退回待扣款',
          undoFeedback: '已恢复为已扣款',
          onUndo: () async {
            await ctrl.undoRawOperation(reverted.undoOperationId!);
            if (mounted) await _load();
          },
        );
      } else {
        AppToast.show(context, '已退回待扣款');
      }
    } catch (e) {
      if (!mounted) return;
      AppToast.show(context, LedgerFormat.friendlyError(e),
          tone: ToastTone.error);
    }
  }

  Future<void> _cancelOrder(PendingOrder order) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('取消这笔待扣款？'),
        content: const Text('取消后将释放该笔预留余额。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('保留'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('确认取消'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final ctrl = LedgerScope.of(context);
    try {
      final cancelled = await ctrl.cancelPending(
        id: order.id,
        expectedVersion: order.version,
      );
      await _load();
      if (!mounted) return;
      AppToast.showUndoable(
        context,
        '已取消待扣款',
        tone: ToastTone.info,
        onUndo: () async {
          await ctrl.reopenPending(
            id: cancelled.id,
            expectedVersion: cancelled.version,
          );
          if (mounted) await _load();
        },
      );
    } on LedgerException catch (e) {
      if (e.code == 'PENDING_CLOSED') await _load();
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
    final regularWallets = (ctrl.allWallets?.items ?? const <WalletItem>[])
        .where((w) => !w.prepaid)
        .toList();

    return Scaffold(
      appBar: AppBar(
        title: Text(narrow ? '待扣款' : '预付 / 待扣款'),
        actions: [
          IconButton(
            tooltip: '刷新待扣款',
            onPressed: _loading
                ? null
                : () async {
                    await ctrl.refreshAll();
                    if (mounted) await _load();
                  },
            icon: const Icon(Icons.refresh_rounded),
          ),
          if (narrow)
            IconButton(
              tooltip: '币种与汇率',
              onPressed: () => CurrencyRateManagerDialog.show(context),
              icon: const Icon(Icons.currency_exchange_rounded),
            )
          else
            OutlinedButton.icon(
              onPressed: () => CurrencyRateManagerDialog.show(context),
              icon: const Icon(Icons.currency_exchange_rounded, size: 17),
              label: const Text('币种与汇率'),
            ),
          const SizedBox(width: 6),
          FilledButton.icon(
            onPressed: _openCreatePending,
            icon: const Icon(Icons.add_rounded, size: 18),
            label: Text(narrow ? '记一笔' : '记待扣款'),
          ),
          const SizedBox(width: 12),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 920),
          child: RefreshIndicator(
            onRefresh: () async {
              await ctrl.refreshAll();
              if (mounted) await _load();
            },
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(18),
              children: [
              // Summary Header Card
              Card(
                color: lc.warningContainer.withValues(alpha: 0.55),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.hourglass_top_rounded,
                              size: 18, color: lc.warning),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              '待扣款总览',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: lc.warning,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 24,
                        runSpacing: 10,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('待扣笔数',
                                  style: TextStyle(
                                      fontSize: 11.5, color: lc.textSecondary)),
                              const SizedBox(height: 2),
                              Text(
                                '${_summary.pendingCount} 笔',
                                style: const TextStyle(
                                    fontSize: 20, fontWeight: FontWeight.w800),
                              ),
                            ],
                          ),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('已估预计扣款',
                                  style: TextStyle(
                                      fontSize: 11.5, color: lc.textSecondary)),
                              const SizedBox(height: 2),
                              MoneyText(
                                _summary.pendingAmount.amount,
                                shrinkDecimals: true,
                                color: lc.warning,
                                style: const TextStyle(
                                    fontSize: 20, fontWeight: FontWeight.w800),
                              ),
                            ],
                          ),
                          if (_summary.unpricedPendingCount > 0)
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('未折算外币',
                                    style: TextStyle(
                                        fontSize: 11.5,
                                        color: lc.textSecondary)),
                                const SizedBox(height: 2),
                                Text(
                                  '另有 ${_summary.unpricedPendingCount} 笔未折算',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700,
                                    color: lc.expense,
                                  ),
                                ),
                              ],
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),

              // Filter bar
              Wrap(
                spacing: 12,
                runSpacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                alignment: WrapAlignment.spaceBetween,
                children: [
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'pending', label: Text('待扣')),
                      ButtonSegment(value: 'settled', label: Text('已扣')),
                      ButtonSegment(value: 'cancelled', label: Text('已取消')),
                      ButtonSegment(value: 'all', label: Text('全部')),
                    ],
                    selected: {_statusFilter},
                    onSelectionChanged: (s) {
                      setState(() => _statusFilter = s.first);
                      _load();
                    },
                    style: const ButtonStyle(
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                  if (regularWallets.isNotEmpty)
                    SizedBox(
                      width: 200,
                      child: AnchoredDropdownField<String?>(
                        value: _accountFilter,
                        decoration: const InputDecoration(
                          labelText: '按付款账户筛选',
                          isDense: true,
                          contentPadding:
                              EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        ),
                        options: [
                          const AnchoredOption(value: null, label: '全部普通账户'),
                          for (final w in regularWallets)
                            AnchoredOption(value: w.accountId, label: w.name),
                        ],
                        onChanged: (v) {
                          setState(() => _accountFilter = v);
                          _load();
                        },
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 14),

              if (_loading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 40),
                  child: LoadingStateView(message: '正在读取待扣款记录...'),
                )
              else if (_error != null)
                ErrorStateCard(error: _error!, onRetry: _load)
              else if (_items.isEmpty)
                EmptyStateCard(
                  icon: Icons.hourglass_empty_rounded,
                  title: _statusFilter == 'pending'
                      ? '暂无待扣款订单'
                      : '当前筛选下无记录',
                  subtitle:
                      '外币消费、延迟结算或酒店预授权可先记为“待扣款”以预留可用余额，实扣后再一键确认入账。',
                  primaryAction: FilledButton.icon(
                    onPressed: _openCreatePending,
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('新增一笔待扣款'),
                  ),
                )
              else
                for (final order in _items) ...[
                  _PendingOrderCard(
                    order: order,
                    cs: cs,
                    lc: lc,
                    onSettle: () => _openSettle(order),
                    onEdit: () => _openEdit(order),
                    onRefreshRate: () => _refreshOrderRate(order),
                    onCancel: () => _cancelOrder(order),
                    onUnsettle: order.can('unsettle')
                        ? () => _unsettleOrder(order)
                        : null,
                    onOpenTransaction: () {
                      if (order.transactionStatus == 'deleted') {
                        Navigator.of(context).push(
                          MaterialPageRoute(builder: (_) => const TrashPage()),
                        );
                      } else if (order.transactionId != null) {
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => TransactionDetailPage(
                              transactionId: order.transactionId!,
                            ),
                          ),
                        );
                      }
                    },
                  ),
                  const SizedBox(height: 10),
                ],
              const SizedBox(height: 24),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PendingOrderCard extends StatelessWidget {
  final PendingOrder order;
  final ColorScheme cs;
  final LedgerColors lc;
  final VoidCallback onSettle;
  final VoidCallback onEdit;
  final VoidCallback onRefreshRate;
  final VoidCallback onCancel;
  final VoidCallback? onUnsettle;
  final VoidCallback onOpenTransaction;

  const _PendingOrderCard({
    required this.order,
    required this.cs,
    required this.lc,
    required this.onSettle,
    required this.onEdit,
    required this.onRefreshRate,
    required this.onCancel,
    this.onUnsettle,
    required this.onOpenTransaction,
  });

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final catPath = ctrl.categoryPath(order.categoryId);
    final statusColor = switch (order.status) {
      'pending' => lc.warning,
      'settled' => lc.income,
      _ => lc.textSecondary,
    };

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            order.displayTitle,
                            style: const TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          TagBadge(
                            text: LedgerFormat.pendingStatusLabel(order.status),
                            color: statusColor,
                          ),
                          if (order.isPending && order.isUnpriced)
                            TagBadge(
                              text: '未折算',
                              color: lc.expense,
                              background: lc.expenseContainer,
                            ),
                        ],
                      ),
                      const SizedBox(height: 5),
                      Text(
                        [
                          if (catPath.isNotEmpty &&
                              catPath != order.displayTitle)
                            catPath,
                          ctrl.accountDisplayName(order.fromAccountId),
                          '下单 ${LedgerFormat.shortDateTime(order.orderedAt)}',
                        ].join(' · '),
                        style: TextStyle(fontSize: 12, color: lc.textSecondary),
                      ),
                      if (order.originalMoney != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          [
                            '原币标价 ${LedgerFormat.originalMoney(order.originalMoney!, info: ctrl.currencyByCode(order.originalMoney!.currency))}',
                            if (order.quote != null)
                              '汇率 ${order.quote!.rate}（${LedgerFormat.quoteSourceLabel(order.quote!.source)} · ${order.quote!.date}）',
                          ].join(' · '),
                          style: TextStyle(
                            fontSize: 12,
                            color: lc.prepaid,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    if (order.isSettled && order.paid != null) ...[
                      Text('实际扣款',
                          style: TextStyle(
                              fontSize: 11, color: lc.textSecondary)),
                      MoneyText(
                        order.paid!.amount,
                        color: lc.expense,
                        style: const TextStyle(
                            fontSize: 17, fontWeight: FontWeight.w800),
                      ),
                      if (order.difference != null)
                        Text(
                          '差额 ${LedgerFormat.money(order.difference!.amount, showPlus: true)}',
                          style:
                              TextStyle(fontSize: 11.5, color: lc.textSecondary),
                        ),
                    ] else if (order.estimatedPaid != null) ...[
                      Text('预计扣款',
                          style: TextStyle(
                              fontSize: 11, color: lc.textSecondary)),
                      MoneyText(
                        order.estimatedPaid!.amount,
                        color: lc.warning,
                        style: const TextStyle(
                            fontSize: 17, fontWeight: FontWeight.w800),
                      ),
                    ] else ...[
                      Text('预计扣款',
                          style: TextStyle(
                              fontSize: 11, color: lc.textSecondary)),
                      Text(
                        '待补汇率/实扣',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: lc.expense,
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
            const SizedBox(height: 12),
            // Actions driven strictly by allowedActions
            if (order.isPending)
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (order.can('settle'))
                    FilledButton.icon(
                      onPressed: onSettle,
                      icon: const Icon(Icons.check_circle_outline_rounded,
                          size: 16),
                      label: const Text('确认已扣'),
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 8),
                      ),
                    ),
                  if (order.can('update'))
                    OutlinedButton.icon(
                      onPressed: onEdit,
                      icon: const Icon(Icons.edit_outlined, size: 16),
                      label: const Text('编辑'),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 8),
                      ),
                    ),
                  if (order.can('refreshRate'))
                    OutlinedButton.icon(
                      onPressed: onRefreshRate,
                      icon: const Icon(Icons.currency_exchange_rounded,
                          size: 16),
                      label: const Text('刷新估价'),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 8),
                      ),
                    ),
                  if (order.can('cancel'))
                    ConfirmButton(
                      label: '取消预留',
                      confirmLabel: '确认取消？',
                      icon: Icons.cancel_outlined,
                      outlined: false,
                      compact: true,
                      onPressed: onCancel,
                    ),
                ],
              )
            else if (order.isSettled)
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                alignment: WrapAlignment.spaceBetween,
                children: [
                  if (order.settledAt != null)
                    Text(
                      '实扣时间：${LedgerFormat.shortDateTime(order.settledAt!)}',
                      style: TextStyle(fontSize: 12, color: lc.textSecondary),
                    ),
                  Wrap(
                    spacing: 4,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (onUnsettle != null)
                        OutlinedButton.icon(
                          key: Key('pending_unsettle_btn_${order.id}'),
                          onPressed: onUnsettle,
                          icon: const Icon(Icons.hourglass_top_rounded,
                              size: 15),
                          label: const Text('退回待扣款'),
                          style: OutlinedButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 6),
                          ),
                        ),
                      TextButton.icon(
                        onPressed: onOpenTransaction,
                        icon: Icon(
                          order.transactionStatus == 'deleted'
                              ? Icons.delete_outline_rounded
                              : Icons.open_in_new_rounded,
                          size: 16,
                        ),
                        label: Text(
                          order.transactionStatus == 'deleted'
                              ? '已删除 · 前往回收站'
                              : '查看正式交易',
                        ),
                      ),
                    ],
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

/// Settlement Confirmation Dialog: pending.previewSettlement -> pending.settle
class _SettlePendingDialog extends StatefulWidget {
  final PendingOrder order;

  const _SettlePendingDialog({required this.order});

  @override
  State<_SettlePendingDialog> createState() => _SettlePendingDialogState();
}

class _SettlePendingDialogState extends State<_SettlePendingDialog> {
  final _paidCtrl = TextEditingController();
  late DateTime _settledAt;

  SettlementPreview? _preview;
  bool _previewing = false;
  bool _committing = false;
  String? _pendingOpId;
  String? _error;

  @override
  void initState() {
    super.initState();
    _settledAt = DateTime.now();
    if (widget.order.estimatedPaid != null) {
      _paidCtrl.text = widget.order.estimatedPaid!.amount;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctrl = LedgerScope.of(context);
      final orderedTime = DateTime.tryParse(widget.order.orderedAt)?.toLocal();
      if (ctrl.fixedToday != null) {
        final d = LedgerFormat.parseYmd(ctrl.fixedToday!);
        var cand = DateTime(d.year, d.month, d.day, 14, 0);
        if (orderedTime != null && cand.isBefore(orderedTime)) {
          cand = orderedTime.add(const Duration(minutes: 5));
        }
        setState(() => _settledAt = cand);
      } else if (orderedTime != null && _settledAt.isBefore(orderedTime)) {
        setState(() => _settledAt = orderedTime);
      }
      // If estimatedPaid exists, auto-run initial preview for quick 1-click check.
      if (widget.order.estimatedPaid != null) {
        _runPreview();
      }
    });
  }

  @override
  void dispose() {
    _paidCtrl.dispose();
    super.dispose();
  }

  void _invalidate() {
    if (_preview != null || _error != null) {
      setState(() {
        _preview = null;
        _pendingOpId = null;
        _error = null;
      });
    }
  }

  Future<bool> _runPreview() async {
    final ctrl = LedgerScope.of(context);
    final paidStr = _paidCtrl.text.trim();
    if (paidStr.isEmpty) {
      setState(() => _error = '请输入实际扣款金额');
      return false;
    }
    setState(() {
      _previewing = true;
      _error = null;
    });
    try {
      final pv = await ctrl.previewSettlement(
        id: widget.order.id,
        expectedVersion: widget.order.version,
        settledAt: EasyLedger.timestamp(_settledAt),
        paid: MoneyValue(amount: paidStr, currency: 'CNY'),
      );
      if (!mounted) return false;
      setState(() {
        _preview = pv;
        _pendingOpId = null;
      });
      return true;
    } catch (e) {
      if (!mounted) return false;
      setState(() => _error = LedgerFormat.friendlyError(e));
      return false;
    } finally {
      if (mounted) setState(() => _previewing = false);
    }
  }

  Future<void> _saveDirectly() async {
    if (_committing || _previewing) return;
    if (_preview == null) {
      final ok = await _runPreview();
      if (!ok || !mounted || _preview == null) return;
    }
    await _commit();
  }

  Future<void> _commit() async {
    if (_preview == null || _committing) return;
    final ctrl = LedgerScope.of(context);
    _pendingOpId ??= EasyLedger.operationId();
    setState(() {
      _committing = true;
      _error = null;
    });
    try {
      final receipt = await ctrl.settlePending(
        id: widget.order.id,
        expectedVersion: widget.order.version,
        previewId: _preview!.preview.previewId,
        operationId: _pendingOpId!,
      );
      if (!mounted) return;
      Navigator.of(context).pop(receipt);
    } on LedgerException catch (e) {
      if (!mounted) return;
      if (e.code == 'PREVIEW_EXPIRED') {
        setState(() {
          _preview = null;
          _pendingOpId = null;
          _error = '预览已过期，请点击“预览实扣”后重新确认';
        });
      } else {
        setState(() => _error = LedgerFormat.friendlyError(e));
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _committing = false);
    }
  }

  Future<void> _pickTime() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _settledAt,
      firstDate: DateTime(2000),
      lastDate: DateTime(2035),
      locale: const Locale('zh', 'CN'),
    );
    if (d == null || !mounted) return;
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_settledAt),
    );
    if (!mounted) return;
    final tm = t ?? TimeOfDay.fromDateTime(_settledAt);
    setState(() {
      _settledAt = DateTime(d.year, d.month, d.day, tm.hour, tm.minute);
    });
    _invalidate();
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final lc = context.ledgerColors;
    final cs = Theme.of(context).colorScheme;

    return AdaptiveFormScaffold(
      title: '确认实际扣款',
      body: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.all(20),
        children: [
          Text(
            '${widget.order.displayTitle} · ${ctrl.accountDisplayName(widget.order.fromAccountId)}',
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5),
          ),
          if (widget.order.originalMoney != null) ...[
            const SizedBox(height: 4),
            Text(
              '原币：${LedgerFormat.originalMoney(widget.order.originalMoney!, info: ctrl.currencyByCode(widget.order.originalMoney!.currency))}',
              style: TextStyle(fontSize: 12.5, color: lc.prepaid),
            ),
          ],
          const SizedBox(height: 16),
          AmountTextField(
            controller: _paidCtrl,
            onChanged: (_) => _invalidate(),
            labelText: '实际扣款金额 *',
            hintText: '0.00',
            prefixText: '¥ ',
            helperText: widget.order.estimatedPaid != null
                ? '下单预计 ${LedgerFormat.money(widget.order.estimatedPaid!.amount)}'
                : '请输入实际人民币扣款金额',
          ),
          const SizedBox(height: 14),
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 12),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: lc.borderSubtle),
            ),
            leading: const Icon(Icons.schedule_rounded),
            title: const Text('实扣时间'),
            subtitle: Text(
              '${LedgerFormat.dateYmd(_settledAt)} ${LedgerFormat.shortTime(EasyLedger.timestamp(_settledAt))}',
            ),
            trailing: const Icon(Icons.edit_calendar_rounded, size: 18),
            onTap: _pickTime,
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!, style: TextStyle(color: lc.expense, fontSize: 13)),
          ],
          if (_preview != null) ...[
            const SizedBox(height: 16),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: cs.primary.withValues(alpha: 0.06),
                borderRadius: BorderRadius.circular(12),
                border:
                    Border.all(color: cs.primary.withValues(alpha: 0.35)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '实扣核对预览',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: cs.primary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  _kvRow(
                    '下单预计',
                    _preview!.estimatedPaid != null
                        ? LedgerFormat.money(_preview!.estimatedPaid!.amount)
                        : '未估价',
                  ),
                  _kvRow(
                    '本次实扣',
                    LedgerFormat.money(_preview!.preview.principal.amount),
                    valueColor: lc.expense,
                  ),
                  if (_preview!.difference != null)
                    _kvRow(
                      '实扣差额',
                      LedgerFormat.money(
                        _preview!.difference!.amount,
                        showPlus: true,
                      ),
                      valueColor: _preview!.difference!.isNegative
                          ? lc.income
                          : lc.warning,
                    ),
                  if (_preview!.preview.fx != null)
                    _kvRow(
                      '反算汇率',
                      '1 ${widget.order.originalMoney?.currency ?? ''} = ${_preview!.preview.fx!.rate} CNY',
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
      actions: [
        OutlinedButton(
          onPressed: _previewing || _committing ? null : _runPreview,
          child: Text(_previewing ? '预览中...' : '预览实扣'),
        ),
        FilledButton(
          onPressed: _committing || _previewing ? null : _saveDirectly,
          child: Text(_committing ? '提交中...' : '确认扣款'),
        ),
      ],
    );
  }

  Widget _kvRow(String k, String v, {Color? valueColor}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2.5),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(k, style: const TextStyle(fontSize: 12.5)),
          Text(
            v,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: valueColor,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

/// Edit pending charge dialog: sends ONLY changed fields to `pending.update`.
class _EditPendingDialog extends StatefulWidget {
  final PendingOrder order;

  const _EditPendingDialog({required this.order});

  @override
  State<_EditPendingDialog> createState() => _EditPendingDialogState();
}

class _EditPendingDialogState extends State<_EditPendingDialog> {
  late String _fromAccountId;
  late String _categoryId;
  late DateTime _orderedAt;
  late String _currencyCode;
  final _origAmountCtrl = TextEditingController();
  final _estimatedCtrl = TextEditingController();
  final _rateCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();
  bool _unpriced = false;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final o = widget.order;
    _fromAccountId = o.fromAccountId;
    _categoryId = o.categoryId;
    _orderedAt = DateTime.tryParse(o.orderedAt)?.toLocal() ?? DateTime.now();
    _currencyCode = o.originalMoney?.currency ?? 'CNY';
    _origAmountCtrl.text = o.originalMoney?.amount ?? '';
    _estimatedCtrl.text = o.estimatedPaid?.amount ?? '';
    _noteCtrl.text = o.note ?? '';
    _unpriced = o.isForeign && o.estimatedPaid == null;
  }

  @override
  void dispose() {
    _origAmountCtrl.dispose();
    _estimatedCtrl.dispose();
    _rateCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final ctrl = LedgerScope.of(context);
    final o = widget.order;
    final patch = <String, dynamic>{
      'id': o.id,
      'expectedVersion': o.version,
      'operationId': EasyLedger.operationId(),
    };

    if (_fromAccountId != o.fromAccountId) {
      patch['fromAccountId'] = _fromAccountId;
    }
    if (_categoryId != o.categoryId) {
      patch['categoryId'] = _categoryId;
    }
    final newNote = _noteCtrl.text.trim();
    if (newNote != (o.note ?? '').trim()) {
      patch['note'] = newNote;
    }
    final newOrderedStr = EasyLedger.timestamp(_orderedAt);
    if (LedgerFormat.shortDateTime(newOrderedStr) !=
        LedgerFormat.shortDateTime(o.orderedAt)) {
      patch['orderedAt'] = newOrderedStr;
    }

    if (_currencyCode == 'CNY') {
      final estStr = _estimatedCtrl.text.trim();
      if (o.originalMoney != null) {
        patch['originalMoney'] = null;
      }
      if (estStr != (o.estimatedPaid?.amount ?? '')) {
        patch['estimatedPaid'] = {'amount': estStr, 'currency': 'CNY'};
      }
    } else {
      final origStr = _origAmountCtrl.text.trim();
      final origChanged = o.originalMoney?.currency != _currencyCode ||
          o.originalMoney?.amount != origStr;
      if (origChanged) {
        patch['originalMoney'] = {'currency': _currencyCode, 'amount': origStr};
      }
      if (_unpriced) {
        if (!o.isUnpriced || origChanged) {
          patch['estimatedPaid'] = null;
          patch['unpriced'] = true;
        }
      } else if (_rateCtrl.text.trim().isNotEmpty) {
        patch['estimatedPaid'] = null;
        patch['rate'] = _rateCtrl.text.trim();
      } else if (_estimatedCtrl.text.trim().isNotEmpty &&
          _estimatedCtrl.text.trim() != (o.estimatedPaid?.amount ?? '')) {
        patch['estimatedPaid'] = {
          'amount': _estimatedCtrl.text.trim(),
          'currency': 'CNY',
        };
      }
    }

    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final updated = await ctrl.updatePending(patch);
      if (!mounted) return;
      Navigator.of(context).pop(updated);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = LedgerFormat.friendlyError(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final lc = context.ledgerColors;
    final regularWallets = (ctrl.wallets?.items ?? const <WalletItem>[])
        .where((w) => !w.prepaid)
        .toList();
    final expenseCats = (ctrl.categories?.items ?? const <CategoryNode>[])
        .where((c) => c.kind == 'expense')
        .toList();

    return AdaptiveFormScaffold(
      title: '编辑待扣款',
      body: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.all(20),
        children: [
          AnchoredDropdownField<String>(
            value: regularWallets.any((w) => w.accountId == _fromAccountId)
                ? _fromAccountId
                : null,
            decoration: const InputDecoration(labelText: '付款账户'),
            options: [
              for (final w in regularWallets)
                AnchoredOption(value: w.accountId, label: w.name),
            ],
            onChanged: (v) {
              if (v != null) setState(() => _fromAccountId = v);
            },
          ),
          const SizedBox(height: 14),
          AnchoredDropdownField<String>(
            value: expenseCats.any((c) => c.id == _categoryId)
                ? _categoryId
                : null,
            decoration: const InputDecoration(labelText: '分类'),
            options: [
              for (final c in expenseCats)
                AnchoredOption(value: c.id, label: ctrl.categoryPath(c.id)),
            ],
            onChanged: (v) {
              if (v != null) setState(() => _categoryId = v);
            },
          ),
          const SizedBox(height: 14),
          AnchoredDropdownField<String>(
            value: ctrl.currencies.any((c) => c.code == _currencyCode)
                ? _currencyCode
                : 'CNY',
            decoration: const InputDecoration(labelText: '标价币种'),
            options: [
              for (final c in ctrl.currencies)
                AnchoredOption(value: c.code, label: '${c.code} · ${c.name}'),
            ],
            onChanged: (v) {
              if (v != null) {
                setState(() {
                  _currencyCode = v;
                  if (v == 'CNY') _unpriced = false;
                });
              }
            },
          ),
          const SizedBox(height: 14),
          if (_currencyCode == 'CNY')
            AmountTextField(
              controller: _estimatedCtrl,
              labelText: '预计扣款',
              hintText: '0.00',
              prefixText: '¥ ',
            )
          else ...[
            AmountTextField(
              controller: _origAmountCtrl,
              maxDecimals: ctrl.currencyByCode(_currencyCode)?.digits ?? 2,
              labelText: '原币金额 ($_currencyCode)',
              hintText: '0.00',
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('暂不折算'),
              value: _unpriced,
              onChanged: (v) => setState(() => _unpriced = v),
            ),
            if (!_unpriced) ...[
              AmountTextField(
                controller: _rateCtrl,
                maxDecimals: 8,
                labelText: '指定汇率',
                hintText: '留空保留原估价（1 $_currencyCode = ? CNY）',
              ),
              const SizedBox(height: 14),
              AmountTextField(
                controller: _estimatedCtrl,
                labelText: '预计扣款',
                hintText: '0.00',
                prefixText: '¥ ',
              ),
            ],
          ],
          const SizedBox(height: 14),
          TextField(
            controller: _noteCtrl,
            decoration: const InputDecoration(labelText: '备注'),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!, style: TextStyle(color: lc.expense, fontSize: 13)),
          ],
        ],
      ),
      actions: [
        OutlinedButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(_saving ? '保存中...' : '保存修改'),
        ),
      ],
    );
  }
}
