import 'package:easy_ledger/easy_ledger.dart';
import 'package:material_ui/material_ui.dart';
import '../config/app_info.dart';
import '../models/ledger_models.dart';
import '../state/ledger_controller.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../widgets/ai_placeholder_widgets.dart';
import '../widgets/app_toast.dart';
import '../widgets/due_sync_dialog.dart';
import '../widgets/ledger_manager_modal.dart';
import '../widgets/state_views.dart';
import 'categories_page.dart';
import 'dashboard_page.dart';
import 'pending_page.dart';
import 'reports_page.dart';
import 'schedules_page.dart';
import 'settings_page.dart';
import 'templates_page.dart';
import 'transaction_form_page.dart';
import 'transactions_page.dart';
import 'trash_page.dart';
import 'wallets_page.dart';

enum AppRoute {
  dashboard,
  transactions,
  pending,
  schedules,
  reports,
  wallets,
  categories,
  templates,
  trash,
  aiAssistant,
  settings,
  more,
}

class AdaptiveShell extends StatefulWidget {
  final Future<void> Function() onSwitchToLocalFile;
  final AppRoute initialRoute;

  const AdaptiveShell({
    super.key,
    required this.onSwitchToLocalFile,
    this.initialRoute = AppRoute.dashboard,
  });

  @override
  State<AdaptiveShell> createState() => _AdaptiveShellState();
}

class _AdaptiveShellState extends State<AdaptiveShell>
    with WidgetsBindingObserver {
  late AppRoute _route;
  final Set<AppRoute> _mountedPrimaryTabs = <AppRoute>{};
  int _lastPrimaryIndex = 0;
  bool _initialDueSynced = false;
  bool _dueDialogShowing = false;
  bool _txBatchSelectionActive = false;
  VoidCallback? _exitTxBatchSelection;

  static bool _isPrimaryTab(AppRoute r) =>
      r == AppRoute.dashboard ||
      r == AppRoute.transactions ||
      r == AppRoute.reports;

  static int _primaryTabIndex(AppRoute r) => switch (r) {
        AppRoute.dashboard => 0,
        AppRoute.transactions => 1,
        AppRoute.reports => 2,
        _ => 0,
      };

  @override
  void initState() {
    super.initState();
    _route = widget.initialRoute;
    if (_isPrimaryTab(_route)) {
      _mountedPrimaryTabs.add(_route);
      _lastPrimaryIndex = _primaryTabIndex(_route);
    }
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _triggerDueSync());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted) return;
    final ctrl = LedgerScope.of(context);
    if (state == AppLifecycleState.resumed) {
      ctrl.setAppForeground(true);
      _triggerDueSync(force: true);
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      ctrl.setAppForeground(false);
    }
  }

  Future<void> _triggerDueSync({bool force = false}) async {
    if (!mounted) return;
    final ctrl = LedgerScope.of(context);
    if (!ctrl.isReady || ctrl.maintenanceBusy) return;
    if (!force && _initialDueSynced) return;
    _initialDueSynced = true;

    if (ctrl.isCloudSchedulerManaged) {
      // Never run local schedules.syncDue while the VPS cloud scheduler owns
      // due execution: only pull the authoritative cloud result.
      await ctrl.runBackgroundSync(ignoreCooldown: true);
      return;
    }
    if (ctrl.syncStatus.enabled && !ctrl.syncStatus.pausedAfterRestore) {
      // Local scheduler mode with multi-device sync: pull first so an
      // occurrence already posted by another device is visible before syncDue.
      await ctrl.runBackgroundSync(ignoreCooldown: true);
      if (!mounted || ctrl.isCloudSchedulerManaged) return;
    }

    final res = await ctrl.runDueSync();
    if (!mounted || res == null) return;
    if (res.postedCount > 0) {
      AppToast.show(context, '已自动入账 ${res.postedCount} 笔到期周期计划');
    }
    if (ctrl.hasUnseenDueItems && !_dueDialogShowing) {
      _dueDialogShowing = true;
      final items = List<OccurrenceItem>.from(ctrl.unseenDueItems);
      try {
        await DueSyncDialog.show(context, items: items);
      } finally {
        _dueDialogShowing = false;
        ctrl.markUnseenDueHandled(items);
      }
    }
  }

  Future<void> _openNewTransaction() async {
    final ctrl = LedgerScope.of(context);
    final result = await Navigator.of(context).push<Object>(
      MaterialPageRoute(builder: (_) => const TransactionFormPage()),
    );
    if (!mounted || result == null) return;
    if (result is PendingOrder) {
      AppToast.showUndoable(
        context,
        result.estimatedPaid != null
            ? '已保存待扣款（预计 ${LedgerFormat.money(result.estimatedPaid!.amount)}）'
            : '已保存未折算外币待扣款',
        undoFeedback: '已撤销该笔待扣款',
        onUndo: () => ctrl.cancelPending(
          id: result.id,
          expectedVersion: result.version,
        ),
      );
      return;
    }
    if (result is TransactionRecord) {
      if (result.undoOperationId != null) {
        AppToast.showUndoable(
          context,
          LedgerFormat.syncStateLabel(result.syncState),
          undoFeedback: '已撤销上一步记账',
          onUndo: () => ctrl.undoOperation(result.undoOperationId!),
        );
      } else {
        AppToast.show(context, LedgerFormat.syncStateLabel(result.syncState));
      }
    }
  }

  Future<void> _useTemplate(TemplateItem tpl) async {
    final ctrl = LedgerScope.of(context);
    try {
      final res = await ctrl.ledger.call('templates.instantiate', {
        'id': tpl.id,
        'occurredAt': EasyLedger.timestamp(),
      });
      final draft = Map<String, dynamic>.from(res['draft'] as Map);
      final needs =
          (res['needsInput'] as List? ?? []).map((e) => e.toString()).toList();
      if (!mounted) return;
      final saved = await Navigator.of(context).push<TransactionRecord>(
        MaterialPageRoute(
          builder: (_) => TransactionFormPage(
            initialDraft: draft,
            needsInputFields: needs,
          ),
        ),
      );
      if (saved != null && mounted) {
        if (saved.undoOperationId != null) {
          AppToast.showUndoable(
            context,
            '已通过模板“${tpl.name}”保存',
            undoFeedback: '已撤销上一步记账',
            onUndo: () => ctrl.undoOperation(saved.undoOperationId!),
          );
        } else {
          AppToast.show(context, '已通过模板“${tpl.name}”保存');
        }
      }
    } catch (e) {
      if (!mounted) return;
      AppToast.show(context, LedgerFormat.friendlyError(e),
          tone: ToastTone.error);
    }
  }

  void _pushMobilePage(AppRoute target) {
    final page = switch (target) {
      AppRoute.wallets => WalletsPage(
          onOpenPending: () => _pushMobilePage(AppRoute.pending),
        ),
      AppRoute.pending => const PendingPage(),
      AppRoute.schedules => const SchedulesPage(),
      AppRoute.categories => const CategoriesPage(),
      AppRoute.templates => const TemplatesPage(),
      AppRoute.trash => const TrashPage(),
      AppRoute.aiAssistant => const AiAssistantPlaceholderPage(),
      AppRoute.settings =>
        SettingsPage(onSwitchToLocalFile: widget.onSwitchToLocalFile),
      _ => null,
    };
    if (page == null) return;
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
  }

  Widget _buildBody({required bool isMobile}) {
    final isPrimary = _isPrimaryTab(_route);
    if (isPrimary) {
      _mountedPrimaryTabs.add(_route);
      _lastPrimaryIndex = _primaryTabIndex(_route);
    }

    final primaryStack = IndexedStack(
      index: _lastPrimaryIndex,
      children: [
        TickerMode(
          enabled: isPrimary && _lastPrimaryIndex == 0,
          child: _mountedPrimaryTabs.contains(AppRoute.dashboard)
              ? DashboardPage(
                  onOpenNewTransaction: _openNewTransaction,
                  onGoToWallets: () => isMobile
                      ? _pushMobilePage(AppRoute.wallets)
                      : setState(() => _route = AppRoute.wallets),
                  onGoToTransactions: () =>
                      setState(() => _route = AppRoute.transactions),
                  onGoToReports: () =>
                      setState(() => _route = AppRoute.reports),
                  onGoToPending: () => isMobile
                      ? _pushMobilePage(AppRoute.pending)
                      : setState(() => _route = AppRoute.pending),
                  onGoToSchedules: () => isMobile
                      ? _pushMobilePage(AppRoute.schedules)
                      : setState(() => _route = AppRoute.schedules),
                  onUseTemplate: _useTemplate,
                )
              : const SizedBox.shrink(),
        ),
        TickerMode(
          enabled: isPrimary && _lastPrimaryIndex == 1,
          child: _mountedPrimaryTabs.contains(AppRoute.transactions)
              ? TransactionsPage(
                  onOpenNewTransaction: _openNewTransaction,
                  onSelectionModeChanged: (active, exitFn) {
                    if (!mounted) return;
                    setState(() {
                      _txBatchSelectionActive = active;
                      _exitTxBatchSelection = active ? exitFn : null;
                    });
                  },
                )
              : const SizedBox.shrink(),
        ),
        TickerMode(
          enabled: isPrimary && _lastPrimaryIndex == 2,
          child: _mountedPrimaryTabs.contains(AppRoute.reports)
              ? const ReportsPage()
              : const SizedBox.shrink(),
        ),
      ],
    );

    return Stack(
      fit: StackFit.expand,
      children: [
        TickerMode(
          enabled: isPrimary,
          child: Offstage(
            offstage: !isPrimary,
            child: primaryStack,
          ),
        ),
        if (!isPrimary) _buildSecondaryBody(isMobile: isMobile),
      ],
    );
  }

  Widget _buildSecondaryBody({required bool isMobile}) {
    return switch (_route) {
      AppRoute.pending => const PendingPage(),
      AppRoute.schedules => const SchedulesPage(),
      AppRoute.wallets => WalletsPage(
          onOpenPending: () => isMobile
              ? _pushMobilePage(AppRoute.pending)
              : setState(() => _route = AppRoute.pending),
        ),
      AppRoute.categories => const CategoriesPage(),
      AppRoute.templates => const TemplatesPage(),
      AppRoute.trash => const TrashPage(),
      AppRoute.aiAssistant => const AiAssistantPlaceholderPage(),
      AppRoute.settings =>
        SettingsPage(onSwitchToLocalFile: widget.onSwitchToLocalFile),
      AppRoute.more => _MobileMorePage(onOpenRoute: _pushMobilePage),
      _ => const SizedBox.shrink(),
    };
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final width = MediaQuery.sizeOf(context).width;
    final isDesktop = width >= 900;
    final isTablet = width >= 680 && width < 900;

    // If user hides AI preview while viewing AI placeholder, redirect safely.
    if (_route == AppRoute.aiAssistant && !ctrl.showAiPreviewSlots) {
      _route = AppRoute.dashboard;
    }
    if ((isDesktop || isTablet) && _route == AppRoute.more) {
      _route = AppRoute.dashboard;
    }

    if (isDesktop) {
      return Scaffold(
        body: Row(
          children: [
            _DesktopSidebar(
              current: _route,
              showAiSlot: ctrl.showAiPreviewSlots,
              pendingCount: ctrl.pendingSummary.pendingCount,
              onSelect: (r) => setState(() => _route = r),
              onNewTransaction: _openNewTransaction,
            ),
            Expanded(child: _buildBody(isMobile: false)),
          ],
        ),
      );
    }

    if (isTablet) {
      final railRoutes = [
        AppRoute.dashboard,
        AppRoute.transactions,
        AppRoute.pending,
        AppRoute.schedules,
        AppRoute.reports,
        AppRoute.wallets,
        AppRoute.categories,
        AppRoute.templates,
        AppRoute.trash,
        if (ctrl.showAiPreviewSlots) AppRoute.aiAssistant,
        AppRoute.settings,
      ];
      final selectedIndex = railRoutes.indexOf(_route).clamp(0, railRoutes.length - 1);
      return Scaffold(
        body: Row(
          children: [
            NavigationRail(
              selectedIndex: selectedIndex,
              onDestinationSelected: (i) =>
                  setState(() => _route = railRoutes[i]),
              labelType: NavigationRailLabelType.all,
              leading: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: FloatingActionButton.small(
                  onPressed: _openNewTransaction,
                  tooltip: '记一笔',
                  child: const Icon(Icons.add_rounded),
                ),
              ),
              destinations: [
                for (final r in railRoutes)
                  NavigationRailDestination(
                    icon: Icon(_routeIcon(r, false)),
                    selectedIcon: Icon(_routeIcon(r, true)),
                    label: Text(_routeLabel(r)),
                  ),
              ],
            ),
            VerticalDivider(width: 1, color: context.ledgerColors.borderSubtle),
            Expanded(child: _buildBody(isMobile: false)),
          ],
        ),
      );
    }

    // Android / Mobile layout (Option B): Fixed Bottom Bar [首页 | 明细 | + | 统计 | 更多]
    // No floating FAB; "更多" is a full page pushing sub-routes with native back navigation.
    // Hide the bottom nav bar while TransactionsPage is in batch selection mode so
    // the batch action bar cleanly takes over the bottom slot without double-stacking.
    final hideMobileBottomBar =
        _route == AppRoute.transactions && _txBatchSelectionActive;
    return PopScope(
      canPop: _route == AppRoute.dashboard && !hideMobileBottomBar,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (hideMobileBottomBar) {
          _exitTxBatchSelection?.call();
          return;
        }
        if (_route != AppRoute.dashboard) {
          setState(() => _route = AppRoute.dashboard);
        }
      },
      child: Scaffold(
        body: _buildBody(isMobile: true),
        bottomNavigationBar: hideMobileBottomBar
            ? null
            : _MobileBottomBar(
                current: _route,
                pendingCount: ctrl.pendingSummary.pendingCount,
                onSelect: (r) => setState(() => _route = r),
                onNewTransaction: _openNewTransaction,
              ),
      ),
    );
  }
}

class _MobileBottomBar extends StatelessWidget {
  final AppRoute current;
  final int pendingCount;
  final ValueChanged<AppRoute> onSelect;
  final VoidCallback onNewTransaction;

  const _MobileBottomBar({
    required this.current,
    required this.pendingCount,
    required this.onSelect,
    required this.onNewTransaction,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final lc = context.ledgerColors;
    final bg = Theme.of(context).cardTheme.color ?? cs.surface;
    final isMoreSelected = current == AppRoute.more ||
        current == AppRoute.wallets ||
        current == AppRoute.pending ||
        current == AppRoute.schedules ||
        current == AppRoute.categories ||
        current == AppRoute.templates ||
        current == AppRoute.trash ||
        current == AppRoute.aiAssistant ||
        current == AppRoute.settings;

    return Container(
      decoration: BoxDecoration(
        color: bg,
        border: Border(top: BorderSide(color: lc.borderSubtle)),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 64,
          child: Row(
            children: [
              _BottomNavTab(
                icon: Icons.dashboard_outlined,
                selectedIcon: Icons.dashboard_rounded,
                label: '首页',
                selected: current == AppRoute.dashboard,
                onTap: () => onSelect(AppRoute.dashboard),
              ),
              _BottomNavTab(
                icon: Icons.receipt_long_outlined,
                selectedIcon: Icons.receipt_long_rounded,
                label: '明细',
                selected: current == AppRoute.transactions,
                onTap: () => onSelect(AppRoute.transactions),
              ),
              Expanded(
                child: Center(
                  child: Tooltip(
                    message: '记一笔',
                    child: Semantics(
                      label: '快捷记账',
                      button: true,
                      child: Material(
                        key: const Key('mobile_quick_add_btn'),
                        color: cs.primary,
                        borderRadius: BorderRadius.circular(16),
                        elevation: 2,
                        shadowColor: cs.primary.withValues(alpha: 0.35),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: onNewTransaction,
                          child: const SizedBox(
                            width: 48,
                            height: 40,
                            child: Icon(
                              Icons.add_rounded,
                              color: Colors.white,
                              size: 26,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              _BottomNavTab(
                icon: Icons.pie_chart_outline_rounded,
                selectedIcon: Icons.pie_chart_rounded,
                label: '统计',
                selected: current == AppRoute.reports,
                onTap: () => onSelect(AppRoute.reports),
              ),
              _BottomNavTab(
                icon: Icons.grid_view_outlined,
                selectedIcon: Icons.grid_view_rounded,
                label: '更多',
                selected: isMoreSelected,
                badgeCount: pendingCount,
                onTap: () => onSelect(AppRoute.more),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BottomNavTab extends StatelessWidget {
  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final bool selected;
  final int badgeCount;
  final VoidCallback onTap;

  const _BottomNavTab({
    required this.icon,
    required this.selectedIcon,
    required this.label,
    required this.selected,
    this.badgeCount = 0,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final lc = context.ledgerColors;
    final color = selected ? cs.primary : lc.textSecondary;

    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                Icon(selected ? selectedIcon : icon, size: 22, color: color),
                if (badgeCount > 0)
                  Positioned(
                    right: -6,
                    top: -3,
                    child: Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: lc.warning,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 3),
            Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MobileMorePage extends StatelessWidget {
  final ValueChanged<AppRoute> onOpenRoute;

  const _MobileMorePage({required this.onOpenRoute});

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final lc = context.ledgerColors;
    final cs = Theme.of(context).colorScheme;
    final walletCount = ctrl.wallets?.items.length ?? 0;
    final availableAmt = ctrl.wallets?.available.amount ?? '0.00';

    return Scaffold(
      appBar: AppBar(title: const Text('更多')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _MoreGroupTitle('资产与账务'),
          Card(
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                ListTile(
                  leading: Icon(Icons.account_balance_wallet_outlined,
                      color: cs.primary),
                  title: const Text('钱包'),
                  subtitle: Text(
                    '$walletCount 个账户 · 可提现 ${LedgerFormat.money(availableAmt)}',
                    style: TextStyle(fontSize: 12, color: lc.textSecondary),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => onOpenRoute(AppRoute.wallets),
                ),
                const Divider(),
                ListTile(
                  leading: Icon(Icons.hourglass_empty_rounded,
                      color: lc.warning),
                  title: const Text('待扣款'),
                  subtitle: Text(
                    ctrl.pendingSummary.pendingCount > 0
                        ? '${ctrl.pendingSummary.pendingCount} 笔待确认实扣'
                        : '暂无待扣款',
                    style: TextStyle(fontSize: 12, color: lc.textSecondary),
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (ctrl.pendingSummary.pendingCount > 0) ...[
                        TagBadge(
                          text: '${ctrl.pendingSummary.pendingCount}',
                          color: lc.warning,
                          background: lc.warningContainer,
                        ),
                        const SizedBox(width: 4),
                      ],
                      const Icon(Icons.chevron_right_rounded),
                    ],
                  ),
                  onTap: () => onOpenRoute(AppRoute.pending),
                ),
                const Divider(),
                ListTile(
                  leading: const Icon(Icons.event_repeat_rounded),
                  title: const Text('周期计划'),
                  subtitle: Text(
                    '定时记账与月历视图',
                    style: TextStyle(fontSize: 12, color: lc.textSecondary),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => onOpenRoute(AppRoute.schedules),
                ),
                const Divider(),
                ListTile(
                  leading: const Icon(Icons.menu_book_outlined),
                  title: const Text('多账本管理'),
                  subtitle: Text(
                    '当前：${ctrl.activeLedgerLabel}',
                    style: TextStyle(fontSize: 12, color: lc.textSecondary),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => LedgerManagerModal.show(context),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          _MoreGroupTitle('管理工具'),
          Card(
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.category_outlined),
                  title: const Text('分类管理'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => onOpenRoute(AppRoute.categories),
                ),
                const Divider(),
                ListTile(
                  leading: const Icon(Icons.bookmark_border_rounded),
                  title: const Text('记账模板'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => onOpenRoute(AppRoute.templates),
                ),
                const Divider(),
                ListTile(
                  leading: const Icon(Icons.delete_outline_rounded),
                  title: const Text('回收站'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => onOpenRoute(AppRoute.trash),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          _MoreGroupTitle('助手与偏好'),
          Card(
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                if (ctrl.showAiPreviewSlots) ...[
                  ListTile(
                    leading: Icon(Icons.auto_awesome_rounded,
                        color: lc.prepaid),
                    title: const Text('AI 助手'),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => onOpenRoute(AppRoute.aiAssistant),
                  ),
                  const Divider(),
                ],
                ListTile(
                  leading: const Icon(Icons.settings_outlined),
                  title: const Text('设置'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => onOpenRoute(AppRoute.settings),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}

class _MoreGroupTitle extends StatelessWidget {
  final String text;

  const _MoreGroupTitle(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w700,
          color: context.ledgerColors.textSecondary,
        ),
      ),
    );
  }
}

class _DesktopSidebar extends StatelessWidget {
  final AppRoute current;
  final bool showAiSlot;
  final int pendingCount;
  final ValueChanged<AppRoute> onSelect;
  final VoidCallback onNewTransaction;

  const _DesktopSidebar({
    required this.current,
    required this.showAiSlot,
    required this.pendingCount,
    required this.onSelect,
    required this.onNewTransaction,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final lc = context.ledgerColors;
    final cardBg = Theme.of(context).cardTheme.color ?? cs.surface;

    return Container(
      width: 236,
      decoration: BoxDecoration(
        color: cardBg,
        border: Border(right: BorderSide(color: lc.borderSubtle)),
      ),
      child: Column(
        children: [
          // Brand Header
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 20, 18, 14),
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: cs.primary,
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: const Icon(
                    Icons.account_balance_wallet_rounded,
                    color: Colors.white,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Easy Ledger',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.3,
                        ),
                      ),
                      Text(
                        '离线个人账本 ${AppInfo.displayVersion}',
                        style: TextStyle(fontSize: 11, color: lc.textSecondary),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          // Primary CTA
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: onNewTransaction,
                icon: const Icon(Icons.add_rounded, size: 19),
                label: const Text('记一笔'),
              ),
            ),
          ),
          const SizedBox(height: 10),
          // Active Ledger Switcher
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 14),
            child: LedgerSwitcherButton(expanded: true),
          ),
          const SizedBox(height: 14),

          // Nav Groups
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              children: [
                _SidebarGroupLabel('核心账务'),
                for (final r in [
                  AppRoute.dashboard,
                  AppRoute.transactions,
                  AppRoute.pending,
                  AppRoute.reports,
                  AppRoute.wallets,
                ])
                  _SidebarItem(
                    icon: _routeIcon(r, current == r),
                    label: _routeLabel(r),
                    selected: current == r,
                    badgeCount: r == AppRoute.pending ? pendingCount : 0,
                    onTap: () => onSelect(r),
                  ),
                const SizedBox(height: 14),
                _SidebarGroupLabel('管理工具'),
                for (final r in [
                  AppRoute.schedules,
                  AppRoute.categories,
                  AppRoute.templates,
                  AppRoute.trash,
                ])
                  _SidebarItem(
                    icon: _routeIcon(r, current == r),
                    label: _routeLabel(r),
                    selected: current == r,
                    onTap: () => onSelect(r),
                  ),
                if (showAiSlot) ...[
                  const SizedBox(height: 14),
                  const _SidebarGroupLabel('智能助手'),
                  _SidebarItem(
                    icon: Icons.auto_awesome_rounded,
                    label: 'AI 助手',
                    selected: current == AppRoute.aiAssistant,
                    accentColor: lc.prepaid,
                    onTap: () => onSelect(AppRoute.aiAssistant),
                  ),
                ],
              ],
            ),
          ),

          // Footer: Settings
          Divider(color: lc.borderSubtle),
          Padding(
            padding: const EdgeInsets.all(12),
            child: _SidebarItem(
              icon: _routeIcon(AppRoute.settings, current == AppRoute.settings),
              label: '设置与偏好',
              selected: current == AppRoute.settings,
              onTap: () => onSelect(AppRoute.settings),
            ),
          ),
        ],
      ),
    );
  }
}

class _SidebarGroupLabel extends StatelessWidget {
  final String text;

  const _SidebarGroupLabel(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: context.ledgerColors.textSecondary,
        ),
      ),
    );
  }
}

class _SidebarItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final Color? accentColor;
  final int badgeCount;

  const _SidebarItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.accentColor,
    this.badgeCount = 0,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final lc = context.ledgerColors;
    final color = accentColor ?? cs.primary;
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: Material(
        color: selected ? color.withValues(alpha: 0.11) : Colors.transparent,
        borderRadius: BorderRadius.circular(11),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(11),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                Icon(
                  icon,
                  size: 19,
                  color: selected ? color : lc.textSecondary,
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: selected ? color : cs.onSurface,
                    ),
                  ),
                ),
                if (badgeCount > 0)
                  TagBadge(
                    text: '$badgeCount',
                    color: lc.warning,
                    background: lc.warningContainer,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

IconData _routeIcon(AppRoute r, bool selected) => switch (r) {
      AppRoute.dashboard =>
        selected ? Icons.dashboard_rounded : Icons.dashboard_outlined,
      AppRoute.transactions =>
        selected ? Icons.receipt_long_rounded : Icons.receipt_long_outlined,
      AppRoute.pending => selected
          ? Icons.hourglass_top_rounded
          : Icons.hourglass_empty_rounded,
      AppRoute.schedules => Icons.event_repeat_rounded,
      AppRoute.reports =>
        selected ? Icons.pie_chart_rounded : Icons.pie_chart_outline_rounded,
      AppRoute.wallets => selected
          ? Icons.account_balance_wallet_rounded
          : Icons.account_balance_wallet_outlined,
      AppRoute.categories =>
        selected ? Icons.category_rounded : Icons.category_outlined,
      AppRoute.templates =>
        selected ? Icons.bookmark_rounded : Icons.bookmark_border_rounded,
      AppRoute.trash =>
        selected ? Icons.delete_rounded : Icons.delete_outline_rounded,
      AppRoute.aiAssistant => Icons.auto_awesome_rounded,
      AppRoute.settings =>
        selected ? Icons.settings_rounded : Icons.settings_outlined,
      AppRoute.more =>
        selected ? Icons.grid_view_rounded : Icons.grid_view_outlined,
    };

String _routeLabel(AppRoute r) => switch (r) {
      AppRoute.dashboard => '首页概览',
      AppRoute.transactions => '交易明细',
      AppRoute.pending => '待扣款',
      AppRoute.schedules => '周期计划',
      AppRoute.reports => '图表统计',
      AppRoute.wallets => '钱包',
      AppRoute.categories => '分类管理',
      AppRoute.templates => '记账模板',
      AppRoute.trash => '回收站',
      AppRoute.aiAssistant => 'AI 助手',
      AppRoute.settings => '设置',
      AppRoute.more => '更多',
    };
