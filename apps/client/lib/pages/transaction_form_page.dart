import 'package:easy_ledger/easy_ledger.dart';
import 'package:material_ui/material_ui.dart';
import '../models/ledger_models.dart';
import '../state/ledger_controller.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../widgets/money_text.dart';
import '../widgets/state_views.dart';

/// Unified Create / Edit / Template-Instantiate Transaction Form.
/// Strictly enforces preview -> user confirmation -> commit with stable operationId.
class TransactionFormPage extends StatefulWidget {
  final TransactionRecord? editingTransaction;
  final Json? initialDraft;
  final List<String> needsInputFields;
  final String? initialType;

  const TransactionFormPage({
    super.key,
    this.editingTransaction,
    this.initialDraft,
    this.needsInputFields = const [],
    this.initialType,
  });

  @override
  State<TransactionFormPage> createState() => _TransactionFormPageState();
}

class _TransactionFormPageState extends State<TransactionFormPage> {
  // Supported form tabs: expense, income, merchant_topup, transfer, adjustment
  late String _type;
  late DateTime _occurredAt;

  String? _fromAccountId;
  String? _toAccountId;
  String? _accountId; // for adjustment
  String? _categoryId;

  // Fee settings for merchant_topup & transfer
  String _feeMode = 'none'; // none | included | additional
  String _feeCategoryId = 'cat_fee';
  bool _inputByPrincipal = false; // for additional fee: enter principal or paid

  final _amountCtrl = TextEditingController();
  final _feeAmountCtrl = TextEditingController();
  final _titleCtrl = TextEditingController();
  final _merchantCtrl = TextEditingController();
  final _tagsCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();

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

  @override
  void initState() {
    super.initState();
    _needsInput = List<String>.from(widget.needsInputFields);
    _type = widget.initialType ?? 'expense';
    _occurredAt = DateTime.now();
    WidgetsBinding.instance.addPostFrameCallback((_) => _initFromSource());
  }

  void _initFromSource() {
    final ctrl = LedgerScope.of(context);
    if (ctrl.fixedToday != null && !_isEditing) {
      final d = LedgerFormat.parseYmd(ctrl.fixedToday!);
      _occurredAt = DateTime(d.year, d.month, d.day, 12, 0);
    }

    final srcDraft = widget.editingTransaction?.draft ?? widget.initialDraft;
    if (srcDraft != null) {
      _applyDraft(srcDraft, keepOccurredAt: _isEditing);
    } else {
      _applySmartDefaults(ctrl);
    }
    setState(() {});
  }

  void _applyDraft(Json d, {required bool keepOccurredAt}) {
    final rawType = (d['type'] ?? 'expense') as String;
    _type = rawType == 'prepaid_purchase' ? 'expense' : rawType;
    if (keepOccurredAt && d['occurredAt'] is String) {
      final parsed = DateTime.tryParse(d['occurredAt'] as String);
      if (parsed != null) _occurredAt = parsed.toLocal();
    }
    _fromAccountId = d['fromAccountId'] as String?;
    _toAccountId = d['toAccountId'] as String?;
    _accountId = d['accountId'] as String?;
    _categoryId = d['categoryId'] as String?;
    _templateId = d['templateId'] as String?;
    _titleCtrl.text = (d['title'] ?? '') as String;
    _merchantCtrl.text = (d['merchant'] ?? '') as String;
    _noteCtrl.text = (d['note'] ?? '') as String;
    if (d['tags'] is List) {
      _tagsCtrl.text = (d['tags'] as List).map((e) => e.toString()).join(', ');
    }

    if (_type == 'income') {
      _amountCtrl.text = ((d['received'] as Map?)?['amount'] ?? '').toString();
    } else if (_type == 'adjustment') {
      _amountCtrl.text = ((d['delta'] as Map?)?['amount'] ?? '').toString();
    } else if (_type == 'merchant_topup' || _type == 'transfer') {
      final fee = d['fee'];
      if (fee is Map) {
        _feeMode = (fee['mode'] ?? 'none') as String;
        _feeCategoryId = (fee['categoryId'] ?? 'cat_fee') as String;
        _feeAmountCtrl.text = ((fee['money'] as Map?)?['amount'] ?? '').toString();
      } else {
        _feeMode = 'none';
      }
      if (d['paid'] is Map) {
        _inputByPrincipal = false;
        _amountCtrl.text = ((d['paid'] as Map)['amount'] ?? '').toString();
      } else if (d['principal'] is Map) {
        _inputByPrincipal = true;
        _amountCtrl.text = ((d['principal'] as Map)['amount'] ?? '').toString();
      }
    } else {
      _amountCtrl.text = ((d['paid'] as Map?)?['amount'] ?? '').toString();
    }

    final ctrl = LedgerScope.of(context);
    _applySmartDefaults(ctrl, preserveExisting: true);
  }

  void _applySmartDefaults(LedgerController ctrl, {bool preserveExisting = false}) {
    final wallets = ctrl.wallets?.items ?? const <WalletItem>[];
    final regularWallets = wallets.where((w) => !w.prepaid).toList();
    final prepaidWallets = wallets.where((w) => w.prepaid).toList();
    final cats = ctrl.categories?.items ?? const <CategoryNode>[];

    if (_type == 'expense') {
      if (!preserveExisting || _fromAccountId == null) {
        _fromAccountId ??= wallets.firstOrNull?.accountId;
      }
      if (!preserveExisting || _categoryId == null) {
        _categoryId ??= cats
            .where((c) => c.kind == 'expense' && c.id != 'cat_topup' && c.id != 'cat_fee')
            .firstOrNull
            ?.id;
      }
    } else if (_type == 'income') {
      if (!preserveExisting || _toAccountId == null) {
        _toAccountId ??= regularWallets.firstOrNull?.accountId;
      }
      if (!preserveExisting || _categoryId == null) {
        _categoryId ??= cats.where((c) => c.kind == 'income').firstOrNull?.id;
      }
    } else if (_type == 'merchant_topup') {
      if (!preserveExisting || _fromAccountId == null) {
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
    _feeAmountCtrl.dispose();
    _titleCtrl.dispose();
    _merchantCtrl.dispose();
    _tagsCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  void _markDirty() {
    if (_preview != null || _bannerError != null || _fieldErrors.isNotEmpty) {
      setState(() {
        _previewStale = _preview != null;
        _preview = null;
        _pendingOperationId = null;
        _bannerError = null;
        _fieldErrors = const {};
      });
    }
  }

  void _switchType(String next) {
    if (_type == next) return;
    final ctrl = LedgerScope.of(context);
    setState(() {
      _type = next;
      _categoryId = null;
      _feeMode = 'none';
      _feeAmountCtrl.clear();
      _inputByPrincipal = false;
      // Clear mismatched account selections cleanly.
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
      _preview = null;
      _previewStale = false;
      _pendingOperationId = null;
      _bannerError = null;
      _fieldErrors = const {};
    });
  }

  Json _buildPreviewPayload() {
    final amountText = _amountCtrl.text.trim();
    final tags = _tagsCtrl.text
        .split(RegExp(r'[,，\s]+'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();

    final payload = <String, dynamic>{
      'type': _type,
      'occurredAt': EasyLedger.timestamp(_occurredAt),
      'ledgerId': 'ledger_daily',
      if (_titleCtrl.text.trim().isNotEmpty) 'title': _titleCtrl.text.trim(),
      if (_merchantCtrl.text.trim().isNotEmpty)
        'merchant': _merchantCtrl.text.trim(),
      if (_noteCtrl.text.trim().isNotEmpty) 'note': _noteCtrl.text.trim(),
      if (tags.isNotEmpty) 'tags': tags,
      if (_templateId != null) 'templateId': _templateId,
    };

    if (_isEditing) {
      payload['id'] = widget.editingTransaction!.id;
      payload['expectedVersion'] = widget.editingTransaction!.version;
    }

    if (_type == 'expense') {
      if (_fromAccountId != null) payload['fromAccountId'] = _fromAccountId;
      if (_categoryId != null) payload['categoryId'] = _categoryId;
      if (amountText.isNotEmpty) {
        payload['paid'] = {'amount': amountText, 'currency': 'CNY'};
      }
    } else if (_type == 'income') {
      if (_toAccountId != null) payload['toAccountId'] = _toAccountId;
      if (_categoryId != null) payload['categoryId'] = _categoryId;
      if (amountText.isNotEmpty) {
        payload['received'] = {'amount': amountText, 'currency': 'CNY'};
      }
    } else if (_type == 'merchant_topup' || _type == 'transfer') {
      if (_fromAccountId != null) payload['fromAccountId'] = _fromAccountId;
      if (_toAccountId != null) payload['toAccountId'] = _toAccountId;
      if (_type == 'merchant_topup' && _categoryId != null) {
        payload['categoryId'] = _categoryId;
      }
      if (amountText.isNotEmpty) {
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

  Future<void> _runPreview() async {
    final ctrl = LedgerScope.of(context);
    final seq = ++_previewSeq;

    // Basic non-empty / decimal format check on client before SDK call.
    final amt = _amountCtrl.text.trim();
    if (amt.isEmpty) {
      setState(() {
        _fieldErrors = {'amount': '请输入金额'};
        _bannerError = '请填写有效的交易金额（最多两位小数）';
      });
      return;
    }
    final pattern = _type == 'adjustment'
        ? RegExp(r'^-?\d{1,12}(?:\.\d{1,2})?$')
        : RegExp(r'^\d{1,12}(?:\.\d{1,2})?$');
    if (!pattern.hasMatch(amt)) {
      setState(() {
        _fieldErrors = {
          'amount': _type == 'adjustment'
              ? '请输入十进制校正差额（可带负号，最多两位小数）'
              : '请输入正数十进制金额（最多两位小数）',
        };
      });
      return;
    }

    setState(() {
      _previewing = true;
      _bannerError = null;
      _fieldErrors = const {};
    });

    try {
      final payload = _buildPreviewPayload();
      final raw = await ctrl.ledger.call('transactions.preview', payload);
      if (!mounted || seq != _previewSeq) return;
      setState(() {
        _preview = TransactionPreview.fromJson(raw);
        _previewStale = false;
        _pendingOperationId = null;
      });
    } on LedgerException catch (e) {
      if (!mounted || seq != _previewSeq) return;
      final fe = <String, String>{};
      final rawField = e.details['field'];
      if (rawField is String) fe[rawField] = e.message;
      setState(() {
        _preview = null;
        _fieldErrors = fe;
        _bannerError = LedgerFormat.friendlyError(e);
      });
    } catch (e) {
      if (!mounted || seq != _previewSeq) return;
      setState(() => _bannerError = e.toString());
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
    _markDirty();
  }

  Future<void> _pickTemplate() async {
    final ctrl = LedgerScope.of(context);
    final templates = ctrl.templates;
    if (templates.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('暂无常用模板，可先在“模板”页创建或从交易详情保存')),
      );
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
      final needs = (res['needsInput'] as List? ?? []).map((e) => e.toString()).toList();
      if (!mounted) return;
      setState(() {
        _needsInput = needs;
        _applyDraft(draft, keepOccurredAt: false);
        _preview = null;
        _previewStale = false;
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(LedgerFormat.friendlyError(e))),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final lc = context.ledgerColors;
    final cs = Theme.of(context).colorScheme;

    final wallets = ctrl.wallets?.items ?? const <WalletItem>[];
    final regularWallets = wallets.where((w) => !w.prepaid).toList();
    final prepaidWallets = wallets.where((w) => w.prepaid).toList();
    final expenseCats =
        (ctrl.categories?.items ?? const <CategoryNode>[]).where((c) => c.kind == 'expense').toList();
    final incomeCats =
        (ctrl.categories?.items ?? const <CategoryNode>[]).where((c) => c.kind == 'income').toList();

    final selectedFromWallet = ctrl.walletByAccountId(_fromAccountId);
    final isAutoPrepaidPurchase =
        _type == 'expense' && (selectedFromWallet?.prepaid ?? false);

    return Scaffold(
      appBar: AppBar(
        title: Text(_isEditing ? '编辑交易' : '记一笔'),
        actions: [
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
                avatar: Icon(Icons.auto_awesome_rounded, size: 16, color: lc.prepaid),
                label: const Text('快捷 AI 记账'),
                selected: _showQuickAiMock,
                onSelected: (v) => setState(() => _showQuickAiMock = v),
              ),
            ),
        ],
      ),
      body: wallets.isEmpty
          ? EmptyStateCard(
              icon: Icons.account_balance_wallet_outlined,
              title: '请先创建一个钱包账户',
              subtitle: '记账需要选择付款或收款账户。前往钱包页创建银行卡或商家预付账户后即可开始记账。',
              primaryAction: FilledButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('返回'),
              ),
            )
          : Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: ListView(
                  padding: const EdgeInsets.all(20),
                  children: [
                    // Reserved Quick AI Entry card (only shown when preview toggle enabled)
                    if (_showQuickAiMock) ...[
                      Card(
                        color: lc.prepaidContainer.withValues(alpha: 0.45),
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
                                  Text(
                                    '自然语言快捷记账（第五阶段接入）',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w700,
                                      color: lc.prepaid,
                                    ),
                                  ),
                                  const Spacer(),
                                  TextButton(
                                    onPressed: () =>
                                        setState(() => _showQuickAiMock = false),
                                    child: const Text('切回普通表单'),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              const TextField(
                                enabled: false,
                                decoration: InputDecoration(
                                  hintText: '示例：微信午饭 35 元，打车 18 元（分笔预览确认）',
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],

                    // Template archived references warning
                    if (_needsInput.isNotEmpty) ...[
                      Container(
                        padding: const EdgeInsets.all(12),
                        margin: const EdgeInsets.only(bottom: 14),
                        decoration: BoxDecoration(
                          color: lc.warningContainer,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: lc.warning.withValues(alpha: 0.4)),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.warning_amber_rounded,
                                color: lc.warning, size: 20),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                '模板中以下字段原引用已归档，请重新选择：${_needsInput.map(LedgerFormat.fieldLabel).join('、')}',
                                style: TextStyle(
                                  fontSize: 13,
                                  color: lc.warning,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],

                    // Transaction Type Selector
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: SegmentedButton<String>(
                        segments: const [
                          ButtonSegment(
                            value: 'expense',
                            label: Text('支出 / 消费'),
                            icon: Icon(Icons.remove_circle_outline, size: 17),
                          ),
                          ButtonSegment(
                            value: 'merchant_topup',
                            label: Text('商家充值'),
                            icon: Icon(Icons.add_card_rounded, size: 17),
                          ),
                          ButtonSegment(
                            value: 'income',
                            label: Text('收入'),
                            icon: Icon(Icons.add_circle_outline, size: 17),
                          ),
                          ButtonSegment(
                            value: 'transfer',
                            label: Text('转账'),
                            icon: Icon(Icons.swap_horiz_rounded, size: 17),
                          ),
                          ButtonSegment(
                            value: 'adjustment',
                            label: Text('余额校正'),
                            icon: Icon(Icons.tune_rounded, size: 17),
                          ),
                        ],
                        selected: {_type},
                        onSelectionChanged: (s) => _switchType(s.first),
                      ),
                    ),
                    const SizedBox(height: 18),

                    // Auto prepaid_purchase detection callout
                    if (isAutoPrepaidPurchase)
                      Container(
                        padding: const EdgeInsets.all(12),
                        margin: const EdgeInsets.only(bottom: 16),
                        decoration: BoxDecoration(
                          color: lc.prepaidContainer.withValues(alpha: 0.65),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: lc.prepaid.withValues(alpha: 0.35)),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.info_outline_rounded,
                                color: lc.prepaid, size: 18),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                '已选不可提现商家余额：本次仅记录服务消费（自动识别为 prepaid_purchase），资金收支视图不重复计费，无需手动勾选去重。',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: lc.prepaid,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),

                    // Primary Form Card
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(18),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // Amount + principal/paid toggle for topup/transfer
                            if (_type == 'merchant_topup' || _type == 'transfer')
                              Padding(
                                padding: const EdgeInsets.only(bottom: 10),
                                child: Row(
                                  children: [
                                    const Text(
                                      '金额填写口径：',
                                      style: TextStyle(
                                          fontSize: 13, fontWeight: FontWeight.w600),
                                    ),
                                    const SizedBox(width: 8),
                                    ChoiceChip(
                                      label: const Text('按实扣总额 (paid)'),
                                      selected: !_inputByPrincipal,
                                      onSelected: (_) {
                                        setState(() => _inputByPrincipal = false);
                                        _markDirty();
                                      },
                                    ),
                                    const SizedBox(width: 8),
                                    ChoiceChip(
                                      label: const Text('按到账本金 (principal)'),
                                      selected: _inputByPrincipal,
                                      onSelected: (_) {
                                        setState(() => _inputByPrincipal = true);
                                        _markDirty();
                                      },
                                    ),
                                  ],
                                ),
                              ),

                            TextField(
                              controller: _amountCtrl,
                              keyboardType: const TextInputType.numberWithOptions(
                                decimal: true,
                                signed: true,
                              ),
                              style: const TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w700,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                              onChanged: (_) => _markDirty(),
                              decoration: InputDecoration(
                                labelText: _amountFieldLabel(),
                                prefixText: '¥ ',
                                hintText: _type == 'adjustment'
                                    ? '正数增加，负数减少，如 -15.00'
                                    : '0.00',
                                errorText: _fieldErrors['amount'] ??
                                    _fieldErrors['paid'] ??
                                    _fieldErrors['received'] ??
                                    _fieldErrors['principal'] ??
                                    _fieldErrors['delta'],
                              ),
                            ),
                            const SizedBox(height: 16),

                            // Account Pickers based on type
                            if (_type == 'expense')
                              _accountDropdown(
                                label: '付款账户',
                                value: _fromAccountId,
                                items: wallets,
                                errorText: _fieldErrors['fromAccountId'],
                                onChanged: (v) {
                                  setState(() => _fromAccountId = v);
                                  _markDirty();
                                },
                              ),
                            if (_type == 'income')
                              _accountDropdown(
                                label: '收款账户（可提现账户）',
                                value: _toAccountId,
                                items: regularWallets,
                                errorText: _fieldErrors['toAccountId'],
                                onChanged: (v) {
                                  setState(() => _toAccountId = v);
                                  _markDirty();
                                },
                              ),
                            if (_type == 'merchant_topup') ...[
                              _accountDropdown(
                                label: '扣款账户（普通可提现账户）',
                                value: _fromAccountId,
                                items: regularWallets,
                                errorText: _fieldErrors['fromAccountId'],
                                onChanged: (v) {
                                  setState(() => _fromAccountId = v);
                                  _markDirty();
                                },
                              ),
                              const SizedBox(height: 14),
                              if (prepaidWallets.isEmpty)
                                Container(
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: lc.warningContainer,
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Text(
                                    '暂无不可提现的商家预付账户，请先在“钱包”页新建一个商家预付账户。',
                                    style: TextStyle(color: lc.warning, fontSize: 13),
                                  ),
                                )
                              else
                                _accountDropdown(
                                  label: '充值目标（不可提现商家账户）',
                                  value: _toAccountId,
                                  items: prepaidWallets,
                                  errorText: _fieldErrors['toAccountId'],
                                  onChanged: (v) {
                                    setState(() => _toAccountId = v);
                                    _markDirty();
                                  },
                                ),
                            ],
                            if (_type == 'transfer') ...[
                              _accountDropdown(
                                label: '转出账户（普通可提现账户）',
                                value: _fromAccountId,
                                items: regularWallets,
                                errorText: _fieldErrors['fromAccountId'],
                                onChanged: (v) {
                                  setState(() => _fromAccountId = v);
                                  _markDirty();
                                },
                              ),
                              const SizedBox(height: 14),
                              _accountDropdown(
                                label: '转入账户（普通可提现账户）',
                                value: _toAccountId,
                                items: regularWallets,
                                errorText: _fieldErrors['toAccountId'],
                                onChanged: (v) {
                                  setState(() => _toAccountId = v);
                                  _markDirty();
                                },
                              ),
                            ],
                            if (_type == 'adjustment')
                              _accountDropdown(
                                label: '校正账户',
                                value: _accountId,
                                items: wallets,
                                errorText: _fieldErrors['accountId'],
                                onChanged: (v) {
                                  setState(() => _accountId = v);
                                  _markDirty();
                                },
                              ),

                            // Category picker
                            if (_type == 'expense' ||
                                _type == 'income' ||
                                _type == 'merchant_topup') ...[
                              const SizedBox(height: 14),
                              DropdownButtonFormField<String>(
                                initialValue: (_type == 'income' ? incomeCats : expenseCats)
                                        .any((c) => c.id == _categoryId)
                                    ? _categoryId
                                    : null,
                                decoration: InputDecoration(
                                  labelText: _type == 'merchant_topup'
                                      ? '本金归类（默认商家充值）'
                                      : '分类',
                                  errorText: _fieldErrors['categoryId'],
                                ),
                                items: (_type == 'income' ? incomeCats : expenseCats)
                                    .map(
                                      (c) => DropdownMenuItem(
                                        value: c.id,
                                        child: Text(
                                          c.parentId != null ? '↳ ${c.name}' : c.name,
                                        ),
                                      ),
                                    )
                                    .toList(),
                                onChanged: (v) {
                                  setState(() => _categoryId = v);
                                  _markDirty();
                                },
                              ),
                            ],

                            // Fee section for merchant_topup / transfer
                            if (_type == 'merchant_topup' || _type == 'transfer') ...[
                              const SizedBox(height: 16),
                              const Text(
                                '手续费规则',
                                style: TextStyle(
                                    fontSize: 13.5, fontWeight: FontWeight.w600),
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
                                    label: const Text('内扣手续费 (included)'),
                                    selected: _feeMode == 'included',
                                    onSelected: (_) {
                                      setState(() => _feeMode = 'included');
                                      _markDirty();
                                    },
                                  ),
                                  ChoiceChip(
                                    label: const Text('额外收取 (additional)'),
                                    selected: _feeMode == 'additional',
                                    onSelected: (_) {
                                      setState(() => _feeMode = 'additional');
                                      _markDirty();
                                    },
                                  ),
                                ],
                              ),
                              if (_feeMode != 'none') ...[
                                const SizedBox(height: 12),
                                Row(
                                  children: [
                                    Expanded(
                                      child: TextField(
                                        controller: _feeAmountCtrl,
                                        keyboardType:
                                            const TextInputType.numberWithOptions(
                                                decimal: true),
                                        onChanged: (_) => _markDirty(),
                                        decoration: InputDecoration(
                                          labelText: '手续费金额（CNY）',
                                          prefixText: '¥ ',
                                          errorText: _fieldErrors['fee.money'],
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: DropdownButtonFormField<String>(
                                        initialValue: expenseCats
                                                .any((c) => c.id == _feeCategoryId)
                                            ? _feeCategoryId
                                            : expenseCats.firstOrNull?.id,
                                        decoration: const InputDecoration(
                                            labelText: '手续费分类'),
                                        items: expenseCats
                                            .map(
                                              (c) => DropdownMenuItem(
                                                value: c.id,
                                                child: Text(c.name),
                                              ),
                                            )
                                            .toList(),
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

                            const SizedBox(height: 14),
                            // Date & Time
                            ListTile(
                              contentPadding:
                                  const EdgeInsets.symmetric(horizontal: 12),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                                side: BorderSide(color: lc.borderSubtle),
                              ),
                              leading: const Icon(Icons.event_rounded),
                              title: const Text('交易时间'),
                              subtitle: Text(
                                '${LedgerFormat.dateYmd(_occurredAt)} ${LedgerFormat.shortTime(EasyLedger.timestamp(_occurredAt))}',
                              ),
                              trailing:
                                  const Icon(Icons.edit_calendar_rounded, size: 18),
                              onTap: _pickDateTime,
                            ),
                            if (_fieldErrors['occurredAt'] != null)
                              Padding(
                                padding: const EdgeInsets.only(top: 6, left: 12),
                                child: Text(
                                  _fieldErrors['occurredAt']!,
                                  style: TextStyle(color: lc.expense, fontSize: 12),
                                ),
                              ),

                            const SizedBox(height: 14),
                            // Optional Details
                            Row(
                              children: [
                                Expanded(
                                  child: TextField(
                                    controller: _titleCtrl,
                                    onChanged: (_) => _markDirty(),
                                    decoration: const InputDecoration(
                                      labelText: '标题 / 用途（可选）',
                                      hintText: '如 午餐、数字服务、商家充值',
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: TextField(
                                    controller: _merchantCtrl,
                                    onChanged: (_) => _markDirty(),
                                    decoration: const InputDecoration(
                                      labelText: '商家（可选）',
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            TextField(
                              controller: _tagsCtrl,
                              onChanged: (_) => _markDirty(),
                              decoration: const InputDecoration(
                                labelText: '标签（可选，逗号或空格分隔）',
                                hintText: '如 工作, 报销',
                              ),
                            ),
                            const SizedBox(height: 12),
                            TextField(
                              controller: _noteCtrl,
                              onChanged: (_) => _markDirty(),
                              maxLines: 2,
                              decoration: const InputDecoration(
                                labelText: '备注（可选）',
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),

                    // Stale preview banner
                    if (_previewStale && _preview == null) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 10),
                        decoration: BoxDecoration(
                          color: lc.warningContainer,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.refresh_rounded,
                                color: lc.warning, size: 18),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                '输入内容已修改，旧预览已失效。请点击“预览入账影响”重新核对金额。',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: lc.warning,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],

                    // Error Banner
                    if (_bannerError != null) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: lc.expenseContainer,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.error_outline_rounded,
                                color: lc.expense, size: 19),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _bannerError!,
                                style: TextStyle(
                                  fontSize: 13,
                                  color: lc.expense,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],

                    // Live Business Engine Preview Result Card
                    if (_preview != null) ...[
                      const SizedBox(height: 16),
                      _PreviewSummaryCard(
                        preview: _preview!,
                        ctrl: ctrl,
                        cs: cs,
                        lc: lc,
                      ),
                    ],

                    const SizedBox(height: 18),
                    // Action Buttons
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
                            label: Text(_preview == null ? '预览入账影响' : '重新预览'),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: (_preview != null &&
                                    _preview!.canCommit &&
                                    !_committing)
                                ? _commit
                                : null,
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
                            label: Text(_isEditing ? '确认更新' : '确认保存'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 24),
                  ],
                ),
              ),
            ),
    );
  }

  String _amountFieldLabel() {
    if (_type == 'income') return '实际到账金额（CNY）';
    if (_type == 'adjustment') return '余额校正差额（CNY，可正可负）';
    if (_type == 'merchant_topup' || _type == 'transfer') {
      return _inputByPrincipal ? '到账本金（CNY）' : '钱包实扣总额（CNY）';
    }
    return '实付金额（CNY）';
  }

  Widget _accountDropdown({
    required String label,
    required String? value,
    required List<WalletItem> items,
    required ValueChanged<String?> onChanged,
    String? errorText,
  }) {
    final validVal = items.any((w) => w.accountId == value) ? value : null;
    return DropdownButtonFormField<String>(
      initialValue: validVal,
      decoration: InputDecoration(labelText: label, errorText: errorText),
      items: items
          .map(
            (w) => DropdownMenuItem(
              value: w.accountId,
              child: Text(
                '${w.name}${w.prepaid ? ' [预付]' : ''} · 余额 ${LedgerFormat.money(w.balance.amount)}',
                overflow: TextOverflow.ellipsis,
              ),
            ),
          )
          .toList(),
      onChanged: onChanged,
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
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: cs.primary.withValues(alpha: 0.4)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.verified_rounded, color: cs.primary, size: 19),
                const SizedBox(width: 8),
                Text(
                  '入账预览 · ${LedgerFormat.txTypeLabel(draftType)}',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14.5,
                    color: cs.primary,
                  ),
                ),
                const Spacer(),
                TagBadge(text: '已由本地引擎校验', color: lc.income),
              ],
            ),
            const SizedBox(height: 12),
            // Plain-language breakdown for topup/transfer with fee
            if (draftType == 'merchant_topup' || draftType == 'transfer')
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(
                  '实扣 ${LedgerFormat.money(preview.paid?.amount ?? '0.00')}，到账本金 ${LedgerFormat.money(preview.received?.amount ?? preview.principal.amount)}${preview.feeAmount.isPositive ? '，含手续费 ${LedgerFormat.money(preview.feeAmount.amount)}' : ''}',
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            for (final ch in preview.accountChanges)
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
                      color: ch.delta.isPositive ? lc.income : lc.expense,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 14.5,
                      ),
                    ),
                  ],
                ),
              ),
            const Divider(height: 18),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('资金收支视图 (cash)',
                          style: TextStyle(fontSize: 11.5, color: lc.textSecondary)),
                      const SizedBox(height: 3),
                      Text(
                        '支出 ${LedgerFormat.money(preview.reportImpact.cash.expenseDelta.amount, showPlus: true)} · 收入 ${LedgerFormat.money(preview.reportImpact.cash.incomeDelta.amount, showPlus: true)}',
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('实际消费视图 (consumption)',
                          style: TextStyle(fontSize: 11.5, color: lc.textSecondary)),
                      const SizedBox(height: 3),
                      Text(
                        '支出 ${LedgerFormat.money(preview.reportImpact.consumption.expenseDelta.amount, showPlus: true)} · 收入 ${LedgerFormat.money(preview.reportImpact.consumption.incomeDelta.amount, showPlus: true)}',
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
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
