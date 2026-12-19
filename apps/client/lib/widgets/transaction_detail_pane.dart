import 'package:easy_ledger/easy_ledger.dart';
import 'package:material_ui/material_ui.dart';
import '../models/ledger_models.dart';
import '../pages/transaction_form_page.dart';
import '../state/ledger_controller.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import 'ai_placeholder_widgets.dart';
import 'money_text.dart';
import 'refund_dialog.dart';
import 'state_views.dart';

/// Full-screen detail page wrapper for Android / narrow screens.
class TransactionDetailPage extends StatelessWidget {
  final String transactionId;

  const TransactionDetailPage({super.key, required this.transactionId});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('交易详情')),
      body: TransactionDetailPane(
        transactionId: transactionId,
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
class TransactionDetailPane extends StatefulWidget {
  final String transactionId;
  final VoidCallback? onMutated;
  final ValueChanged<String>? onNavigateToTransaction;

  const TransactionDetailPane({
    super.key,
    required this.transactionId,
    this.onMutated,
    this.onNavigateToTransaction,
  });

  @override
  State<TransactionDetailPane> createState() => _TransactionDetailPaneState();
}

class _TransactionDetailPaneState extends State<TransactionDetailPane> {
  TransactionRecord? _tx;
  RefundContextData? _refundCtx;
  bool _loading = true;
  bool _busy = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void didUpdateWidget(covariant TransactionDetailPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.transactionId != widget.transactionId) {
      _load();
    }
  }

  Future<void> _load() async {
    if (!mounted) return;
    final id = widget.transactionId;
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
      final contextData = raw['refundContext'] as Json?;
      if (!mounted || id != widget.transactionId) return;
      setState(() {
        _tx = record;
        _refundCtx = contextData == null ? null : RefundContextData.fromJson(contextData);
        _loading = false;
      });
    } catch (e) {
      if (!mounted || id != widget.transactionId) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  Future<void> _handleEdit() async {
    final tx = _tx;
    if (tx == null) return;
    final saved = await Navigator.of(context).push<TransactionRecord>(
      MaterialPageRoute(
        builder: (_) => TransactionFormPage(editingTransaction: tx),
      ),
    );
    if (saved != null && mounted) {
      await _load();
      widget.onMutated?.call();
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
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '退款已保存到本机（到账 ${LedgerFormat.money(MoneyValue.maybeFromJson(refundTx.draft['received'])!.amount)}）',
          ),
          action: refundTx.undoOperationId != null
              ? SnackBarAction(
                  label: '撤销',
                  onPressed: () => _undo(refundTx.undoOperationId!),
                )
              : null,
        ),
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
          '删除后该交易会立即从钱包余额、收支统计和笔数中移除，并保留在回收站中可随时按原 ID 恢复。\n\n提示：如果是现实中收到商家退款，请使用“退款”而非删除。',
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
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('已移入回收站（已从余额与报表移除）'),
          action: deleted.undoOperationId != null
              ? SnackBarAction(
                  label: '撤销删除',
                  onPressed: () => _undo(deleted.undoOperationId!),
                )
              : null,
        ),
      );
    } on LedgerException catch (e) {
      if (!mounted) return;
      if (e.code == 'DEPENDENT_RECORDS') {
        final ids = (e.details['ids'] as List? ?? []).map((x) => x.toString()).toList();
        await _showDependentDialog(ids);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(LedgerFormat.friendlyError(e))),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _showDependentDialog(List<String> refundIds) async {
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
            for (final id in refundIds)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.replay_rounded, size: 18),
                title: Text(id, style: const TextStyle(fontSize: 13)),
                trailing: widget.onNavigateToTransaction != null
                    ? TextButton(
                        onPressed: () {
                          Navigator.of(ctx).pop();
                          widget.onNavigateToTransaction!(id);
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
      await ctrl.ledger.call('trash.restore', {
        'id': tx.id,
        'expectedVersion': tx.version,
        'operationId': EasyLedger.operationId(),
      });
      await ctrl.refreshAll();
      if (!mounted) return;
      await _load();
      widget.onMutated?.call();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已恢复交易并重新计入余额与报表')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(LedgerFormat.friendlyError(e))),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _handleSaveAsTemplate() async {
    final tx = _tx;
    if (tx == null) return;
    final nameCtrl = TextEditingController(
      text: tx.title?.trim().isNotEmpty == true
          ? tx.title!.trim()
          : LedgerFormat.txTypeLabel(tx.type),
    );
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('保存为常用模板'),
        content: TextField(
          controller: nameCtrl,
          autofocus: true,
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
      await ctrl.ledger.call('templates.save', {
        'name': name,
        'transactionId': tx.id,
        'operationId': EasyLedger.operationId(),
      });
      await ctrl.refreshAll();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已保存模板“$name”')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(LedgerFormat.friendlyError(e))),
      );
    }
  }

  Future<void> _undo(String undoOpId) async {
    final ctrl = LedgerScope.of(context);
    try {
      await ctrl.undoOperation(undoOpId);
      if (!mounted) return;
      await _load();
      widget.onMutated?.call();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已撤销上一步操作')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(LedgerFormat.friendlyError(e))),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final lc = context.ledgerColors;
    final cs = Theme.of(context).colorScheme;

    if (_loading) return const LoadingStateView(message: '正在加载交易详情...');
    if (_error != null) return ErrorStateCard(error: _error!, onRetry: _load);
    final tx = _tx!;
    final canSaveTemplate = !tx.isDeleted &&
        ['expense', 'income', 'transfer', 'merchant_topup', 'prepaid_purchase']
            .contains(tx.type);

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        // Hero Header Card
        Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    TagBadge(
                      text: LedgerFormat.txTypeLabel(tx.type),
                      color: cs.primary,
                    ),
                    const SizedBox(width: 8),
                    TagBadge(
                      text: tx.isDeleted ? '已在回收站' : '已入账',
                      color: tx.isDeleted ? lc.expense : lc.income,
                      background:
                          tx.isDeleted ? lc.expenseContainer : lc.incomeContainer,
                    ),
                    const SizedBox(width: 8),
                    TagBadge(
                      text: LedgerFormat.syncStateLabel(tx.syncState),
                      color: lc.textSecondary,
                      background: lc.surfaceSubtle,
                    ),
                    const Spacer(),
                    if (ctrl.showAiPreviewSlots)
                      AskAiContextButton(
                        pageName: '交易详情',
                        contextSummary: '交易 ${tx.id} · ${tx.businessDate}',
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                Text(
                  tx.title?.trim().isNotEmpty == true
                      ? tx.title!.trim()
                      : ctrl.categoryDisplayName(tx.categoryId),
                  style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 6),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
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
                    if (tx.feeAmount.isPositive) ...[
                      const SizedBox(width: 10),
                      Text(
                        '含手续费 ${LedgerFormat.money(tx.feeAmount.amount)}',
                        style: TextStyle(
                          fontSize: 13,
                          color: lc.warning,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ],
                ),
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
                        label: const Text('编辑'),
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

        // Refund Quota Card (if applicable)
        if (_refundCtx != null) ...[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '退款进度与可退余额',
                    style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: _KeyVal(
                          label: '已退本金',
                          value: LedgerFormat.money(_refundCtx!.refundedPrincipal.amount),
                        ),
                      ),
                      Expanded(
                        child: _KeyVal(
                          label: '剩余可退本金',
                          value: LedgerFormat.money(_refundCtx!.remainingPrincipal.amount),
                          valueColor: lc.refund,
                        ),
                      ),
                      if (!_refundCtx!.remainingFee.isZero ||
                          !_refundCtx!.refundedFee.isZero)
                        Expanded(
                          child: _KeyVal(
                            label: '剩余可退手续费',
                            value: LedgerFormat.money(_refundCtx!.remainingFee.amount),
                            valueColor: lc.warning,
                          ),
                        ),
                    ],
                  ),
                  if (tx.relatedRefunds.isNotEmpty) ...[
                    const Divider(height: 24),
                    Text('退款记录（${tx.relatedRefunds.length}）',
                        style: const TextStyle(fontWeight: FontWeight.w600)),
                    for (final r in tx.relatedRefunds)
                      ListTile(
                        key: ValueKey('refund-${r.id}'),
                        contentPadding: EdgeInsets.zero,
                        title: Text('到账 ${LedgerFormat.money(r.received.amount)}'),
                        subtitle: Text([
                          r.occurredAt.substring(0, 16).replaceFirst('T', ' '),
                          ctrl.accountDisplayName(r.toAccountId),
                          if (!r.refundFee.isZero)
                            '含手续费 ${LedgerFormat.money(r.refundFee.amount)}',
                        ].join(' · ')),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: widget.onNavigateToTransaction == null
                            ? null
                            : () => widget.onNavigateToTransaction!(r.id),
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
                      style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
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
                        title: '资金收支 (cash)',
                        impact: tx.reportImpact.cash,
                        accent: cs.primary,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _ImpactBox(
                        title: '实际消费 (consumption)',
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

        // Metadata Card
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '记录元数据',
                  style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 10),
                _MetaRow('交易编号', tx.id),
                _MetaRow('记账日期', tx.businessDate),
                _MetaRow('发生时间', tx.occurredAt),
                _MetaRow('所属账本', '日常账本 (ledger_daily)'),
                if (tx.categoryId != null)
                  _MetaRow('分类', ctrl.categoryDisplayName(tx.categoryId)),
                if (tx.merchant != null && tx.merchant!.isNotEmpty)
                  _MetaRow('商家', tx.merchant!),
                if (tx.tags.isNotEmpty) _MetaRow('标签', tx.tags.join(' / ')),
                if (tx.note != null && tx.note!.isNotEmpty)
                  _MetaRow('备注', tx.note!),
                if (tx.originalId != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 96,
                          child: Text(
                            '关联原交易',
                            style: TextStyle(fontSize: 13, color: lc.textSecondary),
                          ),
                        ),
                        Expanded(
                          child: InkWell(
                            onTap: widget.onNavigateToTransaction != null
                                ? () => widget.onNavigateToTransaction!(tx.originalId!)
                                : null,
                            child: Text(
                              tx.originalId!,
                              style: TextStyle(
                                fontSize: 13,
                                color: cs.primary,
                                decoration: TextDecoration.underline,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                _MetaRow('数据版本', 'v${tx.version}'),
              ],
            ),
          ),
        ),
      ],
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
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('支出增量', style: TextStyle(fontSize: 12, color: lc.textSecondary)),
              MoneyText(
                impact.expenseDelta.amount,
                showPlus: impact.expenseDelta.isPositive,
                color: impact.expenseDelta.isNegative
                    ? lc.refund
                    : (impact.expenseDelta.isPositive ? lc.expense : lc.textSecondary),
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('收入增量', style: TextStyle(fontSize: 12, color: lc.textSecondary)),
              MoneyText(
                impact.incomeDelta.amount,
                showPlus: impact.incomeDelta.isPositive,
                color: impact.incomeDelta.isPositive ? lc.income : lc.textSecondary,
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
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
            width: 96,
            child: Text(label, style: TextStyle(fontSize: 13, color: lc.textSecondary)),
          ),
          Expanded(
            child: Text(value, style: const TextStyle(fontSize: 13.5)),
          ),
        ],
      ),
    );
  }
}
