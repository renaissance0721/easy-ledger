import 'package:easy_ledger/easy_ledger.dart';
import 'package:material_ui/material_ui.dart';
import '../models/ledger_models.dart';
import '../state/ledger_controller.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../widgets/state_views.dart';

class CategoriesPage extends StatefulWidget {
  const CategoriesPage({super.key});

  @override
  State<CategoriesPage> createState() => _CategoriesPageState();
}

class _CategoriesPageState extends State<CategoriesPage> {
  String _kind = 'expense';
  bool _includeArchived = false;

  Future<void> _openEditor({CategoryNode? editing, String? parentId}) async {
    final saved = await showDialog<CategoryNode>(
      context: context,
      builder: (_) => _CategoryEditorDialog(
        kind: editing?.kind ?? _kind,
        editing: editing,
        initialParentId: parentId,
      ),
    );
    if (saved != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(editing == null
              ? '已创建分类“${saved.name}”'
              : '已更新分类“${saved.name}”'),
        ),
      );
    }
  }

  Future<void> _toggleArchive(CategoryNode node) async {
    final ctrl = LedgerScope.of(context);
    try {
      if (node.archived) {
        await ctrl.ledger.call('categories.save', {
          'id': node.id,
          'expectedVersion': node.version,
          'archived': false,
          'operationId': EasyLedger.operationId(),
        });
      } else {
        await ctrl.ledger.call('categories.archive', {
          'id': node.id,
          'expectedVersion': node.version,
          'operationId': EasyLedger.operationId(),
        });
      }
      await ctrl.refreshAll();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
              node.archived ? '已恢复分类“${node.name}”' : '已归档分类“${node.name}”（历史报表仍保留显示）'),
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
    final treeData = _includeArchived ? ctrl.allCategories : ctrl.categories;

    if (ctrl.initializing && treeData == null) {
      return const LoadingStateView();
    }
    if (treeData == null) {
      return ErrorStateCard(
        error: ctrl.lastError ?? '无法读取分类树',
        onRetry: ctrl.refreshAll,
      );
    }

    final roots = treeData.tree.where((c) => c.kind == _kind).toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('分类管理'),
        actions: [
          FilterChip(
            label: const Text('含已归档'),
            selected: _includeArchived,
            onSelected: (v) => setState(() => _includeArchived = v),
          ),
          const SizedBox(width: 8),
          FilledButton.icon(
            onPressed: () => _openEditor(),
            icon: const Icon(Icons.add_rounded, size: 18),
            label: const Text('新建分类'),
          ),
          const SizedBox(width: 14),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 840),
          child: ListView(
            padding: const EdgeInsets.all(18),
            children: [
              Row(
                children: [
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'expense', label: Text('支出分类')),
                      ButtonSegment(value: 'income', label: Text('收入分类')),
                    ],
                    selected: {_kind},
                    onSelectionChanged: (s) => setState(() => _kind = s.first),
                  ),
                  const Spacer(),
                  Text(
                    '共 ${treeData.items.where((c) => c.kind == _kind).length} 项',
                    style: TextStyle(
                      fontSize: 13,
                      color: context.ledgerColors.textSecondary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              if (roots.isEmpty)
                EmptyStateCard(
                  icon: Icons.category_outlined,
                  title: '暂无${_kind == 'expense' ? '支出' : '收入'}分类',
                  subtitle: '可以新建一级分类或为现有分类添加子分类。',
                  primaryAction: FilledButton.icon(
                    onPressed: () => _openEditor(),
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('新建分类'),
                  ),
                )
              else
                Card(
                  child: Column(
                    children: [
                      for (int i = 0; i < roots.length; i++) ...[
                        if (i > 0) const Divider(),
                        _CategoryTreeTile(
                          node: roots[i],
                          depth: 0,
                          onAddChild: (parent) =>
                              _openEditor(parentId: parent.id),
                          onEdit: (n) => _openEditor(editing: n),
                          onArchive: _toggleArchive,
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

class _CategoryTreeTile extends StatelessWidget {
  final CategoryNode node;
  final int depth;
  final ValueChanged<CategoryNode> onAddChild;
  final ValueChanged<CategoryNode> onEdit;
  final ValueChanged<CategoryNode> onArchive;

  const _CategoryTreeTile({
    required this.node,
    required this.depth,
    required this.onAddChild,
    required this.onEdit,
    required this.onArchive,
  });

  @override
  Widget build(BuildContext context) {
    final lc = context.ledgerColors;
    final accent = node.color != null
        ? LedgerIcons.parseColor(node.color)
        : LedgerIcons.defaultCategoryColor(node.id, node.kind);

    return Column(
      children: [
        Padding(
          padding: EdgeInsets.only(left: depth * 28.0),
          child: ListTile(
            leading: Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.13),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                LedgerIcons.forCategory(node.icon, node.id, node.kind),
                color: accent,
                size: 19,
              ),
            ),
            title: Row(
              children: [
                Text(
                  node.name,
                  style: TextStyle(
                    fontWeight: depth == 0 ? FontWeight.w700 : FontWeight.w600,
                    color: node.archived ? lc.textSecondary : null,
                    decoration:
                        node.archived ? TextDecoration.lineThrough : null,
                  ),
                ),
                if (node.archived) ...[
                  const SizedBox(width: 8),
                  TagBadge(
                    text: '已归档',
                    color: lc.textSecondary,
                    background: lc.surfaceSubtle,
                  ),
                ],
                if (node.children.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  TagBadge(
                    text: '${node.children.length} 子分类',
                    color: accent,
                  ),
                ],
              ],
            ),
            subtitle: Text(
              'ID: ${node.id} · v${node.version}',
              style: TextStyle(fontSize: 11.5, color: lc.textSecondary),
            ),
            trailing: Wrap(
              spacing: 4,
              children: [
                if (!node.archived)
                  IconButton(
                    tooltip: '添加子分类',
                    icon: const Icon(Icons.subdirectory_arrow_right_rounded,
                        size: 19),
                    onPressed: () => onAddChild(node),
                  ),
                IconButton(
                  tooltip: '编辑分类',
                  icon: const Icon(Icons.edit_outlined, size: 19),
                  onPressed: () => onEdit(node),
                ),
                IconButton(
                  tooltip: node.archived ? '恢复分类' : '归档分类',
                  icon: Icon(
                    node.archived
                        ? Icons.unarchive_outlined
                        : Icons.archive_outlined,
                    size: 19,
                  ),
                  onPressed: () => onArchive(node),
                ),
              ],
            ),
          ),
        ),
        for (final child in node.children) ...[
          const Divider(indent: 40),
          _CategoryTreeTile(
            node: child,
            depth: depth + 1,
            onAddChild: onAddChild,
            onEdit: onEdit,
            onArchive: onArchive,
          ),
        ],
      ],
    );
  }
}

class _CategoryEditorDialog extends StatefulWidget {
  final String kind;
  final CategoryNode? editing;
  final String? initialParentId;

  const _CategoryEditorDialog({
    required this.kind,
    this.editing,
    this.initialParentId,
  });

  @override
  State<_CategoryEditorDialog> createState() => _CategoryEditorDialogState();
}

class _CategoryEditorDialogState extends State<_CategoryEditorDialog> {
  final _nameCtrl = TextEditingController();
  String? _parentId;
  String? _icon;
  String? _color;
  bool _saving = false;
  String? _error;

  bool get _isEditing => widget.editing != null;

  @override
  void initState() {
    super.initState();
    final e = widget.editing;
    if (e != null) {
      _nameCtrl.text = e.name;
      _parentId = e.parentId;
      _icon = e.icon;
      _color = e.color;
    } else {
      _parentId = widget.initialParentId;
      _color = LedgerIcons.toHex(LedgerIcons.palette.first);
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      setState(() => _error = '请输入分类名称');
      return;
    }
    final ctrl = LedgerScope.of(context);
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final args = <String, dynamic>{
        'operationId': EasyLedger.operationId(),
        'name': name,
        'kind': widget.kind,
        'parentId': _parentId,
        if (_icon != null) 'icon': _icon,
        if (_color != null) 'color': _color,
        if (_isEditing) ...{
          'id': widget.editing!.id,
          'expectedVersion': widget.editing!.version,
        },
      };
      final raw = await ctrl.ledger.call('categories.save', args);
      await ctrl.refreshAll();
      if (!mounted) return;
      Navigator.of(context).pop(CategoryNode.fromJson(raw));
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
    final candidates = (ctrl.categories?.items ?? const <CategoryNode>[])
        .where((c) => c.kind == widget.kind && c.id != widget.editing?.id)
        .toList();

    return AlertDialog(
      title: Text(_isEditing
          ? '编辑${widget.kind == 'expense' ? '支出' : '收入'}分类'
          : '新建${widget.kind == 'expense' ? '支出' : '收入'}分类'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _nameCtrl,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: '分类名称 *',
                  hintText: '如 咖啡饮品、房租物业',
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String?>(
                initialValue:
                    candidates.any((c) => c.id == _parentId) ? _parentId : null,
                decoration: const InputDecoration(labelText: '父分类（可选）'),
                items: [
                  const DropdownMenuItem(value: null, child: Text('无（一级分类）')),
                  for (final c in candidates)
                    DropdownMenuItem(value: c.id, child: Text(c.name)),
                ],
                onChanged: (v) => setState(() => _parentId = v),
              ),
              const SizedBox(height: 14),
              const Text('图标',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final entry in LedgerIcons.categoryIcons.entries)
                    InkWell(
                      onTap: () => setState(() => _icon = entry.key),
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: _icon == entry.key
                              ? Theme.of(context)
                                  .colorScheme
                                  .primary
                                  .withValues(alpha: 0.16)
                              : lc.surfaceSubtle,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: _icon == entry.key
                                ? Theme.of(context).colorScheme.primary
                                : lc.borderSubtle,
                          ),
                        ),
                        child: Icon(entry.value, size: 18),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              const Text('颜色',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final c in LedgerIcons.palette)
                    GestureDetector(
                      onTap: () => setState(() => _color = LedgerIcons.toHex(c)),
                      child: Container(
                        width: 26,
                        height: 26,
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
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(_error!, style: TextStyle(color: lc.expense, fontSize: 13)),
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
