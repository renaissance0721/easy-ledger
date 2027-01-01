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
    final displayAmount = _primaryDisplayAmount(tx, impact, ctrl, lc);

    final feeSummary = tx.feeAmount.isPositive
        ? (tx.feeOriginalMoney != null &&
                tx.feeOriginalMoney!.currency != 'CNY'
            ? '手续费 ${LedgerFormat.money(tx.feeOriginalMoney!.amount, currency: tx.feeOriginalMoney!.currency, digits: ctrl.currencyByCode(tx.feeOriginalMoney!.currency)?.digits)}'
            : '手续费 ${LedgerFormat.money(tx.feeAmount.amount)}')
        : null;

    final subtitleParts = dateOnlySubtitle
        ? <String>[
            LedgerFormat.shortDateTime(tx.occurredAt),
            if (tx.isFxTransfer) flowSummary,
          ]
        : <String>[
            if (catPath.isNotEmpty && catPath != title) catPath,
            flowSummary,
            LedgerFormat.shortTime(tx.occurredAt),
            ?feeSummary,
          ];

    final highlighted = selectionMode ? checked : selected;
    final isCrossLinkedInView =
        ctrl.activeLedgerId != null && ctrl.activeLedgerId != tx.ledgerId;

    return Material(
      color:
          highlighted ? cs.primary.withValues(alpha: 0.08) : Colors.transparent,
      borderRadius: selectionMode ? BorderRadius.zero : BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        borderRadius:
            selectionMode ? BorderRadius.zero : BorderRadius.circular(12),
        child: Container(
          padding: EdgeInsets.symmetric(
            horizontal: selectionMode ? 12 : 14,
            vertical: 12,
          ),
          decoration: BoxDecoration(
            borderRadius:
                selectionMode ? BorderRadius.zero : BorderRadius.circular(12),
            border: (!selectionMode && highlighted)
                ? Border.all(color: cs.primary.withValues(alpha: 0.4))
                : null,
          ),
          child: Row(
            children: [
              if (selectionMode) ...[
                Checkbox(
                  value: checked,
                  onChanged: (_) => onTap(),
                  visualDensity: const VisualDensity(
                    horizontal: -4,
                    vertical: -4,
                  ),
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(5),
                  ),
                ),
                const SizedBox(width: 8),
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
                            text: tx.isSameWalletExchange
                                ? '换汇'
                                : LedgerFormat.txTypeLabel(tx.type),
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
                    currency: displayAmount.currency,
                    digits: displayAmount.digits,
                    customSymbol: displayAmount.currency == 'CNY'
                        ? null
                        : LedgerFormat.currencySymbol(displayAmount.currency)
                            .trim(),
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
                    style: TextStyle(
                      fontSize: 11,
                      color: displayAmount.captionColor ?? lc.textSecondary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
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
    if (tx.isSameWalletExchange) return Icons.currency_exchange_rounded;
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
    if (tx.isSameWalletExchange) {
      final fm = tx.fromMoney!;
      final tm = tx.toMoney!;
      final fStr = LedgerFormat.money(
        fm.amount,
        currency: fm.currency,
        digits: ctrl.currencyByCode(fm.currency)?.digits,
      );
      final tStr = LedgerFormat.money(
        tm.amount,
        currency: tm.currency,
        digits: ctrl.currencyByCode(tm.currency)?.digits,
      );
      return '${ctrl.accountDisplayName(tx.fromAccountId)} · $fStr → $tStr';
    }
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

  ({
    String amount,
    String currency,
    int? digits,
    bool showPlus,
    Color color,
    String caption,
    Color? captionColor,
  }) _primaryDisplayAmount(
    TransactionRecord tx,
    ViewImpact impact,
    LedgerController ctrl,
    LedgerColors lc,
  ) {
    final orig = tx.originalMoney;
    final hasForeignOrig = orig != null && orig.currency != 'CNY';
    final origDigits =
        hasForeignOrig ? ctrl.currencyByCode(orig.currency)?.digits : null;
    final cnyApproxPrefix = tx.fx?.source == 'actual' ? '' : '≈ ';

    if (tx.type == 'adjustment') {
      if (tx.pocketChanges.isNotEmpty) {
        final pch = tx.pocketChanges.first;
        return (
          amount: pch.delta.amount,
          currency: pch.currency,
          digits: ctrl.currencyByCode(pch.currency)?.digits,
          showPlus: true,
          color: lc.warning,
          caption: '不计入收支',
          captionColor: null,
        );
      }
      final delta = tx.accountChanges.isNotEmpty
          ? tx.accountChanges.first.delta
          : tx.principal;
      return (
        amount: delta.amount,
        currency: delta.currency,
        digits: null,
        showPlus: true,
        color: lc.warning,
        caption: '不计入收支',
        captionColor: null,
      );
    }
    if (tx.type == 'refund') {
      if (tx.isForeignDirectSettle && hasForeignOrig) {
        return (
          amount: orig.amount,
          currency: orig.currency,
          digits: origDigits,
          showPlus: true,
          color: lc.refund,
          caption: '$cnyApproxPrefix${LedgerFormat.money(tx.principal.amount)}',
          captionColor: null,
        );
      }
      final received = tx.accountChanges
              .where((c) => c.delta.isPositive)
              .map((c) => c.delta.amount)
              .firstOrNull ??
          tx.principal.amount;
      final viewNote = hasForeignOrig
          ? LedgerFormat.money(orig.amount,
              currency: orig.currency, digits: origDigits)
          : (impact.expenseDelta.isZero
              ? '${LedgerFormat.viewLabel(view)} 0'
              : '${LedgerFormat.viewLabel(view)} ${LedgerFormat.money(impact.expenseDelta.amount)}');
      return (
        amount: received,
        currency: 'CNY',
        digits: null,
        showPlus: true,
        color: lc.refund,
        caption: viewNote,
        captionColor: null,
      );
    }
    if (tx.type == 'income') {
      if (tx.isForeignDirectSettle && hasForeignOrig) {
        return (
          amount: orig.amount,
          currency: orig.currency,
          digits: origDigits,
          showPlus: true,
          color: lc.income,
          caption: '$cnyApproxPrefix${LedgerFormat.money(tx.principal.amount)}',
          captionColor: null,
        );
      }
      return (
        amount: tx.principal.amount,
        currency: 'CNY',
        digits: null,
        showPlus: true,
        color: lc.income,
        caption: hasForeignOrig
            ? LedgerFormat.money(orig.amount,
                currency: orig.currency, digits: origDigits)
            : '收入',
        captionColor: null,
      );
    }
    if (tx.type == 'transfer') {
      if (tx.isFxTransfer) {
        final fm = tx.fromMoney!;
        final tm = tx.toMoney!;
        final toStr = LedgerFormat.money(
          tm.amount,
          currency: tm.currency,
          digits: ctrl.currencyByCode(tm.currency)?.digits,
          showPlus: true,
        );
        return (
          amount: '-${fm.amount}',
          currency: fm.currency,
          digits: ctrl.currencyByCode(fm.currency)?.digits,
          showPlus: false,
          color: const Color(0xFF0284C7),
          caption: '→ $toStr',
          captionColor: lc.income,
        );
      }
      final paid = tx.accountChanges
              .where((c) => c.delta.isNegative)
              .map((c) => c.delta.amount)
              .firstOrNull ??
          '-${tx.principal.amount}';
      return (
        amount: paid,
        currency: 'CNY',
        digits: null,
        showPlus: false,
        color: const Color(0xFF0284C7),
        caption: tx.feeAmount.isPositive
            ? '仅计手续费 ${LedgerFormat.money(tx.feeAmount.amount)}'
            : '内部转账',
        captionColor: null,
      );
    }
    if (tx.type == 'merchant_topup') {
      if (tx.isForeignDirectSettle && hasForeignOrig) {
        return (
          amount: '-${orig.amount}',
          currency: orig.currency,
          digits: origDigits,
          showPlus: false,
          color: lc.prepaid,
          caption: '$cnyApproxPrefix${LedgerFormat.money(tx.principal.amount)}',
          captionColor: null,
        );
      }
      final paid = tx.accountChanges
              .where((c) => c.delta.isNegative)
              .map((c) => c.delta.amount)
              .firstOrNull ??
          '-${tx.principal.amount}';
      final cap = hasForeignOrig
          ? LedgerFormat.money(orig.amount,
              currency: orig.currency, digits: origDigits)
          : (view == 'cash'
              ? '资金支出 ${LedgerFormat.money(impact.expenseDelta.amount)}'
              : '消费仅计费 ${LedgerFormat.money(impact.expenseDelta.amount)}');
      return (
        amount: paid,
        currency: 'CNY',
        digits: null,
        showPlus: false,
        color: lc.prepaid,
        caption: cap,
        captionColor: null,
      );
    }
    if (tx.type == 'prepaid_purchase') {
      if (tx.isForeignDirectSettle && hasForeignOrig) {
        return (
          amount: '-${orig.amount}',
          currency: orig.currency,
          digits: origDigits,
          showPlus: false,
          color: view == 'cash' ? lc.textSecondary : lc.prepaid,
          caption: view == 'cash'
              ? '资金 0 · $cnyApproxPrefix${LedgerFormat.money(tx.principal.amount)}'
              : '$cnyApproxPrefix${LedgerFormat.money(tx.principal.amount)}',
          captionColor: null,
        );
      }
      final cap = hasForeignOrig
          ? LedgerFormat.money(orig.amount,
              currency: orig.currency, digits: origDigits)
          : (view == 'cash' ? '资金视图 0（已预付）' : '实际消费');
      return (
        amount: '-${tx.principal.amount}',
        currency: 'CNY',
        digits: null,
        showPlus: false,
        color: view == 'cash' ? lc.textSecondary : lc.prepaid,
        caption: cap,
        captionColor: null,
      );
    }
    // Ordinary expense
    if (tx.isForeignDirectSettle && hasForeignOrig) {
      return (
        amount: '-${orig.amount}',
        currency: orig.currency,
        digits: origDigits,
        showPlus: false,
        color: lc.expense,
        caption: '$cnyApproxPrefix${LedgerFormat.money(tx.principal.amount)}',
        captionColor: null,
      );
    }
    return (
      amount: '-${tx.principal.amount}',
      currency: 'CNY',
      digits: null,
      showPlus: false,
      color: lc.expense,
      caption: hasForeignOrig
          ? LedgerFormat.money(orig.amount,
              currency: orig.currency, digits: origDigits)
          : LedgerFormat.viewLabel(view),
      captionColor: null,
    );
  }
}
