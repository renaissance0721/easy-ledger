import 'package:material_ui/material_ui.dart';
import '../models/ledger_models.dart';
import '../state/ledger_controller.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../widgets/adaptive_form_sheet.dart';
import '../widgets/anchored_dropdown.dart';
import '../widgets/app_toast.dart';
import '../widgets/state_views.dart';

const _ledgerIcons = <({String key, IconData icon, String label})>[
  (key: 'book', icon: Icons.menu_book_rounded, label: '日常'),
  (key: 'flight', icon: Icons.flight_takeoff_rounded, label: '旅行'),
  (key: 'home', icon: Icons.home_work_rounded, label: '装修'),
  (key: 'work', icon: Icons.business_center_rounded, label: '工作'),
  (key: 'family', icon: Icons.family_restroom_rounded, label: '家庭'),
  (key: 'car', icon: Icons.directions_car_rounded, label: '车辆'),
  (key: 'pet', icon: Icons.pets_rounded, label: '宠物'),
  (key: 'school', icon: Icons.school_rounded, label: '学习'),
  (key: 'savings', icon: Icons.savings_rounded, label: '专项'),
  (key: 'sports', icon: Icons.fitness_center_rounded, label: '运动'),
];

const _ledgerColors = <String>[
  '#0F766E',
  '#2563EB',
  '#6366F1',
  '#059669',
  '#D97706',
  '#DC2626',
  '#DB2777',
  '#0284C7',
  '#7C3AED',
  '#475569',
];

IconData ledgerIconData(String? key) {
  for (final item in _ledgerIcons) {
    if (item.key == key) return item.icon;
  }
  return Icons.menu_book_rounded;
}

/// Compact pill button for switching active ledger (`全部账本` or specific ledger)
/// and jumping to the Ledger Manager modal.
class LedgerSwitcherButton extends StatelessWidget {
  final bool expanded;

  const LedgerSwitcherButton({super.key, this.expanded = false});

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final cs = Theme.of(context).colorScheme;
    final active = ctrl.activeLedger;
    final accent = active != null
        ? LedgerIcons.parseColor(active.color)
        : cs.primary;
    final label = ctrl.activeLedgerLabel;

    return AnchoredActionMenu(
      alignEnd: false,
      minWidth: 210,
      maxWidth: 260,
      actions: [
        AnchoredMenuAction(
          label: '全部账本',
          subtitle: '跨账本去重汇总',
          icon: Icons.layers_rounded,
          selected: ctrl.activeLedgerId == null,
          onTap: () => ctrl.setActiveLedger(null),
        ),
        for (int i = 0; i < ctrl.ledgers.length; i++)
          AnchoredMenuAction(
            label: ctrl.ledgers[i].name,
            dividerBefore: i == 0,
            leading: Icon(
              ledgerIconData(ctrl.ledgers[i].icon),
              size: 18,
              color: LedgerIcons.parseColor(ctrl.ledgers[i].color),
            ),
            selected: ctrl.activeLedgerId == ctrl.ledgers[i].id,
            onTap: () => ctrl.setActiveLedger(ctrl.ledgers[i].id),
          ),
        AnchoredMenuAction(
          label: '管理多账本...',
          icon: Icons.tune_rounded,
          dividerBefore: true,
          onTap: () => LedgerManagerModal.show(context),
        ),
      ],
      anchorBuilder: (ctx, isOpen, toggle) => InkWell(
        onTap: toggle,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          width: expanded ? double.infinity : null,
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
          decoration: BoxDecoration(
            color: accent.withValues(alpha: isOpen ? 0.14 : 0.08),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: accent.withValues(alpha: isOpen ? 0.55 : 0.25),
            ),
          ),
          child: Row(
            mainAxisSize: expanded ? MainAxisSize.max : MainAxisSize.min,
            children: [
              Icon(
                active != null
                    ? ledgerIconData(active.icon)
                    : Icons.layers_rounded,
                size: 16,
                color: accent,
              ),
              const SizedBox(width: 7),
              if (expanded)
                Expanded(
                  child: Text(
                    label,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: accent,
                    ),
                  ),
                )
              else
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 110),
                  child: Text(
                    label,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: accent,
                    ),
                  ),
                ),
              const SizedBox(width: 2),
              Icon(
                isOpen
                    ? Icons.keyboard_arrow_up_rounded
                    : Icons.unfold_more_rounded,
                size: 16,
                color: accent,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Modal to manage independent ledgers (create, edit, archive/restore).
class LedgerManagerModal extends StatefulWidget {
  const LedgerManagerModal({super.key});

  static Future<void> show(BuildContext context) {
    return AdaptiveFormModal.show<void>(
      context,
      maxWidth: 540,
      builder: (_) => const LedgerManagerModal(),
    );
  }

  @override
  State<LedgerManagerModal> createState() => _LedgerManagerModalState();
}

class _LedgerManagerModalState extends State<LedgerManagerModal> {
  bool _showArchived = false;
  bool _showEditor = false;
  LedgerItem? _editing;

  final _nameCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  String _icon = 'book';
  String _color = _ledgerColors.first;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _descCtrl.dispose();
    super.dispose();
  }

  void _openCreate() {
    setState(() {
      _editing = null;
      _nameCtrl.clear();
      _descCtrl.clear();
      _icon = 'flight';
      _color = _ledgerColors[1];
      _error = null;
      _showEditor = true;
    });
  }

  void _openEdit(LedgerItem item) {
    setState(() {
      _editing = item;
      _nameCtrl.text = item.name;
      _descCtrl.text = item.description ?? '';
      _icon = item.icon ?? 'book';
      _color = item.color ?? _ledgerColors.first;
      _error = null;
      _showEditor = true;
    });
  }

  Future<void> _save() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      setState(() => _error = '请输入账本名称');
      return;
    }
    final ctrl = LedgerScope.of(context);
    final prev = _editing;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final saved = await ctrl.saveLedger(
        id: prev?.id,
        expectedVersion: prev?.version,
        name: name,
        description: _descCtrl.text.trim(),
        icon: _icon,
        color: _color,
      );
      if (!mounted) return;
      final isEdit = prev != null;
      setState(() {
        _saving = false;
        _showEditor = false;
        _editing = null;
      });
      AppToast.showUndoable(
        context,
        isEdit ? '已更新账本“$name”' : '已创建账本“$name”',
        onUndo: () async {
          if (isEdit) {
            await ctrl.saveLedger(
              id: prev.id,
              expectedVersion: saved.version,
              name: prev.name,
              description: prev.description ?? '',
              icon: prev.icon,
              color: prev.color,
            );
          } else {
            await ctrl.removeLedger(saved);
          }
        },
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = LedgerFormat.friendlyError(e);
      });
    }
  }

  Future<void> _openLinkAllDialog(LedgerItem source) async {
    final ctrl = LedgerScope.of(context);
    final targets = ctrl.ledgers.where((l) => l.id != source.id).toList();
    if (targets.isEmpty) {
      AppToast.show(context, '请先新建至少 2 个有效账本', tone: ToastTone.info);
      return;
    }
    String targetId = targets.any((l) => l.id == 'ledger_daily')
        ? 'ledger_daily'
        : targets.first.id;
    final action = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: Text('「${source.name}」整本跨账本关联'),
          content: SizedBox(
            width: 390,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '可将本账本下的全部有效交易一键计入或移出目标账本统计。\n钱包余额始终只扣一次，移出仅解除关联不会删除交易。',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: ctx.ledgerColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 14),
                AnchoredDropdownField<String>(
                  value: targetId,
                  decoration: const InputDecoration(labelText: '目标统计账本'),
                  options: [
                    for (final t in targets)
                      AnchoredOption(value: t.id, label: t.name),
                  ],
                  onChanged: (v) {
                    if (v != null) setDlg(() => targetId = v);
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(null),
              child: const Text('取消'),
            ),
            OutlinedButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('整本移出'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('整本计入'),
            ),
          ],
        ),
      ),
    );
    if (action == null || !mounted) return;
    try {
      final res = await ctrl.setLinkAll(
        sourceLedgerId: source.id,
        targetLedgerId: targetId,
        linked: action,
      );
      if (!mounted) return;
      final targetName = ctrl.ledgerName(targetId);
      if (res.affectedCount == 0) {
        AppToast.show(
          context,
          action
              ? '「${source.name}」全部交易已计入「$targetName」'
              : '「${source.name}」没有关联到「$targetName」的交易',
          tone: ToastTone.info,
        );
        return;
      }
      final msg = action
          ? '已将 ${res.affectedCount} 笔交易计入「$targetName」'
          : '已将 ${res.affectedCount} 笔交易移出「$targetName」';
      if (res.undoOperationId != null) {
        AppToast.showUndoable(
          context,
          msg,
          undoFeedback: '已撤销整本跨账本关联',
          onUndo: () => ctrl.undoRawOperation(res.undoOperationId!),
        );
      } else {
        AppToast.show(context, msg);
      }
    } catch (e) {
      if (!mounted) return;
      AppToast.show(context, LedgerFormat.friendlyError(e),
          tone: ToastTone.error);
    }
  }

  Future<void> _toggleArchive(LedgerItem item) async {
    final ctrl = LedgerScope.of(context);
    try {
      final updated = await ctrl.archiveLedger(item, archived: !item.archived);
      if (!mounted) return;
      AppToast.showUndoable(
        context,
        item.archived ? '已恢复账本“${item.name}”' : '已归档账本“${item.name}”',
        onUndo: () async {
          await ctrl.archiveLedger(updated, archived: item.archived);
        },
      );
    } catch (e) {
      if (!mounted) return;
      AppToast.show(context, LedgerFormat.friendlyError(e),
          tone: ToastTone.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final lc = context.ledgerColors;
    final cs = Theme.of(context).colorScheme;
    final items = _showArchived ? ctrl.allLedgers : ctrl.ledgers;

    return PopScope(
      canPop: !_showEditor,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _showEditor) {
          setState(() {
            _showEditor = false;
            _editing = null;
            _error = null;
          });
        }
      },
      child: AdaptiveFormScaffold(
        title: _showEditor
            ? (_editing != null ? '编辑账本' : '新建账本')
            : '多账本管理',
        leadingIcon:
            _showEditor ? Icons.arrow_back_rounded : Icons.close_rounded,
        onClose: _showEditor
            ? () => setState(() {
                  _showEditor = false;
                  _editing = null;
                  _error = null;
                })
            : null,
        body: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
          child: _showEditor
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: _nameCtrl,
                    autofocus: false,
                  decoration: const InputDecoration(
                    labelText: '账本名称 *',
                    hintText: '如 旅行账本、装修账本、工作报销',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _descCtrl,
                  decoration: const InputDecoration(
                    labelText: '简介（可选）',
                    hintText: '用于说明账本用途',
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  '图标',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: lc.textSecondary,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final entry in _ledgerIcons)
                      ChoiceChip(
                        avatar: Icon(entry.icon, size: 16),
                        label: Text(entry.label),
                        selected: _icon == entry.key,
                        onSelected: (_) => setState(() => _icon = entry.key),
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                Text(
                  '色标',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: lc.textSecondary,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    for (final hex in _ledgerColors)
                      GestureDetector(
                        onTap: () => setState(() => _color = hex),
                        child: Container(
                          width: 28,
                          height: 28,
                          decoration: BoxDecoration(
                            color: LedgerIcons.parseColor(hex),
                            shape: BoxShape.circle,
                            border: _color == hex
                                ? Border.all(color: cs.onSurface, width: 2.5)
                                : null,
                          ),
                        ),
                      ),
                  ],
                ),
                if (_error != null) ...[
                  const SizedBox(height: 10),
                  Text(_error!, style: TextStyle(color: lc.expense, fontSize: 12.5)),
                ],
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    FilterChip(
                      label: const Text('含已归档'),
                      selected: _showArchived,
                      onSelected: (v) => setState(() => _showArchived = v),
                    ),
                    const Spacer(),
                    FilledButton.tonalIcon(
                      onPressed: _openCreate,
                      icon: const Icon(Icons.add_rounded, size: 17),
                      label: const Text('新建账本'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                for (final l in items) ...[
                  Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: ListTile(
                      leading: CircleAvatar(
                        backgroundColor:
                            LedgerIcons.parseColor(l.color).withValues(alpha: 0.14),
                        child: Icon(
                          ledgerIconData(l.icon),
                          size: 19,
                          color: LedgerIcons.parseColor(l.color),
                        ),
                      ),
                      title: Row(
                        children: [
                          Flexible(
                            child: Text(
                              l.name,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontWeight: FontWeight.w700),
                            ),
                          ),
                          if (l.isDefault) ...[
                            const SizedBox(width: 6),
                            TagBadge(
                              text: '默认',
                              color: cs.primary,
                              background: cs.primary.withValues(alpha: 0.1),
                            ),
                          ],
                          if (l.archived) ...[
                            const SizedBox(width: 6),
                            TagBadge(
                              text: '已归档',
                              color: lc.textSecondary,
                              background: lc.surfaceSubtle,
                            ),
                          ],
                        ],
                      ),
                      subtitle: Text(
                        l.description != null && l.description!.isNotEmpty
                            ? '${l.description} · ${l.transactionCount} 笔交易'
                            : '${l.transactionCount} 笔交易',
                        style: TextStyle(fontSize: 12, color: lc.textSecondary),
                      ),
                      trailing: MediaQuery.sizeOf(context).width < 560
                          ? AnchoredActionMenu(
                              minWidth: 168,
                              actions: [
                                if (!l.archived && ctrl.ledgers.length > 1)
                                  AnchoredMenuAction(
                                    label: '整本跨账本关联',
                                    icon: Icons.link_rounded,
                                    onTap: () => _openLinkAllDialog(l),
                                  ),
                                AnchoredMenuAction(
                                  label: '编辑',
                                  icon: Icons.edit_outlined,
                                  onTap: () => _openEdit(l),
                                ),
                                if (!l.isDefault)
                                  AnchoredMenuAction(
                                    label: l.archived ? '恢复' : '归档',
                                    icon: l.archived
                                        ? Icons.unarchive_outlined
                                        : Icons.archive_outlined,
                                    onTap: () => _toggleArchive(l),
                                  ),
                              ],
                            )
                          : Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (!l.archived && ctrl.ledgers.length > 1)
                                  IconButton(
                                    tooltip: '整本跨账本关联',
                                    icon: const Icon(Icons.link_rounded,
                                        size: 19),
                                    onPressed: () => _openLinkAllDialog(l),
                                  ),
                                IconButton(
                                  tooltip: '编辑',
                                  icon:
                                      const Icon(Icons.edit_outlined, size: 19),
                                  onPressed: () => _openEdit(l),
                                ),
                                if (!l.isDefault)
                                  IconButton(
                                    tooltip: l.archived ? '恢复' : '归档',
                                    icon: Icon(
                                      l.archived
                                          ? Icons.unarchive_outlined
                                          : Icons.archive_outlined,
                                      size: 19,
                                    ),
                                    onPressed: () => _toggleArchive(l),
                                  ),
                              ],
                            ),
                    ),
                  ),
                ],
              ],
            ),
      ),
      actions: _showEditor
          ? [
              OutlinedButton(
                onPressed: _saving
                    ? null
                    : () => setState(() {
                          _showEditor = false;
                          _editing = null;
                          _error = null;
                        }),
                child: const Text('返回'),
              ),
              FilledButton(
                onPressed: _saving ? null : _save,
                child: Text(_saving ? '保存中...' : '保存'),
              ),
            ]
          : [
              FilledButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('完成'),
              ),
            ],
      ),
    );
  }
}
