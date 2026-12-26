import 'package:easy_ledger/easy_ledger.dart';
import 'package:material_ui/material_ui.dart';
import '../models/ledger_models.dart';
import '../state/ledger_controller.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import 'adaptive_form_sheet.dart';
import 'anchored_dropdown.dart';
import 'money_text.dart';
import 'state_views.dart';

/// Shared two-step batch operation modal (target selection -> SDK preview -> atomic commit).
/// Strictly reuses `transactions.batchPreview` and `transactions.batchCommit`.
class BatchActionModal extends StatefulWidget {
  final String initialAction; // change_category | change_account | change_ledger | link_ledgers | delete
  final List<String>? transactionIds;
  final Json? filter;
  final int displayCount;

  const BatchActionModal({
    super.key,
    required this.initialAction,
    this.transactionIds,
    this.filter,
    required this.displayCount,
  });

  static Future<BatchCommitResult?> show(
    BuildContext context, {
    required String action,
    List<String>? transactionIds,
    Json? filter,
    required int displayCount,
  }) {
    return AdaptiveFormModal.show<BatchCommitResult>(
      context,
      maxWidth: 560,
      maxHeight: 740,
      builder: (_) => BatchActionModal(
        initialAction: action,
        transactionIds: transactionIds,
        filter: filter,
        displayCount: displayCount,
      ),
    );
  }

  @override
  State<BatchActionModal> createState() => _BatchActionModalState();
}

class _BatchActionModalState extends State<BatchActionModal> {
  late String _action;
  bool _skipInapplicable = true;

  // Action-specific target state
  String _categoryKind = 'expense';
  String? _categoryId;
  String? _accountId;
  String? _ledgerId;
  final Set<String> _ledgerIds = {};

  bool _previewing = false;
  bool _committing = false;
  BatchPreviewData? _preview;
  String? _error;
  bool _initialized = false;

  @override
  void initState() {
    super.initState();
    _action = widget.initialAction;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;
    final ctrl = LedgerScope.of(context);
    if (_action == 'change_category') {
      final expCats = _categoriesForKind(ctrl, 'expense');
      if (expCats.isNotEmpty) {
        _categoryId = expCats.first.id;
      } else {
        _categoryKind = 'income';
        _categoryId = _categoriesForKind(ctrl, 'income').firstOrNull?.id;
      }
    } else if (_action == 'change_account') {
      final regular = (ctrl.wallets?.items ?? const <WalletItem>[])
          .where((w) => !w.prepaid)
          .toList();
      _accountId = regular.firstOrNull?.accountId;
    } else if (_action == 'change_ledger') {
      _ledgerId = ctrl.ledgers.firstOrNull?.id;
    } else if (_action == 'link_ledgers' || _action == 'unlink_ledgers') {
      if (ctrl.ledgers.any((l) => l.id == 'ledger_daily')) {
        _ledgerIds.add('ledger_daily');
      } else if (ctrl.ledgers.isNotEmpty) {
        _ledgerIds.add(ctrl.ledgers.first.id);
      }
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _canRequestPreview) {
        _runPreview();
      }
    });
  }

  List<CategoryNode> _categoriesForKind(LedgerController ctrl, String kind) {
    return (ctrl.categories?.items ?? const <CategoryNode>[])
        .where((c) => !c.archived && c.kind == kind)
        .toList();
  }

  bool get _canRequestPreview => switch (_action) {
        'change_category' => _categoryId != null,
        'change_account' => _accountId != null,
        'change_ledger' => _ledgerId != null,
        'link_ledgers' || 'unlink_ledgers' => _ledgerIds.isNotEmpty,
        'delete' => true,
        _ => false,
      };

  String get _title => switch (_action) {
        'change_category' => '批量修改分类',
        'change_account' => '批量修改钱包账户',
        'change_ledger' => '批量迁移主账本',
        'link_ledgers' || 'unlink_ledgers' => '批量跨账本关联',
        'delete' => '批量移入回收站',
        _ => '批量操作',
      };

  void _invalidateAndPreview() {
    setState(() {
      _preview = null;
      _error = null;
    });
    if (_canRequestPreview) {
      _runPreview();
    }
  }

  Future<void> _runPreview() async {
    if (!_canRequestPreview || _previewing) return;
    final ctrl = LedgerScope.of(context);
    setState(() {
      _previewing = true;
      _error = null;
    });
    try {
      final res = await ctrl.batchPreview(
        action: _action,
        transactionIds: widget.transactionIds,
        filter: widget.filter,
        skipInapplicable: _skipInapplicable,
        categoryId: _action == 'change_category' ? _categoryId : null,
        accountId: _action == 'change_account' ? _accountId : null,
        ledgerId: _action == 'change_ledger' ? _ledgerId : null,
        ledgerIds: (_action == 'link_ledgers' || _action == 'unlink_ledgers')
            ? (_ledgerIds.toList()..sort())
            : null,
      );
      if (!mounted) return;
      setState(() {
        _preview = res;
        _previewing = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _preview = null;
        _error = LedgerFormat.friendlyError(e);
        _previewing = false;
      });
    }
  }

  Future<void> _commit() async {
    final pv = _preview;
    if (_committing || pv == null || !pv.canCommit || pv.previewId == null) {
      return;
    }
    final ctrl = LedgerScope.of(context);
    setState(() {
      _committing = true;
      _error = null;
    });
    try {
      final res = await ctrl.batchCommit(pv.previewId!);
      if (!mounted) return;
      Navigator.of(context).pop(res);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _committing = false;
        _preview = null;
        _error = LedgerFormat.friendlyError(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final lc = context.ledgerColors;
    final cs = Theme.of(context).colorScheme;
    final isDanger = _action == 'delete';

    return AdaptiveFormScaffold(
      title: _title,
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Target scope banner
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: lc.surfaceSubtle,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: lc.borderSubtle),
              ),
              child: Row(
                children: [
                  Icon(
                    widget.filter != null
                        ? Icons.filter_alt_outlined
                        : Icons.checklist_rounded,
                    size: 18,
                    color: cs.primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      widget.filter != null
                          ? '作用范围：当前筛选命中的全部 ${widget.displayCount} 笔交易'
                          : '作用范围：已勾选的 ${widget.displayCount} 笔交易',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),

            // Target Picker per Action
            if (_action == 'change_category') ...[
              SegmentedButton<String>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: 'expense', label: Text('支出分类')),
                  ButtonSegment(value: 'income', label: Text('收入分类')),
                ],
                selected: {_categoryKind},
                onSelectionChanged: (s) {
                  final nextKind = s.first;
                  final list = _categoriesForKind(ctrl, nextKind);
                  setState(() {
                    _categoryKind = nextKind;
                    _categoryId = list.firstOrNull?.id;
                  });
                  _invalidateAndPreview();
                },
                style: const ButtonStyle(
                  visualDensity: VisualDensity.compact,
                ),
              ),
              const SizedBox(height: 12),
              Builder(
                builder: (_) {
                  final cats = _categoriesForKind(ctrl, _categoryKind);
                  if (cats.isEmpty) {
                    return Text(
                      '暂无可用分类',
                      style: TextStyle(fontSize: 13, color: lc.textSecondary),
                    );
                  }
                  final val = cats.any((c) => c.id == _categoryId)
                      ? _categoryId
                      : cats.first.id;
                  return AnchoredDropdownField<String>(
                    value: val,
                    decoration: const InputDecoration(labelText: '目标分类 *'),
                    options: [
                      for (final c in cats)
                        AnchoredOption(
                          value: c.id,
                          label: ctrl.categoryPath(c.id),
                          leading: Icon(
                            LedgerIcons.forCategory(
                              c.icon,
                              c.id,
                              c.kind,
                              name: c.name,
                            ),
                            size: 17,
                            color: LedgerIcons.parseColor(c.color),
                          ),
                        ),
                    ],
                    onChanged: (v) {
                      if (v == null) return;
                      setState(() => _categoryId = v);
                      _invalidateAndPreview();
                    },
                  );
                },
              ),
            ] else if (_action == 'change_account') ...[
              Builder(
                builder: (_) {
                  final regular = (ctrl.wallets?.items ?? const <WalletItem>[])
                      .where((w) => !w.prepaid)
                      .toList();
                  if (regular.isEmpty) {
                    return Text(
                      '暂无可用可提现余额账户',
                      style: TextStyle(fontSize: 13, color: lc.textSecondary),
                    );
                  }
                  final val = regular.any((w) => w.accountId == _accountId)
                      ? _accountId
                      : regular.first.accountId;
                  return AnchoredDropdownField<String>(
                    value: val,
                    decoration: const InputDecoration(
                      labelText: '目标可提现余额账户 *',
                      helperText: '仅适用于普通收支；转账、预付消费、已结待扣款和带退款原单会自动跳过',
                    ),
                    options: [
                      for (final w in regular)
                        AnchoredOption(
                          value: w.accountId,
                          label:
                              '${w.name}（余额 ${LedgerFormat.money(w.balance.amount)}）',
                        ),
                    ],
                    onChanged: (v) {
                      if (v == null) return;
                      setState(() => _accountId = v);
                      _invalidateAndPreview();
                    },
                  );
                },
              ),
            ] else if (_action == 'change_ledger') ...[
              AnchoredDropdownField<String>(
                value: ctrl.ledgers.any((l) => l.id == _ledgerId)
                    ? _ledgerId
                    : ctrl.ledgers.firstOrNull?.id,
                decoration: const InputDecoration(
                  labelText: '迁移至目标主账本 *',
                  helperText: '不改动任何钱包余额；退款及带生效退款的原单会自动跳过',
                ),
                options: [
                  for (final l in ctrl.ledgers)
                    AnchoredOption(value: l.id, label: l.name),
                ],
                onChanged: (v) {
                  if (v == null) return;
                  setState(() => _ledgerId = v);
                  _invalidateAndPreview();
                },
              ),
            ] else if (_action == 'link_ledgers' ||
                _action == 'unlink_ledgers') ...[
              SegmentedButton<String>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: 'link_ledgers', label: Text('批量计入账本')),
                  ButtonSegment(value: 'unlink_ledgers', label: Text('批量移出关联')),
                ],
                selected: {_action},
                onSelectionChanged: (s) {
                  setState(() => _action = s.first);
                  _invalidateAndPreview();
                },
                style: const ButtonStyle(
                  visualDensity: VisualDensity.compact,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                _action == 'link_ledgers'
                    ? '选择要同时计入统计的目标账本（钱包仅扣款一次，全部账本自动去重）：'
                    : '选择要解除关联的账本（仅移除非主关联，不删除原交易）：',
                style: TextStyle(fontSize: 12, color: lc.textSecondary),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final l in (_action == 'unlink_ledgers'
                      ? ctrl.allLedgers
                      : ctrl.ledgers))
                    FilterChip(
                      label: Text(l.archived ? '${l.name}（已归档）' : l.name),
                      selected: _ledgerIds.contains(l.id),
                      onSelected: (sel) {
                        setState(() {
                          if (sel) {
                            _ledgerIds.add(l.id);
                          } else {
                            _ledgerIds.remove(l.id);
                          }
                        });
                        _invalidateAndPreview();
                      },
                    ),
                ],
              ),
            ] else if (_action == 'delete') ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: lc.expenseContainer,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    Icon(Icons.delete_outline_rounded,
                        size: 18, color: lc.expense),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '移入回收站后将立即从余额与统计中移除，可在回收站恢复或通过顶部提示整批撤销。',
                        style: TextStyle(fontSize: 12.5, color: lc.expense),
                      ),
                    ),
                  ],
                ),
              ),
            ],

            const SizedBox(height: 10),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text(
                '自动跳过不适用交易',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                '关闭后若存在任一条不适用项将阻止整批提交',
                style: TextStyle(fontSize: 11.5, color: lc.textSecondary),
              ),
              value: _skipInapplicable,
              onChanged: (v) {
                setState(() => _skipInapplicable = v);
                _invalidateAndPreview();
              },
            ),
            const SizedBox(height: 10),

            // Live SDK Preview Result
            if (_previewing)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 20),
                child: LoadingStateView(message: '正在校验影响范围与钱包余额...'),
              )
            else if (_error != null)
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: lc.expenseContainer,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  _error!,
                  style: TextStyle(fontSize: 12.5, color: lc.expense),
                ),
              )
            else if (_preview != null)
              _buildPreviewCard(_preview!, lc, cs),
          ],
        ),
      ),
      actions: [
        OutlinedButton(
          onPressed: _committing ? null : () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        if (!_previewing && _preview == null && _canRequestPreview)
          FilledButton.tonal(
            onPressed: _runPreview,
            child: const Text('重新预览'),
          ),
        FilledButton(
          style: isDanger
              ? FilledButton.styleFrom(
                  backgroundColor: lc.expense,
                  foregroundColor: Colors.white,
                )
              : null,
          onPressed: (!_previewing &&
                  !_committing &&
                  _preview != null &&
                  _preview!.canCommit &&
                  _preview!.previewId != null)
              ? _commit
              : null,
          child: Text(
            _committing
                ? '执行中...'
                : (_preview != null && _preview!.canCommit
                    ? '确认执行（${_preview!.affectedCount} 笔）'
                    : '确认执行'),
          ),
        ),
      ],
    );
  }

  Widget _buildPreviewCard(
    BatchPreviewData pv,
    LedgerColors lc,
    ColorScheme cs,
  ) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: pv.canCommit
            ? cs.primary.withValues(alpha: 0.06)
            : lc.expenseContainer,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: pv.canCommit
              ? cs.primary.withValues(alpha: 0.28)
              : lc.expense.withValues(alpha: 0.35),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                pv.canCommit
                    ? Icons.fact_check_outlined
                    : Icons.block_rounded,
                size: 18,
                color: pv.canCommit ? cs.primary : lc.expense,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  pv.canCommit
                      ? '预览校验通过：拟生效 ${pv.affectedCount} 笔${pv.skippedCount > 0 ? '，跳过 ${pv.skippedCount} 笔' : ''}'
                      : (pv.affectedCount == 0
                          ? '没有可变更的交易（共跳过 ${pv.skippedCount} 笔）'
                          : '存在 ${pv.skippedCount} 笔不适用交易，当前策略禁止提交'),
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: pv.canCommit ? cs.primary : lc.expense,
                  ),
                ),
              ),
            ],
          ),
          if (pv.walletDeltas.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              '预计钱包余额变动',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: lc.textSecondary,
              ),
            ),
            const SizedBox(height: 6),
            for (final wd in pv.walletDeltas)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        wd.walletName,
                        style: const TextStyle(fontSize: 12.5),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Text(
                      '${LedgerFormat.money(wd.beforeBalance.amount)} → ${LedgerFormat.money(wd.afterBalance.amount)}',
                      style: TextStyle(fontSize: 12, color: lc.textSecondary),
                    ),
                    const SizedBox(width: 8),
                    MoneyText(
                      wd.delta.amount,
                      showPlus: true,
                      color: wd.delta.isPositive
                          ? lc.income
                          : (wd.delta.isNegative ? lc.expense : lc.textSecondary),
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
          ],
          if (pv.skippedItems.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              '跳过明细（${pv.skippedItems.length} 笔）',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: lc.warning,
              ),
            ),
            const SizedBox(height: 6),
            for (final item in pv.skippedItems.take(8))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2.5),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.info_outline_rounded,
                        size: 14, color: lc.warning),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '${item.displayTitle.isNotEmpty ? '${item.displayTitle}：' : ''}${item.message}',
                        style: TextStyle(fontSize: 12, color: lc.textSecondary),
                      ),
                    ),
                  ],
                ),
              ),
            if (pv.skippedItems.length > 8)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  '... 等共 ${pv.skippedItems.length} 笔被跳过',
                  style: TextStyle(fontSize: 11.5, color: lc.textSecondary),
                ),
              ),
          ],
        ],
      ),
    );
  }
}
