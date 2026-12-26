import 'package:material_ui/material_ui.dart';
import '../config/app_info.dart';
import '../models/ledger_models.dart';
import '../state/ledger_controller.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../widgets/adaptive_form_sheet.dart';
import '../widgets/anchored_dropdown.dart';
import '../widgets/app_toast.dart';
import '../widgets/currency_rate_dialog.dart';
import '../widgets/ledger_manager_modal.dart';
import '../widgets/state_views.dart';
import 'backup_page.dart';
import 'import_export_page.dart';
import 'sync_page.dart';

class SettingsPage extends StatelessWidget {
  final Future<void> Function() onSwitchToLocalFile;

  const SettingsPage({super.key, required this.onSwitchToLocalFile});

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final lc = context.ledgerColors;
    final cs = Theme.of(context).colorScheme;
    final compact = MediaQuery.sizeOf(context).width < 560;

    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 780),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const _GroupLabel('外观与偏好'),
              Card(
                child: Column(
                  children: [
                    _ResponsiveSettingRow(
                      compact: compact,
                      icon: Icons.palette_outlined,
                      title: '主题外观',
                      control: SegmentedButton<ThemeMode>(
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
                    _ResponsiveSettingRow(
                      compact: compact,
                      icon: Icons.analytics_outlined,
                      title: '默认统计视图',
                      control: ViewModeSwitcher(
                        view: ctrl.view,
                        onChanged: ctrl.setView,
                      ),
                    ),
                    const Divider(),
                    ListTile(
                      leading: const Icon(Icons.calendar_view_week_outlined),
                      title: const Text('每周起始日'),
                      trailing: SizedBox(
                        width: 108,
                        child: AnchoredDropdownField<int>(
                          value: ctrl.weekStartsOn,
                          decoration: const InputDecoration(
                            isDense: true,
                            contentPadding: EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                          ),
                          options: const [
                            AnchoredOption(value: 1, label: '周一'),
                            AnchoredOption(value: 7, label: '周日'),
                            AnchoredOption(value: 6, label: '周六'),
                          ],
                          onChanged: (v) {
                            if (v != null) ctrl.setWeekStartsOn(v);
                          },
                        ),
                      ),
                    ),
                    const Divider(),
                    ListTile(
                      leading: const Icon(Icons.public_rounded),
                      title: const Text('显示时区'),
                      subtitle: Text(
                        LedgerFormat.timezoneLabel(ctrl.displayTimezone),
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => _pickTimezone(context, ctrl),
                    ),
                    const Divider(),
                    ListTile(
                      leading: const Icon(Icons.menu_book_rounded),
                      title: const Text('多账本管理'),
                      subtitle: Text(
                        '已启用 ${ctrl.ledgers.length} 个账本 · 当前：${ctrl.activeLedgerLabel}',
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => LedgerManagerModal.show(context),
                    ),
                    const Divider(),
                    ListTile(
                      leading: const Icon(Icons.currency_exchange_rounded),
                      title: const Text('外币与汇率'),
                      subtitle: Text('已配置 ${ctrl.currencies.length} 种币种'),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => CurrencyRateManagerDialog.show(context),
                    ),
                    const Divider(),
                    ListTile(
                      leading: const Icon(Icons.hub_outlined),
                      title: const Text('网络代理'),
                      subtitle: Text(ctrl.networkProxy.displayLabel),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => _ProxySettingsModal.show(context),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),

              const _GroupLabel('本地存储'),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 12,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          OfflineStatusPill(
                            label: ctrl.storageBadgeLabel,
                            isDemo: ctrl.storageMode != StorageMode.localFile,
                          ),
                          Text(
                            '基准币种 CNY · ${ctrl.activeLedgerLabel}',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: lc.textSecondary,
                            ),
                          ),
                        ],
                      ),
                      if (ctrl.dbPath != null) ...[
                        const SizedBox(height: 10),
                        SelectableText(
                          ctrl.dbPath!,
                          style: TextStyle(
                            fontSize: 12,
                            color: lc.textSecondary,
                          ),
                        ),
                      ],
                      if (ctrl.storageMode != StorageMode.localFile) ...[
                        const SizedBox(height: 12),
                        FilledButton.tonalIcon(
                          onPressed: onSwitchToLocalFile,
                          icon: const Icon(Icons.storage_rounded, size: 17),
                          label: const Text('切回本机账本'),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 18),

              const _GroupLabel('多端同步与备份'),
              Card(
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    ListTile(
                      leading: Icon(
                        ctrl.syncStatus.enabled
                            ? Icons.cloud_done_outlined
                            : Icons.cloud_off_rounded,
                        color: ctrl.syncStatus.conflictCount > 0
                            ? lc.warning
                            : ctrl.syncStatus.enabled
                                ? cs.primary
                                : null,
                      ),
                      title: const Text('多端同步与云端协作'),
                      subtitle: Text(_syncSubtitle(ctrl)),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (ctrl.syncStatus.conflictCount > 0)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              margin: const EdgeInsets.only(right: 6),
                              decoration: BoxDecoration(
                                color: lc.warningContainer,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                '${ctrl.syncStatus.conflictCount} 项冲突',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  color: lc.warning,
                                ),
                              ),
                            ),
                          const Icon(Icons.chevron_right_rounded),
                        ],
                      ),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const SyncPage(),
                        ),
                      ),
                    ),
                    const Divider(),
                    ListTile(
                      leading: const Icon(Icons.import_export_rounded),
                      title: const Text('CSV 与 ZIP 导入导出'),
                      subtitle: const Text('明细 CSV 导出、全量迁移包与列映射导入'),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const ImportExportPage(),
                        ),
                      ),
                    ),
                    const Divider(),
                    ListTile(
                      leading: const Icon(Icons.enhanced_encryption_outlined),
                      title: const Text('加密备份与 WebDAV'),
                      subtitle: const Text('本地 .elb 加密快照、安全恢复与 WebDAV 远程备份'),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const BackupPage(),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),

              const _GroupLabel('关于'),
              Card(
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.info_outline_rounded),
                      title: const Text(AppInfo.appName),
                      subtitle: Text(
                        '${AppInfo.displayVersion} · 记账基准日 ${ctrl.effectiveToday}',
                      ),
                    ),
                    const Divider(),
                    ExpansionTile(
                      shape: const Border(),
                      collapsedShape: const Border(),
                      leading: const Icon(Icons.tune_rounded),
                      title: const Text('更多选项'),
                      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                      children: [
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('显示 AI 入口占位'),
                          value: ctrl.showAiPreviewSlots,
                          onChanged: ctrl.setShowAiPreviewSlots,
                        ),
                        const SizedBox(height: 6),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Wrap(
                            spacing: 10,
                            runSpacing: 10,
                            children: [
                              FilledButton.tonalIcon(
                                onPressed: onSwitchToLocalFile,
                                icon: const Icon(Icons.storage_rounded, size: 17),
                                label: const Text('本机账本'),
                              ),
                              OutlinedButton.icon(
                                onPressed: () async {
                                  await ctrl.switchToDemo(
                                    seeded: true,
                                    today: '2026-12-19',
                                  );
                                  if (context.mounted) {
                                    AppToast.show(context, '已切换到演示账本',
                                        tone: ToastTone.info);
                                  }
                                },
                                icon: const Icon(Icons.science_outlined, size: 17),
                                label: const Text('载入演示数据'),
                              ),
                              OutlinedButton.icon(
                                onPressed: () async {
                                  await ctrl.switchToDemo(
                                    seeded: false,
                                    today: '2026-12-19',
                                  );
                                  if (context.mounted) {
                                    AppToast.show(context, '已切换到空演示账本',
                                        tone: ToastTone.info);
                                  }
                                },
                                icon: const Icon(
                                  Icons.layers_clear_outlined,
                                  size: 17,
                                ),
                                label: const Text('空账本预览'),
                              ),
                            ],
                          ),
                        ),
                      ],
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

  Future<void> _pickTimezone(
    BuildContext context,
    LedgerController ctrl,
  ) async {
    final prev = ctrl.displayTimezone;
    final chosen = await AdaptiveFormModal.show<String>(
      context,
      maxWidth: 480,
      builder: (ctx) => AdaptiveFormScaffold(
        title: '选择显示时区',
        body: ListView.separated(
          padding: const EdgeInsets.symmetric(vertical: 8),
          itemCount: LedgerFormat.timezoneOptions.length,
          separatorBuilder: (_, _) => const Divider(height: 1),
          itemBuilder: (_, i) {
            final opt = LedgerFormat.timezoneOptions[i];
            final selected = opt.id == prev;
            return ListTile(
              title: Text(
                opt.label,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
              trailing: selected
                  ? Icon(
                      Icons.check_rounded,
                      color: Theme.of(ctx).colorScheme.primary,
                    )
                  : null,
              onTap: () => Navigator.of(ctx).pop(opt.id),
            );
          },
        ),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
        ],
      ),
    );
    if (chosen == null || chosen == prev || !context.mounted) return;
    await ctrl.setDisplayTimezone(chosen);
    if (!context.mounted) return;
    AppToast.showUndoable(
      context,
      '时区已切换为：${LedgerFormat.timezoneLabel(chosen)}',
      undoFeedback: '已还原时区设置',
      onUndo: () => ctrl.setDisplayTimezone(prev),
    );
  }

  String _syncSubtitle(LedgerController ctrl) {
    final s = ctrl.syncStatus;
    if (!s.enabled) return '纯本地离线 · 可选绑定自建 VPS 多端同步';
    if (s.pausedAfterRestore) return '同步已暂停 · 需人工确认恢复';
    final hostLabel = s.deviceName.isNotEmpty
        ? s.deviceName
        : (s.serverUrl.isNotEmpty ? s.serverUrl : '自建 VPS');
    if (s.conflictCount > 0) {
      return '存在 ${s.conflictCount} 项冲突待处理 · 待上传 ${s.pendingCount} 条';
    }
    if (s.pendingCount > 0) {
      return '待同步 ${s.pendingCount} 条变更 · $hostLabel';
    }
    return '已同步 · $hostLabel';
  }
}

class _ResponsiveSettingRow extends StatelessWidget {
  final bool compact;
  final IconData icon;
  final String title;
  final Widget control;

  const _ResponsiveSettingRow({
    required this.compact,
    required this.icon,
    required this.title,
    required this.control,
  });

  @override
  Widget build(BuildContext context) {
    if (!compact) {
      return ListTile(
        leading: Icon(icon),
        title: Text(title),
        trailing: control,
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 22),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: Align(
              alignment: Alignment.centerLeft,
              child: control,
            ),
          ),
        ],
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

class _ProxySettingsModal extends StatefulWidget {
  final NetworkProxyConfig initial;

  const _ProxySettingsModal({required this.initial});

  static Future<void> show(BuildContext context) async {
    final ctrl = LedgerScope.of(context);
    final prev = ctrl.networkProxy;
    final saved = await AdaptiveFormModal.show<NetworkProxyConfig>(
      context,
      maxWidth: 460,
      builder: (_) => _ProxySettingsModal(initial: prev),
    );
    if (saved != null && context.mounted) {
      AppToast.showUndoable(
        context,
        '网络代理已更新：${saved.displayLabel}',
        undoFeedback: '已还原网络代理设置',
        onUndo: () async {
          await ctrl.saveNetworkProxy(
            mode: prev.mode,
            host: prev.host,
            port: prev.port,
          );
        },
      );
    }
  }

  @override
  State<_ProxySettingsModal> createState() => _ProxySettingsModalState();
}

class _ProxySettingsModalState extends State<_ProxySettingsModal> {
  late String _mode;
  late final TextEditingController _hostCtrl;
  late final TextEditingController _portCtrl;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _mode = widget.initial.mode;
    _hostCtrl = TextEditingController(text: widget.initial.host);
    _portCtrl = TextEditingController(text: '${widget.initial.port}');
  }

  @override
  void dispose() {
    _hostCtrl.dispose();
    _portCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final ctrl = LedgerScope.of(context);
    final host = _hostCtrl.text.trim();
    final port = int.tryParse(_portCtrl.text.trim()) ?? 0;
    if (_mode == 'http') {
      if (host.isEmpty) {
        setState(() => _error = '请输入代理主机地址（如 127.0.0.1）');
        return;
      }
      if (port < 1 || port > 65535) {
        setState(() => _error = '代理端口需在 1 ~ 65535 之间');
        return;
      }
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final res = await ctrl.saveNetworkProxy(
        mode: _mode,
        host: host.isEmpty ? '127.0.0.1' : host,
        port: port > 0 ? port : 7897,
      );
      if (mounted) Navigator.of(context).pop(res);
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = LedgerFormat.friendlyError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final lc = context.ledgerColors;
    return AdaptiveFormScaffold(
      title: '网络代理设置',
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '统一作用于 VPS 多端同步、在线汇率拉取与 WebDAV 远程备份，仅保存于本机。',
              style: TextStyle(fontSize: 12.5, color: lc.textSecondary),
            ),
            const SizedBox(height: 14),
            SegmentedButton<String>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: 'system', label: Text('跟随系统')),
                ButtonSegment(value: 'direct', label: Text('直连')),
                ButtonSegment(value: 'http', label: Text('本地代理')),
              ],
              selected: {_mode},
              onSelectionChanged: (s) => setState(() {
                _mode = s.first;
                _error = null;
              }),
            ),
            if (_mode == 'http') ...[
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: TextField(
                      controller: _hostCtrl,
                      decoration: const InputDecoration(
                        labelText: '代理地址 *',
                        hintText: '127.0.0.1',
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: TextField(
                      controller: _portCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: '端口 *',
                        hintText: '7897',
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final preset in const [
                    ('Clash · 7897', '127.0.0.1', '7897'),
                    ('Clash · 7890', '127.0.0.1', '7890'),
                    ('v2rayN · 10809', '127.0.0.1', '10809'),
                  ])
                    ActionChip(
                      label: Text(preset.$1, style: const TextStyle(fontSize: 12)),
                      visualDensity: VisualDensity.compact,
                      onPressed: () {
                        _hostCtrl.text = preset.$2;
                        _portCtrl.text = preset.$3;
                      },
                    ),
                ],
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                style: TextStyle(fontSize: 12.5, color: lc.expense),
              ),
            ],
          ],
        ),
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
