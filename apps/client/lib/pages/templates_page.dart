import 'package:easy_ledger/easy_ledger.dart';
import 'package:material_ui/material_ui.dart';
import '../models/ledger_models.dart';
import '../state/ledger_controller.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../widgets/money_text.dart';
import '../widgets/state_views.dart';
import 'transaction_form_page.dart';

class TemplatesPage extends StatefulWidget {
  const TemplatesPage({super.key});

  @override
  State<TemplatesPage> createState() => _TemplatesPageState();
}

class _TemplatesPageState extends State<TemplatesPage> {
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
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '已套用模板“${tpl.name}”并保存到本机',
            ),
            action: saved.undoOperationId != null
                ? SnackBarAction(
                    label: '撤销',
                    onPressed: () => ctrl.undoOperation(saved.undoOperationId!),
                  )
                : null,
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(LedgerFormat.friendlyError(e))),
      );
    }
  }

  Future<void> _archive(TemplateItem tpl) async {
    final ctrl = LedgerScope.of(context);
    try {
      await ctrl.ledger.call('templates.archive', {
        'id': tpl.id,
        'expectedVersion': tpl.version,
        'operationId': EasyLedger.operationId(),
      });
      await ctrl.refreshAll();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已归档模板“${tpl.name}”（不影响历史交易）')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(LedgerFormat.friendlyError(e))),
      );
    }
  }

  Future<void> _openEditor({TemplateItem? editing}) async {
    final saved = await showDialog<TemplateItem>(
      context: context,
      builder: (_) => _TemplateEditorDialog(editing: editing),
    );
    if (saved != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('模板“${saved.name}”已保存')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final lc = context.ledgerColors;
    final cs = Theme.of(context).colorScheme;
    final list = ctrl.templates;

    return Scaffold(
      appBar: AppBar(
        title: const Text('常用记账模板'),
        actions: [
          FilledButton.icon(
            onPressed: () => _openEditor(),
            icon: const Icon(Icons.add_rounded, size: 18),
            label: const Text('新建模板'),
          ),
          const SizedBox(width: 14),
        ],
      ),
      body: list.isEmpty
          ? EmptyStateCard(
              icon: Icons.bookmark_border_rounded,
              title: '还没有常用记账模板',
              subtitle:
                  '你可以直接创建模板，也可以在任意交易详情页点击“存为模板”。\n模板只保存账户、分类、金额等填写偏好，本身不产生流水，使用时会自动填入当前时间。',
              primaryAction: FilledButton.icon(
                onPressed: () => _openEditor(),
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('新建模板'),
              ),
            )
          : Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 880),
                child: ListView.separated(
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
                    return Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Row(
                          children: [
                            Container(
                              width: 42,
                              height: 42,
                              decoration: BoxDecoration(
                                color: cs.primary.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Icon(Icons.bookmark_rounded,
                                  color: cs.primary, size: 20),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Text(
                                        tpl.name,
                                        style: const TextStyle(
                                          fontSize: 15.5,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      TagBadge(
                                        text: LedgerFormat.txTypeLabel(type),
                                        color: cs.primary,
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 5),
                                  Text(
                                    [
                                      if (d['fromAccountId'] != null)
                                        '付款：${ctrl.accountDisplayName(d['fromAccountId'] as String?)}',
                                      if (d['toAccountId'] != null)
                                        '入账：${ctrl.accountDisplayName(d['toAccountId'] as String?)}',
                                      if (d['categoryId'] != null)
                                        '分类：${ctrl.categoryDisplayName(d['categoryId'] as String?)}',
                                    ].join(' · '),
                                    style: TextStyle(
                                        fontSize: 12.5, color: lc.textSecondary),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ],
                              ),
                            ),
                            if (amount != null && amount.isNotEmpty) ...[
                              MoneyText(
                                amount,
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(width: 12),
                            ],
                            FilledButton.tonalIcon(
                              onPressed: () => _instantiate(tpl),
                              icon: const Icon(Icons.play_arrow_rounded, size: 18),
                              label: const Text('套用记账'),
                            ),
                            PopupMenuButton<String>(
                              onSelected: (v) {
                                if (v == 'edit') _openEditor(editing: tpl);
                                if (v == 'archive') _archive(tpl);
                              },
                              itemBuilder: (_) => const [
                                PopupMenuItem(value: 'edit', child: Text('编辑模板')),
                                PopupMenuItem(value: 'archive', child: Text('归档删除')),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  },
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
  final _titleCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();

  String _type = 'expense';
  String? _fromAccountId;
  String? _toAccountId;
  String? _categoryId;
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
      _categoryId = d['categoryId'] as String?;
      _titleCtrl.text = (d['title'] ?? '') as String;
      _noteCtrl.text = (d['note'] ?? '') as String;
      _amountCtrl.text = ((d['paid'] ?? d['received']) as Map?)?['amount']?.toString() ?? '';
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _amountCtrl.dispose();
    _titleCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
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
        if (_categoryId != null && _type != 'transfer')
          'categoryId': _categoryId,
        if (_titleCtrl.text.trim().isNotEmpty) 'title': _titleCtrl.text.trim(),
        if (_noteCtrl.text.trim().isNotEmpty) 'note': _noteCtrl.text.trim(),
        if (_amountCtrl.text.trim().isNotEmpty)
          (_type == 'income' ? 'received' : 'paid'): {
            'amount': _amountCtrl.text.trim(),
            'currency': 'CNY',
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
    final wallets = ctrl.wallets?.items ?? const <WalletItem>[];
    final cats = (ctrl.categories?.items ?? const <CategoryNode>[])
        .where((c) => c.kind == (_type == 'income' ? 'income' : 'expense'))
        .toList();

    return AlertDialog(
      title: Text(widget.editing == null ? '新建常用模板' : '编辑常用模板'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: _nameCtrl,
                decoration: const InputDecoration(
                  labelText: '模板名称 *',
                  hintText: '如 工作日午饭、每月云服务充值',
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _type,
                decoration: const InputDecoration(labelText: '交易类型'),
                items: const [
                  DropdownMenuItem(value: 'expense', child: Text('支出 / 预付消费')),
                  DropdownMenuItem(value: 'income', child: Text('收入')),
                  DropdownMenuItem(value: 'merchant_topup', child: Text('商家充值')),
                  DropdownMenuItem(value: 'transfer', child: Text('账户转账')),
                ],
                onChanged: (v) {
                  if (v != null) setState(() => _type = v);
                },
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _amountCtrl,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  labelText: '预设金额（可选，留空则每次填写）',
                  prefixText: '¥ ',
                ),
              ),
              const SizedBox(height: 12),
              if (_type != 'income')
                DropdownButtonFormField<String?>(
                  initialValue:
                      wallets.any((w) => w.accountId == _fromAccountId)
                          ? _fromAccountId
                          : null,
                  decoration: const InputDecoration(labelText: '默认付款账户'),
                  items: [
                    const DropdownMenuItem(value: null, child: Text('暂不指定')),
                    for (final w in wallets)
                      DropdownMenuItem(
                        value: w.accountId,
                        child: Text(w.name),
                      ),
                  ],
                  onChanged: (v) => setState(() => _fromAccountId = v),
                ),
              if (_type == 'income' ||
                  _type == 'merchant_topup' ||
                  _type == 'transfer') ...[
                const SizedBox(height: 12),
                DropdownButtonFormField<String?>(
                  initialValue: wallets.any((w) => w.accountId == _toAccountId)
                      ? _toAccountId
                      : null,
                  decoration: const InputDecoration(labelText: '默认收款/充值账户'),
                  items: [
                    const DropdownMenuItem(value: null, child: Text('暂不指定')),
                    for (final w in wallets)
                      DropdownMenuItem(
                        value: w.accountId,
                        child: Text(w.name),
                      ),
                  ],
                  onChanged: (v) => setState(() => _toAccountId = v),
                ),
              ],
              if (_type != 'transfer') ...[
                const SizedBox(height: 12),
                DropdownButtonFormField<String?>(
                  initialValue: cats.any((c) => c.id == _categoryId)
                      ? _categoryId
                      : null,
                  decoration: const InputDecoration(labelText: '默认分类'),
                  items: [
                    const DropdownMenuItem(value: null, child: Text('暂不指定')),
                    for (final c in cats)
                      DropdownMenuItem(value: c.id, child: Text(c.name)),
                  ],
                  onChanged: (v) => setState(() => _categoryId = v),
                ),
              ],
              const SizedBox(height: 12),
              TextField(
                controller: _titleCtrl,
                decoration: const InputDecoration(labelText: '默认交易标题（可选）'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _noteCtrl,
                decoration: const InputDecoration(labelText: '默认备注（可选）'),
              ),
              if (_error != null) ...[
                const SizedBox(height: 10),
                Text(_error!,
                    style: TextStyle(
                        color: context.ledgerColors.expense, fontSize: 13)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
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
