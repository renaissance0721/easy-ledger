import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../models/ledger_models.dart';
import '../services/platform_bridge.dart';
import '../state/ledger_controller.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../widgets/anchored_dropdown.dart';
import '../widgets/app_toast.dart';

/// Phase 3 CSV & Full-Entity ZIP Bidirectional Migration Page.
/// Strictly enforces preview-before-commit, explicit column mapping, error listing & rollback.
class ImportExportPage extends StatefulWidget {
  const ImportExportPage({super.key});

  @override
  State<ImportExportPage> createState() => _ImportExportPageState();
}

class _ImportExportPageState extends State<ImportExportPage> {
  // Export options
  String? _exportLedgerId;
  bool _includeDeleted = true;
  bool _exporting = false;
  String? _lastExportPath;

  // Import state
  int _importMode = 0; // 0 = Full ZIP, 1 = Flat CSV
  final _filePathCtrl = TextEditingController();
  final _csvTextCtrl = TextEditingController();
  bool _useRawCsvText = false;

  List<String> _csvHeaders = const [];
  final Map<String, String> _mapping = {};
  String _defaultCurrency = 'CNY';
  String _defaultLedgerId = 'ledger_daily';
  String? _defaultAccountId;
  String? _defaultCategoryId;

  bool _busy = false;
  ImportPreviewData? _preview;
  String? _lastErrorPath;
  String? _lastImportOpId;
  int _lastAdded = 0;
  int _lastSkipped = 0;

  static const _mappingFields = <({String key, String label})>[
    (key: 'date', label: '日期 / 时间 *'),
    (key: 'type', label: '收支类型 *'),
    (key: 'amount', label: '金额 *'),
    (key: 'currency', label: '币种'),
    (key: 'accountId', label: '账户 / 钱包'),
    (key: 'categoryId', label: '分类'),
    (key: 'ledgerId', label: '账本'),
    (key: 'note', label: '备注 / 摘要'),
    (key: 'id', label: '外部订单号（防重）'),
    (key: 'rate', label: '汇率'),
  ];

  @override
  void dispose() {
    _filePathCtrl.dispose();
    _csvTextCtrl.dispose();
    super.dispose();
  }

  void _invalidatePreview() {
    if (_preview != null) {
      setState(() {
        _preview = null;
        _lastErrorPath = null;
      });
    }
  }

  Future<String> _defaultExportDir() async {
    final ctrl = LedgerScope.of(context);
    if (ctrl.dbPath != null) {
      final dir = Directory(p.join(p.dirname(ctrl.dbPath!), 'EasyLedgerExports'));
      if (!dir.existsSync()) dir.createSync(recursive: true);
      return dir.path;
    }
    try {
      final dir = await getApplicationSupportDirectory();
      final out = Directory(p.join(dir.path, 'EasyLedgerExports'));
      if (!out.existsSync()) out.createSync(recursive: true);
      return out.path;
    } catch (_) {
      final out = Directory(p.join(Directory.systemTemp.path, 'EasyLedgerExports'));
      if (!out.existsSync()) out.createSync(recursive: true);
      return out.path;
    }
  }

  Future<void> _exportCsv() async {
    if (_exporting) return;
    final ctrl = LedgerScope.of(context);
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final suggested = 'EasyLedger-Transactions-$stamp.csv';
    String? targetPath = await PlatformBridge.pickSaveFile(
      suggestedName: suggested,
      extension: 'csv',
      title: '导出明细 CSV',
    );
    if (targetPath == null && Platform.isWindows) {
      // User cancelled Windows Save dialog.
      return;
    }
    targetPath ??= p.join(await _defaultExportDir(), suggested);

    setState(() => _exporting = true);
    try {
      final res = await ctrl.exportTransactionsCsv(
        path: targetPath,
        ledgerId: _exportLedgerId,
        includeDeleted: _includeDeleted,
      );
      if (Platform.isAndroid) {
        await PlatformBridge.exportFileToUser(
          sourcePath: res.path,
          suggestedName: suggested,
          mimeType: 'text/csv',
        );
      }
      if (!mounted) return;
      setState(() {
        _lastExportPath = res.path;
        _exporting = false;
      });
      AppToast.show(context, '已导出 ${res.rowCount} 条明细 CSV');
    } catch (e) {
      if (!mounted) return;
      setState(() => _exporting = false);
      AppToast.show(context, LedgerFormat.friendlyError(e),
          tone: ToastTone.error);
    }
  }

  Future<void> _exportZip() async {
    if (_exporting) return;
    final ctrl = LedgerScope.of(context);
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final suggested = 'EasyLedger-FullMigration-$stamp.zip';
    String? targetPath = await PlatformBridge.pickSaveFile(
      suggestedName: suggested,
      extension: 'zip',
      title: '导出全量迁移包 (ZIP)',
    );
    if (targetPath == null && Platform.isWindows) return;
    targetPath ??= p.join(await _defaultExportDir(), suggested);

    setState(() => _exporting = true);
    try {
      final res = await ctrl.exportFullZip(path: targetPath);
      if (Platform.isAndroid) {
        await PlatformBridge.exportFileToUser(
          sourcePath: res.path,
          suggestedName: suggested,
          mimeType: 'application/zip',
        );
      }
      if (!mounted) return;
      setState(() {
        _lastExportPath = res.path;
        _exporting = false;
      });
      final txCount = res.manifest.counts['transactions'] ?? 0;
      AppToast.show(context, '已导出全量迁移包（含 $txCount 笔交易）');
    } catch (e) {
      if (!mounted) return;
      setState(() => _exporting = false);
      AppToast.show(context, LedgerFormat.friendlyError(e),
          tone: ToastTone.error);
    }
  }

  Future<void> _pickImportFile() async {
    final exts = _importMode == 0 ? ['zip'] : ['csv'];
    final picked = await PlatformBridge.pickOpenFile(
      extensions: exts,
      title: _importMode == 0 ? '选择全量迁移 ZIP 包' : '选择明细 CSV 文件',
    );
    if (picked == null || !mounted) return;
    _filePathCtrl.text = picked;
    _invalidatePreview();
    if (_importMode == 1) {
      await _detectCsvHeadersFromPath(picked);
    }
    setState(() {});
  }

  Future<void> _detectCsvHeadersFromPath(String path) async {
    try {
      final f = File(path);
      if (!f.existsSync()) return;
      final firstLine = await f.openRead(0, 4096).transform(const SystemEncoding().decoder).first;
      _parseHeaderLine(firstLine.split(RegExp(r'\r?\n')).first);
    } catch (_) {
      try {
        final content = await File(path).readAsString();
        _parseHeaderLine(content.split(RegExp(r'\r?\n')).first);
      } catch (_) {}
    }
  }

  void _parseHeaderLine(String rawLine) {
    final cleaned = rawLine.replaceFirst('\uFEFF', '').trim();
    if (cleaned.isEmpty) return;
    final cols = cleaned
        .split(',')
        .map((c) => c.trim().replaceAll('"', ''))
        .where((c) => c.isNotEmpty)
        .toList();
    if (cols.isEmpty) return;
    setState(() {
      _csvHeaders = cols;
      _mapping.clear();
      for (final col in cols) {
        final low = col.toLowerCase();
        if (low == 'date' || low == 'occurredat' || col.contains('日期') || col.contains('时间')) {
          _mapping.putIfAbsent('date', () => col);
        } else if (low == 'type' || col.contains('方向') || col.contains('类型') || col.contains('收/支')) {
          _mapping.putIfAbsent('type', () => col);
        } else if (low == 'amount' || col.contains('金额')) {
          _mapping.putIfAbsent('amount', () => col);
        } else if (low == 'currency' || col.contains('币种')) {
          _mapping.putIfAbsent('currency', () => col);
        } else if (low == 'accountid' || low == 'account' || col.contains('钱包') || col.contains('账户')) {
          _mapping.putIfAbsent('accountId', () => col);
        } else if (low == 'categoryid' || low == 'category' || col.contains('分类')) {
          _mapping.putIfAbsent('categoryId', () => col);
        } else if (low == 'ledgerid' || low == 'ledger' || col.contains('账本')) {
          _mapping.putIfAbsent('ledgerId', () => col);
        } else if (low == 'note' || col.contains('备注') || col.contains('摘要') || col.contains('说明')) {
          _mapping.putIfAbsent('note', () => col);
        } else if (low == 'id' || col.contains('订单号') || col.contains('单号')) {
          _mapping.putIfAbsent('id', () => col);
        } else if (low == 'rate' || col.contains('汇率')) {
          _mapping.putIfAbsent('rate', () => col);
        }
      }
    });
  }

  Future<void> _runPreview() async {
    if (_busy) return;
    final ctrl = LedgerScope.of(context);
    final path = _filePathCtrl.text.trim();
    final rawCsv = _csvTextCtrl.text.trim();

    if (_importMode == 0 && path.isEmpty) {
      AppToast.show(context, '请先选择或填写 ZIP 文件路径', tone: ToastTone.warning);
      return;
    }
    if (_importMode == 1 && !_useRawCsvText && path.isEmpty) {
      AppToast.show(context, '请先选择 CSV 文件或切换粘贴文本', tone: ToastTone.warning);
      return;
    }
    if (_importMode == 1 && _useRawCsvText && rawCsv.isEmpty) {
      AppToast.show(context, '请输入 CSV 文本内容', tone: ToastTone.warning);
      return;
    }

    setState(() {
      _busy = true;
      _preview = null;
      _lastErrorPath = null;
    });

    try {
      final errDir = await _defaultExportDir();
      final errPath = p.join(
        errDir,
        'import-errors-${DateTime.now().millisecondsSinceEpoch}.csv',
      );
      final ImportPreviewData res;
      if (_importMode == 0) {
        res = await ctrl.previewZipImport(path: path, errorPath: errPath);
      } else {
        final defaults = <String, dynamic>{
          'currency': _defaultCurrency,
          'ledgerId': _defaultLedgerId,
          if (_defaultAccountId != null) 'accountId': _defaultAccountId,
          if (_defaultCategoryId != null) 'categoryId': _defaultCategoryId,
        };
        res = await ctrl.previewCsvImport(
          path: _useRawCsvText ? null : path,
          csvText: _useRawCsvText ? rawCsv : null,
          mapping: _mapping.isEmpty ? null : Map<String, String>.from(_mapping),
          defaults: defaults,
          offset: LedgerFormat.localOffset(),
          errorPath: errPath,
        );
      }
      if (!mounted) return;
      setState(() {
        _preview = res;
        _lastErrorPath = res.errors.isNotEmpty && File(errPath).existsSync()
            ? errPath
            : null;
        _busy = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      AppToast.show(context, LedgerFormat.friendlyError(e),
          tone: ToastTone.error);
    }
  }

  Future<void> _commitImport() async {
    final pv = _preview;
    if (_busy || pv == null || !pv.canCommit || pv.previewId == null) return;
    final ctrl = LedgerScope.of(context);
    setState(() => _busy = true);
    ctrl.setMaintenanceBusy(true);
    try {
      final res = _importMode == 0
          ? await ctrl.commitZipImport(pv.previewId!)
          : await ctrl.commitCsvImport(pv.previewId!);
      if (!mounted) return;
      setState(() {
        _preview = null;
        _lastImportOpId = res.importOperationId;
        _lastAdded = res.added;
        _lastSkipped = res.skipped;
        _busy = false;
      });
      AppToast.showUndoable(
        context,
        '导入完成：新增 ${res.added} 条，跳过 ${res.skipped} 条重复',
        undoFeedback: '已回滚本次导入',
        onUndo: () => _rollback(res.importOperationId),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      AppToast.show(context, LedgerFormat.friendlyError(e),
          tone: ToastTone.error);
    } finally {
      ctrl.setMaintenanceBusy(false);
    }
  }

  Future<void> _rollback(String importOpId) async {
    final ctrl = LedgerScope.of(context);
    await ctrl.rollbackImport(importOpId);
    if (mounted) {
      setState(() => _lastImportOpId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final lc = context.ledgerColors;
    final cs = Theme.of(context).colorScheme;
    final wallets = ctrl.wallets?.items ?? const <WalletItem>[];
    final cats = ctrl.categories?.items ?? const <CategoryNode>[];

    return Scaffold(
      appBar: AppBar(title: const Text('CSV 与 ZIP 导入导出')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 860),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              // Plaintext warning notice
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: lc.warningContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Icon(Icons.info_outline_rounded,
                        size: 18, color: lc.warning),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        '明细 CSV 与全量迁移 ZIP 均为明文文件，请妥善保管；如需加密备份请使用「备份与恢复」。',
                        style: TextStyle(fontSize: 12.5, color: lc.warning),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              // Section 1: Export
              Text(
                '数据导出',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: lc.textSecondary,
                ),
              ),
              const SizedBox(height: 8),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 12,
                        runSpacing: 10,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (ctrl.allLedgers.length > 1)
                            SizedBox(
                              width: 190,
                              child: AnchoredDropdownField<String?>(
                                value: _exportLedgerId,
                                decoration: const InputDecoration(
                                  labelText: '明细导出账本',
                                  isDense: true,
                                ),
                                options: [
                                  const AnchoredOption(
                                      value: null, label: '全部账本'),
                                  for (final l in ctrl.allLedgers)
                                    AnchoredOption(value: l.id, label: l.name),
                                ],
                                onChanged: (v) =>
                                    setState(() => _exportLedgerId = v),
                              ),
                            ),
                          FilterChip(
                            label: const Text('明细含回收站记录'),
                            selected: _includeDeleted,
                            onSelected: (v) =>
                                setState(() => _includeDeleted = v),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        children: [
                          FilledButton.tonalIcon(
                            onPressed: _exporting ? null : _exportCsv,
                            icon: const Icon(Icons.table_view_rounded, size: 18),
                            label: const Text('导出明细 CSV (UTF-8)'),
                          ),
                          FilledButton.icon(
                            onPressed: _exporting ? null : _exportZip,
                            icon: const Icon(Icons.folder_zip_outlined,
                                size: 18),
                            label: const Text('导出全量迁移包 (ZIP)'),
                          ),
                        ],
                      ),
                      if (_lastExportPath != null) ...[
                        const SizedBox(height: 10),
                        SelectableText(
                          '最近导出：$_lastExportPath',
                          style: TextStyle(
                              fontSize: 12, color: lc.textSecondary),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 20),

              // Section 2: Import (Preview -> Confirm -> Rollback)
              Text(
                '数据导入（先预览校验，确认后原子提交）',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: lc.textSecondary,
                ),
              ),
              const SizedBox(height: 8),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SegmentedButton<int>(
                        showSelectedIcon: false,
                        segments: const [
                          ButtonSegment(value: 0, label: Text('全量迁移包 (ZIP)')),
                          ButtonSegment(value: 1, label: Text('通用明细 CSV')),
                        ],
                        selected: {_importMode},
                        onSelectionChanged: (s) {
                          setState(() {
                            _importMode = s.first;
                            _preview = null;
                            _lastErrorPath = null;
                          });
                        },
                        style: const ButtonStyle(
                          visualDensity: VisualDensity.compact,
                        ),
                      ),
                      const SizedBox(height: 14),
                      if (_importMode == 1) ...[
                        Row(
                          children: [
                            ChoiceChip(
                              label: const Text('从文件导入'),
                              selected: !_useRawCsvText,
                              onSelected: (_) {
                                setState(() => _useRawCsvText = false);
                                _invalidatePreview();
                              },
                            ),
                            const SizedBox(width: 8),
                            ChoiceChip(
                              label: const Text('粘贴 CSV 文本'),
                              selected: _useRawCsvText,
                              onSelected: (_) {
                                setState(() => _useRawCsvText = true);
                                _invalidatePreview();
                              },
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                      ],
                      if (_importMode == 0 || !_useRawCsvText)
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _filePathCtrl,
                                onChanged: (_) => _invalidatePreview(),
                                decoration: InputDecoration(
                                  labelText: _importMode == 0
                                      ? 'ZIP 迁移包路径'
                                      : 'CSV 文件路径',
                                  hintText: '点击右侧选择文件或输入绝对路径',
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            FilledButton.tonalIcon(
                              onPressed: _busy ? null : _pickImportFile,
                              icon: const Icon(Icons.file_open_outlined,
                                  size: 18),
                              label: const Text('选文件'),
                            ),
                          ],
                        )
                      else
                        TextField(
                          controller: _csvTextCtrl,
                          maxLines: 5,
                          onChanged: (val) {
                            _invalidatePreview();
                            final first = val.split(RegExp(r'\r?\n')).first;
                            if (first.contains(',')) _parseHeaderLine(first);
                          },
                          decoration: const InputDecoration(
                            labelText: 'CSV 文本（首行为表头）',
                            hintText:
                                'date,type,accountId,categoryId,amount,note\n2026-12-19,expense,示例银行卡,餐饮,18.00,午饭',
                          ),
                        ),

                      // Column Mapping & Defaults for flat CSV
                      if (_importMode == 1) ...[
                        if (_csvHeaders.isNotEmpty) ...[
                          const SizedBox(height: 14),
                          Text(
                            '列映射（已自动识别 ${_csvHeaders.length} 列，可手动调整）',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: cs.primary,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 10,
                            runSpacing: 10,
                            children: [
                              for (final f in _mappingFields)
                                SizedBox(
                                  width: 180,
                                  child: AnchoredDropdownField<String?>(
                                    value: _csvHeaders.contains(_mapping[f.key])
                                        ? _mapping[f.key]
                                        : null,
                                    decoration: InputDecoration(
                                      labelText: f.label,
                                      isDense: true,
                                    ),
                                    options: [
                                      const AnchoredOption(
                                          value: null, label: '不映射'),
                                      for (final h in _csvHeaders)
                                        AnchoredOption(value: h, label: h),
                                    ],
                                    onChanged: (v) {
                                      setState(() {
                                        if (v == null) {
                                          _mapping.remove(f.key);
                                        } else {
                                          _mapping[f.key] = v;
                                        }
                                      });
                                      _invalidatePreview();
                                    },
                                  ),
                                ),
                            ],
                          ),
                        ],
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 10,
                          runSpacing: 10,
                          children: [
                            SizedBox(
                              width: 150,
                              child: AnchoredDropdownField<String>(
                                value: _defaultCurrency,
                                decoration: const InputDecoration(
                                  labelText: '默认币种',
                                  isDense: true,
                                ),
                                options: [
                                  for (final c in ctrl.currencies)
                                    AnchoredOption(
                                        value: c.code, label: c.code),
                                ],
                                onChanged: (v) {
                                  if (v != null) {
                                    setState(() => _defaultCurrency = v);
                                    _invalidatePreview();
                                  }
                                },
                              ),
                            ),
                            SizedBox(
                              width: 165,
                              child: AnchoredDropdownField<String>(
                                value: ctrl.ledgers
                                        .any((l) => l.id == _defaultLedgerId)
                                    ? _defaultLedgerId
                                    : ctrl.ledgers.firstOrNull?.id ??
                                        'ledger_daily',
                                decoration: const InputDecoration(
                                  labelText: '默认账本',
                                  isDense: true,
                                ),
                                options: [
                                  for (final l in ctrl.ledgers)
                                    AnchoredOption(value: l.id, label: l.name),
                                ],
                                onChanged: (v) {
                                  if (v != null) {
                                    setState(() => _defaultLedgerId = v);
                                    _invalidatePreview();
                                  }
                                },
                              ),
                            ),
                            if (wallets.isNotEmpty)
                              SizedBox(
                                width: 175,
                                child: AnchoredDropdownField<String?>(
                                  value: _defaultAccountId,
                                  decoration: const InputDecoration(
                                    labelText: '默认账户',
                                    isDense: true,
                                  ),
                                  options: [
                                    const AnchoredOption(
                                        value: null, label: '按列读取'),
                                    for (final w in wallets)
                                      AnchoredOption(
                                          value: w.accountId, label: w.name),
                                  ],
                                  onChanged: (v) {
                                    setState(() => _defaultAccountId = v);
                                    _invalidatePreview();
                                  },
                                ),
                              ),
                            if (cats.isNotEmpty)
                              SizedBox(
                                width: 175,
                                child: AnchoredDropdownField<String?>(
                                  value: _defaultCategoryId,
                                  decoration: const InputDecoration(
                                    labelText: '默认分类',
                                    isDense: true,
                                  ),
                                  options: [
                                    const AnchoredOption(
                                        value: null, label: '按列读取'),
                                    for (final c in cats)
                                      AnchoredOption(
                                          value: c.id, label: c.name),
                                  ],
                                  onChanged: (v) {
                                    setState(() => _defaultCategoryId = v);
                                    _invalidatePreview();
                                  },
                                ),
                              ),
                          ],
                        ),
                      ],

                      const SizedBox(height: 16),
                      Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        children: [
                          OutlinedButton.icon(
                            onPressed: _busy ? null : _runPreview,
                            icon: const Icon(Icons.fact_check_outlined,
                                size: 18),
                            label: Text(_busy ? '校验中...' : '预览校验'),
                          ),
                          FilledButton.icon(
                            onPressed: (!_busy &&
                                    _preview != null &&
                                    _preview!.canCommit &&
                                    _preview!.previewId != null)
                                ? _commitImport
                                : null,
                            icon: const Icon(Icons.download_done_rounded,
                                size: 18),
                            label: const Text('确认导入'),
                          ),
                        ],
                      ),

                      // Preview Results Card
                      if (_preview != null) ...[
                        const SizedBox(height: 16),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: _preview!.canCommit
                                ? cs.primary.withValues(alpha: 0.06)
                                : lc.expenseContainer,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: _preview!.canCommit
                                  ? cs.primary.withValues(alpha: 0.3)
                                  : lc.expense.withValues(alpha: 0.3),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(
                                    _preview!.canCommit
                                        ? Icons.check_circle_outline_rounded
                                        : Icons.error_outline_rounded,
                                    size: 18,
                                    color: _preview!.canCommit
                                        ? cs.primary
                                        : lc.expense,
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    _preview!.canCommit
                                        ? '校验通过，可确认导入'
                                        : '发现 ${_preview!.errors.length} 项错误，已禁止提交',
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                      color: _preview!.canCommit
                                          ? cs.primary
                                          : lc.expense,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Text(
                                '拟新增 ${_preview!.added} 条 · 重复跳过 ${_preview!.skipped} 条',
                                style: TextStyle(
                                    fontSize: 12.5, color: lc.textSecondary),
                              ),
                              if (_preview!.errors.isNotEmpty) ...[
                                const SizedBox(height: 10),
                                for (final err in _preview!.errors.take(15))
                                  Padding(
                                    padding:
                                        const EdgeInsets.symmetric(vertical: 2),
                                    child: Text(
                                      '• ${err.table != null ? '[${err.table}] ' : ''}${err.row != null ? '第 ${err.row} 行 ' : ''}${err.field != null ? '字段 ${err.field} ' : ''}${err.message ?? err.code}',
                                      style: TextStyle(
                                          fontSize: 12, color: lc.expense),
                                    ),
                                  ),
                                if (_lastErrorPath != null) ...[
                                  const SizedBox(height: 8),
                                  SelectableText(
                                    '完整错误清单已导出：$_lastErrorPath',
                                    style: TextStyle(
                                        fontSize: 11.5,
                                        color: lc.textSecondary),
                                  ),
                                ],
                              ],
                            ],
                          ),
                        ),
                      ],

                      // Rollback banner for most recent import
                      if (_lastImportOpId != null) ...[
                        const SizedBox(height: 14),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: lc.surfaceSubtle,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: lc.borderSubtle),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '最近一次导入：新增 $_lastAdded 条、跳过 $_lastSkipped 条（导入后未产生新变动前可整批回滚）',
                                  style: TextStyle(
                                      fontSize: 12.5, color: lc.textSecondary),
                                ),
                              ),
                              const SizedBox(width: 8),
                              OutlinedButton.icon(
                                onPressed: () async {
                                  try {
                                    await _rollback(_lastImportOpId!);
                                    if (context.mounted) {
                                      AppToast.show(context, '已回滚上次导入',
                                          tone: ToastTone.info);
                                    }
                                  } catch (e) {
                                    if (context.mounted) {
                                      AppToast.show(
                                        context,
                                        LedgerFormat.friendlyError(e),
                                        tone: ToastTone.error,
                                      );
                                    }
                                  }
                                },
                                icon: const Icon(Icons.undo_rounded, size: 16),
                                label: const Text('回滚导入'),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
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
