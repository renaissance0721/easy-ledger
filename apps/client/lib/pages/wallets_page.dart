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
import '../widgets/brand_icon.dart';
import '../widgets/money_text.dart';
import '../widgets/state_views.dart';
import '../widgets/transaction_detail_pane.dart';
import '../widgets/transaction_tile.dart';
import '../widgets/wallet_v05_modals.dart';
import 'transaction_form_page.dart';

class WalletsPage extends StatefulWidget {
  final VoidCallback? onOpenPending;

  const WalletsPage({super.key, this.onOpenPending});

  @override
  State<WalletsPage> createState() => _WalletsPageState();
}

class _WalletsPageState extends State<WalletsPage> {
  int _sectionTab = 0; // 0 = 账户余额, 1 = 支付渠道
  bool _includeArchived = false;
  bool _sortMode = false;
  bool _reordering = false;
  String? _selectedWalletId;

  Future<void> _reorderWalletsInSection({
    required List<WalletItem> regular,
    required List<WalletItem> prepaid,
    required bool isPrepaid,
    required int oldIndex,
    required int newIndex,
  }) async {
    final target = isPrepaid ? prepaid : regular;
    if (_reordering ||
        oldIndex == newIndex ||
        oldIndex < 0 ||
        newIndex < 0 ||
        oldIndex >= target.length ||
        newIndex >= target.length) {
      return;
    }
    final ctrl = LedgerScope.of(context);
    final prevRegular = regular.map((e) => e.id).toList();
    final prevPrepaid = prepaid.map((e) => e.id).toList();
    final prevAll = [...prevRegular, ...prevPrepaid];
    final nextRegular = List<String>.from(prevRegular);
    final nextPrepaid = List<String>.from(prevPrepaid);
    final list = isPrepaid ? nextPrepaid : nextRegular;
    final moved = list.removeAt(oldIndex);
    list.insert(newIndex, moved);
    final nextAll = [...nextRegular, ...nextPrepaid];

    setState(() => _reordering = true);
    try {
      await ctrl.reorderWallets(nextAll);
      if (mounted) {
        AppToast.showUndoable(
          context,
          '已更新钱包排序',
          onUndo: () => ctrl.reorderWallets(prevAll),
        );
      }
    } catch (e) {
      if (mounted) {
        AppToast.show(context, LedgerFormat.friendlyError(e),
            tone: ToastTone.error);
      }
    } finally {
      if (mounted) setState(() => _reordering = false);
    }
  }

  Future<void> _openPockets(WalletItem w) async {
    await WalletPocketsModal.show(context, walletId: w.id);
  }

  Future<void> _openChannelEditor() async {
    final ctrl = LedgerScope.of(context);
    final saved = await PaymentChannelEditorModal.show(context);
    if (saved != null && mounted) {
      AppToast.showUndoable(
        context,
        '已创建支付渠道“${saved.name}”',
        onUndo: () => ctrl.removePaymentChannel(saved),
      );
    }
  }

  Future<void> _openWalletEditor({WalletItem? editing}) async {
    final ctrl = LedgerScope.of(context);
    final saved = await AdaptiveFormModal.show<WalletItem>(
      context,
      maxWidth: 480,
      builder: (_) => _WalletEditorDialog(editing: editing),
    );
    if (saved != null && mounted) {
      setState(() => _selectedWalletId = saved.id);
      AppToast.showUndoable(
        context,
        editing == null
            ? '已创建钱包“${saved.name}”'
            : '已更新钱包“${saved.name}”',
        onUndo: () async {
          if (editing == null) {
            final trashed = await ctrl.deleteWallet(saved);
            await ctrl.purgeWallet(trashed);
          } else {
            await ctrl.ledger.call('wallets.save', {
              'id': editing.id,
              'expectedVersion': saved.version,
              'operationId': EasyLedger.operationId(),
              'name': editing.name,
              'includeInAssets': editing.includeInAssets,
              'institution': editing.institution ?? '',
              'alias': editing.alias ?? '',
              'last4': editing.last4 ?? '',
              'country': editing.country ?? '',
              'phone': editing.phone ?? '',
              'accountDetail': editing.accountDetail ?? '',
              'accountDetail2': editing.accountDetail2 ?? '',
              'hideCny': editing.hideCny,
              'boundCategoryIds': editing.boundCategoryIds,
              if (editing.icon != null) 'icon': editing.icon,
              if (editing.color != null) 'color': editing.color,
              if (editing.note != null) 'note': editing.note,
              if (editing.url != null) 'url': editing.url,
              if (editing.canReconfigure) ...{
                'reconfigure': true,
                'type': editing.type,
                if (editing.type == 'custom') ...{
                  'prepaid': editing.prepaid,
                  'withdrawable': editing.withdrawable,
                },
                'opening': editing.opening.toJson(),
                'openingDate': editing.openingDate,
              },
            });
            await ctrl.refreshAll();
          }
        },
      );
    }
  }

  Future<void> _toggleArchive(WalletItem w) async {
    final ctrl = LedgerScope.of(context);
    try {
      final Json raw;
      if (w.archived) {
        raw = await ctrl.ledger.call('wallets.save', {
          'id': w.id,
          'expectedVersion': w.version,
          'archived': false,
          'operationId': EasyLedger.operationId(),
        });
      } else {
        raw = await ctrl.ledger.call('wallets.archive', {
          'id': w.id,
          'expectedVersion': w.version,
          'operationId': EasyLedger.operationId(),
        });
      }
      final updated = WalletItem.fromJson(raw);
      await ctrl.refreshAll();
      if (!mounted) return;
      AppToast.showUndoable(
        context,
        w.archived ? '已恢复钱包“${w.name}”' : '已归档钱包“${w.name}”',
        onUndo: () async {
          if (w.archived) {
            await ctrl.ledger.call('wallets.archive', {
              'id': updated.id,
              'expectedVersion': updated.version,
              'operationId': EasyLedger.operationId(),
            });
          } else {
            await ctrl.ledger.call('wallets.save', {
              'id': updated.id,
              'expectedVersion': updated.version,
              'archived': false,
              'operationId': EasyLedger.operationId(),
            });
          }
          await ctrl.refreshAll();
        },
      );
    } catch (e) {
      if (!mounted) return;
      AppToast.show(context, LedgerFormat.friendlyError(e),
          tone: ToastTone.error);
    }
  }

  Future<bool> _deleteWallet(WalletItem w) async {
    final lc = context.ledgerColors;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除钱包？'),
        content: Text(
          w.canPurge
              ? '钱包“${w.name}”将移入回收站，可在回收站中恢复或彻底删除。'
              : '钱包“${w.name}”将移入回收站隐藏。该钱包已有 ${w.linkedRecordCount} 笔关联记录，彻底删除前需先清理关联记录。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(backgroundColor: lc.expense),
            child: const Text('移入回收站'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return false;
    final ctrl = LedgerScope.of(context);
    try {
      final trashed = await ctrl.deleteWallet(w);
      if (!mounted) return true;
      if (_selectedWalletId == w.id) {
        setState(() => _selectedWalletId = null);
      }
      AppToast.showUndoable(
        context,
        '已将“${w.name}”移入回收站',
        onUndo: () async {
          await ctrl.restoreWallet(trashed);
        },
      );
      return true;
    } catch (e) {
      if (!mounted) return false;
      AppToast.show(context, LedgerFormat.friendlyError(e),
          tone: ToastTone.error);
      return false;
    }
  }

  Future<void> _openAdjustment(WalletItem w) async {
    if (w.singleForeignPocket != null) {
      await _openPockets(w);
      return;
    }
    final ctrl = LedgerScope.of(context);
    final saved = await Navigator.of(context).push<TransactionRecord>(
      MaterialPageRoute(
        builder: (_) => TransactionFormPage(
          initialType: 'adjustment',
          initialDraft: {
            'type': 'adjustment',
            'accountId': w.accountId,
            'note': '${w.name} 余额校正',
          },
        ),
      ),
    );
    if (saved != null && mounted) {
      if (saved.undoOperationId != null) {
        AppToast.showUndoable(
          context,
          '已保存余额校正',
          undoFeedback: '已撤销余额校正',
          onUndo: () => ctrl.undoOperation(saved.undoOperationId!),
        );
      } else {
        AppToast.show(context, '已保存余额校正');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final lc = context.ledgerColors;
    final cs = Theme.of(context).colorScheme;
    final wide = MediaQuery.sizeOf(context).width >= 960;
    final narrow = MediaQuery.sizeOf(context).width < 600;

    final data = _includeArchived ? ctrl.allWallets : ctrl.wallets;
    if (ctrl.initializing && data == null) {
      return const LoadingStateView();
    }
    if (data == null) {
      return ErrorStateCard(
        error: ctrl.lastError ?? '无法读取钱包列表',
        onRetry: ctrl.refreshAll,
      );
    }

    final regular = data.items.where((w) => !w.prepaid).toList();
    final prepaid = data.items.where((w) => w.prepaid).toList();

    WalletItem? selectedWallet;
    if (_selectedWalletId != null) {
      selectedWallet =
          data.items.where((w) => w.id == _selectedWalletId).firstOrNull;
    }
    selectedWallet ??= data.items.firstOrNull;

    final listBody = RefreshIndicator(
      onRefresh: () => ctrl.refreshAll(),
      notificationPredicate: (_) => !_sortMode,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(18),
        children: [
        // Asset summary: Ordinary Balance / Pending / Available vs Merchant Prepaid
        Card(
          color: cs.primary.withValues(alpha: 0.06),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.account_balance_rounded,
                        size: 16, color: cs.primary),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '资产总览',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: cs.primary,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (data.pendingCount > 0 && widget.onOpenPending != null)
                      TextButton.icon(
                        onPressed: widget.onOpenPending,
                        icon: const Icon(Icons.hourglass_top_rounded, size: 15),
                        label: Text('待扣 ${data.pendingCount} 笔'),
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: _SummaryMetric(
                        label: '账户余额',
                        money: data.balance,
                      ),
                    ),
                    Expanded(
                      child: _SummaryMetric(
                        label: '待扣金额',
                        money: data.pendingAmount,
                        color: data.pendingAmount.isPositive
                            ? lc.warning
                            : lc.textSecondary,
                      ),
                    ),
                    Expanded(
                      child: _SummaryMetric(
                        label: data.availableComplete ? '可用余额' : '可用余额（估算）',
                        money: data.available,
                        color: cs.primary,
                        prefix: data.availableComplete ? '' : '约 ',
                      ),
                    ),
                  ],
                ),
                if (!data.availableComplete && data.unpricedPendingCount > 0) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: lc.warningContainer,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.info_outline_rounded,
                            size: 15, color: lc.warning),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            '另有 ${data.unpricedPendingCount} 笔待扣款未折算',
                            style: TextStyle(
                              fontSize: 12,
                              color: lc.warning,
                              fontWeight: FontWeight.w600,
                            ),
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
        const SizedBox(height: 10),
        Card(
          color: lc.prepaidContainer.withValues(alpha: 0.65),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
            child: Row(
              children: [
                Icon(Icons.storefront_rounded, size: 18, color: lc.prepaid),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '不可提现余额',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: lc.prepaid,
                    ),
                  ),
                ),
                MoneyText(
                  data.prepaid.amount,
                  shrinkDecimals: true,
                  color: lc.prepaid,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),

        if (data.items.isEmpty)
          EmptyStateCard(
            icon: Icons.account_balance_wallet_outlined,
            title: '还没有钱包账户',
            subtitle: '创建银行卡、微信、支付宝或不可提现余额账户即可开始记账。',
            primaryAction: FilledButton.icon(
              onPressed: () => _openWalletEditor(),
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('新建钱包'),
            ),
          )
        else ...[
          if (regular.isNotEmpty) ...[
            _SectionHeader(title: '可提现余额账户', count: regular.length),
            const SizedBox(height: 8),
            if (_sortMode)
              ReorderableListView.builder(
                key: const Key('wallets_regular_reorder_list'),
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                buildDefaultDragHandles: false,
                itemCount: regular.length,
                onReorderItem: (oldIndex, newIndex) => _reorderWalletsInSection(
                  regular: regular,
                  prepaid: prepaid,
                  isPrepaid: false,
                  oldIndex: oldIndex,
                  newIndex: newIndex,
                ),
                itemBuilder: (ctx, i) {
                  final w = regular[i];
                  return Padding(
                    key: ValueKey('wallet_sort_${w.id}'),
                    padding: const EdgeInsets.only(bottom: 10),
                    child: _WalletCard(
                      wallet: w,
                      selected: wide && selectedWallet?.id == w.id,
                      sortMode: true,
                      sortIndex: i,
                      onTap: () {},
                      onEdit: () => _openWalletEditor(editing: w),
                      onAdjust: () => _openAdjustment(w),
                      onManagePockets: () => _openPockets(w),
                      onArchive: () => _toggleArchive(w),
                      onDelete: () => _deleteWallet(w),
                    ),
                  );
                },
              )
            else
              for (final w in regular) ...[
                _WalletCard(
                  wallet: w,
                  selected: wide && selectedWallet?.id == w.id,
                  onTap: () {
                    if (wide) {
                      setState(() => _selectedWalletId = w.id);
                    } else {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => _WalletDetailPage(
                            wallet: w,
                            onEdit: () => _openWalletEditor(editing: w),
                            onAdjust: () => _openAdjustment(w),
                            onManagePockets: () => _openPockets(w),
                            onArchive: () => _toggleArchive(w),
                            onDelete: () async {
                              final deleted = await _deleteWallet(w);
                              if (deleted && context.mounted) {
                                Navigator.of(context).pop();
                              }
                            },
                          ),
                        ),
                      );
                    }
                  },
                  onEdit: () => _openWalletEditor(editing: w),
                  onAdjust: () => _openAdjustment(w),
                  onManagePockets: () => _openPockets(w),
                  onArchive: () => _toggleArchive(w),
                  onDelete: () => _deleteWallet(w),
                ),
                const SizedBox(height: 10),
              ],
            const SizedBox(height: 10),
          ],
          if (prepaid.isNotEmpty) ...[
            _SectionHeader(title: '不可提现余额账户', count: prepaid.length),
            const SizedBox(height: 8),
            if (_sortMode)
              ReorderableListView.builder(
                key: const Key('wallets_prepaid_reorder_list'),
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                buildDefaultDragHandles: false,
                itemCount: prepaid.length,
                onReorderItem: (oldIndex, newIndex) => _reorderWalletsInSection(
                  regular: regular,
                  prepaid: prepaid,
                  isPrepaid: true,
                  oldIndex: oldIndex,
                  newIndex: newIndex,
                ),
                itemBuilder: (ctx, i) {
                  final w = prepaid[i];
                  return Padding(
                    key: ValueKey('wallet_sort_${w.id}'),
                    padding: const EdgeInsets.only(bottom: 10),
                    child: _WalletCard(
                      wallet: w,
                      selected: wide && selectedWallet?.id == w.id,
                      sortMode: true,
                      sortIndex: i,
                      onTap: () {},
                      onEdit: () => _openWalletEditor(editing: w),
                      onAdjust: () => _openAdjustment(w),
                      onManagePockets: () => _openPockets(w),
                      onArchive: () => _toggleArchive(w),
                      onDelete: () => _deleteWallet(w),
                    ),
                  );
                },
              )
            else
              for (final w in prepaid) ...[
                _WalletCard(
                  wallet: w,
                  selected: wide && selectedWallet?.id == w.id,
                  onTap: () {
                    if (wide) {
                      setState(() => _selectedWalletId = w.id);
                    } else {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => _WalletDetailPage(
                            wallet: w,
                            onEdit: () => _openWalletEditor(editing: w),
                            onAdjust: () => _openAdjustment(w),
                            onManagePockets: () => _openPockets(w),
                            onArchive: () => _toggleArchive(w),
                            onDelete: () async {
                              final deleted = await _deleteWallet(w);
                              if (deleted && context.mounted) {
                                Navigator.of(context).pop();
                              }
                            },
                          ),
                        ),
                      );
                    }
                  },
                  onEdit: () => _openWalletEditor(editing: w),
                  onAdjust: () => _openAdjustment(w),
                  onManagePockets: () => _openPockets(w),
                  onArchive: () => _toggleArchive(w),
                  onDelete: () => _deleteWallet(w),
                ),
                const SizedBox(height: 10),
              ],
          ],
        ],
      ],
      ),
    );

    return Scaffold(
      appBar: AppBar(
        title: const Text('钱包'),
        actions: [
          if (narrow) ...[
            IconButton(
              key: const Key('wallets_sort_toggle_btn'),
              tooltip: _sortMode ? '完成排序' : '调整排序',
              onPressed: () => setState(() => _sortMode = !_sortMode),
              icon: Icon(
                _sortMode ? Icons.check_rounded : Icons.swap_vert_rounded,
                color: _sortMode ? cs.primary : null,
              ),
            ),
            IconButton(
              tooltip: _includeArchived ? '隐藏已归档' : '显示已归档',
              onPressed: () =>
                  setState(() => _includeArchived = !_includeArchived),
              icon: Icon(
                _includeArchived
                    ? Icons.inventory_2_rounded
                    : Icons.inventory_2_outlined,
                color: _includeArchived ? cs.primary : null,
              ),
            ),
          ] else ...[
            FilterChip(
              key: const Key('wallets_sort_toggle_btn'),
              avatar: Icon(
                _sortMode ? Icons.check_rounded : Icons.swap_vert_rounded,
                size: 16,
              ),
              label: Text(_sortMode ? '完成排序' : '调整排序'),
              selected: _sortMode,
              onSelected: (v) => setState(() => _sortMode = v),
            ),
            const SizedBox(width: 6),
            FilterChip(
              label: const Text('含已归档'),
              selected: _includeArchived,
              onSelected: (v) => setState(() => _includeArchived = v),
            ),
          ],
          const SizedBox(width: 6),
          FilledButton.icon(
            onPressed: _sectionTab == 1 ? _openChannelEditor : () => _openWalletEditor(),
            icon: const Icon(Icons.add_rounded, size: 18),
            label: Text(
              narrow
                  ? '新建'
                  : (_sectionTab == 1 ? '新建支付渠道' : '新建钱包'),
            ),
          ),
          const SizedBox(width: 12),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 10, 18, 6),
            child: SizedBox(
              width: wide ? 340 : double.infinity,
              child: SegmentedButton<int>(
                key: const Key('wallets_section_tabs'),
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(
                    value: 0,
                    label: Text('账户余额 (${data.items.length})'),
                  ),
                  ButtonSegment(
                    value: 1,
                    label: Text(
                      '支付渠道 (${(_includeArchived ? ctrl.allPaymentChannels : ctrl.paymentChannels).length})',
                    ),
                  ),
                ],
                selected: {_sectionTab},
                onSelectionChanged: (s) => setState(() => _sectionTab = s.first),
                style: const ButtonStyle(
                  visualDensity: VisualDensity.compact,
                ),
              ),
            ),
          ),
          if (_sortMode)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.fromLTRB(18, 2, 18, 6),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: cs.primary.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Icon(Icons.drag_indicator_rounded,
                      size: 16, color: cs.primary),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      _sectionTab == 1
                          ? '按住右侧手柄拖动可调整支付渠道顺序'
                          : '按住右侧手柄拖动可调整同组钱包顺序',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: cs.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () => setState(() => _sortMode = false),
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                    child: const Text('完成'),
                  ),
                ],
              ),
            ),
          Expanded(
            child: _sectionTab == 1
                ? Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 880),
                      child: PaymentChannelsTabBody(
                        includeArchived: _includeArchived,
                        sortMode: _sortMode,
                      ),
                    ),
                  )
                : (wide && selectedWallet != null
                    ? Row(
                        children: [
                          Expanded(flex: 5, child: listBody),
                          VerticalDivider(width: 1, color: lc.borderSubtle),
                          Expanded(
                            flex: 6,
                            child: _WalletDetailPane(
                              wallet: selectedWallet,
                              onEdit: () =>
                                  _openWalletEditor(editing: selectedWallet),
                              onAdjust: () => _openAdjustment(selectedWallet!),
                              onManagePockets: () =>
                                  _openPockets(selectedWallet!),
                              onArchive: () => _toggleArchive(selectedWallet!),
                              onDelete: () => _deleteWallet(selectedWallet!),
                            ),
                          ),
                        ],
                      )
                    : listBody),
          ),
        ],
      ),
    );
  }
}

class _SummaryMetric extends StatelessWidget {
  final String label;
  final MoneyValue money;
  final Color? color;
  final String prefix;

  const _SummaryMetric({
    required this.label,
    required this.money,
    this.color,
    this.prefix = '',
  });

  @override
  Widget build(BuildContext context) {
    final lc = context.ledgerColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(fontSize: 11.5, color: lc.textSecondary)),
        const SizedBox(height: 4),
        Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            if (prefix.isNotEmpty)
              Text(
                prefix,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: color ?? lc.textSecondary,
                ),
              ),
            Flexible(
              child: MoneyText(
                money.amount,
                currency: money.currency,
                shrinkDecimals: true,
                color: color,
                style: const TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String title;
  final int count;

  const _SectionHeader({required this.title, required this.count});

  @override
  Widget build(BuildContext context) {
    final lc = context.ledgerColors;
    return Row(
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: lc.textSecondary,
          ),
        ),
        const SizedBox(width: 6),
        Text(
          '($count)',
          style: TextStyle(fontSize: 12, color: lc.textSecondary),
        ),
      ],
    );
  }
}

class _WalletCard extends StatelessWidget {
  final WalletItem wallet;
  final bool selected;
  final bool sortMode;
  final int sortIndex;
  final VoidCallback onTap;
  final VoidCallback onEdit;
  final VoidCallback onAdjust;
  final VoidCallback onManagePockets;
  final VoidCallback onArchive;
  final VoidCallback onDelete;

  const _WalletCard({
    required this.wallet,
    required this.selected,
    this.sortMode = false,
    this.sortIndex = 0,
    required this.onTap,
    required this.onEdit,
    required this.onAdjust,
    required this.onManagePockets,
    required this.onArchive,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final cs = Theme.of(context).colorScheme;
    final lc = context.ledgerColors;
    final accent = wallet.color != null
        ? LedgerIcons.parseColor(wallet.color)
        : (wallet.prepaid ? lc.prepaid : cs.primary);

    final hasPending = wallet.pendingCount > 0;
    final hideTypeLabel =
        wallet.type == 'merchant' || wallet.type == 'merchant_withdrawable';
    int? expiryDays;
    if (wallet.balanceExpires != null) {
      final exp = LedgerFormat.parseYmd(wallet.balanceExpires!);
      final today = LedgerFormat.parseYmd(ctrl.effectiveToday);
      expiryDays = exp.difference(today).inDays;
    }
    final subtitleParts = <String>[
      if (!hideTypeLabel) ctrl.walletTypeName(wallet.type),
      if (wallet.displaySubtitle.isNotEmpty) wallet.displaySubtitle,
      '期初 ${wallet.openingDate}',
    ];

    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: selected
              ? cs.primary
              : (wallet.typeConflict ? lc.warning : lc.borderSubtle),
          width: selected || wallet.typeConflict ? 1.6 : 1,
        ),
      ),
      child: InkWell(
        onTap: sortMode ? null : onTap,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.13),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Center(
                      child: BrandIcon(
                        iconKey: wallet.icon,
                        fallbackType: wallet.type,
                        color: accent,
                        size: 22,
                      ),
                    ),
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
                              wallet.name,
                              style: const TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w700,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                            if (!wallet.prepaid && !wallet.includeInAssets)
                              TagBadge(
                                text: '不计入资产',
                                color: lc.textSecondary,
                                background: lc.surfaceSubtle,
                              ),
                            if (wallet.typeConflict)
                              TagBadge(
                                text: '类型冲突待核对',
                                color: lc.warning,
                                background: lc.warningContainer,
                              ),
                            if (wallet.archived)
                              TagBadge(
                                text: '已归档',
                                color: lc.textSecondary,
                                background: lc.surfaceSubtle,
                              ),
                            if (wallet.hasBoundCategories)
                              TagBadge(
                                text: wallet.boundCategoryIds.length == 1
                                    ? '仅限·${ctrl.categoryDisplayName(wallet.boundCategoryIds.first)}'
                                    : '限定 ${wallet.boundCategoryIds.length} 个分类',
                                color: cs.primary,
                                background: cs.primary.withValues(alpha: 0.1),
                              ),
                            if (expiryDays != null)
                              expiryDays < 0
                                  ? TagBadge(
                                      text: '余额已过期',
                                      color: lc.expense,
                                      background: lc.expenseContainer,
                                    )
                                  : expiryDays <= 14
                                  ? TagBadge(
                                      text: '余额 ${expiryDays < 0 ? 0 : expiryDays} 天后到期',
                                      color: lc.warning,
                                      background: lc.warningContainer,
                                    )
                                  : TagBadge(
                                      text: '有效期 ${wallet.balanceExpires}',
                                      color: lc.textSecondary,
                                      background: lc.surfaceSubtle,
                                    ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          subtitleParts.join(' · '),
                          style:
                              TextStyle(fontSize: 12, color: lc.textSecondary),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  if (sortMode)
                    ReorderableDragStartListener(
                      index: sortIndex,
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: Icon(
                          Icons.drag_handle_rounded,
                          color: lc.textSecondary,
                        ),
                      ),
                    )
                  else
                    AnchoredActionMenu(
                      minWidth: 176,
                      actions: [
                        AnchoredMenuAction(
                          label: '编辑资料',
                          icon: Icons.edit_outlined,
                          onTap: onEdit,
                        ),
                        if (!wallet.archived && wallet.isMultiCurrency)
                          AnchoredMenuAction(
                            label: '多币种余额',
                            icon: Icons.currency_exchange_rounded,
                            onTap: onManagePockets,
                          ),
                        if (!wallet.archived)
                          AnchoredMenuAction(
                            label: '余额校正',
                            icon: Icons.tune_rounded,
                            onTap: onAdjust,
                          ),
                        AnchoredMenuAction(
                          label: wallet.archived ? '恢复钱包' : '归档钱包',
                          icon: wallet.archived
                              ? Icons.unarchive_outlined
                              : Icons.archive_outlined,
                          onTap: onArchive,
                        ),
                        AnchoredMenuAction(
                          label: '删除（移入回收站）',
                          icon: Icons.delete_outline_rounded,
                          color: lc.expense,
                          dividerBefore: true,
                          onTap: onDelete,
                        ),
                      ],
                    ),
                ],
              ),
              const SizedBox(height: 12),
              if (wallet.prepaid)
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      wallet.singleForeignPocket != null
                          ? '剩余余额 (${wallet.singleForeignPocket!.currency})'
                          : '剩余余额',
                      style: TextStyle(fontSize: 12, color: lc.textSecondary),
                    ),
                    if (wallet.singleForeignPocket != null)
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          MoneyText(
                            wallet.singleForeignPocket!.balance.amount,
                            currency: wallet.singleForeignPocket!.currency,
                            digits: wallet.singleForeignPocket!.digits,
                            customSymbol: LedgerFormat.currencySymbol(
                              wallet.singleForeignPocket!.currency,
                            ).trim(),
                            shrinkDecimals: true,
                            color: lc.prepaid,
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          if (wallet.singleForeignPocket!.cnyEquivalent != null)
                            Text(
                              '≈ ${LedgerFormat.money(wallet.singleForeignPocket!.cnyEquivalent!.amount)}',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: lc.textSecondary,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                        ],
                      )
                    else
                      MoneyText(
                        wallet.balance.amount,
                        shrinkDecimals: true,
                        color: lc.prepaid,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                  ],
                )
              else
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: lc.surfaceSubtle,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(
                    children: [
                      if (wallet.singleForeignPocket != null)
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '账户余额 (${wallet.singleForeignPocket!.currency})',
                                  style: TextStyle(
                                      fontSize: 11, color: lc.textSecondary),
                                ),
                                const SizedBox(height: 2),
                                MoneyText(
                                  wallet.singleForeignPocket!.balance.amount,
                                  currency:
                                      wallet.singleForeignPocket!.currency,
                                  digits: wallet.singleForeignPocket!.digits,
                                  customSymbol: LedgerFormat.currencySymbol(
                                    wallet.singleForeignPocket!.currency,
                                  ).trim(),
                                  style: const TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ],
                            ),
                            if (wallet.singleForeignPocket!.cnyEquivalent !=
                                null)
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Text(
                                    '折算人民币',
                                    style: TextStyle(
                                        fontSize: 11, color: lc.textSecondary),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '≈ ${LedgerFormat.money(wallet.singleForeignPocket!.cnyEquivalent!.amount)}',
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
                                      color: cs.primary,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                          ],
                        )
                      else
                        Row(
                          children: [
                            Expanded(
                              child: _MiniMoneyCol(
                                label: '账户余额',
                                amount: wallet.balance.amount,
                              ),
                            ),
                            Expanded(
                              child: _MiniMoneyCol(
                                label: hasPending
                                    ? '待扣 (${wallet.pendingCount})'
                                    : '待扣金额',
                                amount: wallet.pendingAmount.amount,
                                color: hasPending
                                    ? lc.warning
                                    : lc.textSecondary,
                              ),
                            ),
                            Expanded(
                              child: _MiniMoneyCol(
                                label: wallet.availableComplete
                                    ? '可用余额'
                                    : '可用余额(估)',
                                amount: wallet.availableBalance.amount,
                                color: cs.primary,
                                alignEnd: true,
                              ),
                            ),
                          ],
                        ),
                      if (!wallet.availableComplete &&
                          wallet.unpricedPendingCount > 0) ...[
                        const SizedBox(height: 6),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            '另有 ${wallet.unpricedPendingCount} 笔未折算待扣款，可用余额仅供参考',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: lc.warning,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              if (!wallet.archived && !sortMode && wallet.isMultiCurrency) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    for (final p in wallet.pockets)
                      InkWell(
                        onTap: onManagePockets,
                        borderRadius: BorderRadius.circular(8),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: cs.primary.withValues(alpha: 0.06),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: cs.primary.withValues(alpha: 0.18),
                            ),
                          ),
                          child: Text(
                            LedgerFormat.money(
                              p.balance.amount,
                              currency: p.currency,
                              digits: p.digits,
                              customSymbol:
                                  LedgerFormat.currencySymbol(p.currency)
                                      .trim(),
                            ),
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: cs.primary,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                      ),
                    InkWell(
                      key: Key('wallet_card_pockets_${wallet.id}'),
                      onTap: onManagePockets,
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: lc.surfaceSubtle,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: lc.borderSubtle),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.currency_exchange_rounded,
                              size: 13,
                              color: cs.primary,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              '多币种',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: cs.primary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _MiniMoneyCol extends StatelessWidget {
  final String label;
  final String amount;
  final Color? color;
  final bool alignEnd;

  const _MiniMoneyCol({
    required this.label,
    required this.amount,
    this.color,
    this.alignEnd = false,
  });

  @override
  Widget build(BuildContext context) {
    final lc = context.ledgerColors;
    return Column(
      crossAxisAlignment:
          alignEnd ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(fontSize: 11, color: lc.textSecondary)),
        const SizedBox(height: 2),
        MoneyText(
          amount,
          color: color,
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
        ),
      ],
    );
  }
}

class _WalletDetailPage extends StatefulWidget {
  final WalletItem wallet;
  final VoidCallback onEdit;
  final VoidCallback onAdjust;
  final VoidCallback onManagePockets;
  final VoidCallback onArchive;
  final VoidCallback onDelete;

  const _WalletDetailPage({
    required this.wallet,
    required this.onEdit,
    required this.onAdjust,
    required this.onManagePockets,
    required this.onArchive,
    required this.onDelete,
  });

  @override
  State<_WalletDetailPage> createState() => _WalletDetailPageState();
}

class _WalletDetailPageState extends State<_WalletDetailPage> {
  final _paneKey = GlobalKey<_WalletDetailPaneState>();

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final w = ctrl.walletById(widget.wallet.id) ?? widget.wallet;
    return Scaffold(
      appBar: AppBar(
        title: Text(w.name),
        actions: [
          IconButton(
            key: const Key('wallet_detail_refresh_btn'),
            tooltip: '刷新钱包详情',
            onPressed: () => _paneKey.currentState?.refresh(),
            icon: const Icon(Icons.refresh_rounded),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: _WalletDetailPane(
        key: _paneKey,
        wallet: w,
        onEdit: widget.onEdit,
        onAdjust: widget.onAdjust,
        onManagePockets: widget.onManagePockets,
        onArchive: widget.onArchive,
        onDelete: widget.onDelete,
      ),
    );
  }
}

class _WalletDetailPane extends StatefulWidget {
  final WalletItem wallet;
  final VoidCallback onEdit;
  final VoidCallback onAdjust;
  final VoidCallback onManagePockets;
  final VoidCallback onArchive;
  final VoidCallback onDelete;

  const _WalletDetailPane({
    super.key,
    required this.wallet,
    required this.onEdit,
    required this.onAdjust,
    required this.onManagePockets,
    required this.onArchive,
    required this.onDelete,
  });

  @override
  State<_WalletDetailPane> createState() => _WalletDetailPaneState();
}

class _WalletDetailPaneState extends State<_WalletDetailPane> {
  List<TransactionRecord> _txs = const [];
  bool _loading = true;
  int _lastRev = -1;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final rev = LedgerScope.of(context).dataRevision;
    if (_lastRev != rev) {
      _lastRev = rev;
      _loadHistory();
    }
  }

  @override
  void didUpdateWidget(covariant _WalletDetailPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.wallet.id != widget.wallet.id) {
      _loadHistory();
    }
  }

  Future<void> refresh() async {
    final ctrl = LedgerScope.of(context);
    await ctrl.refreshAll();
    if (!mounted) return;
    _lastRev = ctrl.dataRevision;
    await _loadHistory();
  }

  Future<void> _loadHistory() async {
    final ctrl = LedgerScope.of(context);
    setState(() => _loading = true);
    try {
      final raw = await ctrl.ledger.call('transactions.search', {
        'walletId': widget.wallet.id,
        'view': ctrl.view,
        'limit': 50,
      });
      final page = TransactionPageData.fromJson(raw);
      if (!mounted) return;
      setState(() {
        _txs = page.items;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final lc = context.ledgerColors;
    final cs = Theme.of(context).colorScheme;
    final w = ctrl.walletById(widget.wallet.id) ?? widget.wallet;

    return RefreshIndicator(
      onRefresh: refresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(20),
        children: [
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
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: (w.color != null
                                ? LedgerIcons.parseColor(w.color)
                                : (w.prepaid ? lc.prepaid : cs.primary))
                            .withValues(alpha: 0.13),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Center(
                        child: BrandIcon(
                          iconKey: w.icon,
                          fallbackType: w.type,
                          color: w.color != null
                              ? LedgerIcons.parseColor(w.color)
                              : (w.prepaid ? lc.prepaid : cs.primary),
                          size: 19,
                        ),
                      ),
                    ),
                    Text(
                      w.name,
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    TagBadge(
                      text: w.prepaid ? '不可提现余额账户' : '可提现余额账户',
                      color: w.prepaid ? lc.prepaid : cs.primary,
                    ),
                    if (w.type != 'merchant' &&
                        w.type != 'merchant_withdrawable')
                      TagBadge(
                        text: ctrl.walletTypeName(w.type),
                        color: lc.textSecondary,
                        background: lc.surfaceSubtle,
                      ),
                    if (w.balanceExpires != null)
                      () {
                        final exp = LedgerFormat.parseYmd(w.balanceExpires!);
                        final today = LedgerFormat.parseYmd(ctrl.effectiveToday);
                        final days = exp.difference(today).inDays;
                        if (days < 0) {
                          return TagBadge(
                            text: '余额已过期',
                            color: lc.expense,
                            background: lc.expenseContainer,
                          );
                        }
                        if (days <= 14) {
                          return TagBadge(
                            text: '余额 ${days < 0 ? 0 : days} 天后到期',
                            color: lc.warning,
                            background: lc.warningContainer,
                          );
                        }
                        return TagBadge(
                          text: '有效期 ${w.balanceExpires}',
                          color: lc.textSecondary,
                          background: lc.surfaceSubtle,
                        );
                      }(),
                  ],
                ),
                if (w.typeConflict) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: lc.warningContainer,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.warning_amber_rounded,
                            color: lc.warning, size: 18),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '历史钱包类型与当前资金性质不一致（当前按“${w.prepaid ? '不可提现余额账户' : '可提现余额账户'}”记账），请在编辑中修正为同性质类型。',
                            style: TextStyle(fontSize: 12, color: lc.warning),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                if (w.singleForeignPocket != null)
                  Wrap(
                    spacing: 10,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.end,
                    children: [
                      MoneyText(
                        w.singleForeignPocket!.balance.amount,
                        currency: w.singleForeignPocket!.currency,
                        digits: w.singleForeignPocket!.digits,
                        customSymbol: LedgerFormat.currencySymbol(
                          w.singleForeignPocket!.currency,
                        ).trim(),
                        shrinkDecimals: true,
                        color: w.prepaid ? lc.prepaid : cs.primary,
                        style: const TextStyle(
                            fontSize: 30, fontWeight: FontWeight.w800),
                      ),
                      if (w.singleForeignPocket!.cnyEquivalent != null)
                        Text(
                          '≈ ${LedgerFormat.money(w.singleForeignPocket!.cnyEquivalent!.amount)}',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: lc.textSecondary,
                          ),
                        ),
                    ],
                  )
                else if (w.prepaid)
                  MoneyText(
                    w.balance.amount,
                    shrinkDecimals: true,
                    color: lc.prepaid,
                    style: const TextStyle(
                        fontSize: 30, fontWeight: FontWeight.w800),
                  )
                else
                  Row(
                    children: [
                      Expanded(
                        child: _SummaryMetric(
                          label: '账户余额',
                          money: w.balance,
                        ),
                      ),
                      Expanded(
                        child: _SummaryMetric(
                          label: '待扣金额 (${w.pendingCount} 笔)',
                          money: w.pendingAmount,
                          color: w.pendingCount > 0
                              ? lc.warning
                              : lc.textSecondary,
                        ),
                      ),
                      Expanded(
                        child: _SummaryMetric(
                          label:
                              w.availableComplete ? '可用余额' : '可用余额（估算）',
                          money: w.availableBalance,
                          color: cs.primary,
                          prefix: w.availableComplete ? '' : '约 ',
                        ),
                      ),
                    ],
                  ),
                if (!w.availableComplete && w.unpricedPendingCount > 0) ...[
                  const SizedBox(height: 8),
                  Text(
                    '另有 ${w.unpricedPendingCount} 笔外币待扣未折算，可用余额为估算值',
                    style: TextStyle(
                      fontSize: 12,
                      color: lc.warning,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                Wrap(
                  spacing: 16,
                  runSpacing: 6,
                  children: [
                    Text(
                      '期初日期：${w.openingDate}',
                      style: TextStyle(fontSize: 12.5, color: lc.textSecondary),
                    ),
                    Text(
                      w.singleForeignPocket != null
                          ? '期初金额：${LedgerFormat.money(w.singleForeignPocket!.opening.amount, currency: w.singleForeignPocket!.currency, digits: w.singleForeignPocket!.digits, customSymbol: LedgerFormat.currencySymbol(w.singleForeignPocket!.currency).trim())}'
                          : '期初金额：${LedgerFormat.money(w.opening.amount)}',
                      style: TextStyle(fontSize: 12.5, color: lc.textSecondary),
                    ),
                    if (!w.prepaid)
                      Text(
                        '计入资产总览：${w.includeInAssets ? '是' : '否'}',
                        style:
                            TextStyle(fontSize: 12.5, color: lc.textSecondary),
                      ),
                    if (w.displaySubtitle.isNotEmpty)
                      Text(
                        w.displaySubtitle,
                        style:
                            TextStyle(fontSize: 12.5, color: lc.textSecondary),
                      ),
                    if (w.balanceExpires != null)
                      Text(
                        '余额有效期：${w.balanceExpires}',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: lc.textSecondary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                if (w.isMultiCurrency) ...[
                  Container(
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
                          '各币种余额（共 ${w.pockets.length} 种）',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: lc.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 8),
                        for (final p in w.pockets)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 3),
                            child: Row(
                              children: [
                                Text(
                                  p.currency,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const Spacer(),
                                MoneyText(
                                  p.balance.amount,
                                  currency: p.currency,
                                  digits: p.digits,
                                  customSymbol:
                                      LedgerFormat.currencySymbol(p.currency)
                                          .trim(),
                                  style: const TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                if (p.currency != 'CNY' &&
                                    p.cnyEquivalent != null) ...[
                                  const SizedBox(width: 6),
                                  Text(
                                    '≈${LedgerFormat.money(p.cnyEquivalent!.amount)}',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: lc.textSecondary,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                ],
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: widget.onEdit,
                      icon: const Icon(Icons.edit_outlined, size: 17),
                      label: const Text('编辑资料'),
                    ),
                    if (!w.archived && w.isMultiCurrency)
                      OutlinedButton.icon(
                        key: const Key('wallet_manage_pockets_btn'),
                        onPressed: widget.onManagePockets,
                        icon: const Icon(Icons.currency_exchange_rounded,
                            size: 17),
                        label: const Text('多币种余额'),
                      ),
                    if (!w.archived)
                      OutlinedButton.icon(
                        onPressed: widget.onAdjust,
                        icon: const Icon(Icons.tune_rounded, size: 17),
                        label: const Text('余额校正'),
                      ),
                    OutlinedButton.icon(
                      onPressed: widget.onArchive,
                      icon: Icon(
                        w.archived
                            ? Icons.unarchive_outlined
                            : Icons.archive_outlined,
                        size: 17,
                      ),
                      label: Text(w.archived ? '恢复钱包' : '归档'),
                    ),
                    OutlinedButton.icon(
                      onPressed: widget.onDelete,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: lc.expense,
                      ),
                      icon: const Icon(Icons.delete_outline_rounded, size: 17),
                      label: const Text('删除'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Text(
          '该账户已入账流水（${_txs.length} 笔）',
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 10),
        if (_loading)
          const Padding(
            padding: EdgeInsets.all(24),
            child: LoadingStateView(message: '加载钱包流水...'),
          )
        else if (_txs.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Center(
                child: Text(
                  '该钱包暂无关联交易流水',
                  style: TextStyle(color: lc.textSecondary),
                ),
              ),
            ),
          )
        else
          Card(
            child: Column(
              children: [
                for (int i = 0; i < _txs.length; i++) ...[
                  if (i > 0) const Divider(),
                  TransactionTile(
                    tx: _txs[i],
                    view: ctrl.view,
                    onTap: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) =>
                              TransactionDetailPage(transactionId: _txs[i].id),
                        ),
                      );
                    },
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _WalletCountrySpec {
  final String code;
  final String label;
  final String field1Label;
  final String field1Hint;
  final String field2Label;
  final String field2Hint;

  const _WalletCountrySpec({
    required this.code,
    required this.label,
    required this.field1Label,
    required this.field1Hint,
    required this.field2Label,
    required this.field2Hint,
  });
}

const List<_WalletCountrySpec> _kWalletCountries = [
  _WalletCountrySpec(
    code: 'CN',
    label: '中国大陆',
    field1Label: '银行账号（可选）',
    field1Hint: '如 6225 **** **** 8276',
    field2Label: '开户行（可选）',
    field2Hint: '如 招商银行上海分行',
  ),
  _WalletCountrySpec(
    code: 'HK',
    label: '中国香港',
    field1Label: '转数快 FPS ID / 账号（可选）',
    field1Hint: '如 1234567 或香港银行账号',
    field2Label: '银行编号 / SWIFT（可选）',
    field2Hint: '如 HSBCHKHHHKH',
  ),
  _WalletCountrySpec(
    code: 'EU',
    label: '欧盟 / 欧元区',
    field1Label: 'IBAN（可选）',
    field1Hint: '如 DE89 3704 0044 0532 0130 00',
    field2Label: 'BIC / SWIFT（可选）',
    field2Hint: '如 COBADEFFXXX',
  ),
  _WalletCountrySpec(
    code: 'GB',
    label: '英国',
    field1Label: 'Sort Code（可选）',
    field1Hint: '如 04-00-04',
    field2Label: 'Account Number（可选）',
    field2Hint: '8 位账号',
  ),
  _WalletCountrySpec(
    code: 'US',
    label: '美国',
    field1Label: 'Routing Number (ABA)（可选）',
    field1Hint: '9 位路由号',
    field2Label: 'Account Number（可选）',
    field2Hint: '美国银行账号',
  ),
  _WalletCountrySpec(
    code: 'JP',
    label: '日本',
    field1Label: '支店番号（可选）',
    field1Hint: '3 位支店编号',
    field2Label: '口座番号（可选）',
    field2Hint: '7 位账户号',
  ),
  _WalletCountrySpec(
    code: 'SG',
    label: '新加坡',
    field1Label: '银行账号（可选）',
    field1Hint: '如 DBS / OCBC 账号',
    field2Label: 'SWIFT / Bank Code（可选）',
    field2Hint: '如 DBSSSGSG',
  ),
  _WalletCountrySpec(
    code: 'CA',
    label: '加拿大',
    field1Label: 'Transit & Institution（可选）',
    field1Hint: '如 00001-003',
    field2Label: 'Account Number（可选）',
    field2Hint: '加拿大银行账号',
  ),
  _WalletCountrySpec(
    code: 'AU',
    label: '澳大利亚',
    field1Label: 'BSB（可选）',
    field1Hint: '6 位 BSB 编号',
    field2Label: 'Account Number（可选）',
    field2Hint: '澳洲银行账号',
  ),
  _WalletCountrySpec(
    code: 'OTHER',
    label: '其他国家 / 地区',
    field1Label: '账户号码 / IBAN（可选）',
    field1Hint: '填写账号或 IBAN',
    field2Label: 'SWIFT / BIC（可选）',
    field2Hint: '国际汇款代码',
  ),
];

_WalletCountrySpec _countrySpecFor(String code) {
  for (final c in _kWalletCountries) {
    if (c.code == code) return c;
  }
  return _kWalletCountries.first;
}

class _ExtraPocketDraft {
  String currency;
  final TextEditingController amountCtrl;

  _ExtraPocketDraft({required this.currency, String initialAmount = ''})
      : amountCtrl = TextEditingController(text: initialAmount);

  void dispose() => amountCtrl.dispose();
}

/// Wallet create / edit dialog driven strictly by `wallets.types`, `typeConflict`, and `canReconfigure`.
class _WalletEditorDialog extends StatefulWidget {
  final WalletItem? editing;

  const _WalletEditorDialog({this.editing});

  @override
  State<_WalletEditorDialog> createState() => _WalletEditorDialogState();
}

class _WalletEditorDialogState extends State<_WalletEditorDialog> {
  final _nameCtrl = TextEditingController();
  final _openingCtrl = TextEditingController();
  final _institutionCtrl = TextEditingController();
  final _aliasCtrl = TextEditingController();
  final _last4Ctrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _detail1Ctrl = TextEditingController();
  final _detail2Ctrl = TextEditingController();
  final _noteCtrl = TextEditingController();

  String _type = 'bank';
  String _country = 'CN';
  bool _customPrepaid = false;
  bool _rememberedIncludeInAssets = true;
  late String _openingDate;
  String? _balanceExpires;
  String _icon = 'bank';
  String _color = '#0F766E';
  bool _userPickedIcon = false;
  bool _userPickedColor = false;
  bool _userPickedCurrencyMode = false;

  bool _multiCurrencyMode = false;
  String _primaryCurrency = 'CNY';
  final List<_ExtraPocketDraft> _extraPockets = [];
  final Set<String> _removedEditPockets = {};
  final Set<String> _boundCategoryIds = {};

  bool _saving = false;
  String? _error;

  bool get _isEditing => widget.editing != null;
  bool get _canReconfigure => !_isEditing || widget.editing!.canReconfigure;

  @override
  void initState() {
    super.initState();
    _openingDate = LedgerFormat.dateYmd(DateTime.now());
    final e = widget.editing;
    if (e != null) {
      _nameCtrl.text = e.name;
      _openingCtrl.text =
          AmountTextField.isBlankOrZero(e.opening.amount) ? '' : e.opening.amount;
      _openingDate = e.openingDate;
      _balanceExpires = e.balanceExpires;
      _type = e.type;
      _country = (e.country != null && e.country!.isNotEmpty)
          ? e.country!
          : 'CN';
      _customPrepaid = e.prepaid;
      _rememberedIncludeInAssets = e.prepaid ? true : e.includeInAssets;
      _institutionCtrl.text = e.institution ?? '';
      _aliasCtrl.text = e.alias ?? '';
      _last4Ctrl.text = e.last4 ?? '';
      _phoneCtrl.text = e.phone ?? '';
      _detail1Ctrl.text = e.accountDetail ?? '';
      _detail2Ctrl.text = e.accountDetail2 ?? '';
      _noteCtrl.text = e.note ?? '';
      _icon = e.icon ?? e.type;
      _color = e.color ?? '#0F766E';
      _boundCategoryIds
        ..clear()
        ..addAll(e.boundCategoryIds);
      _userPickedIcon = true;
      _userPickedColor = true;
      _multiCurrencyMode = e.isMultiCurrency;
      if (e.singleForeignPocket != null) {
        final first = e.singleForeignPocket!;
        _primaryCurrency = first.currency;
        _openingCtrl.text = AmountTextField.isBlankOrZero(first.opening.amount)
            ? ''
            : first.opening.amount;
      } else if (e.isMultiCurrency) {
        // Default single-currency keep candidate if user collapses multi -> single
        final nonRemovable = e.pockets.where((p) => !p.canRemove).toList();
        _primaryCurrency = nonRemovable.isNotEmpty
            ? nonRemovable.first.currency
            : e.pockets.first.currency;
      }
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final ctrl = LedgerScope.of(context);
        if (ctrl.fixedToday != null && mounted) {
          setState(() => _openingDate = ctrl.fixedToday!);
        }
      });
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _openingCtrl.dispose();
    _institutionCtrl.dispose();
    _aliasCtrl.dispose();
    _last4Ctrl.dispose();
    _phoneCtrl.dispose();
    _detail1Ctrl.dispose();
    _detail2Ctrl.dispose();
    _noteCtrl.dispose();
    for (final p in _extraPockets) {
      p.dispose();
    }
    super.dispose();
  }

  void _onNameChanged(String v) {
    if (_isEditing || _userPickedIcon) return;
    final suggested = BrandIconCatalog.suggestIconForName(v);
    if (suggested != null && suggested != _icon) {
      final spec = BrandIconCatalog.byId(suggested);
      setState(() {
        _icon = suggested;
        if (!_userPickedColor && spec != null) {
          _color = spec.colorHex;
        }
      });
    }
  }

  bool _effectivePrepaid(LedgerController ctrl) {
    final def = ctrl.walletTypeDef(_type);
    if (def != null && def.prepaid != null) return def.prepaid!;
    if (_type == 'custom') return _customPrepaid;
    return widget.editing?.prepaid ?? false;
  }

  bool _needsReconfigure(LedgerController ctrl) {
    if (!_isEditing) return false;
    final e = widget.editing!;
    final natureChanged = _effectivePrepaid(ctrl) != e.prepaid;
    final dateChanged = _openingDate != e.openingDate;
    if (e.hideCny) {
      return natureChanged || dateChanged;
    }
    final currentOpening = AmountTextField.normalizeOrZero(_openingCtrl.text);
    final originalOpening = AmountTextField.normalizeOrZero(e.opening.amount);
    final openingChanged =
        _primaryCurrency == 'CNY' && currentOpening != originalOpening;
    return natureChanged || openingChanged || dateChanged;
  }

  List<String> _availableCurrencies(LedgerController ctrl) {
    final list = <String>['CNY'];
    for (final c in ctrl.currencies) {
      if (c.code != 'CNY' && !list.contains(c.code)) {
        list.add(c.code);
      }
    }
    return list;
  }

  void _addExtraPocket(LedgerController ctrl) {
    final all = _availableCurrencies(ctrl);
    final used = <String>{
      if (!_isEditing) _primaryCurrency,
      if (_isEditing)
        for (final p in widget.editing!.pockets)
          if (!_removedEditPockets.contains(p.currency)) p.currency,
      for (final e in _extraPockets) e.currency,
    };
    final next = all.where((c) => !used.contains(c)).firstOrNull;
    if (next == null) return;
    setState(() {
      _extraPockets.add(_ExtraPocketDraft(currency: next));
    });
  }

  void _setCurrencyMode(LedgerController ctrl, bool multi) {
    if (_multiCurrencyMode == multi) return;
    setState(() {
      _multiCurrencyMode = multi;
      _error = null;
      if (multi) {
        if (!_isEditing && _extraPockets.isEmpty) {
          _addExtraPocket(ctrl);
        } else if (_isEditing) {
          final activeExisting = widget.editing!.pockets
              .where((p) => !_removedEditPockets.contains(p.currency))
              .length;
          if (activeExisting + _extraPockets.length < 2) {
            _addExtraPocket(ctrl);
          }
        }
      } else {
        for (final p in _extraPockets) {
          p.dispose();
        }
        _extraPockets.clear();
        if (_isEditing && widget.editing!.pockets.isNotEmpty) {
          final locked =
              widget.editing!.pockets.where((p) => !p.canRemove).toList();
          if (locked.isNotEmpty) {
            _primaryCurrency = locked.first.currency;
          } else if (!widget.editing!.pockets
              .any((p) => p.currency == _primaryCurrency)) {
            _primaryCurrency = widget.editing!.pockets.first.currency;
          }
        }
      }
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      setState(() => _error = '请输入钱包名称');
      return;
    }
    final ctrl = LedgerScope.of(context);
    final effPrepaid = _effectivePrepaid(ctrl);
    final reconfigure = _needsReconfigure(ctrl);

    if (reconfigure) {
      if (!_canReconfigure) {
        setState(() => _error = '已有历史交易或待扣记录，不可更改资金性质或期初，余额变化请使用余额校正');
        return;
      }
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('确认变更账户配置？'),
          content: const Text(
            '该账户尚无历史流水或待扣记录，允许调整期初余额、期初日期或资金性质。确认后将以新规则生效。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('确认变更'),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final isBankCard = _type == 'bank';
      final isBankAccount = _type == 'bank_account';
      final isWechatOrAlipay = _type == 'wechat' || _type == 'alipay';
      final hasCountry = isBankCard || isBankAccount;

      final showInstitution = _type != 'cash';
      final args = <String, dynamic>{
        'operationId': EasyLedger.operationId(),
        'name': name,
        'type': _type,
        'icon': _icon,
        'color': _color,
        if (!effPrepaid) 'includeInAssets': _rememberedIncludeInAssets,
        'institution':
            showInstitution ? _institutionCtrl.text.trim() : '',
        if (_aliasCtrl.text.trim().isNotEmpty) 'alias': _aliasCtrl.text.trim(),
        'last4': isBankCard ? _last4Ctrl.text.trim() : '',
        'country': hasCountry ? _country : '',
        'phone': isWechatOrAlipay ? _phoneCtrl.text.trim() : '',
        'accountDetail': isBankAccount ? _detail1Ctrl.text.trim() : '',
        'accountDetail2': isBankAccount ? _detail2Ctrl.text.trim() : '',
        'note': _noteCtrl.text.trim(),
        'balanceExpires': _balanceExpires,
        'boundCategoryIds': _boundCategoryIds.toList(),
      };

      // Strictly follow backend rule:
      // - Fixed types: omit prepaid & withdrawable completely.
      // - custom: pass type + prepaid only.
      if (_type == 'custom') {
        args['prepaid'] = _customPrepaid;
      }

      // Compute CNY opening & pocket mutations for create / edit
      final pocketsToSave = <String, String>{};
      final pocketsToRemove = <String>[];
      String cnyOpeningAmount = '0.00';
      bool hideCnyOnCreate = false;

      if (!_isEditing) {
        if (_multiCurrencyMode && _extraPockets.isEmpty) {
          setState(() {
            _error = '多币种钱包至少需要选择 2 种币种';
            _saving = false;
          });
          return;
        }
        if (_primaryCurrency == 'CNY') {
          cnyOpeningAmount = _openingCtrl.text.trim().isEmpty
              ? '0.00'
              : _openingCtrl.text.trim();
        } else {
          pocketsToSave[_primaryCurrency] = _openingCtrl.text.trim().isEmpty
              ? '0.00'
              : _openingCtrl.text.trim();
          hideCnyOnCreate = true;
        }
        if (_multiCurrencyMode) {
          for (final ep in _extraPockets) {
            final amt = ep.amountCtrl.text.trim().isEmpty
                ? '0.00'
                : ep.amountCtrl.text.trim();
            if (ep.currency == 'CNY') {
              cnyOpeningAmount = amt;
              hideCnyOnCreate = false;
            } else {
              pocketsToSave[ep.currency] = amt;
            }
          }
        }
        args['opening'] = {
          'amount': cnyOpeningAmount,
          'currency': 'CNY',
        };
        args['openingDate'] = _openingDate;
        if (hideCnyOnCreate && pocketsToSave.isNotEmpty) {
          args['hideCny'] = true;
        }
      } else {
        final e = widget.editing!;
        args['id'] = e.id;
        args['expectedVersion'] = e.version;
        if (e.hideCny) {
          args['hideCny'] = true;
        }
        if (reconfigure) {
          args['reconfigure'] = true;
          if (!e.hideCny && _primaryCurrency == 'CNY') {
            args['opening'] = {
              'amount': _openingCtrl.text.trim().isEmpty
                  ? '0.00'
                  : _openingCtrl.text.trim(),
              'currency': 'CNY',
            };
          } else {
            args['opening'] = e.opening.toJson();
          }
          args['openingDate'] = _openingDate;
        }

        if (_multiCurrencyMode) {
          final keptCount = e.pockets
              .where((p) => !_removedEditPockets.contains(p.currency))
              .length;
          if (keptCount + _extraPockets.length < 2) {
            setState(() {
              _error = '多币种钱包至少需要保留或添加 2 种币种';
              _saving = false;
            });
            return;
          }
          for (final ep in _extraPockets) {
            pocketsToSave[ep.currency] = ep.amountCtrl.text.trim().isEmpty
                ? '0.00'
                : ep.amountCtrl.text.trim();
          }
          for (final code in _removedEditPockets) {
            pocketsToRemove.add(code);
          }
        } else {
          // Single-currency mode on edit:
          // 1) If collapsing from multi-currency -> single currency: remove other removable pockets
          if (e.pockets.length > 1) {
            final others =
                e.pockets.where((p) => p.currency != _primaryCurrency).toList();
            final blocked = others.where((p) => !p.canRemove).toList();
            if (blocked.isNotEmpty) {
              setState(() {
                _error =
                    '${blocked.map((b) => b.currency).join('、')} 仍有余额或流水，暂不可切回单币种';
                _saving = false;
              });
              return;
            }
            for (final o in others) {
              pocketsToRemove.add(o.currency);
            }
          } else if (e.pockets.length == 1 &&
              e.pockets.first.currency != _primaryCurrency &&
              _canReconfigure) {
            // Untouched single-currency wallet switching its single currency
            final prevCur = e.pockets.first.currency;
            final amt = _openingCtrl.text.trim().isEmpty
                ? '0.00'
                : _openingCtrl.text.trim();
            pocketsToSave[_primaryCurrency] = amt;
            pocketsToRemove.add(prevCur);
          } else if (e.singleForeignPocket != null && _canReconfigure) {
            // Update untouched single-foreign wallet opening if changed
            final curOpen = AmountTextField.normalizeOrZero(_openingCtrl.text);
            final origOpen = AmountTextField.normalizeOrZero(
              e.singleForeignPocket!.opening.amount,
            );
            if (curOpen != origOpen) {
              pocketsToSave[e.singleForeignPocket!.currency] = curOpen;
            }
          }
        }
      }

      var raw = await ctrl.ledger.call('wallets.save', args);
      var saved = WalletItem.fromJson(raw);

      // Save new/updated pockets first (so removing CNY or an old pocket succeeds cleanly!)
      for (final entry in pocketsToSave.entries) {
        raw = await ctrl.ledger.call('wallets.savePocket', {
          'walletId': saved.id,
          'expectedVersion': saved.version,
          'currency': entry.key,
          'opening': entry.value,
          'openingDate': _openingDate,
          'operationId': EasyLedger.operationId(),
        });
        saved = WalletItem.fromJson(raw);
      }

      for (final code in pocketsToRemove) {
        raw = await ctrl.ledger.call('wallets.removePocket', {
          'walletId': saved.id,
          'expectedVersion': saved.version,
          'currency': code,
          'operationId': EasyLedger.operationId(),
        });
        saved = WalletItem.fromJson(raw);
      }

      await ctrl.refreshAll();
      if (!mounted) return;
      Navigator.of(context).pop(saved);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = LedgerFormat.friendlyError(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _pickOpeningDate() async {
    final current = LedgerFormat.parseYmd(_openingDate);
    final picked = await showDatePicker(
      context: context,
      initialDate: current,
      firstDate: DateTime(2000),
      lastDate: DateTime(2035),
      locale: const Locale('zh', 'CN'),
    );
    if (picked != null && mounted) {
      setState(() => _openingDate = LedgerFormat.dateYmd(picked));
    }
  }

  Future<void> _pickBalanceExpires() async {
    final ctrl = LedgerScope.of(context);
    final base = _balanceExpires ?? ctrl.effectiveToday;
    final picked = await showDatePicker(
      context: context,
      initialDate: LedgerFormat.parseYmd(base),
      firstDate: DateTime(2000),
      lastDate: DateTime(2045),
      locale: const Locale('zh', 'CN'),
    );
    if (picked != null && mounted) {
      setState(() => _balanceExpires = LedgerFormat.dateYmd(picked));
    }
  }

  Widget _buildBoundCategoriesField(
    LedgerController ctrl,
    LedgerColors lc,
    ColorScheme cs,
  ) {
    final expenseTree = (ctrl.categories?.tree ?? const <CategoryNode>[])
        .where((c) => c.kind == 'expense')
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          key: const Key('wallet_bound_categories_field'),
          onTap: () => _pickBoundCategories(ctrl, expenseTree),
          borderRadius: BorderRadius.circular(12),
          child: InputDecorator(
            decoration: InputDecoration(
              labelText: '绑定支出分类（可选）',
              helperText: '绑定后，记一笔选择对应分类（含子分类）时才在支出账户中显示该钱包',
              suffixIcon: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_boundCategoryIds.isNotEmpty)
                    IconButton(
                      tooltip: '清除绑定分类',
                      visualDensity: VisualDensity.compact,
                      onPressed: () =>
                          setState(() => _boundCategoryIds.clear()),
                      icon: const Icon(Icons.close_rounded, size: 18),
                    ),
                  const Padding(
                    padding: EdgeInsets.only(right: 10),
                    child: Icon(Icons.category_outlined, size: 18),
                  ),
                ],
              ),
            ),
            child: _boundCategoryIds.isEmpty
                ? Text(
                    '不限制（所有支出分类均可见）',
                    style: TextStyle(color: lc.textSecondary, fontSize: 13.5),
                  )
                : Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final cid in _boundCategoryIds)
                        InputChip(
                          label: Text(
                            ctrl.categoryPath(cid),
                            style: const TextStyle(fontSize: 12),
                          ),
                          visualDensity: VisualDensity.compact,
                          onDeleted: () =>
                              setState(() => _boundCategoryIds.remove(cid)),
                        ),
                    ],
                  ),
          ),
        ),
      ],
    );
  }

  Future<void> _pickBoundCategories(
    LedgerController ctrl,
    List<CategoryNode> expenseTree,
  ) async {
    final temp = Set<String>.from(_boundCategoryIds);
    final applied = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(ctx).height * 0.72,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 0, 18, 8),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Text(
                          '选择绑定的支出分类',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      if (temp.isNotEmpty)
                        TextButton(
                          onPressed: () => setSheet(() => temp.clear()),
                          child: const Text('清空'),
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 0, 18, 8),
                  child: Text(
                    '留空表示通用钱包（所有分类均可见）；绑定父分类会自动覆盖其所有子分类。',
                    style: TextStyle(
                      fontSize: 12,
                      color: ctx.ledgerColors.textSecondary,
                    ),
                  ),
                ),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    children: [
                      for (final root in expenseTree) ...[
                        CheckboxListTile(
                          dense: true,
                          value: temp.contains(root.id),
                          title: Text(
                            root.name,
                            style: const TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 14,
                            ),
                          ),
                          onChanged: (v) => setSheet(() {
                            if (v == true) {
                              temp.add(root.id);
                            } else {
                              temp.remove(root.id);
                            }
                          }),
                        ),
                        for (final child in root.children)
                          Padding(
                            padding: const EdgeInsets.only(left: 24),
                            child: CheckboxListTile(
                              dense: true,
                              value: temp.contains(child.id),
                              title: Text(
                                child.name,
                                style: const TextStyle(fontSize: 13.5),
                              ),
                              subtitle: temp.contains(root.id)
                                  ? Text(
                                      '已由父分类“${root.name}”自动包含',
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: ctx.ledgerColors.textSecondary,
                                      ),
                                    )
                                  : null,
                              onChanged: (v) => setSheet(() {
                                if (v == true) {
                                  temp.add(child.id);
                                } else {
                                  temp.remove(child.id);
                                }
                              }),
                            ),
                          ),
                      ],
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 8, 18, 14),
                  child: SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: () => Navigator.of(ctx).pop(true),
                      child: Text(
                        temp.isEmpty ? '不限制分类' : '确认绑定 (${temp.length})',
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (applied == true && mounted) {
      setState(() {
        _boundCategoryIds
          ..clear()
          ..addAll(temp);
      });
    }
  }

  Widget _buildFloatingCurrencyGrid({
    required List<String> currencies,
    required String selected,
    required ValueChanged<String> onPick,
  }) {
    final cs = Theme.of(context).colorScheme;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(10),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final code in currencies)
            ChoiceChip(
              label: Text(
                '$code ${LedgerFormat.currencySymbol(code).trim()}',
                style: const TextStyle(fontSize: 12),
              ),
              selected: code == selected,
              visualDensity: VisualDensity.compact,
              selectedColor: cs.primary.withValues(alpha: 0.14),
              onSelected: (_) => onPick(code),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final lc = context.ledgerColors;
    final cs = Theme.of(context).colorScheme;

    final allTypes = ctrl.walletTypes.isNotEmpty
        ? ctrl.walletTypes
        : const [
            WalletTypeDef(type: 'bank', name: '银行卡', prepaid: false),
            WalletTypeDef(type: 'bank_account', name: '银行账户', prepaid: false),
            WalletTypeDef(type: 'cash', name: '现金', prepaid: false),
            WalletTypeDef(type: 'wechat', name: '微信', prepaid: false),
            WalletTypeDef(type: 'alipay', name: '支付宝', prepaid: false),
            WalletTypeDef(type: 'wise', name: 'Wise', prepaid: false),
            WalletTypeDef(type: 'paypal', name: 'PayPal', prepaid: false),
            WalletTypeDef(type: 'crypto_exchange', name: '交易所', prepaid: false),
            WalletTypeDef(type: 'crypto_card', name: 'U卡', prepaid: false),
            WalletTypeDef(type: 'custom', name: '自定义钱包', prepaid: null),
          ];

    // Hide redundant merchant / merchant_withdrawable types unless editing an existing wallet with that exact legacy type.
    final visibleTypes = allTypes.where((t) {
      if (t.type == 'merchant' || t.type == 'merchant_withdrawable') {
        return _isEditing && widget.editing!.type == t.type;
      }
      return true;
    }).toList();

    // When editing a locked wallet (canReconfigure == false), only allow same-nature types + custom.
    final allowedTypes = !_canReconfigure
        ? visibleTypes
            .where((t) =>
                t.isCustom ||
                t.prepaid == widget.editing!.prepaid ||
                t.type == widget.editing!.type)
            .toList()
        : visibleTypes;

    final effPrepaid = _effectivePrepaid(ctrl);
    final accent = LedgerIcons.parseColor(_color);
    final currencies = _availableCurrencies(ctrl);
    final isBankCard = _type == 'bank';
    final isBankAccount = _type == 'bank_account';
    final isWechatOrAlipay = _type == 'wechat' || _type == 'alipay';
    final hasCountry = isBankCard || isBankAccount;
    final countrySpec = _countrySpecFor(_country);
    final primaryDigits =
        ctrl.currencyByCode(_primaryCurrency)?.digits ??
            LedgerFormat.defaultDigits(_primaryCurrency);

    return AdaptiveFormScaffold(
      title: _isEditing ? '编辑钱包' : '新建钱包',
      body: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.all(20),
        children: [
          if (_isEditing && widget.editing!.typeConflict) ...[
            Container(
              padding: const EdgeInsets.all(10),
              margin: const EdgeInsets.only(bottom: 12),
              decoration: BoxDecoration(
                color: lc.warningContainer,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Icon(Icons.warning_amber_rounded,
                      color: lc.warning, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '历史类型与当前资金性质（${widget.editing!.prepaid ? '不可提现余额账户' : '可提现余额账户'}）不一致，建议修正为同性质类型。',
                      style: TextStyle(fontSize: 12, color: lc.warning),
                    ),
                  ),
                ],
              ),
            ),
          ],
          TextField(
            controller: _nameCtrl,
            onChanged: _onNameChanged,
            decoration: const InputDecoration(
              labelText: '钱包名称 *',
              hintText: '如 招商银行储蓄卡、土区 App Store、Steam',
            ),
          ),
          const SizedBox(height: 14),

          // Floating downward-anchored wallet type selector
          AnchoredDropdownField<String>(
            toggleKey: const Key('wallet_type_picker_toggle'),
            panelKey: const Key('wallet_type_picker_panel'),
            value: _type,
            decoration: const InputDecoration(labelText: '钱包类型'),
            options: [
              for (final t in allowedTypes)
                AnchoredOption(
                  key: Key('wallet_type_opt_${t.type}'),
                  value: t.type,
                  label: t.name,
                  leading: BrandIcon(
                    iconKey: t.type,
                    fallbackType: t.type,
                    color: t.type == _type ? accent : lc.textSecondary,
                    size: 18,
                  ),
                ),
            ],
            onChanged: (next) {
              if (next == null) return;
              final autoMulti = !_isEditing &&
                  !_userPickedCurrencyMode &&
                  const {'wise', 'crypto_exchange', 'crypto_card'}
                      .contains(next) &&
                  currencies.length >= 2;
              setState(() {
                _type = next;
                if (!_userPickedIcon) {
                  _icon = next;
                  final spec = BrandIconCatalog.byId(next);
                  if (!_userPickedColor && spec != null) {
                    _color = spec.colorHex;
                  }
                }
                if (next == 'custom' && !_canReconfigure) {
                  _customPrepaid = widget.editing!.prepaid;
                }
                _error = null;
              });
              if (autoMulti && !_multiCurrencyMode) {
                _setCurrencyMode(ctrl, true);
              }
            },
          ),
          const SizedBox(height: 12),

          if (_type == 'custom') ...[
            const Text(
              '资金性质',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<bool>(
                key: const Key('wallet_nature_selector'),
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: false, label: Text('可提现')),
                  ButtonSegment(value: true, label: Text('不可提现')),
                ],
                selected: {_customPrepaid},
                onSelectionChanged: _canReconfigure
                    ? (s) => setState(() => _customPrepaid = s.first)
                    : null,
                style: const ButtonStyle(
                  visualDensity: VisualDensity.compact,
                ),
              ),
            ),
          ] else ...[
            Container(
              width: double.infinity,
              padding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              decoration: BoxDecoration(
                color: effPrepaid
                    ? lc.prepaidContainer.withValues(alpha: 0.65)
                    : cs.primary.withValues(alpha: 0.07),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Icon(
                    effPrepaid
                        ? Icons.storefront_rounded
                        : Icons.account_balance_rounded,
                    size: 16,
                    color: effPrepaid ? lc.prepaid : cs.primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          effPrepaid ? '资金性质：不可提现余额账户' : '资金性质：可提现余额账户',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: effPrepaid ? lc.prepaid : cs.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (_type == 'crypto_card') ...[
                          const SizedBox(height: 3),
                          Text(
                            '仅独立充值的 U卡需建钱包；直接扣交易所余额的 U卡请在「支付渠道」中绑定到交易所钱包。',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: lc.textSecondary,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],

          if (!effPrepaid) ...[
            const SizedBox(height: 6),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('计入可提现余额总览'),
              value: _rememberedIncludeInAssets,
              onChanged: (v) =>
                  setState(() => _rememberedIncludeInAssets = v),
            ),
          ],

          const SizedBox(height: 12),

          // Currency mode selector: 单币种 vs 多币种
          const Text(
            '币种模式',
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: SegmentedButton<bool>(
              key: const Key('wallet_currency_mode_selector'),
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: false, label: Text('单币种')),
                ButtonSegment(value: true, label: Text('多币种')),
              ],
              selected: {_multiCurrencyMode},
              onSelectionChanged: (s) {
                _userPickedCurrencyMode = true;
                _setCurrencyMode(ctrl, s.first);
              },
              style: const ButtonStyle(
                visualDensity: VisualDensity.compact,
              ),
            ),
          ),
          const SizedBox(height: 12),

          // Currency & opening balance configuration
          if (!_isEditing) ...[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AnchoredPopover(
                  minWidth: 260,
                  maxHeight: 220,
                  anchorBuilder: (ctx, isOpen, toggle) => InkWell(
                    key: const Key('wallet_primary_currency_toggle'),
                    onTap: toggle,
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      height: 54,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        color: lc.surfaceSubtle,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: isOpen ? cs.primary : lc.borderSubtle,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _primaryCurrency,
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              color: cs.primary,
                            ),
                          ),
                          const SizedBox(width: 2),
                          Icon(
                            isOpen
                                ? Icons.keyboard_arrow_up_rounded
                                : Icons.keyboard_arrow_down_rounded,
                            size: 18,
                            color: cs.primary,
                          ),
                        ],
                      ),
                    ),
                  ),
                  panelBuilder: (ctx, close) => _buildFloatingCurrencyGrid(
                    currencies: currencies,
                    selected: _primaryCurrency,
                    onPick: (code) {
                      setState(() {
                        _primaryCurrency = code;
                        _extraPockets.removeWhere((p) => p.currency == code);
                      });
                      close();
                    },
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: AmountTextField(
                    controller: _openingCtrl,
                    enabled: true,
                    allowSigned: !effPrepaid,
                    maxDecimals: primaryDigits,
                    labelText: '期初余额',
                    hintText: '0.00',
                    prefixText:
                        '${LedgerFormat.currencySymbol(_primaryCurrency).trim()} ',
                  ),
                ),
              ],
            ),
            if (_multiCurrencyMode) ...[
              for (int i = 0; i < _extraPockets.length; i++) ...[
                const SizedBox(height: 10),
                Row(
                  children: [
                    AnchoredPopover(
                      minWidth: 260,
                      maxHeight: 220,
                      anchorBuilder: (ctx, isOpen, toggle) => InkWell(
                        onTap: toggle,
                        borderRadius: BorderRadius.circular(10),
                        child: Container(
                          height: 48,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          decoration: BoxDecoration(
                            color: lc.surfaceSubtle,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: isOpen ? cs.primary : lc.borderSubtle,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                _extraPockets[i].currency,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13,
                                ),
                              ),
                              Icon(
                                isOpen
                                    ? Icons.keyboard_arrow_up_rounded
                                    : Icons.keyboard_arrow_down_rounded,
                                size: 16,
                              ),
                            ],
                          ),
                        ),
                      ),
                      panelBuilder: (ctx, close) => _buildFloatingCurrencyGrid(
                        currencies: currencies
                            .where((c) =>
                                c == _extraPockets[i].currency ||
                                (c != _primaryCurrency &&
                                    !_extraPockets
                                        .any((p) => p.currency == c)))
                            .toList(),
                        selected: _extraPockets[i].currency,
                        onPick: (code) {
                          setState(() => _extraPockets[i].currency = code);
                          close();
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: AmountTextField(
                        controller: _extraPockets[i].amountCtrl,
                        allowSigned: !effPrepaid,
                        isDense: true,
                        maxDecimals: ctrl
                                .currencyByCode(_extraPockets[i].currency)
                                ?.digits ??
                            LedgerFormat.defaultDigits(
                                _extraPockets[i].currency),
                        labelText: '${_extraPockets[i].currency} 期初余额',
                        hintText: '0.00',
                        prefixText:
                            '${LedgerFormat.currencySymbol(_extraPockets[i].currency).trim()} ',
                      ),
                    ),
                    ConfirmButton(
                      iconOnly: true,
                      compact: true,
                      label: '移除该币种',
                      confirmLabel: '确认移除？',
                      tooltip: '移除该币种',
                      icon: Icons.close_rounded,
                      idleColor: lc.textSecondary,
                      onPressed: () {
                        setState(() {
                          final removed = _extraPockets.removeAt(i);
                          removed.dispose();
                        });
                      },
                    ),
                  ],
                ),
              ],
              if (currencies.length > 1 + _extraPockets.length) ...[
                const SizedBox(height: 6),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    key: const Key('wallet_add_extra_currency_btn'),
                    onPressed: () => _addExtraPocket(ctrl),
                    icon: const Icon(Icons.add_rounded, size: 17),
                    label: const Text('添加更多币种'),
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                    ),
                  ),
                ),
              ],
            ],
          ] else ...[
            // Editing an existing wallet
            if (!_multiCurrencyMode) ...[
              if (widget.editing!.pockets.length > 1) ...[
                // Collapsing existing multi-currency wallet -> single currency
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: lc.surfaceSubtle,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: lc.borderSubtle),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        '选择要保留的单一币种（其余零余额币种将在保存时移除）',
                        style: TextStyle(
                            fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final p in widget.editing!.pockets)
                            ChoiceChip(
                              label: Text(
                                '${p.currency} ${LedgerFormat.money(p.balance.amount, currency: p.currency, digits: p.digits, customSymbol: LedgerFormat.currencySymbol(p.currency).trim())}',
                                style: const TextStyle(fontSize: 12),
                              ),
                              selected: _primaryCurrency == p.currency,
                              visualDensity: VisualDensity.compact,
                              onSelected: (_) => setState(
                                () => _primaryCurrency = p.currency,
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ] else ...[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AnchoredPopover(
                      minWidth: 260,
                      maxHeight: 220,
                      anchorBuilder: (ctx, isOpen, toggle) => InkWell(
                        key: const Key('wallet_primary_currency_toggle'),
                        onTap: _canReconfigure ? toggle : null,
                        borderRadius: BorderRadius.circular(12),
                        child: Container(
                          height: 54,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          decoration: BoxDecoration(
                            color: lc.surfaceSubtle,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: isOpen ? cs.primary : lc.borderSubtle,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                _primaryCurrency,
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: _canReconfigure
                                      ? cs.primary
                                      : lc.textSecondary,
                                ),
                              ),
                              if (_canReconfigure) ...[
                                const SizedBox(width: 2),
                                Icon(
                                  isOpen
                                      ? Icons.keyboard_arrow_up_rounded
                                      : Icons.keyboard_arrow_down_rounded,
                                  size: 18,
                                  color: cs.primary,
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                      panelBuilder: (ctx, close) => _buildFloatingCurrencyGrid(
                        currencies: currencies,
                        selected: _primaryCurrency,
                        onPick: (code) {
                          setState(() => _primaryCurrency = code);
                          close();
                        },
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: AmountTextField(
                        controller: _openingCtrl,
                        enabled: _canReconfigure,
                        allowSigned: !effPrepaid,
                        maxDecimals: primaryDigits,
                        labelText: '期初余额',
                        hintText: '0.00',
                        prefixText:
                            '${LedgerFormat.currencySymbol(_primaryCurrency).trim()} ',
                        helperText:
                            !_canReconfigure ? '已有记录，调整余额请使用余额校正' : null,
                      ),
                    ),
                  ],
                ),
              ],
            ] else ...[
              // Editing wallet in Multi-Currency mode: show existing pockets + add new ones
              Container(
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
                      '已有币种',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: lc.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final p in widget.editing!.pockets)
                          if (!_removedEditPockets.contains(p.currency))
                            Chip(
                              label: Text(
                                '${p.currency} ${LedgerFormat.money(p.balance.amount, currency: p.currency, digits: p.digits, customSymbol: LedgerFormat.currencySymbol(p.currency).trim())}',
                                style: const TextStyle(fontSize: 12),
                              ),
                              visualDensity: VisualDensity.compact,
                              onDeleted: p.canRemove
                                  ? () => setState(
                                        () =>
                                            _removedEditPockets.add(p.currency),
                                      )
                                  : null,
                            ),
                      ],
                    ),
                  ],
                ),
              ),
              for (int i = 0; i < _extraPockets.length; i++) ...[
                const SizedBox(height: 10),
                Row(
                  children: [
                    AnchoredPopover(
                      minWidth: 260,
                      maxHeight: 220,
                      anchorBuilder: (ctx, isOpen, toggle) => InkWell(
                        onTap: toggle,
                        borderRadius: BorderRadius.circular(10),
                        child: Container(
                          height: 48,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          decoration: BoxDecoration(
                            color: lc.surfaceSubtle,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: isOpen ? cs.primary : lc.borderSubtle,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                _extraPockets[i].currency,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13,
                                ),
                              ),
                              Icon(
                                isOpen
                                    ? Icons.keyboard_arrow_up_rounded
                                    : Icons.keyboard_arrow_down_rounded,
                                size: 16,
                              ),
                            ],
                          ),
                        ),
                      ),
                      panelBuilder: (ctx, close) => _buildFloatingCurrencyGrid(
                        currencies: currencies
                            .where((c) =>
                                c == _extraPockets[i].currency ||
                                (!widget.editing!.pockets.any((p) =>
                                        p.currency == c &&
                                        !_removedEditPockets
                                            .contains(p.currency)) &&
                                    !_extraPockets
                                        .any((p) => p.currency == c)))
                            .toList(),
                        selected: _extraPockets[i].currency,
                        onPick: (code) {
                          setState(() => _extraPockets[i].currency = code);
                          close();
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: AmountTextField(
                        controller: _extraPockets[i].amountCtrl,
                        allowSigned: !effPrepaid,
                        isDense: true,
                        maxDecimals: ctrl
                                .currencyByCode(_extraPockets[i].currency)
                                ?.digits ??
                            LedgerFormat.defaultDigits(
                                _extraPockets[i].currency),
                        labelText: '${_extraPockets[i].currency} 期初余额',
                        hintText: '0.00',
                        prefixText:
                            '${LedgerFormat.currencySymbol(_extraPockets[i].currency).trim()} ',
                      ),
                    ),
                    ConfirmButton(
                      iconOnly: true,
                      compact: true,
                      label: '移除该币种',
                      confirmLabel: '确认移除？',
                      tooltip: '移除该币种',
                      icon: Icons.close_rounded,
                      idleColor: lc.textSecondary,
                      onPressed: () {
                        setState(() {
                          final removed = _extraPockets.removeAt(i);
                          removed.dispose();
                        });
                      },
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: const Key('wallet_add_extra_currency_btn'),
                  onPressed: () => _addExtraPocket(ctrl),
                  icon: const Icon(Icons.add_rounded, size: 17),
                  label: const Text('添加币种'),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                  ),
                ),
              ),
            ],
          ],

          const SizedBox(height: 14),
          InkWell(
            onTap: _canReconfigure ? _pickOpeningDate : null,
            borderRadius: BorderRadius.circular(12),
            child: InputDecorator(
              decoration: InputDecoration(
                labelText: '期初日期',
                enabled: _canReconfigure,
                suffixIcon:
                    const Icon(Icons.calendar_today_rounded, size: 18),
              ),
              child: Text(_openingDate),
            ),
          ),
          const SizedBox(height: 14),
          InkWell(
            key: const Key('wallet_balance_expires_field'),
            onTap: _pickBalanceExpires,
            borderRadius: BorderRadius.circular(12),
            child: InputDecorator(
              decoration: InputDecoration(
                labelText: '余额有效期（可选）',
                suffixIcon: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_balanceExpires != null)
                      IconButton(
                        tooltip: '清除余额有效期',
                        visualDensity: VisualDensity.compact,
                        onPressed: () => setState(() => _balanceExpires = null),
                        icon: const Icon(Icons.close_rounded, size: 18),
                      ),
                    const Padding(
                      padding: EdgeInsets.only(right: 10),
                      child: Icon(Icons.calendar_today_rounded, size: 18),
                    ),
                  ],
                ),
              ),
              child: Text(
                _balanceExpires ?? '未设置',
                style: TextStyle(
                  color: _balanceExpires == null ? lc.textSecondary : null,
                ),
              ),
            ),
          ),

          // Country selector for bank & bank_account (floating downward popover)
          if (hasCountry) ...[
            const SizedBox(height: 14),
            AnchoredDropdownField<String>(
              toggleKey: const Key('wallet_country_picker_toggle'),
              panelKey: const Key('wallet_country_picker_panel'),
              value: _country,
              decoration: const InputDecoration(labelText: '国家 / 地区'),
              options: [
                for (final c in _kWalletCountries)
                  AnchoredOption(
                    key: Key('wallet_country_opt_${c.code}'),
                    value: c.code,
                    label: '${c.label} (${c.code})',
                  ),
              ],
              onChanged: (next) {
                if (next == null) return;
                setState(() => _country = next);
              },
            ),
          ],

          // Type-specific optional metadata fields
          if (_type != 'cash') ...[
            const SizedBox(height: 14),
            TextField(
              controller: _institutionCtrl,
              decoration: InputDecoration(
                labelText: isBankCard
                    ? '发卡行（可选）'
                    : (isBankAccount ? '银行名称（可选）' : '机构 / 平台（可选）'),
                hintText: isBankCard || isBankAccount
                    ? '如 招商银行、HSBC、N26'
                    : '如 Apple、Valve、上海交通卡',
              ),
            ),
          ],

          if (isBankCard) ...[
            const SizedBox(height: 14),
            TextField(
              key: const Key('wallet_last4_field'),
              controller: _last4Ctrl,
              decoration: const InputDecoration(
                labelText: '尾号（可选）',
                hintText: '后 4 位卡号',
              ),
            ),
          ],

          if (isBankAccount) ...[
            const SizedBox(height: 14),
            TextField(
              key: const Key('wallet_account_detail1_field'),
              controller: _detail1Ctrl,
              decoration: InputDecoration(
                labelText: countrySpec.field1Label,
                hintText: countrySpec.field1Hint,
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              key: const Key('wallet_account_detail2_field'),
              controller: _detail2Ctrl,
              decoration: InputDecoration(
                labelText: countrySpec.field2Label,
                hintText: countrySpec.field2Hint,
              ),
            ),
          ],

          if (isWechatOrAlipay) ...[
            const SizedBox(height: 14),
            TextField(
              key: const Key('wallet_phone_field'),
              controller: _phoneCtrl,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(
                labelText: '手机号（可选）',
                hintText: '绑定手机号，便于区分多个账号',
              ),
            ),
          ],

          const SizedBox(height: 14),

          // Icon picker (floating downward popover)
          AnchoredPopover(
            maxHeight: 310,
            anchorBuilder: (ctx, isOpen, toggle) => InkWell(
              key: const Key('wallet_icon_picker_toggle'),
              onTap: toggle,
              borderRadius: BorderRadius.circular(12),
              child: InputDecorator(
                isFocused: isOpen,
                decoration: InputDecoration(
                  labelText: '图标',
                  suffixIcon: Icon(
                    isOpen
                        ? Icons.keyboard_arrow_up_rounded
                        : Icons.keyboard_arrow_down_rounded,
                  ),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Center(
                        child: BrandIcon(
                          iconKey: _icon,
                          fallbackType: _type,
                          color: accent,
                          size: 18,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        BrandIconCatalog.byId(_icon)?.label ??
                            ctrl.walletTypeName(_type),
                        style: const TextStyle(fontWeight: FontWeight.w500),
                      ),
                    ),
                    Text(
                      isOpen ? '收起' : '更换',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: cs.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            panelBuilder: (ctx, close) => SingleChildScrollView(
              padding: const EdgeInsets.all(10),
              child: BrandIconPicker(
                selectedKey: _icon,
                onSelected: (spec) {
                  setState(() {
                    _icon = spec.id;
                    _userPickedIcon = true;
                    if (!_userPickedColor) {
                      _color = spec.colorHex;
                    }
                  });
                  close();
                },
              ),
            ),
          ),

          const SizedBox(height: 14),
          const Text(
            '色标',
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final c in LedgerIcons.palette)
                GestureDetector(
                  onTap: () => setState(() {
                    _color = LedgerIcons.toHex(c);
                    _userPickedColor = true;
                  }),
                  child: Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: c,
                      shape: BoxShape.circle,
                      border: _color == LedgerIcons.toHex(c)
                          ? Border.all(
                              color: Theme.of(context).colorScheme.onSurface,
                              width: 2.5,
                            )
                          : null,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 14),
          _buildBoundCategoriesField(ctrl, lc, cs),
          const SizedBox(height: 14),
          TextField(
            controller: _noteCtrl,
            decoration: const InputDecoration(labelText: '备注'),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(
              _error!,
              style: TextStyle(color: lc.expense, fontSize: 13),
            ),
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
          child: Text(_saving ? '保存中...' : '保存'),
        ),
      ],
    );
  }
}
