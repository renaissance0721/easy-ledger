import 'package:material_ui/material_ui.dart';
import '../state/ledger_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/state_views.dart';

class SettingsPage extends StatelessWidget {
  final Future<void> Function() onSwitchToLocalFile;

  const SettingsPage({super.key, required this.onSwitchToLocalFile});

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final lc = context.ledgerColors;

    return Scaffold(
      appBar: AppBar(title: const Text('设置与偏好')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 780),
          child: ListView(
            padding: const EdgeInsets.all(18),
            children: [
              // Appearance & Defaults
              const _GroupLabel('外观与统计偏好'),
              Card(
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.palette_outlined),
                      title: const Text('主题外观'),
                      subtitle: const Text('支持深浅色切换'),
                      trailing: SegmentedButton<ThemeMode>(
                        segments: const [
                          ButtonSegment(
                            value: ThemeMode.light,
                            label: Text('浅色'),
                          ),
                          ButtonSegment(
                            value: ThemeMode.dark,
                            label: Text('深色'),
                          ),
                          ButtonSegment(
                            value: ThemeMode.system,
                            label: Text('跟随系统'),
                          ),
                        ],
                        selected: {ctrl.themeMode},
                        onSelectionChanged: (s) => ctrl.setThemeMode(s.first),
                        style: const ButtonStyle(
                          visualDensity: VisualDensity.compact,
                        ),
                      ),
                    ),
                    const Divider(),
                    ListTile(
                      leading: const Icon(Icons.analytics_outlined),
                      title: const Text('默认统计视图'),
                      subtitle: Text(
                        ctrl.view == 'cash'
                            ? '资金收支 (cash)：商家充值按扣款计支出'
                            : '实际消费 (consumption)：按真实消费发生计支出',
                      ),
                      trailing: ViewModeSwitcher(
                        view: ctrl.view,
                        onChanged: ctrl.setView,
                      ),
                    ),
                    const Divider(),
                    ListTile(
                      leading: const Icon(Icons.calendar_view_week_outlined),
                      title: const Text('每周起始日'),
                      subtitle: const Text('影响周报表与首页本周汇总'),
                      trailing: DropdownButton<int>(
                        value: ctrl.weekStartsOn,
                        underline: const SizedBox.shrink(),
                        items: const [
                          DropdownMenuItem(value: 1, child: Text('周一')),
                          DropdownMenuItem(value: 7, child: Text('周日')),
                          DropdownMenuItem(value: 6, child: Text('周六')),
                        ],
                        onChanged: (v) {
                          if (v != null) ctrl.setWeekStartsOn(v);
                        },
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),

              // Local Data & Verification Sandbox
              const _GroupLabel('本机存储与验收演示数据源'),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          OfflineStatusPill(
                            label: ctrl.storageBadgeLabel,
                            isDemo: ctrl.storageMode != StorageMode.localFile,
                          ),
                          const Spacer(),
                          Text(
                            '基准币种：CNY · 账本：日常账本',
                            style: TextStyle(fontSize: 12, color: lc.textSecondary),
                          ),
                        ],
                      ),
                      if (ctrl.dbPath != null) ...[
                        const SizedBox(height: 10),
                        Text(
                          '本地 SQLite 路径：${ctrl.dbPath}',
                          style: TextStyle(fontSize: 12, color: lc.textSecondary),
                        ),
                      ],
                      const SizedBox(height: 14),
                      Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        children: [
                          FilledButton.tonalIcon(
                            onPressed: onSwitchToLocalFile,
                            icon: const Icon(Icons.storage_rounded, size: 17),
                            label: const Text('使用本机持久化文件'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () async {
                              await ctrl.switchToDemo(
                                seeded: true,
                                today: '2026-12-19',
                              );
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text('已切换为官方三步验收样例库（内存模式）'),
                                  ),
                                );
                              }
                            },
                            icon: const Icon(Icons.science_outlined, size: 17),
                            label: const Text('载入官方三步验收样例'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () async {
                              await ctrl.switchToDemo(
                                seeded: false,
                                today: '2026-12-19',
                              );
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text('已切换为空账本新用户状态（内存模式）'),
                                  ),
                                );
                              }
                            },
                            icon: const Icon(Icons.layers_clear_outlined, size: 17),
                            label: const Text('切换空账本状态'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 18),

              // Reserved AI Assistant Settings Section (Phase 5)
              const _GroupLabel('应用内 AI 助手（预留设置区 · 第五阶段联调）'),
              Card(
                child: Column(
                  children: [
                    SwitchListTile(
                      secondary: Icon(Icons.auto_awesome_outlined, color: lc.prepaid),
                      title: const Text('显示预留 AI 入口布局预览'),
                      subtitle: const Text(
                        'V0.1.0 测试包默认隐藏未接通入口；开启此开关可检查独立 AI 助手、记账页自然语言入口与“问 AI”预留位置（不发起任何网络或模型调用）。',
                      ),
                      value: ctrl.showAiPreviewSlots,
                      onChanged: ctrl.setShowAiPreviewSlots,
                    ),
                    const Divider(),
                    ListTile(
                      enabled: false,
                      leading: const Icon(Icons.hub_outlined),
                      title: const Text('模型连接方式（直连 API / 本地模型 / VPS 代理）'),
                      subtitle: const Text('独立于账本同步配置 · 密钥交由本机安全存储'),
                      trailing: TagBadge(
                        text: '第五阶段',
                        color: lc.textSecondary,
                        background: lc.surfaceSubtle,
                      ),
                    ),
                    const Divider(),
                    ListTile(
                      enabled: false,
                      leading: const Icon(Icons.admin_panel_settings_outlined),
                      title: const Text('工具权限与审计日志（内置助手 / MCP）'),
                      subtitle: const Text('支持只读、记账、完整管理与自定义授权'),
                      trailing: TagBadge(
                        text: '第五阶段',
                        color: lc.textSecondary,
                        background: lc.surfaceSubtle,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),

              // Reserved Sync & Backup Section (Phase 3 & 4)
              const _GroupLabel('同步、备份与版本信息'),
              Card(
                child: Column(
                  children: [
                    ListTile(
                      enabled: false,
                      leading: const Icon(Icons.cloud_sync_outlined),
                      title: const Text('设备绑定与 VPS 增量同步'),
                      subtitle: const Text('单机模式完全离线可用 · 第四阶段接入'),
                      trailing: TagBadge(
                        text: '第四阶段',
                        color: lc.textSecondary,
                        background: lc.surfaceSubtle,
                      ),
                    ),
                    const Divider(),
                    ListTile(
                      enabled: false,
                      leading: const Icon(Icons.backup_outlined),
                      title: const Text('CSV 导入导出与 WebDAV 加密备份'),
                      subtitle: const Text('第三阶段接入'),
                      trailing: TagBadge(
                        text: '第三阶段',
                        color: lc.textSecondary,
                        background: lc.surfaceSubtle,
                      ),
                    ),
                    const Divider(),
                    ListTile(
                      leading: const Icon(Icons.info_outline_rounded),
                      title: const Text('Easy Ledger Client'),
                      subtitle: Text(
                        'v0.1.0 · Flutter 双端客户端（Windows / Android）· 记账基准日 ${ctrl.effectiveToday}',
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
    );
  }
}

class _GroupLabel extends StatelessWidget {
  final String text;

  const _GroupLabel(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w700,
          color: context.ledgerColors.textSecondary,
        ),
      ),
    );
  }
}
