import 'package:easy_ledger/easy_ledger.dart';
import 'package:material_ui/material_ui.dart';
import '../models/ledger_models.dart';
import '../state/ledger_controller.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../widgets/state_views.dart';
import '../widgets/transaction_detail_pane.dart';
import '../widgets/transaction_tile.dart';

class TrashPage extends StatefulWidget {
  const TrashPage({super.key});

  @override
  State<TrashPage> createState() => _TrashPageState();
}

class _TrashPageState extends State<TrashPage> {
  List<TransactionRecord> _items = const [];
  int _totalCount = 0;
  bool _loading = true;
  Object? _error;
  int _lastRev = -1;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final ctrl = LedgerScope.of(context);
    if (_lastRev != ctrl.dataRevision) {
      _lastRev = ctrl.dataRevision;
      _load();
    }
  }

  Future<void> _load() async {
    final ctrl = LedgerScope.of(context);
    if (!ctrl.isReady) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final raw = await ctrl.ledger.call('trash.list', {'limit': 100});
      final page = TransactionPageData.fromJson(raw);
      if (!mounted) return;
      setState(() {
        _items = page.items;
        _totalCount = page.totalCount;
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

  Future<void> _restore(TransactionRecord tx) async {
    final ctrl = LedgerScope.of(context);
    try {
      await ctrl.ledger.call('trash.restore', {
        'id': tx.id,
        'expectedVersion': tx.version,
        'operationId': EasyLedger.operationId(),
      });
      await ctrl.refreshAll();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '已恢复“${tx.title ?? LedgerFormat.txTypeLabel(tx.type)}”，余额与报表已更新',
          ),
        ),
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

    return Scaffold(
      appBar: AppBar(
        title: Text('回收站${_totalCount > 0 ? '（$_totalCount）' : ''}'),
        actions: [
          IconButton(
            tooltip: '刷新回收站',
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh_rounded),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: _loading
          ? const LoadingStateView(message: '正在读取回收站...')
          : _error != null
              ? ErrorStateCard(error: _error!, onRetry: _load)
              : _items.isEmpty
                  ? const EmptyStateCard(
                      icon: Icons.delete_outline_rounded,
                      title: '回收站为空',
                      subtitle:
                          '已删除的交易会保留在此处，不计入钱包余额和统计报表。\n第一阶段保留历史删除记录、不自动清理，随时可按原交易 ID 恢复。',
                    )
                  : Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 880),
                        child: ListView(
                          padding: const EdgeInsets.all(18),
                          children: [
                            Container(
                              padding: const EdgeInsets.all(12),
                              margin: const EdgeInsets.only(bottom: 14),
                              decoration: BoxDecoration(
                                color: lc.surfaceSubtle,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: lc.borderSubtle),
                              ),
                              child: Row(
                                children: [
                                  Icon(Icons.info_outline_rounded,
                                      size: 18, color: lc.textSecondary),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      '以下记录已从余额、统计与有效笔数中移除。恢复时会重新校验关联原交易、退款额度与商家余额。',
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        color: lc.textSecondary,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Card(
                              child: Column(
                                children: [
                                  for (int i = 0; i < _items.length; i++) ...[
                                    if (i > 0) const Divider(),
                                    Row(
                                      children: [
                                        Expanded(
                                          child: TransactionTile(
                                            tx: _items[i],
                                            view: ctrl.view,
                                            onTap: () {
                                              Navigator.of(context).push(
                                                MaterialPageRoute(
                                                  builder: (_) =>
                                                      TransactionDetailPage(
                                                    transactionId: _items[i].id,
                                                  ),
                                                ),
                                              );
                                            },
                                          ),
                                        ),
                                        Padding(
                                          padding: const EdgeInsets.only(right: 12),
                                          child: FilledButton.tonalIcon(
                                            onPressed: () => _restore(_items[i]),
                                            icon: const Icon(
                                                Icons.restore_rounded,
                                                size: 17),
                                            label: const Text('恢复'),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
    );
  }
}
