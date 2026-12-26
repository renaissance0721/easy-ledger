import 'package:material_ui/material_ui.dart';
import '../models/ledger_models.dart';
import '../state/ledger_controller.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../widgets/ai_placeholder_widgets.dart';
import '../widgets/app_toast.dart';
import '../widgets/brand_icon.dart';
import '../widgets/due_sync_dialog.dart';
import '../widgets/ledger_manager_modal.dart';
import '../widgets/money_text.dart';
import '../widgets/state_views.dart';
import '../widgets/transaction_detail_pane.dart';
import '../widgets/transaction_tile.dart';
import 'sync_page.dart';
import 'transaction_form_page.dart';

class DashboardPage extends StatefulWidget {
  final VoidCallback onOpenNewTransaction;
  final VoidCallback onGoToWallets;
  final VoidCallback onGoToTransactions;
  final VoidCallback onGoToReports;
  final VoidCallback onGoToPending;
  final VoidCallback? onGoToSchedules;
  final ValueChanged<TemplateItem> onUseTemplate;

  const DashboardPage({
    super.key,
    required this.onOpenNewTransaction,
    required this.onGoToWallets,
    required this.onGoToTransactions,
    required this.onGoToReports,
    required this.onGoToPending,
    this.onGoToSchedules,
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
        title: Text(wide ? '首页概览' : '首页'),
        actions: [
          if (!wide) ...[
            const LedgerSwitcherButton(),
            const SizedBox(width: 4),
          ],
          if (ctrl.syncStatus.enabled) ...[
            _DashboardSyncPill(
              compact: !wide,
              syncing: ctrl.syncingNow,
              status: ctrl.syncStatus,
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const SyncPage()),
              ),
            ),
            SizedBox(width: wide ? 8 : 4),
          ],
          if (wide && !ctrl.syncStatus.enabled) ...[
            OfflineStatusPill(
              label: ctrl.storageBadgeLabel,
              isDemo: ctrl.storageMode != StorageMode.localFile,
            ),
            const SizedBox(width: 8),
          ],
          if (ctrl.showAiPreviewSlots) ...[
            AskAiContextButton(
              pageName: '首页',
              compact: !wide,
              contextSummary:
                  '${ctrl.activeLedgerLabel} · ${LedgerFormat.viewLabel(ctrl.view)} · ${ctrl.effectiveToday}',
            ),
            SizedBox(width: wide ? 8 : 2),
          ],
          IconButton(
            tooltip: '刷新数据',
            onPressed: ctrl.loading ? null : ctrl.refreshAll,
            icon: const Icon(Icons.refresh_rounded),
          ),
          SizedBox(width: wide ? 8 : 4),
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
                            pending: dash.pending,
                            allTime: dash.allTime,
                            onManageWallets: widget.onGoToWallets,
                            onOpenPending: widget.onGoToPending,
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
                      pending: dash.pending,
                      allTime: dash.allTime,
                      onManageWallets: widget.onGoToWallets,
                      onOpenPending: widget.onGoToPending,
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
                            upcoming: dash.upcoming,
                            lc: lc,
                            onNewTopup: () => _openTypedForm(context, 'merchant_topup'),
                            onNewExpense: () => _openTypedForm(context, 'expense'),
                            onNewIncome: () => _openTypedForm(context, 'income'),
                            onGoToSchedules: widget.onGoToSchedules,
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
                      upcoming: dash.upcoming,
                      lc: lc,
                      onNewTopup: () => _openTypedForm(context, 'merchant_topup'),
                      onNewExpense: () => _openTypedForm(context, 'expense'),
                      onNewIncome: () => _openTypedForm(context, 'income'),
                      onGoToSchedules: widget.onGoToSchedules,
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
      if (saved.undoOperationId != null) {
        AppToast.showUndoable(
          context,
          LedgerFormat.syncStateLabel(saved.syncState),
          undoFeedback: '已撤销上一步记账',
          onUndo: () => ctrl.undoOperation(saved.undoOperationId!),
        );
      } else {
        AppToast.show(context, LedgerFormat.syncStateLabel(saved.syncState));
      }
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
      subtitle: '先创建一个钱包账户即可开始记账，所有数据保存在本机。',
      primaryAction: FilledButton.icon(
        onPressed: onCreateWallet,
        icon: const Icon(Icons.add_rounded, size: 18),
        label: const Text('创建第一个钱包'),
      ),
      secondaryAction: OutlinedButton.icon(
        onPressed: onLoadDemo,
        icon: const Icon(Icons.science_outlined, size: 18),
        label: const Text('体验演示数据'),
      ),
    );
  }
}

class _AssetsCard extends StatelessWidget {
  final WalletListData wallets;
  final PendingSummary pending;
  final SummaryMetrics allTime;
  final VoidCallback onManageWallets;
  final VoidCallback onOpenPending;

  const _AssetsCard({
    required this.wallets,
    required this.pending,
    required this.allTime,
    required this.onManageWallets,
    required this.onOpenPending,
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
                            Expanded(
                              child: Text(
                                wallets.availableComplete
                                    ? '可提现余额'
                                    : '可提现余额(估)',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: cs.primary,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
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
                    if (wallets.pendingCount > 0 ||
                        !wallets.availableComplete) ...[
                      const SizedBox(height: 4),
                      Text(
                        '余额 ${LedgerFormat.money(wallets.balance.amount)} · 待扣 ${LedgerFormat.money(wallets.pendingAmount.amount)}${wallets.unpricedPendingCount > 0 ? ' + ${wallets.unpricedPendingCount}笔未折算' : ''}',
                        style: TextStyle(
                          fontSize: 10.5,
                          color: lc.textSecondary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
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
                                '不可提现余额',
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
            // Mini wallet pills (capped at 3; customizable when > 3 wallets)
            if (wallets.items.isNotEmpty) _buildWalletPills(context, cs, lc),
            const SizedBox(height: 12),
            // Separate stat containers for recorded days & effective transactions
            Row(
              children: [
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: lc.surfaceSubtle,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: lc.borderSubtle),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.calendar_today_rounded,
                            size: 16, color: cs.primary),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '累计记账',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: lc.textSecondary,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${allTime.recordedDays} 天',
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: lc.surfaceSubtle,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: lc.borderSubtle),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.receipt_long_rounded,
                            size: 16, color: cs.primary),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '有效交易',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: lc.textSecondary,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${allTime.transactionCount} 笔',
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w800,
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
            const SizedBox(height: 10),
            // Dedicated full-width row for 待扣款 (always on its own line)
            InkWell(
              key: const Key('dashboard_pending_bar'),
              onTap: onOpenPending,
              borderRadius: BorderRadius.circular(11),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: pending.pendingCount > 0
                      ? lc.warningContainer.withValues(alpha: 0.7)
                      : lc.surfaceSubtle,
                  borderRadius: BorderRadius.circular(11),
                  border: Border.all(
                    color: pending.pendingCount > 0
                        ? lc.warning.withValues(alpha: 0.35)
                        : lc.borderSubtle,
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.hourglass_top_rounded,
                      size: 16,
                      color: pending.pendingCount > 0
                          ? lc.warning
                          : lc.textSecondary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        pending.pendingCount > 0
                            ? '待扣款 ${pending.pendingCount} 笔 · 预计 ${LedgerFormat.money(pending.pendingAmount.amount)}${pending.unpricedPendingCount > 0 ? '（另有 ${pending.unpricedPendingCount} 笔未折算）' : ''}'
                            : '待扣款 · 暂无待确认实扣',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: pending.pendingCount > 0
                              ? lc.warning
                              : lc.textSecondary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 18,
                      color: pending.pendingCount > 0
                          ? lc.warning
                          : lc.textSecondary,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildWalletPills(
    BuildContext context,
    ColorScheme cs,
    LedgerColors lc,
  ) {
    final ctrl = LedgerScope.of(context);
    final byId = {for (final w in wallets.items) w.id: w};
    final pinned = [
      for (final id in ctrl.dashboardWalletIds)
        if (byId.containsKey(id)) byId[id]!,
    ].take(3).toList();
    final shown =
        pinned.isNotEmpty ? pinned : wallets.items.take(3).toList();
    final hasMore = wallets.items.length > 3;
    final hiddenCount = wallets.items.length - shown.length;

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final w in shown)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: lc.surfaceSubtle,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: lc.borderSubtle),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                BrandIcon(
                  iconKey: w.icon,
                  fallbackType: w.type,
                  size: 15,
                  color: w.color != null
                      ? LedgerIcons.parseColor(w.color)
                      : (w.prepaid ? lc.prepaid : cs.primary),
                ),
                const SizedBox(width: 6),
                Text(
                  w.name,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(width: 6),
                MoneyText(
                  w.singleForeignPocket != null
                      ? w.singleForeignPocket!.balance.amount
                      : w.balance.amount,
                  currency: w.singleForeignPocket?.currency ?? 'CNY',
                  digits: w.singleForeignPocket?.digits,
                  customSymbol: w.singleForeignPocket != null
                      ? LedgerFormat.currencySymbol(
                          w.singleForeignPocket!.currency,
                        ).trim()
                      : null,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: lc.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        if (hasMore && hiddenCount > 0)
          InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: onManageWallets,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: lc.surfaceSubtle,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: lc.borderSubtle),
              ),
              child: Text(
                '+$hiddenCount 个更多',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: lc.textSecondary,
                ),
              ),
            ),
          ),
        if (hasMore)
          InkWell(
            key: const Key('dashboard_customize_wallets_btn'),
            borderRadius: BorderRadius.circular(10),
            onTap: () => _openWalletDisplayPicker(context, ctrl, shown),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: cs.primary.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: cs.primary.withValues(alpha: 0.25)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.tune_rounded, size: 13.5, color: cs.primary),
                  const SizedBox(width: 4),
                  Text(
                    '自定义展示',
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
      ],
    );
  }

  Future<void> _openWalletDisplayPicker(
    BuildContext context,
    LedgerController ctrl,
    List<WalletItem> currentShown,
  ) async {
    final previous = List<String>.from(ctrl.dashboardWalletIds);
    final selected = <String>[
      for (final w in currentShown) w.id,
    ];
    final result = await showDialog<List<String>>(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            final lc = ctx.ledgerColors;
            final cs = Theme.of(ctx).colorScheme;
            return AlertDialog(
              title: Row(
                children: [
                  const Expanded(
                    child: Text(
                      '首页展示钱包',
                      style:
                          TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                    ),
                  ),
                  Text(
                    '${selected.length} / 3',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: cs.primary,
                    ),
                  ),
                ],
              ),
              content: SizedBox(
                width: 360,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 360),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '最多选择 3 个常用账户展示在首页资产总览中。',
                        style:
                            TextStyle(fontSize: 12.5, color: lc.textSecondary),
                      ),
                      const SizedBox(height: 10),
                      Flexible(
                        child: ListView.builder(
                          shrinkWrap: true,
                          itemCount: wallets.items.length,
                          itemBuilder: (_, i) {
                            final w = wallets.items[i];
                            final checked = selected.contains(w.id);
                            final disabled = !checked && selected.length >= 3;
                            return CheckboxListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              value: checked,
                              onChanged: disabled
                                  ? null
                                  : (v) {
                                      setDialogState(() {
                                        if (v == true) {
                                          if (selected.length < 3 &&
                                              !selected.contains(w.id)) {
                                            selected.add(w.id);
                                          }
                                        } else {
                                          selected.remove(w.id);
                                        }
                                      });
                                    },
                              secondary: Icon(
                                LedgerIcons.forWallet(w.icon, w.type),
                                size: 18,
                                color: w.prepaid ? lc.prepaid : cs.primary,
                              ),
                              title: Text(
                                w.name,
                                style: const TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              subtitle: Text(
                                '${w.prepaid ? '不可提现余额账户' : '可提现余额账户'} · ${LedgerFormat.money(w.balance.amount)}',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: lc.textSecondary,
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogCtx).pop(const <String>[]),
                  child: const Text('恢复默认'),
                ),
                TextButton(
                  onPressed: () => Navigator.of(dialogCtx).pop(),
                  child: const Text('取消'),
                ),
                FilledButton(
                  onPressed: selected.isEmpty
                      ? null
                      : () => Navigator.of(dialogCtx)
                          .pop(List<String>.from(selected)),
                  child: const Text('保存'),
                ),
              ],
            );
          },
        );
      },
    );
    if (result == null || !context.mounted) return;
    try {
      await ctrl.saveDashboardWalletIds(result);
      if (!context.mounted) return;
      AppToast.showUndoable(
        context,
        result.isEmpty ? '已恢复首页默认展示前 3 个钱包' : '已更新首页展示钱包',
        onUndo: () => ctrl.saveDashboardWalletIds(previous),
      );
    } catch (e) {
      if (!context.mounted) return;
      AppToast.show(context, LedgerFormat.friendlyError(e),
          tone: ToastTone.error);
    }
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
                const SizedBox(width: 8),
                Expanded(
                  child: _MetricBlock(
                    label: '总收入',
                    amount: m.income,
                    currency: m.currency,
                    color: lc.income,
                    sub: '日均 ${LedgerFormat.money(m.dailyAvgIncome ?? '0.00')}',
                  ),
                ),
                const SizedBox(width: 8),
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
            if (m.hasForeignCurrency) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    '原币统计',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: lc.textSecondary,
                    ),
                  ),
                  for (final c in m.byCurrency)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: lc.surfaceSubtle,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: lc.borderSubtle),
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
                              : cs.primary,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                ],
              ),
            ],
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
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: MoneyText(
            amount,
            currency: currency,
            shrinkDecimals: true,
            color: color,
            style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w800),
          ),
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
  final List<OccurrenceItem> upcoming;
  final LedgerColors lc;
  final VoidCallback onNewTopup;
  final VoidCallback onNewExpense;
  final VoidCallback onNewIncome;
  final VoidCallback? onGoToSchedules;

  const _UpcomingAndQuickCard({
    required this.upcoming,
    required this.lc,
    required this.onNewTopup,
    required this.onNewExpense,
    required this.onNewIncome,
    this.onGoToSchedules,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final overdue = upcoming.where((e) => e.isOverdue && e.isOpen).toList();
    final preview = upcoming.take(4).toList();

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
                        label: const Text('余额充值'),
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
        if (upcoming.isNotEmpty) ...[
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
                        '即将到期计划',
                        style: TextStyle(
                            fontSize: 15, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(width: 6),
                      TagBadge(
                        text: overdue.isNotEmpty
                            ? '${overdue.length} 漏期 / 共 ${upcoming.length}'
                            : '${upcoming.length} 项',
                        color: overdue.isNotEmpty ? lc.expense : cs.primary,
                        background: overdue.isNotEmpty
                            ? lc.expenseContainer
                            : cs.primary.withValues(alpha: 0.1),
                      ),
                      const Spacer(),
                      if (onGoToSchedules != null)
                        TextButton(
                          onPressed: onGoToSchedules,
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            visualDensity: VisualDensity.compact,
                          ),
                          child: const Text('日历'),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  for (int i = 0; i < preview.length; i++) ...[
                    if (i > 0) const Divider(height: 12),
                    InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: () async {
                        final occ = preview[i];
                        if (occ.isOpen) {
                          final res = await ExecuteOccurrenceModal.show(
                            context,
                            occurrence: occ,
                          );
                          if (res != null && context.mounted) {
                            final ctrl = LedgerScope.of(context);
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
                          }
                        } else {
                          onGoToSchedules?.call();
                        }
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    preview[i].name,
                                    style: const TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '${preview[i].scheduledDate} · ${preview[i].isOverdue ? '已漏期' : LedgerFormat.occurrenceStatusLabel(preview[i].status)}',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: preview[i].isOverdue
                                          ? lc.expense
                                          : lc.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (preview[i].displayMoney != null)
                              MoneyText(
                                preview[i].displayMoney!.amount,
                                currency: preview[i].displayMoney!.currency,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: preview[i].draftType == 'income'
                                      ? lc.income
                                      : lc.expense,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                  if (overdue.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.tonalIcon(
                        onPressed: () =>
                            DueSyncDialog.show(context, items: overdue),
                        icon: const Icon(Icons.event_repeat_rounded, size: 17),
                        label: Text('立即处理 ${overdue.length} 项漏期'),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _DashboardSyncPill extends StatelessWidget {
  final bool compact;
  final bool syncing;
  final SyncStatusData status;
  final VoidCallback onTap;

  const _DashboardSyncPill({
    required this.compact,
    required this.syncing,
    required this.status,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final lc = context.ledgerColors;
    final cs = Theme.of(context).colorScheme;
    final hasConflict = status.conflictCount > 0;
    final isPaused = status.pausedAfterRestore;

    final Color bg;
    final Color fg;
    final IconData icon;
    final String label;

    if (syncing) {
      bg = cs.primaryContainer;
      fg = cs.primary;
      icon = Icons.sync_rounded;
      label = '同步中';
    } else if (hasConflict) {
      bg = lc.warningContainer;
      fg = lc.warning;
      icon = Icons.warning_amber_rounded;
      label = compact ? '${status.conflictCount}' : '${status.conflictCount} 项冲突';
    } else if (isPaused) {
      bg = lc.warningContainer;
      fg = lc.warning;
      icon = Icons.pause_circle_outline_rounded;
      label = compact ? '暂停' : '同步暂停';
    } else if (status.pendingCount > 0) {
      bg = cs.primaryContainer;
      fg = cs.primary;
      icon = Icons.cloud_upload_outlined;
      label = compact ? '${status.pendingCount}' : '待同步 ${status.pendingCount}';
    } else {
      bg = cs.primaryContainer;
      fg = cs.primary;
      icon = Icons.cloud_done_outlined;
      label = '已同步';
    }

    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: onTap,
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 8 : 11,
          vertical: 5,
        ),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: fg),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: fg,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
