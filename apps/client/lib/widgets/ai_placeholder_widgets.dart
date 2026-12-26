import 'package:material_ui/material_ui.dart';
import '../config/app_info.dart';
import '../theme/app_theme.dart';
import 'state_views.dart';

/// Reserved Slot #1: Standalone AI Assistant Page.
class AiAssistantPlaceholderPage extends StatelessWidget {
  const AiAssistantPlaceholderPage({super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final lc = context.ledgerColors;
    return Scaffold(
      appBar: AppBar(
        title: const Text('AI 助手'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: TagBadge(
              text: '暂未接入',
              color: lc.prepaid,
              background: lc.prepaidContainer,
            ),
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 820;
          final conversation = _MockConversationPane(cs: cs, lc: lc);
          if (!wide) return conversation;
          return Row(
            children: [
              SizedBox(
                width: 240,
                child: Container(
                  decoration: BoxDecoration(
                    border: Border(right: BorderSide(color: lc.borderSubtle)),
                  ),
                  child: ListView(
                    padding: const EdgeInsets.all(14),
                    children: [
                      FilledButton.tonalIcon(
                        onPressed: null,
                        icon: const Icon(Icons.add_comment_outlined, size: 18),
                        label: const Text('新建本机对话'),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        '会话历史（本机存储）',
                        style: TextStyle(fontSize: 12, color: lc.textSecondary),
                      ),
                      const SizedBox(height: 8),
                      Card(
                        child: ListTile(
                          dense: true,
                          leading: Icon(Icons.auto_awesome_rounded,
                              size: 18, color: lc.prepaid),
                          title: const Text('快捷记账与统计演示'),
                          subtitle: const Text('静态预留卡片'),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Expanded(child: conversation),
            ],
          );
        },
      ),
    );
  }
}

class _MockConversationPane extends StatelessWidget {
  final ColorScheme cs;
  final LedgerColors lc;

  const _MockConversationPane({required this.cs, required this.lc});

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: lc.prepaidContainer.withValues(alpha: 0.6),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: lc.prepaid.withValues(alpha: 0.3)),
                ),
                child: Row(
                  children: [
                    Icon(Icons.info_outline_rounded, color: lc.prepaid, size: 20),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        '当前版本 ${AppInfo.displayVersion} 为纯离线模式，AI 功能尚未接入。',
                        style: TextStyle(fontSize: 12.5, color: lc.prepaid),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              Align(
                alignment: Alignment.centerRight,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: cs.primary,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: const Text(
                    '微信午饭 35 元，打车 18 元',
                    style: TextStyle(color: Colors.white, fontSize: 14),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.auto_awesome_rounded,
                              size: 18, color: lc.prepaid),
                          const SizedBox(width: 6),
                          const Text(
                            '候选记账草稿（未确认不计入收支）',
                            style: TextStyle(
                                fontWeight: FontWeight.w700, fontSize: 13.5),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Checkbox(value: true, onChanged: null),
                        title: const Text('午饭 · ¥35.00'),
                        subtitle: const Text('餐饮 · 微信钱包 · 已就绪'),
                        trailing: TagBadge(text: '待预览', color: lc.income),
                      ),
                      const Divider(),
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Checkbox(value: false, onChanged: null),
                        title: const Text('打车 · ¥18.00'),
                        subtitle: const Text('交通 · 缺少付款钱包（需补选）'),
                        trailing: TagBadge(text: '待补全', color: lc.warning),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: lc.borderSubtle)),
          ),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  enabled: false,
                  decoration: InputDecoration(
                    hintText: 'AI 功能暂未启用',
                    prefixIcon: const Icon(Icons.auto_awesome_outlined),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              FilledButton(
                onPressed: null,
                child: const Text('发送'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Reserved Slot #3: Context-aware "Ask AI" button + sheet for Dashboard/Wallets/Reports/Detail.
class AskAiContextButton extends StatelessWidget {
  final String pageName;
  final String contextSummary;
  final bool compact;

  const AskAiContextButton({
    super.key,
    required this.pageName,
    required this.contextSummary,
    this.compact = false,
  });

  void _openSheet(BuildContext context) {
    final lc = context.ledgerColors;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.auto_awesome_rounded, color: lc.prepaid),
                const SizedBox(width: 8),
                Text(
                  '问 AI（当前页面：$pageName）',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Chip(
              avatar: const Icon(Icons.filter_alt_outlined, size: 16),
              label: Text('继承范围：$contextSummary'),
            ),
            const SizedBox(height: 12),
            Text(
              '当前版本 ${AppInfo.displayVersion} 为离线模式，AI 对话暂未接入。',
              style: TextStyle(fontSize: 13, color: lc.textSecondary, height: 1.5),
            ),
            const SizedBox(height: 16),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('知道了'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final lc = context.ledgerColors;
    if (compact) {
      return IconButton(
        tooltip: '问 AI',
        onPressed: () => _openSheet(context),
        icon: Icon(Icons.auto_awesome_outlined, size: 20, color: lc.prepaid),
      );
    }
    return OutlinedButton.icon(
      onPressed: () => _openSheet(context),
      icon: Icon(Icons.auto_awesome_outlined, size: 16, color: lc.prepaid),
      label: const Text('问 AI'),
    );
  }
}
