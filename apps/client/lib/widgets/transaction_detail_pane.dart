import 'package:easy_ledger/easy_ledger.dart';
import 'package:material_ui/material_ui.dart';
import '../models/ledger_models.dart';
import '../pages/transaction_form_page.dart';
import '../state/ledger_controller.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import 'ai_placeholder_widgets.dart';
import 'app_toast.dart';
import 'money_text.dart';
import 'refund_dialog.dart';
import 'state_views.dart';
import 'wallet_v05_modals.dart';

/// Full-screen detail page wrapper for Android / narrow screens.
class TransactionDetailPage extends StatefulWidget {
  final String transactionId;

  const TransactionDetailPage({super.key, required this.transactionId});

  @override
  State<TransactionDetailPage> createState() => _TransactionDetailPageState();
}

class _TransactionDetailPageState extends State<TransactionDetailPage> {
  final _paneKey = GlobalKey<TransactionDetailPaneState>();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('交易详情'),
        actions: [
          IconButton(
            key: const Key('tx_detail_refresh_btn'),
            tooltip: '刷新详情',
            onPressed: () => _paneKey.currentState?.refresh(),
            icon: const Icon(Icons.refresh_rounded),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: TransactionDetailPane(
        key: _paneKey,
        transactionId: widget.transactionId,
        onConvertedToPending: () {
          if (mounted) Navigator.of(context).maybePop();
        },
        onNavigateToTransaction: (id) {
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => TransactionDetailPage(transactionId: id),
            ),
          );
        },
      ),
    );
  }
}

/// Reusable detail panel for both Windows side-by-side detail and Android full page.
/// Hides all internal IDs, versions, and technical status codes.
class TransactionDetailPane extends StatefulWidget {
  final String transactionId;
  final VoidCallback? onMutated;
  final VoidCallback? onConvertedToPending;
  final ValueChanged<String>? onNavigateToTransaction;

  const TransactionDetailPane({
    super.key,
    required this.transactionId,
    this.onMutated,
    this.onConvertedToPending,
    this.onNavigateToTransaction,
  });

  @override
  State<TransactionDetailPane> createState() => TransactionDetailPaneState();
}

class TransactionDetailPaneState extends State<TransactionDetailPane> {
  TransactionRecord? _tx;
  bool _loading = true;
  bool _busy = false;
  bool _convertedToPending = false;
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

  @override
  void didUpdateWidget(covariant TransactionDetailPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.transactionId != widget.transactionId) {
      _convertedToPending = false;
      _load();
    }
  }

  Future<void> refresh() async {
    final ctrl = LedgerScope.of(context);
    await ctrl.refreshAll();
    if (!mounted) return;
    _lastRev = ctrl.dataRevision;
    await _load();
  }

  Future<void> _load() async {
    if (_convertedToPending) return;
    final ctrl = LedgerScope.of(context);
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final raw = await ctrl.ledger.call('transactions.detail', {
        'id': widget.transactionId,
      });
      final record = TransactionRecord.fromJson(raw);
      if (!mounted) return;
      setState(() {
        _tx = record;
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

  Future<void> _handleEdit() async {
    final tx = _tx;
    if (tx == null) return;
    final ctrl = LedgerScope.of(context);
    final saved = tx.isFxTransfer
        ? await FxExchangeModal.show(context, editing: tx)
        : await Navigator.of(context).push<Object>(
            MaterialPageRoute(
              builder: (_) => TransactionFormPage(editingTransaction: tx),
            ),
          );
    if (saved == null || !mounted) return;
    if (saved is PendingOrder) {
      setState(() => _convertedToPending = true);
      widget.onMutated?.call();
      widget.onConvertedToPending?.call();
      final msg = tx.isSettledFromPending ? '已退回待扣款' : '已转为待扣款';
      if (saved.undoOperationId != null) {
        AppToast.showUndoable(
          context,
          msg,
          undoFeedback: '已恢复为已扣款交易',
          onUndo: () async {
            await ctrl.undoRawOperation(saved.undoOperationId!);
            widget.onMutated?.call();
          },
        );
      } else {
        AppToast.show(context, msg);
      }
      return;
    }
    if (saved is TransactionRecord) {
      await _load();
      widget.onMutated?.call();
      if (!mounted) return;
      AppToast.show(
        context,
        '修改已保存',
        actionLabel: saved.undoOperationId != null ? '撤销' : null,
        onAction: saved.undoOperationId != null
            ? () => _undo(saved.undoOperationId!)
            : null,
      );
    }
  }

  Future<void> _handleConvertToPending() async {
    final tx = _tx;
    if (tx == null || _busy) return;
    final isSettled = tx.isSettledFromPending;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(isSettled ? '退回待扣款？' : '转为待扣款？'),
        content: Text(
          [
            isSettled
                ? '退回后将撤销本次实扣入账，回补账户余额并重新在「待扣款」中预留该笔金额（可用余额不变），同时从收支统计中移除。'
                : '转换后将回补账户余额，并在「待扣款」列表中按当前金额预留（可用余额不变），同时从当前收支统计中移除。',
            if (tx.linkedLedgerIds.isNotEmpty)
              '注：该交易关联的 ${tx.linkedLedgerIds.length} 个跨账本关联将在转为待扣款后清除。',
          ].join('\n\n'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(isSettled ? '确认退回' : '确认转换'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final ctrl = LedgerScope.of(context);
    setState(() => _busy = true);
    try {
      final converted = await ctrl.convertTransactionToPending(
        id: tx.id,
        expectedVersion: tx.version,
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _convertedToPending = true;
      });
      widget.onMutated?.call();
      final msg = isSettled ? '已退回待扣款' : '已转为待扣款';
      if (converted.undoOperationId != null) {
        AppToast.showUndoable(
          context,
          msg,
          undoFeedback: '已恢复为已扣款交易',
          onUndo: () async {
            await ctrl.undoRawOperation(converted.undoOperationId!);
            if (mounted) {
              setState(() => _convertedToPending = false);
              await _load();
            }
            widget.onMutated?.call();
          },
        );
      } else {
        AppToast.show(context, msg);
      }
      widget.onConvertedToPending?.call();
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      AppToast.show(context, LedgerFormat.friendlyError(e),
          tone: ToastTone.error);
    }
  }

  Future<void> _handleRefund() async {
    final tx = _tx;
    if (tx == null) return;
    final refundTx = await RefundDialog.show(context, original: tx);
    if (refundTx != null && mounted) {
      await _load();
      widget.onMutated?.call();
      if (!mounted) return;
      AppToast.show(
        context,
        '退款已保存（${LedgerFormat.money(refundTx.principal.amount)}）',
        actionLabel: refundTx.undoOperationId != null ? '撤销' : null,
        onAction: refundTx.undoOperationId != null
            ? () => _undo(refundTx.undoOperationId!)
            : null,
      );
    }
  }

  Future<void> _handleDelete() async {
    final tx = _tx;
    if (tx == null || _busy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('移入回收站？'),
        content: const Text(
          '删除后该交易会立即从钱包余额、收支统计和笔数中移除，并保留在回收站中随时可恢复。\n\n提示：如果是现实中收到商家退款，请使用“退款”而非删除。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('确认删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final ctrl = LedgerScope.of(context);
    setState(() => _busy = true);
    try {
      final raw = await ctrl.ledger.call('transactions.delete', {
        'id': tx.id,
        'expectedVersion': tx.version,
        'operationId': EasyLedger.operationId(),
      });
      final deleted = TransactionRecord.fromJson(raw);
      await ctrl.refreshAll();
      if (!mounted) return;
      await _load();
      widget.onMutated?.call();
      if (!mounted) return;
      AppToast.show(
        context,
        '已移入回收站',
        actionLabel: deleted.undoOperationId != null ? '撤销' : null,
        onAction: deleted.undoOperationId != null
            ? () => _undo(deleted.undoOperationId!)
            : null,
      );
    } on LedgerException catch (e) {
      if (!mounted) return;
      if (e.code == 'DEPENDENT_RECORDS') {
        final ids = (e.details['ids'] as List? ?? [])
            .map((x) => x.toString())
            .toList();
        await _showDependentDialog(ids);
      } else {
        AppToast.show(context, LedgerFormat.friendlyError(e),
            tone: ToastTone.error);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _showDependentDialog(List<String> refundIds) async {
    final refunds = _tx?.relatedRefunds ?? const <RefundSummaryItem>[];
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('存在关联退款记录'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('该交易下存在生效的退款记录，请先处理（删除）关联退款后再修改或删除原交易：'),
            const SizedBox(height: 12),
            if (refunds.isNotEmpty)
              for (final r in refunds)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.replay_rounded, size: 18),
                  title: Text(
                    '退款 ${LedgerFormat.money(r.received.amount)}',
                    style: const TextStyle(fontSize: 13.5),
                  ),
                  subtitle: Text(r.businessDate),
                  trailing: widget.onNavigateToTransaction != null
                      ? TextButton(
                          onPressed: () {
                            Navigator.of(ctx).pop();
                            widget.onNavigateToTransaction!(r.id);
                          },
                          child: const Text('查看'),
                        )
                      : null,
                )
            else
              for (int i = 0; i < refundIds.length; i++)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.replay_rounded, size: 18),
                  title: Text('关联退款 #${i + 1}'),
                  trailing: widget.onNavigateToTransaction != null
                      ? TextButton(
                          onPressed: () {
                            Navigator.of(ctx).pop();
                            widget.onNavigateToTransaction!(refundIds[i]);
                          },
                          child: const Text('查看'),
                        )
                      : null,
                ),
          ],
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('我知道了'),
          ),
        ],
      ),
    );
  }

  Future<void> _handleRestore() async {
    final tx = _tx;
    if (tx == null || _busy) return;
    final ctrl = LedgerScope.of(context);
    setState(() => _busy = true);
    try {
      final raw = await ctrl.ledger.call('trash.restore', {
        'id': tx.id,
        'expectedVersion': tx.version,
        'operationId': EasyLedger.operationId(),
      });
      final restored = TransactionRecord.fromJson(raw);
      await ctrl.refreshAll();
      if (!mounted) return;
      await _load();
      widget.onMutated?.call();
      if (!mounted) return;
      if (restored.undoOperationId != null) {
        AppToast.showUndoable(
          context,
          '已恢复交易',
          onUndo: () => _undo(restored.undoOperationId!),
        );
      } else {
        AppToast.show(context, '已恢复交易');
      }
    } catch (e) {
      if (!mounted) return;
      AppToast.show(context, LedgerFormat.friendlyError(e),
          tone: ToastTone.error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _handleSaveAsTemplate() async {
    final tx = _tx;
    if (tx == null) return;
    final nameCtrl = TextEditingController(text: tx.displayTitle);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('保存为常用模板'),
        content: TextField(
          controller: nameCtrl,
          autofocus: false,
          decoration: const InputDecoration(
            labelText: '模板名称',
            helperText: '模板保存账户、分类、金额和费用偏好，不保存历史时间',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(nameCtrl.text.trim()),
            child: const Text('保存模板'),
          ),
        ],
      ),
    );
    nameCtrl.dispose();
    if (name == null || name.isEmpty || !mounted) return;

    final ctrl = LedgerScope.of(context);
    try {
      final raw = await ctrl.ledger.call('templates.save', {
        'name': name,
        'transactionId': tx.id,
        'operationId': EasyLedger.operationId(),
      });
      final tpl = TemplateItem.fromJson(raw);
      await ctrl.refreshAll();
      if (!mounted) return;
      AppToast.showUndoable(
        context,
        '已保存模板“$name”',
        onUndo: () => ctrl.removeTemplate(tpl),
      );
    } catch (e) {
      if (!mounted) return;
      AppToast.show(context, LedgerFormat.friendlyError(e),
          tone: ToastTone.error);
    }
  }

  Future<void> _undo(String undoOpId) async {
    final ctrl = LedgerScope.of(context);
    try {
      await ctrl.undoRawOperation(undoOpId);
      if (!mounted) return;
      await _load();
      widget.onMutated?.call();
      if (!mounted) return;
      AppToast.show(context, '已撤销上一步操作', tone: ToastTone.info);
    } catch (e) {
      if (!mounted) return;
      AppToast.show(context, LedgerFormat.friendlyError(e),
          tone: ToastTone.error);
    }
  }

  Future<void> _handleManageLinkedLedgers() async {
    final tx = _tx;
    if (tx == null || _busy || tx.isDeleted) return;
    final ctrl = LedgerScope.of(context);
    final candidates =
        ctrl.ledgers.where((l) => l.id != tx.ledgerId).toList();
    if (candidates.isEmpty) {
      AppToast.show(context, '暂无其他可关联账本，可先在多账本管理中新建',
          tone: ToastTone.info);
      return;
    }
    final picked = Set<String>.from(tx.linkedLedgerIds);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('跨账本关联'),
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '主账本：${ctrl.ledgerName(tx.ledgerId)}。勾选的其他账本将同时统计这笔交易，钱包余额仅扣一次。',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: ctx.ledgerColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 10),
                for (final l in candidates)
                  CheckboxListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    value: picked.contains(l.id),
                    title: Text(l.name),
                    subtitle: l.description != null && l.description!.isNotEmpty
                        ? Text(l.description!, maxLines: 1)
                        : null,
                    onChanged: (v) => setDlg(() {
                      if (v == true) {
                        picked.add(l.id);
                      } else {
                        picked.remove(l.id);
                      }
                    }),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('保存关联'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final updated = await ctrl.setLinkedLedgers(
        transactionId: tx.id,
        expectedVersion: tx.version,
        linkedLedgerIds: picked.toList()..sort(),
      );
      if (!mounted) return;
      await _load();
      widget.onMutated?.call();
      if (!mounted) return;
      final label = updated.linkedLedgerIds.isEmpty
          ? '已取消跨账本关联'
          : '已同步计入 ${updated.linkedLedgerIds.map(ctrl.ledgerName).join('、')}';
      if (updated.undoOperationId != null) {
        AppToast.showUndoable(
          context,
          label,
          undoFeedback: '已撤销跨账本关联修改',
          onUndo: () async {
            await ctrl.undoRawOperation(updated.undoOperationId!);
            if (mounted) {
              await _load();
              widget.onMutated?.call();
            }
          },
        );
      } else {
        AppToast.show(context, label);
      }
    } catch (e) {
      if (!mounted) return;
      AppToast.show(context, LedgerFormat.friendlyError(e),
          tone: ToastTone.error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final lc = context.ledgerColors;
    final cs = Theme.of(context).colorScheme;

    if (_convertedToPending) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.hourglass_top_rounded, size: 42, color: lc.warning),
              const SizedBox(height: 12),
              const Text(
                '该笔交易已转为待扣款',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              Text(
                '账户余额已回补，可在「待扣款」列表中查看或再次确认实扣。',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: lc.textSecondary),
              ),
            ],
          ),
        ),
      );
    }
    if (_loading && _tx == null) {
      return const LoadingStateView(message: '正在加载交易详情...');
    }
    if (_error != null) return ErrorStateCard(error: _error!, onRetry: refresh);
    final tx = _tx!;
    final refundCtx = tx.refundContext;
    final canSaveTemplate = !tx.isDeleted &&
        ['expense', 'income', 'transfer', 'merchant_topup', 'prepaid_purchase']
            .contains(tx.type);

    return RefreshIndicator(
      onRefresh: refresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(20),
        children: [
        // Hero Header Card
        Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    TagBadge(
                      text: tx.isSameWalletExchange
                          ? '换汇'
                          : LedgerFormat.txTypeLabel(tx.type),
                      color: cs.primary,
                    ),
                    TagBadge(
                      text: tx.isDeleted ? '已在回收站' : '已入账',
                      color: tx.isDeleted ? lc.expense : lc.income,
                      background: tx.isDeleted
                          ? lc.expenseContainer
                          : lc.incomeContainer,
                    ),
                    TagBadge(
                      text: LedgerFormat.syncStateLabel(tx.syncState),
                      color: lc.textSecondary,
                      background: lc.surfaceSubtle,
                    ),
                    if (tx.isSettledFromPending)
                      TagBadge(
                        text: '来自待扣款确认',
                        color: cs.primary,
                      ),
                    if (ctrl.showAiPreviewSlots)
                      AskAiContextButton(
                        pageName: '交易详情',
                        contextSummary:
                            '${tx.displayTitle} · ${tx.businessDate}',
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                Text(
                  tx.displayTitle,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                if (tx.isFxTransfer) ...[
                  Wrap(
                    spacing: 10,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      MoneyText(
                        '-${tx.fromMoney!.amount}',
                        currency: tx.fromMoney!.currency,
                        digits: ctrl.currencyByCode(tx.fromMoney!.currency)?.digits,
                        customSymbol: tx.fromMoney!.currency == 'CNY'
                            ? null
                            : LedgerFormat.currencySymbol(tx.fromMoney!.currency)
                                .trim(),
                        color: lc.expense,
                        style: const TextStyle(
                          fontSize: 26,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const Icon(Icons.arrow_forward_rounded, size: 22),
                      MoneyText(
                        tx.toMoney!.amount,
                        currency: tx.toMoney!.currency,
                        digits: ctrl.currencyByCode(tx.toMoney!.currency)?.digits,
                        customSymbol: tx.toMoney!.currency == 'CNY'
                            ? null
                            : LedgerFormat.currencySymbol(tx.toMoney!.currency)
                                .trim(),
                        showPlus: true,
                        color: lc.income,
                        style: const TextStyle(
                          fontSize: 26,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                  if (tx.feeAmount.isPositive) ...[
                    const SizedBox(height: 6),
                    Text(
                      tx.feeOriginalMoney != null &&
                              tx.feeOriginalMoney!.currency != 'CNY'
                          ? '手续费（${tx.feeMode == 'included' ? '内扣' : '额外收取'}）：${LedgerFormat.money(tx.feeOriginalMoney!.amount, currency: tx.feeOriginalMoney!.currency, digits: ctrl.currencyByCode(tx.feeOriginalMoney!.currency)?.digits)}（折合 ${LedgerFormat.money(tx.feeAmount.amount)}）'
                          : '含手续费 ${LedgerFormat.money(tx.feeAmount.amount)}',
                      style: TextStyle(
                        fontSize: 13,
                        color: lc.warning,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ] else if (tx.isForeignDirectSettle) ...[
                  Wrap(
                    spacing: 10,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      MoneyText(
                        tx.originalMoney!.amount,
                        currency: tx.originalMoney!.currency,
                        digits: ctrl
                            .currencyByCode(tx.originalMoney!.currency)
                            ?.digits,
                        customSymbol: LedgerFormat.currencySymbol(
                          tx.originalMoney!.currency,
                        ).trim(),
                        shrinkDecimals: true,
                        style: const TextStyle(
                          fontSize: 30,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      TagBadge(
                        text:
                            '折合 ${tx.fx?.source == 'actual' ? '' : '≈ '}${LedgerFormat.money(tx.principal.amount)}',
                        color: cs.primary,
                        background: cs.primary.withValues(alpha: 0.1),
                      ),
                      if (tx.feeAmount.isPositive)
                        Text(
                          '含手续费 ${LedgerFormat.money(tx.feeAmount.amount)}',
                          style: TextStyle(
                            fontSize: 13,
                            color: lc.warning,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                    ],
                  ),
                ] else
                  Wrap(
                    spacing: 10,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      MoneyText(
                        tx.principal.amount,
                        currency: tx.principal.currency,
                        shrinkDecimals: true,
                        style: const TextStyle(
                          fontSize: 30,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      if (tx.originalMoney != null &&
                          tx.originalMoney!.currency != 'CNY')
                        TagBadge(
                          text:
                              '原币 ${LedgerFormat.originalMoney(tx.originalMoney!, info: ctrl.currencyByCode(tx.originalMoney!.currency))}',
                          color: lc.prepaid,
                          background: lc.prepaidContainer,
                        ),
                      if (tx.feeAmount.isPositive)
                        Text(
                          '含手续费 ${LedgerFormat.money(tx.feeAmount.amount)}',
                          style: TextStyle(
                            fontSize: 13,
                            color: lc.warning,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                    ],
                  ),
                if (tx.fx != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    '换算汇率：1 ${tx.originalMoney?.currency ?? tx.fx!.code} = ${tx.fx!.rate} CNY（${LedgerFormat.quoteSourceLabel(tx.fx!.source)}${tx.fx!.date.isNotEmpty ? ' · ${tx.fx!.date}' : ''}）',
                    style: TextStyle(fontSize: 12, color: lc.textSecondary),
                  ),
                ],
                const SizedBox(height: 14),
                // Action Bar driven strictly by allowedActions
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (tx.can('refund'))
                      FilledButton.icon(
                        onPressed: _busy ? null : _handleRefund,
                        icon: const Icon(Icons.replay_rounded, size: 17),
                        label: const Text('退款 / 部分退款'),
                      ),
                    if (tx.can('edit'))
                      OutlinedButton.icon(
                        onPressed: _busy ? null : _handleEdit,
                        icon: const Icon(Icons.edit_outlined, size: 17),
                        label: Text(
                            tx.isSettledFromPending ? '编辑分类与备注' : '编辑'),
                      ),
                    if (tx.can('convertToPending'))
                      OutlinedButton.icon(
                        key: const Key('tx_detail_convert_to_pending_btn'),
                        onPressed: _busy ? null : _handleConvertToPending,
                        icon: const Icon(Icons.hourglass_top_rounded, size: 17),
                        label: Text(
                          tx.isSettledFromPending ? '退回待扣款' : '转为待扣款',
                        ),
                      ),
                    if (!tx.isDeleted && ctrl.ledgers.length > 1)
                      OutlinedButton.icon(
                        onPressed: _busy ? null : _handleManageLinkedLedgers,
                        icon: const Icon(Icons.link_rounded, size: 17),
                        label: Text(
                          tx.linkedLedgerIds.isEmpty
                              ? '跨账本关联'
                              : '已关联 ${tx.linkedLedgerIds.length} 账本',
                        ),
                      ),
                    if (tx.can('delete'))
                      OutlinedButton.icon(
                        onPressed: _busy ? null : _handleDelete,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: lc.expense,
                        ),
                        icon: const Icon(Icons.delete_outline_rounded, size: 17),
                        label: const Text('移入回收站'),
                      ),
                    if (tx.can('restore'))
                      FilledButton.icon(
                        onPressed: _busy ? null : _handleRestore,
                        icon: const Icon(Icons.restore_rounded, size: 17),
                        label: const Text('从回收站恢复'),
                      ),
                    if (canSaveTemplate)
                      OutlinedButton.icon(
                        onPressed: _busy ? null : _handleSaveAsTemplate,
                        icon: const Icon(Icons.bookmark_add_outlined, size: 17),
                        label: const Text('存为模板'),
                      ),
                  ],
                ),
                if (!tx.isDeleted &&
                    !tx.can('edit') &&
                    tx.type != 'refund') ...[
                  const SizedBox(height: 10),
                  Text(
                    '注：该交易存在生效的关联退款，已锁定直接编辑与删除。如需修改请先处理关联退款。',
                    style: TextStyle(fontSize: 12, color: lc.warning),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),

        // Settlement Snapshot Card (when settled from a pending order)
        if (tx.settlement != null) ...[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '原待扣款订单核对快照',
                    style:
                        TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 10),
                  _MetaRow(
                      '下单时间', LedgerFormat.shortDateTime(tx.settlement!.orderedAt)),
                  _MetaRow(
                    '预计扣款',
                    tx.settlement!.estimatedPaid != null
                        ? LedgerFormat.money(
                            tx.settlement!.estimatedPaid!.amount)
                        : '下单时未估价',
                  ),
                  _MetaRow(
                    '实际扣款',
                    LedgerFormat.money(tx.principal.amount),
                  ),
                  if (tx.settlement!.difference != null)
                    _MetaRow(
                      '实扣差额',
                      LedgerFormat.money(
                        tx.settlement!.difference!.amount,
                        showPlus: true,
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
        ],

        // Refund Quota & Related Refunds Card
        if (refundCtx != null || tx.relatedRefunds.isNotEmpty) ...[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '退款进度与关联退款',
                    style:
                        TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
                  ),
                  if (refundCtx != null) ...[
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: _KeyVal(
                            label: '已退本金',
                            value: LedgerFormat.money(
                                refundCtx.refundedPrincipal.amount),
                          ),
                        ),
                        Expanded(
                          child: _KeyVal(
                            label: '剩余可退本金',
                            value: LedgerFormat.money(
                                refundCtx.remainingPrincipal.amount),
                            valueColor: lc.refund,
                          ),
                        ),
                        if (!refundCtx.remainingFee.isZero ||
                            !refundCtx.refundedFee.isZero)
                          Expanded(
                            child: _KeyVal(
                              label: '剩余可退手续费',
                              value: LedgerFormat.money(
                                  refundCtx.remainingFee.amount),
                              valueColor: lc.warning,
                            ),
                          ),
                      ],
                    ),
                  ],
                  if (tx.relatedRefunds.isNotEmpty) ...[
                    const Divider(height: 22),
                    for (final r in tx.relatedRefunds)
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(Icons.replay_rounded,
                            size: 18, color: lc.refund),
                        title: Text(
                          r.originalMoney != null &&
                                  r.originalMoney!.currency != 'CNY'
                              ? '退回 ${ctrl.accountDisplayName(r.toAccountId)} · ${LedgerFormat.money(r.originalMoney!.amount, currency: r.originalMoney!.currency, digits: ctrl.currencyByCode(r.originalMoney!.currency)?.digits)}（≈ ${LedgerFormat.money(r.received.amount)}）'
                              : '退回 ${ctrl.accountDisplayName(r.toAccountId)} · ${LedgerFormat.money(r.received.amount)}',
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        subtitle: Text(
                          '${r.businessDate} ${LedgerFormat.shortTime(r.occurredAt)}',
                          style:
                              TextStyle(fontSize: 12, color: lc.textSecondary),
                        ),
                        trailing: widget.onNavigateToTransaction != null
                            ? const Icon(Icons.chevron_right_rounded, size: 18)
                            : null,
                        onTap: widget.onNavigateToTransaction != null
                            ? () => widget.onNavigateToTransaction!(r.id)
                            : null,
                      ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
        ],

        // Account Changes Card
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '钱包账户变动（原币流水）',
                  style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 10),
                if (tx.accountChanges.isEmpty && tx.pocketChanges.isEmpty)
                  Text(
                    '未关联钱包账户（仅计入收支统计，不影响钱包余额）',
                    style: TextStyle(fontSize: 13.5, color: lc.textSecondary),
                  )
                else ...[
                  for (final ch in tx.accountChanges)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(
                        children: [
                          Icon(
                            ch.delta.isPositive
                                ? Icons.south_west_rounded
                                : Icons.north_east_rounded,
                            size: 16,
                            color: ch.delta.isPositive ? lc.income : lc.expense,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              ctrl.accountDisplayName(ch.accountId),
                              style: const TextStyle(fontSize: 14),
                            ),
                          ),
                          MoneyText(
                            ch.delta.amount,
                            currency: ch.delta.currency,
                            showPlus: true,
                            color: ch.delta.isPositive ? lc.income : lc.expense,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  for (final pch in tx.pocketChanges)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(
                        children: [
                          Icon(
                            pch.delta.isPositive
                                ? Icons.south_west_rounded
                                : Icons.north_east_rounded,
                            size: 16,
                            color:
                                pch.delta.isPositive ? lc.income : lc.expense,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '${ctrl.walletById(pch.walletId)?.name ?? '钱包'} · ${pch.currency}',
                              style: const TextStyle(fontSize: 14),
                            ),
                          ),
                          MoneyText(
                            pch.delta.amount,
                            currency: pch.currency,
                            showPlus: true,
                            color:
                                pch.delta.isPositive ? lc.income : lc.expense,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),

        // Dual-View Report Impact Card
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Text(
                      '双视图报表影响',
                      style: TextStyle(
                          fontSize: 14.5, fontWeight: FontWeight.w700),
                    ),
                    const Spacer(),
                    if (tx.isDeleted)
                      Text(
                        '历史影响（已删除不计入当前报表）',
                        style: TextStyle(fontSize: 11.5, color: lc.expense),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: _ImpactBox(
                        title: '资金收支',
                        impact: tx.reportImpact.cash,
                        accent: cs.primary,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _ImpactBox(
                        title: '实际消费',
                        impact: tx.reportImpact.consumption,
                        accent: lc.prepaid,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),

        // Clean User-Facing Metadata Card (zero internal IDs or versions)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '交易信息',
                  style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 10),
                _MetaRow('记账日期', tx.businessDate),
                _MetaRow('发生时间', LedgerFormat.shortDateTime(tx.occurredAt)),
                _MetaRow('所属账本', ctrl.ledgerName(tx.ledgerId)),
                if (tx.paymentChannelId != null)
                  _MetaRow(
                    '支付渠道',
                    ctrl.paymentChannelName(tx.paymentChannelId),
                  ),
                if (tx.linkedLedgerIds.isNotEmpty)
                  _MetaRow(
                    '同时计入',
                    '${tx.linkedLedgerIds.map(ctrl.ledgerName).join('、')}（钱包仅扣一次）',
                  ),
                if (tx.subscriptionId != null)
                  const _MetaRow('记账来源', '订阅自动/匹配续费')
                else if (tx.scheduleId != null)
                  const _MetaRow('记账来源', '周期计划执行'),
                if (tx.categoryId != null)
                  _MetaRow('分类路径', ctrl.categoryPath(tx.categoryId)),
                if (tx.note != null && tx.note!.trim().isNotEmpty)
                  _MetaRow('备注', tx.note!.trim()),
                if (tx.deletedAt != null)
                  _MetaRow('删除时间', LedgerFormat.shortDateTime(tx.deletedAt!)),
                if (tx.originalId != null &&
                    widget.onNavigateToTransaction != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 88,
                          child: Text(
                            '关联原交易',
                            style: TextStyle(
                                fontSize: 13, color: lc.textSecondary),
                          ),
                        ),
                        TextButton.icon(
                          onPressed: () =>
                              widget.onNavigateToTransaction!(tx.originalId!),
                          icon: const Icon(Icons.open_in_new_rounded, size: 15),
                          label: const Text('查看原消费记录'),
                          style: TextButton.styleFrom(
                            padding: EdgeInsets.zero,
                            visualDensity: VisualDensity.compact,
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
    );
  }
}

class _KeyVal extends StatelessWidget {
  final String label;
  final String value;
  final Color? valueColor;

  const _KeyVal({required this.label, required this.value, this.valueColor});

  @override
  Widget build(BuildContext context) {
    final lc = context.ledgerColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(fontSize: 11.5, color: lc.textSecondary)),
        const SizedBox(height: 3),
        Text(
          value,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            color: valueColor,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

class _ImpactBox extends StatelessWidget {
  final String title;
  final ViewImpact impact;
  final Color accent;

  const _ImpactBox({
    required this.title,
    required this.impact,
    required this.accent,
  });

  @override
  Widget build(BuildContext context) {
    final lc = context.ledgerColors;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: lc.surfaceSubtle,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: lc.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: accent,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Text('支出增量',
                  style: TextStyle(fontSize: 12, color: lc.textSecondary)),
              const SizedBox(width: 4),
              Expanded(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: MoneyText(
                      impact.expenseDelta.amount,
                      showPlus: impact.expenseDelta.isPositive,
                      color: impact.expenseDelta.isNegative
                          ? lc.refund
                          : (impact.expenseDelta.isPositive
                              ? lc.expense
                              : lc.textSecondary),
                      style: const TextStyle(
                          fontSize: 13, fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Text('收入增量',
                  style: TextStyle(fontSize: 12, color: lc.textSecondary)),
              const SizedBox(width: 4),
              Expanded(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: MoneyText(
                      impact.incomeDelta.amount,
                      showPlus: impact.incomeDelta.isPositive,
                      color: impact.incomeDelta.isPositive
                          ? lc.income
                          : lc.textSecondary,
                      style: const TextStyle(
                          fontSize: 13, fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MetaRow extends StatelessWidget {
  final String label;
  final String value;

  const _MetaRow(this.label, this.value);

  @override
  Widget build(BuildContext context) {
    final lc = context.ledgerColors;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 88,
            child: Text(
              label,
              style: TextStyle(fontSize: 13, color: lc.textSecondary),
            ),
          ),
          Expanded(
            child: Text(value, style: const TextStyle(fontSize: 13.5)),
          ),
        ],
      ),
    );
  }
}
