import 'package:easy_ledger/easy_ledger.dart';
import 'package:material_ui/material_ui.dart';
import '../models/ledger_models.dart';
import '../state/ledger_controller.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../utils/pinyin_search.dart';
import '../widgets/anchored_dropdown.dart';
import '../widgets/app_toast.dart';
import '../widgets/category_editor_modal.dart';
import '../widgets/state_views.dart';

class CategoriesPage extends StatefulWidget {
  const CategoriesPage({super.key});

  @override
  State<CategoriesPage> createState() => _CategoriesPageState();
}

class _CategoriesPageState extends State<CategoriesPage> {
  String _kind = 'expense';
  bool _includeArchived = false;
  bool _sortMode = false;
  bool _reordering = false;
  final _searchCtrl = TextEditingController();
  String _searchQuery = '';
  String? _highlightedCategoryId;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  /// Collects every parent node ID that has children under [roots].
  Set<String> _allParentIds(List<CategoryNode> roots) {
    final ids = <String>{};
    void visit(CategoryNode n) {
      if (n.children.isNotEmpty) {
        ids.add(n.id);
        for (final c in n.children) {
          visit(c);
        }
      }
    }

    for (final r in roots) {
      visit(r);
    }
    return ids;
  }

  /// Recursively filters tree for [query], recording ancestor IDs to auto-expand.
  List<CategoryNode> _filterTree(
    List<CategoryNode> nodes,
    String query,
    Set<String> autoExpandIds,
  ) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return nodes;
    final out = <CategoryNode>[];
    for (final n in nodes) {
      final filteredChildren = _filterTree(n.children, q, autoExpandIds);
      final selfMatch = PinyinSearch.matches(n.name, q);
      if (selfMatch || filteredChildren.isNotEmpty) {
        if (filteredChildren.isNotEmpty) {
          autoExpandIds.add(n.id);
        }
        out.add(
          CategoryNode(
            id: n.id,
            name: n.name,
            kind: n.kind,
            parentId: n.parentId,
            archived: n.archived,
            version: n.version,
            icon: n.icon,
            color: n.color,
            children: filteredChildren,
          ),
        );
      }
    }
    return out;
  }

  Future<void> _openEditor({CategoryNode? editing, String? parentId}) async {
    final ctrl = LedgerScope.of(context);
    final saved = await CategoryEditorModal.show(
      context,
      kind: editing?.kind ?? _kind,
      editing: editing,
      initialParentId: parentId,
    );
    if (saved != null && mounted) {
      // Auto-expand ancestor path and highlight the newly created/updated node.
      ctrl.expandAncestorsOf(saved.kind, saved.id);
      setState(() => _highlightedCategoryId = saved.id);
      AppToast.showUndoable(
        context,
        editing == null
            ? '已创建分类“${saved.name}”'
            : '已更新分类“${saved.name}”',
        onUndo: () async {
          if (editing == null) {
            await ctrl.removeCategory(saved);
          } else {
            await ctrl.ledger.call('categories.save', {
              'id': editing.id,
              'expectedVersion': saved.version,
              'operationId': EasyLedger.operationId(),
              'name': editing.name,
              'kind': editing.kind,
              'parentId': editing.parentId,
              if (editing.icon != null) 'icon': editing.icon,
              if (editing.color != null) 'color': editing.color,
            });
            await ctrl.refreshAll();
          }
        },
      );
    }
  }

  Future<void> _reorderSiblings(
    List<CategoryNode> siblings,
    int oldIndex,
    int newIndex,
  ) async {
    if (_reordering) return;
    if (oldIndex == newIndex ||
        oldIndex < 0 ||
        newIndex < 0 ||
        oldIndex >= siblings.length ||
        newIndex >= siblings.length) {
      return;
    }
    final ctrl = LedgerScope.of(context);
    final previousOrder = siblings.map((e) => e.id).toList();
    final ordered = List<String>.from(previousOrder);
    final moved = ordered.removeAt(oldIndex);
    ordered.insert(newIndex, moved);
    final parentId = siblings[oldIndex].parentId;
    final kind = _kind;
    setState(() {
      _reordering = true;
      _highlightedCategoryId = moved;
    });
    try {
      await ctrl.reorderCategories(
        kind: kind,
        parentId: parentId,
        orderedIds: ordered,
      );
      if (mounted) {
        AppToast.showUndoable(
          context,
          '已调整分类顺序',
          onUndo: () => ctrl.reorderCategories(
            kind: kind,
            parentId: parentId,
            orderedIds: previousOrder,
          ),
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

  Future<void> _deleteCategory(CategoryNode node) async {
    final ctrl = LedgerScope.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('删除分类“${node.name}”？'),
        content: const Text(
          '仅无交易、无子分类且无计划/待扣引用的闲置分类可直接删除。\n'
          '若已有历史交易，可先通过交易明细“批量管理 → 改分类”迁移后再删除，或选择归档。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: ctx.ledgerColors.expense,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('确认删除'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await ctrl.removeCategory(node);
      if (!mounted) return;
      AppToast.showUndoable(
        context,
        '已删除分类“${node.name}”',
        undoFeedback: '已恢复分类“${node.name}”',
        onUndo: () async {
          await ctrl.ledger.call('categories.save', {
            'operationId': EasyLedger.operationId(),
            'name': node.name,
            'kind': node.kind,
            'parentId': node.parentId,
            if (node.icon != null) 'icon': node.icon,
            if (node.color != null) 'color': node.color,
          });
          await ctrl.refreshAll();
        },
      );
    } catch (e) {
      if (!mounted) return;
      AppToast.show(context, LedgerFormat.friendlyError(e),
          tone: ToastTone.error);
    }
  }

  Future<void> _toggleArchive(CategoryNode node) async {
    final ctrl = LedgerScope.of(context);
    try {
      final Json raw;
      if (node.archived) {
        raw = await ctrl.ledger.call('categories.save', {
          'id': node.id,
          'expectedVersion': node.version,
          'archived': false,
          'operationId': EasyLedger.operationId(),
        });
      } else {
        raw = await ctrl.ledger.call('categories.archive', {
          'id': node.id,
          'expectedVersion': node.version,
          'operationId': EasyLedger.operationId(),
        });
      }
      final updated = CategoryNode.fromJson(raw);
      await ctrl.refreshAll();
      if (!mounted) return;
      AppToast.showUndoable(
        context,
        node.archived
            ? '已恢复分类“${node.name}”'
            : '已归档分类“${node.name}”',
        onUndo: () async {
          if (node.archived) {
            await ctrl.ledger.call('categories.archive', {
              'id': updated.id,
              'expectedVersion': updated.version,
              'operationId': EasyLedger.operationId(),
            });
          } else {
            await ctrl.ledger.call('categories.save', {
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
      AppToast.show(context, LedgerFormat.friendlyError(e), tone: ToastTone.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final lc = context.ledgerColors;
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

    final rawRoots = treeData.tree.where((c) => c.kind == _kind).toList();
    final isSearching = _searchQuery.trim().isNotEmpty;
    final searchAutoExpanded = <String>{};
    final visibleRoots = isSearching
        ? _filterTree(rawRoots, _searchQuery, searchAutoExpanded)
        : rawRoots;
    final expandedSet =
        isSearching ? searchAutoExpanded : ctrl.expandedCategoryIds(_kind);
    final allExpandable = _allParentIds(rawRoots);

    final narrow = MediaQuery.sizeOf(context).width < 600;
    return Scaffold(
      appBar: AppBar(
        title: Text(narrow ? '分类' : '分类管理'),
        actions: [
          if (narrow) ...[
            if (!isSearching)
              IconButton(
                key: const Key('categories_sort_toggle_btn'),
                tooltip: _sortMode ? '完成排序' : '调整排序',
                onPressed: () => setState(() => _sortMode = !_sortMode),
                icon: Icon(
                  _sortMode ? Icons.check_rounded : Icons.swap_vert_rounded,
                  color: _sortMode
                      ? Theme.of(context).colorScheme.primary
                      : null,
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
                color: _includeArchived
                    ? Theme.of(context).colorScheme.primary
                    : null,
              ),
            ),
          ] else ...[
            if (!isSearching) ...[
              FilterChip(
                key: const Key('categories_sort_toggle_btn'),
                avatar: Icon(
                  _sortMode ? Icons.check_rounded : Icons.swap_vert_rounded,
                  size: 16,
                ),
                label: Text(_sortMode ? '完成排序' : '调整排序'),
                selected: _sortMode,
                onSelected: (v) => setState(() => _sortMode = v),
              ),
              const SizedBox(width: 6),
            ],
            FilterChip(
              label: const Text('含已归档'),
              selected: _includeArchived,
              onSelected: (v) => setState(() => _includeArchived = v),
            ),
          ],
          const SizedBox(width: 6),
          FilledButton.icon(
            onPressed: () => _openEditor(),
            icon: const Icon(Icons.add_rounded, size: 18),
            label: Text(narrow ? '新建' : '新建分类'),
          ),
          const SizedBox(width: 12),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 860),
          child: RefreshIndicator(
            onRefresh: () => ctrl.refreshAll(),
            notificationPredicate: (_) => !_sortMode,
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(18, 18, 18, 14),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
              // Kind switch + Expand/Collapse controls (sort toggle lives in AppBar)
              if (narrow) ...[
                SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'expense', label: Text('支出分类')),
                      ButtonSegment(value: 'income', label: Text('收入分类')),
                    ],
                    selected: {_kind},
                    onSelectionChanged: (s) => setState(() {
                      _kind = s.first;
                      _highlightedCategoryId = null;
                    }),
                  ),
                ),
                if (_sortMode && !isSearching) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: Theme.of(context)
                          .colorScheme
                          .primary
                          .withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.drag_indicator_rounded,
                          size: 16,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            '按住右侧手柄拖动可调整分类顺序',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: Theme.of(context).colorScheme.primary,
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
                ],
                if (!isSearching && allExpandable.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          visualDensity: VisualDensity.compact,
                        ),
                        onPressed: () =>
                            ctrl.setCategoryExpanded(_kind, allExpandable),
                        icon: const Icon(Icons.unfold_more_rounded, size: 17),
                        label: const Text('展开'),
                      ),
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          visualDensity: VisualDensity.compact,
                        ),
                        onPressed: () =>
                            ctrl.setCategoryExpanded(_kind, const []),
                        icon: const Icon(Icons.unfold_less_rounded, size: 17),
                        label: const Text('收起'),
                      ),
                    ],
                  ),
                ],
              ] else
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  alignment: WrapAlignment.spaceBetween,
                  children: [
                    SegmentedButton<String>(
                      segments: const [
                        ButtonSegment(value: 'expense', label: Text('支出分类')),
                        ButtonSegment(value: 'income', label: Text('收入分类')),
                      ],
                      selected: {_kind},
                      onSelectionChanged: (s) => setState(() {
                        _kind = s.first;
                        _highlightedCategoryId = null;
                      }),
                    ),
                    if (!isSearching && allExpandable.isNotEmpty)
                      Wrap(
                        spacing: 4,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          TextButton.icon(
                            onPressed: () =>
                                ctrl.setCategoryExpanded(_kind, allExpandable),
                            icon:
                                const Icon(Icons.unfold_more_rounded, size: 18),
                            label: const Text('全部展开'),
                          ),
                          TextButton.icon(
                            onPressed: () =>
                                ctrl.setCategoryExpanded(_kind, const []),
                            icon:
                                const Icon(Icons.unfold_less_rounded, size: 18),
                            label: const Text('全部收起'),
                          ),
                        ],
                      ),
                  ],
                ),
              const SizedBox(height: 12),
              TextField(
                controller: _searchCtrl,
                onChanged: (v) => setState(() => _searchQuery = v),
                decoration: InputDecoration(
                  hintText: '搜索分类...',
                  prefixIcon: const Icon(Icons.search_rounded, size: 20),
                  isDense: true,
                  suffixIcon: isSearching
                      ? IconButton(
                          icon: const Icon(Icons.close_rounded, size: 18),
                          onPressed: () {
                            _searchCtrl.clear();
                            setState(() => _searchQuery = '');
                          },
                        )
                      : null,
                ),
              ),
                    ],
                  ),
                ),
              ),
              if (visibleRoots.isEmpty)
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  sliver: SliverToBoxAdapter(
                    child: EmptyStateCard(
                      icon: Icons.category_outlined,
                      title: isSearching
                          ? '未找到匹配的分类'
                          : '暂无${_kind == 'expense' ? '支出' : '收入'}分类',
                      subtitle: isSearching
                          ? '清空搜索词即可恢复原折叠状态。'
                          : '可以新建一级分类或为现有分类添加子分类。',
                      primaryAction: isSearching
                          ? OutlinedButton(
                              onPressed: () {
                                _searchCtrl.clear();
                                setState(() => _searchQuery = '');
                              },
                              child: const Text('清空搜索'),
                            )
                          : FilledButton.icon(
                              onPressed: () => _openEditor(),
                              icon: const Icon(Icons.add_rounded, size: 18),
                              label: const Text('新建分类'),
                            ),
                    ),
                  ),
                )
              else if (_sortMode && !isSearching)
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  sliver: SliverReorderableList(
                    itemCount: visibleRoots.length,
                    onReorderItem: (oldIndex, newIndex) {
                      _reorderSiblings(visibleRoots, oldIndex, newIndex);
                    },
                    itemBuilder: (_, i) {
                      final isFirst = i == 0;
                      final isLast = i == visibleRoots.length - 1;
                      final radius = BorderRadius.vertical(
                        top: isFirst ? const Radius.circular(14) : Radius.zero,
                        bottom: isLast ? const Radius.circular(14) : Radius.zero,
                      );
                      return Material(
                        key: ValueKey('cat_root_${visibleRoots[i].id}'),
                        color: Theme.of(context).cardTheme.color ??
                            Theme.of(context).colorScheme.surface,
                        shape: RoundedRectangleBorder(
                          borderRadius: radius,
                          side: BorderSide(color: lc.borderSubtle, width: 0.7),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: _CollapsibleCategoryRow(
                          node: visibleRoots[i],
                          siblings: visibleRoots,
                          siblingIndex: i,
                          depth: 0,
                          sortMode: true,
                          reordering: _reordering,
                          expandedIds: expandedSet,
                          highlightedId: _highlightedCategoryId,
                          searchDisabledToggle: false,
                          onToggleExpand: (id) =>
                              ctrl.toggleCategoryExpanded(_kind, id),
                          onReorderSiblings: _reorderSiblings,
                          onAddChild: (parent) =>
                              _openEditor(parentId: parent.id),
                          onEdit: (n) => _openEditor(editing: n),
                          onArchive: _toggleArchive,
                          onDelete: _deleteCategory,
                        ),
                      );
                    },
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  sliver: SliverToBoxAdapter(
                    child: Card(
                      child: Column(
                        children: [
                          for (int i = 0; i < visibleRoots.length; i++) ...[
                            if (i > 0) const Divider(),
                            _CollapsibleCategoryRow(
                              node: visibleRoots[i],
                              siblings: visibleRoots,
                              siblingIndex: i,
                              depth: 0,
                              sortMode: false,
                              reordering: _reordering,
                              expandedIds: expandedSet,
                              highlightedId: _highlightedCategoryId,
                              searchDisabledToggle: isSearching,
                              onToggleExpand: (id) =>
                                  ctrl.toggleCategoryExpanded(_kind, id),
                              onReorderSiblings: _reorderSiblings,
                              onAddChild: (parent) =>
                                  _openEditor(parentId: parent.id),
                              onEdit: (n) => _openEditor(editing: n),
                              onArchive: _toggleArchive,
                              onDelete: _deleteCategory,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
                sliver: SliverToBoxAdapter(
                  child: Text(
                    _sortMode && !isSearching
                        ? '按住右侧拖动图标上下拖拽调序（拖到屏幕边缘可自动滚动）'
                        : '共 ${treeData.items.where((c) => c.kind == _kind).length} 项分类 · 点击一级分类可展开/收起',
                    style: TextStyle(fontSize: 12, color: lc.textSecondary),
                    textAlign: TextAlign.center,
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

class _CollapsibleCategoryRow extends StatelessWidget {
  final CategoryNode node;
  final List<CategoryNode> siblings;
  final int siblingIndex;
  final int depth;
  final bool sortMode;
  final bool reordering;
  final Set<String> expandedIds;
  final String? highlightedId;
  final bool searchDisabledToggle;
  final ValueChanged<String> onToggleExpand;
  final Future<void> Function(
    List<CategoryNode> siblings,
    int oldIndex,
    int newIndex,
  ) onReorderSiblings;
  final ValueChanged<CategoryNode> onAddChild;
  final ValueChanged<CategoryNode> onEdit;
  final ValueChanged<CategoryNode> onArchive;
  final ValueChanged<CategoryNode> onDelete;

  const _CollapsibleCategoryRow({
    required this.node,
    required this.siblings,
    required this.siblingIndex,
    required this.depth,
    required this.sortMode,
    required this.reordering,
    required this.expandedIds,
    required this.highlightedId,
    required this.searchDisabledToggle,
    required this.onToggleExpand,
    required this.onReorderSiblings,
    required this.onAddChild,
    required this.onEdit,
    required this.onArchive,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final lc = context.ledgerColors;
    final compact = MediaQuery.sizeOf(context).width < 560;
    final accent = node.color != null
        ? LedgerIcons.parseColor(node.color)
        : LedgerIcons.defaultCategoryColor(node.id, node.kind);
    final hasChildren = node.children.isNotEmpty;
    final showArrow = depth == 0 || hasChildren;
    final isArrowOpen = expandedIds.contains(node.id);
    final isExpanded = hasChildren && isArrowOpen;
    final isHighlighted = highlightedId == node.id;

    return Column(
      children: [
        Container(
          color: isHighlighted ? cs.primary.withValues(alpha: 0.08) : null,
          padding: EdgeInsets.only(left: depth * (compact ? 20.0 : 26.0)),
          child: Row(
            children: [
              // Clickable main area: aligned arrow + icon + name + direct child count
              Expanded(
                child: InkWell(
                  onTap: showArrow && !searchDisabledToggle
                      ? () => onToggleExpand(node.id)
                      : null,
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: compact ? 12 : 14,
                      vertical: 12,
                    ),
                    child: Row(
                      children: [
                        if (showArrow) ...[
                          AnimatedRotation(
                            turns: isArrowOpen ? 0.25 : 0.0,
                            duration: const Duration(milliseconds: 180),
                            curve: Curves.easeOutCubic,
                            child: Icon(
                              Icons.keyboard_arrow_right_rounded,
                              size: 20,
                              color: hasChildren
                                  ? lc.textSecondary
                                  : lc.textSecondary.withValues(alpha: 0.45),
                            ),
                          ),
                          const SizedBox(width: 6),
                        ] else if (depth > 0)
                          Padding(
                            padding: const EdgeInsets.only(left: 4, right: 6),
                            child: Icon(
                              Icons.subdirectory_arrow_right_rounded,
                              size: 16,
                              color: lc.textSecondary.withValues(alpha: 0.65),
                            ),
                          ),
                        Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: accent.withValues(alpha: 0.13),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(
                            LedgerIcons.forCategory(
                                node.icon, node.id, node.kind,
                                name: node.name),
                            color: accent,
                            size: 18,
                          ),
                        ),
                        const SizedBox(width: 11),
                        Expanded(
                          child: Row(
                            children: [
                              Flexible(
                                child: Text(
                                  node.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: depth == 0 ? 15 : 14,
                                    fontWeight: depth == 0
                                        ? FontWeight.w700
                                        : FontWeight.w600,
                                    color: node.archived
                                        ? lc.textSecondary
                                        : null,
                                    decoration: node.archived
                                        ? TextDecoration.lineThrough
                                        : null,
                                  ),
                                ),
                              ),
                              if (hasChildren) ...[
                                const SizedBox(width: 8),
                                TagBadge(
                                  text: '${node.children.length} 个子类',
                                  color: accent,
                                ),
                              ],
                              if (node.archived) ...[
                                const SizedBox(width: 6),
                                TagBadge(
                                  text: '已归档',
                                  color: lc.textSecondary,
                                  background: lc.surfaceSubtle,
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              // Independent action buttons / compact menu / drag handle
              Padding(
                padding: EdgeInsets.only(right: compact ? 4 : 8),
                child: sortMode
                    ? ReorderableDragStartListener(
                        index: siblingIndex,
                        enabled: !reordering,
                        child: MouseRegion(
                          cursor: SystemMouseCursors.grab,
                          child: Tooltip(
                            message: '按住拖动调序',
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 8,
                              ),
                              child: Icon(
                                Icons.drag_handle_rounded,
                                size: 22,
                                color: lc.textSecondary,
                              ),
                            ),
                          ),
                        ),
                      )
                    : compact
                        ? AnchoredActionMenu(
                            minWidth: 156,
                            actions: [
                              if (!node.archived)
                                AnchoredMenuAction(
                                  label: '添加子分类',
                                  icon: Icons.add_circle_outline_rounded,
                                  onTap: () => onAddChild(node),
                                ),
                              AnchoredMenuAction(
                                label: '编辑分类',
                                icon: Icons.edit_outlined,
                                onTap: () => onEdit(node),
                              ),
                              AnchoredMenuAction(
                                label: node.archived ? '恢复分类' : '归档分类',
                                icon: node.archived
                                    ? Icons.unarchive_outlined
                                    : Icons.archive_outlined,
                                onTap: () => onArchive(node),
                              ),
                              AnchoredMenuAction(
                                label: '删除分类',
                                icon: Icons.delete_outline_rounded,
                                color: lc.expense,
                                dividerBefore: true,
                                onTap: () => onDelete(node),
                              ),
                            ],
                          )
                        : Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (!node.archived)
                                IconButton(
                                  tooltip: '添加子分类',
                                  icon: const Icon(
                                    Icons.add_circle_outline_rounded,
                                    size: 19,
                                  ),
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
                              IconButton(
                                tooltip: '删除分类',
                                icon: Icon(
                                  Icons.delete_outline_rounded,
                                  size: 19,
                                  color: lc.expense.withValues(alpha: 0.85),
                                ),
                                onPressed: () => onDelete(node),
                              ),
                            ],
                          ),
              ),
            ],
          ),
        ),
        if (isExpanded && sortMode)
          ReorderableListView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            itemCount: node.children.length,
            onReorderItem: (oldIndex, newIndex) =>
                onReorderSiblings(node.children, oldIndex, newIndex),
            itemBuilder: (_, ci) => Container(
              key: ValueKey('cat_child_${node.children[ci].id}'),
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: lc.borderSubtle)),
              ),
              child: _CollapsibleCategoryRow(
                node: node.children[ci],
                siblings: node.children,
                siblingIndex: ci,
                depth: depth + 1,
                sortMode: true,
                reordering: reordering,
                expandedIds: expandedIds,
                highlightedId: highlightedId,
                searchDisabledToggle: searchDisabledToggle,
                onToggleExpand: onToggleExpand,
                onReorderSiblings: onReorderSiblings,
                onAddChild: onAddChild,
                onEdit: onEdit,
                onArchive: onArchive,
                onDelete: onDelete,
              ),
            ),
          )
        else if (isExpanded)
          for (int ci = 0; ci < node.children.length; ci++) ...[
            Divider(indent: 36.0 + depth * 26.0),
            _CollapsibleCategoryRow(
              node: node.children[ci],
              siblings: node.children,
              siblingIndex: ci,
              depth: depth + 1,
              sortMode: false,
              reordering: reordering,
              expandedIds: expandedIds,
              highlightedId: highlightedId,
              searchDisabledToggle: searchDisabledToggle,
              onToggleExpand: onToggleExpand,
              onReorderSiblings: onReorderSiblings,
              onAddChild: onAddChild,
              onEdit: onEdit,
              onArchive: onArchive,
              onDelete: onDelete,
            ),
          ],
      ],
    );
  }
}
