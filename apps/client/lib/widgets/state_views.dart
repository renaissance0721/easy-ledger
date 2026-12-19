import 'package:material_ui/material_ui.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';

class ViewModeSwitcher extends StatelessWidget {
  final String view;
  final ValueChanged<String> onChanged;
  final bool compact;

  const ViewModeSwitcher({
    super.key,
    required this.view,
    required this.onChanged,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final lc = context.ledgerColors;
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: lc.surfaceSubtle,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: lc.borderSubtle),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _TabPill(
            label: compact ? '资金' : '资金收支',
            selected: view == 'cash',
            selectedColor: cs.primary,
            onTap: () => onChanged('cash'),
          ),
          _TabPill(
            label: compact ? '消费' : '实际消费',
            selected: view == 'consumption',
            selectedColor: lc.prepaid,
            onTap: () => onChanged('consumption'),
          ),
        ],
      ),
    );
  }
}

class _TabPill extends StatelessWidget {
  final String label;
  final bool selected;
  final Color selectedColor;
  final VoidCallback onTap;

  const _TabPill({
    required this.label,
    required this.selected,
    required this.selectedColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final lc = context.ledgerColors;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? selectedColor : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected ? Colors.white : lc.textSecondary,
          ),
        ),
      ),
    );
  }
}

class OfflineStatusPill extends StatelessWidget {
  final String label;
  final bool isDemo;

  const OfflineStatusPill({
    super.key,
    required this.label,
    this.isDemo = false,
  });

  @override
  Widget build(BuildContext context) {
    final lc = context.ledgerColors;
    final dotColor = isDemo ? lc.prepaid : lc.income;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: (isDemo ? lc.prepaidContainer : lc.incomeContainer)
            .withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: dotColor.withValues(alpha: 0.3)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: dotColor,
            ),
          ),
        ],
      ),
    );
  }
}

class LoadingStateView extends StatelessWidget {
  final String message;

  const LoadingStateView({super.key, this.message = '正在加载本地账本数据...'});

  @override
  Widget build(BuildContext context) {
    final lc = context.ledgerColors;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(
            width: 28,
            height: 28,
            child: CircularProgressIndicator(strokeWidth: 2.6),
          ),
          const SizedBox(height: 14),
          Text(message, style: TextStyle(color: lc.textSecondary, fontSize: 13.5)),
        ],
      ),
    );
  }
}

class EmptyStateCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final Widget? primaryAction;
  final Widget? secondaryAction;

  const EmptyStateCard({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    this.primaryAction,
    this.secondaryAction,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final lc = context.ledgerColors;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Card(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(
                    color: cs.primary.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Icon(icon, size: 28, color: cs.primary),
                ),
                const SizedBox(height: 16),
                Text(
                  title,
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 13.5,
                    color: lc.textSecondary,
                    height: 1.5,
                  ),
                  textAlign: TextAlign.center,
                ),
                if (primaryAction != null || secondaryAction != null) ...[
                  const SizedBox(height: 22),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    alignment: WrapAlignment.center,
                    children: [
                      ?primaryAction,
                      ?secondaryAction,
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class ErrorStateCard extends StatelessWidget {
  final Object error;
  final VoidCallback? onRetry;
  final String? title;

  const ErrorStateCard({
    super.key,
    required this.error,
    this.onRetry,
    this.title,
  });

  @override
  Widget build(BuildContext context) {
    final lc = context.ledgerColors;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: lc.expenseContainer,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(Icons.error_outline_rounded, color: lc.expense, size: 26),
                ),
                const SizedBox(height: 14),
                Text(
                  title ?? '读取失败',
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                Text(
                  LedgerFormat.friendlyError(error),
                  style: TextStyle(fontSize: 13.5, color: lc.textSecondary, height: 1.45),
                  textAlign: TextAlign.center,
                ),
                if (onRetry != null) ...[
                  const SizedBox(height: 18),
                  FilledButton.icon(
                    onPressed: onRetry,
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    label: const Text('重新加载'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class TagBadge extends StatelessWidget {
  final String text;
  final Color color;
  final Color? background;

  const TagBadge({
    super.key,
    required this.text,
    required this.color,
    this.background,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: background ?? color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}
