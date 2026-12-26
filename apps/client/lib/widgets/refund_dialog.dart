import 'package:easy_ledger/easy_ledger.dart';
import 'package:material_ui/material_ui.dart';
import '../models/ledger_models.dart';
import '../state/ledger_controller.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import 'amount_text_field.dart';
import 'anchored_dropdown.dart';
import 'money_text.dart';
import 'state_views.dart';

/// Complete refunds.context -> refunds.preview -> refunds.commit dialog/page.
class RefundDialog extends StatefulWidget {
  final TransactionRecord original;

  const RefundDialog({super.key, required this.original});

  static Future<TransactionRecord?> show(
    BuildContext context, {
    required TransactionRecord original,
  }) {
    final wide = MediaQuery.sizeOf(context).width >= 680;
    if (wide) {
      return showDialog<TransactionRecord>(
        context: context,
        builder: (_) => Dialog(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560, maxHeight: 740),
            child: RefundDialog(original: original),
          ),
        ),
      );
    }
    return Navigator.of(context).push<TransactionRecord>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => RefundDialog(original: original),
      ),
    );
  }

  @override
  State<RefundDialog> createState() => _RefundDialogState();
}

class _RefundDialogState extends State<RefundDialog> {
  RefundContextData? _ctx;
  bool _loadingCtx = true;
  Object? _ctxError;

  final _principalCtrl = TextEditingController();
  final _feeCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();

  String? _toAccountId;
  late DateTime _occurredAt;

  TransactionPreview? _preview;
  bool _previewing = false;
  bool _committing = false;
  String? _pendingOpId;
  String? _inlineError;
  String? _principalLimitError;

  @override
  void initState() {
    super.initState();
    _occurredAt = DateTime.now();
    _noteCtrl.text = '${widget.original.displayTitle} 退款';
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _occurredAt = _initialRefundTime();
      _loadContext();
    });
  }

  DateTime _initialRefundTime() {
    final ctrl = LedgerScope.of(context);
    final origTime = DateTime.tryParse(widget.original.occurredAt)?.toLocal();
    if (ctrl.fixedToday != null) {
      final base = LedgerFormat.parseYmd(ctrl.fixedToday!);
      final candidate = DateTime(base.year, base.month, base.day, 12, 0);
      if (origTime != null && candidate.isBefore(origTime)) {
        return origTime.add(const Duration(minutes: 10));
      }
      return candidate;
    }
    final now = DateTime.now();
    if (origTime != null && now.isBefore(origTime)) {
      return origTime;
    }
    return now;
  }

  @override
  void dispose() {
    _principalCtrl.dispose();
    _feeCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadContext() async {
    final ctrl = LedgerScope.of(context);
    setState(() {
      _loadingCtx = true;
      _ctxError = null;
    });
    try {
      final raw = await ctrl.ledger.call('refunds.context', {
        'originalId': widget.original.id,
      });
      final ctx = RefundContextData.fromJson(raw);
      if (!mounted) return;
      setState(() {
        _ctx = ctx;
        _toAccountId =
            ctx.defaultAccountId.isEmpty ? null : ctx.defaultAccountId;
        if (_principalCtrl.text.isEmpty) {
          if (ctx.isForeignPocket &&
              ctx.remainingOriginalPrincipal != null &&
              !ctx.remainingOriginalPrincipal!.isZero) {
            _principalCtrl.text = ctx.remainingOriginalPrincipal!.amount;
          } else if (!ctx.remainingPrincipal.isZero) {
            _principalCtrl.text = ctx.remainingPrincipal.amount;
          }
        }
        _loadingCtx = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _ctxError = e;
        _loadingCtx = false;
      });
    }
  }

  void _invalidatePreview() {
    if (_preview != null || _inlineError != null || _principalLimitError != null) {
      setState(() {
        _preview = null;
        _pendingOpId = null;
        _inlineError = null;
        _principalLimitError = null;
      });
    }
  }

  Future<bool> _runPreview() async {
    final ctrl = LedgerScope.of(context);
    final pText = _principalCtrl.text.trim();
    final fText = _feeCtrl.text.trim();

    if (pText.isEmpty && fText.isEmpty) {
      setState(() => _principalLimitError = '请输入退款本金或退还手续费金额');
      return false;
    }

    setState(() {
      _previewing = true;
      _inlineError = null;
      _principalLimitError = null;
    });

    try {
      final isForeign = _ctx?.isForeignPocket == true;
      final args = <String, dynamic>{
        'originalId': widget.original.id,
        'occurredAt': EasyLedger.timestamp(_occurredAt),
        if (pText.isNotEmpty && isForeign)
          'originalMoney': {
            'amount': pText,
            'currency': _ctx!.originalCurrency!,
          }
        else if (pText.isNotEmpty)
          'principal': {'amount': pText, 'currency': 'CNY'},
        if (fText.isNotEmpty) 'refundFee': {'amount': fText, 'currency': 'CNY'},
        if (_toAccountId != null) 'toAccountId': _toAccountId,
        if (_noteCtrl.text.trim().isNotEmpty) 'note': _noteCtrl.text.trim(),
      };
      final raw = await ctrl.ledger.call('refunds.preview', args);
      if (!mounted) return false;
      final pv = TransactionPreview.fromJson(raw);
      setState(() {
        _preview = pv;
        _pendingOpId = null;
      });
      return pv.canCommit;
    } on LedgerException catch (e) {
      if (!mounted) return false;
      if (e.code == 'REFUND_LIMIT_EXCEEDED') {
        final rp = (e.details['remainingPrincipal'] as Map?)?['amount'];
        final rf = (e.details['remainingFee'] as Map?)?['amount'];
        setState(() {
          _principalLimitError =
              '超出可退限额：剩余可退本金 ¥${rp ?? '0.00'}，剩余可退手续费 ¥${rf ?? '0.00'}';
        });
      } else {
        setState(() => _inlineError = LedgerFormat.friendlyError(e));
      }
      return false;
    } catch (e) {
      if (!mounted) return false;
      setState(() => _inlineError = e.toString());
      return false;
    } finally {
      if (mounted) setState(() => _previewing = false);
    }
  }

  Future<void> _saveDirectly() async {
    if (_committing || _previewing) return;
    if (_preview == null || !_preview!.canCommit) {
      final ok = await _runPreview();
      if (!ok || !mounted || _preview == null) return;
    }
    await _commit();
  }

  Future<void> _commit() async {
    if (_preview == null || _committing) return;
    final ctrl = LedgerScope.of(context);
    _pendingOpId ??= EasyLedger.operationId();
    setState(() {
      _committing = true;
      _inlineError = null;
    });
    try {
      final raw = await ctrl.ledger.call('refunds.commit', {
        'previewId': _preview!.previewId,
        'operationId': _pendingOpId!,
      });
      final saved = TransactionRecord.fromJson(raw);
      await ctrl.refreshAll();
      if (!mounted) return;
      Navigator.of(context).pop(saved);
    } on LedgerException catch (e) {
      if (!mounted) return;
      if (e.code == 'PREVIEW_EXPIRED') {
        setState(() {
          _preview = null;
          _pendingOpId = null;
          _inlineError = '预览已过期，请点击“预览退款影响”后重新确认。';
        });
      } else if (e.code == 'REFUND_LIMIT_EXCEEDED') {
        final rp = (e.details['remainingPrincipal'] as Map?)?['amount'];
        final rf = (e.details['remainingFee'] as Map?)?['amount'];
        setState(() {
          _preview = null;
          _principalLimitError =
              '超出剩余可退额度（本金 ¥${rp ?? '0.00'}，手续费 ¥${rf ?? '0.00'}）';
        });
      } else {
        setState(() => _inlineError = LedgerFormat.friendlyError(e));
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _inlineError = e.toString());
    } finally {
      if (mounted) setState(() => _committing = false);
    }
  }

  Future<void> _pickDateTime() async {
    final pickedDate = await showDatePicker(
      context: context,
      initialDate: _occurredAt,
      firstDate: DateTime(2000),
      lastDate: DateTime(2035),
      locale: const Locale('zh', 'CN'),
    );
    if (pickedDate == null || !mounted) return;
    final pickedTime = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_occurredAt),
    );
    if (!mounted) return;
    final t = pickedTime ?? TimeOfDay.fromDateTime(_occurredAt);
    setState(() {
      _occurredAt = DateTime(
        pickedDate.year,
        pickedDate.month,
        pickedDate.day,
        t.hour,
        t.minute,
      );
    });
    _invalidatePreview();
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final lc = context.ledgerColors;
    final cs = Theme.of(context).colorScheme;
    final isPrepaidPurchase = widget.original.type == 'prepaid_purchase';

    final candidateWallets = (ctrl.wallets?.items ?? const <WalletItem>[])
        .where((w) => isPrepaidPurchase
            ? w.accountId == widget.original.fromAccountId
            : !w.prepaid)
        .toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('发起退款'),
        automaticallyImplyLeading: true,
      ),
      body: _loadingCtx
          ? const LoadingStateView(message: '正在读取可退额度...')
          : _ctxError != null
              ? ErrorStateCard(error: _ctxError!, onRetry: _loadContext)
              : ListView(
                  padding: const EdgeInsets.all(20),
                  children: [
                    // Original transaction & remaining refundable quota card
                    Card(
                      color: lc.refundContainer.withValues(alpha: 0.55),
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(Icons.replay_rounded, color: lc.refund, size: 19),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    '原交易：${widget.original.displayTitle}',
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w700, fontSize: 14.5),
                                  ),
                                ),
                                TagBadge(
                                  text: LedgerFormat.txTypeLabel(widget.original.type),
                                  color: lc.refund,
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                Expanded(
                                  child: _QuotaItem(
                                    label: _ctx!.isForeignPocket
                                        ? '剩余可退 (${_ctx!.originalCurrency})'
                                        : '剩余可退本金',
                                    money: _ctx!.isForeignPocket &&
                                            _ctx!.remainingOriginalPrincipal !=
                                                null
                                        ? _ctx!.remainingOriginalPrincipal!
                                        : _ctx!.remainingPrincipal,
                                    color: lc.refund,
                                  ),
                                ),
                                Expanded(
                                  child: _QuotaItem(
                                    label: _ctx!.isForeignPocket
                                        ? '已退 (${_ctx!.originalCurrency})'
                                        : '已退本金',
                                    money: _ctx!.isForeignPocket &&
                                            _ctx!.refundedOriginalPrincipal !=
                                                null
                                        ? _ctx!.refundedOriginalPrincipal!
                                        : _ctx!.refundedPrincipal,
                                    color: lc.textSecondary,
                                  ),
                                ),
                                if (!_ctx!.remainingFee.isZero ||
                                    !_ctx!.refundedFee.isZero)
                                  Expanded(
                                    child: _QuotaItem(
                                      label: '剩余可退手续费',
                                      money: _ctx!.remainingFee,
                                      color: lc.warning,
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 18),

                    // Principal refund amount
                    AmountTextField(
                      controller: _principalCtrl,
                      onChanged: (_) => _invalidatePreview(),
                      maxDecimals: _ctx!.isForeignPocket
                          ? _ctx!.originalDigits
                          : 2,
                      labelText: _ctx!.isForeignPocket
                          ? '退还本金 (${_ctx!.originalCurrency})'
                          : '退还本金',
                      hintText: '0.00',
                      prefixText: _ctx!.isForeignPocket
                          ? '${LedgerFormat.currencySymbol(_ctx!.originalCurrency!).trim()} '
                          : '¥ ',
                      helperText: _ctx!.isForeignPocket &&
                              _ctx!.remainingOriginalPrincipal != null
                          ? '最大可退 ${LedgerFormat.money(_ctx!.remainingOriginalPrincipal!.amount, currency: _ctx!.originalCurrency!, digits: _ctx!.originalDigits)}（折合 ${LedgerFormat.money(_ctx!.remainingPrincipal.amount)}）'
                          : '最大可退 ${LedgerFormat.money(_ctx!.remainingPrincipal.amount)}',
                      errorText: _principalLimitError,
                      suffixIcon: TextButton(
                        onPressed: () {
                          _principalCtrl.text = _ctx!.isForeignPocket &&
                                  _ctx!.remainingOriginalPrincipal != null
                              ? _ctx!.remainingOriginalPrincipal!.amount
                              : _ctx!.remainingPrincipal.amount;
                          _invalidatePreview();
                        },
                        child: const Text('全额'),
                      ),
                    ),

                    if (!_ctx!.remainingFee.isZero) ...[
                      const SizedBox(height: 14),
                      AmountTextField(
                        controller: _feeCtrl,
                        onChanged: (_) => _invalidatePreview(),
                        labelText: '退还手续费',
                        hintText: '0.00',
                        prefixText: '¥ ',
                        helperText:
                            '最大可退 ${LedgerFormat.money(_ctx!.remainingFee.amount)}',
                      ),
                    ],

                    const SizedBox(height: 14),
                    AnchoredDropdownField<String>(
                      value: _toAccountId == null &&
                              widget.original.fromAccountId == null
                          ? '__none__'
                          : (candidateWallets
                                  .any((w) => w.accountId == _toAccountId)
                              ? _toAccountId
                              : null),
                      enabled: !isPrepaidPurchase,
                      decoration: InputDecoration(
                        labelText: isPrepaidPurchase
                            ? '退回不可提现余额账户（原路锁定）'
                            : '退款收款账户',
                      ),
                      options: [
                        if (widget.original.fromAccountId == null &&
                            !isPrepaidPurchase)
                          const AnchoredOption(
                            value: '__none__',
                            label: '不关联账户（不入账任何钱包）',
                          ),
                        ...candidateWallets.map(
                          (w) => AnchoredOption(
                            value: w.accountId,
                            label:
                                '${w.name}（余额 ${LedgerFormat.money(w.balance.amount)}）',
                          ),
                        ),
                      ],
                      onChanged: isPrepaidPurchase
                          ? null
                          : (v) {
                              setState(
                                () => _toAccountId = v == '__none__' ? null : v,
                              );
                              _invalidatePreview();
                            },
                    ),

                    const SizedBox(height: 14),
                    ListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                        side: BorderSide(color: lc.borderSubtle),
                      ),
                      leading: const Icon(Icons.schedule_rounded),
                      title: const Text('退款发生时间'),
                      subtitle: Text(
                        '${LedgerFormat.dateYmd(_occurredAt)} ${LedgerFormat.shortTime(EasyLedger.timestamp(_occurredAt))}',
                      ),
                      trailing: const Icon(Icons.edit_calendar_rounded, size: 18),
                      onTap: _pickDateTime,
                    ),

                    const SizedBox(height: 14),
                    TextField(
                      controller: _noteCtrl,
                      onChanged: (_) => _invalidatePreview(),
                      maxLines: 2,
                      decoration: const InputDecoration(labelText: '备注'),
                    ),

                    if (_inlineError != null) ...[
                      const SizedBox(height: 14),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: lc.expenseContainer,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.error_outline_rounded,
                                color: lc.expense, size: 18),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _inlineError!,
                                style: TextStyle(color: lc.expense, fontSize: 13),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],

                    // Preview Card
                    if (_preview != null) ...[
                      const SizedBox(height: 18),
                      Card(
                        color: cs.primary.withValues(alpha: 0.05),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                          side: BorderSide(color: cs.primary.withValues(alpha: 0.35)),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(Icons.verified_outlined,
                                      color: cs.primary, size: 18),
                                  const SizedBox(width: 6),
                                  Text(
                                    '退款入账预览（确认前核对）',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w700,
                                      color: cs.primary,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              for (final ch in _preview!.accountChanges)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 6),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          ctrl.accountDisplayName(ch.accountId),
                                          style: const TextStyle(fontSize: 13.5),
                                        ),
                                      ),
                                      MoneyText(
                                        ch.delta.amount,
                                        showPlus: true,
                                        color: ch.delta.isPositive
                                            ? lc.income
                                            : lc.expense,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 14,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              for (final pch in _preview!.pocketChanges)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 6),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          '${ctrl.walletById(pch.walletId)?.name ?? '钱包'} · ${pch.currency}',
                                          style: const TextStyle(fontSize: 13.5),
                                        ),
                                      ),
                                      MoneyText(
                                        pch.delta.amount,
                                        currency: pch.currency,
                                        digits: ctrl
                                                .currencyByCode(pch.currency)
                                                ?.digits ??
                                            LedgerFormat.defaultDigits(
                                                pch.currency),
                                        customSymbol:
                                            LedgerFormat.currencySymbol(
                                                    pch.currency)
                                                .trim(),
                                        showPlus: true,
                                        color: pch.delta.isPositive
                                            ? lc.income
                                            : lc.expense,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 14,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              const Divider(height: 18),
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '资金收支变化：${LedgerFormat.money(_preview!.reportImpact.cash.expenseDelta.amount, showPlus: true)}',
                                    style: TextStyle(
                                        fontSize: 12.5,
                                        color: lc.textSecondary),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    '实际消费变化：${LedgerFormat.money(_preview!.reportImpact.consumption.expenseDelta.amount, showPlus: true)}',
                                    style: TextStyle(
                                        fontSize: 12.5,
                                        color: lc.textSecondary),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],

                    const SizedBox(height: 20),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _previewing || _committing ? null : _runPreview,
                            icon: _previewing
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(strokeWidth: 2),
                                  )
                                : const Icon(Icons.preview_rounded, size: 18),
                            label: Text(_preview == null ? '预览退款影响' : '重新预览'),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: _committing || _previewing
                                ? null
                                : _saveDirectly,
                            icon: _committing
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Icon(Icons.check_rounded, size: 18),
                            label: const Text('确认退款'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
    );
  }
}

class _QuotaItem extends StatelessWidget {
  final String label;
  final MoneyValue money;
  final Color color;

  const _QuotaItem({
    required this.label,
    required this.money,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final lc = context.ledgerColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(fontSize: 11.5, color: lc.textSecondary)),
        const SizedBox(height: 3),
        MoneyText(
          money.amount,
          currency: money.currency,
          color: color,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        ),
      ],
    );
  }
}
