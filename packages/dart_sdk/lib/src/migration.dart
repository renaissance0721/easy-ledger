part of '../easy_ledger.dart';

// This allowlist deliberately omits operation receipts, device settings and secrets.
const _tables = [
  'currencies',
  'rates',
  'ledgers',
  'wallets',
  'accounts',
  'wallet_pockets',
  'payment_channels',
  'payment_channel_wallets',
  'categories',
  'templates',
  'transactions',
  'wallet_entries',
  'wallet_pocket_entries',
  'report_items',
  'pending',
  'schedules',
  'subscriptions',
  'schedule_occurrences',
  'csv_imports',
  'transaction_ledgers',
];
const _maxBytes = 128 * 1024 * 1024;
typedef _Tables = Map<String, List<Json>>;
String _digest(List<int> bytes) => sha256.convert(bytes).toString();
String _hashJson(Object? data) =>
    _digest(utf8.encode(jsonEncode(_sorted(data))));
String _csv(List<List<dynamic>> records) =>
    '\uFEFF${const ListToCsvConverter().convert(records)}';
String _safeCell(Object? value) {
  final text = value?.toString() ?? '';
  return RegExp(r'^[\s]*[=+@-]').hasMatch(text) &&
          !RegExp(r'^-\d+(\.\d+)?$').hasMatch(text)
      ? "'$text"
      : text;
}

List<List<String>> _parseCsv(String data) {
  final text = data.replaceFirst(RegExp('^\uFEFF'), '');
  final csv = CsvToListConverter(
    shouldParseNumbers: false,
    allowInvalid: false,
    eol: text.contains('\r\n') ? '\r\n' : '\n',
  );
  return csv.convert(text).map((r) => r.cast<String>()).toList();
}

Uint8List _zip(Map<String, List<int>> files) {
  final a = Archive();
  for (final e in files.entries) {
    a.addFile(ArchiveFile.bytes(e.key, e.value));
  }
  return ZipEncoder().encodeBytes(a);
}

Map<String, Uint8List> _unzip(
  List<int> bytes,
  Set<String> names, {
  Set<String> optional = const {},
}) {
  if (bytes.length > _maxBytes) throw const FormatException();
  final a = ZipDecoder().decodeBytes(bytes);
  final files = <String, Uint8List>{};
  final allowed = {...names, ...optional};
  var total = 0;
  for (final file in a) {
    total += file.size;
    if (!allowed.contains(file.name) ||
        files.containsKey(file.name) ||
        !file.isFile ||
        file.isSymbolicLink ||
        file.size < 0 ||
        total > _maxBytes) {
      throw const FormatException();
    }
    final data = file.content;
    if (data.length != file.size) throw const FormatException();
    files[file.name] = data;
  }
  if (names.any((n) => !files.containsKey(n))) throw const FormatException();
  return files;
}

void _newFile(String path, List<int> bytes) {
  if (bytes.length > _maxBytes) _fail('FILE_TOO_LARGE', '文件超过 128 MiB');
  final f = File(path);
  if (FileSystemEntity.typeSync(path, followLinks: false) !=
      FileSystemEntityType.notFound) {
    _fail('FILE_EXISTS', '请选择新文件名');
  }
  f.parent.createSync(recursive: true);
  f.createSync(exclusive: true);
  try {
    f.writeAsBytesSync(bytes, flush: true);
  } catch (_) {
    f.deleteSync();
    rethrow;
  }
}

Uint8List _readFile(String path) {
  final f = File(path);
  if (f.lengthSync() > _maxBytes) _fail('FILE_TOO_LARGE', '文件超过 128 MiB');
  return f.readAsBytesSync();
}

class _ImportPreview {
  final String kind, baseline;
  final _Tables? tables;
  final List<Json> drafts;
  final int skipped;
  final DateTime expires = DateTime.now().add(const Duration(minutes: 10));
  _ImportPreview(
    this.kind,
    this.baseline,
    this.tables,
    this.drafts,
    this.skipped,
  );
}

extension _Migration on _Store {
  _Tables _snapshot() => {
    for (final table in _tables)
      table: rows('SELECT * FROM $table ORDER BY rowid'),
  };
  Json _balances() => {
    for (final w in rows(_walletQuery))
      w['account'] as String: _fmt(w['balance'] as int),
  };
  List<String> _columns(String table) => rows(
    'PRAGMA table_info($table)',
  ).map((c) => c['name'] as String).toList();
  String _baseline() => _hashJson(_snapshot());
  Json _exportZip(String path) {
    final files = <String, List<int>>{};
    final counts = <String, int>{};
    for (final e in _snapshot().entries) {
      final cols = _columns(e.key);
      counts[e.key] = e.value.length;
      files['${e.key}.csv'] = utf8.encode(
        _csv([
          cols,
          for (final row in e.value) [for (final k in cols) jsonEncode(row[k])],
        ]),
      );
    }
    final manifest = {
      'format': 'easy-ledger-csv',
      'version': 1,
      'dbVersion': 8,
      'exportedAt': now,
      'counts': counts,
      'balances': _balances(),
      'sha256': {for (final e in files.entries) e.key: _digest(e.value)},
    };
    files['manifest.json'] = utf8.encode(jsonEncode(manifest));
    if (files.values.fold<int>(0, (total, file) => total + file.length) >
        _maxBytes) {
      _fail('FILE_TOO_LARGE', '分表总大小超过文件上限');
    }
    _newFile(path, _zip(files));
    return {'path': path, 'manifest': manifest};
  }

  Json _exportCsv(Json p) {
    final headers = [
      'id',
      'occurredAt',
      'timeZone',
      'status',
      'type',
      'title',
      'note',
      'merchant',
      'tags',
      'ledgerId',
      'ledger',
      'linkedLedgerIds',
      'linkedLedgers',
      'categoryId',
      'categoryPath',
      'fromAccountId',
      'payer',
      'toAccountId',
      'payee',
      'accountId',
      'currency',
      'amount',
      'originalAmount',
      'originalCurrency',
      'rate',
      'rateSource',
      'rateDate',
      'paid',
      'received',
      'fee',
      'feeMode',
      'feeCategoryId',
      'cashExpense',
      'cashIncome',
      'consumptionExpense',
      'consumptionIncome',
      'originalId',
      'templateId',
      'scheduleId',
      'occurrenceId',
      'subscriptionId',
      'modifiedAt',
      'deletedAt',
    ];
    final records = <List<String>>[headers];
    final names = {for (final w in rows(_walletQuery)) w['account']: w['name']};
    final cats = {for (final c in rows('SELECT * FROM categories')) c['id']: c};
    final books = {
      for (final l in rows('SELECT * FROM ledgers')) l['id']: l['name'],
    };
    for (final row in rows(
      'SELECT id,deleted,ledger FROM transactions ORDER BY utc_us,rowid',
    )) {
      if (p['ledgerId'] != null && p['ledgerId'] != 'all') {
        final filterLedger = p['ledgerId'] as String;
        if (row['ledger'] != filterLedger &&
            rows(
              'SELECT 1 FROM transaction_ledgers WHERE tx=? AND ledger=? LIMIT 1',
              [row['id'], filterLedger],
            ).isEmpty) {
          continue;
        }
      }
      if (p['includeDeleted'] == false && row['deleted'] == 1) continue;
      final t = detail(row['id'] as String);
      final d = _obj(t['draft']);
      final impact = t['reportImpact'];
      final path = <String>[];
      var c = cats[d['categoryId']];
      while (c != null) {
        path.add(c['name'] as String);
        c = cats[c['parent']];
      }
      final from = d['fromAccountId'], to = d['toAccountId'];
      final delta = {
        for (final e in t['accountChanges'] as List)
          e['accountId']: e['delta']['amount'],
      };
      records.add(
        [
          t['id'],
          d['occurredAt'],
          d['timeZone'] ??
              RegExp(
                r'(Z|[+-]\d\d:\d\d)$',
              ).firstMatch(d['occurredAt'] as String)?.group(0),
          t['status'],
          t['type'],
          d['title'] ?? t['displayTitle'],
          d['note'],
          d['merchant'],
          d['tags'],
          t['ledgerId'],
          books[t['ledgerId']],
          (t['linkedLedgerIds'] as List).join('|'),
          (t['linkedLedgerIds'] as List).map((id) => books[id]).join('|'),
          d['categoryId'],
          path.reversed.join(' / '),
          from,
          names[from],
          to,
          names[to],
          d['accountId'] ?? from ?? to,
          'CNY',
          t['principal']['amount'],
          d['originalMoney']?['amount'],
          d['originalMoney']?['currency'],
          d['fx']?['rate'],
          d['fx']?['source'],
          d['fx']?['date'],
          delta[from]?.toString().replaceFirst('-', ''),
          delta[to],
          t['feeAmount']['amount'],
          d['fee']?['mode'],
          d['fee']?['categoryId'],
          for (final view in ['cash', 'consumption'])
            for (final k in ['expenseDelta', 'incomeDelta'])
              impact[view][k]['amount'],
          d['originalId'],
          d['templateId'],
          t['scheduleId'],
          t['occurrenceId'],
          t['subscriptionId'],
          t['modifiedAt'],
          t['deletedAt'],
        ].map(_safeCell).toList(),
      );
    }
    final file = _req(p, 'path');
    _newFile(file, utf8.encode(_csv(records)));
    return {'path': file, 'rowCount': records.length - 1};
  }

  void _replaceTables(_Tables data) {
    db.execute('PRAGMA defer_foreign_keys=ON');
    for (final t in _tables.reversed) {
      db.execute('DELETE FROM $t');
    }
    for (final t in _tables) {
      final cols = _columns(t);
      for (final row in data[t]!) {
        _insertRow(t, cols, row);
      }
    }
    _validateData();
  }

  void _insertRow(String table, List<String> cols, Json row) {
    db.execute(
      "INSERT INTO $table(${cols.join(',')}) VALUES(${List.filled(cols.length, '?').join(',')})",
      [
        for (final k in cols)
          table == 'currencies' && k == 'sort_order' && row[k] == null
              ? 0
              : row[k],
      ],
    );
  }

  void _validateData() {
    if (rows('PRAGMA foreign_key_check').isNotEmpty) {
      _fail('IMPORT_DEPENDENCY', '表间引用缺失');
    }
    if (rows('''SELECT 1 FROM transactions t
      WHERE (SELECT COUNT(*) FROM transaction_ledgers tl WHERE tl.tx=t.id AND tl.is_primary=1) != 1
        OR NOT EXISTS(SELECT 1 FROM transaction_ledgers tl WHERE tl.tx=t.id AND tl.is_primary=1 AND tl.ledger=t.ledger)
      UNION ALL
      SELECT 1 FROM transaction_ledgers tl
      WHERE tl.is_primary NOT IN (0,1)
        OR (tl.is_primary=1 AND NOT EXISTS(SELECT 1 FROM transactions t WHERE t.id=tl.tx AND t.ledger=tl.ledger))
        OR (tl.is_primary=0 AND EXISTS(SELECT 1 FROM transactions t WHERE t.id=tl.tx AND t.ledger=tl.ledger))
      LIMIT 1''').isNotEmpty) {
      _fail('IMPORT_DEPENDENCY', '交易账本关联缺失、重复或与主账本不一致', {
        'table': 'transaction_ledgers',
      });
    }
    if (rows(
      r"""SELECT 1 FROM transactions t LEFT JOIN ledgers l ON l.id=t.ledger WHERE l.id IS NULL
      UNION ALL SELECT 1 FROM pending p LEFT JOIN ledgers l ON l.id=p.ledger WHERE l.id IS NULL
      UNION ALL SELECT 1 FROM wallets w LEFT JOIN accounts a ON a.wallet=w.id WHERE a.id IS NULL
      UNION ALL SELECT 1 FROM transactions t
        LEFT JOIN wallet_entries e ON e.tx=t.id
        LEFT JOIN wallet_pocket_entries pe ON pe.tx=t.id
        WHERE e.tx IS NULL AND pe.tx IS NULL
          AND (json_extract(t.draft,'$.fromAccountId') IS NOT NULL
               OR json_extract(t.draft,'$.toAccountId') IS NOT NULL
               OR json_extract(t.draft,'$.accountId') IS NOT NULL)
      UNION ALL SELECT 1 FROM schedule_occurrences WHERE id!=schedule_id||'@'||scheduled_date
      UNION ALL SELECT 1 FROM transactions t WHERE t.deleted=0 AND t.parent IS NOT NULL
        AND NOT EXISTS(SELECT 1 FROM transactions z WHERE z.id=t.parent AND z.deleted=0)
      LIMIT 1""",
    ).isNotEmpty) {
      _fail('IMPORT_DEPENDENCY', '缺少账本、账户或原交易');
    }
    if (rows(
          "SELECT 1 FROM ledgers WHERE id='ledger_daily' AND is_default=1",
        ).isEmpty ||
        rows(
          "SELECT 1 FROM currencies WHERE code='CNY' AND digits=2",
        ).isEmpty) {
      _fail('IMPORT_DEPENDENCY', '缺少默认账本或基准币种');
    }
    final parents = {
      for (final c in rows('SELECT id,parent FROM categories'))
        c['id']: c['parent'],
    };
    for (final id in parents.keys) {
      final path = <Object?>{};
      for (var key = id; key != null; key = parents[key]) {
        if (!path.add(key)) _fail('IMPORT_DEPENDENCY', '分类层级循环');
      }
    }
    for (final table in [..._tables, 'operations']) {
      final columns = _columns(table)
          .where(
            ['draft', 'meta', 'rule', 'terms', 'request', 'response'].contains,
          )
          .toList();
      if (columns.isEmpty) continue;
      for (final row in rows("SELECT ${columns.join(',')} FROM $table")) {
        if (row.values.any((v) => _containsCredential(_decode(v)))) {
          _fail('IMPORT_FORMAT', '数据包包含不允许的凭据字段', {'table': table});
        }
      }
    }
    for (final s in _rules({})) {
      final rule = _normalizeRule(_obj(s['rule']), s['startDate'] as String);
      _day(s['effectiveFrom'] as String);
      if (_hashJson(s['rule']) != _hashJson(rule) ||
          !_modes.contains(s['mode']) ||
          !['active', 'paused', 'ended', 'archived'].contains(s['status']) ||
          s['ledgerId'] != s['draft']['ledgerId']) {
        _fail('IMPORT_FORMAT', '计划规则或状态无效', {
          'table': 'schedules',
          'id': s['id'],
        });
      }
    }
    for (final o in rows('SELECT * FROM schedule_occurrences')) {
      _day(o['scheduled_date'] as String);
      if (![
            ..._closed,
            'scheduled',
            'reminder',
            'pending',
          ].contains(o['state']) ||
          o['tx'] != null && !['matched', 'posted'].contains(o['state'])) {
        _fail('IMPORT_DEPENDENCY', '计划期状态与交易关联不符', {
          'table': 'schedule_occurrences',
          'id': o['id'],
        });
      }
    }
    for (final row in rows('SELECT * FROM subscriptions')) {
      final sub = _subView(row);
      final schedule = _bySchedule(sub['scheduleId'] as String);
      final draft = _obj(schedule['draft']);
      final money = _original(sub['price'], zero: true);
      final priceZero = _isZeroAmount(money);
      final fromAccountId = sub['fromAccountId'] as String?;
      final expectedType = fromAccountId != null &&
              _account(fromAccountId, today, historical: true)['prepaid'] == 1
          ? 'prepaid_purchase'
          : 'expense';
      final draftMoney = draft['originalMoney'] ?? draft['paid'];
      final moneyMatch = priceZero
          ? _isZeroAmount(draftMoney)
          : _hashJson(money) == _hashJson(draftMoney);
      if (draft['type'] != expectedType ||
          draft['fromAccountId'] != fromAccountId ||
          draft['categoryId'] != sub['categoryId'] ||
          !moneyMatch) {
        _fail('IMPORT_DEPENDENCY', '订阅与定时规则不一致', {
          'table': 'subscriptions',
          'id': sub['id'],
        });
      }
    }
    // Check the business projections too. File hashes alone cannot establish
    // that a debit or a refund belongs to the supplied report categories.
    for (final (index, t) in rows(
      'SELECT * FROM transactions ORDER BY rowid',
    ).indexed) {
      final id = t['id'] as String;
      // Deleted refunds can legitimately refer to a subsequently edited parent.
      if (t['deleted'] == 1 && t['kind'] == 'refund') continue;
      final d = _decode(t['draft']);
      final computed = plan(d, historical: true, validatingId: id);
      final delta = {
        for (final e in rows('SELECT * FROM wallet_entries WHERE tx=?', [id]))
          e['account'] as String: e['delta'],
      };
      final pocketDelta = {
        for (final e in rows(
          'SELECT * FROM wallet_pocket_entries WHERE tx=?',
          [id],
        ))
          '${e['wallet']}:${e['currency']}': e['delta'],
      };
      final actual = rows(
        'SELECT view,category,kind,amount FROM report_items WHERE tx=? ORDER BY rowid',
        [id],
      );
      final expected = [
        for (final line in computed.items)
          {
            'view': line.view,
            'category': line.category,
            'kind': line.kind,
            'amount': line.amount,
          },
      ];
      if (computed.draft['type'] != t['kind'] ||
          computed.draft['ledgerId'] != t['ledger'] ||
          t['parent'] != d['originalId'] ||
          _req(d, 'occurredAt').substring(0, 10) != t['business_day'] ||
          _timestamp(_req(d, 'occurredAt')).microsecondsSinceEpoch !=
              t['utc_us'] ||
          computed.fee != t['fee'] ||
          computed.principal != t['principal'] ||
          _hashJson(delta) != _hashJson(computed.deltas) ||
          _hashJson(pocketDelta) != _hashJson(computed.pocketDeltas) ||
          _hashJson(actual) != _hashJson(expected)) {
        _fail('IMPORT_BALANCE', '交易、账户变动或报表分录不一致', {
          'table': 'transactions',
          'row': index + 2,
          'id': id,
        });
      }
    }
    for (final h in rows('SELECT * FROM pending')) {
      final d = _decode(h['draft']);
      if (h['account'] != d['fromAccountId'] ||
          h['category'] != d['categoryId'] ||
          h['ledger'] != (d['ledgerId'] ?? 'ledger_daily') ||
          h['estimate'] !=
              (d['estimatedPaid'] == null
                  ? null
                  : _minor(d['estimatedPaid']))) {
        _fail('IMPORT_BALANCE', '预留明细与待扣金额不符', {
          'table': 'pending',
          'id': h['id'],
        });
      }
    }
    _checkBalances(
      rows('SELECT id FROM accounts').map((a) => a['id'] as String),
    );
  }

  _Tables _readZip(String path) {
    const v8Tables = {
      'wallet_pockets',
      'wallet_pocket_entries',
      'payment_channels',
      'payment_channel_wallets',
    };
    final files = _unzip(
      _readFile(path),
      {
        'manifest.json',
        for (final t in _tables)
          if (t != 'transaction_ledgers' && !v8Tables.contains(t)) '$t.csv',
      },
      optional: {
        'transaction_ledgers.csv',
        for (final t in v8Tables) '$t.csv',
      },
    );
    final manifest = _decode(utf8.decode(files['manifest.json']!));
    final dbVersion = manifest['dbVersion'];
    final legacy = dbVersion == 5;
    final preV8 = dbVersion == 5 || dbVersion == 6 || dbVersion == 7;
    if (manifest['format'] != 'easy-ledger-csv' ||
        manifest['version'] != 1 ||
        (dbVersion != 5 &&
            dbVersion != 6 &&
            dbVersion != 7 &&
            dbVersion != 8) ||
        (legacy && files.containsKey('transaction_ledgers.csv')) ||
        (!legacy && !files.containsKey('transaction_ledgers.csv'))) {
      _fail('IMPORT_FORMAT', '迁移包格式或版本不支持');
    }
    final data = <String, List<Json>>{};
    for (final table in _tables) {
      if (legacy && table == 'transaction_ledgers') continue;
      if (preV8 && v8Tables.contains(table) && !files.containsKey('$table.csv')) {
        data[table] = <Json>[];
        continue;
      }
      final file = '$table.csv';
      final bytes = files[file]!;
      if (_digest(bytes) != manifest['sha256'][file]) {
        _fail('IMPORT_CHECKSUM', '迁移表校验失败', {'table': table});
      }
      final lines = _parseCsv(utf8.decode(bytes));
      final expectedColumns = _columns(table);
      final legacyCurrencyCols =
          preV8 &&
          table == 'currencies' &&
          jsonEncode(lines.first) ==
              jsonEncode(['code', 'name', 'symbol', 'digits']);
      final columns = legacyCurrencyCols
          ? ['code', 'name', 'symbol', 'digits']
          : expectedColumns;
      if (jsonEncode(lines.first) != jsonEncode(columns) ||
          lines.length - 1 != manifest['counts'][table]) {
        _fail('IMPORT_FORMAT', '列或行数不符', {'table': table});
      }
      final records = <Json>[];
      for (final line in lines.skip(1)) {
        if (line.length != columns.length) {
          _fail('IMPORT_FORMAT', '列数不符', {
            'table': table,
            'row': records.length + 2,
          });
        }
        final row = <String, dynamic>{};
        for (final (i, key) in columns.indexed) {
          final v = jsonDecode(line[i]);
          if (v != null && v is! String && v is! int) {
            _fail('IMPORT_FORMAT', '不支持的数据类型', {
              'table': table,
              'row': records.length + 2,
            });
          }
          row[key] = v;
        }
        if (legacyCurrencyCols) {
          row['sort_order'] = row['code'] == 'CNY' ? 0 : records.length + 1;
        }
        records.add(row);
      }
      data[table] = records;
    }
    if (legacy) {
      // DB v5 packages had no relation table. Backfill exactly the primary
      // ledger row for every transaction, mirroring the v6 migration.
      data['transaction_ledgers'] = [
        for (final row in data['transactions']!)
          {'tx': row['id'], 'ledger': row['ledger'], 'is_primary': 1},
      ];
    }
    final sandbox = _Store(sqlite3.openInMemory(), fixedToday);
    try {
      sandbox.init(null);
      sandbox.db.execute('BEGIN');
      sandbox._replaceTables(data);
      sandbox.db.execute('COMMIT');
      if (_hashJson(sandbox._balances()) != _hashJson(manifest['balances'])) {
        _fail('IMPORT_BALANCE', '钱包余额校验不一致');
      }
    } finally {
      sandbox.db.close();
    }
    return data;
  }

  // Compare by real primary keys. Report items are a multiset per transaction.
  Json _merge(_Tables incoming, List<Json> errors) {
    final current = _snapshot();
    var added = 0, skipped = 0;
    final fresh = sqlite3.openInMemory();
    late final bool empty;
    try {
      final pristine = _Store(fresh, fixedToday)..init(null);
      empty = _hashJson(current) == pristine._baseline();
    } finally {
      fresh.close();
    }
    if (_hashJson(current) == _hashJson(incoming)) {
      skipped = incoming.values.fold(0, (a, b) => a + b.length);
    } else if (empty) {
      _replaceTables(incoming);
      added = incoming.values.fold(0, (a, b) => a + b.length);
    } else {
      db.execute('PRAGMA defer_foreign_keys=ON');
      for (final t in _tables) {
        final cols = _columns(t);
        final keys = rows(
          'PRAGMA table_info($t)',
        ).where((c) => c['pk'] != 0).map((c) => c['name'] as String).toList();
        if (t == 'report_items') keys.add('tx');
        Map<String, List<Json>> groups(List<Json> records) {
          final map = <String, List<Json>>{};
          for (final row in records) {
            (map[jsonEncode([for (final k in keys) row[k]])] ??= []).add(row);
          }
          return map;
        }

        final existing = groups(current[t]!);
        for (final group in groups(incoming[t]!).entries) {
          final same = existing[group.key];
          if (same == null) {
            for (final row in group.value) {
              _insertRow(t, cols, row);
              added++;
            }
          } else if (_hashJson(same) == _hashJson(group.value)) {
            skipped += same.length;
          } else {
            errors.add({
              'table': t,
              'row': incoming[t]!.indexOf(group.value.first) + 2,
              'code': 'IMPORT_CONFLICT',
              'key': group.key,
            });
          }
        }
      }
      if (errors.isEmpty) _validateData();
    }
    return {'added': added, 'skipped': skipped};
  }

  String _resolve(String table, String value) {
    final sql = switch (table) {
      'accountId' =>
        'SELECT a.id FROM accounts a JOIN wallets w ON a.wallet=w.id WHERE a.id=? OR w.name=?',
      'categoryId' => 'SELECT id FROM categories WHERE id=? OR name=?',
      _ => 'SELECT id FROM ledgers WHERE id=? OR name=?',
    };
    final matches = rows(sql, [value, value]);
    if (matches.length != 1) _invalid(table, '找不到唯一对应项，请指定 ID');
    return matches.single['id'] as String;
  }

  Json _csvPlan(Json p, List<Json> drafts, List<Json> errors) {
    final text = p['csv'] as String? ?? utf8.decode(_readFile(_req(p, 'path')));
    final lines = _parseCsv(text);
    final header = lines.first;
    if (header.toSet().length != header.length) _invalid('header');
    final mapping = _optionalMap(p['mapping']) ?? {};
    final defaults = _optionalMap(p['defaults']) ?? {};
    int skipped = 0;
    final seen = <String>{};
    for (final (i, line) in lines.skip(1).indexed) {
      try {
        if (line.length != header.length) _invalid('row');
        String field(String key, [String fallback = '']) {
          final idx = header.indexOf((mapping[key] ?? key) as String);
          return idx < 0 || line[idx].trim().isEmpty
              ? (defaults[key] ?? fallback) as String
              : line[idx].trim();
        }

        if (field('status') == 'deleted') _invalid('status', '回收站数据请使用完整迁移');
        final type = switch (field('type')) {
          '收入' || 'income' => 'income',
          '支出' || 'expense' => 'expense',
          _ => _invalid('type'),
        };
        final date = field('date', field('occurredAt'));
        final code = field('currency', 'CNY');
        final money = {'amount': field('amount'), 'currency': code};
        final d = <String, dynamic>{
          'type': type,
          'occurredAt': date.length == 10
              ? '${date}T12:00:00${p['offset'] ?? '+08:00'}'
              : date,
          'ledgerId': _resolve('ledgerId', field('ledgerId', 'ledger_daily')),
          'categoryId': _resolve('categoryId', field('categoryId')),
          (type == 'income' ? 'toAccountId' : 'fromAccountId'): _resolve(
            'accountId',
            field('accountId'),
          ),
          if (code == 'CNY')
            (type == 'income' ? 'received' : 'paid'): money
          else
            'originalMoney': money,
          if (field('rate').isNotEmpty && code != 'CNY') 'rate': field('rate'),
          'note': field('note'),
        };
        final fingerprint = _hashJson([field('id'), d]);
        if (!seen.add(fingerprint) ||
            rows('SELECT 1 FROM csv_imports WHERE fingerprint=?', [
              fingerprint,
            ]).isNotEmpty ||
            (field('id').isNotEmpty &&
                rows('SELECT 1 FROM transactions WHERE id=?', [
                  field('id'),
                ]).isNotEmpty)) {
          skipped++;
          continue;
        }
        final r = plan(d);
        final txId = _save(null, r);
        db.execute('INSERT INTO csv_imports VALUES(?,?)', [fingerprint, txId]);
        drafts.add({'fingerprint': fingerprint, 'draft': d});
      } on LedgerException catch (e) {
        errors.add({
          'row': i + 2,
          'code': e.code,
          'message': e.message,
          ...e.details,
        });
      }
    }
    return {'added': drafts.length, 'skipped': skipped};
  }

  Json migration(String method, Json p) {
    if (method == 'export.fullZip') return _exportZip(_req(p, 'path'));
    if (method == 'export.transactionsCsv') return _exportCsv(p);
    if (method == 'import.rollback') {
      final op = one(
        "SELECT * FROM operations WHERE id=? AND method IN ('import.commitCsv','import.commitZip')",
        [_req(p, 'importOperationId')],
      );
      final prev = _decode(op['previous']);
      if (_baseline() != prev['after']) _fail('VERSION_CONFLICT', '导入后账本已变化');
      final current = _snapshot();
      final restored = _obj(
        prev['before'],
      ).map((k, v) => MapEntry(k, (v as List).map(_obj).toList()));
      final removedByTable = <String, List<Json>>{};
      for (final t in _tables) {
        if (t == 'wallet_entries' ||
            t == 'wallet_pocket_entries' ||
            t == 'report_items' ||
            t == 'transaction_ledgers') {
          continue;
        }
        final keys = rows(
          'PRAGMA table_info($t)',
        ).where((c) => c['pk'] != 0).map((c) => c['name'] as String).toList();
        if (keys.isEmpty) continue;
        final keepKeys = {
          for (final r in restored[t]!)
            jsonEncode([for (final k in keys) r[k]]),
        };
        final removed = <Json>[];
        for (final r in current[t]!) {
          final sig = jsonEncode([for (final k in keys) r[k]]);
          if (!keepKeys.contains(sig)) {
            removed.add({for (final k in keys) k: r[k]});
          }
        }
        if (removed.isNotEmpty) removedByTable[t] = removed;
      }
      _syncContext = {'removed': removedByTable};
      _replaceTables(restored);
      return {'rolledBack': true};
    }
    final zip = method.endsWith('Zip');
    final errors = <Json>[];
    if (method.startsWith('import.preview')) {
      final baseline = _baseline();
      final drafts = <Json>[];
      _Tables? data;
      Json result = {'added': 0, 'skipped': 0};
      db.execute('SAVEPOINT trial_import');
      try {
        if (zip) {
          data = _readZip(_req(p, 'path'));
          result = _merge(data, errors);
        } else {
          result = _csvPlan(p, drafts, errors);
        }
      } on LedgerException catch (e) {
        errors.add({'code': e.code, 'message': e.message, ...e.details});
      } catch (e) {
        errors.add({
          'code': e is SqliteException ? 'IMPORT_DEPENDENCY' : 'IMPORT_FORMAT',
        });
      } finally {
        db.execute('ROLLBACK TO trial_import');
        db.execute('RELEASE trial_import');
      }
      final id = _id('import');
      if (errors.isEmpty) {
        imports.removeWhere((_, v) => v.expires.isBefore(DateTime.now()));
        if (imports.length >= 4) imports.remove(imports.keys.first);
        imports[id] = _ImportPreview(
          zip ? 'Zip' : 'Csv',
          baseline,
          data,
          drafts,
          result['skipped'] as int,
        );
      } else if (p['errorPath'] != null) {
        final cols = ['row', 'table', 'code', 'field', 'message'];
        _newFile(
          _req(p, 'errorPath'),
          utf8.encode(
            _csv([
              cols,
              for (final e in errors) [for (final k in cols) _safeCell(e[k])],
            ]),
          ),
        );
      }
      return {
        ...result,
        'canCommit': errors.isEmpty,
        'errors': errors,
        if (errors.isEmpty) 'previewId': id,
      };
    }
    final preview = imports[_req(p, 'previewId')];
    if (preview == null ||
        preview.kind != (zip ? 'Zip' : 'Csv') ||
        preview.expires.isBefore(DateTime.now()) ||
        preview.baseline != _baseline()) {
      _fail('PREVIEW_EXPIRED', '请重新核对导入预览');
    }
    final before = _snapshot();
    late final int added;
    if (zip) {
      added = _merge(preview.tables!, errors)['added'] as int;
      if (errors.isNotEmpty) _fail('IMPORT_CONFLICT', '数据冲突');
    } else {
      for (final item in preview.drafts) {
        final txId = _save(null, plan(_obj(item['draft'])));
        db.execute('INSERT INTO csv_imports VALUES(?,?)', [
          item['fingerprint'],
          txId,
        ]);
      }
      added = preview.drafts.length;
    }
    previous = {'before': before, 'after': _baseline()};
    return {
      'added': added,
      'skipped': preview.skipped,
      'importOperationId': p['operationId'],
      'balances': _balances(),
    };
  }
}
