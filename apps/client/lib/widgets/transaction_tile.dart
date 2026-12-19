import 'package:material_ui/material_ui.dart';
import '../models/ledger_models.dart';
import '../state/ledger_controller.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import 'money_text.dart';
import 'state_views.dart';

class TransactionTile extends StatelessWidget {
  final TransactionRecord tx;
  final String view;
  final bool selected;
  final VoidCallback onTap;

  const TransactionTile({
    super.key,
    required this.tx,
    required this.view,
    required this.onTap,
    this.selected = false,
  });

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final cs = Theme.of(context).colorScheme;
    final lc = context.ledgerColors;

    final cat = ctrl.categoryById(tx.categoryId);
    final iconData = _iconForTx(tx, cat);
    final accent = _accentForTx(tx, cat, lc);

    final title = (tx.title != null && tx.title!.trim().isNotEmpty)
        ? tx.title!.trim()
        : (cat?.name ?? LedgerFormat.txTypeLabel(tx.type));

    final flowSummary = _flowSummary(tx, ctrl);
    final impact = tx.reportImpact.forView(view);
    final displayAmount = _primaryDisplayAmount(tx, impact, lc);

    return Material(
      color: selected
          ? cs.primary.withValues(alpha: 0.08)
          : Colors.transparent,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: selected
                ? Border.all(color: cs.primary.withValues(alpha: 0.4))
                : null,
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(iconData, color: accent, size: 20),
              ),
              const SizedBox(width: 12),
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
                          title,
                          style: const TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w600,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        TagBadge(
                          text: LedgerFormat.txTypeLabel(tx.type),
                          color: accent,
                        ),
                        if (tx.isDeleted)
                          TagBadge(
                            text: '已删除',
                            color: lc.expense,
                            background: lc.expenseContainer,
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    if (tx.deletedAt != null)
                      Text(
                        '删除于 ${DateTime.parse(tx.deletedAt!).toLocal().toString().substring(0, 16)}',
                        style: TextStyle(fontSize: 12, color: lc.textSecondary),
                      ),
                    Text(
                      [
                        LedgerFormat.shortTime(tx.occurredAt),
                        flowSummary,
                        if (tx.merchant != null && tx.merchant!.isNotEmpty)
                          tx.merchant!,
                        if (tx.feeAmount.isPositive)
                          '手续费 ${LedgerFormat.money(tx.feeAmount.amount)}',
                      ].where((s) => s.isNotEmpty).join(' · '),
                      style: TextStyle(fontSize: 12, color: lc.textSecondary),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  MoneyText(
                    displayAmount.amount,
                    currency: tx.principal.currency,
                    showPlus: displayAmount.showPlus,
                    color: displayAmount.color,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    displayAmount.caption,
                    style: TextStyle(fontSize: 11, color: lc.textSecondary),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  IconData _iconForTx(TransactionRecord tx, CategoryNode? cat) {
    if (tx.type == 'refund') return Icons.replay_rounded;
    if (tx.type == 'transfer') return Icons.swap_horiz_rounded;
    if (tx.type == 'adjustment') return Icons.tune_rounded;
    if (tx.type == 'merchant_topup') return Icons.add_card_rounded;
    if (cat != null) {
      return LedgerIcons.forCategory(cat.icon, cat.id, cat.kind);
    }
    return Icons.receipt_rounded;
  }

  Color _accentForTx(TransactionRecord tx, CategoryNode? cat, LedgerColors lc) {
    return switch (tx.type) {
      'income' => lc.income,
      'refund' => lc.refund,
      'merchant_topup' || 'prepaid_purchase' => lc.prepaid,
      'transfer' => const Color(0xFF0284C7),
      'adjustment' => lc.warning,
      _ => cat?.color != null
          ? LedgerIcons.parseColor(cat!.color)
          : LedgerIcons.defaultCategoryColor(cat?.id ?? '', 'expense'),
    };
  }

  String _flowSummary(TransactionRecord tx, LedgerController ctrl) {
    if (tx.type == 'transfer' || tx.type == 'merchant_topup') {
      return '${ctrl.accountDisplayName(tx.fromAccountId)} → ${ctrl.accountDisplayName(tx.toAccountId)}';
    }
    if (tx.type == 'income') {
      return '入账 ${ctrl.accountDisplayName(tx.toAccountId)}';
    }
    if (tx.type == 'refund') {
      return '退回 ${ctrl.accountDisplayName(tx.toAccountId)}';
    }
    if (tx.type == 'adjustment') {
      return ctrl.accountDisplayName(tx.accountId);
    }
    return ctrl.accountDisplayName(tx.fromAccountId);
  }

  ({String amount, bool showPlus, Color color, String caption})
      _primaryDisplayAmount(
    TransactionRecord tx,
    ViewImpact impact,
    LedgerColors lc,
  ) {
    if (tx.type == 'adjustment') {
      final delta = tx.accountChanges.isNotEmpty
          ? tx.accountChanges.first.delta
          : tx.principal;
      return (
        amount: delta.amount,
        showPlus: true,
        color: lc.warning,
        caption: '不计入收支',
      );
    }
    if (tx.type == 'refund') {
      final received = tx.accountChanges
              .where((c) => c.delta.isPositive)
              .map((c) => c.delta.amount)
              .firstOrNull ??
          tx.principal.amount;
      final viewNote = impact.expenseDelta.isZero
          ? '${LedgerFormat.viewLabel(view)} 0'
          : '${LedgerFormat.viewLabel(view)} ${LedgerFormat.money(impact.expenseDelta.amount)}';
      return (
        amount: received,
        showPlus: true,
        color: lc.refund,
        caption: viewNote,
      );
    }
    if (tx.type == 'income') {
      return (
        amount: tx.principal.amount,
        showPlus: true,
        color: lc.income,
        caption: '收入',
      );
    }
    if (tx.type == 'transfer') {
      final paid = tx.accountChanges
              .where((c) => c.delta.isNegative)
              .map((c) => c.delta.amount)
              .firstOrNull ??
          '-${tx.principal.amount}';
      return (
        amount: paid,
        showPlus: false,
        color: const Color(0xFF0284C7),
        caption: tx.feeAmount.isPositive
            ? '仅计手续费 ${LedgerFormat.money(tx.feeAmount.amount)}'
            : '内部转账',
      );
    }
    if (tx.type == 'merchant_topup') {
      final paid = tx.accountChanges
              .where((c) => c.delta.isNegative)
              .map((c) => c.delta.amount)
              .firstOrNull ??
          '-${tx.principal.amount}';
      final cap = view == 'cash'
          ? '资金支出 ${LedgerFormat.money(impact.expenseDelta.amount)}'
          : '消费仅计费 ${LedgerFormat.money(impact.expenseDelta.amount)}';
      return (
        amount: paid,
        showPlus: false,
        color: lc.prepaid,
        caption: cap,
      );
    }
    if (tx.type == 'prepaid_purchase') {
      final cap = view == 'cash' ? '资金视图 0（已预付）' : '实际消费';
      return (
        amount: '-${tx.principal.amount}',
        showPlus: false,
        color: view == 'cash' ? lc.textSecondary : lc.prepaid,
        caption: cap,
      );
    }
    return (
      amount: '-${tx.principal.amount}',
      showPlus: false,
      color: lc.expense,
      caption: LedgerFormat.viewLabel(view),
    );
  }
}
