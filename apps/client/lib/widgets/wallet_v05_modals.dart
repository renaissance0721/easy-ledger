import 'package:easy_ledger/easy_ledger.dart';
import 'package:material_ui/material_ui.dart';
import '../models/ledger_models.dart';
import '../state/ledger_controller.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import 'adaptive_form_sheet.dart';
import 'amount_text_field.dart';
import 'confirm_button.dart';
import 'anchored_dropdown.dart';
import 'app_toast.dart';
import 'brand_icon.dart';
import 'money_text.dart';
import 'state_views.dart';

/// Multi-currency pocket manager for a single wallet:
/// - View CNY + foreign currency pockets & CNY valuation
/// - Add/remove foreign currency pockets
/// - Adjust foreign pocket balance
/// - Same-wallet FX conversion (购汇 / 结汇)
class WalletPocketsModal extends StatefulWidget {
  final String walletId;

  const WalletPocketsModal({super.key, required this.walletId});

  static Future<void> show(BuildContext context, {required String walletId}) {
    return AdaptiveFormModal.show<void>(
      context,
      maxWidth: 540,
      maxHeight: 740,
      builder: (_) => WalletPocketsModal(walletId: walletId),
    );
  }

  @override
  State<WalletPocketsModal> createState() => _WalletPocketsModalState();
}

class _WalletPocketsModalState extends State<WalletPocketsModal> {
  bool _showAddPocket = false;
  bool _showExchange = false;
  String? _adjustCurrency;

  String? _addCurrency;
  final _addOpeningCtrl = TextEditingController();
  final _adjustDeltaCtrl = TextEditingController();
  DateTime _adjustOccurredAt = DateTime.now();

  String _fxFromCur = 'CNY';
  String _fxToCur = 'USD';
  bool _fxCurInitialized = false;
  final _fxFromCtrl = TextEditingController();
  final _fxToCtrl = TextEditingController();
  final _fxFeeCtrl = TextEditingController();
  final _fxNoteCtrl = TextEditingController();
  String _fxFeeMode = 'none'; // none | included | additional
  String _fxFeeCur = 'CNY';
  String _fxFeeCategoryId = 'cat_fee';
  String? _fxLedgerId;
  bool _fxFeeCurCustomized = false;
  DateTime _fxOccurredAt = DateTime.now();

  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _addOpeningCtrl.dispose();
    _adjustDeltaCtrl.dispose();
    _fxFromCtrl.dispose();
    _fxToCtrl.dispose();
    _fxFeeCtrl.dispose();
    _fxNoteCtrl.dispose();
    super.dispose();
  }

  Future<void> _addPocket(LedgerController ctrl, WalletItem w) async {
    final code = _addCurrency;
    if (code == null) {
      setState(() => _error = '请选择要启用的外币');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final openingText = _addOpeningCtrl.text.trim();
      await ctrl.saveWalletPocket(
        walletId: w.id,
        currency: code,
        opening: openingText.isEmpty ? '0' : openingText,
        expectedVersion: w.version,
      );
      if (!mounted) return;
      _addOpeningCtrl.clear();
      setState(() {
        _showAddPocket = false;
        _addCurrency = null;
      });
      AppToast.showUndoable(
        context,
        '已为“${w.name}”启用 $code 余额',
        onUndo: () async {
          final latest = ctrl.walletById(w.id);
          await ctrl.removeWalletPocket(
            walletId: w.id,
            currency: code,
            expectedVersion: latest?.version,
          );
        },
      );
    } catch (e) {
      if (mounted) setState(() => _error = LedgerFormat.friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _removePocket(
    LedgerController ctrl,
    WalletItem w,
    WalletPocket pocket,
  ) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ctrl.removeWalletPocket(
        walletId: w.id,
        currency: pocket.currency,
        expectedVersion: w.version,
      );
      if (!mounted) return;
      AppToast.showUndoable(
        context,
        '已移除 ${pocket.currency} 余额桶',
        onUndo: () async {
          final latest = ctrl.walletById(w.id);
          await ctrl.saveWalletPocket(
            walletId: w.id,
            currency: pocket.currency,
            opening: pocket.opening.amount,
            openingDate: pocket.openingDate,
            expectedVersion: latest?.version,
          );
        },
      );
    } catch (e) {
      if (mounted) setState(() => _error = LedgerFormat.friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submitAdjust(
    LedgerController ctrl,
    WalletItem w,
    String currency,
  ) async {
    final delta = _adjustDeltaCtrl.text.trim();
    if (delta.isEmpty) {
      setState(() => _error = '请输入校正差额（正数增加，负数减少）');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final res = await ctrl.ledger.call('accounts.adjust', {
        'operationId': EasyLedger.operationId(),
        'accountId': w.accountId,
        'currency': currency,
        'delta': {'amount': delta, 'currency': currency},
        'occurredAt': EasyLedger.timestamp(_adjustOccurredAt),
        'note': '${w.name} $currency 余额校正',
      });
      await ctrl.refreshAll();
      if (!mounted) return;
      final undoId = res['undoOperationId'] as String?;
      _adjustDeltaCtrl.clear();
      setState(() => _adjustCurrency = null);
      if (undoId != null) {
        AppToast.showUndoable(
          context,
          '已完成 $currency 余额校正',
          onUndo: () => ctrl.undoOperation(undoId),
        );
      } else {
        AppToast.show(context, '已完成 $currency 余额校正');
      }
    } catch (e) {
      if (mounted) setState(() => _error = LedgerFormat.friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickAdjustDateTime() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _adjustOccurredAt,
      firstDate: DateTime(2000),
      lastDate: DateTime(2035),
      locale: const Locale('zh', 'CN'),
    );
    if (d == null || !mounted) return;
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_adjustOccurredAt),
    );
    if (!mounted) return;
    final time = t ?? TimeOfDay.fromDateTime(_adjustOccurredAt);
    setState(() {
      _adjustOccurredAt = DateTime(d.year, d.month, d.day, time.hour, time.minute);
    });
  }

  Future<void> _pickFxDateTime() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _fxOccurredAt,
      firstDate: DateTime(2000),
      lastDate: DateTime(2035),
      locale: const Locale('zh', 'CN'),
    );
    if (d == null || !mounted) return;
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_fxOccurredAt),
    );
    if (!mounted) return;
    final time = t ?? TimeOfDay.fromDateTime(_fxOccurredAt);
    setState(() {
      _fxOccurredAt = DateTime(d.year, d.month, d.day, time.hour, time.minute);
    });
  }

  Future<void> _submitExchange(LedgerController ctrl, WalletItem w) async {
    final fromAmt = _fxFromCtrl.text.trim();
    final toAmt = _fxToCtrl.text.trim();
    final feeAmt = _fxFeeCtrl.text.trim();
    if (_fxFromCur == _fxToCur) {
      setState(() => _error = '卖出币种与买入币种不能相同');
      return;
    }
    if (fromAmt.isEmpty || toAmt.isEmpty) {
      setState(() => _error = '请输入卖出金额和买入金额');
      return;
    }
    if (_fxFeeMode != 'none' && feeAmt.isEmpty) {
      setState(() => _error = '请输入手续费金额，或切换为无手续费');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final feeCur = _fxFeeCurCustomized ? _fxFeeCur : _fxFromCur;
      final targetLedgerId = _fxLedgerId ?? ctrl.activeLedgerId ?? 'ledger_daily';
      final pv = await ctrl.ledger.call('transactions.preview', {
        'type': 'transfer',
        'ledgerId': targetLedgerId,
        'occurredAt': EasyLedger.timestamp(_fxOccurredAt),
        'fromAccountId': w.accountId,
        'toAccountId': w.accountId,
        'fromCurrency': _fxFromCur,
        'toCurrency': _fxToCur,
        'fromMoney': {'currency': _fxFromCur, 'amount': fromAmt},
        'toMoney': {'currency': _fxToCur, 'amount': toAmt},
        if (_fxFeeMode != 'none')
          'fee': {
            'mode': _fxFeeMode,
            'money': {'currency': feeCur, 'amount': feeAmt},
            'categoryId': _fxFeeCategoryId,
          }
        else
          'fee': {'mode': 'none'},
        'note': _fxNoteCtrl.text.trim().isEmpty
            ? '${w.name} $_fxFromCur → $_fxToCur 换汇'
            : _fxNoteCtrl.text.trim(),
      });
      final committed = await ctrl.ledger.call('transactions.commit', {
        'operationId': EasyLedger.operationId(),
        'previewId': pv['previewId'],
      });
      await ctrl.refreshAll();
      if (!mounted) return;
      final undoId = committed['undoOperationId'] as String?;
      _fxFromCtrl.clear();
      _fxToCtrl.clear();
      _fxFeeCtrl.clear();
      _fxNoteCtrl.clear();
      setState(() {
        _fxFeeMode = 'none';
        _fxFeeCurCustomized = false;
        _showExchange = false;
      });
      if (undoId != null) {
        AppToast.showUndoable(
          context,
          '已完成 $_fxFromCur → $_fxToCur 换汇',
          onUndo: () => ctrl.undoOperation(undoId),
        );
      } else {
        AppToast.show(context, '已完成 $_fxFromCur → $_fxToCur 换汇');
      }
    } catch (e) {
      if (mounted) setState(() => _error = LedgerFormat.friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final lc = context.ledgerColors;
    final cs = Theme.of(context).colorScheme;
    final w = ctrl.walletById(widget.walletId);
    if (w == null) {
      return AdaptiveFormScaffold(
        title: '多币种余额',
        body: const Center(child: Text('找不到该钱包')),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('关闭'),
          ),
        ],
      );
    }

    final enabledCodes = w.pockets.map((p) => p.currency).toSet();
    final availableToAdd = ctrl.currencies
        .where((c) => !enabledCodes.contains(c.code))
        .toList();
    if (_addCurrency != null &&
        !availableToAdd.any((c) => c.code == _addCurrency)) {
      _addCurrency = null;
    }
    _addCurrency ??= availableToAdd.firstOrNull?.code;

    final allCodes = ctrl.currencies.map((c) => c.code).toList();
    if (!_fxCurInitialized) {
      _fxCurInitialized = true;
      final walletCodes = <String>[];
      void addCode(String code) {
        if (allCodes.contains(code) && !walletCodes.contains(code)) {
          walletCodes.add(code);
        }
      }

      if (!w.hideCny) addCode('CNY');
      for (final p in w.pockets) {
        addCode(p.currency);
      }
      if (walletCodes.isNotEmpty) {
        _fxFromCur = walletCodes.first;
        _fxToCur = walletCodes.length >= 2
            ? walletCodes[1]
            : allCodes.firstWhere(
                (c) => c != _fxFromCur,
                orElse: () => _fxFromCur,
              );
      }
    }
    if (!allCodes.contains(_fxFromCur)) _fxFromCur = 'CNY';
    if (!allCodes.contains(_fxToCur) || _fxToCur == _fxFromCur) {
      _fxToCur = allCodes.firstWhere(
        (c) => c != _fxFromCur,
        orElse: () => 'CNY',
      );
    }
    if (!_fxFeeCurCustomized || !allCodes.contains(_fxFeeCur)) {
      _fxFeeCur = _fxFromCur;
    }
    final activeLedgers = ctrl.ledgers;
    if (_fxLedgerId == null ||
        !activeLedgers.any((l) => l.id == _fxLedgerId)) {
      _fxLedgerId = (ctrl.activeLedgerId != null &&
              activeLedgers.any((l) => l.id == ctrl.activeLedgerId))
          ? ctrl.activeLedgerId
          : (activeLedgers.any((l) => l.id == 'ledger_daily')
              ? 'ledger_daily'
              : (activeLedgers.firstOrNull?.id ?? 'ledger_daily'));
    }
    final expenseCats = (ctrl.categories?.items ?? const <CategoryNode>[])
        .where((c) => c.kind == 'expense')
        .toList();
    if (!expenseCats.any((c) => c.id == _fxFeeCategoryId)) {
      _fxFeeCategoryId = expenseCats.any((c) => c.id == 'cat_fee')
          ? 'cat_fee'
          : (expenseCats.firstOrNull?.id ?? 'cat_fee');
    }

    return AdaptiveFormScaffold(
      title: '${w.name} · 多币种余额',
      body: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.all(18),
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: cs.primary.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        w.availableComplete ? '折算总余额 (CNY)' : '折算总余额 (估算)',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: cs.primary,
                        ),
                      ),
                      const SizedBox(height: 4),
                      MoneyText(
                        w.balance.amount,
                        shrinkDecimals: true,
                        color: cs.primary,
                        style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                ),
                Text(
                  '共 ${w.pockets.length} 个币种',
                  style: TextStyle(fontSize: 12, color: lc.textSecondary),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (availableToAdd.isNotEmpty)
                FilledButton.tonalIcon(
                  key: const Key('wallet_add_pocket_toggle'),
                  onPressed: _busy
                      ? null
                      : () => setState(() {
                            _showAddPocket = !_showAddPocket;
                            if (_showAddPocket) _showExchange = false;
                            _error = null;
                          }),
                  icon: Icon(
                    _showAddPocket ? Icons.close_rounded : Icons.add_rounded,
                    size: 17,
                  ),
                  label: Text(_showAddPocket ? '收起添加' : '添加币种余额'),
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                ),
              if (!w.prepaid && allCodes.length > 1)
                OutlinedButton.icon(
                  key: const Key('wallet_fx_exchange_toggle'),
                  onPressed: _busy
                      ? null
                      : () => setState(() {
                            _showExchange = !_showExchange;
                            if (_showExchange) _showAddPocket = false;
                            _error = null;
                          }),
                  icon: const Icon(Icons.currency_exchange_rounded, size: 17),
                  label: Text(_showExchange ? '收起兑换' : '购汇 / 结汇'),
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                ),
            ],
          ),
          if (_showAddPocket && availableToAdd.isNotEmpty) ...[
            const SizedBox(height: 12),
            Card(
              color: lc.surfaceSubtle,
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    AnchoredDropdownField<String>(
                      value: _addCurrency,
                      decoration: const InputDecoration(
                        labelText: '选择币种',
                        isDense: true,
                      ),
                      options: [
                        for (final c in availableToAdd)
                          AnchoredOption(
                            value: c.code,
                            label:
                                '${c.code} (${LedgerFormat.currencySymbol(c.code).trim()})',
                          ),
                      ],
                      onChanged: (v) => setState(() => _addCurrency = v),
                    ),
                    const SizedBox(height: 10),
                    AmountTextField(
                      controller: _addOpeningCtrl,
                      labelText: '期初余额（原币）',
                      hintText: '0.00',
                      allowSigned: !w.prepaid,
                      maxDecimals:
                          ctrl.currencyByCode(_addCurrency ?? 'USD')?.digits ??
                              2,
                      isDense: true,
                    ),
                    const SizedBox(height: 10),
                    FilledButton(
                      onPressed: _busy ? null : () => _addPocket(ctrl, w),
                      child: Text(_busy ? '保存中...' : '启用该币种余额'),
                    ),
                  ],
                ),
              ),
            ),
          ],
          if (_showExchange && !w.prepaid) ...[
            const SizedBox(height: 12),
            Card(
              color: lc.surfaceSubtle,
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      '同一钱包内币种兑换（购汇 / 结汇）',
                      style:
                          TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: AnchoredDropdownField<String>(
                            value: _fxFromCur,
                            decoration: const InputDecoration(
                              labelText: '卖出币种',
                              isDense: true,
                            ),
                            options: [
                              for (final code in allCodes)
                                AnchoredOption(value: code, label: code),
                            ],
                            onChanged: (v) {
                              if (v != null) {
                                setState(() {
                                  _fxFromCur = v;
                                  if (!_fxFeeCurCustomized) _fxFeeCur = v;
                                });
                              }
                            },
                          ),
                        ),
                        const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 8),
                          child: Icon(Icons.arrow_forward_rounded, size: 18),
                        ),
                        Expanded(
                          child: AnchoredDropdownField<String>(
                            value: _fxToCur,
                            decoration: const InputDecoration(
                              labelText: '买入币种',
                              isDense: true,
                            ),
                            options: [
                              for (final code in allCodes)
                                AnchoredOption(value: code, label: code),
                            ],
                            onChanged: (v) {
                              if (v != null) setState(() => _fxToCur = v);
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: AmountTextField(
                            controller: _fxFromCtrl,
                            labelText: '卖出金额 ($_fxFromCur)',
                            hintText: '0.00',
                            maxDecimals:
                                ctrl.currencyByCode(_fxFromCur)?.digits ?? 2,
                            isDense: true,
                            onChanged: (_) => setState(() {}),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: AmountTextField(
                            controller: _fxToCtrl,
                            labelText: '买入金额 ($_fxToCur)',
                            hintText: '0.00',
                            maxDecimals:
                                ctrl.currencyByCode(_fxToCur)?.digits ?? 2,
                            isDense: true,
                            onChanged: (_) => setState(() {}),
                          ),
                        ),
                      ],
                    ),
                    if (_impliedRateLabel(
                          _fxFromCtrl.text,
                          _fxToCtrl.text,
                          _fxFromCur,
                          _fxToCur,
                        ) !=
                        null) ...[
                      const SizedBox(height: 6),
                      Text(
                        _impliedRateLabel(
                          _fxFromCtrl.text,
                          _fxToCtrl.text,
                          _fxFromCur,
                          _fxToCur,
                        )!,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: cs.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),
                    const Text(
                      '手续费（可选）',
                      style:
                          TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        ChoiceChip(
                          label: const Text('无手续费'),
                          selected: _fxFeeMode == 'none',
                          visualDensity: VisualDensity.compact,
                          onSelected: (_) =>
                              setState(() => _fxFeeMode = 'none'),
                        ),
                        ChoiceChip(
                          label: const Text('内扣'),
                          selected: _fxFeeMode == 'included',
                          visualDensity: VisualDensity.compact,
                          onSelected: (_) =>
                              setState(() => _fxFeeMode = 'included'),
                        ),
                        ChoiceChip(
                          label: const Text('额外收取'),
                          selected: _fxFeeMode == 'additional',
                          visualDensity: VisualDensity.compact,
                          onSelected: (_) =>
                              setState(() => _fxFeeMode = 'additional'),
                        ),
                      ],
                    ),
                    if (_fxFeeMode != 'none') ...[
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          SizedBox(
                            width: 104,
                            child: AnchoredDropdownField<String>(
                              value: _fxFeeCur,
                              decoration: const InputDecoration(
                                labelText: '币种',
                                isDense: true,
                              ),
                              options: [
                                for (final code in allCodes)
                                  AnchoredOption(value: code, label: code),
                              ],
                              onChanged: (v) {
                                if (v != null) {
                                  setState(() {
                                    _fxFeeCur = v;
                                    _fxFeeCurCustomized = true;
                                  });
                                }
                              },
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: AmountTextField(
                              controller: _fxFeeCtrl,
                              labelText: '手续费 ($_fxFeeCur)',
                              hintText: '0.00',
                              maxDecimals:
                                  ctrl.currencyByCode(_fxFeeCur)?.digits ?? 2,
                              isDense: true,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _fxFeeMode == 'included'
                            ? '内扣：卖出金额已包含手续费，不再额外扣减账户余额，手续费折算 CNY 计入支出。'
                            : '额外收取：除卖出金额外，将额外从 $_fxFeeCur 余额扣减手续费并折算 CNY 计入支出。',
                        style:
                            TextStyle(fontSize: 11.5, color: lc.textSecondary),
                      ),
                      if (expenseCats.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        AnchoredDropdownField<String>(
                          value: _fxFeeCategoryId,
                          decoration: const InputDecoration(
                            labelText: '手续费分类',
                            isDense: true,
                          ),
                          options: [
                            for (final c in expenseCats)
                              AnchoredOption(value: c.id, label: c.name),
                          ],
                          onChanged: (v) {
                            if (v != null) {
                              setState(() => _fxFeeCategoryId = v);
                            }
                          },
                        ),
                      ],
                    ],
                    const SizedBox(height: 10),
                    InkWell(
                      onTap: _pickFxDateTime,
                      borderRadius: BorderRadius.circular(10),
                      child: InputDecorator(
                        decoration: const InputDecoration(
                          labelText: '换汇时间',
                          isDense: true,
                          suffixIcon:
                              Icon(Icons.edit_calendar_rounded, size: 17),
                        ),
                        child: Text(
                          '${LedgerFormat.dateYmd(_fxOccurredAt)} ${LedgerFormat.shortTime(EasyLedger.timestamp(_fxOccurredAt))}',
                          style: const TextStyle(fontSize: 13),
                        ),
                      ),
                    ),
                    if (activeLedgers.length > 1) ...[
                      const SizedBox(height: 10),
                      AnchoredDropdownField<String>(
                        toggleKey: const Key('fx_ledger_picker_toggle'),
                        value: _fxLedgerId!,
                        decoration: const InputDecoration(
                          labelText: '所属账本',
                          isDense: true,
                        ),
                        options: [
                          for (final l in activeLedgers)
                            AnchoredOption(value: l.id, label: l.name),
                        ],
                        onChanged: (v) {
                          if (v != null) setState(() => _fxLedgerId = v);
                        },
                      ),
                    ],
                    const SizedBox(height: 10),
                    TextField(
                      controller: _fxNoteCtrl,
                      decoration: const InputDecoration(
                        labelText: '备注（可选）',
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 10),
                    FilledButton(
                      onPressed: _busy ? null : () => _submitExchange(ctrl, w),
                      child: Text(_busy ? '提交中...' : '确认兑换'),
                    ),
                  ],
                ),
              ),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(
              _error!,
              style: TextStyle(fontSize: 12.5, color: lc.expense),
            ),
          ],
          const SizedBox(height: 12),
          Card(
            child: Column(
              children: [
                for (int i = 0; i < w.pockets.length; i++) ...[
                  if (i > 0) const Divider(height: 1),
                  _buildPocketTile(ctrl, w, w.pockets[i], cs, lc),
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

  Widget _buildPocketTile(
    LedgerController ctrl,
    WalletItem w,
    WalletPocket p,
    ColorScheme cs,
    LedgerColors lc,
  ) {
    final isForeign = p.currency != 'CNY';
    final adjusting = _adjustCurrency == p.currency;
    final sym = LedgerFormat.currencySymbol(p.currency).trim();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 34,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: cs.primary.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  sym,
                  style: TextStyle(
                    fontSize: 13.5,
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
                      p.currency,
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (isForeign) ...[
                      const SizedBox(height: 2),
                      Text(
                        p.cnyEquivalent != null
                            ? '≈ ${LedgerFormat.money(p.cnyEquivalent!.amount)}'
                            : '暂无报价',
                        style: TextStyle(
                          fontSize: 12,
                          color: p.cnyEquivalent != null
                              ? lc.textSecondary
                              : lc.warning,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              MoneyText(
                p.balance.amount,
                currency: p.currency,
                digits: p.digits,
                customSymbol: sym,
                style: const TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
              if (isForeign)
                IconButton(
                  tooltip: '余额校正',
                  visualDensity: VisualDensity.compact,
                  onPressed: _busy
                      ? null
                      : () => setState(() {
                            _adjustCurrency = adjusting ? null : p.currency;
                            _adjustDeltaCtrl.clear();
                            _adjustOccurredAt = DateTime.now();
                            _error = null;
                          }),
                  icon: Icon(Icons.tune_rounded,
                      size: 18, color: lc.textSecondary),
                ),
              if (p.canRemove)
                ConfirmButton(
                  iconOnly: true,
                  label: '移除 ${p.currency}',
                  confirmLabel: '确认移除？',
                  tooltip: '移除 ${p.currency}',
                  icon: Icons.delete_outline_rounded,
                  onPressed: _busy ? null : () => _removePocket(ctrl, w, p),
                ),
            ],
          ),
          if (adjusting) ...[
            const SizedBox(height: 8),
            InkWell(
              key: Key('pocket_adjust_datetime_${p.currency}'),
              onTap: _busy ? null : _pickAdjustDateTime,
              borderRadius: BorderRadius.circular(10),
              child: InputDecorator(
                decoration: const InputDecoration(
                  labelText: '校正时间',
                  isDense: true,
                  suffixIcon: Icon(Icons.edit_calendar_rounded, size: 17),
                ),
                child: Text(
                  '${LedgerFormat.dateYmd(_adjustOccurredAt)} ${LedgerFormat.shortTime(EasyLedger.timestamp(_adjustOccurredAt))}',
                  style: const TextStyle(fontSize: 13),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: AmountTextField(
                    controller: _adjustDeltaCtrl,
                    allowSigned: true,
                    maxDecimals: p.digits,
                    isDense: true,
                    hintText: '增减差额，如 50 或 -12.5',
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.tonal(
                  onPressed:
                      _busy ? null : () => _submitAdjust(ctrl, w, p.currency),
                  child: const Text('应用校正'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Payment channels (支付渠道) tab rendered inside WalletsPage.
class PaymentChannelsTabBody extends StatefulWidget {
  final bool includeArchived;
  final bool sortMode;

  const PaymentChannelsTabBody({
    super.key,
    required this.includeArchived,
    this.sortMode = false,
  });

  @override
  State<PaymentChannelsTabBody> createState() => _PaymentChannelsTabBodyState();
}

class _PaymentChannelsTabBodyState extends State<PaymentChannelsTabBody> {
  bool _reordering = false;

  Future<void> _reorderChannels(
    List<PaymentChannelItem> list,
    int oldIndex,
    int newIndex,
  ) async {
    if (_reordering ||
        oldIndex == newIndex ||
        oldIndex < 0 ||
        newIndex < 0 ||
        oldIndex >= list.length ||
        newIndex >= list.length) {
      return;
    }
    final ctrl = LedgerScope.of(context);
    final prevIds = list.map((e) => e.id).toList();
    final nextIds = List<String>.from(prevIds);
    final moved = nextIds.removeAt(oldIndex);
    nextIds.insert(newIndex, moved);
    setState(() => _reordering = true);
    try {
      await ctrl.reorderPaymentChannels(nextIds);
      if (mounted) {
        AppToast.showUndoable(
          context,
          '已调整支付渠道顺序',
          onUndo: () => ctrl.reorderPaymentChannels(prevIds),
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
  Future<void> _openEditor({PaymentChannelItem? editing}) async {
    final ctrl = LedgerScope.of(context);
    final saved = await PaymentChannelEditorModal.show(
      context,
      editing: editing,
    );
    if (saved != null && mounted) {
      AppToast.showUndoable(
        context,
        editing == null
            ? '已创建支付渠道“${saved.name}”'
            : '已更新支付渠道“${saved.name}”',
        onUndo: () async {
          if (editing == null) {
            await ctrl.removePaymentChannel(saved);
          } else {
            await ctrl.savePaymentChannel(
              id: editing.id,
              expectedVersion: saved.version,
              name: editing.name,
              icon: editing.icon,
              color: editing.color,
              walletIds: editing.walletIds,
            );
          }
        },
      );
    }
  }

  Future<void> _toggleArchive(PaymentChannelItem ch) async {
    final ctrl = LedgerScope.of(context);
    try {
      final updated =
          await ctrl.archivePaymentChannel(ch, archived: !ch.archived);
      if (!mounted) return;
      AppToast.showUndoable(
        context,
        ch.archived ? '已恢复支付渠道“${ch.name}”' : '已归档支付渠道“${ch.name}”',
        onUndo: () =>
            ctrl.archivePaymentChannel(updated, archived: ch.archived),
      );
    } catch (e) {
      if (!mounted) return;
      AppToast.show(context, LedgerFormat.friendlyError(e),
          tone: ToastTone.error);
    }
  }

  Future<void> _remove(PaymentChannelItem ch) async {
    final ctrl = LedgerScope.of(context);
    try {
      await ctrl.removePaymentChannel(ch);
      if (!mounted) return;
      AppToast.showUndoable(
        context,
        '已删除支付渠道“${ch.name}”',
        onUndo: () => ctrl.savePaymentChannel(
          name: ch.name,
          icon: ch.icon,
          color: ch.color,
          walletIds: ch.walletIds,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      AppToast.show(context, LedgerFormat.friendlyError(e),
          tone: ToastTone.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final lc = context.ledgerColors;
    final cs = Theme.of(context).colorScheme;
    final list = widget.includeArchived
        ? ctrl.allPaymentChannels
        : ctrl.paymentChannels;

    if (list.isEmpty) {
      return EmptyStateCard(
        icon: Icons.hub_outlined,
        title: '还没有支付渠道',
        subtitle:
            '可添加微信支付、支付宝、云闪付、Apple Pay 等中转渠道，并多对多绑定常用钱包；记账时不选即默认「账户直付」。',
        primaryAction: FilledButton.icon(
          onPressed: () => _openEditor(),
          icon: const Icon(Icons.add_rounded, size: 18),
          label: const Text('新建支付渠道'),
        ),
      );
    }

    if (widget.sortMode) {
      return ReorderableListView.builder(
        padding: const EdgeInsets.fromLTRB(18, 4, 18, 24),
        buildDefaultDragHandles: false,
        itemCount: list.length,
        onReorderItem: (oldIndex, newIndex) =>
            _reorderChannels(list, oldIndex, newIndex),
        itemBuilder: (_, i) {
          final ch = list[i];
          final accent = LedgerIcons.parseColor(ch.color);
          return Padding(
            key: ValueKey('ch_sort_${ch.id}'),
            padding: const EdgeInsets.only(bottom: 8),
            child: Card(
              child: ListTile(
                leading: ReorderableDragStartListener(
                  index: i,
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Icon(Icons.drag_handle_rounded,
                        color: lc.textSecondary),
                  ),
                ),
                title: Row(
                  children: [
                    Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: 0.13),
                        borderRadius: BorderRadius.circular(9),
                      ),
                      child: Center(
                        child: BrandIcon(
                          iconKey: ch.icon,
                          color: accent,
                          size: 18,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        ch.name,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                trailing: Text(
                  '${ch.walletIds.length} 钱包',
                  style: TextStyle(fontSize: 12, color: lc.textSecondary),
                ),
              ),
            ),
          );
        },
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(18, 4, 18, 24),
      itemCount: list.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (_, i) {
        final ch = list[i];
        final accent = LedgerIcons.parseColor(ch.color);
        final boundWallets = [
          for (final wid in ch.walletIds)
            if (ctrl.walletById(wid) != null) ctrl.walletById(wid)!,
        ];
        return Card(
          child: Padding(
            padding: const EdgeInsets.all(15),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: 0.13),
                        borderRadius: BorderRadius.circular(11),
                      ),
                      child: Center(
                        child: BrandIcon(
                          iconKey: ch.icon,
                          color: accent,
                          size: 21,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  ch.name,
                                  style: const TextStyle(
                                    fontSize: 15.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (ch.archived) ...[
                                const SizedBox(width: 6),
                                TagBadge(
                                  text: '已归档',
                                  color: lc.textSecondary,
                                  background: lc.surfaceSubtle,
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 3),
                          Text(
                            '已绑定 ${boundWallets.length} 个钱包 · 关联 ${ch.usageCount} 笔交易',
                            style: TextStyle(
                                fontSize: 12, color: lc.textSecondary),
                          ),
                        ],
                      ),
                    ),
                    AnchoredActionMenu(
                      minWidth: 168,
                      actions: [
                        AnchoredMenuAction(
                          label: '编辑与绑定钱包',
                          icon: Icons.edit_outlined,
                          onTap: () => _openEditor(editing: ch),
                        ),
                        AnchoredMenuAction(
                          label: ch.archived ? '恢复渠道' : '归档渠道',
                          icon: ch.archived
                              ? Icons.unarchive_outlined
                              : Icons.archive_outlined,
                          onTap: () => _toggleArchive(ch),
                        ),
                        if (ch.usageCount == 0)
                          AnchoredMenuAction(
                            label: '删除渠道',
                            icon: Icons.delete_outline_rounded,
                            color: lc.expense,
                            dividerBefore: true,
                            onTap: () => _remove(ch),
                          ),
                      ],
                    ),
                  ],
                ),
                if (boundWallets.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final w in boundWallets)
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 9, vertical: 4),
                          decoration: BoxDecoration(
                            color: lc.surfaceSubtle,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: lc.borderSubtle),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              BrandIcon(
                                iconKey: w.icon,
                                fallbackType: w.type,
                                size: 14,
                                color: w.color != null
                                    ? LedgerIcons.parseColor(w.color)
                                    : (w.prepaid ? lc.prepaid : cs.primary),
                              ),
                              const SizedBox(width: 5),
                              Text(
                                w.name,
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

class PaymentChannelEditorModal extends StatefulWidget {
  final PaymentChannelItem? editing;

  const PaymentChannelEditorModal({super.key, this.editing});

  static Future<PaymentChannelItem?> show(
    BuildContext context, {
    PaymentChannelItem? editing,
  }) {
    return AdaptiveFormModal.show<PaymentChannelItem>(
      context,
      maxWidth: 480,
      builder: (_) => PaymentChannelEditorModal(editing: editing),
    );
  }

  @override
  State<PaymentChannelEditorModal> createState() =>
      _PaymentChannelEditorModalState();
}

class _PaymentChannelEditorModalState extends State<PaymentChannelEditorModal> {
  static const _presets = [
    (name: '微信支付', icon: 'wechat', color: '#16A34A'),
    (name: '支付宝', icon: 'alipay', color: '#0284C7'),
    (name: '云闪付', icon: 'unionpay', color: '#DC2626'),
    (name: 'Apple Pay', icon: 'apple_pay', color: '#1E293B'),
    (name: 'Google Pay', icon: 'google_pay', color: '#2563EB'),
    (name: 'Wise', icon: 'wise', color: '#0D9488'),
    (name: 'PayPal', icon: 'paypal', color: '#1D4ED8'),
    (name: 'U卡', icon: 'ucard', color: '#0EA5E9'),
    (name: 'Link', icon: 'link', color: '#059669'),
    (name: '美团支付', icon: 'meituan', color: '#D97706'),
  ];

  final _nameCtrl = TextEditingController();
  String _icon = 'wechat';
  String _color = '#0F766E';
  final Set<String> _selectedWalletIds = <String>{};
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final e = widget.editing;
    if (e != null) {
      _nameCtrl.text = e.name;
      _icon = e.icon;
      _color = e.color;
      _selectedWalletIds.addAll(e.walletIds);
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      setState(() => _error = '请输入支付渠道名称');
      return;
    }
    final ctrl = LedgerScope.of(context);
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final saved = await ctrl.savePaymentChannel(
        id: widget.editing?.id,
        expectedVersion: widget.editing?.version,
        name: name,
        icon: _icon,
        color: _color,
        walletIds: _selectedWalletIds.toList(),
      );
      if (!mounted) return;
      Navigator.of(context).pop(saved);
    } catch (e) {
      if (mounted) setState(() => _error = LedgerFormat.friendlyError(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final lc = context.ledgerColors;
    final cs = Theme.of(context).colorScheme;
    final wallets = ctrl.wallets?.items ?? const <WalletItem>[];

    return AdaptiveFormScaffold(
      title: widget.editing == null ? '新建支付渠道' : '编辑支付渠道',
      body: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.all(20),
        children: [
          if (widget.editing == null) ...[
            Text(
              '快捷预设',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: lc.textSecondary,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final p in _presets)
                  ActionChip(
                    label: Text(p.name),
                    onPressed: () => setState(() {
                      _nameCtrl.text = p.name;
                      _icon = p.icon;
                      _color = p.color;
                    }),
                  ),
              ],
            ),
            const SizedBox(height: 14),
          ],
          TextField(
            controller: _nameCtrl,
            onChanged: (v) {
              if (widget.editing == null) {
                final sug = BrandIconCatalog.suggestIconForName(v);
                if (sug != null) {
                  final spec = BrandIconCatalog.byId(sug);
                  if (spec != null) {
                    setState(() {
                      _icon = spec.id;
                      _color = spec.colorHex;
                    });
                  }
                }
              }
            },
            decoration: const InputDecoration(
              labelText: '支付渠道名称 *',
              hintText: '如 微信支付、支付宝、云闪付、Apple Pay、Link',
            ),
          ),
          const SizedBox(height: 14),
          Text(
            '选择图标',
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: lc.textSecondary,
            ),
          ),
          const SizedBox(height: 8),
          BrandIconPicker(
            selectedKey: _icon,
            initialGroup: '支付渠道',
            onSelected: (spec) => setState(() {
              _icon = spec.id;
              _color = spec.colorHex;
            }),
          ),
          const SizedBox(height: 16),
          Text(
            '绑定钱包（多选，支持与多个钱包互相绑定）',
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: lc.textSecondary,
            ),
          ),
          const SizedBox(height: 6),
          if (wallets.isEmpty)
            Text(
              '暂无可用钱包，可先创建钱包后再绑定。',
              style: TextStyle(fontSize: 12, color: lc.textSecondary),
            )
          else
            Card(
              color: lc.surfaceSubtle,
              child: Column(
                children: [
                  for (int i = 0; i < wallets.length; i++) ...[
                    if (i > 0) const Divider(height: 1),
                    CheckboxListTile(
                      dense: true,
                      value: _selectedWalletIds.contains(wallets[i].id),
                      onChanged: (v) => setState(() {
                        if (v == true) {
                          _selectedWalletIds.add(wallets[i].id);
                        } else {
                          _selectedWalletIds.remove(wallets[i].id);
                        }
                      }),
                      secondary: Icon(
                        LedgerIcons.forWallet(
                            wallets[i].icon, wallets[i].type),
                        size: 18,
                        color: wallets[i].prepaid ? lc.prepaid : cs.primary,
                      ),
                      title: Text(
                        wallets[i].name,
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: Text(
                        wallets[i].prepaid ? '不可提现余额账户' : '可提现余额账户',
                        style:
                            TextStyle(fontSize: 11.5, color: lc.textSecondary),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(_error!, style: TextStyle(fontSize: 12.5, color: lc.expense)),
          ],
        ],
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

String? _impliedRateLabel(
  String fromRaw,
  String toRaw,
  String fromCur,
  String toCur,
) {
  final f = double.tryParse(fromRaw.trim());
  final t = double.tryParse(toRaw.trim());
  if (f == null || t == null || f <= 0 || t <= 0 || fromCur == toCur) {
    return null;
  }
  final ratio = t / f;
  final inv = f / t;
  String fmt(double v) =>
      v.toStringAsFixed(v >= 100 ? 2 : 4).replaceFirst(RegExp(r'\.?0+$'), '');
  return '实际折合：1 $fromCur ≈ ${fmt(ratio)} $toCur（1 $toCur ≈ ${fmt(inv)} $fromCur）';
}

/// Modal to edit an existing FX exchange / foreign transfer record without
/// losing original currency fields, fee currency, or timestamp.
class FxExchangeModal extends StatefulWidget {
  final TransactionRecord editing;

  const FxExchangeModal({super.key, required this.editing});

  static Future<TransactionRecord?> show(
    BuildContext context, {
    required TransactionRecord editing,
  }) {
    return AdaptiveFormModal.show<TransactionRecord>(
      context,
      maxWidth: 520,
      maxHeight: 720,
      builder: (_) => FxExchangeModal(editing: editing),
    );
  }

  @override
  State<FxExchangeModal> createState() => _FxExchangeModalState();
}

class _FxExchangeModalState extends State<FxExchangeModal> {
  late String _fromAccountId;
  late String _toAccountId;
  late String _fromCur;
  late String _toCur;
  late DateTime _occurredAt;
  late String _feeMode;
  late String _feeCur;
  late String _feeCategoryId;
  bool _feeCurCustomized = false;

  final _fromCtrl = TextEditingController();
  final _toCtrl = TextEditingController();
  final _feeCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();

  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final tx = widget.editing;
    final d = tx.draft;
    _fromAccountId = tx.fromAccountId ?? '';
    _toAccountId = tx.toAccountId ?? _fromAccountId;
    _fromCur = (tx.fromCurrency ?? tx.fromMoney?.currency ?? 'CNY').toUpperCase();
    _toCur = (tx.toCurrency ?? tx.toMoney?.currency ?? 'USD').toUpperCase();
    _occurredAt = DateTime.tryParse(tx.occurredAt)?.toLocal() ?? DateTime.now();
    _fromCtrl.text = tx.fromMoney?.amount ?? '';
    _toCtrl.text = tx.toMoney?.amount ?? '';
    _noteCtrl.text = (d['note'] ?? '').toString();
    _feeMode = tx.feeMode;
    final fm = tx.feeOriginalMoney;
    _feeCur = (fm?.currency ?? _fromCur).toUpperCase();
    _feeCurCustomized = fm != null && _feeCur != _fromCur;
    _feeCtrl.text = fm?.amount ?? '';
    _feeCategoryId = tx.feeCategoryId ?? 'cat_fee';
  }

  @override
  void dispose() {
    _fromCtrl.dispose();
    _toCtrl.dispose();
    _feeCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickDateTime() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _occurredAt,
      firstDate: DateTime(2000),
      lastDate: DateTime(2035),
      locale: const Locale('zh', 'CN'),
    );
    if (d == null || !mounted) return;
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_occurredAt),
    );
    if (!mounted) return;
    final time = t ?? TimeOfDay.fromDateTime(_occurredAt);
    setState(() {
      _occurredAt = DateTime(d.year, d.month, d.day, time.hour, time.minute);
    });
  }

  Future<void> _save() async {
    if (_busy) return;
    final ctrl = LedgerScope.of(context);
    final fromAmt = _fromCtrl.text.trim();
    final toAmt = _toCtrl.text.trim();
    final feeAmt = _feeCtrl.text.trim();
    if (_fromAccountId == _toAccountId && _fromCur == _toCur) {
      setState(() => _error = '同一账户内换汇须选择不同币种');
      return;
    }
    if (fromAmt.isEmpty || toAmt.isEmpty) {
      setState(() => _error = '请输入卖出金额和买入金额');
      return;
    }
    if (_feeMode != 'none' && feeAmt.isEmpty) {
      setState(() => _error = '请输入手续费金额，或切换为无手续费');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final tx = widget.editing;
      final feeCur = _feeCurCustomized ? _feeCur : _fromCur;
      final payload = <String, dynamic>{
        'id': tx.id,
        'expectedVersion': tx.version,
        'type': 'transfer',
        'ledgerId': tx.ledgerId,
        if (tx.linkedLedgerIds.isNotEmpty)
          'linkedLedgerIds': tx.linkedLedgerIds,
        'occurredAt': EasyLedger.timestamp(_occurredAt),
        'fromAccountId': _fromAccountId,
        'toAccountId': _toAccountId,
        'fromCurrency': _fromCur,
        'toCurrency': _toCur,
        'fromMoney': {'currency': _fromCur, 'amount': fromAmt},
        'toMoney': {'currency': _toCur, 'amount': toAmt},
        if (_feeMode != 'none')
          'fee': {
            'mode': _feeMode,
            'money': {'currency': feeCur, 'amount': feeAmt},
            'categoryId': _feeCategoryId,
          }
        else
          'fee': {'mode': 'none'},
        if (_noteCtrl.text.trim().isNotEmpty) 'note': _noteCtrl.text.trim(),
      };
      final pv = await ctrl.ledger.call('transactions.preview', payload);
      final committed = await ctrl.ledger.call('transactions.commit', {
        'operationId': EasyLedger.operationId(),
        'previewId': pv['previewId'],
        'expectedVersion': tx.version,
      });
      final saved = TransactionRecord.fromJson(committed);
      await ctrl.refreshAll();
      if (!mounted) return;
      Navigator.of(context).pop(saved);
    } catch (e) {
      if (mounted) setState(() => _error = LedgerFormat.friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final lc = context.ledgerColors;
    final cs = Theme.of(context).colorScheme;
    final allCodes = ctrl.currencies.map((c) => c.code).toList();
    if (!allCodes.contains(_fromCur) && allCodes.isNotEmpty) {
      _fromCur = allCodes.first;
    }
    if (!allCodes.contains(_toCur) && allCodes.isNotEmpty) {
      _toCur = allCodes.last;
    }
    if (!allCodes.contains(_feeCur)) _feeCur = _fromCur;
    final expenseCats = (ctrl.categories?.items ?? const <CategoryNode>[])
        .where((c) => c.kind == 'expense')
        .toList();
    if (!expenseCats.any((c) => c.id == _feeCategoryId)) {
      _feeCategoryId = expenseCats.any((c) => c.id == 'cat_fee')
          ? 'cat_fee'
          : (expenseCats.firstOrNull?.id ?? 'cat_fee');
    }
    final sameWallet = _fromAccountId == _toAccountId;
    final walletName = ctrl.accountDisplayName(_fromAccountId);

    return AdaptiveFormScaffold(
      title: sameWallet ? '编辑换汇记录' : '编辑外币转账',
      body: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.all(18),
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: lc.surfaceSubtle,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Icon(Icons.currency_exchange_rounded,
                    size: 18, color: cs.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    sameWallet
                        ? '$walletName · 账户内换汇'
                        : '$walletName → ${ctrl.accountDisplayName(_toAccountId)}',
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: AnchoredDropdownField<String>(
                  value: _fromCur,
                  decoration: const InputDecoration(
                    labelText: '卖出币种',
                    isDense: true,
                  ),
                  options: [
                    for (final code in allCodes)
                      AnchoredOption(value: code, label: code),
                  ],
                  onChanged: (v) {
                    if (v != null) {
                      setState(() {
                        _fromCur = v;
                        if (!_feeCurCustomized) _feeCur = v;
                      });
                    }
                  },
                ),
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 8),
                child: Icon(Icons.arrow_forward_rounded, size: 18),
              ),
              Expanded(
                child: AnchoredDropdownField<String>(
                  value: _toCur,
                  decoration: const InputDecoration(
                    labelText: '买入币种',
                    isDense: true,
                  ),
                  options: [
                    for (final code in allCodes)
                      AnchoredOption(value: code, label: code),
                  ],
                  onChanged: (v) {
                    if (v != null) setState(() => _toCur = v);
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: AmountTextField(
                  controller: _fromCtrl,
                  labelText: '卖出金额 ($_fromCur)',
                  hintText: '0.00',
                  maxDecimals: ctrl.currencyByCode(_fromCur)?.digits ?? 2,
                  isDense: true,
                  onChanged: (_) => setState(() {}),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: AmountTextField(
                  controller: _toCtrl,
                  labelText: '买入金额 ($_toCur)',
                  hintText: '0.00',
                  maxDecimals: ctrl.currencyByCode(_toCur)?.digits ?? 2,
                  isDense: true,
                  onChanged: (_) => setState(() {}),
                ),
              ),
            ],
          ),
          if (_impliedRateLabel(_fromCtrl.text, _toCtrl.text, _fromCur, _toCur) !=
              null) ...[
            const SizedBox(height: 6),
            Text(
              _impliedRateLabel(_fromCtrl.text, _toCtrl.text, _fromCur, _toCur)!,
              style: TextStyle(
                fontSize: 12,
                color: cs.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          const SizedBox(height: 12),
          const Text(
            '手续费（可选）',
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              ChoiceChip(
                label: const Text('无手续费'),
                selected: _feeMode == 'none',
                visualDensity: VisualDensity.compact,
                onSelected: (_) => setState(() => _feeMode = 'none'),
              ),
              ChoiceChip(
                label: const Text('内扣'),
                selected: _feeMode == 'included',
                visualDensity: VisualDensity.compact,
                onSelected: (_) => setState(() => _feeMode = 'included'),
              ),
              ChoiceChip(
                label: const Text('额外收取'),
                selected: _feeMode == 'additional',
                visualDensity: VisualDensity.compact,
                onSelected: (_) => setState(() => _feeMode = 'additional'),
              ),
            ],
          ),
          if (_feeMode != 'none') ...[
            const SizedBox(height: 8),
            Row(
              children: [
                SizedBox(
                  width: 104,
                  child: AnchoredDropdownField<String>(
                    value: _feeCur,
                    decoration: const InputDecoration(
                      labelText: '币种',
                      isDense: true,
                    ),
                    options: [
                      for (final code in allCodes)
                        AnchoredOption(value: code, label: code),
                    ],
                    onChanged: (v) {
                      if (v != null) {
                        setState(() {
                          _feeCur = v;
                          _feeCurCustomized = true;
                        });
                      }
                    },
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: AmountTextField(
                    controller: _feeCtrl,
                    labelText: '手续费 ($_feeCur)',
                    hintText: '0.00',
                    maxDecimals: ctrl.currencyByCode(_feeCur)?.digits ?? 2,
                    isDense: true,
                  ),
                ),
              ],
            ),
            if (expenseCats.isNotEmpty) ...[
              const SizedBox(height: 8),
              AnchoredDropdownField<String>(
                value: _feeCategoryId,
                decoration: const InputDecoration(
                  labelText: '手续费分类',
                  isDense: true,
                ),
                options: [
                  for (final c in expenseCats)
                    AnchoredOption(value: c.id, label: c.name),
                ],
                onChanged: (v) {
                  if (v != null) setState(() => _feeCategoryId = v);
                },
              ),
            ],
          ],
          const SizedBox(height: 12),
          InkWell(
            onTap: _pickDateTime,
            borderRadius: BorderRadius.circular(10),
            child: InputDecorator(
              decoration: const InputDecoration(
                labelText: '换汇时间',
                isDense: true,
                suffixIcon: Icon(Icons.edit_calendar_rounded, size: 17),
              ),
              child: Text(
                '${LedgerFormat.dateYmd(_occurredAt)} ${LedgerFormat.shortTime(EasyLedger.timestamp(_occurredAt))}',
                style: const TextStyle(fontSize: 13),
              ),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _noteCtrl,
            decoration: const InputDecoration(
              labelText: '备注',
              isDense: true,
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(_error!, style: TextStyle(fontSize: 12.5, color: lc.expense)),
          ],
        ],
      ),
      actions: [
        OutlinedButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _busy ? null : _save,
          child: Text(_busy ? '保存中...' : '保存更新'),
        ),
      ],
    );
  }
}
