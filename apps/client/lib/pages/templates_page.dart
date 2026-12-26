import 'package:easy_ledger/easy_ledger.dart';
import 'package:material_ui/material_ui.dart';
import '../models/ledger_models.dart';
import '../state/ledger_controller.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../widgets/money_text.dart';
import '../widgets/adaptive_form_sheet.dart';
import '../widgets/amount_text_field.dart';
import '../widgets/anchored_dropdown.dart';
import '../widgets/app_toast.dart';
import '../widgets/category_icon_grid.dart';
import '../widgets/state_views.dart';
import 'transaction_form_page.dart';

class TemplatesPage extends StatefulWidget {
  const TemplatesPage({super.key});

  @override
  State<TemplatesPage> createState() => _TemplatesPageState();
}

class _TemplatesPageState extends State<TemplatesPage> {
  bool _showArchived = false;

  Future<void> _instantiate(TemplateItem tpl) async {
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
            '已套用模板“${tpl.name}”并保存',
            undoFeedback: '已撤销上一步记账',
            onUndo: () => ctrl.undoOperation(saved.undoOperationId!),
          );
        } else {
          AppToast.show(context, '已套用模板“${tpl.name}”并保存');
        }
      }
    } catch (e) {
      if (!mounted) return;
      AppToast.show(context, LedgerFormat.friendlyError(e),
          tone: ToastTone.error);
    }
  }

  Future<void> _toggleArchive(TemplateItem tpl, {required bool archived}) async {
    final ctrl = LedgerScope.of(context);
    try {
      final updated = await ctrl.archiveTemplate(tpl, archived: archived);
      if (!mounted) return;
      AppToast.showUndoable(
        context,
        archived ? '已归档模板“${tpl.name}”' : '已恢复模板“${tpl.name}”',
        onUndo: () async {
          await ctrl.archiveTemplate(updated, archived: !archived);
        },
      );
    } catch (e) {
      if (!mounted) return;
      AppToast.show(context, LedgerFormat.friendlyError(e),
          tone: ToastTone.error);
    }
  }

  Future<void> _remove(TemplateItem tpl) async {
    final ctrl = LedgerScope.of(context);
    try {
      await ctrl.removeTemplate(tpl);
      if (!mounted) return;
      AppToast.showUndoable(
        context,
        '已彻底删除模板“${tpl.name}”',
        onUndo: () async {
          final recreated = await ctrl.ledger.call('templates.save', {
            'operationId': EasyLedger.operationId(),
            'name': tpl.name,
            'draft': tpl.draft,
          });
          if (tpl.archived) {
            await ctrl.ledger.call('templates.archive', {
              'operationId': EasyLedger.operationId(),
              'id': recreated['id'],
              'expectedVersion': recreated['version'],
              'archived': true,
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

  Future<void> _openEditor({TemplateItem? editing}) async {
    final ctrl = LedgerScope.of(context);
    final saved = await AdaptiveFormModal.show<TemplateItem>(
      context,
      maxWidth: 460,
      builder: (_) => _TemplateEditorDialog(editing: editing),
    );
    if (saved != null && mounted) {
      AppToast.showUndoable(
        context,
        '模板“${saved.name}”已保存',
        onUndo: () async {
          if (editing == null) {
            await ctrl.removeTemplate(saved);
          } else {
            await ctrl.ledger.call('templates.save', {
              'id': editing.id,
              'expectedVersion': saved.version,
              'operationId': EasyLedger.operationId(),
              'name': editing.name,
              'draft': editing.draft,
            });
            await ctrl.refreshAll();
          }
        },
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final lc = context.ledgerColors;
    final cs = Theme.of(context).colorScheme;
    final list = _showArchived ? ctrl.allTemplates : ctrl.templates;
    final archivedCount =
        ctrl.allTemplates.where((t) => t.archived).length;
    final compactAppBar = MediaQuery.sizeOf(context).width < 520;

    return Scaffold(
      appBar: AppBar(
        title: const Text('常用记账模板'),
        actions: [
          if (archivedCount > 0 || _showArchived)
            compactAppBar
                ? IconButton(
                    tooltip: _showArchived ? '隐藏已归档' : '显示已归档 ($archivedCount)',
                    onPressed: () =>
                        setState(() => _showArchived = !_showArchived),
                    icon: Icon(
                      _showArchived
                          ? Icons.inventory_2_rounded
                          : Icons.inventory_2_outlined,
                      color: _showArchived ? cs.primary : null,
                    ),
                  )
                : Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: FilterChip(
                      label: Text('含已归档 ($archivedCount)'),
                      selected: _showArchived,
                      onSelected: (v) => setState(() => _showArchived = v),
                    ),
                  ),
          FilledButton.icon(
            onPressed: () => _openEditor(),
            icon: const Icon(Icons.add_rounded, size: 18),
            label: Text(compactAppBar ? '新建' : '新建模板'),
          ),
          const SizedBox(width: 14),
        ],
      ),
      body: list.isEmpty
          ? EmptyStateCard(
              icon: Icons.bookmark_border_rounded,
              title: '还没有常用记账模板',
              subtitle: '保存常用账户、分类和金额，下次一键套用。',
              primaryAction: FilledButton.icon(
                onPressed: () => _openEditor(),
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('新建模板'),
              ),
            )
          : Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 880),
                child: RefreshIndicator(
                  onRefresh: () => ctrl.refreshAll(),
                  child: ListView.separated(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.all(18),
                    itemCount: list.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 12),
                  itemBuilder: (_, i) {
                    final tpl = list[i];
                    final d = tpl.draft;
                    final type = (d['type'] ?? 'expense') as String;
                    final amount = ((d['paid'] ?? d['received'] ?? d['principal'])
                        as Map?)?['amount']
                        ?.toString();
                    final compact = MediaQuery.sizeOf(context).width < 560;
                    final subtitleText = [
                      if (d['fromAccountId'] != null)
                        '付款：${ctrl.accountDisplayName(d['fromAccountId'] as String?)}',
                      if (d['toAccountId'] != null)
                        '入账：${ctrl.accountDisplayName(d['toAccountId'] as String?)}',
                      if (d['categoryId'] != null)
                        '分类：${ctrl.categoryDisplayName(d['categoryId'] as String?)}',
                    ].join(' · ');

                    final menuButton = AnchoredActionMenu(
                      minWidth: 148,
                      actions: [
                        if (!tpl.archived)
                          AnchoredMenuAction(
                            label: '编辑模板',
                            icon: Icons.edit_outlined,
                            onTap: () => _openEditor(editing: tpl),
                          ),
                        AnchoredMenuAction(
                          label: tpl.archived ? '恢复模板' : '归档模板',
                          icon: tpl.archived
                              ? Icons.unarchive_outlined
                              : Icons.archive_outlined,
                          onTap: () =>
                              _toggleArchive(tpl, archived: !tpl.archived),
                        ),
                        AnchoredMenuAction(
                          label: '彻底删除',
                          icon: Icons.delete_outline_rounded,
                          color: lc.expense,
                          dividerBefore: true,
                          onTap: () => _remove(tpl),
                        ),
                      ],
                    );

                    final iconBox = Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: cs.primary.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(Icons.bookmark_rounded,
                          color: cs.primary, size: 20),
                    );

                    if (compact) {
                      return Card(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(14, 14, 8, 12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: [
                                  iconBox,
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Flexible(
                                              child: Text(
                                                tpl.name,
                                                style: const TextStyle(
                                                  fontSize: 15.5,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            TagBadge(
                                              text:
                                                  LedgerFormat.txTypeLabel(type),
                                              color: cs.primary,
                                            ),
                                            if (tpl.archived) ...[
                                              const SizedBox(width: 6),
                                              TagBadge(
                                                text: '已归档',
                                                color: lc.textSecondary,
                                                background: lc.surfaceSubtle,
                                              ),
                                            ],
                                          ],
                                        ),
                                        if (subtitleText.isNotEmpty) ...[
                                          const SizedBox(height: 4),
                                          Text(
                                            subtitleText,
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: lc.textSecondary,
                                            ),
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                  menuButton,
                                ],
                              ),
                              const SizedBox(height: 10),
                              Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: Row(
                                  children: [
                                    if (amount != null && amount.isNotEmpty)
                                      MoneyText(
                                        amount,
                                        style: const TextStyle(
                                          fontSize: 17,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      )
                                    else
                                      Text(
                                        '金额每次填写',
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: lc.textSecondary,
                                        ),
                                      ),
                                    const Spacer(),
                                    tpl.archived
                                        ? OutlinedButton.icon(
                                            onPressed: () => _toggleArchive(
                                              tpl,
                                              archived: false,
                                            ),
                                            icon: const Icon(
                                                Icons.unarchive_outlined,
                                                size: 17),
                                            label: const Text('恢复模板'),
                                            style: OutlinedButton.styleFrom(
                                              visualDensity:
                                                  VisualDensity.compact,
                                            ),
                                          )
                                        : FilledButton.tonalIcon(
                                            onPressed: () => _instantiate(tpl),
                                            icon: const Icon(
                                                Icons.play_arrow_rounded,
                                                size: 18),
                                            label: const Text('套用记账'),
                                            style: FilledButton.styleFrom(
                                              visualDensity:
                                                  VisualDensity.compact,
                                            ),
                                          ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }

                    return Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Row(
                          children: [
                            iconBox,
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Flexible(
                                        child: Text(
                                          tpl.name,
                                          style: const TextStyle(
                                            fontSize: 15.5,
                                            fontWeight: FontWeight.w700,
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      TagBadge(
                                        text: LedgerFormat.txTypeLabel(type),
                                        color: cs.primary,
                                      ),
                                      if (tpl.archived) ...[
                                        const SizedBox(width: 6),
                                        TagBadge(
                                          text: '已归档',
                                          color: lc.textSecondary,
                                          background: lc.surfaceSubtle,
                                        ),
                                      ],
                                    ],
                                  ),
                                  if (subtitleText.isNotEmpty) ...[
                                    const SizedBox(height: 5),
                                    Text(
                                      subtitleText,
                                      style: TextStyle(
                                          fontSize: 12.5,
                                          color: lc.textSecondary),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            if (amount != null && amount.isNotEmpty) ...[
                              const SizedBox(width: 12),
                              MoneyText(
                                amount,
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                            const SizedBox(width: 12),
                            tpl.archived
                                ? OutlinedButton.icon(
                                    onPressed: () =>
                                        _toggleArchive(tpl, archived: false),
                                    icon: const Icon(Icons.unarchive_outlined,
                                        size: 17),
                                    label: const Text('恢复模板'),
                                  )
                                : FilledButton.tonalIcon(
                                    onPressed: () => _instantiate(tpl),
                                    icon: const Icon(Icons.play_arrow_rounded,
                                        size: 18),
                                    label: const Text('套用记账'),
                                  ),
                            menuButton,
                          ],
                        ),
                      ),
                    );
                  },
                ),
                ),
              ),
            ),
    );
  }
}

class _TemplateEditorDialog extends StatefulWidget {
  final TemplateItem? editing;

  const _TemplateEditorDialog({this.editing});

  @override
  State<_TemplateEditorDialog> createState() => _TemplateEditorDialogState();
}

class _TemplateEditorDialogState extends State<_TemplateEditorDialog> {
  final _nameCtrl = TextEditingController();
  final _amountCtrl = TextEditingController();
  final _feeCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();

  String _type = 'expense';
  String? _fromAccountId;
  String? _toAccountId;
  String? _paymentChannelId;
  String? _categoryId;
  final _catPopoverCtrl = AnchoredPopoverController();
  String _feeMode = 'none'; // none | included | additional
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final e = widget.editing;
    if (e != null) {
      _nameCtrl.text = e.name;
      final d = e.draft;
      _type = (d['type'] ?? 'expense') as String;
      if (_type == 'prepaid_purchase') _type = 'expense';
      _fromAccountId = d['fromAccountId'] as String?;
      _toAccountId = d['toAccountId'] as String?;
      _paymentChannelId = d['paymentChannelId'] as String?;
      _categoryId = d['categoryId'] as String?;
      _noteCtrl.text = (d['note'] ?? '') as String;
      _amountCtrl.text =
          ((d['paid'] ?? d['received']) as Map?)?['amount']?.toString() ?? '';
      final fee = d['fee'];
      if (fee is Map) {
        _feeMode = (fee['mode'] ?? 'none') as String;
        _feeCtrl.text =
            ((fee['money'] as Map?)?['amount'] ?? '').toString();
      }
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _amountCtrl.dispose();
    _feeCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  void _switchType(String next, LedgerController ctrl) {
    if (_type == next) return;
    final wallets = ctrl.wallets?.items ?? const <WalletItem>[];
    final regular = wallets.where((w) => !w.prepaid).toList();
    final prepaid = wallets.where((w) => w.prepaid).toList();

    setState(() {
      _type = next;
      _error = null;
      if (next == 'income') {
        _fromAccountId = null;
        if (!regular.any((w) => w.accountId == _toAccountId)) {
          _toAccountId = null;
        }
        _feeMode = 'none';
        _feeCtrl.clear();
      } else if (next == 'merchant_topup') {
        if (!regular.any((w) => w.accountId == _fromAccountId)) {
          _fromAccountId = null;
        }
        if (!prepaid.any((w) => w.accountId == _toAccountId)) {
          _toAccountId = prepaid.length == 1 ? prepaid.first.accountId : null;
        }
        _categoryId = 'cat_topup';
      } else if (next == 'transfer') {
        if (!regular.any((w) => w.accountId == _fromAccountId)) {
          _fromAccountId = null;
        }
        if (!regular.any((w) => w.accountId == _toAccountId)) {
          _toAccountId = null;
        }
        _categoryId = null;
        _catPopoverCtrl.close();
      } else {
        _toAccountId = null;
        _feeMode = 'none';
        _feeCtrl.clear();
      }
      // Clear category if kind mismatched
      final wantKind = next == 'income' ? 'income' : 'expense';
      final validCat = (ctrl.categories?.items ?? const <CategoryNode>[])
          .any((c) => c.id == _categoryId && c.kind == wantKind);
      if (!validCat) {
        _categoryId = next == 'merchant_topup' ? 'cat_topup' : null;
      }
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      setState(() => _error = '请输入模板名称');
      return;
    }
    final ctrl = LedgerScope.of(context);
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final draft = <String, dynamic>{
        'type': _type,
        if (_fromAccountId != null && _type != 'income')
          'fromAccountId': _fromAccountId,
        if (_toAccountId != null && _type != 'expense')
          'toAccountId': _toAccountId,
        if (_paymentChannelId != null && _type != 'transfer')
          'paymentChannelId': _paymentChannelId,
        if (_categoryId != null && _type != 'transfer')
          'categoryId': _categoryId,
        if (_noteCtrl.text.trim().isNotEmpty) 'note': _noteCtrl.text.trim(),
        if (_amountCtrl.text.trim().isNotEmpty)
          (_type == 'income' ? 'received' : 'paid'): {
            'amount': _amountCtrl.text.trim(),
            'currency': 'CNY',
          },
        if ((_type == 'merchant_topup' || _type == 'transfer') &&
            _feeMode != 'none' &&
            _feeCtrl.text.trim().isNotEmpty)
          'fee': {
            'mode': _feeMode,
            'money': {'amount': _feeCtrl.text.trim(), 'currency': 'CNY'},
            'categoryId': 'cat_fee',
          },
      };
      final raw = await ctrl.ledger.call('templates.save', {
        'operationId': EasyLedger.operationId(),
        'name': name,
        'draft': draft,
        if (widget.editing != null) ...{
          'id': widget.editing!.id,
          'expectedVersion': widget.editing!.version,
        },
      });
      await ctrl.refreshAll();
      if (!mounted) return;
      Navigator.of(context).pop(TemplateItem.fromJson(raw));
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = LedgerFormat.friendlyError(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final lc = context.ledgerColors;
    final wallets = ctrl.wallets?.items ?? const <WalletItem>[];
    final regularWallets = wallets.where((w) => !w.prepaid).toList();
    final prepaidWallets = wallets.where((w) => w.prepaid).toList();
    final fromCandidates = _type == 'expense' ? wallets : regularWallets;
    final toCandidates =
        _type == 'merchant_topup' ? prepaidWallets : regularWallets;
    final cats = (ctrl.categories?.items ?? const <CategoryNode>[])
        .where((c) => c.kind == (_type == 'income' ? 'income' : 'expense'))
        .toList();

    return AdaptiveFormScaffold(
      title: widget.editing == null ? '新建模板' : '编辑模板',
      body: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.all(20),
        children: [
          SizedBox(
            width: double.infinity,
            child: SegmentedButton<String>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: 'expense', label: Text('支出')),
                ButtonSegment(value: 'merchant_topup', label: Text('余额充值')),
                ButtonSegment(value: 'income', label: Text('收入')),
                ButtonSegment(value: 'transfer', label: Text('转账')),
              ],
              selected: {_type},
              onSelectionChanged: (s) => _switchType(s.first, ctrl),
              style: const ButtonStyle(
                visualDensity: VisualDensity.compact,
              ),
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _nameCtrl,
            decoration: InputDecoration(
              labelText: '模板名称 *',
              hintText: switch (_type) {
                'merchant_topup' => '如 交通卡充值、餐饮储值、Steam 充值',
                'income' => '如 每月工资',
                'transfer' => '如 工资卡转微信',
                _ => '如 工作日午饭、地铁通勤',
              },
            ),
          ),
          const SizedBox(height: 14),
          AmountTextField(
            controller: _amountCtrl,
            labelText: _type == 'merchant_topup' ? '预设充值金额' : '预设金额',
            hintText: '留空则每次填写',
            prefixText: '¥ ',
          ),
          const SizedBox(height: 14),
          if (_type != 'transfer' && ctrl.paymentChannels.isNotEmpty) ...[
            AnchoredDropdownField<String?>(
              value: ctrl.paymentChannels
                      .any((c) => c.id == _paymentChannelId)
                  ? _paymentChannelId
                  : null,
              decoration: const InputDecoration(labelText: '默认支付渠道（可选）'),
              options: [
                const AnchoredOption(value: null, label: '账户直付（默认）'),
                for (final ch in ctrl.paymentChannels)
                  AnchoredOption(value: ch.id, label: ch.name),
              ],
              onChanged: (v) => setState(() => _paymentChannelId = v),
            ),
            const SizedBox(height: 14),
          ],
          if (_type != 'income')
            AnchoredDropdownField<String?>(
              value:
                  fromCandidates.any((w) => w.accountId == _fromAccountId)
                      ? _fromAccountId
                      : null,
              decoration: InputDecoration(
                labelText: _type == 'transfer' ? '默认转出账户' : '默认付款账户',
              ),
              options: [
                AnchoredOption(
                  value: null,
                  label: _type == 'transfer' ? '暂不指定' : '不关联账户',
                ),
                for (final w in fromCandidates)
                  AnchoredOption(value: w.accountId, label: w.name),
              ],
              onChanged: (v) => setState(() => _fromAccountId = v),
            ),
          if (_type == 'income' ||
              _type == 'merchant_topup' ||
              _type == 'transfer') ...[
            const SizedBox(height: 14),
            if (_type == 'merchant_topup' && prepaidWallets.isEmpty)
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: lc.warningContainer,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '暂无不可提现余额账户，请先在「钱包」页新建。',
                  style: TextStyle(fontSize: 12.5, color: lc.warning),
                ),
              )
            else
              AnchoredDropdownField<String?>(
                value:
                    toCandidates.any((w) => w.accountId == _toAccountId)
                        ? _toAccountId
                        : null,
                decoration: InputDecoration(
                  labelText: switch (_type) {
                    'merchant_topup' => '目标不可提现余额账户',
                    'transfer' => '默认转入账户',
                    _ => '默认收款账户',
                  },
                ),
                options: [
                  const AnchoredOption(value: null, label: '暂不指定'),
                  for (final w in toCandidates)
                    AnchoredOption(value: w.accountId, label: w.name),
                ],
                onChanged: (v) => setState(() => _toAccountId = v),
              ),
          ],
          if (_type == 'merchant_topup' || _type == 'transfer') ...[
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                ChoiceChip(
                  label: const Text('无手续费'),
                  selected: _feeMode == 'none',
                  onSelected: (_) => setState(() {
                    _feeMode = 'none';
                    _feeCtrl.clear();
                  }),
                ),
                ChoiceChip(
                  label: const Text('内扣手续费'),
                  selected: _feeMode == 'included',
                  onSelected: (_) => setState(() => _feeMode = 'included'),
                ),
                ChoiceChip(
                  label: const Text('额外收取'),
                  selected: _feeMode == 'additional',
                  onSelected: (_) => setState(() => _feeMode = 'additional'),
                ),
              ],
            ),
            if (_feeMode != 'none') ...[
              const SizedBox(height: 10),
              AmountTextField(
                controller: _feeCtrl,
                labelText: '预设手续费',
                hintText: '0.00',
                prefixText: '¥ ',
              ),
            ],
          ],
          if (_type != 'transfer') ...[
            const SizedBox(height: 14),
            _buildCategoryPickerField(context, ctrl, cats, lc),
          ],
          const SizedBox(height: 14),
          TextField(
            controller: _noteCtrl,
            decoration: const InputDecoration(labelText: '默认备注'),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!,
                style: TextStyle(
                    color: context.ledgerColors.expense, fontSize: 13)),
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

  Widget _buildCategoryPickerField(
    BuildContext context,
    LedgerController ctrl,
    List<CategoryNode> cats,
    LedgerColors lc,
  ) {
    final kind = _type == 'income' ? 'income' : 'expense';
    final selectedNode = _categoryId != null &&
            cats.any((c) => c.id == _categoryId)
        ? ctrl.categoryById(_categoryId)
        : null;
    final accent = selectedNode == null
        ? lc.textSecondary
        : (selectedNode.color != null
            ? LedgerIcons.parseColor(selectedNode.color)
            : LedgerIcons.defaultCategoryColor(
                selectedNode.id, selectedNode.kind));

    return AnchoredPopover(
      controller: _catPopoverCtrl,
      maxHeight: 300,
      panelKey: const Key('template_category_inline_panel'),
      anchorBuilder: (ctx, isOpen, toggle) {
        return InkWell(
          key: const Key('template_category_picker_toggle'),
          borderRadius: BorderRadius.circular(12),
          onTap: toggle,
          child: InputDecorator(
            isFocused: isOpen,
            decoration: InputDecoration(
              labelText: '默认分类',
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              suffixIcon: Icon(
                isOpen
                    ? Icons.keyboard_arrow_up_rounded
                    : Icons.keyboard_arrow_down_rounded,
              ),
            ),
            child: Row(
              children: [
                if (selectedNode != null) ...[
                  Container(
                    width: 26,
                    height: 26,
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(
                      LedgerIcons.forCategory(
                        selectedNode.icon,
                        selectedNode.id,
                        selectedNode.kind,
                        name: selectedNode.name,
                      ),
                      size: 16,
                      color: accent,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      ctrl.categoryPath(selectedNode.id),
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ] else
                  Expanded(
                    child: Text(
                      '暂不指定',
                      style: TextStyle(fontSize: 14, color: lc.textSecondary),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
      panelBuilder: (ctx, close) {
        return SizedBox(
          height: 286,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 6, 6, 4),
                child: Row(
                  children: [
                    Text(
                      '选择分类',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: lc.textSecondary,
                      ),
                    ),
                    const Spacer(),
                    TextButton(
                      onPressed: () {
                        setState(() => _categoryId = null);
                        close();
                      },
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                      ),
                      child: const Text('暂不指定'),
                    ),
                    TextButton(
                      onPressed: close,
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                      ),
                      child: const Text('完成'),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: CategoryIconGrid(
                  kind: kind,
                  selectedCategoryId: selectedNode?.id,
                  preferredColumns: 4,
                  allowCreate: true,
                  onSelected: (id) {
                    final picked = ctrl.categoryById(id);
                    setState(() => _categoryId = id);
                    if (picked == null || picked.children.isEmpty) {
                      close();
                    }
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
