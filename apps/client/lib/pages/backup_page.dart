import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../models/ledger_models.dart';
import '../services/platform_bridge.dart';
import '../state/ledger_controller.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../widgets/adaptive_form_sheet.dart';
import '../widgets/app_toast.dart';
import '../widgets/state_views.dart';

/// Phase 3 Independent Encrypted Backup (.elb) & WebDAV Remote Backup Management Page.
/// Strictly separates WebDAV login password, OS secure credentialKey, and backup passphrase.
class BackupPage extends StatefulWidget {
  const BackupPage({super.key});

  @override
  State<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends State<BackupPage> {
  int _tab = 0; // 0 = Local .elb, 1 = WebDAV

  // Local backup state
  bool _localEncrypted = true;
  final _localPassCtrl = TextEditingController();
  bool _localBusy = false;
  List<LocalBackupFile> _localFiles = const [];
  String? _localBackupDir;

  // WebDAV state
  WebDavConfigData _webdavCfg = const WebDavConfigData();
  final _davUrlCtrl = TextEditingController();
  final _davDirCtrl = TextEditingController(text: 'EasyLedger');
  final _davUserCtrl = TextEditingController();
  final _davPassCtrl = TextEditingController();
  final _davRetentionCtrl = TextEditingController(text: '5');
  bool _davEncrypted = true;
  bool _rememberPassword = false;
  bool _secureStorageAvailable = false;
  bool _clearSavedPassword = false;
  bool _davBusy = false;
  List<WebDavBackupFile> _remoteFiles = const [];
  String? _davStatusMsg;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _initLoad());
  }

  @override
  void dispose() {
    _localPassCtrl.dispose();
    _davUrlCtrl.dispose();
    _davDirCtrl.dispose();
    _davUserCtrl.dispose();
    _davPassCtrl.dispose();
    _davRetentionCtrl.dispose();
    super.dispose();
  }

  Future<String> _resolveBackupDir() async {
    final ctrl = LedgerScope.of(context);
    if (ctrl.dbPath != null) {
      final dir = Directory(p.join(p.dirname(ctrl.dbPath!), 'EasyLedgerBackups'));
      if (!dir.existsSync()) dir.createSync(recursive: true);
      return dir.path;
    }
    try {
      final base = await getApplicationSupportDirectory();
      final dir = Directory(p.join(base.path, 'EasyLedgerBackups'));
      if (!dir.existsSync()) dir.createSync(recursive: true);
      return dir.path;
    } catch (_) {
      final dir = Directory(p.join(Directory.systemTemp.path, 'EasyLedgerBackups'));
      if (!dir.existsSync()) dir.createSync(recursive: true);
      return dir.path;
    }
  }

  Future<void> _initLoad() async {
    final ctrl = LedgerScope.of(context);
    final secAvail = await PlatformBridge.isSecureStorageAvailable();
    final dir = await _resolveBackupDir();
    List<LocalBackupFile> local = const [];
    WebDavConfigData cfg = const WebDavConfigData();
    try {
      local = await ctrl.listLocalBackups(directory: dir);
    } catch (_) {}
    try {
      cfg = await ctrl.getWebdavConfig();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _secureStorageAvailable = secAvail;
      _localBackupDir = dir;
      _localFiles = local;
      _webdavCfg = cfg;
      if (cfg.url != null) _davUrlCtrl.text = cfg.url!;
      if (cfg.directory != null && cfg.directory!.isNotEmpty) {
        _davDirCtrl.text = cfg.directory!;
      }
      if (cfg.username != null) _davUserCtrl.text = cfg.username!;
      _davRetentionCtrl.text = '${cfg.retention}';
      _davEncrypted = cfg.encrypted;
      _rememberPassword = cfg.persistentPassword && secAvail;
    });
  }

  Future<void> _refreshLocalList() async {
    final ctrl = LedgerScope.of(context);
    final dir = _localBackupDir ?? await _resolveBackupDir();
    try {
      final list = await ctrl.listLocalBackups(directory: dir);
      if (mounted) setState(() => _localFiles = list);
    } catch (_) {}
  }

  Future<void> _createLocalBackup() async {
    if (_localBusy) return;
    final pass = _localPassCtrl.text;
    if (_localEncrypted && pass.isEmpty) {
      AppToast.show(context, '已开启加密备份，请先输入备份口令', tone: ToastTone.warning);
      return;
    }
    final ctrl = LedgerScope.of(context);
    final dir = _localBackupDir ?? await _resolveBackupDir();
    setState(() => _localBusy = true);
    try {
      final res = await ctrl.createLocalBackup(
        directory: dir,
        encrypted: _localEncrypted,
        passphrase: _localEncrypted ? pass : null,
      );
      _localPassCtrl.clear();
      if (Platform.isAndroid) {
        await PlatformBridge.exportFileToUser(
          sourcePath: res.path,
          suggestedName: p.basename(res.path),
          mimeType: 'application/octet-stream',
        );
      }
      await _refreshLocalList();
      if (!mounted) return;
      setState(() => _localBusy = false);
      AppToast.show(
        context,
        _localEncrypted ? '已创建本地加密备份' : '已创建本地备份',
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _localBusy = false);
      AppToast.show(context, LedgerFormat.friendlyError(e),
          tone: ToastTone.error);
    }
  }

  Future<void> _inspectAndRestoreLocal(String filePath) async {
    final emergencyDir = _localBackupDir ?? await _resolveBackupDir();
    if (!mounted) return;
    final restored = await _BackupInspectRestoreModal.show(
      context,
      localPath: filePath,
      emergencyDir: emergencyDir,
    );
    if (restored && mounted) {
      await _refreshLocalList();
    }
  }

  Future<void> _pickAndInspectLocal() async {
    final picked = await PlatformBridge.pickOpenFile(
      extensions: ['elb'],
      title: '选择 .elb 备份文件',
    );
    if (picked == null || !mounted) return;
    await _inspectAndRestoreLocal(picked);
  }

  Future<String?> _readDeviceCredentialKey() async {
    if (!_secureStorageAvailable) return null;
    return PlatformBridge.secureRead(PlatformBridge.webdavCredentialStorageKey);
  }

  Future<void> _saveWebdavConfig() async {
    if (_davBusy) return;
    final url = _davUrlCtrl.text.trim();
    final dir = _davDirCtrl.text.trim();
    final user = _davUserCtrl.text.trim();
    if (url.isEmpty || user.isEmpty) {
      AppToast.show(context, '请填写 WebDAV 服务器地址与用户名',
          tone: ToastTone.warning);
      return;
    }
    final retention =
        (int.tryParse(_davRetentionCtrl.text.trim()) ?? 5).clamp(1, 365);
    final ctrl = LedgerScope.of(context);
    setState(() {
      _davBusy = true;
      _davStatusMsg = null;
    });
    try {
      String? credKey;
      if (_rememberPassword && _secureStorageAvailable) {
        credKey = await PlatformBridge.getOrCreateWebdavCredentialKey();
      }
      final String? passwordArg;
      if (_clearSavedPassword) {
        passwordArg = '';
      } else if (_davPassCtrl.text.isNotEmpty) {
        passwordArg = _davPassCtrl.text;
      } else {
        // Omit password when user leaves field empty to keep existing credential untouched.
        passwordArg = null;
      }

      final saved = await ctrl.saveWebdavConfig(
        expectedVersion: _webdavCfg.version,
        url: url,
        directory: dir,
        username: user,
        password: passwordArg,
        credentialKey: credKey,
        retention: retention,
        encrypted: _davEncrypted,
      );
      _davPassCtrl.clear();
      if (!mounted) return;
      setState(() {
        _webdavCfg = saved;
        _clearSavedPassword = false;
        _davBusy = false;
        _davStatusMsg = '配置已保存（版本 ${saved.version}）';
      });
      AppToast.show(context, 'WebDAV 配置已保存');
    } catch (e) {
      if (!mounted) return;
      setState(() => _davBusy = false);
      AppToast.show(context, LedgerFormat.friendlyError(e),
          tone: ToastTone.error);
    }
  }

  Future<void> _testWebdav() async {
    if (_davBusy) return;
    final ctrl = LedgerScope.of(context);
    setState(() {
      _davBusy = true;
      _davStatusMsg = null;
    });
    try {
      final credKey = await _readDeviceCredentialKey();
      final items = await ctrl.testWebdav(credentialKey: credKey);
      if (!mounted) return;
      setState(() {
        _remoteFiles = items;
        _davBusy = false;
        _davStatusMsg = '连接成功，远端已有 ${items.length} 份备份';
      });
      AppToast.show(context, 'WebDAV 连接测试通过');
    } catch (e) {
      if (!mounted) return;
      setState(() => _davBusy = false);
      AppToast.show(context, LedgerFormat.friendlyError(e),
          tone: ToastTone.error);
    }
  }

  Future<void> _refreshRemoteList() async {
    if (_davBusy) return;
    final ctrl = LedgerScope.of(context);
    setState(() => _davBusy = true);
    try {
      final credKey = await _readDeviceCredentialKey();
      final items = await ctrl.listWebdavBackups(credentialKey: credKey);
      if (!mounted) return;
      setState(() {
        _remoteFiles = items;
        _davBusy = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _davBusy = false);
      AppToast.show(context, LedgerFormat.friendlyError(e),
          tone: ToastTone.error);
    }
  }

  Future<void> _uploadWebdav() async {
    if (_davBusy) return;
    String? passphrase;
    if (_davEncrypted) {
      final passCtrl = TextEditingController();
      final entered = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('输入远程备份加密口令'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '备份口令专用于加密账本数据（与 WebDAV 登录密码独立），遗忘无法找回。',
                style: TextStyle(fontSize: 12.5),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: passCtrl,
                obscureText: true,
                decoration: const InputDecoration(labelText: '备份加密口令 *'),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(passCtrl.text),
              child: const Text('加密并上传'),
            ),
          ],
        ),
      );
      passCtrl.dispose();
      if (entered == null || entered.isEmpty || !mounted) return;
      passphrase = entered;
    }

    final ctrl = LedgerScope.of(context);
    setState(() => _davBusy = true);
    try {
      final credKey = await _readDeviceCredentialKey();
      final res = await ctrl.uploadWebdavBackup(
        passphrase: passphrase,
        encrypted: _davEncrypted,
        credentialKey: credKey,
      );
      final list = await ctrl.listWebdavBackups(credentialKey: credKey);
      if (!mounted) return;
      setState(() {
        _remoteFiles = list;
        _davBusy = false;
      });
      if (res.cleanupFailed.isNotEmpty) {
        AppToast.show(
          context,
          '已上传 ${res.name}，但 ${res.cleanupFailed.length} 份旧备份清理未完成',
          tone: ToastTone.warning,
        );
      } else {
        AppToast.show(context, '已上传远程备份 ${res.name}');
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _davBusy = false);
      AppToast.show(context, LedgerFormat.friendlyError(e),
          tone: ToastTone.error);
    }
  }

  Future<void> _inspectAndRestoreRemote(String remoteName) async {
    final credKey = await _readDeviceCredentialKey();
    final emergencyDir = _localBackupDir ?? await _resolveBackupDir();
    if (!mounted) return;
    final restored = await _BackupInspectRestoreModal.show(
      context,
      remoteName: remoteName,
      credentialKey: credKey,
      emergencyDir: emergencyDir,
    );
    if (restored && mounted) {
      await _refreshLocalList();
    }
  }

  @override
  Widget build(BuildContext context) {
    final lc = context.ledgerColors;

    return Scaffold(
      appBar: AppBar(title: const Text('加密备份与恢复')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 860),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: SegmentedButton<int>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: 0, label: Text('本地加密备份 (.elb)')),
                      ButtonSegment(value: 1, label: Text('WebDAV 远程备份')),
                    ],
                    selected: {_tab},
                    onSelectionChanged: (s) => setState(() => _tab = s.first),
                    style: const ButtonStyle(
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                ),
              ),
              Expanded(
                child: _tab == 0
                    ? _buildLocalTab(lc)
                    : _buildWebdavTab(lc),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLocalTab(LedgerColors lc) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '创建完整快照备份 (.elb)',
                  style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 6),
                Text(
                  '包含完整账本快照与余额校验摘要；加密采用 PBKDF2-HMAC-SHA256 + AES-256-GCM，口令由您保管且无法找回。',
                  style: TextStyle(fontSize: 12.5, color: lc.textSecondary),
                ),
                const SizedBox(height: 10),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('使用口令加密备份（推荐）'),
                  value: _localEncrypted,
                  onChanged: _localBusy
                      ? null
                      : (v) => setState(() => _localEncrypted = v),
                ),
                if (_localEncrypted) ...[
                  TextField(
                    controller: _localPassCtrl,
                    obscureText: true,
                    enabled: !_localBusy,
                    decoration: const InputDecoration(
                      labelText: '备份加密口令 *',
                      hintText: '口令仅在本次加解密时使用，不会保存到日志或配置',
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    FilledButton.icon(
                      onPressed: _localBusy ? null : _createLocalBackup,
                      icon: _localBusy
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.enhanced_encryption_outlined,
                              size: 18),
                      label: Text(_localBusy ? '正在生成快照...' : '立即创建本地备份'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _localBusy ? null : _pickAndInspectLocal,
                      icon: const Icon(Icons.restore_page_outlined, size: 18),
                      label: const Text('选择 .elb 文件检查并恢复'),
                    ),
                  ],
                ),
                if (_localBackupDir != null) ...[
                  const SizedBox(height: 10),
                  SelectableText(
                    '默认备份目录：$_localBackupDir',
                    style: TextStyle(fontSize: 11.5, color: lc.textSecondary),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Text(
              '本机备份历史（${_localFiles.length} 份）',
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: lc.textSecondary,
              ),
            ),
            const Spacer(),
            IconButton(
              tooltip: '刷新列表',
              onPressed: _refreshLocalList,
              icon: const Icon(Icons.refresh_rounded, size: 20),
            ),
          ],
        ),
        if (_localFiles.isEmpty)
          const EmptyStateCard(
            icon: Icons.backup_outlined,
            title: '暂无本地 .elb 备份',
            subtitle: '可点击上方按钮创建加密快照，自动升级产生的 .before-v5-*.sqlite 快照与此分开保存。',
          )
        else
          Card(
            child: Column(
              children: [
                for (int i = 0; i < _localFiles.length; i++) ...[
                  if (i > 0) const Divider(),
                  ListTile(
                    leading: const Icon(Icons.inventory_2_outlined),
                    title: Text(
                      p.basename(_localFiles[i].path),
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    subtitle: Text(
                      '${(_localFiles[i].size / 1024).toStringAsFixed(1)} KB · ${LedgerFormat.shortDateTime(_localFiles[i].modifiedAt)}',
                      style: TextStyle(fontSize: 12, color: lc.textSecondary),
                    ),
                    trailing: OutlinedButton(
                      onPressed: () =>
                          _inspectAndRestoreLocal(_localFiles[i].path),
                      child: const Text('检查并恢复'),
                    ),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildWebdavTab(LedgerColors lc) {
    final cs = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Text(
                      'WebDAV 服务器配置',
                      style: TextStyle(
                          fontSize: 15.5, fontWeight: FontWeight.w700),
                    ),
                    const Spacer(),
                    if (_webdavCfg.isConfigured)
                      TagBadge(
                        text: _webdavCfg.persistentPassword
                            ? '凭据已系统加密保存'
                            : (_webdavCfg.hasPassword ? '仅本次运行有效' : '未填密码'),
                        color: cs.primary,
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _davUrlCtrl,
                  decoration: const InputDecoration(
                    labelText: 'WebDAV 根地址 (HTTPS) *',
                    hintText: '如 https://dav.jianguoyun.com/dav/',
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      flex: 2,
                      child: TextField(
                        controller: _davDirCtrl,
                        decoration: const InputDecoration(
                          labelText: '远程备份目录',
                          hintText: 'EasyLedger',
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: _davRetentionCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: '保留份数',
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _davUserCtrl,
                  decoration: const InputDecoration(labelText: '用户名 *'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _davPassCtrl,
                  obscureText: true,
                  decoration: InputDecoration(
                    labelText: '应用密码 / WebDAV 密码',
                    hintText: _webdavCfg.hasPassword && !_clearSavedPassword
                        ? '已保存密码（留空保持不变）'
                        : '输入 WebDAV 密码',
                    suffixIcon: _webdavCfg.hasPassword
                        ? TextButton(
                            onPressed: () => setState(() {
                              _clearSavedPassword = !_clearSavedPassword;
                              _davPassCtrl.clear();
                            }),
                            child: Text(_clearSavedPassword ? '保留原密码' : '清除密码'),
                          )
                        : null,
                  ),
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('记住密码（使用系统安全存储保护密钥）'),
                  subtitle: Text(
                    _secureStorageAvailable
                        ? '设备随机密钥由系统安全存储托管（Windows DPAPI / Android Keystore），不进入账本迁移包。'
                        : '当前运行环境不支持系统安全存储，登录密码仅在本次运行期间有效。',
                    style: TextStyle(fontSize: 11.5, color: lc.textSecondary),
                  ),
                  value: _rememberPassword && _secureStorageAvailable,
                  onChanged: _secureStorageAvailable
                      ? (v) => setState(() => _rememberPassword = v)
                      : null,
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('远程备份默认口令加密（推荐）'),
                  value: _davEncrypted,
                  onChanged: (v) => setState(() => _davEncrypted = v),
                ),
                if (_davStatusMsg != null) ...[
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      _davStatusMsg!,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: cs.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    FilledButton.tonalIcon(
                      onPressed: _davBusy ? null : _saveWebdavConfig,
                      icon: const Icon(Icons.save_outlined, size: 17),
                      label: const Text('保存配置'),
                    ),
                    OutlinedButton.icon(
                      onPressed:
                          (_davBusy || !_webdavCfg.isConfigured) ? null : _testWebdav,
                      icon: const Icon(Icons.wifi_tethering_rounded, size: 17),
                      label: const Text('测试连接（自动建目录）'),
                    ),
                    FilledButton.icon(
                      onPressed: (_davBusy || !_webdavCfg.isConfigured)
                          ? null
                          : _uploadWebdav,
                      icon: _davBusy
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.cloud_upload_outlined, size: 18),
                      label: const Text('立即上传备份'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Text(
              '远端备份列表（${_remoteFiles.length} 份）',
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: lc.textSecondary,
              ),
            ),
            const Spacer(),
            IconButton(
              tooltip: '刷新远端列表',
              onPressed: (_davBusy || !_webdavCfg.isConfigured)
                  ? null
                  : _refreshRemoteList,
              icon: const Icon(Icons.refresh_rounded, size: 20),
            ),
          ],
        ),
        if (_remoteFiles.isEmpty)
          const EmptyStateCard(
            icon: Icons.cloud_outlined,
            title: '暂无已拉取的远端备份',
            subtitle: '保存配置后点击「测试连接」或右上角刷新即可查看远端 .elb 备份。',
          )
        else
          Card(
            child: Column(
              children: [
                for (int i = 0; i < _remoteFiles.length; i++) ...[
                  if (i > 0) const Divider(),
                  ListTile(
                    leading: const Icon(Icons.cloud_done_outlined),
                    title: Row(
                      children: [
                        Expanded(
                          child: Text(
                            _remoteFiles[i].name,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (_remoteFiles[i].owned) ...[
                          const SizedBox(width: 6),
                          TagBadge(
                            text: '本机',
                            color: cs.primary,
                            background: cs.primary.withValues(alpha: 0.1),
                          ),
                        ],
                      ],
                    ),
                    trailing: OutlinedButton(
                      onPressed: () =>
                          _inspectAndRestoreRemote(_remoteFiles[i].name),
                      child: const Text('检查并恢复'),
                    ),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }
}

/// Two-step Safe Restore Modal:
/// 1) Inspect (decrypt + verify SHA-256 + read-only temp DB balance/count comparison)
/// 2) Restore as standalone copy (recommended) OR double-confirmed overwrite with emergency backup.
class _BackupInspectRestoreModal extends StatefulWidget {
  final String? localPath;
  final String? remoteName;
  final String? credentialKey;
  final String emergencyDir;

  const _BackupInspectRestoreModal({
    this.localPath,
    this.remoteName,
    this.credentialKey,
    required this.emergencyDir,
  });

  static Future<bool> show(
    BuildContext context, {
    String? localPath,
    String? remoteName,
    String? credentialKey,
    required String emergencyDir,
  }) async {
    final res = await AdaptiveFormModal.show<bool>(
      context,
      maxWidth: 580,
      builder: (_) => _BackupInspectRestoreModal(
        localPath: localPath,
        remoteName: remoteName,
        credentialKey: credentialKey,
        emergencyDir: emergencyDir,
      ),
    );
    return res == true;
  }

  @override
  State<_BackupInspectRestoreModal> createState() =>
      _BackupInspectRestoreModalState();
}

class _BackupInspectRestoreModalState
    extends State<_BackupInspectRestoreModal> {
  final _passCtrl = TextEditingController();
  bool _busy = false;
  BackupInspectionData? _inspection;
  String? _error;

  bool get _isRemote => widget.remoteName != null;

  @override
  void dispose() {
    _passCtrl.dispose();
    super.dispose();
  }

  Future<void> _inspect() async {
    if (_busy) return;
    final ctrl = LedgerScope.of(context);
    setState(() {
      _busy = true;
      _error = null;
      _inspection = null;
    });
    try {
      final res = _isRemote
          ? await ctrl.inspectWebdavBackup(
              name: widget.remoteName!,
              passphrase: _passCtrl.text,
              credentialKey: widget.credentialKey,
            )
          : await ctrl.inspectLocalBackup(
              path: widget.localPath!,
              passphrase: _passCtrl.text,
            );
      if (!mounted) return;
      setState(() {
        _inspection = res;
        _busy = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = LedgerFormat.friendlyError(e);
      });
    }
  }

  Future<void> _restoreAsCopy() async {
    final insp = _inspection;
    if (_busy || insp == null) return;
    final ctrl = LedgerScope.of(context);
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final copyPath = p.join(widget.emergencyDir, 'restored-copy-$stamp.sqlite');
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final res = _isRemote
          ? await ctrl.restoreWebdavBackup(
              name: widget.remoteName!,
              previewId: insp.previewId,
              passphrase: _passCtrl.text,
              credentialKey: widget.credentialKey,
              copyPath: copyPath,
            )
          : await ctrl.restoreLocalBackup(
              path: widget.localPath!,
              previewId: insp.previewId,
              passphrase: _passCtrl.text,
              copyPath: copyPath,
            );
      if (!mounted) return;
      AppToast.show(context, '已恢复为独立副本：${p.basename(res.copyPath ?? copyPath)}');
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = LedgerFormat.friendlyError(e);
      });
    }
  }

  Future<void> _restoreOverwrite() async {
    final insp = _inspection;
    if (_busy || insp == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('确认覆盖当前本机账本？'),
        content: const Text(
          '覆盖恢复会先在应急目录自动备份当前账本，随后用该备份完整替换当前数据。\n\n恢复后请核对账户余额与交易记录。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('确认覆盖恢复'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final ctrl = LedgerScope.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final res = _isRemote
          ? await ctrl.restoreWebdavBackup(
              name: widget.remoteName!,
              previewId: insp.previewId,
              passphrase: _passCtrl.text,
              credentialKey: widget.credentialKey,
              overwrite: true,
              directory: widget.emergencyDir,
            )
          : await ctrl.restoreLocalBackup(
              path: widget.localPath!,
              previewId: insp.previewId,
              passphrase: _passCtrl.text,
              overwrite: true,
              directory: widget.emergencyDir,
            );
      if (!mounted) return;
      AppToast.show(
        context,
        res.emergencyPath != null
            ? '覆盖恢复完成，原库应急备份：${p.basename(res.emergencyPath!)}'
            : '覆盖恢复完成，已重新加载账本',
      );
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = LedgerFormat.friendlyError(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final lc = context.ledgerColors;
    final cs = Theme.of(context).colorScheme;
    final targetName = _isRemote
        ? widget.remoteName!
        : p.basename(widget.localPath ?? '');

    final allAccounts = <String>{
      if (_inspection != null) ..._inspection!.current.balances.keys,
      if (_inspection != null) ..._inspection!.backup.balances.keys,
    }.toList();

    return AdaptiveFormScaffold(
      title: '备份检查与安全恢复',
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '目标备份：$targetName',
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _passCtrl,
                    obscureText: true,
                    onChanged: (_) {
                      if (_inspection != null) {
                        setState(() => _inspection = null);
                      }
                    },
                    decoration: const InputDecoration(
                      labelText: '备份口令（未加密包可留空）',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.tonal(
                  onPressed: _busy ? null : _inspect,
                  child: Text(_busy && _inspection == null ? '校验中...' : '解密并核对'),
                ),
              ],
            ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(_error!, style: TextStyle(color: lc.expense, fontSize: 12.5)),
            ],
            if (_inspection != null) ...[
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: cs.primary.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '完整性校验通过 · DB v${_inspection!.manifest.dbVersion} · ${_inspection!.manifest.encrypted ? '已加密' : '未加密'}',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: cs.primary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '备份时间：${LedgerFormat.shortDateTime(_inspection!.manifest.exportedAt)}',
                      style: TextStyle(fontSize: 12, color: lc.textSecondary),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Text(
                '数据量对比（当前本机 vs 备份快照）',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: lc.textSecondary,
                ),
              ),
              const SizedBox(height: 6),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    children: [
                      for (final row in const [
                        ('transactions', '交易记录'),
                        ('wallets', '钱包账户'),
                        ('ledgers', '独立账本'),
                        ('schedules', '周期计划'),
                        ('subscriptions', '订阅'),
                        ('pending', '待扣款'),
                      ])
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            children: [
                              Expanded(child: Text(row.$2)),
                              Text(
                                '当前 ${_inspection!.current.counts[row.$1] ?? 0}',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: lc.textSecondary,
                                ),
                              ),
                              const Padding(
                                padding: EdgeInsets.symmetric(horizontal: 8),
                                child: Icon(Icons.arrow_forward_rounded,
                                    size: 14),
                              ),
                              Text(
                                '备份 ${_inspection!.backup.counts[row.$1] ?? 0}',
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              if (allAccounts.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  '账户余额对比',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: lc.textSecondary,
                  ),
                ),
                const SizedBox(height: 6),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      children: [
                        for (final acctId in allAccounts)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    ctrl.accountDisplayName(acctId),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                Text(
                                  '¥${_inspection!.current.balances[acctId] ?? '—'}',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: lc.textSecondary,
                                  ),
                                ),
                                const Padding(
                                  padding: EdgeInsets.symmetric(horizontal: 8),
                                  child: Icon(Icons.arrow_forward_rounded,
                                      size: 14),
                                ),
                                Text(
                                  '¥${_inspection!.backup.balances[acctId] ?? '—'}',
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
      actions: [
        OutlinedButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: const Text('取消'),
        ),
        if (_inspection != null) ...[
          FilledButton.tonal(
            onPressed: _busy ? null : _restoreAsCopy,
            child: const Text('恢复为独立副本'),
          ),
          FilledButton(
            onPressed: _busy ? null : _restoreOverwrite,
            child: const Text('覆盖当前账本'),
          ),
        ],
      ],
    );
  }
}
