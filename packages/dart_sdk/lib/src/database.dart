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

const _upgrade2 = r'''
CREATE TABLE IF NOT EXISTS currencies(code TEXT PRIMARY KEY, name TEXT NOT NULL, symbol TEXT NOT NULL, digits INTEGER NOT NULL);
INSERT OR IGNORE INTO currencies VALUES
 ('CNY','人民币','¥',2),('USD','美元','$',2),('EUR','欧元','€',2),
 ('JPY','日元','¥',0),('GBP','英镑','£',2),('HKD','港币','HK$',2);
CREATE TABLE IF NOT EXISTS rates(code TEXT NOT NULL REFERENCES currencies(code), day TEXT NOT NULL,
 rate TEXT NOT NULL, source TEXT NOT NULL, fetched TEXT NOT NULL, PRIMARY KEY(code,day,source));
CREATE TABLE IF NOT EXISTS pending(
 id TEXT PRIMARY KEY, version INTEGER NOT NULL, state TEXT NOT NULL CHECK(state IN ('pending','settled','cancelled')),
 account TEXT NOT NULL REFERENCES accounts(id), category TEXT NOT NULL REFERENCES categories(id),
 ordered_us INTEGER NOT NULL, draft TEXT NOT NULL, estimate INTEGER CHECK(estimate>0),
 modified_at TEXT NOT NULL, posted TEXT UNIQUE REFERENCES transactions(id),
 CHECK((state='settled' AND posted IS NOT NULL AND posted=id) OR (state!='settled' AND posted IS NULL))
);
CREATE INDEX IF NOT EXISTS pending_account ON pending(account,state);
CREATE INDEX IF NOT EXISTS pending_category ON pending(category,state);
CREATE INDEX IF NOT EXISTS pending_order ON pending(state,ordered_us);
PRAGMA user_version=2;
''';

const _upgrade5 = '''
CREATE TABLE IF NOT EXISTS schedules(
 id TEXT PRIMARY KEY, name TEXT NOT NULL, start_date TEXT NOT NULL, rule TEXT NOT NULL,
 draft TEXT NOT NULL, mode TEXT NOT NULL, state TEXT NOT NULL, version INTEGER NOT NULL,
 paused_at TEXT, ledger TEXT NOT NULL REFERENCES ledgers(id), category TEXT REFERENCES categories(id),
 source TEXT REFERENCES accounts(id), destination TEXT REFERENCES accounts(id), currency TEXT REFERENCES currencies(code)
);
CREATE TABLE IF NOT EXISTS subscriptions(
 id TEXT PRIMARY KEY, schedule_id TEXT NOT NULL UNIQUE REFERENCES schedules(id),
 service TEXT NOT NULL, meta TEXT NOT NULL, state TEXT NOT NULL, version INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS schedule_occurrences(
 id TEXT PRIMARY KEY, schedule_id TEXT NOT NULL REFERENCES schedules(id), scheduled_date TEXT NOT NULL,
 state TEXT NOT NULL, draft TEXT NOT NULL, reason TEXT, version INTEGER NOT NULL, terms TEXT NOT NULL DEFAULT '{}',
 tx TEXT UNIQUE REFERENCES transactions(id) ON DELETE SET NULL,
 UNIQUE(schedule_id,scheduled_date)
);
CREATE INDEX IF NOT EXISTS occurrence_due ON schedule_occurrences(state,scheduled_date);
CREATE TABLE IF NOT EXISTS csv_imports(
 fingerprint TEXT PRIMARY KEY, tx TEXT NOT NULL UNIQUE REFERENCES transactions(id) ON DELETE CASCADE
);
PRAGMA user_version=5;
''';

const _upgrade6 = r'''
CREATE TABLE IF NOT EXISTS transaction_ledgers(
 tx TEXT NOT NULL REFERENCES transactions(id) ON DELETE CASCADE,
 ledger TEXT NOT NULL REFERENCES ledgers(id),
 is_primary INTEGER NOT NULL DEFAULT 0,
 PRIMARY KEY(tx, ledger)
);
CREATE INDEX IF NOT EXISTS tx_ledgers_ledger ON transaction_ledgers(ledger, tx);
CREATE UNIQUE INDEX IF NOT EXISTS tx_ledgers_primary ON transaction_ledgers(tx) WHERE is_primary=1;
INSERT OR IGNORE INTO transaction_ledgers(tx,ledger,is_primary) SELECT id,ledger,1 FROM transactions;
PRAGMA user_version=6;
''';

const _upgrade7 = r'''
CREATE TABLE IF NOT EXISTS sync_state(
 key TEXT PRIMARY KEY,
 value TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS sync_outbox(
 id INTEGER PRIMARY KEY AUTOINCREMENT,
 op_id TEXT NOT NULL UNIQUE,
 method TEXT NOT NULL,
 args_json TEXT NOT NULL,
 entity_type TEXT NOT NULL DEFAULT '',
 entity_id TEXT NOT NULL DEFAULT '',
 local_snapshot TEXT,
 created_at TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS sync_conflicts(
 id TEXT PRIMARY KEY,
 op_id TEXT NOT NULL,
 code TEXT NOT NULL,
 message TEXT NOT NULL,
 entity_type TEXT NOT NULL,
 entity_id TEXT NOT NULL,
 method TEXT NOT NULL,
 args_json TEXT NOT NULL,
 local_snapshot TEXT,
 remote_snapshot TEXT,
 status TEXT NOT NULL DEFAULT 'open',
 resolution TEXT,
 created_at TEXT NOT NULL,
 resolved_at TEXT
);
PRAGMA user_version=7;
''';

void _applyUpgrade8(Database db) {
  final curCols = db
      .select('PRAGMA table_info(currencies)')
      .map((r) => r['name'] as String)
      .toSet();
  if (!curCols.contains('sort_order')) {
    db.execute(
      'ALTER TABLE currencies ADD COLUMN sort_order INTEGER NOT NULL DEFAULT 0',
    );
    final existing = db.select('SELECT code FROM currencies ORDER BY rowid');
    var idx = 1;
    for (final r in existing) {
      final code = r['code'] as String;
      db.execute('UPDATE currencies SET sort_order=? WHERE code=?', [
        code == 'CNY' ? 0 : idx++,
        code,
      ]);
    }
  }
  db.execute('''
CREATE TABLE IF NOT EXISTS wallet_pockets(
 wallet TEXT NOT NULL REFERENCES wallets(id) ON DELETE CASCADE,
 currency TEXT NOT NULL REFERENCES currencies(code),
 opening INTEGER NOT NULL DEFAULT 0,
 since_day TEXT NOT NULL,
 PRIMARY KEY(wallet, currency)
);
CREATE TABLE IF NOT EXISTS wallet_pocket_entries(
 tx TEXT NOT NULL REFERENCES transactions(id) ON DELETE CASCADE,
 wallet TEXT NOT NULL REFERENCES wallets(id) ON DELETE CASCADE,
 currency TEXT NOT NULL REFERENCES currencies(code),
 delta INTEGER NOT NULL,
 PRIMARY KEY(tx, wallet, currency)
);
CREATE INDEX IF NOT EXISTS pocket_entries_wallet ON wallet_pocket_entries(wallet, currency, tx);
CREATE TABLE IF NOT EXISTS payment_channels(
 id TEXT PRIMARY KEY,
 name TEXT NOT NULL,
 icon TEXT NOT NULL DEFAULT 'payment',
 color TEXT NOT NULL DEFAULT '#0F766E',
 archived INTEGER NOT NULL DEFAULT 0,
 version INTEGER NOT NULL DEFAULT 1,
 sort_order INTEGER NOT NULL DEFAULT 0
);
CREATE TABLE IF NOT EXISTS payment_channel_wallets(
 channel_id TEXT NOT NULL REFERENCES payment_channels(id) ON DELETE CASCADE,
 wallet_id TEXT NOT NULL REFERENCES wallets(id) ON DELETE CASCADE,
 sort_order INTEGER NOT NULL DEFAULT 0,
 PRIMARY KEY(channel_id, wallet_id)
);
PRAGMA user_version=8;
''');
}

const _mutations = {
  'schedules.save',
  'schedules.pause',
  'schedules.resume',
  'schedules.end',
  'schedules.archive',
  'schedules.syncDue',
  'schedules.execute',
  'schedules.skip',
  'schedules.matchTransaction',
  'subscriptions.save',
  'subscriptions.pause',
  'subscriptions.resume',
  'subscriptions.cancel',
  'subscriptions.matchTransaction',
  'subscriptions.importCsvCommit',
  'import.commitZip',
  'import.commitCsv',
  'import.rollback',
  'pending.create',
  'pending.update',
  'pending.cancel',
  'pending.reopen',
  'pending.refreshRate',
  'pending.settle',
  'currencies.add',
  'currencies.remove',
  'currencies.reorder',
  'rates.save',
  'rates.deleteManual',
  'wallets.save',
  'wallets.archive',
  'wallets.delete',
  'wallets.restore',
  'wallets.purge',
  'wallets.savePocket',
  'wallets.removePocket',
  'wallets.reorder',
  'paymentChannels.save',
  'paymentChannels.archive',
  'paymentChannels.remove',
  'paymentChannels.reorder',
  'accounts.open',
  'accounts.adjust',
  'categories.save',
  'categories.archive',
  'categories.reorder',
  'categories.remove',
  'ledgers.save',
  'ledgers.archive',
  'ledgers.remove',
  'ledgers.setLinkAll',
  'templates.save',
  'templates.archive',
  'templates.remove',
  'transactions.commit',
  'refunds.commit',
  'transactions.delete',
  'transactions.purge',
  'transactions.convertToPending',
  'transactions.setLinkedLedgers',
  'transactions.batchCommit',
  'trash.restore',
  'trash.empty',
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
  String? filePath;
  final imports = <String, _ImportPreview>{};
  final subCsvPreviews = <String, _SubCsvPreview>{};
  final inspections = <String, Json>{};
  final dav = _DavConfig();
  String? _sessionSyncToken;
  bool _applyingRemoteSync = false;
  bool _schedulesSyncDueChanged = false;
  Json? _syncContext;
  Json? _syncUndo;
  _Store(this.db, this.fixedToday);
  String get today {
    if (fixedToday != null) return fixedToday!;
    try {
      final r = db.select(
        "SELECT value FROM sync_state WHERE key='display_timezone'",
      );
      if (r.isNotEmpty) {
        final tz = (r.first['value'] as String?) ?? 'system';
        final m = RegExp(r'^([+-])(\d{2}):(\d{2})$').firstMatch(tz);
        if (m != null) {
          final sign = m.group(1) == '-' ? -1 : 1;
          final mins =
              sign * (int.parse(m.group(2)!) * 60 + int.parse(m.group(3)!));
          return _date(DateTime.now().toUtc().add(Duration(minutes: mins)));
        }
      }
    } catch (_) {}
    return _date(DateTime.now());
  }
  String get now => DateTime.now().toUtc().toIso8601String();

  List<Json> rows(String sql, [List<Object?> args = const []]) =>
      db.select(sql, args).map((r) => Json.of(r)).toList();
  Json one(String sql, [List<Object?> args = const []]) {
    final r = rows(sql, args);
    if (r.isEmpty) _fail('NOT_FOUND', '找不到指定记录');
    return r.single;
  }

  void init(String? path) {
    filePath = path;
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
    final openVersion = db.userVersion;
    if (openVersion > 8) _fail('UPGRADE_REQUIRED', '数据库版本较新，请升级应用');
    if (openVersion >= 1 && openVersion < 8 && path != null) {
      final legacy = openVersion < 4 ? 'before-v${openVersion + 1}-' : '';
      db.execute('VACUUM INTO ?', [
        '$path.before-v8-$legacy${_id("backup")}.sqlite',
      ]);
    }
    db.execute('PRAGMA journal_mode=WAL');
    db.execute('BEGIN IMMEDIATE');
    try {
      final v = db.userVersion;
      if (v > 8) _fail('UPGRADE_REQUIRED', '数据库版本较新，请升级应用');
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
      if (v < 2) db.execute(_upgrade2);
      if (v < 3) {
        final cols = rows(
          'PRAGMA table_info(wallets)',
        ).map((r) => r['name'] as String).toSet();
        if (!cols.contains('deleted')) {
          db.execute(
            'ALTER TABLE wallets ADD COLUMN deleted INTEGER NOT NULL DEFAULT 0',
          );
        }
        if (!cols.contains('deleted_at')) {
          db.execute('ALTER TABLE wallets ADD COLUMN deleted_at TEXT');
        }
        db.execute('PRAGMA user_version=3');
      }
      if (v < 4) {
        db.execute('''
          CREATE TABLE IF NOT EXISTS ledgers(
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            description TEXT NOT NULL DEFAULT '',
            icon TEXT NOT NULL DEFAULT 'book',
            color TEXT NOT NULL DEFAULT '#0F766E',
            archived INTEGER NOT NULL DEFAULT 0,
            is_default INTEGER NOT NULL DEFAULT 0,
            version INTEGER NOT NULL DEFAULT 1,
            sort_order INTEGER NOT NULL DEFAULT 0
          )
        ''');
        db.execute('''
          INSERT OR IGNORE INTO ledgers(id,name,description,icon,color,archived,is_default,version,sort_order)
          VALUES('ledger_daily','日常账本','默认日常收支账本','book','#0F766E',0,1,1,0)
        ''');
        final catCols = rows(
          'PRAGMA table_info(categories)',
        ).map((r) => r['name'] as String).toSet();
        if (!catCols.contains('sort_order')) {
          db.execute(
            'ALTER TABLE categories ADD COLUMN sort_order INTEGER NOT NULL DEFAULT 0',
          );
        }
        final txCols = rows(
          'PRAGMA table_info(transactions)',
        ).map((r) => r['name'] as String).toSet();
        if (!txCols.contains('ledger')) {
          db.execute(
            "ALTER TABLE transactions ADD COLUMN ledger TEXT NOT NULL DEFAULT 'ledger_daily'",
          );
        }
        db.execute(
          'CREATE INDEX IF NOT EXISTS tx_ledger ON transactions(ledger,deleted,business_day)',
        );
        final pendingCols = rows(
          'PRAGMA table_info(pending)',
        ).map((r) => r['name'] as String).toSet();
        if (!pendingCols.contains('ledger')) {
          db.execute(
            "ALTER TABLE pending ADD COLUMN ledger TEXT NOT NULL DEFAULT 'ledger_daily'",
          );
        }
        db.execute('PRAGMA user_version=4');
      }
      if (v < 5) {
        db.execute(_upgrade5);
        if (!rows(
          'PRAGMA table_info(schedule_occurrences)',
        ).any((c) => c['name'] == 'terms')) {
          db.execute(
            "ALTER TABLE schedule_occurrences ADD COLUMN terms TEXT NOT NULL DEFAULT '{}'",
          );
        }
      }
      if (v < 6) {
        db.execute(_upgrade6);
      }
      if (v < 7) {
        db.execute(_upgrade7);
      }
      if (v < 8) {
        _applyUpgrade8(db);
      }
      // Covering indexes for fast transaction pagination & view summary (idempotent, no schema bump).
      db.execute(
        'CREATE INDEX IF NOT EXISTS tx_deleted_utc ON transactions(deleted, utc_us DESC)',
      );
      db.execute(
        'CREATE INDEX IF NOT EXISTS reports_view_tx ON report_items(view, tx, kind, amount)',
      );
      // Self-heal pending rows whose settlement transaction already exists
      // (e.g. after legacy _syncMergeSnapshot inserted the transaction but skipped updating pending.state).
      db.execute(
        """UPDATE pending
        SET state='settled', posted=id, version=version+1, modified_at=?
        WHERE state='pending' AND posted IS NULL
          AND EXISTS(SELECT 1 FROM transactions t WHERE t.id=pending.id)""",
        [now],
      );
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
      if (method == 'import.commitZip' || method == 'import.commitCsv') {
        imports.remove(args['previewId']);
      }
      if (method == 'transactions.commit' ||
          method == 'refunds.commit' ||
          method == 'pending.settle' ||
          method == 'transactions.batchCommit') {
        previews.remove(args['previewId']);
      }
      return result;
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }

  Json _write(String method, Json args) {
    _schedulesSyncDueChanged = false;
    _syncContext = null;
    _syncUndo = null;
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
    final previewDraft =
        (method == 'transactions.commit' || method == 'refunds.commit') &&
            args['previewId'] is String
        ? previews[args['previewId']]?.draft
        : null;
    final reply = route(method, args);
    db.execute('INSERT INTO operations VALUES(?,?,?,?,?,?)', [
      key,
      method,
      request,
      jsonEncode(reply),
      previous == null ? null : jsonEncode(previous),
      now,
    ]);
    _recordSyncOutbox(
      opId: key,
      method: method,
      args: args,
      reply: reply,
      previewDraft: previewDraft,
    );
    return reply;
  }

  Json route(String m, Json p) => switch (m) {
    'schedules.list' ||
    'schedules.detail' ||
    'schedules.save' ||
    'schedules.pause' ||
    'schedules.resume' ||
    'schedules.end' ||
    'schedules.archive' ||
    'schedules.syncDue' ||
    'schedules.execute' ||
    'schedules.skip' ||
    'schedules.matchTransaction' ||
    'schedules.occurrences' => scheduling(m, p),
    'subscriptions.list' ||
    'subscriptions.detail' ||
    'subscriptions.save' ||
    'subscriptions.pause' ||
    'subscriptions.resume' ||
    'subscriptions.cancel' ||
    'subscriptions.summary' ||
    'subscriptions.matchTransaction' ||
    'subscriptions.importCsvPreview' ||
    'subscriptions.importCsvCommit' ||
    'subscriptions.exportCsv' => subscription(m, p),
    'export.transactionsCsv' ||
    'export.fullZip' ||
    'import.previewZip' ||
    'import.previewCsv' ||
    'import.commitZip' ||
    'import.commitCsv' ||
    'import.rollback' => migration(m, p),
    'wallets.types' => walletTypes(),
    'pending.create' ||
    'pending.update' ||
    'pending.cancel' ||
    'pending.reopen' ||
    'pending.refreshRate' => changePending(m, p),
    'pending.previewSettlement' || 'pending.settle' => settle(m, p),
    'pending.list' || 'pending.summary' => pendingList(m, p),
    'pending.detail' => pendingDetail(_req(p, 'id')),
    'currencies.add' ||
    'currencies.remove' ||
    'currencies.reorder' ||
    'currencies.list' ||
    'rates.save' ||
    'rates.deleteManual' ||
    'rates.get' ||
    '_lookup' ||
    '_cacheRate' => rates(m, p),
    'wallets.list' => walletList(p),
    'wallets.trash' => trashedWallets(),
    'wallets.detail' => wallet(_req(p, 'id')),
    'accounts.open' || 'wallets.save' || 'wallets.archive' => saveWallet(m, p),
    'wallets.savePocket' => saveWalletPocket(p),
    'wallets.removePocket' => removeWalletPocket(p),
    'wallets.reorder' => reorderWallets(p),
    'wallets.delete' ||
    'wallets.restore' ||
    'wallets.purge' => changeWalletTrash(m, p),
    'paymentChannels.list' => paymentChannelList(p),
    'paymentChannels.save' ||
    'paymentChannels.archive' => savePaymentChannel(m, p),
    'paymentChannels.remove' => removePaymentChannel(p),
    'paymentChannels.reorder' => reorderPaymentChannels(p),
    'categories.tree' => categoryTree(p),
    'categories.save' || 'categories.archive' => saveCategory(m, p),
    'categories.reorder' => reorderCategories(p),
    'categories.remove' => removeUnusedCategory(p),
    'templates.list' ||
    'templates.save' ||
    'templates.instantiate' ||
    'templates.archive' ||
    'templates.remove' => template(m, p),
    'ledgers.list' => ledgerList(p),
    'ledgers.save' || 'ledgers.archive' => saveLedger(m, p),
    'ledgers.remove' => removeUnusedLedger(p),
    'ledgers.setLinkAll' => setLinkAll(p),
    'transactions.preview' || 'refunds.preview' => preview(m, p),
    'transactions.commit' || 'refunds.commit' => commit(m, p),
    'transactions.batchPreview' => batchPreview(p),
    'transactions.batchCommit' => batchCommit(p),
    'transactions.setLinkedLedgers' => setLinkedLedgers(p),
    'transactions.convertToPending' => convertToPending(p),
    'accounts.adjust' => adjust(p),
    'transactions.detail' => detail(_req(p, 'id'), withRefunds: true),
    'refunds.context' => refundContext(_req(p, 'originalId')),
    'transactions.delete' ||
    'trash.restore' ||
    'operations.undo' => change(m, p),
    'transactions.purge' => purgeTransaction(p),
    'trash.empty' => emptyTrash(p),
    '_syncSnapshotSummary' => _summary(),
    '_syncExportFullSnapshot' => _syncExportFullSnapshot(),
    '_syncApplyFullSnapshot' => _syncApplyFullSnapshot(p),
    '_syncMergeSnapshot' => _syncMergeSnapshot(p),
    '_syncApplyRemoteChange' => _syncApplyRemoteChange(p),
    'operations.status' => _decode(
      one('SELECT response FROM operations WHERE id=?', [
        _req(p, 'operationId'),
      ])['response'],
    ),
    'transactions.search' ||
    'trash.list' => search(p, trash: m == 'trash.list'),
    'reports.breakdown' => breakdown(p),
    'reports.compare' => compareReport(p),
    'reports.summary' ||
    'reports.trend' ||
    'reports.categories' => report(m, p),
    'dashboard.get' => dashboard(p),
    _ => _fail('UNKNOWN_METHOD', '当前版本不支持该操作', {'method': m}),
  };
}
