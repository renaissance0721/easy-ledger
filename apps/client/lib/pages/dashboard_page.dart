import 'package:material_ui/material_ui.dart';
import '../models/ledger_models.dart';
import '../state/ledger_controller.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../widgets/ai_placeholder_widgets.dart';
import '../widgets/money_text.dart';
import '../widgets/state_views.dart';
import '../widgets/transaction_detail_pane.dart';
import '../widgets/transaction_tile.dart';
import 'transaction_form_page.dart';

class DashboardPage extends StatefulWidget {
  final VoidCallback onOpenNewTransaction;
  final VoidCallback onGoToWallets;
  final VoidCallback onGoToTransactions;
  final VoidCallback onGoToReports;
  final ValueChanged<TemplateItem> onUseTemplate;

  const DashboardPage({
    super.key,
    required this.onOpenNewTransaction,
    required this.onGoToWallets,
    required this.onGoToTransactions,
    required this.onGoToReports,
    required this.onUseTemplate,
  });

  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage> {
  String _selectedPeriod = 'month'; // day | week | month | year

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final lc = context.ledgerColors;
    final cs = Theme.of(context).colorScheme;
    final wide = MediaQuery.sizeOf(context).width >= 960;

    if (ctrl.initializing && ctrl.dashboard == null) {
      return const LoadingStateView();
    }
    if (ctrl.lastError != null && ctrl.dashboard == null) {
      return ErrorStateCard(error: ctrl.lastError!, onRetry: ctrl.refreshAll);
    }

    final dash = ctrl.dashboard;
    if (dash == null) return const LoadingStateView();

    final isCompletelyEmpty =
        dash.wallets.items.isEmpty && dash.allTime.transactionCount == 0;

    return Scaffold(
      appBar: AppBar(
        title: const Text('首页概览'),
        actions: [
          if (wide) ...[
            OfflineStatusPill(
              label: ctrl.storageBadgeLabel,
              isDemo: ctrl.storageMode != StorageMode.localFile,
            ),
            const SizedBox(width: 10),
          ],
          ViewModeSwitcher(
            view: ctrl.view,
            compact: !wide,
            onChanged: ctrl.setView,
          ),
          const SizedBox(width: 8),
          if (ctrl.showAiPreviewSlots) ...[
            AskAiContextButton(
              pageName: '首页',
              contextSummary:
                  '日常账本 · ${LedgerFormat.viewLabel(ctrl.view)} · ${ctrl.effectiveToday}',
            ),
            const SizedBox(width: 8),
          ],
          IconButton(
            tooltip: '刷新数据',
            onPressed: ctrl.loading ? null : ctrl.refreshAll,
            icon: const Icon(Icons.refresh_rounded),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: isCompletelyEmpty
          ? _EmptyLedgerOnboarding(
              onCreateWallet: widget.onGoToWallets,
              onLoadDemo: () => ctrl.switchToDemo(
                seeded: true,
                today: '2026-12-19',
              ),
            )
          : RefreshIndicator(
              onRefresh: ctrl.refreshAll,
              child: ListView(
                padding: EdgeInsets.symmetric(
                  horizontal: wide ? 24 : 16,
                  vertical: 16,
                ),
                children: [
                  // Top row: Assets card + Period Summary card
                  if (wide)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          flex: 5,
                          child: _AssetsCard(
                            wallets: dash.wallets,
                            allTime: dash.allTime,
                            onManageWallets: widget.onGoToWallets,
                          ),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          flex: 6,
                          child: _PeriodSummaryCard(
                            dash: dash,
                            selectedPeriod: _selectedPeriod,
                            view: ctrl.view,
                            onPeriodChanged: (p) =>
                                setState(() => _selectedPeriod = p),
                            onGoToReports: widget.onGoToReports,
                          ),
                        ),
                      ],
                    )
                  else ...[
                    _AssetsCard(
                      wallets: dash.wallets,
                      allTime: dash.allTime,
                      onManageWallets: widget.onGoToWallets,
                    ),
                    const SizedBox(height: 14),
                    _PeriodSummaryCard(
                      dash: dash,
                      selectedPeriod: _selectedPeriod,
                      view: ctrl.view,
                      onPeriodChanged: (p) =>
                          setState(() => _selectedPeriod = p),
                      onGoToReports: widget.onGoToReports,
                    ),
                  ],

                  const SizedBox(height: 16),

                  // Quick templates strip (if any templates exist)
                  if (ctrl.templates.isNotEmpty) ...[
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(Icons.bolt_rounded,
                                    size: 18, color: cs.primary),
                                const SizedBox(width: 6),
                                const Text(
                                  '常用快捷模板',
                                  style: TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w700),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                for (final t in ctrl.templates.take(6))
                                  ActionChip(
                                    avatar: const Icon(
                                        Icons.bookmark_outline_rounded,
                                        size: 16),
                                    label: Text(t.name),
                                    onPressed: () => widget.onUseTemplate(t),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],

                  // Bottom row: Recent Transactions + Upcoming / Quick Actions
                  if (wide)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          flex: 7,
                          child: _RecentTransactionsCard(
                            recent: dash.recent,
                            view: ctrl.view,
                            onSeeAll: widget.onGoToTransactions,
                            onNewTransaction: widget.onOpenNewTransaction,
                          ),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          flex: 4,
                          child: _UpcomingAndQuickCard(
                            upcomingCount: dash.upcoming.length,
                            lc: lc,
                            onNewTopup: () => _openTypedForm(context, 'merchant_topup'),
                            onNewExpense: () => _openTypedForm(context, 'expense'),
                            onNewIncome: () => _openTypedForm(context, 'income'),
                          ),
                        ),
                      ],
                    )
                  else ...[
                    _RecentTransactionsCard(
                      recent: dash.recent,
                      view: ctrl.view,
                      onSeeAll: widget.onGoToTransactions,
                      onNewTransaction: widget.onOpenNewTransaction,
                    ),
                    const SizedBox(height: 14),
                    _UpcomingAndQuickCard(
                      upcomingCount: dash.upcoming.length,
                      lc: lc,
                      onNewTopup: () => _openTypedForm(context, 'merchant_topup'),
                      onNewExpense: () => _openTypedForm(context, 'expense'),
                      onNewIncome: () => _openTypedForm(context, 'income'),
                    ),
                  ],
                  const SizedBox(height: 24),
                ],
              ),
            ),
    );
  }

  Future<void> _openTypedForm(BuildContext context, String type) async {
    final ctrl = LedgerScope.of(context);
    final saved = await Navigator.of(context).push<TransactionRecord>(
      MaterialPageRoute(
        builder: (_) => TransactionFormPage(initialType: type),
      ),
    );
    if (saved != null && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(LedgerFormat.syncStateLabel(saved.syncState)),
          action: saved.undoOperationId != null
              ? SnackBarAction(
                  label: '撤销',
                  onPressed: () => ctrl.undoOperation(saved.undoOperationId!),
                )
              : null,
        ),
      );
    }
  }
}

class _EmptyLedgerOnboarding extends StatelessWidget {
  final VoidCallback onCreateWallet;
  final VoidCallback onLoadDemo;

  const _EmptyLedgerOnboarding({
    required this.onCreateWallet,
    required this.onLoadDemo,
  });

  @override
  Widget build(BuildContext context) {
    return EmptyStateCard(
      icon: Icons.account_balance_wallet_rounded,
      title: '欢迎使用 Easy Ledger',
      subtitle:
          '当前为空账本，所有记账均在本机 SQLite 离线完成。\n你可以先创建银行卡或商家预付钱包，也可以载入官方三步验收样例（充值 → 消费 → 退款）快速体验双视图统计。',
      primaryAction: FilledButton.icon(
        onPressed: onCreateWallet,
        icon: const Icon(Icons.add_rounded, size: 18),
        label: const Text('创建第一个钱包'),
      ),
      secondaryAction: OutlinedButton.icon(
        onPressed: onLoadDemo,
        icon: const Icon(Icons.science_outlined, size: 18),
        label: const Text('载入验收样例'),
      ),
    );
  }
}

class _AssetsCard extends StatelessWidget {
  final WalletListData wallets;
  final SummaryMetrics allTime;
  final VoidCallback onManageWallets;

  const _AssetsCard({
    required this.wallets,
    required this.allTime,
    required this.onManageWallets,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final lc = context.ledgerColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  '资产总览',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: lc.textSecondary,
                  ),
                ),
                const Spacer(),
                TextButton.icon(
                  onPressed: onManageWallets,
                  icon: const Icon(Icons.arrow_forward_rounded, size: 16),
                  label: const Text('管理钱包'),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            // Split Available vs Prepaid clearly per architecture spec
            Row(
              children: [
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: cs.primary.withValues(alpha: isDark ? 0.16 : 0.08),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.account_balance_rounded,
                                size: 15, color: cs.primary),
                            const SizedBox(width: 5),
                            Text(
                              '可用资金',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: cs.primary,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        MoneyText(
                          wallets.available.amount,
                          currency: wallets.available.currency,
                          shrinkDecimals: true,
                          style: const TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: lc.prepaidContainer.withValues(alpha: isDark ? 0.55 : 0.75),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.storefront_rounded,
                                size: 15, color: lc.prepaid),
                            const SizedBox(width: 5),
                            Expanded(
                              child: Text(
                                '预付余额（不可提现）',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: lc.prepaid,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        MoneyText(
                          wallets.prepaid.amount,
                          currency: wallets.prepaid.currency,
                          shrinkDecimals: true,
                          color: lc.prepaid,
                          style: const TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            // Mini wallet pills
            if (wallets.items.isNotEmpty)
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final w in wallets.items.take(4))
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: lc.surfaceSubtle,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: lc.borderSubtle),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            LedgerIcons.forWallet(w.icon, w.type),
                            size: 14,
                            color: w.prepaid ? lc.prepaid : cs.primary,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            w.name,
                            style: const TextStyle(
                                fontSize: 12, fontWeight: FontWeight.w600),
                          ),
                          const SizedBox(width: 6),
                          MoneyText(
                            w.balance.amount,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: lc.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            const Divider(height: 24),
            Row(
              children: [
                Icon(Icons.calendar_today_rounded,
                    size: 15, color: lc.textSecondary),
                const SizedBox(width: 6),
                Text(
                  '累计记账 ${allTime.recordedDays} 天 · 共 ${allTime.transactionCount} 笔有效交易',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: lc.textSecondary,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _PeriodSummaryCard extends StatelessWidget {
  final DashboardData dash;
  final String selectedPeriod;
  final String view;
  final ValueChanged<String> onPeriodChanged;
  final VoidCallback onGoToReports;

  const _PeriodSummaryCard({
    required this.dash,
    required this.selectedPeriod,
    required this.view,
    required this.onPeriodChanged,
    required this.onGoToReports,
  });

  SummaryMetrics get _current => switch (selectedPeriod) {
        'day' => dash.day,
        'week' => dash.week,
        'year' => dash.year,
        _ => dash.month,
      };

  @override
  Widget build(BuildContext context) {
    final lc = context.ledgerColors;
    final cs = Theme.of(context).colorScheme;
    final m = _current;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  '收支概览 · ${LedgerFormat.viewLabel(view)}',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: lc.textSecondary,
                  ),
                ),
                const Spacer(),
                TextButton.icon(
                  onPressed: onGoToReports,
                  icon: const Icon(Icons.bar_chart_rounded, size: 16),
                  label: const Text('详细统计'),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<String>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: 'day', label: Text('今日')),
                  ButtonSegment(value: 'week', label: Text('本周')),
                  ButtonSegment(value: 'month', label: Text('本月')),
                  ButtonSegment(value: 'year', label: Text('本年')),
                ],
                selected: {selectedPeriod},
                onSelectionChanged: (s) => onPeriodChanged(s.first),
                style: ButtonStyle(
                  visualDensity: VisualDensity.compact,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: _MetricBlock(
                    label: '净支出',
                    amount: m.expense,
                    currency: m.currency,
                    color: lc.expense,
                    sub: '日均 ${LedgerFormat.money(m.dailyAvgExpense ?? '0.00')}',
                  ),
                ),
                Expanded(
                  child: _MetricBlock(
                    label: '总收入',
                    amount: m.income,
                    currency: m.currency,
                    color: lc.income,
                    sub: '日均 ${LedgerFormat.money(m.dailyAvgIncome ?? '0.00')}',
                  ),
                ),
                Expanded(
                  child: _MetricBlock(
                    label: '期间结余',
                    amount: m.net,
                    currency: m.currency,
                    color: m.net.startsWith('-') ? lc.expense : cs.primary,
                    sub: '已过 ${m.elapsedDays ?? 0} 天 · ${m.transactionCount} 笔',
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              view == 'cash'
                  ? '当前为资金收支视图：商家充值按实际扣款计入支出，使用已预付余额消费不重复计费。'
                  : '当前为实际消费视图：商家充值仅计手续费，使用商家余额购买服务时计入服务消费。',
              style: TextStyle(fontSize: 12, color: lc.textSecondary),
            ),
          ],
        ),
      ),
    );
  }
}

class _MetricBlock extends StatelessWidget {
  final String label;
  final String amount;
  final String currency;
  final Color color;
  final String sub;

  const _MetricBlock({
    required this.label,
    required this.amount,
    required this.currency,
    required this.color,
    required this.sub,
  });

  @override
  Widget build(BuildContext context) {
    final lc = context.ledgerColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(fontSize: 12, color: lc.textSecondary)),
        const SizedBox(height: 4),
        MoneyText(
          amount,
          currency: currency,
          shrinkDecimals: true,
          color: color,
          style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 4),
        Text(
          sub,
          style: TextStyle(fontSize: 11.5, color: lc.textSecondary),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ],
    );
  }
}

class _RecentTransactionsCard extends StatelessWidget {
  final List<TransactionRecord> recent;
  final String view;
  final VoidCallback onSeeAll;
  final VoidCallback onNewTransaction;

  const _RecentTransactionsCard({
    required this.recent,
    required this.view,
    required this.onSeeAll,
    required this.onNewTransaction,
  });

  @override
  Widget build(BuildContext context) {
    final lc = context.ledgerColors;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Text(
                  '近期交易',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
                const Spacer(),
                TextButton(
                  onPressed: onSeeAll,
                  child: const Text('查看全部明细'),
                ),
              ],
            ),
            const SizedBox(height: 6),
            if (recent.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 28),
                child: Center(
                  child: Column(
                    children: [
                      Text(
                        '暂无近期交易记录',
                        style: TextStyle(color: lc.textSecondary),
                      ),
                      const SizedBox(height: 12),
                      FilledButton.tonalIcon(
                        onPressed: onNewTransaction,
                        icon: const Icon(Icons.add_rounded, size: 18),
                        label: const Text('记第一笔账'),
                      ),
                    ],
                  ),
                ),
              )
            else
              for (int i = 0; i < recent.length; i++) ...[
                if (i > 0) const Divider(),
                TransactionTile(
                  tx: recent[i],
                  view: view,
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) =>
                            TransactionDetailPage(transactionId: recent[i].id),
                      ),
                    );
                  },
                ),
              ],
          ],
        ),
      ),
    );
  }
}

class _UpcomingAndQuickCard extends StatelessWidget {
  final int upcomingCount;
  final LedgerColors lc;
  final VoidCallback onNewTopup;
  final VoidCallback onNewExpense;
  final VoidCallback onNewIncome;

  const _UpcomingAndQuickCard({
    required this.upcomingCount,
    required this.lc,
    required this.onNewTopup,
    required this.onNewExpense,
    required this.onNewIncome,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '快捷记账入口',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: onNewExpense,
                    icon: const Icon(Icons.remove_circle_outline, size: 18),
                    label: const Text('记录支出 / 预付消费'),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: onNewTopup,
                        icon: const Icon(Icons.add_card_rounded, size: 17),
                        label: const Text('商家充值'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: onNewIncome,
                        icon: const Icon(Icons.add_circle_outline, size: 17),
                        label: const Text('记收入'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Text(
                      '近期计划与订阅',
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                    ),
                    const Spacer(),
                    TagBadge(
                      text: '$upcomingCount 项',
                      color: lc.textSecondary,
                      background: lc.surfaceSubtle,
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  '当前暂无待执行计划。定时记账与订阅续费提醒将在第三阶段启用，待确认计划不会提前计入余额与收支。',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: lc.textSecondary,
                    height: 1.5,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
