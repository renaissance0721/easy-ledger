import 'package:material_ui/material_ui.dart';
import '../theme/app_theme.dart';

/// Responsive form host:
/// - Desktop / tablet (`width >= 680`): centered rounded Dialog with constrained width.
/// - Mobile (`width < 680`): full-screen modal route with full viewport width & clean AppBar,
///   avoiding the cramped ~260px inner width of Material AlertDialog on narrow phones.
class AdaptiveFormModal {
  AdaptiveFormModal._();

  static Future<T?> show<T>(
    BuildContext context, {
    required WidgetBuilder builder,
    double maxWidth = 500,
    double maxHeight = 760,
  }) {
    final wide = MediaQuery.sizeOf(context).width >= 680;
    if (wide) {
      return showDialog<T>(
        context: context,
        builder: (ctx) => Dialog(
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: maxWidth,
              maxHeight: maxHeight,
            ),
            child: builder(ctx),
          ),
        ),
      );
    }
    return Navigator.of(context).push<T>(
      MaterialPageRoute<T>(
        fullscreenDialog: true,
        builder: builder,
      ),
    );
  }
}

/// Consistent scaffold used inside [AdaptiveFormModal.show] for both Dialog and full-screen mobile.
class AdaptiveFormScaffold extends StatelessWidget {
  final String title;
  final Widget body;
  final List<Widget> actions;
  final VoidCallback? onClose;
  final IconData leadingIcon;

  const AdaptiveFormScaffold({
    super.key,
    required this.title,
    required this.body,
    required this.actions,
    this.onClose,
    this.leadingIcon = Icons.close_rounded,
  });

  @override
  Widget build(BuildContext context) {
    final lc = context.ledgerColors;
    final wide = MediaQuery.sizeOf(context).width >= 680;

    if (!wide) {
      return Scaffold(
        appBar: AppBar(
          title: Text(title),
          leading: IconButton(
            icon: Icon(leadingIcon),
            onPressed: onClose ?? () => Navigator.of(context).maybePop(),
          ),
        ),
        body: body,
        bottomNavigationBar: actions.isEmpty
            ? null
            : SafeArea(
                top: false,
                child: Container(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                  decoration: BoxDecoration(
                    color: Theme.of(context).cardTheme.color ??
                        Theme.of(context).colorScheme.surface,
                    border: Border(top: BorderSide(color: lc.borderSubtle)),
                  ),
                  child: Row(
                    children: [
                      for (int i = 0; i < actions.length; i++) ...[
                        if (i > 0) const SizedBox(width: 10),
                        Expanded(child: actions[i]),
                      ],
                    ],
                  ),
                ),
              ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(22, 18, 12, 12),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.close_rounded, size: 20),
                onPressed: onClose ?? () => Navigator.of(context).maybePop(),
              ),
            ],
          ),
        ),
        Divider(height: 1, color: lc.borderSubtle),
        Flexible(child: body),
        if (actions.isNotEmpty) ...[
          Divider(height: 1, color: lc.borderSubtle),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                for (int i = 0; i < actions.length; i++) ...[
                  if (i > 0) const SizedBox(width: 10),
                  actions[i],
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }
}
