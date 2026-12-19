import 'package:easy_ledger/easy_ledger.dart';
import 'package:material_ui/material_ui.dart';
import '../models/ledger_models.dart';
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

  DashboardData? _dashboard;
  WalletListData? _wallets;
  WalletListData? _allWalletsIncludingArchived;
  CategoryTreeData? _categories;
  CategoryTreeData? _allCategoriesIncludingArchived;
  List<TemplateItem> _templates = const [];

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
      _fixedToday ?? LedgerFormat.dateYmd(DateTime.now());

  ThemeMode get themeMode => _themeMode;
  String get view => _view;
  int get weekStartsOn => _weekStartsOn;
  bool get showAiPreviewSlots => _showAiPreviewSlots;

  DashboardData? get dashboard => _dashboard;
  WalletListData? get wallets => _wallets;
  WalletListData? get allWallets => _allWalletsIncludingArchived ?? _wallets;
  CategoryTreeData? get categories => _categories;
  CategoryTreeData? get allCategories =>
      _allCategoriesIncludingArchived ?? _categories;
  List<TemplateItem> get templates => _templates;

  String get storageBadgeLabel => switch (_storageMode) {
        StorageMode.localFile => '本机离线存储',
        StorageMode.demoSeeded => '验收样例库 (内存)',
        StorageMode.demoEmpty => '空账本演示 (内存)',
      };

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
    if (old != null && old != instance) {
      await old.close();
    }
    await refreshAll();
    _initializing = false;
    notifyListeners();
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

  Future<void> refreshDashboardOnly() async {
    if (_ledger == null) return;
    try {
      final dashJson = await ledger.call('dashboard.get', {
        'view': _view,
        'weekStartsOn': _weekStartsOn,
        if (_fixedToday != null) 'asOfDate': _fixedToday,
      });
      _dashboard = DashboardData.fromJson(dashJson);
      _lastError = null;
    } catch (e) {
      _lastError = e;
    }
    notifyListeners();
  }

  Future<void> refreshAll() async {
    if (_ledger == null) return;
    _loading = true;
    notifyListeners();
    try {
      final results = await Future.wait<Json>([
        ledger.call('dashboard.get', {
          'view': _view,
          'weekStartsOn': _weekStartsOn,
          if (_fixedToday != null) 'asOfDate': _fixedToday,
        }),
        ledger.call('wallets.list'),
        ledger.call('wallets.list', {'includeArchived': true}),
        ledger.call('categories.tree'),
        ledger.call('categories.tree', {'includeArchived': true}),
        ledger.call('templates.list'),
      ]);
      _dashboard = DashboardData.fromJson(results[0]);
      _wallets = WalletListData.fromJson(results[1]);
      _allWalletsIncludingArchived = WalletListData.fromJson(results[2]);
      _categories = CategoryTreeData.fromJson(results[3]);
      _allCategoriesIncludingArchived = CategoryTreeData.fromJson(results[4]);
      _templates = (results[5]['items'] as List? ?? [])
          .map((e) => TemplateItem.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
      _dataRevision++;
      _lastError = null;
    } catch (e) {
      _lastError = e;
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  /// Resolves an accountId to its parent WalletItem (including archived wallets).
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

  CategoryNode? categoryById(String? categoryId) {
    if (categoryId == null) return null;
    for (final c in allCategories?.items ?? const <CategoryNode>[]) {
      if (c.id == categoryId) return c;
    }
    return null;
  }

  String accountDisplayName(String? accountId) {
    final w = walletByAccountId(accountId);
    if (w == null) return accountId ?? '未知账户';
    return w.archived ? '${w.name}（已归档）' : w.name;
  }

  String categoryDisplayName(String? categoryId) {
    final c = categoryById(categoryId);
    if (c == null) return categoryId ?? '未分类';
    return c.archived ? '${c.name}（已归档）' : c.name;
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

  @override
  void dispose() {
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
