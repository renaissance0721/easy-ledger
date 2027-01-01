import 'package:easy_ledger/easy_ledger.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../models/ledger_models.dart';
import '../state/ledger_controller.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../widgets/amount_text_field.dart';
import '../widgets/anchored_dropdown.dart';
import '../widgets/app_toast.dart';
import '../widgets/category_icon_grid.dart';
import '../widgets/currency_rate_dialog.dart';
import '../widgets/money_text.dart';
import '../widgets/numeric_keypad.dart';
import '../widgets/state_views.dart';

/// Redesigned Dual-Platform Quick Transaction Form:
/// - Windows (>= 820px): Left ~42% transaction details & preview, Right ~58% scrollable CategoryIconGrid.
/// - Android / Narrow (< 820px): 4-column CategoryIconGrid with inline sub-categories + bottom numeric keypad.
/// - Category + Note core flow (independent title, merchant, tags removed; legacy draft fields preserved on edit).
/// - Supports ordinary Expense/Income, Foreign Currency (`originalMoney` + `rates.*`), Pending Expense (`pending.create`),
///   Merchant Top-up, Transfer, and Balance Adjustment.
class TransactionFormPage extends StatefulWidget {
  final TransactionRecord? editingTransaction;
  final Json? initialDraft;
  final List<String> needsInputFields;
  final String? initialType;
  final bool initialAsPending;

  const TransactionFormPage({
    super.key,
    this.editingTransaction,
    this.initialDraft,
    this.needsInputFields = const [],
    this.initialType,
    this.initialAsPending = false,
  });

  @override
  State<TransactionFormPage> createState() => _TransactionFormPageState();
}

class _TransactionFormPageState extends State<TransactionFormPage> {
  // Supported form types: expense, income, merchant_topup, transfer, adjustment
  late String _type;
  late DateTime _occurredAt;
  bool _isPendingMode = false;

  String? _fromAccountId;
  String? _toAccountId;
  String? _accountId; // for adjustment
  String? _paymentChannelId; // optional; null => 账户直付（默认）
  bool _showAllExpenseAccounts = false;
  String? _categoryId;
  String _ledgerId = 'ledger_daily';
  final Set<String> _linkedLedgerIds = {};

  // Currency & FX (for expense / income / prepaid_purchase / merchant_topup / pending)
  String _currencyCode = 'CNY';
  bool _settleInOriginalCurrency = false;
  bool _topupCreditInOriginalCurrency = true;
  bool _showCustomRateField = false;
  RateQuote? _cachedQuote;
  bool _fetchingRate = false;
  bool _pendingUnpriced = false;
  bool _showRateRequiredActions = false;

  // Fee settings for merchant_topup & transfer
  String _feeMode = 'none'; // none | included | additional
  String _feeCategoryId = 'cat_fee';
  bool _inputByPrincipal = false;

  final _amountCtrl = TextEditingController();
  final _cnyOverrideCtrl = TextEditingController(); // optional CNY actual when foreign currency
  final _rateCtrl = TextEditingController();
  final _feeAmountCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();
  final _noteFocus = FocusNode();
  final _cnyFocus = FocusNode();

  late KeypadCalculator _keypad;
  bool get _usingSystemKeyboard => _noteFocus.hasFocus || _cnyFocus.hasFocus;

  void _updateKeyboard() {
    if (mounted) setState(() {});
  }

  String? _templateId;
  List<String> _needsInput = const [];
  bool _showQuickAiMock = false;

  TransactionPreview? _preview;
  bool _previewStale = false;
  bool _previewing = false;
  bool _committing = false;
  String? _pendingOperationId;
  String? _bannerError;
  Map<String, String> _fieldErrors = const {};
  int _previewSeq = 0;

  bool get _isEditing => widget.editingTransaction != null;
  bool get _isEditingSettled =>
      widget.editingTransaction?.isSettledFromPending == true;
  bool get _isForeign => _currencyCode != 'CNY';

  bool _canTogglePending(LedgerController ctrl) {
    if (_type != 'expense') return false;
    final fromW = ctrl.walletByAccountId(_fromAccountId);
    if (fromW?.prepaid == true) return false;
    if (!_isEditing) return true;
    final tx = widget.editingTransaction!;
    if (tx.isDeleted ||
        tx.type != 'expense' ||
        tx.relatedRefunds.isNotEmpty ||
        tx.occurrenceId != null ||
        tx.pocketChanges.isNotEmpty) {
      return false;
    }
    return tx.can('convertToPending') || tx.fromAccountId == null;
  }

  @override
  void initState() {
    super.initState();
    _needsInput = List<String>.from(widget.needsInputFields);
    _type = widget.initialType ?? 'expense';
    _isPendingMode = widget.initialAsPending && !_isEditing && _type == 'expense';
    _occurredAt = DateTime.now();
    _keypad = KeypadCalculator(digits: 2);
    _noteFocus.addListener(_updateKeyboard);
    _cnyFocus.addListener(_updateKeyboard);
    WidgetsBinding.instance.addPostFrameCallback((_) => _initFromSource());
  }

  void _initFromSource() {
    final ctrl = LedgerScope.of(context);
    if (ctrl.fixedToday != null && !_isEditing) {
      final d = LedgerFormat.parseYmd(ctrl.fixedToday!);
      _occurredAt = DateTime(d.year, d.month, d.day, 12, 0);
    }

    final srcDraft = widget.editingTransaction?.draft ?? widget.initialDraft;
    _ledgerId = ctrl.activeLedgerId ?? 'ledger_daily';
    if (widget.editingTransaction != null) {
      _linkedLedgerIds
        ..clear()
        ..addAll(widget.editingTransaction!.linkedLedgerIds);
    }
    if (srcDraft != null) {
      _applyDraft(srcDraft, keepOccurredAt: _isEditing);
    } else {
      _applySmartDefaults(ctrl);
      if (_type == 'merchant_topup') {
        _autoSelectTopupCurrency(ctrl);
      }
    }
    _syncKeypadDigits(ctrl, replaceOnNextDigit: _amountCtrl.text.trim().isNotEmpty);
    setState(() {});
    if (_isForeign) {
      _loadCachedQuote();
    }
  }

  void _syncKeypadDigits(
    LedgerController ctrl, {
    bool replaceOnNextDigit = false,
  }) {
    final digits = ctrl.currencyByCode(_currencyCode)?.digits ?? 2;
    final cur = _amountCtrl.text.trim();
    _keypad = KeypadCalculator(
      digits: digits,
      initial: cur,
      replaceOnNextDigit: replaceOnNextDigit,
    );
  }

  void _applyDraft(Json d, {required bool keepOccurredAt}) {
    _cnyOverrideCtrl.clear();
    _rateCtrl.clear();
    _showCustomRateField = false;
    _pendingUnpriced = false;
    final rawType = (d['type'] ?? 'expense') as String;
    _type = rawType == 'prepaid_purchase' ? 'expense' : rawType;
    if (keepOccurredAt && d['occurredAt'] is String) {
      final parsed = DateTime.tryParse(d['occurredAt'] as String);
      if (parsed != null) _occurredAt = parsed.toLocal();
    }
    _fromAccountId = d['fromAccountId'] as String?;
    _toAccountId = d['toAccountId'] as String?;
    _accountId = d['accountId'] as String?;
    _paymentChannelId = d['paymentChannelId'] as String?;
    _settleInOriginalCurrency =
        d['settleCurrency'] != null && d['settleCurrency'] != 'CNY';
    _topupCreditInOriginalCurrency =
        d['toSettleCurrency'] != null && d['toSettleCurrency'] != 'CNY';
    _categoryId = d['categoryId'] as String?;
    if (d['ledgerId'] is String && (d['ledgerId'] as String).isNotEmpty) {
      _ledgerId = d['ledgerId'] as String;
    }
    _templateId = d['templateId'] as String?;
    _noteCtrl.text = (d['note'] ?? '') as String;

    final orig = MoneyValue.maybeFromJson(d['originalMoney']);
    if (orig != null && orig.currency != 'CNY') {
      _currencyCode = orig.currency;
      _amountCtrl.text = orig.amount;
      final cnyMap = (_type == 'income' ? d['received'] : d['paid']) as Map?;
      if (cnyMap != null) {
        _cnyOverrideCtrl.text = (cnyMap['amount'] ?? '').toString();
      }
      final fx = RateQuote.maybeFromJson(d['fx']);
      if (fx != null && fx.source != 'actual') {
        _rateCtrl.text = fx.rate;
        _showCustomRateField = true;
      }
    } else {
      _currencyCode = 'CNY';
      if (_type == 'income') {
        _amountCtrl.text = ((d['received'] as Map?)?['amount'] ?? '').toString();
      } else if (_type == 'adjustment') {
        _amountCtrl.text = ((d['delta'] as Map?)?['amount'] ?? '').toString();
      } else if (_type == 'merchant_topup' || _type == 'transfer') {
        final fee = d['fee'];
        if (fee is Map) {
          _feeMode = (fee['mode'] ?? 'none') as String;
          _feeCategoryId = (fee['categoryId'] ?? 'cat_fee') as String;
          _feeAmountCtrl.text =
              ((fee['money'] as Map?)?['amount'] ?? '').toString();
        } else {
          _feeMode = 'none';
        }
        if (d['paid'] is Map) {
          _inputByPrincipal = false;
          _amountCtrl.text = ((d['paid'] as Map)['amount'] ?? '').toString();
        } else if (d['principal'] is Map) {
          _inputByPrincipal = true;
          _amountCtrl.text =
              ((d['principal'] as Map)['amount'] ?? '').toString();
        }
      } else {
        _amountCtrl.text = ((d['paid'] as Map?)?['amount'] ?? '').toString();
      }
    }

    final ctrl = LedgerScope.of(context);
    _applySmartDefaults(ctrl, preserveExisting: true);
  }

  void _applySmartDefaults(
    LedgerController ctrl, {
    bool preserveExisting = false,
  }) {
    final wallets = ctrl.wallets?.items ?? const <WalletItem>[];
    final regularWallets = wallets.where((w) => !w.prepaid).toList();
    final prepaidWallets = wallets.where((w) => w.prepaid).toList();
    final cats = ctrl.categories?.items ?? const <CategoryNode>[];

    if (_type == 'expense') {
      final baseWallets = _isPendingMode ? regularWallets : wallets;
      final visibleWallets = _filteredExpenseWallets(ctrl, baseWallets);
      if (!preserveExisting) {
        _fromAccountId ??= visibleWallets.firstOrNull?.accountId ??
            baseWallets.firstOrNull?.accountId;
      }
      if (_isPendingMode &&
          (_fromAccountId == null ||
              (ctrl.walletByAccountId(_fromAccountId)?.prepaid ?? false))) {
        _fromAccountId = visibleWallets.firstOrNull?.accountId ??
            regularWallets.firstOrNull?.accountId;
      }
      if (!preserveExisting || _categoryId == null) {
        _categoryId ??= cats
            .where((c) =>
                c.kind == 'expense' &&
                c.id != 'cat_topup' &&
                c.id != 'cat_fee')
            .firstOrNull
            ?.id;
      }
      // After resolving initial category, ensure default expense wallet is visible under it.
      if (!preserveExisting && _fromAccountId != null) {
        final afterVisible = _filteredExpenseWallets(ctrl, baseWallets);
        if (afterVisible.isNotEmpty &&
            !afterVisible.any((w) => w.accountId == _fromAccountId)) {
          _fromAccountId = afterVisible.first.accountId;
        }
      }
    } else if (_type == 'income') {
      if (!preserveExisting) {
        _toAccountId ??= regularWallets.firstOrNull?.accountId;
      }
      if (!preserveExisting || _categoryId == null) {
        _categoryId ??= cats.where((c) => c.kind == 'income').firstOrNull?.id;
      }
    } else if (_type == 'merchant_topup') {
      if (!preserveExisting) {
        _fromAccountId ??= regularWallets.firstOrNull?.accountId;
      }
      if (!preserveExisting || _toAccountId == null) {
        _toAccountId ??= prepaidWallets.firstOrNull?.accountId;
      }
      if (!preserveExisting || _categoryId == null) {
        _categoryId = cats.any((c) => c.id == 'cat_topup')
            ? 'cat_topup'
            : cats.where((c) => c.kind == 'expense').firstOrNull?.id;
      }
    } else if (_type == 'transfer') {
      if (!preserveExisting || _fromAccountId == null) {
        _fromAccountId ??= regularWallets.firstOrNull?.accountId;
      }
      if (!preserveExisting || _toAccountId == null) {
        _toAccountId ??= regularWallets
            .where((w) => w.accountId != _fromAccountId)
            .firstOrNull
            ?.accountId;
      }
    } else if (_type == 'adjustment') {
      if (!preserveExisting || _accountId == null) {
        _accountId ??= wallets.firstOrNull?.accountId;
      }
    }
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    _cnyOverrideCtrl.dispose();
    _rateCtrl.dispose();
    _feeAmountCtrl.dispose();
    _noteCtrl.dispose();
    _noteFocus.dispose();
    _cnyFocus.dispose();
    super.dispose();
  }

  void _markDirty() {
    if (_preview != null ||
        _bannerError != null ||
        _fieldErrors.isNotEmpty ||
        _showRateRequiredActions) {
      setState(() {
        _previewStale = _preview != null;
        _preview = null;
        _pendingOperationId = null;
        _bannerError = null;
        _fieldErrors = const {};
        _showRateRequiredActions = false;
      });
    }
  }

  void _switchType(String next) {
    if (_type == next || _isEditingSettled) return;
    final ctrl = LedgerScope.of(context);
    setState(() {
      _type = next;
      if (next != 'expense') {
        _isPendingMode = false;
        _pendingUnpriced = false;
      }
      if (!['expense', 'income', 'merchant_topup'].contains(next)) {
        _currencyCode = 'CNY';
        _settleInOriginalCurrency = false;
        _topupCreditInOriginalCurrency = true;
        _cnyOverrideCtrl.clear();
        _rateCtrl.clear();
        _pendingUnpriced = false;
      }
      if (next == 'transfer' || next == 'adjustment') {
        _paymentChannelId = null;
      }
      _categoryId = null;
      _feeMode = 'none';
      _feeAmountCtrl.clear();
      _inputByPrincipal = false;

      if (next == 'merchant_topup') {
        final fromW = ctrl.walletByAccountId(_fromAccountId);
        if (fromW == null || fromW.prepaid) _fromAccountId = null;
        final toW = ctrl.walletByAccountId(_toAccountId);
        if (toW == null || !toW.prepaid) _toAccountId = null;
      } else if (next == 'transfer') {
        final fromW = ctrl.walletByAccountId(_fromAccountId);
        if (fromW == null || fromW.prepaid) _fromAccountId = null;
        final toW = ctrl.walletByAccountId(_toAccountId);
        if (toW == null || toW.prepaid) _toAccountId = null;
      } else if (next == 'income') {
        final toW = ctrl.walletByAccountId(_toAccountId);
        if (toW == null || toW.prepaid) _toAccountId = null;
      }
      _applySmartDefaults(ctrl, preserveExisting: true);
      if (next == 'merchant_topup') {
        _autoSelectTopupCurrency(ctrl);
      }
      _syncSettlePocketDefault(ctrl);
      _syncKeypadDigits(ctrl);
      _preview = null;
      _previewStale = false;
      _pendingOperationId = null;
      _bannerError = null;
      _fieldErrors = const {};
      _showRateRequiredActions = false;
    });
  }

  Future<void> _loadCachedQuote() async {
    if (!_isForeign) return;
    final ctrl = LedgerScope.of(context);
    final code = _currencyCode;
    final day = LedgerFormat.dateYmd(_occurredAt);
    try {
      final cached = await ctrl.getCachedRate(code, date: day);
      if (mounted && _currencyCode == code) {
        setState(() => _cachedQuote = cached);
      }
      final latest = await ctrl.ensureLatestRate(code, date: day);
      if (mounted && _currencyCode == code && latest != null) {
        setState(() => _cachedQuote = latest);
      }
    } catch (_) {}
  }

  Future<void> _refreshOnlineRate() async {
    if (!_isForeign || _fetchingRate) return;
    final ctrl = LedgerScope.of(context);
    setState(() {
      _fetchingRate = true;
      _bannerError = null;
    });
    try {
      final q = await ctrl.refreshRate(
        _currencyCode,
        date: LedgerFormat.dateYmd(_occurredAt),
      );
      if (!mounted) return;
      setState(() {
        _cachedQuote = q;
        _fetchingRate = false;
      });
      _markDirty();
      AppToast.show(context, '已获取汇率 1 $_currencyCode = ${q.rate} CNY');
    } catch (e) {
      await _loadCachedQuote();
      if (!mounted) return;
      setState(() {
        _fetchingRate = false;
        _bannerError = LedgerFormat.friendlyError(e);
      });
    }
  }

  /// Builds `transactions.preview` payload; preserves hidden legacy fields when editing.
  Json _buildPreviewPayload() {
    final amountText = _amountCtrl.text.trim();
    final noteText = _noteCtrl.text.trim();

    if (_isEditingSettled) {
      // Settled pending transaction: ONLY category & note may change; keep exact original draft.
      final base = Map<String, dynamic>.from(widget.editingTransaction!.draft);
      base['categoryId'] = _categoryId;
      if (noteText.isEmpty) {
        base.remove('note');
      } else {
        base['note'] = noteText;
      }
      return {
        ...base,
        'id': widget.editingTransaction!.id,
        'expectedVersion': widget.editingTransaction!.version,
      };
    }

    // Preserve hidden legacy title/merchant/tags when editing an old transaction.
    final legacy = widget.editingTransaction?.draft;
    final payload = <String, dynamic>{
      'type': _type,
      'occurredAt': EasyLedger.timestamp(_occurredAt),
      'ledgerId': _ledgerId,
      if (_linkedLedgerIds.isNotEmpty || _isEditing)
        'linkedLedgerIds':
            (_linkedLedgerIds.where((id) => id != _ledgerId).toList()..sort()),
      if (noteText.isNotEmpty) 'note': noteText,
      if (_templateId != null) 'templateId': _templateId,
      if (legacy != null && legacy['title'] != null) 'title': legacy['title'],
      if (legacy != null && legacy['merchant'] != null)
        'merchant': legacy['merchant'],
      if (legacy != null && legacy['tags'] != null) 'tags': legacy['tags'],
    };

    if (_isEditing) {
      payload['id'] = widget.editingTransaction!.id;
      payload['expectedVersion'] = widget.editingTransaction!.version;
    }

    if (_type == 'expense') {
      if (_fromAccountId != null) payload['fromAccountId'] = _fromAccountId;
      if (_paymentChannelId != null) {
        payload['paymentChannelId'] = _paymentChannelId;
      }
      if (_categoryId != null) payload['categoryId'] = _categoryId;
      if (_isForeign) {
        if (_settleInOriginalCurrency && _fromAccountId != null) {
          payload['settleCurrency'] = _currencyCode;
        }
        if (amountText.isNotEmpty) {
          payload['originalMoney'] = {
            'currency': _currencyCode,
            'amount': amountText,
          };
        }
        if (_cnyOverrideCtrl.text.trim().isNotEmpty) {
          payload['paid'] = {
            'currency': 'CNY',
            'amount': _cnyOverrideCtrl.text.trim(),
          };
        } else if (_rateCtrl.text.trim().isNotEmpty) {
          payload['rate'] = _rateCtrl.text.trim();
        }
      } else if (amountText.isNotEmpty) {
        payload['paid'] = {'amount': amountText, 'currency': 'CNY'};
      }
    } else if (_type == 'income') {
      if (_toAccountId != null) payload['toAccountId'] = _toAccountId;
      if (_paymentChannelId != null) {
        payload['paymentChannelId'] = _paymentChannelId;
      }
      if (_categoryId != null) payload['categoryId'] = _categoryId;
      if (_isForeign) {
        if (_settleInOriginalCurrency && _toAccountId != null) {
          payload['settleCurrency'] = _currencyCode;
        }
        if (amountText.isNotEmpty) {
          payload['originalMoney'] = {
            'currency': _currencyCode,
            'amount': amountText,
          };
        }
        if (_cnyOverrideCtrl.text.trim().isNotEmpty) {
          payload['received'] = {
            'currency': 'CNY',
            'amount': _cnyOverrideCtrl.text.trim(),
          };
        } else if (_rateCtrl.text.trim().isNotEmpty) {
          payload['rate'] = _rateCtrl.text.trim();
        }
      } else if (amountText.isNotEmpty) {
        payload['received'] = {'amount': amountText, 'currency': 'CNY'};
      }
    } else if (_type == 'merchant_topup' || _type == 'transfer') {
      if (_fromAccountId != null) payload['fromAccountId'] = _fromAccountId;
      if (_toAccountId != null) payload['toAccountId'] = _toAccountId;
      if (_type == 'merchant_topup' && _paymentChannelId != null) {
        payload['paymentChannelId'] = _paymentChannelId;
      }
      if (_type == 'merchant_topup' && _categoryId != null) {
        payload['categoryId'] = _categoryId;
      }
      if (_type == 'merchant_topup' && _isForeign) {
        if (_settleInOriginalCurrency && _fromAccountId != null) {
          payload['settleCurrency'] = _currencyCode;
        }
        if (_topupCreditInOriginalCurrency && _toAccountId != null) {
          payload['toSettleCurrency'] = _currencyCode;
        }
        if (amountText.isNotEmpty) {
          payload['originalMoney'] = {
            'currency': _currencyCode,
            'amount': amountText,
          };
        }
        if (_cnyOverrideCtrl.text.trim().isNotEmpty) {
          payload['paid'] = {
            'currency': 'CNY',
            'amount': _cnyOverrideCtrl.text.trim(),
          };
        } else if (_rateCtrl.text.trim().isNotEmpty) {
          payload['rate'] = _rateCtrl.text.trim();
        }
      } else if (amountText.isNotEmpty) {
        if (_inputByPrincipal) {
          payload['principal'] = {'amount': amountText, 'currency': 'CNY'};
        } else {
          payload['paid'] = {'amount': amountText, 'currency': 'CNY'};
        }
      }
      if (_feeMode != 'none') {
        payload['fee'] = {
          'mode': _feeMode,
          'money': {'amount': _feeAmountCtrl.text.trim(), 'currency': 'CNY'},
          'categoryId': _feeCategoryId,
        };
      } else {
        payload['fee'] = {'mode': 'none'};
      }
    } else if (_type == 'adjustment') {
      if (_accountId != null) payload['accountId'] = _accountId;
      if (amountText.isNotEmpty) {
        payload['delta'] = {'amount': amountText, 'currency': 'CNY'};
      }
    }

    return payload;
  }

  /// Creates a pending charge directly via `pending.create`, or converts an
  /// edited posted expense into a pending charge via `transactions.convertToPending`.
  Future<void> _submitPending() async {
    if (_committing) return;
    final ctrl = LedgerScope.of(context);
    final amt = _amountCtrl.text.trim();
    if (!_isEditingSettled && amt.isEmpty) {
      setState(() {
        _fieldErrors = {'amount': '请输入金额'};
        _bannerError = '请输入预计扣款或原币金额';
      });
      return;
    }
    if (_fromAccountId == null || _categoryId == null) {
      setState(() => _bannerError = '请选择可提现余额账户与支出分类');
      return;
    }

    if (_isEditing) {
      final tx = widget.editingTransaction!;
      final isSettled = _isEditingSettled;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(isSettled ? '退回待扣款？' : '转为待扣款？'),
          content: Text(
            [
              isSettled
                  ? '保存后将撤销该笔实扣入账、回补账户余额，并将订单恢复为「待扣款」状态（同时保留当前分类与备注）。'
                  : '保存后将回补账户余额，并按当前信息移入「待扣款」列表（可用余额不变），同时从收支统计中移除。',
              if (tx.linkedLedgerIds.isNotEmpty)
                '注：该交易原有的 ${tx.linkedLedgerIds.length} 个跨账本关联将在转为待扣款后清除。',
            ].join('\n\n'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(isSettled ? '确认退回' : '确认转换'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;

      _pendingOperationId ??= EasyLedger.operationId();
      setState(() {
        _committing = true;
        _bannerError = null;
        _fieldErrors = const {};
      });
      try {
        final overrides = <String, dynamic>{
          'categoryId': _categoryId!,
          'note': _noteCtrl.text.trim(),
        };
        if (!isSettled) {
          overrides['ledgerId'] = _ledgerId;
          overrides['fromAccountId'] = _fromAccountId!;
          overrides['orderedAt'] = EasyLedger.timestamp(_occurredAt);
          if (_isForeign) {
            overrides['originalMoney'] = {
              'currency': _currencyCode,
              'amount': amt,
            };
            if (_pendingUnpriced) {
              overrides['unpriced'] = true;
            } else if (_cnyOverrideCtrl.text.trim().isNotEmpty) {
              overrides['estimatedPaid'] = {
                'currency': 'CNY',
                'amount': _cnyOverrideCtrl.text.trim(),
              };
            } else if (_rateCtrl.text.trim().isNotEmpty) {
              overrides['rate'] = _rateCtrl.text.trim();
            }
          } else {
            overrides['originalMoney'] = null;
            overrides['estimatedPaid'] = {'currency': 'CNY', 'amount': amt};
          }
        }
        final converted = await ctrl.convertTransactionToPending(
          id: tx.id,
          expectedVersion: tx.version,
          overrides: overrides,
          operationId: _pendingOperationId,
        );
        if (!mounted) return;
        Navigator.of(context).pop(converted);
      } catch (e) {
        if (!mounted) return;
        setState(() => _bannerError = LedgerFormat.friendlyError(e));
      } finally {
        if (mounted) setState(() => _committing = false);
      }
      return;
    }

    _pendingOperationId ??= EasyLedger.operationId();
    setState(() {
      _committing = true;
      _bannerError = null;
      _fieldErrors = const {};
    });

    try {
      final args = <String, dynamic>{
        'operationId': _pendingOperationId!,
        'ledgerId': _ledgerId,
        'fromAccountId': _fromAccountId!,
        'categoryId': _categoryId!,
        'orderedAt': EasyLedger.timestamp(_occurredAt),
        if (_noteCtrl.text.trim().isNotEmpty) 'note': _noteCtrl.text.trim(),
      };
      if (_isForeign) {
        args['originalMoney'] = {'currency': _currencyCode, 'amount': amt};
        if (_pendingUnpriced) {
          args['unpriced'] = true;
        } else if (_cnyOverrideCtrl.text.trim().isNotEmpty) {
          args['estimatedPaid'] = {
            'currency': 'CNY',
            'amount': _cnyOverrideCtrl.text.trim(),
          };
        } else if (_rateCtrl.text.trim().isNotEmpty) {
          args['rate'] = _rateCtrl.text.trim();
        }
      } else {
        args['estimatedPaid'] = {'currency': 'CNY', 'amount': amt};
      }

      final created = await ctrl.createPending(args);
      if (!mounted) return;
      Navigator.of(context).pop(created);
    } catch (e) {
      if (!mounted) return;
      setState(() => _bannerError = LedgerFormat.friendlyError(e));
    } finally {
      if (mounted) setState(() => _committing = false);
    }
  }

  Future<bool> _runPreview() async {
    final ctrl = LedgerScope.of(context);
    final seq = ++_previewSeq;

    final amt = _amountCtrl.text.trim();
    if (amt.isEmpty) {
      setState(() {
        _fieldErrors = {'amount': '请输入金额'};
        _bannerError = '请填写有效的交易金额';
      });
      return false;
    }
    final digits = ctrl.currencyByCode(_currencyCode)?.digits ?? 2;
    final decPattern = digits == 0 ? '' : '(?:\\.\\d{1,$digits})?';
    final pattern = _type == 'adjustment'
        ? RegExp('^-?\\d{1,12}(?:\\.\\d{1,2})?\$')
        : RegExp('^\\d{1,12}$decPattern\$');
    if (!pattern.hasMatch(amt)) {
      setState(() {
        _fieldErrors = {
          'amount': _type == 'adjustment'
              ? '请输入十进制校正差额（可带负号，最多两位小数）'
              : '请输入合法正数金额（最多 $digits 位小数）',
        };
      });
      return false;
    }

    setState(() {
      _previewing = true;
      _bannerError = null;
      _fieldErrors = const {};
      _showRateRequiredActions = false;
    });

    try {
      final payload = _buildPreviewPayload();
      final raw = await ctrl.ledger.call('transactions.preview', payload);
      if (!mounted || seq != _previewSeq) return false;
      setState(() {
        _preview = TransactionPreview.fromJson(raw);
        _previewStale = false;
        _pendingOperationId = null;
      });
      return true;
    } on LedgerException catch (e) {
      if (!mounted || seq != _previewSeq) return false;
      final fe = <String, String>{};
      final rawField = e.details['field'];
      if (rawField is String) fe[rawField] = e.message;
      setState(() {
        _preview = null;
        _fieldErrors = fe;
        _bannerError = LedgerFormat.friendlyError(e);
        _showRateRequiredActions = e.code == 'RATE_REQUIRED';
      });
      return false;
    } catch (e) {
      if (!mounted || seq != _previewSeq) return false;
      setState(() => _bannerError = e.toString());
      return false;
    } finally {
      if (mounted && seq == _previewSeq) {
        setState(() => _previewing = false);
      }
    }
  }

  Future<void> _commit() async {
    if (_preview == null || !_preview!.canCommit || _committing) return;
    final ctrl = LedgerScope.of(context);
    _pendingOperationId ??= EasyLedger.operationId();
    setState(() {
      _committing = true;
      _bannerError = null;
    });
    try {
      final req = <String, dynamic>{
        'previewId': _preview!.previewId,
        'operationId': _pendingOperationId!,
        if (_isEditing) 'expectedVersion': widget.editingTransaction!.version,
      };
      final raw = await ctrl.ledger.call('transactions.commit', req);
      final saved = TransactionRecord.fromJson(raw);
      await ctrl.refreshAll();
      if (!mounted) return;
      Navigator.of(context).pop(saved);
    } on LedgerException catch (e) {
      if (!mounted) return;
      if (e.code == 'PREVIEW_EXPIRED') {
        setState(() {
          _preview = null;
          _previewStale = true;
          _pendingOperationId = null;
          _bannerError = '预览已过期或账本数据变动，请重新预览确认金额后再保存。';
        });
      } else {
        setState(() => _bannerError = LedgerFormat.friendlyError(e));
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _bannerError = e.toString());
    } finally {
      if (mounted) setState(() => _committing = false);
    }
  }

  /// Direct save: automatically previews & validates when needed, then commits immediately.
  Future<void> _saveDirectly() async {
    if (_committing || _previewing) return;
    if (_isPendingMode) {
      await _submitPending();
      return;
    }
    if (_preview == null || _previewStale || !_preview!.canCommit) {
      final ok = await _runPreview();
      if (!ok || !mounted || _preview == null || !_preview!.canCommit) return;
    }
    await _commit();
  }

  Future<void> _mobileSubmitFlow() async {
    await _saveDirectly();
  }

  Future<void> _pickDateTime() async {
    if (_isEditingSettled) return;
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
    _markDirty();
    if (_isForeign) _loadCachedQuote();
  }

  Future<void> _pickCurrency() async {
    if (_isEditingSettled) return;
    final ctrl = LedgerScope.of(context);
    final chosen = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          children: [
            Row(
              children: [
                const Text(
                  '选择标价币种',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
                const Spacer(),
                TextButton.icon(
                  onPressed: () async {
                    Navigator.of(ctx).pop();
                    await CurrencyRateManagerDialog.show(context);
                  },
                  icon: const Icon(Icons.settings_outlined, size: 16),
                  label: const Text('管理币种与汇率'),
                ),
              ],
            ),
            for (final c in ctrl.currencies)
              ListTile(
                leading: CircleAvatar(
                  radius: 16,
                  child: Text(c.symbol, style: const TextStyle(fontSize: 12)),
                ),
                title: Text('${c.code} · ${c.name}'),
                subtitle: Text('${c.digits} 位小数'),
                trailing: c.code == _currencyCode
                    ? Icon(Icons.check_rounded,
                        color: Theme.of(context).colorScheme.primary)
                    : null,
                onTap: () => Navigator.of(ctx).pop(c.code),
              ),
          ],
        ),
      ),
    );
    if (chosen == null || chosen == _currencyCode || !mounted) return;
    setState(() {
      _currencyCode = chosen;
      _cachedQuote = null;
      _cnyOverrideCtrl.clear();
      _rateCtrl.clear();
      if (chosen == 'CNY') _pendingUnpriced = false;
      _syncSettlePocketDefault(ctrl);
      _syncKeypadDigits(ctrl);
    });
    _markDirty();
    if (_isForeign) await _loadCachedQuote();
  }

  Future<void> _pickTemplate() async {
    final ctrl = LedgerScope.of(context);
    final templates = ctrl.templates;
    if (templates.isEmpty) {
      AppToast.show(context, '暂无常用模板', tone: ToastTone.info);
      return;
    }
    final chosen = await showModalBottomSheet<TemplateItem>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: [
          const Padding(
            padding: EdgeInsets.only(bottom: 12),
            child: Text(
              '选择常用模板套用',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
          ),
          for (final t in templates)
            ListTile(
              leading: const Icon(Icons.bookmark_outline_rounded),
              title: Text(t.name),
              subtitle: Text(
                LedgerFormat.txTypeLabel((t.draft['type'] ?? '') as String),
              ),
              onTap: () => Navigator.of(ctx).pop(t),
            ),
        ],
      ),
    );
    if (chosen == null || !mounted) return;
    try {
      final res = await ctrl.ledger.call('templates.instantiate', {
        'id': chosen.id,
        'occurredAt': EasyLedger.timestamp(_occurredAt),
      });
      final draft = Map<String, dynamic>.from(res['draft'] as Map);
      final needs =
          (res['needsInput'] as List? ?? []).map((e) => e.toString()).toList();
      if (!mounted) return;
      setState(() {
        _needsInput = needs;
        _isPendingMode = false;
        _applyDraft(draft, keepOccurredAt: false);
        _syncKeypadDigits(ctrl);
        _preview = null;
        _previewStale = false;
      });
    } catch (e) {
      if (!mounted) return;
      AppToast.show(context, LedgerFormat.friendlyError(e),
          tone: ToastTone.error);
    }
  }

  static const String _kNoAccount = '__none__';

  Future<void> _pickMobileAccount(
    List<WalletItem> list,
    String? current,
    ValueChanged<String?> onPicked, {
    bool allowNone = false,
    List<WalletItem>? allList,
    bool showAllToggle = false,
  }) async {
    bool localShowAll = _showAllExpenseAccounts;
    final chosen = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          final visible = (showAllToggle && localShowAll && allList != null)
              ? allList
              : list;
          final hiddenCount = (allList != null && allList.length > list.length)
              ? allList.length - list.length
              : 0;
          return SafeArea(
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              children: [
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Text(
                          '选择账户',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      if (showAllToggle && (hiddenCount > 0 || localShowAll))
                        TextButton(
                          key: const Key('mobile_show_all_accounts_toggle'),
                          onPressed: () {
                            setSheet(() => localShowAll = !localShowAll);
                            setState(
                              () => _showAllExpenseAccounts = localShowAll,
                            );
                          },
                          child: Text(
                            localShowAll
                                ? '仅看当前分类'
                                : '显示全部账户 (+$hiddenCount)',
                          ),
                        ),
                    ],
                  ),
                ),
                if (allowNone)
                  ListTile(
                    leading: const Icon(Icons.do_not_disturb_alt_rounded),
                    title: const Text('不关联账户'),
                    subtitle: const Text('仅计入收支统计，不影响任何钱包余额'),
                    trailing: current == null
                        ? Icon(Icons.check_rounded,
                            color: Theme.of(context).colorScheme.primary)
                        : null,
                    onTap: () => Navigator.of(ctx).pop(_kNoAccount),
                  ),
                for (final w in visible)
                  ListTile(
                    leading: Icon(LedgerIcons.forWallet(w.icon, w.type)),
                    title: Text(w.name),
                    subtitle: Text(
                      w.prepaid
                          ? '不可提现预付 · 余额 ${LedgerFormat.money(w.balance.amount)}'
                          : '可用 ${LedgerFormat.money(w.availableBalance.amount)} · 账户余额 ${LedgerFormat.money(w.balance.amount)}',
                    ),
                    trailing: w.accountId == current
                        ? Icon(Icons.check_rounded,
                            color: Theme.of(context).colorScheme.primary)
                        : null,
                    onTap: () => Navigator.of(ctx).pop(w.accountId),
                  ),
              ],
            ),
          );
        },
      ),
    );
    if (chosen != null && mounted) {
      onPicked(chosen == _kNoAccount ? null : chosen);
      _markDirty();
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final wallets = ctrl.wallets?.items ?? const <WalletItem>[];
    final width = MediaQuery.sizeOf(context).width;
    final isWide = width >= 820;

    if (wallets.isEmpty &&
        (_type == 'merchant_topup' ||
            _type == 'transfer' ||
            _type == 'adjustment')) {
      return Scaffold(
        appBar: AppBar(title: Text(_isEditing ? '编辑交易' : '记一笔')),
        body: EmptyStateCard(
          icon: Icons.account_balance_wallet_outlined,
          title: '请先创建一个钱包账户',
          subtitle: '转账、余额充值和余额校正需要选择具体钱包账户；普通收支可直接选择“不关联账户”。',
          primaryAction: FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('返回'),
          ),
        ),
      );
    }

    final body = isWide
        ? _buildWindowsWideBody(context, ctrl)
        : _buildMobileBody(context, ctrl);

    return CallbackShortcuts(
      bindings: isWide
          ? {
              const SingleActivator(LogicalKeyboardKey.escape): () {
                if (mounted) Navigator.of(context).maybePop();
              },
              const SingleActivator(LogicalKeyboardKey.enter): () {
                // Guard against accidental submit while typing notes.
                if (_noteFocus.hasFocus) return;
                _saveDirectly();
              },
            }
          : const {},
      child: Focus(
        autofocus: false,
        child: body,
      ),
    );
  }

  // ==================== WINDOWS WIDE LAYOUT (42% Left Details | 58% Right Category Grid) ====================

  Widget _buildWindowsWideBody(BuildContext context, LedgerController ctrl) {
    final lc = context.ledgerColors;
    final cs = Theme.of(context).colorScheme;
    final wallets = ctrl.wallets?.items ?? const <WalletItem>[];
    final regularWallets = wallets.where((w) => !w.prepaid).toList();
    final prepaidWallets = wallets.where((w) => w.prepaid).toList();
    final expenseCats = (ctrl.categories?.items ?? const <CategoryNode>[])
        .where((c) => c.kind == 'expense')
        .toList();

    final selectedFromWallet = ctrl.walletByAccountId(_fromAccountId);
    final isOrdinaryExpense =
        _type == 'expense' && !(selectedFromWallet?.prepaid ?? false);
    final canTogglePending = _canTogglePending(ctrl);
    final isAutoPrepaidPurchase =
        _type == 'expense' && (selectedFromWallet?.prepaid ?? false);
    final supportsCategoryGrid =
        _type == 'expense' || _type == 'income' || _type == 'merchant_topup';
    final gridKind = _type == 'income' ? 'income' : 'expense';

    final formContent = ListView(
      padding: EdgeInsets.all(supportsCategoryGrid ? 20 : 24),
      children: [
                  if (_showQuickAiMock) _quickAiBanner(lc),
                  if (_isEditingSettled)
                    _infoBanner(
                      color: _isPendingMode ? lc.warning : cs.primary,
                      bg: _isPendingMode
                          ? lc.warningContainer
                          : cs.primary.withValues(alpha: 0.08),
                      icon: _isPendingMode
                          ? Icons.hourglass_top_rounded
                          : Icons.lock_outline_rounded,
                      text: _isPendingMode
                          ? '将退回为待扣款：保存后将回补账户余额、从收支统计中移除，并恢复到待扣款列表。'
                          : '该交易由待扣款确认入账，金额、账户与时间已锁定，可修改分类与备注，或切换回「待扣款」。',
                    ),
                  if (_needsInput.isNotEmpty)
                    _infoBanner(
                      color: lc.warning,
                      bg: lc.warningContainer,
                      icon: Icons.warning_amber_rounded,
                      text:
                          '模板原引用已归档，请重新选择：${_needsInput.map(LedgerFormat.fieldLabel).join('、')}',
                    ),
                  if (isAutoPrepaidPurchase && !_isPendingMode)
                    _infoBanner(
                      color: lc.prepaid,
                      bg: lc.prepaidContainer.withValues(alpha: 0.65),
                      icon: Icons.info_outline_rounded,
                      text: '已选不可提现余额账户：本次仅记录实际服务消费，资金收支视图不重复计费。',
                    ),

                  // Payment status toggle (Paid vs Pending) for ordinary expense
                  if (canTogglePending) ...[
                    SizedBox(
                      width: double.infinity,
                      child: SegmentedButton<bool>(
                        key: const Key('tx_payment_status_segmented'),
                        segments: const [
                          ButtonSegment(
                            value: false,
                            label: Text('已扣款'),
                            icon: Icon(Icons.check_circle_outline, size: 16),
                          ),
                          ButtonSegment(
                            value: true,
                            label: Text('预付（待扣款）'),
                            icon: Icon(Icons.hourglass_top_rounded, size: 16),
                          ),
                        ],
                        selected: {_isPendingMode},
                        onSelectionChanged: (s) {
                          setState(() {
                            _isPendingMode = s.first;
                            if (_isPendingMode) {
                              _settleInOriginalCurrency = false;
                              _fromAccountId ??=
                                  regularWallets.firstOrNull?.accountId;
                            } else {
                              _pendingUnpriced = false;
                            }
                            _preview = null;
                            _bannerError = null;
                          });
                        },
                      ),
                    ),
                    const SizedBox(height: 14),
                  ],

                  // Amount + Currency Row
                  if ((_type == 'merchant_topup' && !_isForeign) ||
                      _type == 'transfer')
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Wrap(
                        spacing: 8,
                        children: [
                          ChoiceChip(
                            label: const Text('按实扣总额'),
                            selected: !_inputByPrincipal,
                            onSelected: (_) {
                              setState(() => _inputByPrincipal = false);
                              _markDirty();
                            },
                          ),
                          ChoiceChip(
                            label: const Text('按到账本金'),
                            selected: _inputByPrincipal,
                            onSelected: (_) {
                              setState(() => _inputByPrincipal = true);
                              _markDirty();
                            },
                          ),
                        ],
                      ),
                    ),

                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: AmountTextField(
                          controller: _amountCtrl,
                          enabled: !_isEditingSettled,
                          allowSigned: _type == 'adjustment',
                          maxDecimals:
                              ctrl.currencyByCode(_currencyCode)?.digits ?? 2,
                          style: const TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                          onChanged: (_) => _markDirty(),
                          labelText: _amountLabel(),
                          prefixText:
                              '${LedgerFormat.currencySymbol(_currencyCode).trim()} ',
                          hintText: _type == 'adjustment'
                              ? '正数增加，负数减少'
                              : '0.00',
                          errorText: _fieldErrors['amount'] ??
                              _fieldErrors['paid'] ??
                              _fieldErrors['received'] ??
                              _fieldErrors['principal'] ??
                              _fieldErrors['originalMoney'] ??
                              _fieldErrors['delta'],
                        ),
                      ),
                      if ((_type == 'expense' ||
                              _type == 'income' ||
                              _type == 'merchant_topup') &&
                          !_isEditingSettled) ...[
                        const SizedBox(width: 8),
                        SizedBox(
                          height: 58,
                          child: OutlinedButton(
                            key: const Key('tx_currency_picker_btn'),
                            onPressed: _pickCurrency,
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  _currencyCode,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 14,
                                  ),
                                ),
                                Text(
                                  '切换币种',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    color: lc.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),

                  // Foreign currency rate controls
                  if (_isForeign && !_isEditingSettled) ...[
                    const SizedBox(height: 12),
                    _buildForeignFxCard(ctrl, lc, cs),
                  ],

                  const SizedBox(height: 14),
                  // Account Picker(s)
                  _buildAccountPickers(
                    wallets: wallets,
                    regularWallets: regularWallets,
                    prepaidWallets: prepaidWallets,
                    lc: lc,
                  ),

                  // Fee section for topup/transfer
                  if (_type == 'merchant_topup' || _type == 'transfer') ...[
                    const SizedBox(height: 14),
                    _buildFeeSection(expenseCats),
                  ],

                  const SizedBox(height: 14),
                  // Selected Category Path indicator
                  if (supportsCategoryGrid) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        color: lc.surfaceSubtle,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: _fieldErrors['categoryId'] != null
                              ? lc.expense
                              : lc.borderSubtle,
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.category_outlined,
                              size: 18, color: cs.primary),
                          const SizedBox(width: 8),
                          Text(
                            '已选分类：',
                            style: TextStyle(
                                fontSize: 12.5, color: lc.textSecondary),
                          ),
                          Expanded(
                            child: Text(
                              _categoryId != null
                                  ? ctrl.categoryPath(_categoryId)
                                  : '请在右侧选择分类',
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                color: _categoryId != null
                                    ? cs.primary
                                    : lc.warning,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],

                  // Ledger Picker (when multiple ledgers exist)
                  if (ctrl.ledgers.length > 1 && !_isEditingSettled) ...[
                    AnchoredDropdownField<String>(
                      value: ctrl.allLedgers.any((l) => l.id == _ledgerId)
                          ? _ledgerId
                          : ctrl.ledgers.first.id,
                      decoration: const InputDecoration(
                        labelText: '所属账本',
                        prefixIcon: Icon(Icons.menu_book_outlined, size: 19),
                      ),
                      options: [
                        for (final l in ctrl.allLedgers.where(
                          (item) => !item.archived || item.id == _ledgerId,
                        ))
                          AnchoredOption(
                            value: l.id,
                            label: l.archived ? '${l.name}（已归档）' : l.name,
                          ),
                      ],
                      onChanged: (v) {
                        if (v == null) return;
                        setState(() {
                          _ledgerId = v;
                          _linkedLedgerIds.remove(v);
                        });
                        _markDirty();
                      },
                    ),
                    if (!_isPendingMode) ...[
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            '同时计入（钱包只扣一次）：',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: lc.textSecondary,
                            ),
                          ),
                          for (final l
                              in ctrl.ledgers.where((it) => it.id != _ledgerId))
                            FilterChip(
                              label: Text(l.name),
                              selected: _linkedLedgerIds.contains(l.id),
                              visualDensity: VisualDensity.compact,
                              onSelected: (sel) {
                                setState(() {
                                  if (sel) {
                                    _linkedLedgerIds.add(l.id);
                                  } else {
                                    _linkedLedgerIds.remove(l.id);
                                  }
                                });
                                _markDirty();
                              },
                            ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 12),
                  ],

                  // Date & Time
                  ListTile(
                    dense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: BorderSide(color: lc.borderSubtle),
                    ),
                    leading: const Icon(Icons.event_rounded, size: 20),
                    title: Text(_isPendingMode ? '下单时间' : '交易时间'),
                    subtitle: Text(
                      '${LedgerFormat.dateYmd(_occurredAt)} ${LedgerFormat.shortTime(EasyLedger.timestamp(_occurredAt))}',
                    ),
                    trailing: _isEditingSettled
                        ? null
                        : const Icon(Icons.edit_calendar_rounded, size: 18),
                    onTap: _isEditingSettled ? null : _pickDateTime,
                  ),

                  const SizedBox(height: 12),
                  // Note (the primary descriptive field; drives displayTitle!)
                  TextField(
                    controller: _noteCtrl,
                    focusNode: _noteFocus,
                    onChanged: (_) => _markDirty(),
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: '备注',
                      hintText: '如 包子、Steam 游戏、地铁通勤',
                    ),
                  ),

                  // Stale / Error / RATE_REQUIRED quick-action banners
                  if (_previewStale && _preview == null) ...[
                    const SizedBox(height: 10),
                    _infoBanner(
                      color: lc.warning,
                      bg: lc.warningContainer,
                      icon: Icons.refresh_rounded,
                      text: '输入内容已变更，旧预览已失效，请重新预览。',
                    ),
                  ],
                  if (_bannerError != null) ...[
                    const SizedBox(height: 10),
                    _infoBanner(
                      color: lc.expense,
                      bg: lc.expenseContainer,
                      icon: Icons.error_outline_rounded,
                      text: _bannerError!,
                    ),
                  ],
                  if (_showRateRequiredActions) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        OutlinedButton(
                          onPressed: _refreshOnlineRate,
                          child: const Text('联网获取汇率'),
                        ),
                        if (isOrdinaryExpense && !_isEditing)
                          FilledButton.tonal(
                            onPressed: () {
                              setState(() {
                                _isPendingMode = true;
                                _pendingUnpriced = true;
                                _bannerError = null;
                                _showRateRequiredActions = false;
                              });
                            },
                            child: const Text('转为未折算待扣款'),
                          ),
                      ],
                    ),
                  ],

                  if (_preview != null && !_isPendingMode) ...[
                    const SizedBox(height: 14),
                    _PreviewSummaryCard(
                      preview: _preview!,
                      ctrl: ctrl,
                      cs: cs,
                      lc: lc,
                    ),
                  ],

                  const SizedBox(height: 16),
                  // Submit buttons
                  if (_isPendingMode)
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: _committing ? null : _submitPending,
                        icon: _committing
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2, color: Colors.white),
                              )
                            : const Icon(Icons.hourglass_top_rounded, size: 18),
                        label: Text(
                          _isEditing
                              ? (_isEditingSettled ? '退回待扣款' : '转为待扣款')
                              : (_pendingUnpriced ? '保存未折算待扣款' : '保存待扣款预留'),
                        ),
                      ),
                    )
                  else
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _previewing || _committing
                                ? null
                                : _runPreview,
                            icon: _previewing
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2),
                                  )
                                : const Icon(Icons.preview_rounded, size: 18),
                            label: Text(_preview == null ? '预览' : '重新预览'),
                          ),
                        ),
                        const SizedBox(width: 10),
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
                                : const Icon(Icons.check_circle_outline_rounded,
                                    size: 18),
                            label: Text(_isEditing ? '保存更新' : '保存'),
                          ),
                        ),
                      ],
                    ),
                ],
              );

    return Scaffold(
      appBar: AppBar(
        title: Text(_isEditing ? '编辑交易' : '记一笔'),
        actions: [
          if (!_isEditingSettled)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: SegmentedButton<String>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: 'expense', label: Text('支出')),
                  ButtonSegment(value: 'income', label: Text('收入')),
                  ButtonSegment(value: 'merchant_topup', label: Text('余额充值')),
                  ButtonSegment(value: 'transfer', label: Text('转账')),
                  ButtonSegment(value: 'adjustment', label: Text('余额校正')),
                ],
                selected: {_type},
                onSelectionChanged: (s) => _switchType(s.first),
                style: const ButtonStyle(
                  visualDensity: VisualDensity.compact,
                ),
              ),
            ),
          const SizedBox(width: 8),
          if (!_isEditing)
            TextButton.icon(
              onPressed: _pickTemplate,
              icon: const Icon(Icons.bookmark_outline_rounded, size: 18),
              label: const Text('套用模板'),
            ),
          if (ctrl.showAiPreviewSlots && !_isEditing)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: FilterChip(
                avatar: Icon(Icons.auto_awesome_rounded,
                    size: 16, color: lc.prepaid),
                label: const Text('快捷 AI 记账'),
                selected: _showQuickAiMock,
                onSelected: (v) => setState(() => _showQuickAiMock = v),
              ),
            ),
          const SizedBox(width: 8),
        ],
      ),
      body: supportsCategoryGrid
          ? Row(
              children: [
                // Left ~42% Details & Preview Panel
                Expanded(
                  flex: 42,
                  child: Container(
                    decoration: BoxDecoration(
                      border: Border(right: BorderSide(color: lc.borderSubtle)),
                    ),
                    child: formContent,
                  ),
                ),

                // Right ~58% Category Icon Grid
                Expanded(
                  flex: 58,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(18, 16, 18, 4),
                        child: Text(
                          gridKind == 'income' ? '选择收入分类' : '选择支出分类',
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      Expanded(
                        child: CategoryIconGrid(
                          kind: gridKind,
                          selectedCategoryId: _categoryId,
                          preferredColumns: 5,
                          onSelected: (catId) {
                            setState(() {
                              _categoryId = catId;
                              _ensureSelectedExpenseAccountVisible(ctrl);
                            });
                            _markDirty();
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            )
          : Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 540),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  child: Card(child: formContent),
                ),
              ),
            ),
    );
  }

  // ==================== ANDROID / NARROW LAYOUT (4-col Category Grid + Bottom Numeric Keypad) ====================

  Widget _buildMobileBody(BuildContext context, LedgerController ctrl) {
    final lc = context.ledgerColors;
    final cs = Theme.of(context).colorScheme;
    final wallets = ctrl.wallets?.items ?? const <WalletItem>[];
    final regularWallets = wallets.where((w) => !w.prepaid).toList();
    final prepaidWallets = wallets.where((w) => w.prepaid).toList();
    final expenseCats = (ctrl.categories?.items ?? const <CategoryNode>[])
        .where((c) => c.kind == 'expense')
        .toList();

    final isQuickGridType = _type == 'expense' || _type == 'income';
    final canTogglePending = _canTogglePending(ctrl);
    final activeAccountId =
        _type == 'income' ? _toAccountId : _fromAccountId;
    final activeWalletList = _type == 'income'
        ? regularWallets
        : (_isPendingMode ? regularWallets : wallets);

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: _isEditingSettled
            ? const Text('编辑分类与备注')
            : Row(
                children: [
                  SegmentedButton<String>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: 'expense', label: Text('支出')),
                      ButtonSegment(value: 'income', label: Text('收入')),
                    ],
                    selected: isQuickGridType ? {_type} : const <String>{},
                    emptySelectionAllowed: true,
                    onSelectionChanged: (s) {
                      if (s.isNotEmpty) _switchType(s.first);
                    },
                    style: const ButtonStyle(
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                  const SizedBox(width: 6),
                  AnchoredActionMenu(
                    alignEnd: true,
                    minWidth: 158,
                    actions: [
                      AnchoredMenuAction(
                        label: '余额充值',
                        icon: Icons.storefront_rounded,
                        selected: _type == 'merchant_topup',
                        onTap: () => _switchType('merchant_topup'),
                      ),
                      AnchoredMenuAction(
                        label: '账户转账',
                        icon: Icons.swap_horiz_rounded,
                        selected: _type == 'transfer',
                        onTap: () => _switchType('transfer'),
                      ),
                      AnchoredMenuAction(
                        label: '余额校正',
                        icon: Icons.tune_rounded,
                        selected: _type == 'adjustment',
                        onTap: () => _switchType('adjustment'),
                      ),
                      if (!_isEditing)
                        AnchoredMenuAction(
                          label: '套用常用模板',
                          icon: Icons.bookmark_outline_rounded,
                          dividerBefore: true,
                          onTap: _pickTemplate,
                        ),
                    ],
                    anchorBuilder: (ctx, isOpen, toggle) => InkWell(
                      onTap: toggle,
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: (!isQuickGridType || isOpen)
                              ? cs.primary.withValues(alpha: 0.14)
                              : lc.surfaceSubtle,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: (!isQuickGridType || isOpen)
                                ? cs.primary
                                : lc.borderSubtle,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              !isQuickGridType
                                  ? LedgerFormat.txTypeLabel(_type)
                                  : '更多',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: (!isQuickGridType || isOpen)
                                    ? cs.primary
                                    : null,
                              ),
                            ),
                            Icon(
                              isOpen
                                  ? Icons.keyboard_arrow_up_rounded
                                  : Icons.keyboard_arrow_down_rounded,
                              size: 17,
                              color: (!isQuickGridType || isOpen)
                                  ? cs.primary
                                  : lc.textSecondary,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
      ),
      body: isQuickGridType
          ? Column(
              children: [
                if (_isEditingSettled)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
                    child: _infoBanner(
                      color: _isPendingMode ? lc.warning : cs.primary,
                      bg: _isPendingMode
                          ? lc.warningContainer
                          : cs.primary.withValues(alpha: 0.08),
                      icon: _isPendingMode
                          ? Icons.hourglass_top_rounded
                          : Icons.lock_outline_rounded,
                      text: _isPendingMode
                          ? '将退回为待扣款，回补账户余额并从收支统计中移除。'
                          : '待扣已入账交易可修改分类与备注，或点下方「已扣款」切回待扣款。',
                    ),
                  ),
                if (_bannerError != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
                    child: _infoBanner(
                      color: lc.expense,
                      bg: lc.expenseContainer,
                      icon: Icons.error_outline_rounded,
                      text: _bannerError!,
                    ),
                  ),
                // Middle: 4-Column Category Icon Grid with inline sub-category tray
                Expanded(
                  child: CategoryIconGrid(
                    kind: _type == 'income' ? 'income' : 'expense',
                    selectedCategoryId: _categoryId,
                    preferredColumns: 4,
                    onSelected: (catId) {
                      setState(() {
                        _categoryId = catId;
                        _ensureSelectedExpenseAccountVisible(ctrl);
                      });
                      _markDirty();
                    },
                  ),
                ),

                // Bottom Dock: Context Pills + Foreign Rate + Amount & Note + Numeric Keypad
                Container(
                  decoration: BoxDecoration(
                    color: Theme.of(context).cardTheme.color ?? cs.surface,
                    border: Border(top: BorderSide(color: lc.borderSubtle)),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Quick Context Pills (Account, Date, Paid/Pending, Currency)
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                        child: Row(
                          children: [
                            if (_categoryId != null) ...[
                              TagBadge(
                                text: ctrl.categoryPath(_categoryId),
                                color: cs.primary,
                              ),
                              const SizedBox(width: 6),
                            ],
                            if (ctrl.paymentChannels.isNotEmpty &&
                                !_isEditingSettled) ...[
                              _miniPill(
                                icon: Icons.hub_outlined,
                                label: _paymentChannelId == null
                                    ? '账户直付'
                                    : ctrl.paymentChannelName(_paymentChannelId),
                                highlighted: _paymentChannelId != null,
                                onTap: () => _pickMobilePaymentChannel(
                                  ctrl,
                                  activeWalletList,
                                ),
                              ),
                              const SizedBox(width: 6),
                            ],
                            _miniPill(
                              icon: Icons.account_balance_wallet_outlined,
                              label: ctrl.accountDisplayName(activeAccountId),
                              onTap: _isEditingSettled
                                  ? null
                                  : () {
                                      final chFiltered =
                                          _filteredWalletsForChannel(
                                        ctrl,
                                        activeWalletList,
                                      );
                                      final visible = _type == 'expense'
                                          ? _filteredExpenseWallets(
                                              ctrl,
                                              activeWalletList,
                                              ignoreShowAll: true,
                                            )
                                          : chFiltered;
                                      _pickMobileAccount(
                                        visible,
                                        activeAccountId,
                                        (id) => setState(() {
                                          if (_type == 'income') {
                                            _toAccountId = id;
                                          } else {
                                            _fromAccountId = id;
                                          }
                                          _syncSettlePocketDefault(ctrl);
                                        }),
                                        allowNone: !_isPendingMode,
                                        allList: _type == 'expense'
                                            ? chFiltered
                                            : null,
                                        showAllToggle: _type == 'expense',
                                      );
                                    },
                            ),
                            const SizedBox(width: 6),
                            _miniPill(
                              icon: Icons.calendar_today_rounded,
                              label: LedgerFormat.dateYmd(_occurredAt)
                                  .substring(5),
                              onTap: _isEditingSettled ? null : _pickDateTime,
                            ),
                            if (canTogglePending) ...[
                              const SizedBox(width: 6),
                              _miniPill(
                                key: const Key('mobile_payment_status_pill'),
                                icon: _isPendingMode
                                    ? Icons.hourglass_top_rounded
                                    : Icons.check_circle_outline,
                                label: _isPendingMode ? '待扣款' : '已扣款',
                                highlighted: _isPendingMode,
                                onTap: () {
                                  setState(() {
                                    _isPendingMode = !_isPendingMode;
                                    if (_isPendingMode) {
                                      _settleInOriginalCurrency = false;
                                      _fromAccountId ??=
                                          regularWallets.firstOrNull?.accountId;
                                    } else {
                                      _pendingUnpriced = false;
                                    }
                                    _preview = null;
                                    _bannerError = null;
                                  });
                                },
                              ),
                            ],
                            if (ctrl.ledgers.length > 1 && !_isEditingSettled) ...[
                              const SizedBox(width: 6),
                              _miniPill(
                                icon: Icons.menu_book_outlined,
                                label: _linkedLedgerIds.isEmpty
                                    ? ctrl.ledgerName(_ledgerId)
                                    : '${ctrl.ledgerName(_ledgerId)}+${_linkedLedgerIds.length}',
                                highlighted: _ledgerId != 'ledger_daily' ||
                                    _linkedLedgerIds.isNotEmpty,
                                onTap: () => _pickMobileLedger(ctrl),
                              ),
                            ],
                            const SizedBox(width: 6),
                            if (!_isEditingSettled)
                              _miniPill(
                                icon: Icons.currency_exchange_rounded,
                                label: _currencyCode,
                                highlighted: _isForeign,
                                onTap: _pickCurrency,
                              ),
                          ],
                        ),
                      ),

                      if (_isForeign && !_isEditingSettled) ...[
                        if (!_pendingUnpriced)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                            child: AmountTextField(
                              key: const Key('mobile_cny_amount'),
                              controller: _cnyOverrideCtrl,
                              focusNode: _cnyFocus,
                              labelText: _isPendingMode
                                  ? '预计扣款（人民币）'
                                  : _settleInOriginalCurrency && activeAccountId != null
                                      ? '折合人民币（钱包按 $_currencyCode 结算）'
                                      : _type == 'income'
                                          ? '实际到账（人民币）'
                                          : '实际支付（人民币）',
                              hintText: '选填，留空按汇率折算',
                              prefixText: '¥ ',
                              isDense: true,
                              textInputAction: TextInputAction.done,
                              onSubmitted: (_) => _cnyFocus.unfocus(),
                              onChanged: (_) => _markDirty(),
                            ),
                          ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  _pendingUnpriced
                                      ? '暂不折算（待实扣确认）'
                                      : (_liveForeignEstimateText(ctrl) ??
                                          (_cachedQuote != null
                                              ? '参考汇率 ${_cachedQuote!.rate} (${_cachedQuote!.date})'
                                              : '暂无参考汇率')),
                                  style: TextStyle(
                                      fontSize: 11.5, color: lc.prepaid),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              TextButton(
                                onPressed: _refreshOnlineRate,
                                style: TextButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                ),
                                child: const Text('刷新汇率',
                                    style: TextStyle(fontSize: 12)),
                              ),
                              if (!_isPendingMode && activeAccountId != null)
                                TextButton(
                                  onPressed: () {
                                    setState(() => _settleInOriginalCurrency =
                                        !_settleInOriginalCurrency);
                                    _markDirty();
                                  },
                                  style: TextButton.styleFrom(
                                    visualDensity: VisualDensity.compact,
                                  ),
                                  child: Text(
                                    _settleInOriginalCurrency
                                        ? '$_currencyCode直扣'
                                        : 'CNY结算',
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                ),
                              if (_isPendingMode)
                                TextButton(
                                  onPressed: () => setState(() =>
                                      _pendingUnpriced = !_pendingUnpriced),
                                  style: TextButton.styleFrom(
                                    visualDensity: VisualDensity.compact,
                                  ),
                                  child: Text(
                                    _pendingUnpriced ? '启用估价' : '暂不折算',
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                      // Note Input + Live Amount Display Bar
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
                        child: Row(
                          children: [
                            Expanded(
                              flex: 5,
                              child: TextField(
                                controller: _noteCtrl,
                                focusNode: _noteFocus,
                                textInputAction: TextInputAction.done,
                                onSubmitted: (_) => _noteFocus.unfocus(),
                                onChanged: (_) => _markDirty(),
                                decoration: const InputDecoration(
                                  hintText: '写备注...',
                                  isDense: true,
                                  contentPadding: EdgeInsets.symmetric(
                                      horizontal: 10, vertical: 9),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            GestureDetector(
                              onTap: () => FocusScope.of(context).unfocus(),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 6),
                                decoration: BoxDecoration(
                                  color: cs.primary.withValues(alpha: 0.08),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Text(
                                  '${ctrl.currencyByCode(_currencyCode)?.symbol ?? '¥'} ${_keypad.expression.isEmpty ? '0.00' : _keypad.expression}',
                                  style: TextStyle(
                                    fontSize: 20,
                                    fontWeight: FontWeight.w800,
                                    color: _type == 'income'
                                        ? lc.income
                                        : (_isPendingMode
                                            ? lc.warning
                                            : lc.expense),
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),

                      // Show only one keyboard while editing the note or CNY amount.
                      if (!_usingSystemKeyboard && !_isEditingSettled)
                        BottomNumericKeypad(
                          calculator: _keypad,
                          submitLabel: _isPendingMode
                              ? (_isEditing ? '转待扣' : '存待扣')
                              : '完成',
                          busy: _previewing || _committing,
                          onChanged: () {
                            _amountCtrl.text = _keypad.expression;
                            _markDirty();
                            setState(() {});
                          },
                          onSubmit: _mobileSubmitFlow,
                        )
                      else
                        SafeArea(
                          top: false,
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
                            child: Row(
                              children: [
                                if (_usingSystemKeyboard && !_isEditingSettled)
                                  OutlinedButton(
                                    onPressed: () => FocusScope.of(context).unfocus(),
                                    child: const Text('数字键盘'),
                                  ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: FilledButton(
                                    onPressed: _previewing || _committing
                                        ? null
                                        : _mobileSubmitFlow,
                                    child: Text(
                                      _isPendingMode
                                          ? (_isEditing
                                              ? (_isEditingSettled
                                                  ? '退回待扣款'
                                                  : '转为待扣款')
                                              : '保存待扣款')
                                          : '预览并保存',
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            )
          : ListView(
              // Mobile form for merchant_topup / transfer / adjustment
              padding: const EdgeInsets.all(16),
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: AmountTextField(
                        controller: _amountCtrl,
                        allowSigned: _type == 'adjustment',
                        maxDecimals:
                            ctrl.currencyByCode(_currencyCode)?.digits ??
                                LedgerFormat.defaultDigits(_currencyCode),
                        onChanged: (_) => _markDirty(),
                        labelText: _amountLabel(),
                        hintText: '0.00',
                        prefixText:
                            '${LedgerFormat.currencySymbol(_currencyCode).trim()} ',
                      ),
                    ),
                    if (_type == 'merchant_topup' && !_isEditingSettled) ...[
                      const SizedBox(width: 8),
                      SizedBox(
                        height: 56,
                        child: OutlinedButton(
                          key: const Key('tx_currency_picker_btn'),
                          onPressed: _pickCurrency,
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                _currencyCode,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 13.5,
                                ),
                              ),
                              Text(
                                '币种',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  color: lc.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                if (_type == 'merchant_topup' &&
                    _isForeign &&
                    !_isEditingSettled) ...[
                  const SizedBox(height: 12),
                  _buildForeignFxCard(ctrl, lc, cs),
                ],
                const SizedBox(height: 14),
                _buildAccountPickers(
                  wallets: wallets,
                  regularWallets: regularWallets,
                  prepaidWallets: prepaidWallets,
                  lc: lc,
                ),
                if (_type == 'merchant_topup' && !_isEditingSettled) ...[
                  const SizedBox(height: 14),
                  AnchoredPopover(
                    maxHeight: 280,
                    panelKey: const Key('mobile_topup_category_panel'),
                    anchorBuilder: (ctx, isOpen, toggle) => InkWell(
                      key: const Key('mobile_topup_category_toggle'),
                      onTap: toggle,
                      borderRadius: BorderRadius.circular(12),
                      child: InputDecorator(
                        isFocused: isOpen,
                        decoration: InputDecoration(
                          labelText: '支出分类（资金收支视图）',
                          prefixIcon:
                              const Icon(Icons.category_outlined, size: 19),
                          suffixIcon: Icon(
                            isOpen
                                ? Icons.keyboard_arrow_up_rounded
                                : Icons.keyboard_arrow_down_rounded,
                          ),
                        ),
                        child: Text(
                          _categoryId != null
                              ? ctrl.categoryPath(_categoryId)
                              : '余额充值',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                    panelBuilder: (ctx, close) => SizedBox(
                      height: 270,
                      child: CategoryIconGrid(
                        kind: 'expense',
                        selectedCategoryId: _categoryId,
                        preferredColumns: 4,
                        onConfirmed: close,
                        onSelected: (catId) {
                          setState(() => _categoryId = catId);
                          _markDirty();
                        },
                      ),
                    ),
                  ),
                ],
                if (_type == 'merchant_topup' || _type == 'transfer') ...[
                  const SizedBox(height: 14),
                  _buildFeeSection(expenseCats),
                ],
                if (ctrl.ledgers.length > 1 && !_isEditingSettled) ...[
                  const SizedBox(height: 14),
                  AnchoredDropdownField<String>(
                    value: ctrl.allLedgers.any((l) => l.id == _ledgerId)
                        ? _ledgerId
                        : ctrl.ledgers.first.id,
                    decoration: const InputDecoration(
                      labelText: '所属账本',
                      prefixIcon: Icon(Icons.menu_book_outlined, size: 19),
                    ),
                    options: [
                      for (final l in ctrl.allLedgers.where(
                        (item) => !item.archived || item.id == _ledgerId,
                      ))
                        AnchoredOption(
                          value: l.id,
                          label: l.archived ? '${l.name}（已归档）' : l.name,
                        ),
                    ],
                    onChanged: (v) {
                      if (v == null) return;
                      setState(() => _ledgerId = v);
                      _markDirty();
                    },
                  ),
                ],
                const SizedBox(height: 14),
                ListTile(
                  key: const Key('mobile_other_datetime_tile'),
                  dense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(color: lc.borderSubtle),
                  ),
                  leading: const Icon(Icons.event_rounded, size: 20),
                  title: const Text('交易时间'),
                  subtitle: Text(
                    '${LedgerFormat.dateYmd(_occurredAt)} ${LedgerFormat.shortTime(EasyLedger.timestamp(_occurredAt))}',
                  ),
                  trailing: _isEditingSettled
                      ? null
                      : const Icon(Icons.edit_calendar_rounded, size: 18),
                  onTap: _isEditingSettled ? null : _pickDateTime,
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _noteCtrl,
                  onChanged: (_) => _markDirty(),
                  decoration: const InputDecoration(labelText: '备注'),
                ),
                if (_bannerError != null) ...[
                  const SizedBox(height: 12),
                  _infoBanner(
                    color: lc.expense,
                    bg: lc.expenseContainer,
                    icon: Icons.error_outline_rounded,
                    text: _bannerError!,
                  ),
                ],
                if (_preview != null) ...[
                  const SizedBox(height: 14),
                  _PreviewSummaryCard(
                    preview: _preview!,
                    ctrl: ctrl,
                    cs: cs,
                    lc: lc,
                  ),
                ],
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _previewing || _committing ? null : _runPreview,
                        child: const Text('预览'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FilledButton(
                        onPressed: _committing || _previewing
                            ? null
                            : _saveDirectly,
                        child: Text(_isEditing ? '保存更新' : '保存'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
    );
  }

  Future<void> _pickMobileLedger(LedgerController ctrl) async {
    String tempPrimary = _ledgerId;
    final tempLinked = Set<String>.from(_linkedLedgerIds);
    final applied = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            children: [
              const Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: Text(
                  '选择所属账本',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
              ),
              for (final l in ctrl.allLedgers.where(
                (item) => !item.archived || item.id == tempPrimary,
              ))
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.menu_book_outlined),
                  title: Text(l.archived ? '${l.name}（已归档）' : l.name),
                  subtitle: l.description != null && l.description!.isNotEmpty
                      ? Text(l.description!)
                      : null,
                  trailing: l.id == tempPrimary
                      ? Icon(Icons.check_rounded,
                          color: Theme.of(context).colorScheme.primary)
                      : null,
                  onTap: () {
                    setSheet(() {
                      tempPrimary = l.id;
                      tempLinked.remove(l.id);
                    });
                  },
                ),
              if (!_isPendingMode && ctrl.ledgers.length > 1) ...[
                const Divider(height: 18),
                Text(
                  '同时计入其他账本（钱包仅扣一次）',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: ctx.ledgerColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    for (final l
                        in ctrl.ledgers.where((it) => it.id != tempPrimary))
                      FilterChip(
                        label: Text(l.name),
                        selected: tempLinked.contains(l.id),
                        onSelected: (sel) => setSheet(() {
                          if (sel) {
                            tempLinked.add(l.id);
                          } else {
                            tempLinked.remove(l.id);
                          }
                        }),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 14),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('确定'),
              ),
            ],
          ),
        ),
      ),
    );
    if (applied == true && mounted) {
      setState(() {
        _ledgerId = tempPrimary;
        _linkedLedgerIds
          ..clear()
          ..addAll(tempLinked.where((id) => id != tempPrimary));
      });
      _markDirty();
    }
  }

  Widget _miniPill({
    Key? key,
    required IconData icon,
    required String label,
    VoidCallback? onTap,
    bool highlighted = false,
  }) {
    final cs = Theme.of(context).colorScheme;
    final lc = context.ledgerColors;
    return InkWell(
      key: key,
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: highlighted
              ? cs.primary.withValues(alpha: 0.14)
              : lc.surfaceSubtle,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: highlighted ? cs.primary : lc.borderSubtle,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon,
                size: 14, color: highlighted ? cs.primary : lc.textSecondary),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: highlighted ? cs.primary : null,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildForeignFxCard(
    LedgerController ctrl,
    LedgerColors lc,
    ColorScheme cs,
  ) {
    final fromW = ctrl.walletByAccountId(_fromAccountId);
    final toW = ctrl.walletByAccountId(_toAccountId);
    final showTopupToToggle = _type == 'merchant_topup' &&
        _toAccountId != null &&
        toW?.singleForeignPocket?.currency != _currencyCode;
    final showTopupFromToggle = _type == 'merchant_topup' &&
        _fromAccountId != null &&
        (fromW?.pockets.any((p) => p.currency == _currencyCode) ?? false);
    final showRateInput =
        _showCustomRateField || _rateCtrl.text.trim().isNotEmpty;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: lc.prepaidContainer.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: lc.prepaid.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.currency_exchange_rounded,
                  size: 16, color: lc.prepaid),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  _cachedQuote != null
                      ? '参考汇率：1 $_currencyCode = ${_cachedQuote!.rate} CNY（${_cachedQuote!.date}）'
                      : '暂无 $_currencyCode 参考汇率',
                  style: TextStyle(
                    fontSize: 12,
                    color: lc.prepaid,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              TextButton(
                onPressed: _fetchingRate ? null : _refreshOnlineRate,
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
                child: Text(_fetchingRate ? '刷新中...' : '联网刷新'),
              ),
            ],
          ),
          if (!_isPendingMode &&
              ((_type == 'expense' && _fromAccountId != null) ||
                  (_type == 'income' && _toAccountId != null)))
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(
                _type == 'income'
                    ? '直接入账钱包 $_currencyCode 余额'
                    : '直接扣减钱包 $_currencyCode 余额',
                style: const TextStyle(fontSize: 12.5),
              ),
              value: _settleInOriginalCurrency,
              onChanged: (v) {
                setState(() => _settleInOriginalCurrency = v);
                _markDirty();
              },
            ),
          if (showTopupToToggle)
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(
                '充入目标钱包 $_currencyCode 余额',
                style: const TextStyle(fontSize: 12.5),
              ),
              value: _topupCreditInOriginalCurrency,
              onChanged: (v) {
                setState(() => _topupCreditInOriginalCurrency = v);
                _markDirty();
              },
            ),
          if (showTopupFromToggle)
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(
                '扣款账户以 $_currencyCode 扣款',
                style: const TextStyle(fontSize: 12.5),
              ),
              value: _settleInOriginalCurrency,
              onChanged: (v) {
                setState(() => _settleInOriginalCurrency = v);
                _markDirty();
              },
            ),
          if (_isPendingMode)
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text(
                '暂不折算（仅保存原币待扣，实扣时再填人民币）',
                style: TextStyle(fontSize: 12.5),
              ),
              value: _pendingUnpriced,
              onChanged: (v) {
                setState(() => _pendingUnpriced = v);
                _markDirty();
              },
            ),
          if (!_pendingUnpriced) ...[
            if (_liveForeignEstimateText(ctrl) != null) ...[
              const SizedBox(height: 6),
              Text(
                _liveForeignEstimateText(ctrl)!,
                key: const Key('tx_foreign_live_estimate'),
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: cs.primary,
                ),
              ),
            ],
            const SizedBox(height: 8),
            AmountTextField(
              controller: _cnyOverrideCtrl,
              onChanged: (_) => _markDirty(),
              labelText: _isPendingMode
                  ? '预计人民币 (CNY，选填)'
                  : (_type == 'income'
                      ? '实际收入人民币 (CNY，选填)'
                      : '实际支付人民币 (CNY，选填)'),
              hintText: '留空按上方参考汇率自动折算',
              prefixText: '¥ ',
              isDense: true,
            ),
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const Key('tx_toggle_custom_rate_btn'),
                onPressed: () {
                  setState(() {
                    _showCustomRateField = !showRateInput;
                    if (!_showCustomRateField) {
                      _rateCtrl.clear();
                    }
                  });
                  _markDirty();
                },
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                ),
                icon: Icon(
                  showRateInput
                      ? Icons.keyboard_arrow_up_rounded
                      : Icons.tune_rounded,
                  size: 15,
                ),
                label: Text(
                  showRateInput ? '收起单笔汇率' : '自定义单笔汇率',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ),
            if (showRateInput) ...[
              const SizedBox(height: 4),
              AmountTextField(
                controller: _rateCtrl,
                maxDecimals: 8,
                onChanged: (_) => _markDirty(),
                labelText: '单笔汇率（1 $_currencyCode = ? CNY）',
                hintText: _cachedQuote?.rate ?? '如 7.12',
                isDense: true,
              ),
            ],
          ],
        ],
      ),
    );
  }

  String? _liveForeignEstimateText(LedgerController ctrl) {
    if (!_isForeign || _pendingUnpriced) return null;
    if (_cnyOverrideCtrl.text.trim().isNotEmpty) return null;
    final amtText = _amountCtrl.text.trim();
    final amt = double.tryParse(amtText);
    if (amt == null || amt <= 0) return null;
    final rateStr = _rateCtrl.text.trim().isNotEmpty
        ? _rateCtrl.text.trim()
        : (_cachedQuote?.rate ?? '');
    final rate = double.tryParse(rateStr);
    if (rate == null || rate <= 0) return null;
    final digits = ctrl.currencyByCode(_currencyCode)?.digits ??
        LedgerFormat.defaultDigits(_currencyCode);
    final origFmt = LedgerFormat.money(
      amtText,
      currency: _currencyCode,
      digits: digits,
    );
    final cnyFmt = LedgerFormat.money((amt * rate).toStringAsFixed(2));
    final verb = _type == 'income' ? '收入' : '支出';
    return '本次$verb：$origFmt（按汇率折合 ≈ $cnyFmt）';
  }

  List<WalletItem> _filteredWalletsForChannel(
    LedgerController ctrl,
    List<WalletItem> base,
  ) {
    if (_paymentChannelId == null) return base;
    final bound = ctrl.walletsForPaymentChannel(
      _paymentChannelId,
      candidates: base,
    );
    return bound.isNotEmpty ? bound : base;
  }

  List<WalletItem> _filteredExpenseWallets(
    LedgerController ctrl,
    List<WalletItem> base, {
    bool ignoreShowAll = false,
  }) {
    final channelList = _filteredWalletsForChannel(ctrl, base);
    if (!ignoreShowAll && _showAllExpenseAccounts) return channelList;
    final ancestors = ctrl.categoryAncestorChain(_categoryId);
    final editOrigAcct =
        _isEditing ? widget.editingTransaction?.fromAccountId : null;
    return channelList
        .where(
          (w) =>
              w.matchesExpenseCategory(ancestors) ||
              (editOrigAcct != null && w.accountId == editOrigAcct),
        )
        .toList();
  }

  void _ensureSelectedExpenseAccountVisible(LedgerController ctrl) {
    if (_type != 'expense' || _showAllExpenseAccounts || _fromAccountId == null) {
      return;
    }
    final wallets = ctrl.wallets?.items ?? const <WalletItem>[];
    final base = _isPendingMode
        ? wallets.where((w) => !w.prepaid).toList()
        : wallets;
    final visible = _filteredExpenseWallets(ctrl, base);
    if (!visible.any((w) => w.accountId == _fromAccountId)) {
      _fromAccountId = visible.firstOrNull?.accountId;
      _syncSettlePocketDefault(ctrl);
    }
  }

  void _autoSelectTopupCurrency(LedgerController ctrl) {
    if (_isEditing || _amountCtrl.text.trim().isNotEmpty) return;
    final toW = ctrl.walletByAccountId(_toAccountId);
    if (toW != null && toW.hideCny && toW.pockets.isNotEmpty) {
      final foreignCur = toW.pockets.first.currency;
      if (foreignCur != 'CNY' && _currencyCode != foreignCur) {
        _currencyCode = foreignCur;
        _cnyOverrideCtrl.clear();
        _rateCtrl.clear();
        _cachedQuote = null;
        _topupCreditInOriginalCurrency = true;
        _loadCachedQuote();
      }
    }
  }

  void _syncSettlePocketDefault(LedgerController ctrl) {
    if (!_isForeign) {
      _settleInOriginalCurrency = false;
      return;
    }
    if (_type == 'merchant_topup') {
      final fromW = ctrl.walletByAccountId(_fromAccountId);
      _settleInOriginalCurrency =
          fromW != null && fromW.pockets.any((p) => p.currency == _currencyCode);
      _topupCreditInOriginalCurrency = true;
      return;
    }
    final acctId = _type == 'income' ? _toAccountId : _fromAccountId;
    final w = ctrl.walletByAccountId(acctId);
    _settleInOriginalCurrency =
        w != null && w.pockets.any((p) => p.currency == _currencyCode);
  }

  void _selectPaymentChannel(
    LedgerController ctrl,
    String? channelId,
    List<WalletItem> baseWallets,
  ) {
    setState(() {
      _paymentChannelId = channelId;
      if (channelId != null) {
        final bound = ctrl.walletsForPaymentChannel(
          channelId,
          candidates: baseWallets,
        );
        if (bound.isNotEmpty) {
          final currentId = _type == 'income' ? _toAccountId : _fromAccountId;
          final stillValid = bound.any((w) => w.accountId == currentId);
          if (!stillValid || bound.length == 1) {
            if (_type == 'income') {
              _toAccountId = bound.first.accountId;
            } else {
              _fromAccountId = bound.first.accountId;
            }
          }
        }
      }
      _syncSettlePocketDefault(ctrl);
    });
    _markDirty();
  }

  Future<void> _pickMobilePaymentChannel(
    LedgerController ctrl,
    List<WalletItem> baseWallets,
  ) async {
    final channels = ctrl.paymentChannels;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          children: [
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Text(
                '选择支付渠道（可选）',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.account_balance_wallet_outlined),
              title: const Text('账户直付（默认）'),
              subtitle: const Text('不走中转渠道，直接从钱包付款'),
              trailing: _paymentChannelId == null
                  ? Icon(Icons.check_rounded,
                      color: Theme.of(ctx).colorScheme.primary)
                  : null,
              onTap: () {
                _selectPaymentChannel(ctrl, null, baseWallets);
                Navigator.of(ctx).pop();
              },
            ),
            for (final ch in channels)
              ListTile(
                leading: Icon(
                  LedgerIcons.forWallet(ch.icon, ch.icon),
                  color: LedgerIcons.parseColor(ch.color),
                ),
                title: Text(ch.name),
                subtitle: Text(
                  ch.walletIds.isEmpty
                      ? '未限定绑定钱包'
                      : '已绑定 ${ch.walletIds.length} 个钱包',
                ),
                trailing: _paymentChannelId == ch.id
                    ? Icon(Icons.check_rounded,
                        color: Theme.of(ctx).colorScheme.primary)
                    : null,
                onTap: () {
                  _selectPaymentChannel(ctrl, ch.id, baseWallets);
                  Navigator.of(ctx).pop();
                },
              ),
          ],
        ),
      ),
    );
  }

  Widget _paymentChannelDropdown(
    LedgerController ctrl,
    List<WalletItem> baseWallets,
  ) {
    final channels = ctrl.paymentChannels;
    if (channels.isEmpty || _isEditingSettled) return const SizedBox.shrink();
    final validVal = channels.any((c) => c.id == _paymentChannelId)
        ? _paymentChannelId
        : null;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: AnchoredDropdownField<String?>(
        toggleKey: const Key('tx_payment_channel_dropdown'),
        value: validVal,
        decoration: const InputDecoration(
          labelText: '支付渠道（可选）',
          prefixIcon: Icon(Icons.hub_outlined, size: 19),
        ),
        options: [
          const AnchoredOption<String?>(value: null, label: '账户直付（默认）'),
          for (final ch in channels)
            AnchoredOption<String?>(value: ch.id, label: ch.name),
        ],
        onChanged: (v) => _selectPaymentChannel(ctrl, v, baseWallets),
      ),
    );
  }

  Widget _buildAccountPickers({
    required List<WalletItem> wallets,
    required List<WalletItem> regularWallets,
    required List<WalletItem> prepaidWallets,
    required LedgerColors lc,
  }) {
    final ctrl = LedgerScope.of(context);
    if (_type == 'expense') {
      final base = _isPendingMode ? regularWallets : wallets;
      final channelList = _filteredWalletsForChannel(ctrl, base);
      final strictVisible =
          _filteredExpenseWallets(ctrl, base, ignoreShowAll: true);
      final hiddenCount = channelList.length - strictVisible.length;
      final list = _showAllExpenseAccounts ? channelList : strictVisible;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _paymentChannelDropdown(ctrl, base),
          _accountDropdown(
            label: '付款账户',
            value: _fromAccountId,
            items: list,
            allowNone: !_isPendingMode,
            enabled: !_isEditingSettled,
            errorText: _fieldErrors['fromAccountId'],
            onChanged: (v) {
              setState(() {
                _fromAccountId = v;
                _syncSettlePocketDefault(ctrl);
              });
              _markDirty();
            },
          ),
          if (!_isEditingSettled && (hiddenCount > 0 || _showAllExpenseAccounts))
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                key: const Key('tx_show_all_accounts_toggle'),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                ),
                onPressed: () {
                  setState(() {
                    _showAllExpenseAccounts = !_showAllExpenseAccounts;
                    if (!_showAllExpenseAccounts) {
                      _ensureSelectedExpenseAccountVisible(ctrl);
                    }
                  });
                },
                icon: Icon(
                  _showAllExpenseAccounts
                      ? Icons.filter_alt_outlined
                      : Icons.visibility_outlined,
                  size: 15,
                ),
                label: Text(
                  _showAllExpenseAccounts
                      ? '恢复按分类筛选账户'
                      : '显示全部账户（已按分类隐藏 $hiddenCount 个）',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ),
        ],
      );
    }
    if (_type == 'income') {
      final list = _filteredWalletsForChannel(ctrl, regularWallets);
      return Column(
        children: [
          _paymentChannelDropdown(ctrl, regularWallets),
          _accountDropdown(
            label: '收款账户',
            value: _toAccountId,
            items: list,
            allowNone: true,
            enabled: !_isEditingSettled,
            errorText: _fieldErrors['toAccountId'],
            onChanged: (v) {
              setState(() {
                _toAccountId = v;
                _syncSettlePocketDefault(ctrl);
              });
              _markDirty();
            },
          ),
        ],
      );
    }
    if (_type == 'merchant_topup') {
      final list = _filteredWalletsForChannel(ctrl, regularWallets);
      return Column(
        children: [
          _paymentChannelDropdown(ctrl, regularWallets),
          _accountDropdown(
            label: '扣款账户',
            value: _fromAccountId,
            items: list,
            allowNone: true,
            errorText: _fieldErrors['fromAccountId'],
            onChanged: (v) {
              setState(() => _fromAccountId = v);
              _markDirty();
            },
          ),
          const SizedBox(height: 12),
          if (prepaidWallets.isEmpty)
            _infoBanner(
              color: lc.warning,
              bg: lc.warningContainer,
              icon: Icons.storefront_rounded,
              text: '暂无不可提现余额账户，请先在钱包页新建。',
            )
          else
            _accountDropdown(
              label: '充值目标账户',
              value: _toAccountId,
              items: prepaidWallets,
              errorText: _fieldErrors['toAccountId'],
              onChanged: (v) {
                setState(() {
                  _toAccountId = v;
                  _autoSelectTopupCurrency(ctrl);
                  _syncSettlePocketDefault(ctrl);
                });
                _markDirty();
              },
            ),
        ],
      );
    }
    if (_type == 'transfer') {
      return Column(
        children: [
          _accountDropdown(
            label: '转出账户',
            value: _fromAccountId,
            items: regularWallets,
            errorText: _fieldErrors['fromAccountId'],
            onChanged: (v) {
              setState(() => _fromAccountId = v);
              _markDirty();
            },
          ),
          const SizedBox(height: 12),
          _accountDropdown(
            label: '转入账户',
            value: _toAccountId,
            items: regularWallets,
            errorText: _fieldErrors['toAccountId'],
            onChanged: (v) {
              setState(() => _toAccountId = v);
              _markDirty();
            },
          ),
        ],
      );
    }
    return _accountDropdown(
      label: '校正账户',
      value: _accountId,
      items: wallets,
      errorText: _fieldErrors['accountId'],
      onChanged: (v) {
        setState(() => _accountId = v);
        _markDirty();
      },
    );
  }

  Widget _buildFeeSection(List<CategoryNode> expenseCats) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          '手续费规则',
          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ChoiceChip(
              label: const Text('无手续费'),
              selected: _feeMode == 'none',
              onSelected: (_) {
                setState(() => _feeMode = 'none');
                _markDirty();
              },
            ),
            ChoiceChip(
              label: const Text('内扣手续费'),
              selected: _feeMode == 'included',
              onSelected: (_) {
                setState(() => _feeMode = 'included');
                _markDirty();
              },
            ),
            ChoiceChip(
              label: const Text('额外收取'),
              selected: _feeMode == 'additional',
              onSelected: (_) {
                setState(() => _feeMode = 'additional');
                _markDirty();
              },
            ),
          ],
        ),
        if (_feeMode != 'none') ...[
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: AmountTextField(
                  controller: _feeAmountCtrl,
                  onChanged: (_) => _markDirty(),
                  labelText: '手续费金额',
                  hintText: '0.00',
                  prefixText: '¥ ',
                  errorText: _fieldErrors['fee.money'],
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: AnchoredDropdownField<String>(
                  value: expenseCats.any((c) => c.id == _feeCategoryId)
                      ? _feeCategoryId
                      : expenseCats.firstOrNull?.id,
                  decoration: const InputDecoration(labelText: '手续费分类'),
                  options: [
                    for (final c in expenseCats)
                      AnchoredOption(value: c.id, label: c.name),
                  ],
                  onChanged: (v) {
                    if (v != null) {
                      setState(() => _feeCategoryId = v);
                      _markDirty();
                    }
                  },
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _quickAiBanner(LedgerColors lc) {
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: lc.prepaidContainer.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.auto_awesome_rounded, size: 17, color: lc.prepaid),
              const SizedBox(width: 6),
              Text(
                '自然语言快捷记账（第五阶段接入）',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                  color: lc.prepaid,
                ),
              ),
              const Spacer(),
              TextButton(
                onPressed: () => setState(() => _showQuickAiMock = false),
                child: const Text('关闭'),
              ),
            ],
          ),
          const TextField(
            enabled: false,
            decoration: InputDecoration(
              hintText: '示例：微信午饭 35 元，打车 18 元',
              isDense: true,
            ),
          ),
        ],
      ),
    );
  }

  Widget _infoBanner({
    required Color color,
    required Color bg,
    required IconData icon,
    required String text,
  }) {
    return Container(
      padding: const EdgeInsets.all(11),
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(11),
      ),
      child: Row(
        children: [
          Icon(icon, color: color, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 12.5,
                color: color,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _amountLabel() {
    if (_isPendingMode) {
      return _isForeign ? '原币标价 ($_currencyCode)' : '预计扣款';
    }
    if (_type == 'income') {
      return _isForeign ? '原币收入 ($_currencyCode)' : '到账金额';
    }
    if (_type == 'adjustment') return '余额校正差额';
    if (_type == 'merchant_topup') {
      if (_isForeign) return '充值金额 ($_currencyCode)';
      return _inputByPrincipal ? '到账本金' : '实扣总额';
    }
    if (_type == 'transfer') {
      return _inputByPrincipal ? '到账本金' : '实扣总额';
    }
    return _isForeign ? '原币标价 ($_currencyCode)' : '实付金额';
  }

  Widget _accountDropdown({
    required String label,
    required String? value,
    required List<WalletItem> items,
    required ValueChanged<String?> onChanged,
    bool allowNone = false,
    bool enabled = true,
    String? errorText,
  }) {
    final hasMatch = items.any((w) => w.accountId == value);
    final selectedVal = value == null
        ? (allowNone ? _kNoAccount : null)
        : (hasMatch ? value : (allowNone ? _kNoAccount : null));
    return AnchoredDropdownField<String>(
      key: ValueKey('acct_${label}_${allowNone}_$selectedVal'),
      value: selectedVal,
      enabled: enabled,
      decoration: InputDecoration(
        labelText: label,
        errorText: errorText,
      ),
      options: [
        if (allowNone)
          const AnchoredOption(
            value: _kNoAccount,
            label: '不关联账户（仅计入收支，不动钱包余额）',
          ),
        for (final w in items)
          AnchoredOption(
            value: w.accountId,
            label: w.name,
          ),
      ],
      onChanged: enabled
          ? (v) => onChanged(v == _kNoAccount ? null : v)
          : null,
    );
  }
}

class _PreviewSummaryCard extends StatelessWidget {
  final TransactionPreview preview;
  final LedgerController ctrl;
  final ColorScheme cs;
  final LedgerColors lc;

  const _PreviewSummaryCard({
    required this.preview,
    required this.ctrl,
    required this.cs,
    required this.lc,
  });

  @override
  Widget build(BuildContext context) {
    final draftType = (preview.draft['type'] ?? '') as String;
    return Card(
      color: cs.primary.withValues(alpha: 0.05),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: cs.primary.withValues(alpha: 0.4)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.verified_rounded, color: cs.primary, size: 18),
                const SizedBox(width: 6),
                Text(
                  '入账预览 · ${LedgerFormat.txTypeLabel(draftType)}',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                    color: cs.primary,
                  ),
                ),
                const Spacer(),
                TagBadge(text: '本地引擎已校验', color: lc.income),
              ],
            ),
            const SizedBox(height: 10),
            if (preview.originalMoney != null &&
                preview.originalMoney!.currency != 'CNY')
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  '原币 ${LedgerFormat.originalMoney(preview.originalMoney!, info: ctrl.currencyByCode(preview.originalMoney!.currency))}${preview.fx != null ? ' · 汇率 ${preview.fx!.rate} (${LedgerFormat.quoteSourceLabel(preview.fx!.source)})' : ''}',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: lc.prepaid,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            if (draftType == 'merchant_topup' || draftType == 'transfer')
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  '实扣 ${LedgerFormat.money(preview.paid?.amount ?? '0.00')}，到账本金 ${LedgerFormat.money(preview.received?.amount ?? preview.principal.amount)}${preview.feeAmount.isPositive ? '，含手续费 ${LedgerFormat.money(preview.feeAmount.amount)}' : ''}',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            for (final ch in preview.accountChanges)
              Padding(
                padding: const EdgeInsets.only(bottom: 5),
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
                      color: ch.delta.isPositive ? lc.income : lc.expense,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 14,
                      ),
                    ),
                  ],
                ),
              ),
            for (final pch in preview.pocketChanges)
              Padding(
                padding: const EdgeInsets.only(bottom: 5),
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
                      digits: ctrl.currencyByCode(pch.currency)?.digits ??
                          LedgerFormat.defaultDigits(pch.currency),
                      customSymbol:
                          LedgerFormat.currencySymbol(pch.currency).trim(),
                      showPlus: true,
                      color: pch.delta.isPositive ? lc.income : lc.expense,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 14,
                      ),
                    ),
                  ],
                ),
              ),
            const Divider(height: 16),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '资金收支：支 ${LedgerFormat.money(preview.reportImpact.cash.expenseDelta.amount, showPlus: true)}',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                Expanded(
                  child: Text(
                    '实际消费：支 ${LedgerFormat.money(preview.reportImpact.consumption.expenseDelta.amount, showPlus: true)}',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
