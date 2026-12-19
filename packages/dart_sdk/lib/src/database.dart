part of '../easy_ledger.dart';

const _schema = '''
CREATE TABLE wallets(
 id TEXT PRIMARY KEY, name TEXT NOT NULL, version INTEGER NOT NULL,
 archived INTEGER NOT NULL, prepaid INTEGER NOT NULL, included INTEGER NOT NULL,
 meta TEXT NOT NULL
);
CREATE TABLE accounts(
 id TEXT PRIMARY KEY, wallet TEXT NOT NULL UNIQUE REFERENCES wallets(id),
 currency TEXT NOT NULL CHECK(currency='CNY'), opening INTEGER NOT NULL, since_day TEXT NOT NULL
);
CREATE TABLE categories(
 id TEXT PRIMARY KEY, name TEXT NOT NULL, kind TEXT NOT NULL, parent TEXT REFERENCES categories(id),
 meta TEXT NOT NULL, archived INTEGER NOT NULL, version INTEGER NOT NULL
);
CREATE TABLE templates(id TEXT PRIMARY KEY,name TEXT NOT NULL,draft TEXT NOT NULL,version INTEGER NOT NULL,archived INTEGER NOT NULL);
CREATE TABLE transactions(
 id TEXT PRIMARY KEY, version INTEGER NOT NULL, deleted INTEGER NOT NULL,
 kind TEXT NOT NULL, business_day TEXT NOT NULL, utc_us INTEGER NOT NULL,
 parent TEXT REFERENCES transactions(id), draft TEXT NOT NULL,
 principal INTEGER NOT NULL, fee INTEGER NOT NULL, modified_at TEXT NOT NULL
);
CREATE INDEX tx_date ON transactions(deleted,business_day,utc_us);
CREATE INDEX tx_parent ON transactions(parent,deleted);
CREATE TABLE wallet_entries(
 tx TEXT NOT NULL REFERENCES transactions(id),account TEXT NOT NULL REFERENCES accounts(id),
 delta INTEGER NOT NULL,PRIMARY KEY(tx,account)
);
CREATE INDEX entries_account ON wallet_entries(account,tx);
CREATE TABLE report_items(
 tx TEXT NOT NULL REFERENCES transactions(id),view TEXT NOT NULL,category TEXT NOT NULL REFERENCES categories(id),
 kind TEXT NOT NULL, amount INTEGER NOT NULL
);
CREATE INDEX reports_tx ON report_items(tx,view);
CREATE TABLE operations(
 id TEXT PRIMARY KEY, method TEXT NOT NULL, request TEXT NOT NULL, response TEXT NOT NULL,
 previous TEXT, created_at TEXT NOT NULL
);
PRAGMA application_id=0x454C4447;
PRAGMA user_version=1;
''';

const _mutations = {
  'wallets.save',
  'wallets.archive',
  'accounts.open',
  'accounts.adjust',
  'categories.save',
  'categories.archive',
  'templates.save',
  'templates.archive',
  'transactions.commit',
  'refunds.commit',
  'transactions.delete',
  'trash.restore',
  'operations.undo',
};

dynamic _sorted(dynamic v) {
  if (v is Map) {
    final keys = v.keys.cast<String>().toList()..sort();
    return {for (final k in keys) k: _sorted(v[k])};
  }
  if (v is List) return v.map(_sorted).toList();
  return v;
}

class _Store {
  final Database db;
  final String? fixedToday;
  final previews = <String, ({DateTime expiry, Json draft, Json result})>{};
  Json? previous;
  _Store(this.db, this.fixedToday);
  String get today => fixedToday ?? _date(DateTime.now());
  String get now => DateTime.now().toUtc().toIso8601String();

  List<Json> rows(String sql, [List<Object?> args = const []]) =>
      db.select(sql, args).map((r) => Json.of(r)).toList();
  Json one(String sql, [List<Object?> args = const []]) {
    final r = rows(sql, args);
    if (r.isEmpty) _fail('NOT_FOUND', '找不到指定记录');
    return r.single;
  }

  void init() {
    _day(today);
    db.execute('PRAGMA busy_timeout=5000');
    db.execute('PRAGMA foreign_keys=ON');
    final appId = db.select('PRAGMA application_id').single.values.first;
    if (appId != 0x454C4447 &&
        (appId != 0 ||
            db.userVersion != 0 ||
            db.select('SELECT 1 FROM sqlite_master LIMIT 1').isNotEmpty)) {
      _fail('INCOMPATIBLE_DATABASE', '文件中已有其他应用的数据，请选择独立账本文件');
    }
    db.execute('PRAGMA journal_mode=WAL');
    db.execute('BEGIN IMMEDIATE');
    try {
      final v = db.userVersion;
      if (v > 1) _fail('UPGRADE_REQUIRED', '数据库版本较新，请升级应用');
      if (v == 0) {
        db.execute(_schema);
        for (final (id, name) in [
          ('food', '餐饮'),
          ('travel', '交通'),
          ('service', '数字服务'),
          ('topup', '商家充值'),
          ('fee', '手续费'),
          ('other', '其他支出'),
          ('salary', '工资'),
          ('income', '其他收入'),
        ]) {
          db.execute("INSERT INTO categories VALUES(?,?,?,NULL,'{}',0,1)", [
            'cat_$id',
            name,
            id == 'salary' || id == 'income' ? 'income' : 'expense',
          ]);
        }
      }
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }

  Json run(String method, Json args) {
    final write = _mutations.contains(method);
    previous = null;
    db.execute(write ? 'BEGIN IMMEDIATE' : 'BEGIN');
    try {
      final result = write ? _write(method, args) : route(method, args);
      db.execute('COMMIT');
      if (method == 'transactions.commit' || method == 'refunds.commit') {
        previews.remove(args['previewId']);
      }
      return result;
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }

  Json _write(String method, Json args) {
    final key = _req(args, 'operationId');
    final request = jsonEncode(_sorted(args));
    final past = rows('SELECT * FROM operations WHERE id=?', [key]);
    if (past.isNotEmpty) {
      if (past.single['method'] != method ||
          past.single['request'] != request) {
        _fail('IDEMPOTENCY_CONFLICT', '操作 ID 已用于其他请求');
      }
      return _decode(past.single['response']);
    }
    final reply = route(method, args);
    db.execute('INSERT INTO operations VALUES(?,?,?,?,?,?)', [
      key,
      method,
      request,
      jsonEncode(reply),
      previous == null ? null : jsonEncode(previous),
      now,
    ]);
    return reply;
  }

  Json route(String m, Json p) => switch (m) {
    'wallets.list' => walletList(p),
    'wallets.detail' => wallet(_req(p, 'id')),
    'accounts.open' || 'wallets.save' || 'wallets.archive' => saveWallet(m, p),
    'categories.tree' => categoryTree(p),
    'categories.save' || 'categories.archive' => saveCategory(m, p),
    'templates.list' ||
    'templates.save' ||
    'templates.instantiate' ||
    'templates.archive' => template(m, p),
    'ledgers.list' => {
      'items': [
        {'id': 'ledger_daily', 'name': '日常账本'},
      ],
    },
    'currencies.list' => {
      'items': [
        {'code': 'CNY', 'digits': 2, 'symbol': '¥'},
      ],
    },
    'transactions.preview' || 'refunds.preview' => preview(m, p),
    'transactions.commit' || 'refunds.commit' => commit(m, p),
    'accounts.adjust' => adjust(p),
    'transactions.detail' => detail(_req(p, 'id'), withRefunds: true),
    'refunds.context' => refundContext(_req(p, 'originalId')),
    'transactions.delete' ||
    'trash.restore' ||
    'operations.undo' => change(m, p),
    'operations.status' => _decode(
      one('SELECT response FROM operations WHERE id=?', [
        _req(p, 'operationId'),
      ])['response'],
    ),
    'transactions.search' ||
    'trash.list' => search(p, trash: m == 'trash.list'),
    'reports.breakdown' => breakdown(p),
    'reports.summary' ||
    'reports.trend' ||
    'reports.categories' => report(m, p),
    'dashboard.get' => dashboard(p),
    _ => _fail('UNKNOWN_METHOD', '当前版本不支持该操作', {'method': m}),
  };
}
