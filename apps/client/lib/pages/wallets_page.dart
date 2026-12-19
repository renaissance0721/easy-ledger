import 'package:easy_ledger/easy_ledger.dart';
import 'package:material_ui/material_ui.dart';
import '../models/ledger_models.dart';
import '../state/ledger_controller.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../widgets/money_text.dart';
import '../widgets/state_views.dart';
import '../widgets/transaction_detail_pane.dart';
import '../widgets/transaction_tile.dart';
import 'transaction_form_page.dart';

class WalletsPage extends StatefulWidget {
  const WalletsPage({super.key});

  @override
  State<WalletsPage> createState() => _WalletsPageState();
}

class _WalletsPageState extends State<WalletsPage> {
  bool _includeArchived = false;
  String? _selectedWalletId;

  Future<void> _openWalletEditor({WalletItem? editing}) async {
    final saved = await showDialog<WalletItem>(
      context: context,
      builder: (_) => _WalletEditorDialog(editing: editing),
    );
    if (saved != null && mounted) {
      setState(() => _selectedWalletId = saved.id);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            editing == null
                ? '钱包“${saved.name}”已保存到本机（期初 ${LedgerFormat.money(saved.opening.amount)}）'
                : '钱包“${saved.name}”已更新',
          ),
        ),
      );
    }
  }

  Future<void> _toggleArchive(WalletItem w) async {
    final ctrl = LedgerScope.of(context);
    try {
      if (w.archived) {
        await ctrl.ledger.call('wallets.save', {
          'id': w.id,
          'expectedVersion': w.version,
          'archived': false,
          'operationId': EasyLedger.operationId(),
        });
      } else {
        await ctrl.ledger.call('wallets.archive', {
          'id': w.id,
          'expectedVersion': w.version,
          'operationId': EasyLedger.operationId(),
        });
      }
      await ctrl.refreshAll();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(w.archived ? '已恢复钱包“${w.name}”' : '已归档钱包“${w.name}”')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(LedgerFormat.friendlyError(e))),
      );
    }
  }

  Future<void> _openAdjustment(WalletItem w) async {
    final saved = await Navigator.of(context).push<TransactionRecord>(
      MaterialPageRoute(
        builder: (_) => TransactionFormPage(
          initialType: 'adjustment',
          initialDraft: {
            'type': 'adjustment',
            'accountId': w.accountId,
            'title': '${w.name} 余额校正',
          },
        ),
      ),
    );
    if (saved != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('余额校正已保存到本机（不计入收支）')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final lc = context.ledgerColors;
    final cs = Theme.of(context).colorScheme;
    final wide = MediaQuery.sizeOf(context).width >= 960;

    final data = _includeArchived ? ctrl.allWallets : ctrl.wallets;
    if (ctrl.initializing && data == null) {
      return const LoadingStateView();
    }
    if (data == null) {
      return ErrorStateCard(
        error: ctrl.lastError ?? '无法读取钱包列表',
        onRetry: ctrl.refreshAll,
      );
    }

    final regular = data.items.where((w) => !w.prepaid).toList();
    final prepaid = data.items.where((w) => w.prepaid).toList();

    WalletItem? selectedWallet;
    if (_selectedWalletId != null) {
      selectedWallet = data.items.where((w) => w.id == _selectedWalletId).firstOrNull;
    }
    selectedWallet ??= data.items.firstOrNull;

    final listBody = ListView(
      padding: const EdgeInsets.all(18),
      children: [
        // Asset split summary banner
        Row(
          children: [
            Expanded(
              child: Card(
                color: cs.primary.withValues(alpha: 0.08),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('可用资金总额',
                          style: TextStyle(fontSize: 12, color: cs.primary, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 6),
                      MoneyText(
                        data.available.amount,
                        shrinkDecimals: true,
                        style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Card(
                color: lc.prepaidContainer.withValues(alpha: 0.7),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('受限预付余额（不可提现）',
                          style: TextStyle(fontSize: 12, color: lc.prepaid, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 6),
                      MoneyText(
                        data.prepaid.amount,
                        shrinkDecimals: true,
                        color: lc.prepaid,
                        style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),

        if (data.items.isEmpty)
          EmptyStateCard(
            icon: Icons.account_balance_wallet_outlined,
            title: '还没有钱包账户',
            subtitle: '创建银行卡、现金或不可提现的商家预付钱包，并为每个账户设置期初日期与期初金额。',
            primaryAction: FilledButton.icon(
              onPressed: () => _openWalletEditor(),
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('新建钱包与期初余额'),
            ),
          )
        else ...[
          if (regular.isNotEmpty) ...[
            _SectionHeader(title: '可用资金账户（可提现）', count: regular.length),
            const SizedBox(height: 8),
            for (final w in regular) ...[
              _WalletCard(
                wallet: w,
                selected: wide && selectedWallet?.id == w.id,
                onTap: () {
                  if (wide) {
                    setState(() => _selectedWalletId = w.id);
                  } else {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => _WalletDetailPage(
                          wallet: w,
                          onEdit: () => _openWalletEditor(editing: w),
                          onAdjust: () => _openAdjustment(w),
                          onArchive: () => _toggleArchive(w),
                        ),
                      ),
                    );
                  }
                },
                onEdit: () => _openWalletEditor(editing: w),
                onAdjust: () => _openAdjustment(w),
                onArchive: () => _toggleArchive(w),
              ),
              const SizedBox(height: 10),
            ],
            const SizedBox(height: 10),
          ],
          if (prepaid.isNotEmpty) ...[
            _SectionHeader(title: '不可提现预付 / 商家余额', count: prepaid.length),
            const SizedBox(height: 8),
            for (final w in prepaid) ...[
              _WalletCard(
                wallet: w,
                selected: wide && selectedWallet?.id == w.id,
                onTap: () {
                  if (wide) {
                    setState(() => _selectedWalletId = w.id);
                  } else {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => _WalletDetailPage(
                          wallet: w,
                          onEdit: () => _openWalletEditor(editing: w),
                          onAdjust: () => _openAdjustment(w),
                          onArchive: () => _toggleArchive(w),
                        ),
                      ),
                    );
                  }
                },
                onEdit: () => _openWalletEditor(editing: w),
                onAdjust: () => _openAdjustment(w),
                onArchive: () => _toggleArchive(w),
              ),
              const SizedBox(height: 10),
            ],
          ],
        ],
      ],
    );

    return Scaffold(
      appBar: AppBar(
        title: const Text('钱包与期初余额'),
        actions: [
          FilterChip(
            label: const Text('含已归档'),
            selected: _includeArchived,
            onSelected: (v) => setState(() => _includeArchived = v),
          ),
          const SizedBox(width: 8),
          FilledButton.icon(
            onPressed: () => _openWalletEditor(),
            icon: const Icon(Icons.add_rounded, size: 18),
            label: const Text('新建钱包'),
          ),
          const SizedBox(width: 14),
        ],
      ),
      body: wide && selectedWallet != null
          ? Row(
              children: [
                Expanded(flex: 5, child: listBody),
                VerticalDivider(width: 1, color: lc.borderSubtle),
                Expanded(
                  flex: 6,
                  child: _WalletDetailPane(
                    wallet: selectedWallet,
                    onEdit: () => _openWalletEditor(editing: selectedWallet),
                    onAdjust: () => _openAdjustment(selectedWallet!),
                    onArchive: () => _toggleArchive(selectedWallet!),
                  ),
                ),
              ],
            )
          : listBody,
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String title;
  final int count;

  const _SectionHeader({required this.title, required this.count});

  @override
  Widget build(BuildContext context) {
    final lc = context.ledgerColors;
    return Row(
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: lc.textSecondary,
          ),
        ),
        const SizedBox(width: 6),
        Text(
          '($count)',
          style: TextStyle(fontSize: 12, color: lc.textSecondary),
        ),
      ],
    );
  }
}

class _WalletCard extends StatelessWidget {
  final WalletItem wallet;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onEdit;
  final VoidCallback onAdjust;
  final VoidCallback onArchive;

  const _WalletCard({
    required this.wallet,
    required this.selected,
    required this.onTap,
    required this.onEdit,
    required this.onAdjust,
    required this.onArchive,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final lc = context.ledgerColors;
    final accent = wallet.color != null
        ? LedgerIcons.parseColor(wallet.color)
        : (wallet.prepaid ? lc.prepaid : cs.primary);

    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: selected ? cs.primary : lc.borderSubtle,
          width: selected ? 1.8 : 1,
        ),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.13),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  LedgerIcons.forWallet(wallet.icon, wallet.type),
                  color: accent,
                  size: 22,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          wallet.name,
                          style: const TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w700,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                        TagBadge(
                          text: wallet.prepaid ? '不可提现预付' : '可提现',
                          color: wallet.prepaid ? lc.prepaid : cs.primary,
                        ),
                        if (wallet.archived)
                          TagBadge(
                            text: '已归档',
                            color: lc.textSecondary,
                            background: lc.surfaceSubtle,
                          ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    Text(
                      [
                        LedgerFormat.walletTypeLabel(wallet.type),
                        if (wallet.displaySubtitle.isNotEmpty)
                          wallet.displaySubtitle,
                        '期初 ${wallet.openingDate} (${LedgerFormat.money(wallet.opening.amount)})',
                      ].join(' · '),
                      style: TextStyle(fontSize: 12, color: lc.textSecondary),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  MoneyText(
                    wallet.balance.amount,
                    currency: wallet.currency,
                    shrinkDecimals: true,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    wallet.currency,
                    style: TextStyle(fontSize: 11, color: lc.textSecondary),
                  ),
                ],
              ),
              PopupMenuButton<String>(
                onSelected: (v) {
                  if (v == 'edit') onEdit();
                  if (v == 'adjust') onAdjust();
                  if (v == 'archive') onArchive();
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(value: 'edit', child: Text('编辑资料')),
                  if (!wallet.archived)
                    const PopupMenuItem(value: 'adjust', child: Text('余额校正')),
                  PopupMenuItem(
                    value: 'archive',
                    child: Text(wallet.archived ? '恢复钱包' : '归档钱包'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WalletDetailPage extends StatelessWidget {
  final WalletItem wallet;
  final VoidCallback onEdit;
  final VoidCallback onAdjust;
  final VoidCallback onArchive;

  const _WalletDetailPage({
    required this.wallet,
    required this.onEdit,
    required this.onAdjust,
    required this.onArchive,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(wallet.name)),
      body: _WalletDetailPane(
        wallet: wallet,
        onEdit: onEdit,
        onAdjust: onAdjust,
        onArchive: onArchive,
      ),
    );
  }
}

class _WalletDetailPane extends StatefulWidget {
  final WalletItem wallet;
  final VoidCallback onEdit;
  final VoidCallback onAdjust;
  final VoidCallback onArchive;

  const _WalletDetailPane({
    required this.wallet,
    required this.onEdit,
    required this.onAdjust,
    required this.onArchive,
  });

  @override
  State<_WalletDetailPane> createState() => _WalletDetailPaneState();
}

class _WalletDetailPaneState extends State<_WalletDetailPane> {
  List<TransactionRecord> _txs = const [];
  bool _loading = true;
  int _lastRev = -1;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final rev = LedgerScope.of(context).dataRevision;
    if (_lastRev != rev) {
      _lastRev = rev;
      _loadHistory();
    }
  }

  @override
  void didUpdateWidget(covariant _WalletDetailPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.wallet.id != widget.wallet.id) {
      _loadHistory();
    }
  }

  Future<void> _loadHistory() async {
    final ctrl = LedgerScope.of(context);
    setState(() => _loading = true);
    try {
      final raw = await ctrl.ledger.call('transactions.search', {
        'walletId': widget.wallet.id,
        'view': ctrl.view,
        'limit': 50,
      });
      final page = TransactionPageData.fromJson(raw);
      if (!mounted) return;
      setState(() {
        _txs = page.items;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = LedgerScope.of(context);
    final lc = context.ledgerColors;
    final w = ctrl.walletById(widget.wallet.id) ?? widget.wallet;

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      w.name,
                      style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(width: 8),
                    TagBadge(
                      text: w.prepaid ? '不可提现预付' : '可提现账户',
                      color: w.prepaid ? lc.prepaid : Theme.of(context).colorScheme.primary,
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                MoneyText(
                  w.balance.amount,
                  shrinkDecimals: true,
                  style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 16,
                  runSpacing: 6,
                  children: [
                    Text('期初日期：${w.openingDate}',
                        style: TextStyle(fontSize: 12.5, color: lc.textSecondary)),
                    Text('期初金额：${LedgerFormat.money(w.opening.amount)}',
                        style: TextStyle(fontSize: 12.5, color: lc.textSecondary)),
                    Text('计入可用资产：${w.includeInAssets ? '是' : '否'}',
                        style: TextStyle(fontSize: 12.5, color: lc.textSecondary)),
                    Text('账户 ID：${w.accountId}',
                        style: TextStyle(fontSize: 12, color: lc.textSecondary)),
                  ],
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: widget.onEdit,
                      icon: const Icon(Icons.edit_outlined, size: 17),
                      label: const Text('编辑资料'),
                    ),
                    if (!w.archived)
                      OutlinedButton.icon(
                        onPressed: widget.onAdjust,
                        icon: const Icon(Icons.tune_rounded, size: 17),
                        label: const Text('余额校正'),
                      ),
                    OutlinedButton.icon(
                      onPressed: widget.onArchive,
                      icon: Icon(
                        w.archived ? Icons.unarchive_outlined : Icons.archive_outlined,
                        size: 17,
                      ),
                      label: Text(w.archived ? '恢复钱包' : '归档'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Text(
          '该账户全部真实流水（${_txs.length} 笔）',
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 10),
        if (_loading)
          const Padding(
            padding: EdgeInsets.all(24),
            child: LoadingStateView(message: '加载钱包流水...'),
          )
        else if (_txs.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Center(
                child: Text('该钱包暂无关联交易流水',
                    style: TextStyle(color: lc.textSecondary)),
              ),
            ),
          )
        else
          Card(
            child: Column(
              children: [
                for (int i = 0; i < _txs.length; i++) ...[
                  if (i > 0) const Divider(),
                  TransactionTile(
                    tx: _txs[i],
                    view: ctrl.view,
                    onTap: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) =>
                              TransactionDetailPage(transactionId: _txs[i].id),
                        ),
                      );
                    },
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }
}

class _WalletEditorDialog extends StatefulWidget {
  final WalletItem? editing;

  const _WalletEditorDialog({this.editing});

  @override
  State<_WalletEditorDialog> createState() => _WalletEditorDialogState();
}

class _WalletEditorDialogState extends State<_WalletEditorDialog> {
  final _nameCtrl = TextEditingController();
  final _openingCtrl = TextEditingController(text: '0.00');
  final _institutionCtrl = TextEditingController();
  final _aliasCtrl = TextEditingController();
  final _last4Ctrl = TextEditingController();
  final _noteCtrl = TextEditingController();

  String _type = 'bank';
  bool _prepaid = false;
  bool _includeInAssets = true;
  late String _openingDate;
  String _icon = 'bank';
  String _color = '#0F766E';

  bool _saving = false;
  String? _error;

  bool get _isEditing => widget.editing != null;

  @override
  void initState() {
    super.initState();
    _openingDate = LedgerFormat.dateYmd(DateTime.now());
    final e = widget.editing;
    if (e != null) {
      _nameCtrl.text = e.name;
      _openingCtrl.text = e.opening.amount;
      _openingDate = e.openingDate;
      _type = e.type;
      _prepaid = e.prepaid;
      _includeInAssets = e.includeInAssets;
      _institutionCtrl.text = e.institution ?? '';
      _aliasCtrl.text = e.alias ?? '';
      _last4Ctrl.text = e.last4 ?? '';
      _noteCtrl.text = e.note ?? '';
      _icon = e.icon ?? e.type;
      _color = e.color ?? '#0F766E';
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final ctrl = LedgerScope.of(context);
        if (ctrl.fixedToday != null && mounted) {
          setState(() => _openingDate = ctrl.fixedToday!);
        }
      });
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _openingCtrl.dispose();
    _institutionCtrl.dispose();
    _aliasCtrl.dispose();
    _last4Ctrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      setState(() => _error = '请输入钱包名称');
      return;
    }
    final ctrl = LedgerScope.of(context);
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final args = <String, dynamic>{
        'operationId': EasyLedger.operationId(),
        'name': name,
        'type': _type,
        'includeInAssets': _prepaid ? false : _includeInAssets,
        'icon': _icon,
        'color': _color,
        if (_institutionCtrl.text.trim().isNotEmpty)
          'institution': _institutionCtrl.text.trim(),
        if (_aliasCtrl.text.trim().isNotEmpty) 'alias': _aliasCtrl.text.trim(),
        if (_last4Ctrl.text.trim().isNotEmpty) 'last4': _last4Ctrl.text.trim(),
        if (_noteCtrl.text.trim().isNotEmpty) 'note': _noteCtrl.text.trim(),
      };
      if (_isEditing) {
        args['id'] = widget.editing!.id;
        args['expectedVersion'] = widget.editing!.version;
      } else {
        args['prepaid'] = _prepaid;
        args['withdrawable'] = !_prepaid;
        args['opening'] = {
          'amount': _openingCtrl.text.trim().isEmpty
              ? '0.00'
              : _openingCtrl.text.trim(),
          'currency': 'CNY',
        };
        args['openingDate'] = _openingDate;
      }
      final raw = await ctrl.ledger.call('wallets.save', args);
      await ctrl.refreshAll();
      if (!mounted) return;
      Navigator.of(context).pop(WalletItem.fromJson(raw));
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = LedgerFormat.friendlyError(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _pickOpeningDate() async {
    final current = LedgerFormat.parseYmd(_openingDate);
    final picked = await showDatePicker(
      context: context,
      initialDate: current,
      firstDate: DateTime(2000),
      lastDate: DateTime(2035),
      locale: const Locale('zh', 'CN'),
    );
    if (picked != null && mounted) {
      setState(() => _openingDate = LedgerFormat.dateYmd(picked));
    }
  }

  @override
  Widget build(BuildContext context) {
    final lc = context.ledgerColors;
    return AlertDialog(
      title: Text(_isEditing ? '编辑钱包资料' : '新建钱包与期初余额'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _nameCtrl,
                decoration: const InputDecoration(
                  labelText: '钱包名称 *',
                  hintText: '如 招商银行储蓄卡、云服务商家余额',
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _type,
                decoration: const InputDecoration(labelText: '钱包类型'),
                items: const [
                  DropdownMenuItem(value: 'bank', child: Text('银行卡 / 银行账户')),
                  DropdownMenuItem(value: 'wechat', child: Text('微信')),
                  DropdownMenuItem(value: 'alipay', child: Text('支付宝')),
                  DropdownMenuItem(value: 'cash', child: Text('现金')),
                  DropdownMenuItem(value: 'merchant', child: Text('不可提现商家预付账户')),
                  DropdownMenuItem(value: 'custom', child: Text('自定义钱包')),
                ],
                onChanged: (v) {
                  if (v == null) return;
                  setState(() {
                    _type = v;
                    _icon = v;
                    if (!_isEditing) {
                      _prepaid = v == 'merchant';
                      if (_prepaid) _includeInAssets = false;
                    }
                  });
                },
              ),
              const SizedBox(height: 12),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('不可提现预付账户'),
                subtitle: Text(
                  _prepaid
                      ? '充值时确认资金支出，消费时仅在实际消费视图统计'
                      : '普通可提现账户，转入不计支出，消费时确认支出',
                  style: TextStyle(fontSize: 12, color: lc.textSecondary),
                ),
                value: _prepaid,
                onChanged: _isEditing
                    ? null
                    : (v) => setState(() {
                          _prepaid = v;
                          if (v) _includeInAssets = false;
                        }),
              ),
              if (!_prepaid)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('计入可用资金总览'),
                  value: _includeInAssets,
                  onChanged: (v) => setState(() => _includeInAssets = v),
                ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _openingCtrl,
                      enabled: !_isEditing,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                        signed: true,
                      ),
                      decoration: InputDecoration(
                        labelText: '期初余额（CNY）',
                        prefixText: '¥ ',
                        helperText: _isEditing ? '期初不可修改，请用余额校正' : null,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: InkWell(
                      onTap: _isEditing ? null : _pickOpeningDate,
                      child: InputDecorator(
                        decoration: const InputDecoration(
                          labelText: '期初日期',
                          suffixIcon: Icon(Icons.calendar_today_rounded, size: 17),
                        ),
                        child: Text(_openingDate),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _institutionCtrl,
                      decoration: const InputDecoration(labelText: '机构（可选）'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _last4Ctrl,
                      decoration: const InputDecoration(labelText: '尾号（可选）'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              const Text('色标', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final c in LedgerIcons.palette)
                    GestureDetector(
                      onTap: () => setState(() => _color = LedgerIcons.toHex(c)),
                      child: Container(
                        width: 26,
                        height: 26,
                        decoration: BoxDecoration(
                          color: c,
                          shape: BoxShape.circle,
                          border: _color == LedgerIcons.toHex(c)
                              ? Border.all(
                                  color: Theme.of(context).colorScheme.onSurface,
                                  width: 2.5,
                                )
                              : null,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _noteCtrl,
                decoration: const InputDecoration(labelText: '备注（可选）'),
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(_error!, style: TextStyle(color: lc.expense, fontSize: 13)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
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
