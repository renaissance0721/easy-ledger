import 'package:easy_ledger/easy_ledger.dart';
import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:material_ui/material_ui.dart';
import '../models/ledger_models.dart';
import '../state/ledger_controller.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import 'adaptive_form_sheet.dart';

/// Shared full-featured category create/edit modal used by BOTH
/// `CategoriesPage` and `CategoryIconGrid` ("+ 新增分类" inside TransactionFormPage).
class CategoryEditorModal extends StatefulWidget {
  final String kind;
  final CategoryNode? editing;
  final String? initialParentId;

  const CategoryEditorModal({
    super.key,
    required this.kind,
    this.editing,
    this.initialParentId,
  });

  static Future<CategoryNode?> show(
    BuildContext context, {
    required String kind,
    CategoryNode? editing,
    String? initialParentId,
  }) {
    return AdaptiveFormModal.show<CategoryNode>(
      context,
      maxWidth: 520,
      maxHeight: 740,
      builder: (_) => CategoryEditorModal(
        kind: kind,
        editing: editing,
        initialParentId: initialParentId,
      ),
    );
  }

  @override
  State<CategoryEditorModal> createState() => _CategoryEditorModalState();
}

class _CategoryEditorModalState extends State<CategoryEditorModal> {
  final _nameCtrl = TextEditingController();
  final _iconSearchCtrl = TextEditingController();
  final _groupScrollCtrl = ScrollController();
  String? _parentId;
  String? _icon;
  String? _color;
  int _selectedGroupIndex = 0;
  bool _manualIconPicked = false;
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
      _icon = e.icon ??
          LedgerIcons.suggestCategoryIconKey(e.name, e.kind);
      _manualIconPicked = e.icon != null;
      _color = e.color ?? LedgerIcons.toHex(LedgerIcons.palette.first);
    } else {
      _parentId = widget.initialParentId;
      _icon = widget.kind == 'income' ? 'cat_salary' : 'shopping';
      _color = LedgerIcons.toHex(LedgerIcons.palette.first);
    }
    _syncGroupForIcon(_icon);
  }

  void _syncGroupForIcon(String? iconKey) {
    if (iconKey == null) return;
    for (int i = 0; i < LedgerIcons.categoryIconGroups.length; i++) {
      if (LedgerIcons.categoryIconGroups[i].items
          .any((it) => it.key == iconKey)) {
        _selectedGroupIndex = i;
        break;
      }
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _iconSearchCtrl.dispose();
    _groupScrollCtrl.dispose();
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
    final cs = Theme.of(context).colorScheme;
    final accent = LedgerIcons.parseColor(_color);
    final activeGroup = LedgerIcons.categoryIconGroups[_selectedGroupIndex];

    return AdaptiveFormScaffold(
      title: _isEditing
          ? '编辑${widget.kind == 'expense' ? '支出' : '收入'}分类'
          : (_parentId != null
              ? '新建子分类'
              : '新建${widget.kind == 'expense' ? '支出' : '收入'}分类'),
      body: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.all(20),
        children: [
          // Live Preview Header
          Row(
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: accent.withValues(alpha: 0.35)),
                ),
                child: Icon(
                  LedgerIcons.forCategory(
                    _icon,
                    widget.editing?.id ?? '',
                    widget.kind,
                    name: _nameCtrl.text,
                  ),
                  color: accent,
                  size: 24,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: TextField(
                  controller: _nameCtrl,
                  autofocus: false,
                  onChanged: (value) {
                    if (!_manualIconPicked) {
                      final suggested =
                          LedgerIcons.suggestCategoryIconKey(value, widget.kind);
                      if (suggested != null && suggested != _icon) {
                        setState(() {
                          _icon = suggested;
                          _syncGroupForIcon(suggested);
                        });
                      }
                    }
                  },
                  decoration: const InputDecoration(
                    labelText: '分类名称 *',
                    hintText: '如 早餐、订阅、报销、拼车、Coin',
                  ),
                ),
              ),
            ],
          ),
          if (_parentId != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: lc.surfaceSubtle,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: lc.borderSubtle),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.subdirectory_arrow_right_rounded,
                    size: 16,
                    color: lc.textSecondary,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '所属父分类：${ctrl.categoryPath(_parentId)}',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: lc.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 16),

          // Color selector
          const Text(
            '颜色',
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final c in LedgerIcons.palette)
                GestureDetector(
                  onTap: () => setState(() => _color = LedgerIcons.toHex(c)),
                  child: Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: c,
                      shape: BoxShape.circle,
                      border: _color == LedgerIcons.toHex(c)
                          ? Border.all(color: cs.onSurface, width: 2.5)
                          : null,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 18),

          // Categorized Icon Library + Search
          Row(
            children: [
              Text(
                '图标库（${LedgerIcons.categoryIcons.length} 个）',
                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
              ),
              const Spacer(),
              if (!_manualIconPicked && !_isEditing)
                Text(
                  '输入名称自动匹配',
                  style: TextStyle(fontSize: 11, color: lc.textSecondary),
                ),
            ],
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _iconSearchCtrl,
            autofocus: false,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              isDense: true,
              prefixIcon: const Icon(Icons.search_rounded, size: 18),
              hintText: '搜索图标（如 报销 / 拼车 / 订阅 / coin / AI）',
              suffixIcon: _iconSearchCtrl.text.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.close_rounded, size: 16),
                      onPressed: () {
                        _iconSearchCtrl.clear();
                        setState(() {});
                      },
                    )
                  : null,
            ),
          ),
          const SizedBox(height: 10),
          if (_iconSearchCtrl.text.trim().isEmpty) ...[
            Listener(
              onPointerSignal: (event) {
                if (event is PointerScrollEvent && _groupScrollCtrl.hasClients) {
                  final delta = event.scrollDelta.dy != 0
                      ? event.scrollDelta.dy
                      : event.scrollDelta.dx;
                  final pos = _groupScrollCtrl.position;
                  final target = (_groupScrollCtrl.offset + delta)
                      .clamp(pos.minScrollExtent, pos.maxScrollExtent);
                  _groupScrollCtrl.jumpTo(target);
                }
              },
              child: SingleChildScrollView(
                controller: _groupScrollCtrl,
                scrollDirection: Axis.horizontal,
                physics: const ClampingScrollPhysics(),
                child: Row(
                  children: [
                    for (int i = 0; i < LedgerIcons.categoryIconGroups.length; i++)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          label: Text(LedgerIcons.categoryIconGroups[i].group),
                          selected: _selectedGroupIndex == i,
                          onSelected: (_) =>
                              setState(() => _selectedGroupIndex = i),
                          visualDensity: VisualDensity.compact,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],
          Builder(
            builder: (_) {
              final searchQuery = _iconSearchCtrl.text.trim();
              final items = searchQuery.isNotEmpty
                  ? LedgerIcons.searchCategoryIcons(searchQuery)
                      .map((e) => (key: e.key, label: e.label, icon: e.icon))
                      .toList()
                  : activeGroup.items;
              if (items.isEmpty) {
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Center(
                    child: Text(
                      '未找到与“$searchQuery”匹配的图标',
                      style: TextStyle(fontSize: 12.5, color: lc.textSecondary),
                    ),
                  ),
                );
              }
              return Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final item in items)
                    Tooltip(
                      message: item.label,
                      child: InkWell(
                        onTap: () => setState(() {
                          _icon = item.key;
                          _manualIconPicked = true;
                        }),
                        borderRadius: BorderRadius.circular(12),
                        child: Container(
                          width: 68,
                          padding: const EdgeInsets.symmetric(
                            vertical: 8,
                            horizontal: 4,
                          ),
                          decoration: BoxDecoration(
                            color: _icon == item.key
                                ? accent.withValues(alpha: 0.14)
                                : lc.surfaceSubtle,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: _icon == item.key ? accent : lc.borderSubtle,
                              width: _icon == item.key ? 1.5 : 1,
                            ),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                item.icon,
                                size: 21,
                                color: _icon == item.key ? accent : cs.onSurface,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                item.label,
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: _icon == item.key
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  color: _icon == item.key
                                      ? accent
                                      : lc.textSecondary,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!, style: TextStyle(color: lc.expense, fontSize: 13)),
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
