import 'package:easy_ledger/easy_ledger.dart';
import 'package:material_ui/material_ui.dart';
import '../models/ledger_models.dart';
import '../state/ledger_controller.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../widgets/app_toast.dart';
import '../widgets/money_text.dart';
import '../widgets/state_views.dart';
import '../widgets/transaction_detail_pane.dart';
import '../widgets/transaction_tile.dart';

class TrashPage extends StatefulWidget {
  const TrashPage({super.key});

  @override
  State<TrashPage> createState() => _TrashPageState();
}

class _TrashPageState extends State<TrashPage> {
  List<TransactionRecord> _txItems = const [];
  List<WalletItem> _walletItems = const [];
  int _txTotalCount = 0;
  bool _loading = true;
  Object? _error;
  int _lastRev = -1;
  String _tab = 'all'; // all | transactions | wallets

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final rev = LedgerScope.of(context).dataRevision;
    if (_lastRev != rev) {
      _lastRev = rev;
      _load();
    }
  }

  Future<void> _load() async {
    final ctrl = LedgerScope.of(context);
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await Future.wait([
        ctrl.ledger.call('trash.list', {'limit': 50}),
        ctrl.fetchTrashedWallets(),
      ]);
      final txPage = TransactionPageData.fromJson(results[0] as Json);
      final wallets = results[1] as List<WalletItem>;
      if (!mounted) return;
      setState(() {
        _txItems = txPage.items;
        _txTotalCount = txPage.totalCount;
        _walletItems = wallets;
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

  Future<void> _restoreTx(TransactionRecord tx) async {
    final ctrl = LedgerScope.of(context);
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
      if (!mounted) return;
      if (restored.undoOperationId != null) {
        AppToast.showUndoable(
          context,
          '已恢复“${tx.displayTitle}”',
          onUndo: () async {
            await ctrl.undoOperation(restored.undoOperationId!);
            if (mounted) await _load();
          },
        );
      } else {
        AppToast.show(context, '已恢复“${tx.displayTitle}”');
      }
    } catch (e) {
      if (!mounted) return;
      AppToast.show(context, LedgerFormat.friendlyError(e),
          tone: ToastTone.error);
    }
  }

  Future<void> _purgeTx(TransactionRecord tx) async {
    final ok = await _confirmPurge(
      title: '彻底删除这笔交易？',
      content: '彻底删除“${tx.displayTitle}”后将无法恢复。',
    );
    if (!ok || !mounted) return;
    final ctrl = LedgerScope.of(context);
    try {
      final undoOpId = await ctrl.purgeTransaction(tx);
      if (!mounted) return;
      await _load();
      if (!mounted) return;
      if (undoOpId != null) {
        AppToast.showUndoable(
          context,
          '已彻底删除交易',
          undoFeedback: '已还原至回收站',
          onUndo: () async {
            await ctrl.undoRawOperation(undoOpId);
            if (mounted) await _load();
          },
        );
      } else {
        AppToast.show(context, '已彻底删除交易');
      }
    } catch (e) {
      if (!mounted) return;
      AppToast.show(context, LedgerFormat.friendlyError(e),
          tone: ToastTone.error);
    }
  }

  Future<void> _restoreWallet(WalletItem w) async {
    final ctrl = LedgerScope.of(context);
    try {
      final restored = await ctrl.restoreWallet(w);
      if (!mounted) return;
      await _load();
      if (!mounted) return;
      AppToast.showUndoable(
        context,
        '已恢复钱包“${w.name}”',
        onUndo: () async {
          await ctrl.deleteWallet(restored);
          if (mounted) await _load();
        },
      );
    } catch (e) {
      if (!mounted) return;
      AppToast.show(context, LedgerFormat.friendlyError(e),
          tone: ToastTone.error);
    }
  }

  Future<void> _purgeWallet(WalletItem w) async {
    final ok = await _confirmPurge(
      title: '彻底删除这个钱包？',
      content: '彻底删除钱包“${w.name}”后将无法恢复。',
    );
    if (!ok || !mounted) return;
    final ctrl = LedgerScope.of(context);
    try {
      final undoOpId = await ctrl.purgeWallet(w);
      if (!mounted) return;
      await _load();
      if (!mounted) return;
      if (undoOpId != null) {
        AppToast.showUndoable(
          context,
          '已彻底删除钱包“${w.name}”',
          undoFeedback: '已还原钱包至回收站',
          onUndo: () async {
            await ctrl.undoRawOperation(undoOpId);
            if (mounted) await _load();
          },
        );
      } else {
        AppToast.show(context, '已彻底删除钱包“${w.name}”');
      }
    } catch (e) {
      if (!mounted) return;
      AppToast.show(context, LedgerFormat.friendlyError(e),
          tone: ToastTone.error);
    }
  }

  Future<void> _emptyTrash() async {
    final ok = await _confirmPurge(
      title: '清空回收站？',
      content: '将清除回收站内所有已删交易及无关联记录的钱包（清除后仍可通过顶部提示立即撤销）。',
      confirmLabel: '确认清空',
    );
    if (!ok || !mounted) return;
    final ctrl = LedgerScope.of(context);
    try {
      final res = await ctrl.emptyTrash();
      if (!mounted) return;
      await _load();
      if (!mounted) return;
      final msg = res.skippedWallets > 0
          ? '已清理 ${res.purgedTransactions + res.purgedWallets} 项，${res.skippedWallets} 个钱包仍有未删关联记录'
          : '回收站已清空';
      if (res.undoOperationId != null) {
        AppToast.showUndoable(
          context,
          msg,
          undoFeedback: '已撤销清空并还原回收站',
          onUndo: () async {
            await ctrl.undoRawOperation(res.undoOperationId!);
            if (mounted) await _load();
          },
        );
      } else {
        AppToast.show(
          context,
          msg,
          tone: res.skippedWallets > 0 ? ToastTone.warning : ToastTone.success,
        );
      }
    } catch (e) {
      if (!mounted) return;
      AppToast.show(context, LedgerFormat.friendlyError(e),
          tone: ToastTone.error);
    }
  }

  Future<bool> _confirmPurge({
    required String title,
    required String content,
    String confirmLabel = '彻底删除',
  }) async {
    final lc = context.ledgerColors;
    final res = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(content),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(backgroundColor: lc.expense),
            child: Text(confirmLabel),
          ),
        ],
      ),
    );
    return res == true;
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final lc = context.ledgerColors;
    final cs = Theme.of(context).colorScheme;
    final total = _txTotalCount + _walletItems.length;
    final showTxs = _tab == 'all' || _tab == 'transactions';
    final showWallets = _tab == 'all' || _tab == 'wallets';

    return Scaffold(
      appBar: AppBar(
        title: Text('回收站${total > 0 ? '（$total）' : ''}'),
        actions: [
          if (total > 0)
            TextButton.icon(
              onPressed: _loading ? null : _emptyTrash,
              icon: Icon(Icons.delete_sweep_rounded,
                  size: 18, color: lc.expense),
              label: Text('清空', style: TextStyle(color: lc.expense)),
            ),
          IconButton(
            tooltip: '刷新回收站',
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh_rounded),
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: _loading
          ? const LoadingStateView(message: '正在读取回收站...')
          : _error != null
              ? ErrorStateCard(error: _error!, onRetry: _load)
              : total == 0
                  ? const EmptyStateCard(
                      icon: Icons.delete_outline_rounded,
                      title: '回收站为空',
                      subtitle: '已删除的交易和钱包会保留在这里，可恢复或彻底删除。',
                    )
                  : Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 880),
                        child: RefreshIndicator(
                          onRefresh: () async {
                            await ctrl.refreshAll();
                            if (mounted) await _load();
                          },
                          child: ListView(
                            physics: const AlwaysScrollableScrollPhysics(),
                            padding: const EdgeInsets.all(18),
                            children: [
                            if (_txItems.isNotEmpty &&
                                _walletItems.isNotEmpty) ...[
                              Align(
                                alignment: Alignment.centerLeft,
                                child: SegmentedButton<String>(
                                  segments: [
                                    ButtonSegment(
                                      value: 'all',
                                      label: Text('全部 ($total)'),
                                    ),
                                    ButtonSegment(
                                      value: 'transactions',
                                      label: Text('交易 ($_txTotalCount)'),
                                    ),
                                    ButtonSegment(
                                      value: 'wallets',
                                      label: Text('钱包 (${_walletItems.length})'),
                                    ),
                                  ],
                                  selected: {_tab},
                                  onSelectionChanged: (s) =>
                                      setState(() => _tab = s.first),
                                  style: const ButtonStyle(
                                    visualDensity: VisualDensity.compact,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 14),
                            ],
                            if (showWallets && _walletItems.isNotEmpty) ...[
                              Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: Text(
                                  '已删除钱包 (${_walletItems.length})',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: lc.textSecondary,
                                  ),
                                ),
                              ),
                              Card(
                                child: Column(
                                  children: [
                                    for (int i = 0;
                                        i < _walletItems.length;
                                        i++) ...[
                                      if (i > 0) const Divider(),
                                      _TrashedWalletRow(
                                        wallet: _walletItems[i],
                                        typeName: ctrl
                                            .walletTypeName(_walletItems[i].type),
                                        cs: cs,
                                        lc: lc,
                                        onRestore: () =>
                                            _restoreWallet(_walletItems[i]),
                                        onPurge: () =>
                                            _purgeWallet(_walletItems[i]),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              const SizedBox(height: 18),
                            ],
                            if (showTxs && _txItems.isNotEmpty) ...[
                              Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: Text(
                                  '已删除交易 ($_txTotalCount)',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: lc.textSecondary,
                                  ),
                                ),
                              ),
                              Card(
                                child: Column(
                                  children: [
                                    for (int i = 0;
                                        i < _txItems.length;
                                        i++) ...[
                                      if (i > 0) const Divider(),
                                      Row(
                                        children: [
                                          Expanded(
                                            child: TransactionTile(
                                              tx: _txItems[i],
                                              view: ctrl.view,
                                              onTap: () {
                                                Navigator.of(context).push(
                                                  MaterialPageRoute(
                                                    builder: (_) =>
                                                        TransactionDetailPage(
                                                      transactionId:
                                                          _txItems[i].id,
                                                    ),
                                                  ),
                                                );
                                              },
                                            ),
                                          ),
                                          IconButton(
                                            tooltip: '恢复',
                                            onPressed: () =>
                                                _restoreTx(_txItems[i]),
                                            icon: Icon(Icons.restore_rounded,
                                                color: cs.primary),
                                          ),
                                          IconButton(
                                            tooltip: '彻底删除',
                                            onPressed: () =>
                                                _purgeTx(_txItems[i]),
                                            icon: Icon(
                                                Icons.delete_forever_rounded,
                                                color: lc.expense),
                                          ),
                                          const SizedBox(width: 6),
                                        ],
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ],
                          ],
                          ),
                        ),
                      ),
                    ),
    );
  }
}

class _TrashedWalletRow extends StatelessWidget {
  final WalletItem wallet;
  final String typeName;
  final ColorScheme cs;
  final LedgerColors lc;
  final VoidCallback onRestore;
  final VoidCallback onPurge;

  const _TrashedWalletRow({
    required this.wallet,
    required this.typeName,
    required this.cs,
    required this.lc,
    required this.onRestore,
    required this.onPurge,
  });

  @override
  Widget build(BuildContext context) {
    final accent = wallet.color != null
        ? LedgerIcons.parseColor(wallet.color)
        : (wallet.prepaid ? lc.prepaid : cs.primary);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.13),
              borderRadius: BorderRadius.circular(11),
            ),
            child: Icon(
              LedgerIcons.forWallet(wallet.icon, wallet.type),
              color: accent,
              size: 19,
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
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (!wallet.canPurge)
                      TagBadge(
                        text: '含 ${wallet.linkedRecordCount} 笔关联记录',
                        color: lc.warning,
                        background: lc.warningContainer,
                      ),
                  ],
                ),
                const SizedBox(height: 3),
                Row(
                  children: [
                    Text(
                      '$typeName · 余额 ',
                      style: TextStyle(fontSize: 12, color: lc.textSecondary),
                    ),
                    MoneyText(
                      wallet.balance.amount,
                      color: lc.textSecondary,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: '恢复钱包',
            onPressed: onRestore,
            icon: Icon(Icons.restore_rounded, color: cs.primary),
          ),
          IconButton(
            tooltip: wallet.canPurge
                ? '彻底删除'
                : '需先清空关联交易和待扣记录后才可彻底删除',
            onPressed: wallet.canPurge ? onPurge : null,
            icon: Icon(
              Icons.delete_forever_rounded,
              color: wallet.canPurge ? lc.expense : lc.borderSubtle,
            ),
          ),
        ],
      ),
    );
  }
}
