import 'package:material_ui/material_ui.dart';
import '../theme/app_theme.dart';
import 'state_views.dart';

/// Reserved Slot #1: Standalone AI Assistant Page (hidden by default in V0.1.0,
/// toggleable via Settings -> AI 助手预览 to verify layout before Phase 5).
class AiAssistantPlaceholderPage extends StatelessWidget {
  const AiAssistantPlaceholderPage({super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final lc = context.ledgerColors;
    return Scaffold(
      appBar: AppBar(
        title: const Text('AI 助手（预留布局）'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: TagBadge(
              text: '第五阶段接入',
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
                        'V0.1.0 当前为离线核心版，不调用模型、同步或远程接口。此页面仅用于验证第五阶段 AI 对话与候选交易卡片的布局预留。',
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
                    hintText: '第五阶段启用：支持直连 API / 本地模型 / VPS 代理...',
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

  const AskAiContextButton({
    super.key,
    required this.pageName,
    required this.contextSummary,
  });

  @override
  Widget build(BuildContext context) {
    final lc = context.ledgerColors;
    return OutlinedButton.icon(
      onPressed: () => showModalBottomSheet<void>(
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
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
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
                '当前为 V0.1.0 布局预留，将在第五阶段接入 ai.chat (source: page_context)，支持按当前账本、日期与双视图口径提问并直接渲染原生图表与交易卡片。',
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
      ),
      icon: Icon(Icons.auto_awesome_outlined, size: 16, color: lc.prepaid),
      label: const Text('问 AI'),
    );
  }
}
