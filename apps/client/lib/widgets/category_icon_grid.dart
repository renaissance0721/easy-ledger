import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import '../models/ledger_models.dart';
import '../state/ledger_controller.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import 'category_editor_modal.dart';

/// Category icon grid for both Windows right-pane and Android 4-column picker.
/// - Renders ONLY root categories for [kind].
/// - Tapping a parent selects it immediately AND inserts a full-width sub-category tray
///   directly beneath that parent's row.
/// - Tapping another parent collapses the old tray; tapping the same parent toggles collapse.
/// - Supports nested sub-categories and inline "+ 子分类" creation without losing draft state.
class CategoryIconGrid extends StatefulWidget {
  final String kind; // 'expense' | 'income'
  final String? selectedCategoryId;
  final ValueChanged<String> onSelected;
  /// Popovers stay open while browsing branches. Only a final choice closes them.
  final VoidCallback? onConfirmed;
  final int preferredColumns;
  final bool allowCreate;

  const CategoryIconGrid({
    super.key,
    required this.kind,
    required this.selectedCategoryId,
    required this.onSelected,
    this.onConfirmed,
    this.preferredColumns = 4,
    this.allowCreate = true,
  });

  @override
  State<CategoryIconGrid> createState() => _CategoryIconGridState();
}

class _CategoryIconGridState extends State<CategoryIconGrid> {
  String? _expandedRootId;
  final Set<String> _expandedSubIds = <String>{};
  String? _lastAutoExpandedSelection;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncExpandedForSelection();
  }

  @override
  void didUpdateWidget(covariant CategoryIconGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.kind != widget.kind) {
      _expandedRootId = null;
      _expandedSubIds.clear();
      _lastAutoExpandedSelection = null;
    }
    if (oldWidget.selectedCategoryId != widget.selectedCategoryId) {
      _syncExpandedForSelection();
    }
  }

  void _syncExpandedForSelection() {
    final sel = widget.selectedCategoryId;
    if (sel == null || sel == _lastAutoExpandedSelection) return;
    final ctrl = LedgerScope.of(context);
    final chain = ctrl.categoryAncestorChain(sel);
    if (chain.isEmpty) return;
    _lastAutoExpandedSelection = sel;
    if (chain.length > 1) {
      _expandedRootId = chain.first;
      _expandedSubIds.addAll(chain.sublist(1, chain.length - 1));
    }
  }

  void _confirm(String id) {
    widget.onSelected(id);
    widget.onConfirmed?.call();
  }

  void _handleTapRoot(CategoryNode root) {
    setState(() {
      if (root.children.isEmpty) {
        _expandedRootId = null;
        _expandedSubIds.clear();
      } else if (_expandedRootId == root.id) {
        // Re-tap same parent collapses tray while keeping parent selected.
        _expandedRootId = null;
        _expandedSubIds.clear();
      } else {
        _expandedRootId = root.id;
        _expandedSubIds.clear();
      }
    });
    if (root.children.isEmpty) {
      _confirm(root.id);
    } else {
      widget.onSelected(root.id);
    }
  }

  void _handleTapChild(CategoryNode child) {
    if (child.children.isEmpty) {
      _confirm(child.id);
    } else {
      widget.onSelected(child.id);
      setState(() {
        if (!_expandedSubIds.add(child.id)) {
          _expandedSubIds.remove(child.id);
        }
      });
    }
  }

  Future<void> _quickCreateCategory({CategoryNode? parent}) async {
    final created = await CategoryEditorModal.show(
      context,
      kind: widget.kind,
      initialParentId: parent?.id,
    );
    if (created != null && mounted) {
      final ctrl = LedgerScope.of(context);
      final chain = ctrl.categoryAncestorChain(created.id);
      setState(() {
        if (chain.length > 1) {
          _expandedRootId = chain.first;
          _expandedSubIds.addAll(chain.sublist(1, chain.length - 1));
        }
        _lastAutoExpandedSelection = created.id;
      });
      _confirm(created.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final lc = context.ledgerColors;
    final cs = Theme.of(context).colorScheme;
    final roots = (ctrl.categories?.tree ?? const <CategoryNode>[])
        .where((c) => c.kind == widget.kind)
        .toList();

    return LayoutBuilder(
      builder: (context, constraints) {
        final textScale = MediaQuery.textScalerOf(context).scale(1.0);
        int cols = widget.preferredColumns;
        if (constraints.maxWidth < 330 || textScale > 1.3) {
          cols = math.min(cols, 3);
        } else if (constraints.maxWidth >= 560) {
          cols = math.max(cols, 5);
        }
        cols = math.max(2, cols);

        // Append virtual "+ 新增分类" tile slot if allowed
        final totalItems = roots.length + (widget.allowCreate ? 1 : 0);
        final rowCount = (totalItems / cols).ceil();

        return ListView.builder(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          itemCount: rowCount,
          itemBuilder: (context, rowIdx) {
            final start = rowIdx * cols;
            final end = math.min(start + cols, totalItems);
            CategoryNode? expandedInThisRow;

            final rowChildren = <Widget>[];
            for (int col = 0; col < cols; col++) {
              final idx = start + col;
              if (idx < roots.length) {
                final node = roots[idx];
                if (_expandedRootId == node.id) {
                  expandedInThisRow = node;
                }
                final isSelected = widget.selectedCategoryId == node.id;
                final isAncestorOfSelected = widget.selectedCategoryId != null &&
                    ctrl
                        .categoryAncestorChain(widget.selectedCategoryId)
                        .contains(node.id);
                rowChildren.add(
                  Expanded(
                    child: _RootCategoryCell(
                      node: node,
                      isSelected: isSelected,
                      isAncestorSelected: isAncestorOfSelected && !isSelected,
                      isExpanded: _expandedRootId == node.id,
                      onTap: () => _handleTapRoot(node),
                    ),
                  ),
                );
              } else if (idx == roots.length && widget.allowCreate && idx < end) {
                rowChildren.add(
                  Expanded(
                    child: _AddCategoryCell(
                      onTap: () => _quickCreateCategory(),
                    ),
                  ),
                );
              } else {
                rowChildren.add(const Expanded(child: SizedBox.shrink()));
              }
            }

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: rowChildren,
                  ),
                ),
                // Inline sub-category tray placed directly underneath the parent's row!
                if (expandedInThisRow != null)
                  _SubCategoryTray(
                    parent: expandedInThisRow,
                    selectedCategoryId: widget.selectedCategoryId,
                    expandedSubIds: _expandedSubIds,
                    allowCreate: widget.allowCreate,
                    cs: cs,
                    lc: lc,
                    onTapParentDirectly: () =>
                        _confirm(expandedInThisRow!.id),
                    onTapChild: _handleTapChild,
                    onCreateChild: (p) => _quickCreateCategory(parent: p),
                  ),
              ],
            );
          },
        );
      },
    );
  }
}

class _RootCategoryCell extends StatelessWidget {
  final CategoryNode node;
  final bool isSelected;
  final bool isAncestorSelected;
  final bool isExpanded;
  final VoidCallback onTap;

  const _RootCategoryCell({
    required this.node,
    required this.isSelected,
    required this.isAncestorSelected,
    required this.isExpanded,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final lc = context.ledgerColors;
    final accent = node.color != null
        ? LedgerIcons.parseColor(node.color)
        : LedgerIcons.defaultCategoryColor(node.id, node.kind);
    final active = isSelected || isAncestorSelected;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
          decoration: BoxDecoration(
            color: isSelected
                ? cs.primary.withValues(alpha: 0.14)
                : (isAncestorSelected
                    ? cs.primary.withValues(alpha: 0.06)
                    : Colors.transparent),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: active ? cs.primary : Colors.transparent,
              width: isSelected ? 1.6 : 1,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: isSelected
                          ? cs.primary
                          : accent.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(13),
                    ),
                    child: Icon(
                      LedgerIcons.forCategory(
                        node.icon,
                        node.id,
                        node.kind,
                        name: node.name,
                      ),
                      color: isSelected ? Colors.white : accent,
                      size: 21,
                    ),
                  ),
                  if (node.children.isNotEmpty)
                    Positioned(
                      right: -4,
                      bottom: -4,
                      child: Container(
                        width: 17,
                        height: 17,
                        decoration: BoxDecoration(
                          color: isExpanded ? cs.primary : lc.surfaceSubtle,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: isExpanded ? cs.primary : lc.borderSubtle,
                          ),
                        ),
                        child: Icon(
                          isExpanded
                              ? Icons.keyboard_arrow_up_rounded
                              : Icons.keyboard_arrow_down_rounded,
                          size: 12,
                          color: isExpanded ? Colors.white : lc.textSecondary,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                node.name,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                  color: active ? cs.primary : null,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AddCategoryCell extends StatelessWidget {
  final VoidCallback onTap;

  const _AddCategoryCell({required this.onTap});

  @override
  Widget build(BuildContext context) {
    final lc = context.ledgerColors;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: lc.surfaceSubtle,
                  borderRadius: BorderRadius.circular(13),
                  border: Border.all(color: lc.borderSubtle),
                ),
                child: Icon(Icons.add_rounded,
                    color: lc.textSecondary, size: 22),
              ),
              const SizedBox(height: 6),
              Text(
                '新增分类',
                style: TextStyle(fontSize: 12, color: lc.textSecondary),
                maxLines: 1,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SubCategoryTray extends StatelessWidget {
  final CategoryNode parent;
  final String? selectedCategoryId;
  final Set<String> expandedSubIds;
  final bool allowCreate;
  final ColorScheme cs;
  final LedgerColors lc;
  final VoidCallback onTapParentDirectly;
  final ValueChanged<CategoryNode> onTapChild;
  final ValueChanged<CategoryNode> onCreateChild;

  const _SubCategoryTray({
    required this.parent,
    required this.selectedCategoryId,
    required this.expandedSubIds,
    required this.allowCreate,
    required this.cs,
    required this.lc,
    required this.onTapParentDirectly,
    required this.onTapChild,
    required this.onCreateChild,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10, left: 4, right: 4),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: lc.surfaceSubtle,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: cs.primary.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                '${parent.name} · 子分类',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: cs.primary,
                ),
              ),
              const Spacer(),
              InkWell(
                onTap: onTapParentDirectly,
                borderRadius: BorderRadius.circular(6),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  child: Text(
                    selectedCategoryId == parent.id
                        ? '已选父类本身'
                        : '直接记入「${parent.name}」',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: selectedCategoryId == parent.id
                          ? cs.primary
                          : lc.textSecondary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          _buildChildrenWrap(parent.children, parent),
        ],
      ),
    );
  }

  Widget _buildChildrenWrap(List<CategoryNode> nodes, CategoryNode owner) {
    final expandedDescendants = nodes
        .where((c) => c.children.isNotEmpty && expandedSubIds.contains(c.id))
        .toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final child in nodes)
              ChoiceChip(
                avatar: Icon(
                  LedgerIcons.forCategory(
                    child.icon,
                    child.id,
                    child.kind,
                    name: child.name,
                  ),
                  size: 16,
                  color: selectedCategoryId == child.id ? cs.primary : null,
                ),
                label: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(child.name),
                    if (child.children.isNotEmpty) ...[
                      const SizedBox(width: 2),
                      Icon(
                        expandedSubIds.contains(child.id)
                            ? Icons.keyboard_arrow_up_rounded
                            : Icons.keyboard_arrow_down_rounded,
                        size: 15,
                      ),
                    ],
                  ],
                ),
                selected: selectedCategoryId == child.id,
                onSelected: (_) => onTapChild(child),
              ),
            if (allowCreate)
              ActionChip(
                avatar: const Icon(Icons.add_rounded, size: 15),
                label: const Text('子分类'),
                onPressed: () => onCreateChild(owner),
              ),
          ],
        ),
        for (final sub in expandedDescendants) ...[
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: cs.primary.withValues(alpha: 0.04),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: lc.borderSubtle),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${sub.name} 下级',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: lc.textSecondary,
                  ),
                ),
                const SizedBox(height: 6),
                _buildChildrenWrap(sub.children, sub),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
