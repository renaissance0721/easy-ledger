import 'dart:async';
import 'package:easy_ledger/easy_ledger.dart';
import 'package:material_ui/material_ui.dart';
import '../models/ledger_models.dart';
import '../services/platform_bridge.dart';
import '../utils/formatters.dart';

enum StorageMode {
  localFile,
  demoSeeded,
  demoEmpty,
}

/// Shared application state & coordinator owning a single [EasyLedger] instance.
/// Pages never instantiate [EasyLedger] directly and never compute accounting sums.
class LedgerController extends ChangeNotifier {
  EasyLedger? _ledger;
  StorageMode _storageMode = StorageMode.localFile;
  String? _dbPath;
  String? _fixedToday;

  ThemeMode _themeMode = ThemeMode.light;
  String _view = 'cash'; // 'cash' | 'consumption'
  int _weekStartsOn = 1; // 1 = Monday

  /// V0.1.0 default: hide unimplemented AI entry points in test builds.
  /// Can be toggled in Settings -> AI Preview to inspect reserved layout slots.
  bool _showAiPreviewSlots = false;

  bool _initializing = true;
  bool _loading = false;
  Object? _lastError;
  int _dataRevision = 0;
  int _refreshToken = 0;
  int _dashboardToken = 0;

  DashboardData? _dashboard;
  WalletListData? _wallets;
  WalletListData? _allWalletsIncludingArchived;
  List<WalletTypeDef> _walletTypes = const [];
  List<CurrencyInfo> _currencies = const [
    CurrencyInfo(code: 'CNY', name: '人民币', symbol: '¥', digits: 2),
  ];
  List<LedgerItem> _ledgers = const [];
  List<LedgerItem> _allLedgersIncludingArchived = const [];
  /// `null` means cross-ledger deduplicated view across all ledgers ("全部账本").
  String? _activeLedgerId;
  CategoryTreeData? _categories;
  CategoryTreeData? _allCategoriesIncludingArchived;
  List<TemplateItem> _templates = const [];
  List<TemplateItem> _allTemplatesIncludingArchived = const [];
  List<PaymentChannelItem> _paymentChannels = const [];
  List<PaymentChannelItem> _allPaymentChannelsIncludingArchived = const [];
  PendingSummary _pendingSummary = PendingSummary.empty;
  List<PendingOrder> _openPending = const [];

  // Pre-warmed first page of TransactionsPage (keyed by revision + view + ledgerId)
  TransactionPageData? _warmedTxPage;
  int _warmedTxRev = -1;
  String _warmedTxView = '';
  String? _warmedTxLedgerId;

  // Phase 3: Due-sync coordination (serialized, deduped per foreground session).
  bool _syncingDue = false;
  bool _maintenanceBusy = false;
  SyncDueResult? _lastSyncDue;
  final Set<String> _acknowledgedDueSignatures = <String>{};
  List<OccurrenceItem> _unseenDueItems = const [];
  String? _lastSyncDate;

  // Phase 4: Optional multi-device VPS sync state
  static const Duration autoSyncPollInterval = Duration(seconds: 20);
  static const Duration autoPushDebounce = Duration(milliseconds: 900);
  static const Duration autoSyncErrorCooldown = Duration(seconds: 15);

  SyncStatusData _syncStatus = const SyncStatusData();
  bool _syncingNow = false;
  Future<void>? _syncRunInFlight;
  NetworkProxyConfig _networkProxy = const NetworkProxyConfig();
  String _displayTimezone = 'system';
  List<String> _dashboardWalletIds = const [];
  Timer? _autoPushTimer;
  Timer? _foregroundPollTimer;
  bool _appInForeground = true;
  DateTime? _lastAutoSyncFailure;
  String? _lastKnownCalendarDay;
  bool _disposed = false;

  /// Separate remembered expand state for Expense and Income trees in CategoriesPage.
  final Map<String, Set<String>> _expandedCategories = {
    'expense': <String>{},
    'income': <String>{},
  };

  LedgerController();

  EasyLedger get ledger {
    final l = _ledger;
    if (l == null) {
      throw const LedgerException('ENGINE_STOPPED', '本地引擎尚未初始化');
    }
    return l;
  }

  bool get isReady => _ledger != null && !_initializing;
  bool get initializing => _initializing;
  bool get loading => _loading;
  Object? get lastError => _lastError;
  int get dataRevision => _dataRevision;

  StorageMode get storageMode => _storageMode;
  String? get dbPath => _dbPath;
  String? get fixedToday => _fixedToday;
  String get effectiveToday =>
      _fixedToday ?? LedgerFormat.dateYmd(LedgerFormat.nowInDisplayTimezone());

  ThemeMode get themeMode => _themeMode;
  String get view => _view;
  int get weekStartsOn => _weekStartsOn;
  bool get showAiPreviewSlots => _showAiPreviewSlots;
  SyncStatusData get syncStatus => _syncStatus;
  bool get syncingNow => _syncingNow;
  NetworkProxyConfig get networkProxy => _networkProxy;
  String get displayTimezone => _displayTimezone;
  List<String> get dashboardWalletIds => _dashboardWalletIds;
  bool get canAutoSync =>
      isReady &&
      !_maintenanceBusy &&
      _syncStatus.enabled &&
      !_syncStatus.pausedAfterRestore &&
      _syncStatus.conflictCount == 0;

  /// True when the VPS cloud scheduler owns recurring schedule execution.
  bool get isCloudSchedulerManaged =>
      _syncStatus.enabled &&
      _syncStatus.cloudSchedulerEnabled &&
      !_syncStatus.pausedAfterRestore;

  DashboardData? get dashboard => _dashboard;
  WalletListData? get wallets => _wallets;
  WalletListData? get allWallets => _allWalletsIncludingArchived ?? _wallets;
  List<WalletTypeDef> get walletTypes => _walletTypes;
  List<CurrencyInfo> get currencies => _currencies;
  List<LedgerItem> get ledgers => _ledgers;
  List<LedgerItem> get allLedgers =>
      _allLedgersIncludingArchived.isNotEmpty ? _allLedgersIncludingArchived : _ledgers;
  String? get activeLedgerId => _activeLedgerId;
  LedgerItem? get activeLedger => ledgerById(_activeLedgerId);
  String get activeLedgerLabel =>
      _activeLedgerId == null ? '全部账本' : ledgerName(_activeLedgerId);
  CategoryTreeData? get categories => _categories;
  CategoryTreeData? get allCategories =>
      _allCategoriesIncludingArchived ?? _categories;
  List<TemplateItem> get templates => _templates;
  List<TemplateItem> get allTemplates => _allTemplatesIncludingArchived;
  List<PaymentChannelItem> get paymentChannels => _paymentChannels;
  List<PaymentChannelItem> get allPaymentChannels =>
      _allPaymentChannelsIncludingArchived;
  PendingSummary get pendingSummary =>
      _dashboard?.pending ?? _pendingSummary;
  List<PendingOrder> get openPending => _openPending;
  bool get syncingDue => _syncingDue;
  bool get maintenanceBusy => _maintenanceBusy;
  SyncDueResult? get lastSyncDue => _lastSyncDue;
  List<OccurrenceItem> get unseenDueItems => _unseenDueItems;
  bool get hasUnseenDueItems => _unseenDueItems.isNotEmpty;

  Set<String> expandedCategoryIds(String kind) =>
      _expandedCategories[kind] ?? const <String>{};

  void toggleCategoryExpanded(String kind, String categoryId) {
    final set = _expandedCategories.putIfAbsent(kind, () => <String>{});
    if (!set.add(categoryId)) {
      set.remove(categoryId);
    }
    notifyListeners();
  }

  void setCategoryExpanded(String kind, Iterable<String> ids) {
    _expandedCategories[kind] = Set<String>.from(ids);
    notifyListeners();
  }

  void expandAncestorsOf(String kind, String? categoryId) {
    if (categoryId == null) return;
    final set = _expandedCategories.putIfAbsent(kind, () => <String>{});
    var cur = categoryById(categoryId)?.parentId;
    while (cur != null) {
      set.add(cur);
      cur = categoryById(cur)?.parentId;
    }
    notifyListeners();
  }

  String get storageBadgeLabel => switch (_storageMode) {
        StorageMode.localFile => '本机离线存储',
        StorageMode.demoSeeded => '演示账本 (内存)',
        StorageMode.demoEmpty => '空账本演示 (内存)',
      };

  String? _defaultActiveLedgerId(
    List<LedgerItem> ledgers, {
    String? excludeId,
  }) {
    final active = ledgers
        .where((l) => !l.archived && l.id != excludeId)
        .toList();
    if (active.isEmpty) return null;
    for (final l in active) {
      if (l.id == 'ledger_daily') return l.id;
    }
    return active.first.id;
  }

  Future<void> _persistActiveLedger(String? ledgerId) async {
    final l = _ledger;
    if (l == null) return;
    try {
      await l.call('network.activeLedgerSave', {
        'ledgerId': ledgerId ?? 'all',
      });
    } catch (e) {
      debugPrint('EasyLedger: failed to persist active_ledger_id: $e');
    }
  }

  /// Initializes with an already-opened [EasyLedger] (useful for tests & startup).
  Future<void> attachLedger(
    EasyLedger instance, {
    StorageMode mode = StorageMode.localFile,
    String? dbPath,
    String? fixedToday,
  }) async {
    _initializing = true;
    _lastError = null;
    notifyListeners();
    final old = _ledger;
    _ledger = instance;
    _storageMode = mode;
    _dbPath = dbPath;
    _fixedToday = fixedToday;
    _acknowledgedDueSignatures.clear();
    _unseenDueItems = const [];
    _lastSyncDue = null;
    _lastSyncDate = null;
    _autoPushTimer?.cancel();
    _autoPushTimer = null;
    _foregroundPollTimer?.cancel();
    _foregroundPollTimer = null;
    _lastAutoSyncFailure = null;
    if (old != null && old != instance) {
      await old.close();
    }
    try {
      final boot = await Future.wait<Json>([
        instance.call('network.activeLedgerGet'),
        instance.call('ledgers.list', {'includeArchived': true}),
      ]);
      final saved = boot[0];
      final allLedgers = (boot[1]['items'] as List? ?? [])
          .map((e) => LedgerItem.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
      final activeLedgers = allLedgers.where((l) => !l.archived).toList();
      if (saved['hasSaved'] == true) {
        final savedId = saved['ledgerId'] as String?;
        if (savedId == null || savedId == 'all') {
          _activeLedgerId = null;
        } else if (activeLedgers.any((l) => l.id == savedId)) {
          _activeLedgerId = savedId;
        } else {
          _activeLedgerId = _defaultActiveLedgerId(activeLedgers);
        }
      } else {
        _activeLedgerId = _defaultActiveLedgerId(activeLedgers);
      }
    } catch (_) {
      _activeLedgerId = 'ledger_daily';
    }
    await refreshAll();
    _initializing = false;
    notifyListeners();
    unawaited(warmTransactionsFirstPage());
    if (mode == StorageMode.localFile && fixedToday == null) {
      unawaited(refreshAllRatesInBackground());
    }
    if (_syncStatus.enabled && !_syncStatus.pausedAfterRestore) {
      _ensureForegroundPolling();
      unawaited(runBackgroundSync(ignoreCooldown: true));
    }
  }

  Future<void> switchToDemo({required bool seeded, String? today}) async {
    final next = await EasyLedger.mock(seeded: seeded, today: today);
    await attachLedger(
      next,
      mode: seeded ? StorageMode.demoSeeded : StorageMode.demoEmpty,
      dbPath: null,
      fixedToday: today,
    );
  }

  Future<void> switchToLocalFile(String path) async {
    final next = await EasyLedger.open(path: path);
    await attachLedger(
      next,
      mode: StorageMode.localFile,
      dbPath: path,
      fixedToday: null,
    );
  }

  void setThemeMode(ThemeMode mode) {
    if (_themeMode == mode) return;
    _themeMode = mode;
    notifyListeners();
  }

  void setShowAiPreviewSlots(bool value) {
    if (_showAiPreviewSlots == value) return;
    _showAiPreviewSlots = value;
    notifyListeners();
  }

  Future<void> setView(String nextView) async {
    if (nextView != 'cash' && nextView != 'consumption') return;
    if (_view == nextView) return;
    _view = nextView;
    notifyListeners();
    await refreshDashboardOnly();
  }

  Future<void> setWeekStartsOn(int day) async {
    if (day < 1 || day > 7 || _weekStartsOn == day) return;
    _weekStartsOn = day;
    notifyListeners();
    await refreshDashboardOnly();
  }

  Future<void> setActiveLedger(String? ledgerId) async {
    final normalized = (ledgerId == null || ledgerId == 'all') ? null : ledgerId;
    if (_activeLedgerId == normalized) return;
    _activeLedgerId = normalized;
    notifyListeners();
    await Future.wait([
      _persistActiveLedger(normalized),
      refreshDashboardOnly(),
    ]);
  }

  Future<void> refreshDashboardOnly() async {
    final instance = _ledger;
    if (instance == null || _disposed) return;
    final token = ++_dashboardToken;
    final lid = _activeLedgerId;
    final v = _view;
    final weekStart = _weekStartsOn;
    try {
      final dashJson = await instance.call('dashboard.get', {
        'view': v,
        'weekStartsOn': weekStart,
        'ledgerId': ?lid,
        if (_fixedToday != null) 'asOfDate': _fixedToday,
      });
      if (_disposed ||
          token != _dashboardToken ||
          _ledger != instance ||
          _activeLedgerId != lid ||
          _view != v) {
        return;
      }
      _dashboard = DashboardData.fromJson(dashJson);
      _pendingSummary = _dashboard!.pending;
      _lastError = null;
    } catch (e) {
      if (_disposed || token != _dashboardToken || _ledger != instance) return;
      _lastError = e;
    }
    notifyListeners();
  }

  /// Returns the cached default first page of transactions if it matches the
  /// current dataRevision, view, and ledger filter (0ms instant tab open).
  TransactionPageData? cachedFirstTransactionsPage({
    required String view,
    required String? ledgerId,
  }) {
    if (_warmedTxPage != null &&
        _warmedTxRev == _dataRevision &&
        _warmedTxView == view &&
        _warmedTxLedgerId == ledgerId) {
      return _warmedTxPage;
    }
    return null;
  }

  void cacheFirstTransactionsPage(
    TransactionPageData page, {
    required String view,
    required String? ledgerId,
  }) {
    _warmedTxPage = page;
    _warmedTxRev = _dataRevision;
    _warmedTxView = view;
    _warmedTxLedgerId = ledgerId;
  }

  Future<void> warmTransactionsFirstPage() async {
    if (_ledger == null || _disposed) return;
    final rev = _dataRevision;
    final v = _view;
    final lid = _activeLedgerId;
    if (_warmedTxPage != null &&
        _warmedTxRev == rev &&
        _warmedTxView == v &&
        _warmedTxLedgerId == lid) {
      return;
    }
    try {
      final raw = await ledger.call('transactions.search', {
        'view': v,
        'sort': 'time_desc',
        'limit': 30,
        'ledgerId': ?lid,
        'skipSummary': true,
      });
      if (_disposed || _dataRevision != rev || _view != v || _activeLedgerId != lid) {
        return;
      }
      _warmedTxPage = TransactionPageData.fromJson(raw);
      _warmedTxRev = rev;
      _warmedTxView = v;
      _warmedTxLedgerId = lid;
    } catch (_) {}
  }

  static List<CategoryNode> _filterActiveCategoryNodes(List<CategoryNode> nodes) {
    return [
      for (final n in nodes)
        if (!n.archived)
          CategoryNode(
            id: n.id,
            name: n.name,
            kind: n.kind,
            parentId: n.parentId,
            archived: false,
            version: n.version,
            sortOrder: n.sortOrder,
            icon: n.icon,
            color: n.color,
            children: _filterActiveCategoryNodes(n.children),
          ),
    ];
  }

  Future<void> refreshAll() async {
    final instance = _ledger;
    if (instance == null || _disposed) return;
    final token = ++_refreshToken;
    _loading = true;
    notifyListeners();
    try {
      // Wave 1: fetch ledger-independent state + latest ledgers list FIRST
      // so remotely archived/deleted ledgers fall back BEFORE querying dashboard/pending.
      final wave1 = await Future.wait<Json>([
        instance.call('wallets.list', {'includeArchived': true}),
        instance.call('wallets.types'),
        instance.call('currencies.list'),
        instance.call('categories.tree', {'includeArchived': true}),
        instance.call('ledgers.list', {'includeArchived': true}),
        instance.call('sync.status'),
        instance.call('network.proxyGet'),
        instance.call('network.timezoneGet'),
        instance.call('network.dashboardWalletsGet'),
        instance.call('templates.list', {'includeArchived': true}),
        instance.call('paymentChannels.list', {'includeArchived': true}),
      ]);
      if (_disposed || token != _refreshToken || _ledger != instance) return;

      final allLedgers = (wave1[4]['items'] as List? ?? [])
          .map(
            (e) => LedgerItem.fromJson(Map<String, dynamic>.from(e as Map)),
          )
          .toList();
      final activeLedgers = allLedgers.where((l) => !l.archived).toList();
      var resolvedLedgerId = _activeLedgerId;
      var activeLedgerChanged = false;
      if (resolvedLedgerId != null &&
          !activeLedgers.any((l) => l.id == resolvedLedgerId)) {
        resolvedLedgerId = _defaultActiveLedgerId(activeLedgers);
        activeLedgerChanged = true;
      }

      // Wave 2: query ledger-scoped dashboard & pending with the verified active ledger.
      final wave2 = await Future.wait<Json>([
        instance.call('dashboard.get', {
          'view': _view,
          'weekStartsOn': _weekStartsOn,
          'ledgerId': ?resolvedLedgerId,
          if (_fixedToday != null) 'asOfDate': _fixedToday,
        }),
        instance.call('pending.list', {
          'status': 'pending',
          'ledgerId': ?resolvedLedgerId,
        }),
      ]);
      if (_disposed || token != _refreshToken || _ledger != instance) return;

      _dashboardToken++;
      if (activeLedgerChanged) {
        _activeLedgerId = resolvedLedgerId;
        unawaited(_persistActiveLedger(_activeLedgerId));
      }
      _dashboard = DashboardData.fromJson(wave2[0]);
      final allW = WalletListData.fromJson(wave1[0]);
      _allWalletsIncludingArchived = allW;
      _wallets = WalletListData(
        items: allW.items.where((w) => !w.archived).toList(),
        balance: allW.balance,
        available: allW.available,
        prepaid: allW.prepaid,
        pendingAmount: allW.pendingAmount,
        pendingCount: allW.pendingCount,
        unpricedPendingCount: allW.unpricedPendingCount,
        availableComplete: allW.availableComplete,
      );
      _walletTypes = (wave1[1]['items'] as List? ?? [])
          .map(
            (e) => WalletTypeDef.fromJson(Map<String, dynamic>.from(e as Map)),
          )
          .toList();
      _currencies = (wave1[2]['items'] as List? ?? [])
          .map(
            (e) => CurrencyInfo.fromJson(Map<String, dynamic>.from(e as Map)),
          )
          .toList();
      final allCats = CategoryTreeData.fromJson(wave1[3]);
      _allCategoriesIncludingArchived = allCats;
      _categories = CategoryTreeData(
        items: allCats.items.where((c) => !c.archived).toList(),
        tree: _filterActiveCategoryNodes(allCats.tree),
      );
      _openPending = (wave2[1]['items'] as List? ?? [])
          .map(
            (e) => PendingOrder.fromJson(Map<String, dynamic>.from(e as Map)),
          )
          .toList();
      _allLedgersIncludingArchived = allLedgers;
      _ledgers = activeLedgers;
      _syncStatus = SyncStatusData.fromJson(wave1[5]);
      _networkProxy = NetworkProxyConfig.fromJson(wave1[6]);
      _displayTimezone = (wave1[7]['timezone'] ?? 'system').toString();
      _dashboardWalletIds = (wave1[8]['walletIds'] as List? ?? const [])
          .map((e) => e.toString())
          .where((e) => e.isNotEmpty)
          .take(3)
          .toList();
      _allTemplatesIncludingArchived = (wave1[9]['items'] as List? ?? [])
          .map(
            (e) => TemplateItem.fromJson(Map<String, dynamic>.from(e as Map)),
          )
          .toList();
      _templates =
          _allTemplatesIncludingArchived.where((t) => !t.archived).toList();
      _allPaymentChannelsIncludingArchived =
          (wave1[10]['items'] as List? ?? [])
              .map(
                (e) => PaymentChannelItem.fromJson(
                  Map<String, dynamic>.from(e as Map),
                ),
              )
              .toList();
      _paymentChannels = _allPaymentChannelsIncludingArchived
          .where((c) => !c.archived)
          .toList();
      LedgerFormat.displayTimezone = _displayTimezone;
      _lastKnownCalendarDay = effectiveToday;
      _pendingSummary = _dashboard!.pending;
      _dataRevision++;
      _lastError = null;
      if (_syncStatus.enabled && !_syncStatus.pausedAfterRestore) {
        _ensureForegroundPolling();
        if (!_syncingNow &&
            _syncStatus.pendingCount > 0 &&
            _syncStatus.conflictCount == 0) {
          _scheduleAutoPush();
        }
      } else {
        _stopForegroundPolling();
      }
    } catch (e) {
      if (_disposed || token != _refreshToken || _ledger != instance) return;
      _lastError = e;
    } finally {
      if (!_disposed && token == _refreshToken && _ledger == instance) {
        _loading = false;
        notifyListeners();
      }
    }
  }

  // --- Lookup Helpers ---

  WalletItem? walletByAccountId(String? accountId) {
    if (accountId == null) return null;
    for (final w in allWallets?.items ?? const <WalletItem>[]) {
      if (w.accountId == accountId) return w;
    }
    return null;
  }

  WalletItem? walletById(String? walletId) {
    if (walletId == null) return null;
    for (final w in allWallets?.items ?? const <WalletItem>[]) {
      if (w.id == walletId) return w;
    }
    return null;
  }

  PaymentChannelItem? paymentChannelById(String? id) {
    if (id == null) return null;
    for (final c in _allPaymentChannelsIncludingArchived) {
      if (c.id == id) return c;
    }
    return null;
  }

  String paymentChannelName(String? id) {
    if (id == null || id.isEmpty) return '账户直付';
    return paymentChannelById(id)?.name ?? '已删渠道';
  }

  List<WalletItem> walletsForPaymentChannel(
    String? channelId, {
    List<WalletItem>? candidates,
  }) {
    final pool = candidates ?? (wallets?.items ?? const <WalletItem>[]);
    if (channelId == null || channelId.isEmpty) return pool;
    final ch = paymentChannelById(channelId);
    if (ch == null || ch.walletIds.isEmpty) return pool;
    final set = ch.walletIds.toSet();
    return pool.where((w) => set.contains(w.id)).toList();
  }

  WalletTypeDef? walletTypeDef(String? type) {
    if (type == null) return null;
    for (final t in _walletTypes) {
      if (t.type == type) return t;
    }
    return null;
  }

  String walletTypeName(String type) =>
      walletTypeDef(type)?.name ?? LedgerFormat.walletTypeLabel(type);

  CurrencyInfo? currencyByCode(String? code) {
    if (code == null) return null;
    for (final c in _currencies) {
      if (c.code == code) return c;
    }
    return null;
  }

  LedgerItem? ledgerById(String? ledgerId) {
    if (ledgerId == null) return null;
    for (final l in allLedgers) {
      if (l.id == ledgerId) return l;
    }
    return null;
  }

  String ledgerName(String? ledgerId) {
    if (ledgerId == null || ledgerId == 'all') return '全部账本';
    final l = ledgerById(ledgerId);
    if (l == null) return ledgerId == 'ledger_daily' ? '日常账本' : ledgerId;
    return l.archived ? '${l.name}（已归档）' : l.name;
  }

  CategoryNode? categoryById(String? categoryId) {
    if (categoryId == null) return null;
    for (final c in allCategories?.items ?? const <CategoryNode>[]) {
      if (c.id == categoryId) return c;
    }
    return null;
  }

  String accountDisplayName(String? accountId) {
    if (accountId == null || accountId.isEmpty) return '不关联账户';
    final w = walletByAccountId(accountId);
    if (w == null) return '未知账户';
    return w.archived ? '${w.name}（已归档）' : w.name;
  }

  String categoryDisplayName(String? categoryId) {
    final c = categoryById(categoryId);
    if (c == null) return '未分类';
    return c.archived ? '${c.name}（已归档）' : c.name;
  }

  /// Returns full hierarchy path e.g. "餐饮 / 早餐" using [allCategories].
  String categoryPath(String? categoryId) {
    if (categoryId == null) return '';
    final names = <String>[];
    final seen = <String>{};
    String? cur = categoryId;
    while (cur != null && seen.add(cur)) {
      final node = categoryById(cur);
      if (node == null) break;
      names.add(node.archived ? '${node.name}（已归档）' : node.name);
      cur = node.parentId;
    }
    return names.reversed.join(' / ');
  }

  /// Returns list of ancestor category IDs from root down to [categoryId].
  List<String> categoryAncestorChain(String? categoryId) {
    if (categoryId == null) return const [];
    final ids = <String>[];
    final seen = <String>{};
    String? cur = categoryId;
    while (cur != null && seen.add(cur)) {
      final node = categoryById(cur);
      if (node == null) break;
      ids.add(node.id);
      cur = node.parentId;
    }
    return ids.reversed.toList();
  }

  // --- Multi-Ledger & Category Ordering & Comparison SDK Methods ---

  Future<LedgerItem> saveLedger({
    String? id,
    int? expectedVersion,
    required String name,
    String? description,
    String? icon,
    String? color,
  }) async {
    final raw = await ledger.call('ledgers.save', {
      'operationId': EasyLedger.operationId(),
      'id': ?id,
      'expectedVersion': ?expectedVersion,
      'name': name.trim(),
      if (description != null && description.trim().isNotEmpty)
        'description': description.trim(),
      'icon': ?icon,
      'color': ?color,
    });
    await refreshAll();
    return LedgerItem.fromJson(raw);
  }

  Future<LedgerItem> archiveLedger(LedgerItem l, {required bool archived}) async {
    final raw = await ledger.call('ledgers.archive', {
      'operationId': EasyLedger.operationId(),
      'id': l.id,
      'expectedVersion': l.version,
      'archived': archived,
    });
    if (archived && _activeLedgerId == l.id) {
      _activeLedgerId = _defaultActiveLedgerId(
        _allLedgersIncludingArchived,
        excludeId: l.id,
      );
      await _persistActiveLedger(_activeLedgerId);
    }
    await refreshAll();
    return LedgerItem.fromJson(raw);
  }

  Future<void> removeLedger(LedgerItem l) async {
    await ledger.call('ledgers.remove', {
      'operationId': EasyLedger.operationId(),
      'id': l.id,
      'expectedVersion': l.version,
    });
    if (_activeLedgerId == l.id) {
      _activeLedgerId = _defaultActiveLedgerId(
        _allLedgersIncludingArchived,
        excludeId: l.id,
      );
      await _persistActiveLedger(_activeLedgerId);
    }
    await refreshAll();
  }

  Future<void> removeCategory(CategoryNode c) async {
    await ledger.call('categories.remove', {
      'operationId': EasyLedger.operationId(),
      'id': c.id,
      'expectedVersion': c.version,
    });
    await refreshAll();
  }

  Future<TemplateItem> archiveTemplate(
    TemplateItem tpl, {
    required bool archived,
  }) async {
    final raw = await ledger.call('templates.archive', {
      'operationId': EasyLedger.operationId(),
      'id': tpl.id,
      'expectedVersion': tpl.version,
      'archived': archived,
    });
    await refreshAll();
    return TemplateItem.fromJson(raw);
  }

  Future<void> removeTemplate(TemplateItem tpl) async {
    await ledger.call('templates.remove', {
      'operationId': EasyLedger.operationId(),
      'id': tpl.id,
      'expectedVersion': tpl.version,
    });
    await refreshAll();
  }

  Future<void> reorderCategories({
    required String kind,
    String? parentId,
    required List<String> orderedIds,
  }) async {
    await ledger.call('categories.reorder', {
      'operationId': EasyLedger.operationId(),
      'kind': kind,
      'parentId': ?parentId,
      'orderedIds': orderedIds,
    });
    await refreshAll();
  }

  Future<CompareReportData> fetchCompareReport(Json params) async {
    final raw = await ledger.call('reports.compare', params);
    return CompareReportData.fromJson(raw);
  }

  // --- Currencies & Rates SDK Methods ---

  Future<CurrencyInfo> addCurrency({
    required String code,
    required String name,
    String? symbol,
    int digits = 2,
  }) async {
    final raw = await ledger.call('currencies.add', {
      'operationId': EasyLedger.operationId(),
      'code': code.trim().toUpperCase(),
      'name': name.trim(),
      if (symbol != null && symbol.trim().isNotEmpty) 'symbol': symbol.trim(),
      'digits': digits,
    });
    await refreshAll();
    return CurrencyInfo.fromJson(raw);
  }

  Future<void> removeCurrency(String code) async {
    await ledger.call('currencies.remove', {
      'operationId': EasyLedger.operationId(),
      'code': code.trim().toUpperCase(),
    });
    await refreshAll();
  }

  Future<RateQuote?> deleteManualRate(String code, {String? date}) async {
    final raw = await ledger.call('rates.deleteManual', {
      'operationId': EasyLedger.operationId(),
      'code': code,
      'date': ?date,
    });
    return RateQuote.maybeFromJson(raw['quote']);
  }

  Future<RateQuote> refreshRate(String code, {String? date}) async {
    final raw = await ledger.call('rates.refresh', {
      'code': code,
      'date': ?date,
    });
    return RateQuote.fromJson(raw);
  }

  Future<RateQuote?> getCachedRate(String code, {String? date}) async {
    final raw = await ledger.call('rates.get', {
      'code': code,
      'date': ?date,
    });
    return RateQuote.maybeFromJson(raw['quote']);
  }

  /// Auto-loads today's rate: returns cached quote immediately if already up to date,
  /// otherwise fetches online in the background and falls back to cached silently if offline.
  Future<RateQuote?> ensureLatestRate(
    String code, {
    String? date,
    bool forceOnline = false,
  }) async {
    if (code == 'CNY') return null;
    final targetDate = date ?? effectiveToday;
    RateQuote? cached;
    try {
      cached = await getCachedRate(code, date: targetDate);
    } catch (_) {
      cached = null;
    }
    if (!forceOnline && cached != null && cached.date == targetDate) {
      return cached;
    }
    if (storageMode != StorageMode.localFile && !forceOnline) {
      return cached;
    }
    try {
      final fetched = await refreshRate(code, date: targetDate);
      // Respect same-day manual override and ensure we never return a quote newer than targetDate.
      final effective = await getCachedRate(code, date: targetDate);
      if (effective != null) return effective;
      if (fetched.date.compareTo(targetDate) <= 0) return fetched;
      return cached;
    } catch (_) {
      return cached;
    }
  }

  bool _refreshingAllRates = false;

  /// Silently updates all foreign currency quotes on app launch without blocking UI.
  Future<void> refreshAllRatesInBackground() async {
    if (_refreshingAllRates || _ledger == null) return;
    _refreshingAllRates = true;
    try {
      final foreign = currencies.where((c) => c.code != 'CNY').toList();
      for (final c in foreign) {
        if (_ledger == null) break;
        await ensureLatestRate(c.code);
      }
    } catch (_) {
      // Offline or unreachable: silently keep local cache.
    } finally {
      _refreshingAllRates = false;
    }
  }

  Future<RateQuote> saveManualRate({
    required String code,
    required String rate,
    String? date,
  }) async {
    final raw = await ledger.call('rates.save', {
      'operationId': EasyLedger.operationId(),
      'code': code,
      'rate': rate.trim(),
      'date': ?date,
    });
    return RateQuote.fromJson(raw);
  }

  // --- Wallet Trash & Permanent Purge SDK Methods ---

  Future<WalletItem> deleteWallet(WalletItem w) async {
    final raw = await ledger.call('wallets.delete', {
      'id': w.id,
      'expectedVersion': w.version,
      'operationId': EasyLedger.operationId(),
    });
    await refreshAll();
    return WalletItem.fromJson(raw);
  }

  Future<List<WalletItem>> fetchTrashedWallets() async {
    final raw = await ledger.call('wallets.trash');
    return (raw['items'] as List? ?? [])
        .map((e) => WalletItem.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  Future<WalletItem> restoreWallet(WalletItem w) async {
    final raw = await ledger.call('wallets.restore', {
      'id': w.id,
      'expectedVersion': w.version,
      'operationId': EasyLedger.operationId(),
    });
    await refreshAll();
    return WalletItem.fromJson(raw);
  }

  Future<String?> purgeWallet(WalletItem w) async {
    final raw = await ledger.call('wallets.purge', {
      'id': w.id,
      'expectedVersion': w.version,
      'operationId': EasyLedger.operationId(),
    });
    await refreshAll();
    return raw['undoOperationId'] as String?;
  }

  Future<String?> purgeTransaction(TransactionRecord tx) async {
    final raw = await ledger.call('transactions.purge', {
      'id': tx.id,
      'expectedVersion': tx.version,
      'operationId': EasyLedger.operationId(),
    });
    await refreshAll();
    return raw['undoOperationId'] as String?;
  }

  Future<
      ({
        int purgedTransactions,
        int purgedWallets,
        int skippedWallets,
        String? undoOperationId,
      })> emptyTrash() async {
    final raw = await ledger.call('trash.empty', {
      'operationId': EasyLedger.operationId(),
    });
    await refreshAll();
    return (
      purgedTransactions: (raw['purgedTransactions'] ?? 0) as int,
      purgedWallets: (raw['purgedWallets'] ?? 0) as int,
      skippedWallets: (raw['skippedWallets'] ?? 0) as int,
      undoOperationId: raw['undoOperationId'] as String?,
    );
  }

  // --- Pending Charges SDK Methods ---

  Future<List<PendingOrder>> fetchPendingList({
    String status = 'pending',
    String? fromAccountId,
    String? ledgerId,
  }) async {
    final raw = await ledger.call('pending.list', {
      'status': status,
      'fromAccountId': ?fromAccountId,
      'ledgerId': ?ledgerId,
    });
    return (raw['items'] as List? ?? [])
        .map((e) => PendingOrder.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  Future<PendingSummary> fetchPendingSummary({
    String? fromAccountId,
    String? ledgerId,
  }) async {
    final raw = await ledger.call('pending.summary', {
      'fromAccountId': ?fromAccountId,
      'ledgerId': ?ledgerId,
    });
    return PendingSummary.fromJson(raw);
  }

  Future<PendingOrder> createPending(Json args) async {
    final raw = await ledger.call('pending.create', args);
    await refreshAll();
    return PendingOrder.fromJson(raw);
  }

  Future<PendingOrder> updatePending(Json args) async {
    final raw = await ledger.call('pending.update', args);
    await refreshAll();
    return PendingOrder.fromJson(raw);
  }

  Future<PendingOrder> cancelPending({
    required String id,
    required int expectedVersion,
    String? operationId,
  }) async {
    final raw = await ledger.call('pending.cancel', {
      'id': id,
      'expectedVersion': expectedVersion,
      'operationId': operationId ?? EasyLedger.operationId(),
    });
    await refreshAll();
    return PendingOrder.fromJson(raw);
  }

  Future<PendingOrder> reopenPending({
    required String id,
    required int expectedVersion,
    String? operationId,
  }) async {
    final raw = await ledger.call('pending.reopen', {
      'id': id,
      'expectedVersion': expectedVersion,
      'operationId': operationId ?? EasyLedger.operationId(),
    });
    await refreshAll();
    return PendingOrder.fromJson(raw);
  }

  Future<PendingOrder> refreshPendingRate({
    required String id,
    required int expectedVersion,
    String? rate,
    String? operationId,
  }) async {
    final raw = await ledger.call('pending.refreshRate', {
      'id': id,
      'expectedVersion': expectedVersion,
      'operationId': operationId ?? EasyLedger.operationId(),
      if (rate != null && rate.trim().isNotEmpty) 'rate': rate.trim(),
    });
    await refreshAll();
    return PendingOrder.fromJson(raw);
  }

  Future<SettlementPreview> previewSettlement({
    required String id,
    required int expectedVersion,
    required String settledAt,
    MoneyValue? paid,
  }) async {
    final raw = await ledger.call('pending.previewSettlement', {
      'id': id,
      'expectedVersion': expectedVersion,
      'settledAt': settledAt,
      if (paid != null) 'paid': paid.toJson(),
    });
    return SettlementPreview.fromJson(raw);
  }

  Future<TransactionRecord> settlePending({
    required String id,
    required int expectedVersion,
    required String previewId,
    required String operationId,
  }) async {
    final raw = await ledger.call('pending.settle', {
      'id': id,
      'expectedVersion': expectedVersion,
      'previewId': previewId,
      'operationId': operationId,
    });
    await refreshAll();
    return TransactionRecord.fromJson(raw);
  }

  Future<PendingOrder> convertTransactionToPending({
    required String id,
    required int expectedVersion,
    Json? overrides,
    String? operationId,
  }) async {
    final raw = await ledger.call('transactions.convertToPending', {
      'id': id,
      'expectedVersion': expectedVersion,
      'operationId': operationId ?? EasyLedger.operationId(),
      ...?overrides,
    });
    await refreshAll();
    return PendingOrder.fromJson(raw);
  }

  /// Convenience wrapper for operations.undo with automatic refresh.
  Future<TransactionRecord> undoOperation(String undoOperationId) async {
    final res = await ledger.call('operations.undo', {
      'operationId': EasyLedger.operationId(),
      'undoOperationId': undoOperationId,
    });
    await refreshAll();
    return TransactionRecord.fromJson(res);
  }

  // ==================== PHASE 3: SCHEDULES & SUBSCRIPTIONS ====================

  void setMaintenanceBusy(bool busy) {
    if (_maintenanceBusy == busy) return;
    _maintenanceBusy = busy;
    notifyListeners();
  }

  void markUnseenDueHandled(Iterable<OccurrenceItem> items) {
    for (final it in items) {
      _acknowledgedDueSignatures.add('${it.occurrenceId}@v${it.version}');
    }
    _unseenDueItems = const [];
    notifyListeners();
  }

  /// Runs `schedules.syncDue` serially (never during build/import/restore).
  /// Tracks unseen pending/overdue occurrences for the foreground catch-up dialog.
  Future<SyncDueResult?> runDueSync({
    String? asOfDate,
    bool forceSurfaceAll = false,
  }) async {
    if (_ledger == null || _syncingDue || _maintenanceBusy) return null;
    if (isCloudSchedulerManaged) {
      // Cloud scheduler is authoritative: pull its posted results instead of
      // generating a second local transaction for the same occurrence.
      await runBackgroundSync(ignoreCooldown: true);
      return null;
    }
    _syncingDue = true;
    try {
      final targetDate = asOfDate ?? effectiveToday;
      final raw = await ledger.call('schedules.syncDue', {
        'operationId': EasyLedger.operationId(),
        'asOfDate': targetDate,
      });
      final res = SyncDueResult.fromJson(raw);
      _lastSyncDue = res;
      _lastSyncDate = targetDate;
      if (forceSurfaceAll) {
        _unseenDueItems = res.pending;
      } else {
        _unseenDueItems = res.pending
            .where(
              (o) => !_acknowledgedDueSignatures
                  .contains('${o.occurrenceId}@v${o.version}'),
            )
            .toList();
      }
      if (res.postedCount > 0 || res.pending.isNotEmpty) {
        await refreshAll();
      } else {
        notifyListeners();
      }
      return res;
    } catch (_) {
      return null;
    } finally {
      _syncingDue = false;
    }
  }

  Future<void> syncDueIfDateRolledOver() async {
    if (_lastSyncDate != null && _lastSyncDate == effectiveToday) return;
    if (isCloudSchedulerManaged) {
      await runBackgroundSync(ignoreCooldown: true);
      _lastSyncDate = effectiveToday;
      notifyListeners();
      return;
    }
    if (_syncStatus.enabled && !_syncStatus.pausedAfterRestore) {
      await runBackgroundSync(ignoreCooldown: true);
      if (isCloudSchedulerManaged) {
        _lastSyncDate = effectiveToday;
        notifyListeners();
        return;
      }
    }
    await runDueSync();
  }

  Future<List<ScheduleItem>> fetchSchedules({
    String? ledgerId,
    String? status,
  }) async {
    final raw = await ledger.call('schedules.list', {
      'ledgerId': ?ledgerId,
      'status': ?status,
    });
    return (raw['items'] as List? ?? [])
        .whereType<Map>()
        .map((e) => ScheduleItem.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<ScheduleItem> fetchScheduleDetail(String id) async {
    final raw = await ledger.call('schedules.detail', {'id': id});
    return ScheduleItem.fromJson(raw);
  }

  Future<ScheduleItem> saveSchedule(Json args) async {
    final raw = await ledger.call('schedules.save', {
      'operationId': EasyLedger.operationId(),
      ...args,
    });
    await refreshAll();
    return ScheduleItem.fromJson(raw);
  }

  Future<ScheduleItem> changeScheduleStatus(
    String method,
    ScheduleItem s,
  ) async {
    final raw = await ledger.call(method, {
      'operationId': EasyLedger.operationId(),
      'id': s.id,
      'expectedVersion': s.version,
    });
    await refreshAll();
    return ScheduleItem.fromJson(raw);
  }

  Future<List<OccurrenceItem>> fetchOccurrences({
    String? scheduleId,
    String? ledgerId,
    String? startDate,
    String? endDateExclusive,
    String? status,
    bool? openOnly,
    bool? overdueOnly,
  }) async {
    final raw = await ledger.call('schedules.occurrences', {
      'asOfDate': effectiveToday,
      'scheduleId': ?scheduleId,
      'ledgerId': ?ledgerId,
      'startDate': ?startDate,
      'endDateExclusive': ?endDateExclusive,
      'status': ?status,
      'openOnly': ?openOnly,
      'overdueOnly': ?overdueOnly,
    });
    return (raw['items'] as List? ?? [])
        .whereType<Map>()
        .map((e) => OccurrenceItem.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<OccurrenceItem> executeOccurrence(
    OccurrenceItem occ, {
    Json? extra,
  }) async {
    final raw = await ledger.call('schedules.execute', {
      'operationId': EasyLedger.operationId(),
      'occurrenceId': occ.occurrenceId,
      'expectedVersion': occ.version,
      ...?extra,
    });
    await refreshAll();
    return OccurrenceItem.fromJson(raw);
  }

  Future<OccurrenceItem> skipOccurrence(OccurrenceItem occ) async {
    final raw = await ledger.call('schedules.skip', {
      'operationId': EasyLedger.operationId(),
      'occurrenceId': occ.occurrenceId,
      'expectedVersion': occ.version,
    });
    await refreshAll();
    return OccurrenceItem.fromJson(raw);
  }

  Future<OccurrenceItem> matchOccurrenceTransaction({
    required OccurrenceItem occ,
    required TransactionRecord tx,
  }) async {
    final raw = await ledger.call('schedules.matchTransaction', {
      'operationId': EasyLedger.operationId(),
      'occurrenceId': occ.occurrenceId,
      'expectedVersion': occ.version,
      'transactionId': tx.id,
      'transactionVersion': tx.version,
    });
    await refreshAll();
    return OccurrenceItem.fromJson(raw);
  }

  Future<List<SubscriptionItem>> fetchSubscriptions({
    String? ledgerId,
    String? status,
  }) async {
    final raw = await ledger.call('subscriptions.list', {
      'ledgerId': ?ledgerId,
      'status': ?status,
    });
    return (raw['items'] as List? ?? [])
        .whereType<Map>()
        .map((e) => SubscriptionItem.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<SubscriptionDetailData> fetchSubscriptionDetail(String id) async {
    final raw = await ledger.call('subscriptions.detail', {'id': id});
    return SubscriptionDetailData.fromJson(raw);
  }

  Future<SubscriptionSummary> fetchSubscriptionSummary({
    String? ledgerId,
    String? status,
  }) async {
    final raw = await ledger.call('subscriptions.summary', {
      'asOfDate': effectiveToday,
      'ledgerId': ?ledgerId,
      'status': ?status,
    });
    return SubscriptionSummary.fromJson(raw);
  }

  Future<SubscriptionItem> saveSubscription(Json args) async {
    final raw = await ledger.call('subscriptions.save', {
      'operationId': EasyLedger.operationId(),
      ...args,
    });
    await refreshAll();
    return SubscriptionItem.fromJson(raw);
  }

  Future<SubscriptionItem> changeSubscriptionStatus(
    String method,
    SubscriptionItem sub,
  ) async {
    final raw = await ledger.call(method, {
      'operationId': EasyLedger.operationId(),
      'id': sub.id,
      'expectedVersion': sub.version,
    });
    await refreshAll();
    return SubscriptionItem.fromJson(raw);
  }

  Future<SubscriptionItem> matchSubscriptionTransaction({
    required SubscriptionItem sub,
    required OccurrenceItem occ,
    required TransactionRecord tx,
  }) async {
    final raw = await ledger.call('subscriptions.matchTransaction', {
      'operationId': EasyLedger.operationId(),
      'id': sub.id,
      'expectedVersion': sub.version,
      'occurrenceId': occ.occurrenceId,
      'occurrenceVersion': occ.version,
      'transactionId': tx.id,
      'transactionVersion': tx.version,
    });
    await refreshAll();
    return SubscriptionItem.fromJson(raw);
  }

  Future<Json> previewSubscriptionCsv({String? csv, String? path}) async {
    return ledger.call('subscriptions.importCsvPreview', {
      if (path != null && path.isNotEmpty) 'path': path,
      'csv': ?csv,
    });
  }

  Future<Json> commitSubscriptionCsv({
    required String previewId,
    bool enableMissingCurrencies = true,
    bool createMissingCategories = false,
    String? defaultCategoryId,
    Map<String, String?>? walletMapping,
    String? defaultWalletId,
    bool includeExpired = true,
  }) async {
    final raw = await ledger.call('subscriptions.importCsvCommit', {
      'operationId': EasyLedger.operationId(),
      'previewId': previewId,
      'enableMissingCurrencies': enableMissingCurrencies,
      'createMissingCategories': createMissingCategories,
      'defaultCategoryId': ?defaultCategoryId,
      if (walletMapping != null && walletMapping.isNotEmpty)
        'walletMapping': walletMapping,
      'defaultWalletId': ?defaultWalletId,
      'includeExpired': includeExpired,
    });
    await refreshAll();
    return raw;
  }

  Future<String> exportSubscriptionCsv({String? ledgerId}) async {
    final raw = await ledger.call('subscriptions.exportCsv', {
      'ledgerId': ?ledgerId,
    });
    return (raw['csv'] ?? '') as String;
  }

  // ==================== PHASE 3: CSV / ZIP / BACKUP / WEBDAV ====================

  Future<({String path, int rowCount})> exportTransactionsCsv({
    required String path,
    String? ledgerId,
    bool includeDeleted = true,
  }) async {
    final raw = await ledger.call('export.transactionsCsv', {
      'operationId': EasyLedger.operationId(),
      'path': path,
      'ledgerId': ?ledgerId,
      'includeDeleted': includeDeleted,
    });
    return (
      path: (raw['path'] ?? path) as String,
      rowCount: (raw['rowCount'] as num? ?? 0).toInt(),
    );
  }

  Future<({String path, BackupManifest manifest})> exportFullZip({
    required String path,
  }) async {
    final raw = await ledger.call('export.fullZip', {
      'operationId': EasyLedger.operationId(),
      'path': path,
    });
    return (
      path: (raw['path'] ?? path) as String,
      manifest: BackupManifest.fromJson(
        Map<String, dynamic>.from(raw['manifest'] as Map),
      ),
    );
  }

  Future<ImportPreviewData> previewZipImport({
    required String path,
    String? errorPath,
  }) async {
    final raw = await ledger.call('import.previewZip', {
      'path': path,
      'errorPath': ?errorPath,
    });
    return ImportPreviewData.fromJson(raw);
  }

  Future<({int added, int skipped, String importOperationId})> commitZipImport(
    String previewId,
  ) async {
    final raw = await ledger.call('import.commitZip', {
      'operationId': EasyLedger.operationId(),
      'previewId': previewId,
    });
    await refreshAll();
    return (
      added: (raw['added'] as num? ?? 0).toInt(),
      skipped: (raw['skipped'] as num? ?? 0).toInt(),
      importOperationId: (raw['importOperationId'] ?? '') as String,
    );
  }

  Future<ImportPreviewData> previewCsvImport({
    String? path,
    String? csvText,
    Map<String, String>? mapping,
    Map<String, dynamic>? defaults,
    String? offset,
    String? errorPath,
  }) async {
    final raw = await ledger.call('import.previewCsv', {
      'path': ?path,
      'csv': ?csvText,
      if (mapping != null && mapping.isNotEmpty) 'mapping': mapping,
      if (defaults != null && defaults.isNotEmpty) 'defaults': defaults,
      'offset': ?offset,
      'errorPath': ?errorPath,
    });
    return ImportPreviewData.fromJson(raw);
  }

  Future<({int added, int skipped, String importOperationId})> commitCsvImport(
    String previewId,
  ) async {
    final raw = await ledger.call('import.commitCsv', {
      'operationId': EasyLedger.operationId(),
      'previewId': previewId,
    });
    await refreshAll();
    return (
      added: (raw['added'] as num? ?? 0).toInt(),
      skipped: (raw['skipped'] as num? ?? 0).toInt(),
      importOperationId: (raw['importOperationId'] ?? '') as String,
    );
  }

  Future<void> rollbackImport(String importOperationId) async {
    await ledger.call('import.rollback', {
      'operationId': EasyLedger.operationId(),
      'importOperationId': importOperationId,
    });
    await refreshAll();
  }

  Future<({String path, String sha256, BackupManifest manifest})>
      createLocalBackup({
    String? path,
    String? directory,
    bool encrypted = false,
    String? passphrase,
  }) async {
    final raw = await ledger.call('backup.createLocal', {
      'operationId': EasyLedger.operationId(),
      'path': ?path,
      'directory': ?directory,
      'encrypted': encrypted,
      if (passphrase != null && passphrase.isNotEmpty) 'passphrase': passphrase,
    });
    return (
      path: (raw['path'] ?? '') as String,
      sha256: (raw['sha256'] ?? '') as String,
      manifest: BackupManifest.fromJson(
        Map<String, dynamic>.from(raw['manifest'] as Map),
      ),
    );
  }

  Future<List<LocalBackupFile>> listLocalBackups({String? directory}) async {
    final raw = await ledger.call('backup.listLocal', {
      'directory': ?directory,
    });
    return (raw['items'] as List? ?? [])
        .whereType<Map>()
        .map((e) => LocalBackupFile.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<BackupInspectionData> inspectLocalBackup({
    required String path,
    String? passphrase,
  }) async {
    final raw = await ledger.call('backup.inspect', {
      'path': path,
      if (passphrase != null && passphrase.isNotEmpty) 'passphrase': passphrase,
    });
    return BackupInspectionData.fromJson(raw);
  }

  Future<({String? copyPath, String? emergencyPath})> restoreLocalBackup({
    required String path,
    required String previewId,
    String? passphrase,
    String? copyPath,
    bool overwrite = false,
    String? directory,
  }) async {
    setMaintenanceBusy(true);
    try {
      final raw = await ledger.call('backup.restoreLocal', {
        'operationId': EasyLedger.operationId(),
        'path': path,
        'previewId': previewId,
        if (passphrase != null && passphrase.isNotEmpty)
          'passphrase': passphrase,
        'copyPath': ?copyPath,
        if (overwrite) 'overwrite': true,
        'directory': ?directory,
      });
      if (overwrite) {
        _acknowledgedDueSignatures.clear();
        _unseenDueItems = const [];
        await refreshAll();
      }
      return (
        copyPath: raw['copyPath'] as String?,
        emergencyPath: raw['emergencyPath'] as String?,
      );
    } finally {
      setMaintenanceBusy(false);
    }
  }

  Future<WebDavConfigData> getWebdavConfig() async {
    final raw = await ledger.call('backup.webdavConfigGet');
    return WebDavConfigData.fromJson(raw);
  }

  Future<WebDavConfigData> saveWebdavConfig({
    required int expectedVersion,
    required String url,
    required String directory,
    required String username,
    String? password,
    String? credentialKey,
    int retention = 5,
    bool encrypted = true,
  }) async {
    final raw = await ledger.call('backup.webdavConfigSave', {
      'operationId': EasyLedger.operationId(),
      'expectedVersion': expectedVersion,
      'url': url.trim(),
      'directory': directory.trim(),
      'username': username.trim(),
      'password': ?password,
      if (credentialKey != null && credentialKey.isNotEmpty)
        'credentialKey': credentialKey,
      'retention': retention,
      'encrypted': encrypted,
    });
    return WebDavConfigData.fromJson(raw);
  }

  Future<List<WebDavBackupFile>> testWebdav({String? credentialKey}) async {
    final raw = await ledger.call('backup.webdavTest', {
      if (credentialKey != null && credentialKey.isNotEmpty)
        'credentialKey': credentialKey,
    });
    return (raw['items'] as List? ?? [])
        .whereType<Map>()
        .map((e) => WebDavBackupFile.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<List<WebDavBackupFile>> listWebdavBackups({
    String? credentialKey,
  }) async {
    final raw = await ledger.call('backup.webdavList', {
      if (credentialKey != null && credentialKey.isNotEmpty)
        'credentialKey': credentialKey,
    });
    return (raw['items'] as List? ?? [])
        .whereType<Map>()
        .map((e) => WebDavBackupFile.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<({String name, List<String> deleted, List<String> cleanupFailed})>
      uploadWebdavBackup({
    String? passphrase,
    bool? encrypted,
    String? credentialKey,
  }) async {
    setMaintenanceBusy(true);
    try {
      final raw = await ledger.call('backup.webdavUpload', {
        'operationId': EasyLedger.operationId(),
        if (passphrase != null && passphrase.isNotEmpty)
          'passphrase': passphrase,
        'encrypted': ?encrypted,
        if (credentialKey != null && credentialKey.isNotEmpty)
          'credentialKey': credentialKey,
      });
      return (
        name: (raw['name'] ?? '') as String,
        deleted: (raw['deleted'] as List? ?? [])
            .map((e) => e.toString())
            .toList(),
        cleanupFailed: (raw['cleanupFailed'] as List? ?? [])
            .map((e) => e.toString())
            .toList(),
      );
    } finally {
      setMaintenanceBusy(false);
    }
  }

  Future<BackupInspectionData> inspectWebdavBackup({
    required String name,
    String? passphrase,
    String? credentialKey,
  }) async {
    final raw = await ledger.call('backup.webdavInspect', {
      'name': name,
      if (passphrase != null && passphrase.isNotEmpty) 'passphrase': passphrase,
      if (credentialKey != null && credentialKey.isNotEmpty)
        'credentialKey': credentialKey,
    });
    return BackupInspectionData.fromJson(raw);
  }

  Future<({String? copyPath, String? emergencyPath})> restoreWebdavBackup({
    required String name,
    required String previewId,
    String? passphrase,
    String? credentialKey,
    String? copyPath,
    bool overwrite = false,
    String? directory,
  }) async {
    setMaintenanceBusy(true);
    try {
      final raw = await ledger.call('backup.webdavRestore', {
        'operationId': EasyLedger.operationId(),
        'name': name,
        'previewId': previewId,
        if (passphrase != null && passphrase.isNotEmpty)
          'passphrase': passphrase,
        if (credentialKey != null && credentialKey.isNotEmpty)
          'credentialKey': credentialKey,
        'copyPath': ?copyPath,
        if (overwrite) 'overwrite': true,
        'directory': ?directory,
      });
      if (overwrite) {
        _acknowledgedDueSignatures.clear();
        _unseenDueItems = const [];
        await refreshAll();
      }
      return (
        copyPath: raw['copyPath'] as String?,
        emergencyPath: raw['emergencyPath'] as String?,
      );
    } finally {
      setMaintenanceBusy(false);
    }
  }

  // ==================== PHASE 3.1: CROSS-LEDGER LINKS & BATCH OPS ====================

  Future<TransactionRecord> setLinkedLedgers({
    required String transactionId,
    required int expectedVersion,
    List<String>? linkedLedgerIds,
    List<String>? addLedgerIds,
    List<String>? removeLedgerIds,
  }) async {
    final raw = await ledger.call('transactions.setLinkedLedgers', {
      'operationId': EasyLedger.operationId(),
      'id': transactionId,
      'expectedVersion': expectedVersion,
      'linkedLedgerIds': ?linkedLedgerIds,
      'addLedgerIds': ?addLedgerIds,
      'removeLedgerIds': ?removeLedgerIds,
    });
    await refreshAll();
    return TransactionRecord.fromJson(raw);
  }

  Future<LinkAllResult> setLinkAll({
    required String sourceLedgerId,
    required String targetLedgerId,
    required bool linked,
  }) async {
    final raw = await ledger.call('ledgers.setLinkAll', {
      'operationId': EasyLedger.operationId(),
      'sourceLedgerId': sourceLedgerId,
      'targetLedgerId': targetLedgerId,
      'linked': linked,
    });
    await refreshAll();
    return LinkAllResult.fromJson(raw);
  }

  Future<BatchPreviewData> batchPreview({
    required String action,
    List<String>? transactionIds,
    Json? filter,
    bool skipInapplicable = true,
    String? categoryId,
    String? accountId,
    String? ledgerId,
    List<String>? ledgerIds,
  }) async {
    final raw = await ledger.call('transactions.batchPreview', {
      'action': action,
      'transactionIds': ?transactionIds,
      'filter': ?filter,
      'skipInapplicable': skipInapplicable,
      'categoryId': ?categoryId,
      'accountId': ?accountId,
      'ledgerId': ?ledgerId,
      'ledgerIds': ?ledgerIds,
    });
    return BatchPreviewData.fromJson(raw);
  }

  Future<BatchCommitResult> batchCommit(String previewId) async {
    final raw = await ledger.call('transactions.batchCommit', {
      'operationId': EasyLedger.operationId(),
      'previewId': previewId,
    });
    await refreshAll();
    return BatchCommitResult.fromJson(raw);
  }

  /// Undoes any operation supporting `operations.undo` (single tx, linked ledgers, linkAll, or batchCommit).
  Future<Json> undoRawOperation(String undoOperationId) async {
    final raw = await ledger.call('operations.undo', {
      'operationId': EasyLedger.operationId(),
      'undoOperationId': undoOperationId,
    });
    await refreshAll();
    return raw;
  }

  // ==================== PHASE 4: MULTI-DEVICE VPS SYNC ====================

  Future<SyncBindPreviewData> syncBindPreview({
    required String serverUrl,
    required String secret,
    required String deviceName,
    String? platform,
  }) async {
    final raw = await ledger.call('sync.bindPreview', {
      'serverUrl': serverUrl.trim(),
      'secret': secret,
      'deviceName': deviceName.trim(),
      'platform': ?platform,
    });
    return SyncBindPreviewData.fromJson(raw);
  }

  Future<SyncStatusData> syncBindConfirm({
    required String serverUrl,
    required String deviceId,
    required String deviceName,
    required String deviceToken,
    required String mode,
    String? credentialKey,
    bool cloudSchedulerEnabled = false,
    String? cloudTakeoverDate,
  }) async {
    setMaintenanceBusy(true);
    try {
      final raw = await ledger.call('sync.bindConfirm', {
        'serverUrl': serverUrl.trim(),
        'deviceId': deviceId,
        'deviceName': deviceName.trim(),
        'deviceToken': deviceToken,
        'mode': mode,
        'credentialKey': ?credentialKey,
        'cloudSchedulerEnabled': cloudSchedulerEnabled,
        'cloudTakeoverDate': ?cloudTakeoverDate,
      });
      await refreshAll();
      return SyncStatusData.fromJson(
        Map<String, dynamic>.from(raw['status'] as Map),
      );
    } finally {
      setMaintenanceBusy(false);
    }
  }

  Future<({int pushedCount, int pulledCount, int conflictCount, bool rebuilt})>
      syncRun({String? credentialKey}) async {
    if (_syncingNow || _syncRunInFlight != null) {
      final inFlight = _syncRunInFlight;
      if (inFlight != null) {
        try {
          await inFlight;
        } catch (_) {}
      }
      return (pushedCount: 0, pulledCount: 0, conflictCount: 0, rebuilt: false);
    }
    final gate = Completer<void>();
    _syncRunInFlight = gate.future;
    _syncingNow = true;
    notifyListeners();
    try {
      final raw = await ledger.call('sync.run', {
        if (credentialKey != null && credentialKey.isNotEmpty)
          'credentialKey': credentialKey,
      });
      final pushed = (raw['pushedCount'] as num? ?? 0).toInt();
      final pulled = (raw['pulledCount'] as num? ?? 0).toInt();
      final conflicts = (raw['conflictCount'] as num? ?? 0).toInt();
      final rebuilt = raw['rebuilt'] == true;
      _lastAutoSyncFailure = null;
      if (pushed > 0 || pulled > 0 || conflicts > 0 || rebuilt) {
        await refreshAll();
      } else {
        final stRaw = await ledger.call('sync.status');
        _syncStatus = SyncStatusData.fromJson(stRaw);
      }
      return (
        pushedCount: pushed,
        pulledCount: pulled,
        conflictCount: conflicts,
        rebuilt: rebuilt,
      );
    } finally {
      _syncingNow = false;
      _syncRunInFlight = null;
      gate.complete();
      if (!_disposed) notifyListeners();
    }
  }

  void _ensureForegroundPolling() {
    if (_disposed || !_appInForeground || !_syncStatus.enabled) return;
    if (_foregroundPollTimer != null) return;
    _foregroundPollTimer = Timer.periodic(autoSyncPollInterval, (_) {
      if (_disposed || !_appInForeground) return;
      checkMidnightRollover();
      unawaited(runBackgroundSync());
    });
  }

  void _stopForegroundPolling() {
    _foregroundPollTimer?.cancel();
    _foregroundPollTimer = null;
  }

  void _scheduleAutoPush() {
    if (_disposed || !canAutoSync) return;
    final lastFail = _lastAutoSyncFailure;
    if (lastFail != null &&
        DateTime.now().difference(lastFail) < autoSyncErrorCooldown) {
      return;
    }
    _autoPushTimer?.cancel();
    _autoPushTimer = Timer(autoPushDebounce, () {
      if (_disposed) return;
      unawaited(runBackgroundSync());
    });
  }

  /// Called by AdaptiveShell on AppLifecycleState changes.
  void setAppForeground(bool inForeground) {
    _appInForeground = inForeground;
    if (!inForeground) {
      _stopForegroundPolling();
      return;
    }
    checkMidnightRollover();
    if (_syncStatus.enabled && !_syncStatus.pausedAfterRestore) {
      _ensureForegroundPolling();
      unawaited(runBackgroundSync(ignoreCooldown: true));
    }
  }

  /// Refreshes dashboard & baseline date cleanly if the local clock crossed midnight.
  void checkMidnightRollover() {
    if (_disposed || !isReady || _loading || _maintenanceBusy) return;
    if (_fixedToday != null) return;
    final todayNow = effectiveToday;
    if (_lastKnownCalendarDay != null && _lastKnownCalendarDay != todayNow) {
      _lastKnownCalendarDay = todayNow;
      unawaited(refreshAll());
    }
  }

  /// Runs a silent push+pull sync in the background without blocking UI or flashing error toasts.
  Future<void> runBackgroundSync({bool ignoreCooldown = false}) async {
    if (_disposed || !canAutoSync || !_appInForeground) return;
    if (_syncingNow) {
      final inFlight = _syncRunInFlight;
      if (inFlight != null) {
        try {
          await inFlight;
        } catch (_) {}
      }
      return;
    }
    if (!ignoreCooldown) {
      final lastFail = _lastAutoSyncFailure;
      if (lastFail != null &&
          DateTime.now().difference(lastFail) < autoSyncErrorCooldown) {
        return;
      }
    }
    String? key;
    try {
      if (await PlatformBridge.isSecureStorageAvailable()) {
        key = await PlatformBridge.getOrCreateWebdavCredentialKey();
      }
    } catch (_) {}
    if (_disposed || !canAutoSync || !_appInForeground) return;
    if (_syncingNow) {
      final inFlight = _syncRunInFlight;
      if (inFlight != null) {
        try {
          await inFlight;
        } catch (_) {}
      }
      return;
    }
    try {
      await syncRun(credentialKey: key);
    } catch (_) {
      _lastAutoSyncFailure = DateTime.now();
      if (!_disposed && _ledger != null) {
        try {
          final stRaw = await ledger.call('sync.status');
          _syncStatus = SyncStatusData.fromJson(stRaw);
          if (!_disposed) notifyListeners();
        } catch (_) {}
      }
    }
  }

  Future<List<SyncConflictItem>> fetchSyncConflicts({
    bool includeResolved = false,
  }) async {
    final raw = await ledger.call('sync.conflicts.list', {
      'includeResolved': includeResolved,
    });
    return (raw['items'] as List? ?? [])
        .whereType<Map>()
        .map((e) => SyncConflictItem.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<void> resolveSyncConflict({
    required String conflictId,
    required String resolution,
  }) async {
    await ledger.call('sync.conflicts.resolve', {
      'conflictId': conflictId,
      'resolution': resolution,
    });
    await refreshAll();
  }

  Future<List<SyncDeviceItem>> fetchSyncDevices({String? credentialKey}) async {
    final raw = await ledger.call('sync.devices.list', {
      if (credentialKey != null && credentialKey.isNotEmpty)
        'credentialKey': credentialKey,
    });
    return (raw['items'] as List? ?? [])
        .whereType<Map>()
        .map((e) => SyncDeviceItem.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<void> revokeSyncDevice({
    required String deviceId,
    String? credentialKey,
  }) async {
    await ledger.call('sync.devices.revoke', {
      'deviceId': deviceId,
      if (credentialKey != null && credentialKey.isNotEmpty)
        'credentialKey': credentialKey,
    });
  }

  Future<void> deleteSyncDevice({
    required String deviceId,
    String? credentialKey,
  }) async {
    await ledger.call('sync.devices.delete', {
      'deviceId': deviceId,
      if (credentialKey != null && credentialKey.isNotEmpty)
        'credentialKey': credentialKey,
    });
  }

  Future<WalletItem> saveWalletPocket({
    required String walletId,
    required String currency,
    required String opening,
    String? openingDate,
    int? expectedVersion,
    bool reconfigure = false,
  }) async {
    final raw = await ledger.call('wallets.savePocket', {
      'operationId': EasyLedger.operationId(),
      'walletId': walletId,
      'currency': currency,
      'opening': opening,
      'openingDate': ?openingDate,
      'expectedVersion': ?expectedVersion,
      if (reconfigure) 'reconfigure': true,
    });
    await refreshAll();
    return WalletItem.fromJson(raw);
  }

  Future<WalletItem> removeWalletPocket({
    required String walletId,
    required String currency,
    int? expectedVersion,
  }) async {
    final raw = await ledger.call('wallets.removePocket', {
      'operationId': EasyLedger.operationId(),
      'walletId': walletId,
      'currency': currency,
      'expectedVersion': ?expectedVersion,
    });
    await refreshAll();
    return WalletItem.fromJson(raw);
  }

  Future<PaymentChannelItem> savePaymentChannel({
    String? id,
    int? expectedVersion,
    required String name,
    String icon = 'payment',
    String color = '#0F766E',
    required List<String> walletIds,
  }) async {
    final raw = await ledger.call('paymentChannels.save', {
      'operationId': EasyLedger.operationId(),
      'id': ?id,
      'expectedVersion': ?expectedVersion,
      'name': name,
      'icon': icon,
      'color': color,
      'walletIds': walletIds,
    });
    await refreshAll();
    return PaymentChannelItem.fromJson(raw);
  }

  Future<PaymentChannelItem> archivePaymentChannel(
    PaymentChannelItem channel, {
    required bool archived,
  }) async {
    final raw = await ledger.call('paymentChannels.archive', {
      'operationId': EasyLedger.operationId(),
      'id': channel.id,
      'expectedVersion': channel.version,
      'archived': archived,
    });
    await refreshAll();
    return PaymentChannelItem.fromJson(raw);
  }

  Future<void> removePaymentChannel(PaymentChannelItem channel) async {
    await ledger.call('paymentChannels.remove', {
      'operationId': EasyLedger.operationId(),
      'id': channel.id,
      'expectedVersion': channel.version,
    });
    await refreshAll();
  }

  Future<void> reorderCurrencies(List<String> codes) async {
    await ledger.call('currencies.reorder', {
      'operationId': EasyLedger.operationId(),
      'codes': codes,
    });
    await refreshAll();
  }

  Future<void> reorderWallets(List<String> ids) async {
    await ledger.call('wallets.reorder', {
      'operationId': EasyLedger.operationId(),
      'ids': ids,
    });
    await refreshAll();
  }

  Future<void> reorderPaymentChannels(List<String> ids) async {
    await ledger.call('paymentChannels.reorder', {
      'operationId': EasyLedger.operationId(),
      'ids': ids,
    });
    await refreshAll();
  }

  Future<Json> configureCloudScheduler({
    bool? enabled,
    String? takeoverDate,
    bool runNow = false,
    String? credentialKey,
  }) async {
    final raw = await ledger.call('sync.scheduler.configure', {
      'enabled': ?enabled,
      'takeoverDate': ?takeoverDate,
      if (runNow) 'runNow': true,
      if (credentialKey != null && credentialKey.isNotEmpty)
        'credentialKey': credentialKey,
    });
    await refreshAll();
    return raw;
  }

  Future<List<CloudRunItem>> fetchCloudSchedulerRuns({
    String? credentialKey,
  }) async {
    final raw = await ledger.call('sync.scheduler.runs', {
      if (credentialKey != null && credentialKey.isNotEmpty)
        'credentialKey': credentialKey,
    });
    return (raw['items'] as List? ?? [])
        .whereType<Map>()
        .map((e) => CloudRunItem.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<void> disconnectSync() async {
    _autoPushTimer?.cancel();
    _autoPushTimer = null;
    _stopForegroundPolling();
    _lastAutoSyncFailure = null;
    await ledger.call('sync.disconnect');
    await refreshAll();
  }

  Future<NetworkProxyConfig> saveNetworkProxy({
    required String mode,
    required String host,
    required int port,
  }) async {
    final raw = await ledger.call('network.proxySave', {
      'mode': mode,
      'host': host.trim(),
      'port': port,
    });
    _networkProxy = NetworkProxyConfig.fromJson(raw);
    notifyListeners();
    return _networkProxy;
  }

  Future<void> setDisplayTimezone(String tz) async {
    final raw = await ledger.call('network.timezoneSave', {'timezone': tz});
    _displayTimezone = (raw['timezone'] ?? 'system').toString();
    LedgerFormat.displayTimezone = _displayTimezone;
    await refreshAll();
  }

  Future<void> saveDashboardWalletIds(List<String> walletIds) async {
    final raw = await ledger.call('network.dashboardWalletsSave', {
      'walletIds': walletIds.take(3).toList(),
    });
    _dashboardWalletIds = (raw['walletIds'] as List? ?? const [])
        .map((e) => e.toString())
        .where((e) => e.isNotEmpty)
        .take(3)
        .toList();
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _autoPushTimer?.cancel();
    _stopForegroundPolling();
    _ledger?.close();
    super.dispose();
  }
}

class LedgerScope extends InheritedNotifier<LedgerController> {
  const LedgerScope({
    super.key,
    required LedgerController controller,
    required super.child,
  }) : super(notifier: controller);

  static LedgerController of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<LedgerScope>();
    assert(scope != null, 'LedgerScope not found in widget tree');
    return scope!.notifier!;
  }
}
