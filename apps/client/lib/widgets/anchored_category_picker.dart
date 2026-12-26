import 'package:material_ui/material_ui.dart';
import '../state/ledger_controller.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import 'anchored_dropdown.dart';
import 'category_icon_grid.dart';

/// Unified floating icon-grid category picker for Schedules & Subscriptions.
/// Trigger is a standard InputDecorator matching [AnchoredDropdownField];
/// the panel opens strictly below the field with CategoryIconGrid and
/// never covers the field or pushes following content.
class AnchoredCategoryPicker extends StatelessWidget {
  final String kind; // 'expense' | 'income'
  final String? selectedCategoryId;
  final ValueChanged<String> onChanged;
  final String labelText;
  final String hintText;
  final bool allowClear;
  final String clearLabel;
  final bool enabled;
  final Key? toggleKey;
  final Key? panelKey;
  final double maxHeight;

  const AnchoredCategoryPicker({
    super.key,
    required this.kind,
    required this.selectedCategoryId,
    required this.onChanged,
    this.labelText = '分类',
    this.hintText = '选择分类',
    this.allowClear = false,
    this.clearLabel = '暂不指定',
    this.enabled = true,
    this.toggleKey,
    this.panelKey,
    this.maxHeight = 300,
  });

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final lc = context.ledgerColors;
    final selectedNode = selectedCategoryId == null
        ? null
        : ctrl.categoryById(selectedCategoryId);
    final accent = selectedNode == null
        ? lc.textSecondary
        : (selectedNode.color != null
              ? LedgerIcons.parseColor(selectedNode.color)
              : LedgerIcons.defaultCategoryColor(
                  selectedNode.id,
                  selectedNode.kind,
                ));

    return AnchoredPopover(
      maxHeight: maxHeight,
      panelKey: panelKey,
      anchorBuilder: (ctx, isOpen, toggle) {
        return InkWell(
          key: toggleKey,
          borderRadius: BorderRadius.circular(12),
          onTap: enabled ? toggle : null,
          child: InputDecorator(
            isFocused: isOpen,
            isEmpty: selectedNode == null,
            decoration: InputDecoration(
              labelText: labelText,
              enabled: enabled,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 10,
              ),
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
                      hintText,
                      style: TextStyle(fontSize: 14, color: lc.textSecondary),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
            ),
          ),
        );
      },
      panelBuilder: (ctx, close) {
        return SizedBox(
          height: maxHeight - 14,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 6, 6, 4),
                child: Row(
                  children: [
                    Text(
                      labelText,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: lc.textSecondary,
                      ),
                    ),
                    const Spacer(),
                    if (allowClear)
                      TextButton(
                        onPressed: () {
                          onChanged('');
                          close();
                        },
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                        ),
                        child: Text(clearLabel),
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
              Divider(height: 1, color: lc.borderSubtle),
              Expanded(
                child: CategoryIconGrid(
                  kind: kind,
                  selectedCategoryId: selectedNode?.id,
                  preferredColumns: 4,
                  allowCreate: true,
                  onSelected: (id) {
                    onChanged(id);
                    final picked = ctrl.categoryById(id);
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
