import 'dart:io';

import 'package:material_ui/material_ui.dart';
import '../models/ledger_models.dart';
import '../services/platform_bridge.dart';
import '../state/ledger_controller.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../widgets/adaptive_form_sheet.dart';
import '../widgets/app_toast.dart';
import '../widgets/state_views.dart';

/// Phase 4 Optional Multi-Device VPS Sync, Conflict Center & Cloud Scheduler Page.
/// Unconfigured single-device offline usage remains 100% silent with zero error banners.
class SyncPage extends StatefulWidget {
  const SyncPage({super.key});

  @override
  State<SyncPage> createState() => _SyncPageState();
}

class _SyncPageState extends State<SyncPage> {
  final _urlCtrl = TextEditingController();
  final _secretCtrl = TextEditingController();
  final _deviceNameCtrl = TextEditingController();

  bool _secureStorageAvailable = false;
  bool _rememberToken = true;
  bool _busy = false;
  int _tab = 0; // 0 = sync & bind, 1 = conflicts, 2 = cloud scheduler & devices

  List<SyncConflictItem> _conflicts = const [];
  List<SyncDeviceItem> _devices = const [];
  List<CloudRunItem> _cloudRuns = const [];
  bool _loadingRemote = false;

  @override
  void initState() {
    super.initState();
    _deviceNameCtrl.text = Platform.isAndroid
        ? 'Android 手机'
        : (Platform.isWindows ? 'Windows 电脑' : '本机设备');
    WidgetsBinding.instance.addPostFrameCallback((_) => _initLoad());
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    _secretCtrl.dispose();
    _deviceNameCtrl.dispose();
    super.dispose();
  }

  Future<String?> _getDeviceKey() async {
    if (!_secureStorageAvailable) return null;
    return PlatformBridge.getOrCreateWebdavCredentialKey();
  }

  Future<void> _initLoad() async {
    final ctrl = LedgerScope.of(context);
    final secAvail = await PlatformBridge.isSecureStorageAvailable();
    final st = ctrl.syncStatus;
    if (st.serverUrl.isNotEmpty) _urlCtrl.text = st.serverUrl;
    if (st.deviceName.isNotEmpty) _deviceNameCtrl.text = st.deviceName;
    List<SyncConflictItem> conflicts = const [];
    try {
      conflicts = await ctrl.fetchSyncConflicts();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _secureStorageAvailable = secAvail;
      _rememberToken = secAvail;
      _conflicts = conflicts;
    });
    if (st.enabled && !st.pausedAfterRestore) {
      await _loadRemotePanels();
    }
  }

  Future<void> _loadRemotePanels() async {
    final ctrl = LedgerScope.of(context);
    if (!ctrl.syncStatus.enabled || _loadingRemote) return;
    setState(() => _loadingRemote = true);
    try {
      final key = await _getDeviceKey();
      final results = await Future.wait([
        ctrl.fetchSyncConflicts(),
        ctrl.fetchSyncDevices(credentialKey: key).catchError((_) => <SyncDeviceItem>[]),
        ctrl.fetchCloudSchedulerRuns(credentialKey: key).catchError((_) => <CloudRunItem>[]),
      ]);
      if (!mounted) return;
      setState(() {
        _conflicts = results[0] as List<SyncConflictItem>;
        _devices = results[1] as List<SyncDeviceItem>;
        _cloudRuns = results[2] as List<CloudRunItem>;
        _loadingRemote = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingRemote = false);
    }
  }

  Future<void> _previewAndBind() async {
    if (_busy) return;
    final url = _urlCtrl.text.trim();
    final secret = _secretCtrl.text.trim();
    final devName = _deviceNameCtrl.text.trim();
    if (url.isEmpty || secret.isEmpty) {
      AppToast.show(context, '请填写 VPS 服务地址与访问口令', tone: ToastTone.warning);
      return;
    }
    final ctrl = LedgerScope.of(context);
    setState(() => _busy = true);
    try {
      final preview = await ctrl.syncBindPreview(
        serverUrl: url,
        secret: secret,
        deviceName: devName.isEmpty ? '本机设备' : devName,
      );
      if (!mounted) return;
      setState(() => _busy = false);
      final choice = await AdaptiveFormModal.show<
          ({String mode, bool cloudScheduler})>(
        context,
        maxWidth: 540,
        builder: (_) => _BindPreviewModal(preview: preview),
      );
      if (choice == null || !mounted) return;
      setState(() => _busy = true);
      final key = _rememberToken ? await _getDeviceKey() : null;
      await ctrl.syncBindConfirm(
        serverUrl: preview.serverUrl,
        deviceId: preview.deviceId,
        deviceName: preview.deviceName,
        deviceToken: preview.deviceToken,
        mode: choice.mode,
        credentialKey: key,
        cloudSchedulerEnabled: choice.cloudScheduler,
        cloudTakeoverDate: ctrl.effectiveToday,
      );
      if (!mounted) return;
      _secretCtrl.clear();
      setState(() => _busy = false);
      AppToast.show(context, '已成功绑定多端同步服务器');
      await _loadRemotePanels();
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      AppToast.show(context, LedgerFormat.friendlyError(e),
          tone: ToastTone.error);
    }
  }

  Future<void> _runSyncNow() async {
    if (_busy) return;
    final ctrl = LedgerScope.of(context);
    setState(() => _busy = true);
    try {
      final key = await _getDeviceKey();
      final res = await ctrl.syncRun(credentialKey: key);
      if (!mounted) return;
      setState(() => _busy = false);
      await _loadRemotePanels();
      if (!mounted) return;
      if (res.conflictCount > 0) {
        setState(() => _tab = 1);
        AppToast.show(
          context,
          '同步完成，但发现 ${res.conflictCount} 项冲突需要手动确认',
          tone: ToastTone.warning,
        );
      } else {
        AppToast.show(
          context,
          '同步完成：上传 ${res.pushedCount} 项，拉取 ${res.pulledCount} 项',
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      AppToast.show(context, LedgerFormat.friendlyError(e),
          tone: ToastTone.error);
    }
  }

  Future<void> _resolveConflict(SyncConflictItem item, String resolution) async {
    final ctrl = LedgerScope.of(context);
    setState(() => _busy = true);
    try {
      await ctrl.resolveSyncConflict(
        conflictId: item.id,
        resolution: resolution,
      );
      if (!mounted) return;
      setState(() => _busy = false);
      await _loadRemotePanels();
      if (!mounted) return;
      final label = switch (resolution) {
        'keep_local' => '已保留本机版本（下次同步将覆盖云端）',
        'keep_remote' => '已采用云端权威版本',
        'keep_both' => '已保留云端版本并为本机另存独立副本',
        _ => '冲突已解决',
      };
      AppToast.show(context, label);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      AppToast.show(context, LedgerFormat.friendlyError(e),
          tone: ToastTone.error);
    }
  }

  Future<void> _toggleCloudScheduler(bool enabled) async {
    final ctrl = LedgerScope.of(context);
    setState(() => _busy = true);
    try {
      final key = await _getDeviceKey();
      await ctrl.configureCloudScheduler(
        enabled: enabled,
        takeoverDate: ctrl.effectiveToday,
        credentialKey: key,
      );
      if (!mounted) return;
      setState(() => _busy = false);
      AppToast.show(
        context,
        enabled ? '已开启 VPS 云端周期计划自动调度' : '已切换回纯本地周期调度',
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      AppToast.show(context, LedgerFormat.friendlyError(e),
          tone: ToastTone.error);
    }
  }

  Future<void> _triggerCloudRunNow() async {
    final ctrl = LedgerScope.of(context);
    setState(() => _busy = true);
    try {
      final key = await _getDeviceKey();
      final res = await ctrl.configureCloudScheduler(
        runNow: true,
        credentialKey: key,
      );
      await ctrl.syncRun(credentialKey: key);
      if (!mounted) return;
      setState(() => _busy = false);
      await _loadRemotePanels();
      if (!mounted) return;
      final posted = (res['lastRun'] as Map?)?['postedCount'] ?? 0;
      AppToast.show(context, '云端调度已执行（入账 $posted 笔）并同步至本机');
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      AppToast.show(context, LedgerFormat.friendlyError(e),
          tone: ToastTone.error);
    }
  }

  Future<void> _revokeDevice(SyncDeviceItem dev) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('吊销设备“${dev.name}”？'),
        content: const Text('吊销后该设备的同步凭据将立即失效，无法再上传或拉取账本数据。'),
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
            child: const Text('确认吊销'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final ctrl = LedgerScope.of(context);
    try {
      final key = await _getDeviceKey();
      await ctrl.revokeSyncDevice(deviceId: dev.deviceId, credentialKey: key);
      if (!mounted) return;
      AppToast.show(context, '已吊销设备“${dev.name}”');
      await _loadRemotePanels();
    } catch (e) {
      if (!mounted) return;
      AppToast.show(context, LedgerFormat.friendlyError(e),
          tone: ToastTone.error);
    }
  }

  Future<void> _deleteDevice(SyncDeviceItem dev) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('彻底删除设备“${dev.name}”？'),
        content: const Text('将从服务端设备列表中彻底移除该已吊销设备的记录，此操作不可恢复。'),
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
            child: const Text('彻底删除'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final ctrl = LedgerScope.of(context);
    try {
      final key = await _getDeviceKey();
      await ctrl.deleteSyncDevice(deviceId: dev.deviceId, credentialKey: key);
      if (!mounted) return;
      AppToast.show(context, '已彻底删除设备“${dev.name}”');
      await _loadRemotePanels();
    } catch (e) {
      if (!mounted) return;
      AppToast.show(context, LedgerFormat.friendlyError(e),
          tone: ToastTone.error);
    }
  }

  Future<void> _openCloudRunsPage() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => _CloudSchedulerRunsPage(
          initialRuns: _cloudRuns,
          fetchRuns: () async {
            final ctrl = LedgerScope.of(context);
            final key = await _getDeviceKey();
            final runs = await ctrl.fetchCloudSchedulerRuns(credentialKey: key);
            if (mounted) setState(() => _cloudRuns = runs);
            return runs;
          },
        ),
      ),
    );
  }

  Future<void> _disconnect() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('断开多端同步？'),
        content: const Text(
          '将清除本机的同步连接配置并切回纯本地离线模式，本机所有账本数据与交易均会完整保留。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('确认断开'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final ctrl = LedgerScope.of(context);
    await ctrl.disconnectSync();
    if (!mounted) return;
    setState(() {
      _conflicts = const [];
      _devices = const [];
      _cloudRuns = const [];
      _tab = 0;
    });
    AppToast.show(context, '已断开同步，当前为纯本地离线模式', tone: ToastTone.info);
  }

  ({String label, Color color, IconData icon}) _statusVisual(
    SyncStatusData st,
    LedgerColors lc,
    ColorScheme cs,
  ) {
    return switch (st.state) {
      'synced' => (
          label: '已同步',
          color: lc.income,
          icon: Icons.cloud_done_outlined,
        ),
      'pending' => (
          label: '待上传 ${st.pendingCount} 项',
          color: cs.primary,
          icon: Icons.cloud_upload_outlined,
        ),
      'conflict' => (
          label: '有 ${st.conflictCount} 项冲突待处理',
          color: lc.expense,
          icon: Icons.warning_amber_rounded,
        ),
      'needs_rebind' => (
          label: '覆盖恢复后需重新对齐',
          color: lc.warning,
          icon: Icons.sync_problem_rounded,
        ),
      'offline' => (
          label: '离线（待重连）',
          color: lc.warning,
          icon: Icons.cloud_off_rounded,
        ),
      _ => (
          label: '纯本地离线模式',
          color: lc.textSecondary,
          icon: Icons.devices_outlined,
        ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final lc = context.ledgerColors;
    final cs = Theme.of(context).colorScheme;
    final st = ctrl.syncStatus;
    final vis = _statusVisual(st, lc, cs);

    return Scaffold(
      appBar: AppBar(
        title: const Text('多端同步与云端协作'),
        actions: [
          if (st.enabled && !st.pausedAfterRestore)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: FilledButton.tonalIcon(
                onPressed: _busy || ctrl.syncingNow ? null : _runSyncNow,
                icon: const Icon(Icons.sync_rounded, size: 18),
                label: Text(_busy || ctrl.syncingNow ? '同步中...' : '立即同步'),
              ),
            ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: SegmentedButton<int>(
                  showSelectedIcon: false,
                  segments: [
                    const ButtonSegment(value: 0, label: Text('同步状态与绑定')),
                    ButtonSegment(
                      value: 1,
                      label: Text(
                        _conflicts.isEmpty
                            ? '冲突处理'
                            : '冲突处理 (${_conflicts.length})',
                      ),
                    ),
                    const ButtonSegment(value: 2, label: Text('云端调度与设备')),
                  ],
                  selected: {_tab},
                  onSelectionChanged: (s) => setState(() => _tab = s.first),
                ),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 28),
                  children: [
                    if (_tab == 0) ...[
                      // Live status card
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Row(
                            children: [
                              Container(
                                width: 42,
                                height: 42,
                                decoration: BoxDecoration(
                                  color: vis.color.withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Icon(vis.icon, color: vis.color),
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      vis.label,
                                      style: TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w700,
                                        color: vis.color,
                                      ),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      st.enabled
                                          ? '${st.serverUrl} · 设备「${st.deviceName}」${st.lastSyncedAt != null ? ' · 最近同步 ${LedgerFormat.shortDateTime(st.lastSyncedAt!)}' : ''}'
                                          : '未配置自托管 VPS 服务器，当前所有数据仅保存在本机 SQLite。',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: lc.textSecondary,
                                      ),
                                    ),
                                    if (st.enabled && !st.pausedAfterRestore) ...[
                                      const SizedBox(height: 4),
                                      Text(
                                        '自动同步已开启 · 启动/切回前台拉取 · 记账自动推送 · 前台每 20 秒同步',
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          color: cs.primary,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      if (!st.enabled || st.pausedAfterRestore)
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text(
                                  st.pausedAfterRestore
                                      ? '重新绑定同步基线'
                                      : '绑定自有 VPS 同步服务（可选）',
                                  style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  '可通过仓库内 deploy/docker-compose.yml 一键自托管。首次绑定前将先展示本机与云端数据量对比，由你选择合并、上传本机或采用云端。',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: lc.textSecondary,
                                  ),
                                ),
                                const SizedBox(height: 14),
                                TextField(
                                  controller: _urlCtrl,
                                  decoration: const InputDecoration(
                                    labelText: 'VPS 服务地址 *',
                                    hintText: 'https://ledger.example.com 或 http://192.168.1.10:8787',
                                  ),
                                ),
                                const SizedBox(height: 10),
                                TextField(
                                  controller: _secretCtrl,
                                  obscureText: true,
                                  decoration: const InputDecoration(
                                    labelText: '服务端访问口令 (EASY_LEDGER_SYNC_SECRET) *',
                                    hintText: '仅用于首次颁发设备独立令牌，不会写入备份或导出',
                                  ),
                                ),
                                const SizedBox(height: 10),
                                TextField(
                                  controller: _deviceNameCtrl,
                                  decoration: const InputDecoration(
                                    labelText: '当前设备名称',
                                    hintText: '如 Windows 台式机、Android 手机',
                                  ),
                                ),
                                const SizedBox(height: 8),
                                SwitchListTile(
                                  dense: true,
                                  contentPadding: EdgeInsets.zero,
                                  title: const Text('使用系统安全存储保存设备令牌'),
                                  subtitle: Text(
                                    _secureStorageAvailable
                                        ? (Platform.isWindows
                                            ? '已检测到 Windows DPAPI 安全保护'
                                            : '已检测到 Android Keystore 硬件级保护')
                                        : '当前环境未检测到系统安全存储，令牌仅保留在本次会话内存',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: lc.textSecondary,
                                    ),
                                  ),
                                  value: _rememberToken && _secureStorageAvailable,
                                  onChanged: _secureStorageAvailable
                                      ? (v) => setState(() => _rememberToken = v)
                                      : null,
                                ),
                                const SizedBox(height: 12),
                                FilledButton.icon(
                                  onPressed: _busy ? null : _previewAndBind,
                                  icon: const Icon(Icons.link_rounded, size: 18),
                                  label: Text(_busy ? '正在连接...' : '测试连接并预览对账'),
                                ),
                              ],
                            ),
                          ),
                        )
                      else
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  '同步连接操作',
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 10),
                                Wrap(
                                  spacing: 10,
                                  runSpacing: 10,
                                  children: [
                                    FilledButton.icon(
                                      onPressed: _busy || ctrl.syncingNow
                                          ? null
                                          : _runSyncNow,
                                      icon: const Icon(Icons.sync_rounded,
                                          size: 18),
                                      label: const Text('立即推送并拉取增量'),
                                    ),
                                    OutlinedButton.icon(
                                      style: OutlinedButton.styleFrom(
                                        foregroundColor: lc.expense,
                                      ),
                                      onPressed: _busy ? null : _disconnect,
                                      icon: const Icon(Icons.link_off_rounded,
                                          size: 18),
                                      label: const Text('断开同步（切回单机）'),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                    ] else if (_tab == 1) ...[
                      if (_conflicts.isEmpty)
                        const EmptyStateCard(
                          icon: Icons.verified_outlined,
                          title: '当前无未处理同步冲突',
                          subtitle: '当两台设备离线并发修改同一笔交易或触发跨设备超额退款时，会在这里并排展示差异由你裁决。',
                        )
                      else
                        for (final c in _conflicts) ...[
                          _ConflictCard(
                            item: c,
                            busy: _busy,
                            onResolve: (res) => _resolveConflict(c, res),
                          ),
                          const SizedBox(height: 10),
                        ],
                    ] else ...[
                      if (!st.enabled)
                        const EmptyStateCard(
                          icon: Icons.cloud_queue_rounded,
                          title: '绑定 VPS 后可管理云端调度与多设备',
                          subtitle: '在“同步状态与绑定”页连接你的自托管 VPS 即可开启云端定时任务与查看在线设备。',
                        )
                      else ...[
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                SwitchListTile(
                                  contentPadding: EdgeInsets.zero,
                                  title: const Text(
                                    'VPS 云端接管周期计划入账',
                                    style: TextStyle(fontWeight: FontWeight.w700),
                                  ),
                                  subtitle: Text(
                                    '开启后由 VPS 定时执行自动入账并通过同步下发，手机与电脑离线也不漏记，共享唯一期次 ID 防止重复入账。',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: lc.textSecondary,
                                    ),
                                  ),
                                  value: st.cloudSchedulerEnabled,
                                  onChanged: _busy ? null : _toggleCloudScheduler,
                                ),
                                const SizedBox(height: 8),
                                FilledButton.tonalIcon(
                                  onPressed: _busy ? null : _triggerCloudRunNow,
                                  icon: const Icon(Icons.play_arrow_rounded,
                                      size: 18),
                                  label: const Text('立即在云端执行一次调度并同步'),
                                ),
                                const SizedBox(height: 8),
                                OutlinedButton.icon(
                                  key: const Key('sync_view_cloud_runs_btn'),
                                  onPressed: _openCloudRunsPage,
                                  icon: const Icon(Icons.history_rounded,
                                      size: 18),
                                  label: Text(
                                    _cloudRuns.isEmpty
                                        ? '查看最近云端执行记录'
                                        : '查看最近云端执行记录（${_cloudRuns.length} 次）',
                                  ),
                                ),
                              ],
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
                                    const Text(
                                      '已绑定设备',
                                      style: TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    const Spacer(),
                                    IconButton(
                                      tooltip: '刷新设备列表',
                                      onPressed: _loadingRemote
                                          ? null
                                          : _loadRemotePanels,
                                      icon: const Icon(Icons.refresh_rounded,
                                          size: 19),
                                    ),
                                  ],
                                ),
                                if (_devices.isEmpty)
                                  Text(
                                    '暂无设备信息，点击右上角刷新。',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: lc.textSecondary,
                                    ),
                                  )
                                else
                                  for (final d in _devices) ...[
                                    const Divider(height: 12),
                                    ListTile(
                                      dense: true,
                                      contentPadding: EdgeInsets.zero,
                                      leading: Icon(
                                        d.platform == 'android'
                                            ? Icons.smartphone_rounded
                                            : Icons.computer_rounded,
                                      ),
                                      title: Row(
                                        children: [
                                          Flexible(
                                            child: Text(
                                              d.name,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ),
                                          if (d.current) ...[
                                            const SizedBox(width: 6),
                                            TagBadge(
                                              text: '当前设备',
                                              color: cs.primary,
                                            ),
                                          ],
                                          if (d.revoked) ...[
                                            const SizedBox(width: 6),
                                            TagBadge(
                                              text: '已吊销',
                                              color: lc.expense,
                                              background: lc.expenseContainer,
                                            ),
                                          ],
                                        ],
                                      ),
                                      subtitle: Text(
                                        '${d.platform} · 最近活跃 ${LedgerFormat.shortDateTime(d.lastSeenAt)}',
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          color: lc.textSecondary,
                                        ),
                                      ),
                                      trailing: (!d.revoked && !d.current)
                                          ? TextButton(
                                              onPressed: () => _revokeDevice(d),
                                              child: Text(
                                                '吊销',
                                                style: TextStyle(
                                                  color: lc.expense,
                                                ),
                                              ),
                                            )
                                          : (d.revoked && !d.current)
                                              ? TextButton(
                                                  onPressed: () =>
                                                      _deleteDevice(d),
                                                  child: Text(
                                                    '彻底删除',
                                                    style: TextStyle(
                                                      color: lc.expense,
                                                    ),
                                                  ),
                                                )
                                              : null,
                                    ),
                                  ],
                              ],
                            ),
                          ),
                        ),
                      ],
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BindPreviewModal extends StatefulWidget {
  final SyncBindPreviewData preview;

  const _BindPreviewModal({required this.preview});

  @override
  State<_BindPreviewModal> createState() => _BindPreviewModalState();
}

class _BindPreviewModalState extends State<_BindPreviewModal> {
  String _mode = 'merge';
  late bool _cloudScheduler;

  @override
  void initState() {
    super.initState();
    _cloudScheduler = widget.preview.cloudSchedulerEnabled;
    final serverTx = widget.preview.serverSummary.countOf('transactions');
    final localTx = widget.preview.localSummary.countOf('transactions');
    if (serverTx == 0 && localTx > 0) {
      _mode = 'upload_local';
    } else if (localTx == 0 && serverTx > 0) {
      _mode = 'use_remote';
    }
  }

  @override
  Widget build(BuildContext context) {
    final lc = context.ledgerColors;
    final cs = Theme.of(context).colorScheme;
    final local = widget.preview.localSummary;
    final remote = widget.preview.serverSummary;

    return AdaptiveFormScaffold(
      title: '首次绑定对账预览',
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: _SideCard(
                    title: '本机当前账本',
                    txCount: local.countOf('transactions'),
                    walletCount: local.countOf('wallets'),
                    ledgerCount: local.countOf('ledgers'),
                    color: cs.primary,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _SideCard(
                    title: 'VPS 云端账本',
                    txCount: remote.countOf('transactions'),
                    walletCount: remote.countOf('wallets'),
                    ledgerCount: remote.countOf('ledgers'),
                    color: lc.prepaid,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            const Text(
              '选择首次同步基线策略',
              style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            SegmentedButton<String>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: 'merge', label: Text('合并两端')),
                ButtonSegment(value: 'upload_local', label: Text('本机覆盖云端')),
                ButtonSegment(value: 'use_remote', label: Text('采用云端')),
              ],
              selected: {_mode},
              onSelectionChanged: (s) => setState(() => _mode = s.first),
            ),
            const SizedBox(height: 10),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('同时开启 VPS 云端周期任务托管'),
              value: _cloudScheduler,
              onChanged: (v) => setState(() => _cloudScheduler = v),
            ),
          ],
        ),
      ),
      actions: [
        OutlinedButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(
            (mode: _mode, cloudScheduler: _cloudScheduler),
          ),
          child: const Text('确认绑定并建立基线'),
        ),
      ],
    );
  }
}

class _SideCard extends StatelessWidget {
  final String title;
  final int txCount;
  final int walletCount;
  final int ledgerCount;
  final Color color;

  const _SideCard({
    required this.title,
    required this.txCount,
    required this.walletCount,
    required this.ledgerCount,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final lc = context.ledgerColors;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
          const SizedBox(height: 6),
          Text('交易：$txCount 笔', style: const TextStyle(fontSize: 12.5)),
          Text('钱包：$walletCount 个',
              style: TextStyle(fontSize: 12, color: lc.textSecondary)),
          Text('账本：$ledgerCount 个',
              style: TextStyle(fontSize: 12, color: lc.textSecondary)),
        ],
      ),
    );
  }
}

class _ConflictCard extends StatelessWidget {
  final SyncConflictItem item;
  final bool busy;
  final ValueChanged<String> onResolve;

  const _ConflictCard({
    required this.item,
    required this.busy,
    required this.onResolve,
  });

  String _snapSummary(Map<String, dynamic>? snap) {
    if (snap == null) return '（无快照或已删除）';
    final title = snap['displayTitle'] ?? snap['type'] ?? '';
    final amt = (snap['principal'] as Map?)?['amount'];
    final day = snap['businessDate'] ?? '';
    return '$title${amt != null ? ' · ¥$amt' : ''}${day != '' ? ' · $day' : ''}';
  }

  @override
  Widget build(BuildContext context) {
    final lc = context.ledgerColors;
    final cs = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.warning_amber_rounded, size: 18, color: lc.expense),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    item.message,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: lc.expense,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: lc.surfaceSubtle,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '本机版本：${_snapSummary(item.localSnapshot)}',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: cs.primary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '云端版本：${_snapSummary(item.remoteSnapshot)}',
                    style: const TextStyle(fontSize: 12.5),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.tonal(
                  onPressed: busy ? null : () => onResolve('keep_remote'),
                  child: const Text('采用云端'),
                ),
                FilledButton(
                  onPressed: busy ? null : () => onResolve('keep_local'),
                  child: const Text('保留本机'),
                ),
                if (item.entityType == 'transaction')
                  OutlinedButton(
                    onPressed: busy ? null : () => onResolve('keep_both'),
                    child: const Text('保留双方（另存副本）'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _CloudSchedulerRunsPage extends StatefulWidget {
  final List<CloudRunItem> initialRuns;
  final Future<List<CloudRunItem>> Function() fetchRuns;

  const _CloudSchedulerRunsPage({
    required this.initialRuns,
    required this.fetchRuns,
  });

  @override
  State<_CloudSchedulerRunsPage> createState() =>
      _CloudSchedulerRunsPageState();
}

class _CloudSchedulerRunsPageState extends State<_CloudSchedulerRunsPage> {
  late List<CloudRunItem> _runs;
  bool _loading = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _runs = widget.initialRuns;
    if (_runs.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _refresh());
    }
  }

  Future<void> _refresh() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await widget.fetchRuns();
      if (mounted) {
        setState(() {
          _runs = list;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
          _loading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final lc = context.ledgerColors;
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('最近云端执行记录'),
        actions: [
          IconButton(
            tooltip: '刷新',
            onPressed: _loading ? null : _refresh,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: _loading && _runs.isEmpty
          ? const LoadingStateView(message: '加载云端执行记录...')
          : _error != null && _runs.isEmpty
              ? ErrorStateCard(error: _error!, onRetry: _refresh)
              : _runs.isEmpty
                  ? const EmptyStateCard(
                      icon: Icons.history_rounded,
                      title: '暂无云端执行记录',
                      subtitle: '开启云端周期任务托管后，VPS 每次调度结果会记录在这里。',
                    )
                  : RefreshIndicator(
                      onRefresh: _refresh,
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 720),
                          child: ListView.separated(
                            padding: const EdgeInsets.all(16),
                            itemCount: _runs.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: 8),
                            itemBuilder: (_, i) {
                              final r = _runs[i];
                              return Card(
                                child: ListTile(
                                  leading: Container(
                                    width: 36,
                                    height: 36,
                                    decoration: BoxDecoration(
                                      color: cs.primary.withValues(alpha: 0.1),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: Icon(
                                      Icons.schedule_rounded,
                                      size: 18,
                                      color: cs.primary,
                                    ),
                                  ),
                                  title: Text(
                                    '基准日 ${r.asOfDate}',
                                    style: const TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  subtitle: Text(
                                    '自动入账 ${r.postedCount} 笔 · 待确认 ${r.pendingCount} 笔',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: lc.textSecondary,
                                    ),
                                  ),
                                  trailing: Text(
                                    LedgerFormat.shortDateTime(r.ranAt),
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: lc.textSecondary,
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                    ),
    );
  }
}
