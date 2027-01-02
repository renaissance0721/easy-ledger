import 'package:material_ui/material_ui.dart';
import '../data/currency_catalog.dart';
import '../models/ledger_models.dart';
import '../state/ledger_controller.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import 'adaptive_form_sheet.dart';
import 'amount_text_field.dart';
import 'anchored_dropdown.dart';
import 'app_toast.dart';
import 'state_views.dart';

/// Streamlined Currency & Live Reference Rate modal:
/// - Lists all enabled foreign currencies with auto-fetched live CNY rates (no manual rate wall).
/// - 1-tap search & add from 50+ built-in ISO-4217 world currencies (auto-fetches rate on add).
/// - Optional fallback for non-standard/offline currencies only when needed.
class CurrencyRateManagerDialog extends StatefulWidget {
  final String? initialCurrencyCode;

  const CurrencyRateManagerDialog({super.key, this.initialCurrencyCode});

  static Future<void> show(BuildContext context, {String? initialCode}) {
    return AdaptiveFormModal.show<void>(
      context,
      maxWidth: 520,
      maxHeight: 740,
      builder: (_) =>
          CurrencyRateManagerDialog(initialCurrencyCode: initialCode),
    );
  }

  @override
  State<CurrencyRateManagerDialog> createState() =>
      _CurrencyRateManagerDialogState();
}

class _CurrencyRateManagerDialogState extends State<CurrencyRateManagerDialog> {
  final Map<String, RateQuote?> _quotes = {};
  final Set<String> _loadingCodes = {};
  bool _showSearchAdd = false;
  bool _showCustomForm = false;
  bool _sortMode = false;
  bool _reordering = false;

  final _searchCtrl = TextEditingController();
  String _searchQuery = '';

  // Custom non-standard currency fallback fields
  final _newCodeCtrl = TextEditingController();
  final _newNameCtrl = TextEditingController();
  final _newSymbolCtrl = TextEditingController();
  int _newDigits = 2;

  // Optional inline manual rate fallback (only opened if a currency has no online quote)
  String? _editingFallbackCode;
  final _fallbackRateCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadAllQuotes());
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _newCodeCtrl.dispose();
    _newNameCtrl.dispose();
    _newSymbolCtrl.dispose();
    _fallbackRateCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadAllQuotes() async {
    final ctrl = LedgerScope.of(context);
    final foreign = ctrl.currencies.where((c) => c.code != 'CNY').toList();
    for (final c in foreign) {
      _loadQuoteFor(c.code);
    }
  }

  Future<void> _loadQuoteFor(String code, {bool forceOnline = false}) async {
    final ctrl = LedgerScope.of(context);
    if (!mounted) return;
    setState(() => _loadingCodes.add(code));
    try {
      final cached = await ctrl.getCachedRate(code);
      if (mounted && cached != null) {
        setState(() => _quotes[code] = cached);
      }
      final latest = await ctrl.ensureLatestRate(
        code,
        forceOnline: forceOnline,
      );
      if (mounted) {
        setState(() {
          _quotes[code] = latest ?? cached;
          _loadingCodes.remove(code);
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _loadingCodes.remove(code));
      }
    }
  }

  Future<void> _addPreset(PresetCurrency preset) async {
    final ctrl = LedgerScope.of(context);
    try {
      final added = await ctrl.addCurrency(
        code: preset.code,
        name: preset.name,
        symbol: preset.symbol,
        digits: preset.digits,
      );
      if (!mounted) return;
      setState(() {
        _showSearchAdd = false;
        _searchCtrl.clear();
        _searchQuery = '';
      });
      AppToast.showUndoable(
        context,
        '已添加 ${added.code} · ${added.name}',
        onUndo: () async {
          await ctrl.removeCurrency(added.code);
          if (mounted) {
            setState(() => _quotes.remove(added.code));
          }
        },
      );
      await _loadQuoteFor(added.code, forceOnline: preset.onlineSupported);
    } catch (e) {
      if (!mounted) return;
      AppToast.show(context, LedgerFormat.friendlyError(e),
          tone: ToastTone.error);
    }
  }

  Future<void> _addCustomCurrency() async {
    final ctrl = LedgerScope.of(context);
    try {
      final added = await ctrl.addCurrency(
        code: _newCodeCtrl.text,
        name: _newNameCtrl.text,
        symbol: _newSymbolCtrl.text,
        digits: _newDigits,
      );
      if (!mounted) return;
      _newCodeCtrl.clear();
      _newNameCtrl.clear();
      _newSymbolCtrl.clear();
      setState(() {
        _showCustomForm = false;
        _showSearchAdd = false;
      });
      AppToast.showUndoable(
        context,
        '已添加 ${added.code} · ${added.name}',
        onUndo: () async {
          await ctrl.removeCurrency(added.code);
          if (mounted) {
            setState(() => _quotes.remove(added.code));
          }
        },
      );
      await _loadQuoteFor(added.code, forceOnline: true);
    } catch (e) {
      if (!mounted) return;
      AppToast.show(context, LedgerFormat.friendlyError(e),
          tone: ToastTone.error);
    }
  }

  Future<void> _saveFallbackRate(String code) async {
    final text = _fallbackRateCtrl.text.trim();
    if (text.isEmpty) return;
    final ctrl = LedgerScope.of(context);
    final prevQuote = _quotes[code];
    try {
      final q = await ctrl.saveManualRate(code: code, rate: text);
      if (!mounted) return;
      setState(() {
        _quotes[code] = q;
        _editingFallbackCode = null;
        _fallbackRateCtrl.clear();
      });
      AppToast.showUndoable(
        context,
        '已记录 $code 参考汇率',
        onUndo: () async {
          if (prevQuote != null &&
              prevQuote.source == 'manual' &&
              prevQuote.date == q.date) {
            final restored = await ctrl.saveManualRate(
              code: code,
              rate: prevQuote.rate,
              date: prevQuote.date,
            );
            if (mounted) setState(() => _quotes[code] = restored);
          } else {
            final fallback = await ctrl.deleteManualRate(code, date: q.date);
            if (mounted) setState(() => _quotes[code] = fallback);
          }
        },
      );
    } catch (e) {
      if (!mounted) return;
      AppToast.show(context, LedgerFormat.friendlyError(e),
          tone: ToastTone.error);
    }
  }

  Future<void> _reorderForeign(
    List<CurrencyInfo> foreign,
    int oldIndex,
    int newIndex,
  ) async {
    if (_reordering) return;
    if (oldIndex == newIndex ||
        oldIndex < 0 ||
        newIndex < 0 ||
        oldIndex >= foreign.length ||
        newIndex >= foreign.length) {
      return;
    }
    final ctrl = LedgerScope.of(context);
    final previousCodes = ['CNY', ...foreign.map((c) => c.code)];
    final updatedForeign = foreign.map((c) => c.code).toList();
    final moved = updatedForeign.removeAt(oldIndex);
    updatedForeign.insert(newIndex, moved);
    final nextCodes = ['CNY', ...updatedForeign];
    setState(() => _reordering = true);
    try {
      await ctrl.reorderCurrencies(nextCodes);
      if (mounted) {
        AppToast.showUndoable(
          context,
          '已调整币种顺序',
          onUndo: () => ctrl.reorderCurrencies(previousCodes),
        );
      }
    } catch (e) {
      if (mounted) {
        AppToast.show(context, LedgerFormat.friendlyError(e),
            tone: ToastTone.error);
      }
    } finally {
      if (mounted) setState(() => _reordering = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final lc = context.ledgerColors;
    final cs = Theme.of(context).colorScheme;
    final foreign = ctrl.currencies.where((c) => c.code != 'CNY').toList();
    final existingCodes = ctrl.currencies.map((c) => c.code).toSet();
    final filteredCatalog = kWorldCurrencyCatalog
        .where((p) => p.matches(_searchQuery))
        .toList();

    return AdaptiveFormScaffold(
      title: '外币与汇率',
      body: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.all(18),
        children: [
          Row(
            children: [
              if (foreign.length > 1)
                OutlinedButton.icon(
                  key: const Key('currency_sort_toggle_btn'),
                  onPressed: () => setState(() {
                    _sortMode = !_sortMode;
                    if (_sortMode) _showSearchAdd = false;
                  }),
                  icon: Icon(
                    _sortMode ? Icons.check_rounded : Icons.swap_vert_rounded,
                    size: 17,
                  ),
                  label: Text(_sortMode ? '完成排序' : '调整排序'),
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                ),
              const Spacer(),
              FilledButton.tonalIcon(
                onPressed: () => setState(() {
                  _showSearchAdd = !_showSearchAdd;
                  if (_showSearchAdd) {
                    _sortMode = false;
                  } else {
                    _showCustomForm = false;
                  }
                }),
                icon: Icon(
                  _showSearchAdd ? Icons.close_rounded : Icons.search_rounded,
                  size: 17,
                ),
                label: Text(_showSearchAdd ? '收起检索' : '添加外币'),
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
              ),
            ],
          ),

          if (_showSearchAdd) ...[
            const SizedBox(height: 12),
            Card(
              color: lc.surfaceSubtle,
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: _searchCtrl,
                      autofocus: false,
                      onChanged: (v) => setState(() => _searchQuery = v.trim()),
                      decoration: InputDecoration(
                        hintText: '搜索币种、国家或代码，如 加元 / 韩元 / THB / CAD...',
                        prefixIcon: const Icon(Icons.search_rounded, size: 19),
                        isDense: true,
                        suffixIcon: _searchQuery.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.close_rounded, size: 18),
                                onPressed: () {
                                  _searchCtrl.clear();
                                  setState(() => _searchQuery = '');
                                },
                              )
                            : null,
                      ),
                    ),
                    const SizedBox(height: 10),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 230),
                      child: filteredCatalog.isEmpty
                          ? Padding(
                              padding: const EdgeInsets.symmetric(vertical: 16),
                              child: Center(
                                child: Text(
                                  '未匹配到内置币种，可在下方自定义添加',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: lc.textSecondary,
                                  ),
                                ),
                              ),
                            )
                          : ListView.separated(
                              shrinkWrap: true,
                              itemCount: filteredCatalog.length,
                              separatorBuilder: (_, _) =>
                                  const Divider(height: 1),
                              itemBuilder: (_, i) {
                                final item = filteredCatalog[i];
                                final added =
                                    existingCodes.contains(item.code);
                                return ListTile(
                                  dense: true,
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                  ),
                                  leading: Container(
                                    width: 40,
                                    height: 30,
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: cs.primary.withValues(alpha: 0.1),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      item.symbol,
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w700,
                                        color: cs.primary,
                                      ),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  title: Text(
                                    '${item.code} · ${item.name}',
                                    style: const TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  subtitle: Text(
                                    item.onlineSupported
                                        ? '支持自动在线汇率'
                                        : '需实扣金额或手动参考价',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: lc.textSecondary,
                                    ),
                                  ),
                                  trailing: added
                                      ? TagBadge(
                                          text: '已添加',
                                          color: lc.textSecondary,
                                          background: lc.borderSubtle,
                                        )
                                      : Icon(
                                          Icons.add_circle_outline_rounded,
                                          color: cs.primary,
                                          size: 20,
                                        ),
                                  enabled: !added,
                                  onTap: added ? null : () => _addPreset(item),
                                );
                              },
                            ),
                    ),
                    const SizedBox(height: 6),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: () =>
                            setState(() => _showCustomForm = !_showCustomForm),
                        icon: Icon(
                          _showCustomForm
                              ? Icons.expand_less_rounded
                              : Icons.tune_rounded,
                          size: 16,
                        ),
                        label: Text(_showCustomForm ? '收起自定义币种' : '自定义非标币种'),
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                        ),
                      ),
                    ),
                    if (_showCustomForm) ...[
                      const SizedBox(height: 8),
                      TextField(
                        controller: _newCodeCtrl,
                        textCapitalization: TextCapitalization.characters,
                        decoration: const InputDecoration(
                          labelText: '币种代码 *',
                          hintText: '3~10 位大写字母，如 PTS',
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: _newNameCtrl,
                        decoration: const InputDecoration(
                          labelText: '名称 *',
                          hintText: '如 游戏点数',
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: _newSymbolCtrl,
                        decoration: const InputDecoration(
                          labelText: '符号',
                          hintText: '如 P',
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 8),
                      AnchoredDropdownField<int>(
                        value: _newDigits,
                        decoration: const InputDecoration(
                          labelText: '小数精度',
                          isDense: true,
                        ),
                        options: [
                          for (int d = 0; d <= 8; d++)
                            AnchoredOption(value: d, label: '$d 位'),
                        ],
                        onChanged: (v) {
                          if (v != null) setState(() => _newDigits = v);
                        },
                      ),
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          onPressed: _addCustomCurrency,
                          child: const Text('添加自定义币种'),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],

          const SizedBox(height: 12),
          if (_sortMode)
            Card(
              clipBehavior: Clip.antiAlias,
              child: ReorderableListView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                buildDefaultDragHandles: false,
                itemCount: foreign.length,
                onReorderItem: (oldIndex, newIndex) =>
                    _reorderForeign(foreign, oldIndex, newIndex),
                itemBuilder: (_, i) {
                  final c = foreign[i];
                  return Material(
                    key: ValueKey('cur_sort_${c.code}'),
                    color: Theme.of(context).cardTheme.color ?? cs.surface,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (i > 0) const Divider(height: 1),
                        ListTile(
                          dense: true,
                          leading: ReorderableDragStartListener(
                            index: i,
                            child: Padding(
                              padding: const EdgeInsets.all(4),
                              child: Icon(
                                Icons.drag_handle_rounded,
                                color: lc.textSecondary,
                              ),
                            ),
                          ),
                          title: Text(
                            '${c.code} · ${c.name}',
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          trailing: Text(
                            c.symbol,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: cs.primary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            )
          else
            Card(
              child: Column(
                children: [
                  for (int i = 0; i < foreign.length; i++) ...[
                    if (i > 0) const Divider(height: 1),
                    _buildCurrencyTile(foreign[i], cs, lc),
                  ],
                ],
              ),
            ),
        ],
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('完成'),
        ),
      ],
    );
  }

  Widget _buildCurrencyTile(
    CurrencyInfo c,
    ColorScheme cs,
    LedgerColors lc,
  ) {
    final q = _quotes[c.code];
    final loading = _loadingCodes.contains(c.code);
    final editingFallback = _editingFallbackCode == c.code;
    final highlighted = widget.initialCurrencyCode == c.code;

    return Container(
      color: highlighted ? cs.primary.withValues(alpha: 0.05) : null,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 42,
                height: 34,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: cs.primary.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  c.symbol,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: cs.primary,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${c.code} · ${c.name}',
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    if (loading && q == null)
                      Text(
                        '自动获取最新汇率中...',
                        style: TextStyle(fontSize: 12, color: lc.textSecondary),
                      )
                    else if (q != null) ...[
                      Text(
                        '1 ${c.code} ≈ ¥${q.rate} · ${q.date}',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: cs.primary,
                          fontWeight: FontWeight.w600,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        q.source == 'fiat_peg'
                            ? '${c.code.startsWith('EUR') ? '欧元' : '美元'}锚定参考价 · 非交易所实时成交价'
                            : LedgerFormat.quoteSourceLabel(q.source),
                        style: TextStyle(
                          fontSize: 11,
                          color: lc.textSecondary,
                        ),
                      ),
                    ]
                    else
                      Text(
                        '暂无在线报价',
                        style: TextStyle(fontSize: 12, color: lc.textSecondary),
                      ),
                  ],
                ),
              ),
              if (loading)
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else if (q == null)
                TextButton(
                  onPressed: () {
                    setState(() {
                      _editingFallbackCode = editingFallback ? null : c.code;
                      _fallbackRateCtrl.clear();
                    });
                  },
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  child: Text(editingFallback ? '取消' : '填参考价'),
                )
              else
                IconButton(
                  tooltip: '重新获取最新汇率',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _loadQuoteFor(c.code, forceOnline: true),
                  icon: Icon(
                    Icons.refresh_rounded,
                    size: 17,
                    color: lc.textSecondary,
                  ),
                ),
            ],
          ),
          if (editingFallback) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: AmountTextField(
                    controller: _fallbackRateCtrl,
                    maxDecimals: 8,
                    isDense: true,
                    hintText: '1 ${c.code} = ? CNY',
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.tonal(
                  onPressed: () => _saveFallbackRate(c.code),
                  child: const Text('确定'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
