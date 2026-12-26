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
  final bool selectionMode;
  final bool checked;
  final bool dateOnlySubtitle;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  const TransactionTile({
    super.key,
    required this.tx,
    required this.view,
    required this.onTap,
    this.selected = false,
    this.selectionMode = false,
    this.checked = false,
    this.dateOnlySubtitle = false,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final cs = Theme.of(context).colorScheme;
    final lc = context.ledgerColors;

    final cat = ctrl.categoryById(tx.categoryId);
    final iconData = _iconForTx(tx, cat);
    final accent = _accentForTx(tx, cat, lc);

    // Unified displayTitle from backend (trimmed note -> category name -> type).
    final title = tx.displayTitle;
    final catPath = ctrl.categoryPath(tx.categoryId);
    final flowSummary = _flowSummary(tx, ctrl);
    final impact = tx.reportImpact.forView(view);
    final displayAmount = _primaryDisplayAmount(tx, impact, lc);

    final subtitleParts = dateOnlySubtitle
        ? <String>[
            LedgerFormat.shortDateTime(tx.occurredAt),
          ]
        : <String>[
            if (catPath.isNotEmpty && catPath != title) catPath,
            flowSummary,
            LedgerFormat.shortTime(tx.occurredAt),
            if (tx.originalMoney != null && tx.originalMoney!.currency != 'CNY')
              LedgerFormat.originalMoney(
                tx.originalMoney!,
                info: ctrl.currencyByCode(tx.originalMoney!.currency),
              ),
            if (tx.feeAmount.isPositive)
              '手续费 ${LedgerFormat.money(tx.feeAmount.amount)}',
          ];

    final highlighted = selectionMode ? checked : selected;
    final isCrossLinkedInView =
        ctrl.activeLedgerId != null && ctrl.activeLedgerId != tx.ledgerId;

    return Material(
      color:
          highlighted ? cs.primary.withValues(alpha: 0.08) : Colors.transparent,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: highlighted
                ? Border.all(color: cs.primary.withValues(alpha: 0.4))
                : null,
          ),
          child: Row(
            children: [
              if (selectionMode) ...[
                Checkbox(
                  value: checked,
                  onChanged: (_) => onTap(),
                  visualDensity: VisualDensity.compact,
                ),
                const SizedBox(width: 4),
              ],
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
                        if (tx.type != 'expense' && tx.type != 'income')
                          TagBadge(
                            text: LedgerFormat.txTypeLabel(tx.type),
                            color: accent,
                          ),
                        if (tx.isSettledFromPending)
                          TagBadge(
                            text: '待扣已结',
                            color: cs.primary,
                          ),
                        if (isCrossLinkedInView)
                          TagBadge(
                            text: '来自·${ctrl.ledgerName(tx.ledgerId)}',
                            color: const Color(0xFF2563EB),
                            background:
                                const Color(0xFF2563EB).withValues(alpha: 0.1),
                          )
                        else if (tx.linkedLedgerIds.isNotEmpty)
                          TagBadge(
                            text: tx.linkedLedgerIds.length == 1
                                ? '计入·${ctrl.ledgerName(tx.linkedLedgerIds.first)}'
                                : '关联 ${tx.linkedLedgerIds.length} 账本',
                            color: const Color(0xFF2563EB),
                            background:
                                const Color(0xFF2563EB).withValues(alpha: 0.1),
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
                    Text(
                      subtitleParts.where((s) => s.isNotEmpty).join(' · '),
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
      return LedgerIcons.forCategory(cat.icon, cat.id, cat.kind, name: cat.name);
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
    final chName = tx.paymentChannelId != null
        ? '${ctrl.paymentChannelName(tx.paymentChannelId)} · '
        : '';
    if (tx.type == 'transfer' || tx.type == 'merchant_topup') {
      final fromLabel = tx.fromAccountId == null
          ? '不关联账户'
          : ctrl.accountDisplayName(tx.fromAccountId);
      return '$chName$fromLabel → ${ctrl.accountDisplayName(tx.toAccountId)}';
    }
    if (tx.type == 'income') {
      return tx.toAccountId == null
          ? '$chName不关联账户'
          : '$chName入账 ${ctrl.accountDisplayName(tx.toAccountId)}';
    }
    if (tx.type == 'refund') {
      return tx.toAccountId == null
          ? '不关联账户'
          : '退回 ${ctrl.accountDisplayName(tx.toAccountId)}';
    }
    if (tx.type == 'adjustment') {
      return ctrl.accountDisplayName(tx.accountId);
    }
    return '$chName${ctrl.accountDisplayName(tx.fromAccountId)}';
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
