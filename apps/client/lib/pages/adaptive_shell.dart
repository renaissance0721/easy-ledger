import 'package:easy_ledger/easy_ledger.dart';
import 'package:material_ui/material_ui.dart';
import '../models/ledger_models.dart';
import '../state/ledger_controller.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../widgets/ai_placeholder_widgets.dart';
import '../widgets/state_views.dart';
import 'categories_page.dart';
import 'dashboard_page.dart';
import 'reports_page.dart';
import 'settings_page.dart';
import 'templates_page.dart';
import 'transaction_form_page.dart';
import 'transactions_page.dart';
import 'trash_page.dart';
import 'wallets_page.dart';

enum AppRoute {
  dashboard,
  transactions,
  reports,
  wallets,
  categories,
  templates,
  trash,
  aiAssistant,
  settings,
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

class _AdaptiveShellState extends State<AdaptiveShell> {
  late AppRoute _route;

  @override
  void initState() {
    super.initState();
    _route = widget.initialRoute;
  }

  Future<void> _openNewTransaction() async {
    final ctrl = LedgerScope.of(context);
    final saved = await Navigator.of(context).push<TransactionRecord>(
      MaterialPageRoute(builder: (_) => const TransactionFormPage()),
    );
    if (saved != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(LedgerFormat.syncStateLabel(saved.syncState)),
          action: saved.undoOperationId != null
              ? SnackBarAction(
                  label: '撤销',
                  onPressed: () async {
                    try {
                      await ctrl.undoOperation(saved.undoOperationId!);
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('已撤销上一步记账')),
                        );
                      }
                    } catch (e) {
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text(LedgerFormat.friendlyError(e))),
                        );
                      }
                    }
                  },
                )
              : null,
        ),
      );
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
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已通过模板“${tpl.name}”保存至本机')),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(LedgerFormat.friendlyError(e))),
      );
    }
  }

  Widget _buildBody() {
    return switch (_route) {
      AppRoute.dashboard => DashboardPage(
          onOpenNewTransaction: _openNewTransaction,
          onGoToWallets: () => setState(() => _route = AppRoute.wallets),
          onGoToTransactions: () => setState(() => _route = AppRoute.transactions),
          onGoToReports: () => setState(() => _route = AppRoute.reports),
          onUseTemplate: _useTemplate,
        ),
      AppRoute.transactions =>
        TransactionsPage(onOpenNewTransaction: _openNewTransaction),
      AppRoute.reports => const ReportsPage(),
      AppRoute.wallets => const WalletsPage(),
      AppRoute.categories => const CategoriesPage(),
      AppRoute.templates => const TemplatesPage(),
      AppRoute.trash => const TrashPage(),
      AppRoute.aiAssistant => const AiAssistantPlaceholderPage(),
      AppRoute.settings =>
        SettingsPage(onSwitchToLocalFile: widget.onSwitchToLocalFile),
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

    if (isDesktop) {
      return Scaffold(
        body: Row(
          children: [
            _DesktopSidebar(
              current: _route,
              showAiSlot: ctrl.showAiPreviewSlots,
              onSelect: (r) => setState(() => _route = r),
              onNewTransaction: _openNewTransaction,
            ),
            Expanded(child: _buildBody()),
          ],
        ),
      );
    }

    if (isTablet) {
      final railRoutes = [
        AppRoute.dashboard,
        AppRoute.transactions,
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
            Expanded(child: _buildBody()),
          ],
        ),
      );
    }

    // Android / Mobile layout: Bottom Navigation + Quick Entry FAB + "More" sheet
    final bottomIndex = switch (_route) {
      AppRoute.dashboard => 0,
      AppRoute.transactions => 1,
      AppRoute.reports => 2,
      AppRoute.wallets => 3,
      _ => 4,
    };

    return Scaffold(
      body: _buildBody(),
      floatingActionButton: FloatingActionButton(
        onPressed: _openNewTransaction,
        tooltip: '快捷记账',
        child: const Icon(Icons.add_rounded, size: 26),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: bottomIndex,
        onDestinationSelected: (i) {
          switch (i) {
            case 0:
              setState(() => _route = AppRoute.dashboard);
            case 1:
              setState(() => _route = AppRoute.transactions);
            case 2:
              setState(() => _route = AppRoute.reports);
            case 3:
              setState(() => _route = AppRoute.wallets);
            case 4:
              _openMobileMoreMenu(context, ctrl);
          }
        },
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.dashboard_outlined),
            selectedIcon: Icon(Icons.dashboard_rounded),
            label: '首页',
          ),
          NavigationDestination(
            icon: Icon(Icons.receipt_long_outlined),
            selectedIcon: Icon(Icons.receipt_long_rounded),
            label: '明细',
          ),
          NavigationDestination(
            icon: Icon(Icons.pie_chart_outline_rounded),
            selectedIcon: Icon(Icons.pie_chart_rounded),
            label: '统计',
          ),
          NavigationDestination(
            icon: Icon(Icons.account_balance_wallet_outlined),
            selectedIcon: Icon(Icons.account_balance_wallet_rounded),
            label: '钱包',
          ),
          NavigationDestination(
            icon: Icon(Icons.grid_view_outlined),
            selectedIcon: Icon(Icons.grid_view_rounded),
            label: '更多',
          ),
        ],
      ),
    );
  }

  void _openMobileMoreMenu(BuildContext context, LedgerController ctrl) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '管理与工具',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
              ),
            ),
            for (final r in [
              AppRoute.categories,
              AppRoute.templates,
              AppRoute.trash,
              if (ctrl.showAiPreviewSlots) AppRoute.aiAssistant,
              AppRoute.settings,
            ])
              ListTile(
                leading: Icon(_routeIcon(r, _route == r)),
                title: Text(_routeLabel(r)),
                selected: _route == r,
                onTap: () {
                  Navigator.of(ctx).pop();
                  setState(() => _route = r);
                },
              ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }
}

class _DesktopSidebar extends StatelessWidget {
  final AppRoute current;
  final bool showAiSlot;
  final ValueChanged<AppRoute> onSelect;
  final VoidCallback onNewTransaction;

  const _DesktopSidebar({
    required this.current,
    required this.showAiSlot,
    required this.onSelect,
    required this.onNewTransaction,
  });

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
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
                        '离线个人账本 v0.1',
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
          const SizedBox(height: 16),

          // Nav Groups
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              children: [
                _SidebarGroupLabel('核心账务'),
                for (final r in [
                  AppRoute.dashboard,
                  AppRoute.transactions,
                  AppRoute.reports,
                  AppRoute.wallets,
                ])
                  _SidebarItem(
                    icon: _routeIcon(r, current == r),
                    label: _routeLabel(r),
                    selected: current == r,
                    onTap: () => onSelect(r),
                  ),
                const SizedBox(height: 14),
                _SidebarGroupLabel('管理工具'),
                for (final r in [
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
                  _SidebarGroupLabel('智能助手（预留）'),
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

          // Footer: View switch + Settings
          Divider(color: lc.borderSubtle),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                Center(
                  child: ViewModeSwitcher(
                    view: ctrl.view,
                    onChanged: ctrl.setView,
                  ),
                ),
                const SizedBox(height: 10),
                _SidebarItem(
                  icon: _routeIcon(AppRoute.settings, current == AppRoute.settings),
                  label: '设置与偏好',
                  selected: current == AppRoute.settings,
                  onTap: () => onSelect(AppRoute.settings),
                ),
              ],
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

  const _SidebarItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.accentColor,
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
    };

String _routeLabel(AppRoute r) => switch (r) {
      AppRoute.dashboard => '首页概览',
      AppRoute.transactions => '交易明细',
      AppRoute.reports => '双视图统计',
      AppRoute.wallets => '钱包账户',
      AppRoute.categories => '分类管理',
      AppRoute.templates => '记账模板',
      AppRoute.trash => '回收站',
      AppRoute.aiAssistant => 'AI 助手',
      AppRoute.settings => '设置',
    };
