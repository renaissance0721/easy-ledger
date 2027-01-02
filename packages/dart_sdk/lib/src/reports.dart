part of '../easy_ledger.dart';

class _Range {
  final DateTime start, end, cut;
  final String granularity;
  int get days => cut.difference(start).inDays;
  _Range(this.start, this.end, this.cut, this.granularity);
}

extension _Reports on _Store {
  _Range range(Json p) {
    final asOf = _day((p['asOfDate'] ?? today) as String);
    final d = _day((p['anchorDate'] ?? _date(asOf)) as String);
    final period = p['period'] ?? (p['startDate'] == null ? 'month' : 'custom');
    late final DateTime start, end;
    var granularity = 'day';
    switch (period) {
      case 'day':
        start = d;
        end = d.add(const Duration(days: 1));
        granularity = 'hour';
      case 'week':
        final first = (p['weekStartsOn'] ?? 1) as int;
        if (first < 1 || first > 7) _invalid('weekStartsOn');
        start = d.subtract(Duration(days: (d.weekday - first) % 7));
        end = start.add(const Duration(days: 7));
      case 'month':
        start = DateTime.utc(d.year, d.month);
        end = DateTime.utc(d.year, d.month + 1);
      case 'year':
        start = DateTime.utc(d.year);
        end = DateTime.utc(d.year + 1);
        granularity = 'month';
      case 'custom':
        start = _day(_req(p, 'startDate'));
        end = _day(_req(p, 'endDateExclusive'));
        if (end.difference(start).inDays > 366) granularity = 'month';
      default:
        _invalid('period');
    }
    if (!end.isAfter(start)) _invalid('endDateExclusive');
    final limit = asOf.add(const Duration(days: 1));
    return _Range(
      start,
      end,
      limit.isBefore(start)
          ? start
          : limit.isBefore(end)
          ? limit
          : end,
      granularity,
    );
  }

  ({
    String whereSql,
    List<Object?> args,
    String catFilter,
    List<Object?> lineArgs,
    String orderBy,
    String query,
    String? currencyFilter,
  }) _buildMatchQuery(Json p, {bool trash = false}) {
    final view = p['view'] ?? 'cash';
    if (view != 'cash' && view != 'consumption') _invalid('view');
    final filter = ['t.deleted=?'];
    final args = <Object?>[trash ? 1 : 0];
    if (p['ledgerId'] != null && p['ledgerId'] != 'all') {
      final lid = _req(p, 'ledgerId');
      if (rows('SELECT 1 FROM ledgers WHERE id=?', [lid]).isEmpty) {
        _invalid('ledgerId');
      }
      filter.add(
        'EXISTS (SELECT 1 FROM transaction_ledgers tl WHERE tl.tx = t.id AND tl.ledger = ?)',
      );
      args.add(lid);
    }
    for (final (key, col, op) in [
      ('startDate', 'business_day', '>='),
      ('endDateExclusive', 'business_day', '<'),
      ('type', 'kind', '='),
      ('originalId', 'parent', '='),
    ]) {
      if (p[key] != null) {
        final v = _req(p, key);
        if (col == 'business_day') _day(v);
        filter.add('t.$col $op ?');
        args.add(v);
      }
    }
    if (p['minAmount'] != null) {
      final minVal = p['minAmount'] is Map
          ? _minor(p['minAmount'], zero: true)
          : _minor({
              'amount': p['minAmount'].toString(),
              'currency': 'CNY',
            }, zero: true);
      filter.add('ABS(t.principal) >= ?');
      args.add(minVal);
    }
    if (p['maxAmount'] != null) {
      final maxVal = p['maxAmount'] is Map
          ? _minor(p['maxAmount'], zero: true)
          : _minor({
              'amount': p['maxAmount'].toString(),
              'currency': 'CNY',
            }, zero: true);
      filter.add('ABS(t.principal) <= ?');
      args.add(maxVal);
    }
    if (p['hasRefund'] == true) {
      filter.add(
        "(t.kind='refund' OR EXISTS(SELECT 1 FROM transactions c WHERE c.parent=t.id AND c.deleted=0))",
      );
    }
    for (final (key, col) in [
      ('accountId', 'a.id'),
      ('walletId', 'a.wallet'),
    ]) {
      if (p[key] != null) {
        final target = _req(p, key);
        if (key == 'walletId') {
          filter.add(
            '(EXISTS(SELECT 1 FROM wallet_entries we JOIN accounts a ON a.id=we.account WHERE we.tx=t.id AND a.wallet=?) OR EXISTS(SELECT 1 FROM wallet_pocket_entries pe WHERE pe.tx=t.id AND pe.wallet=?))',
          );
          args.add(target);
          args.add(target);
        } else {
          filter.add(
            '(EXISTS(SELECT 1 FROM wallet_entries we JOIN accounts a ON a.id=we.account WHERE we.tx=t.id AND $col=?) OR EXISTS(SELECT 1 FROM wallet_pocket_entries pe JOIN accounts a ON a.wallet=pe.wallet WHERE pe.tx=t.id AND $col=?))',
          );
          args.add(target);
          args.add(target);
        }
      }
    }
    if (p['paymentChannelId'] != null) {
      final chId = _req(p, 'paymentChannelId');
      if (chId == 'direct') {
        filter.add(r"json_extract(t.draft,'$.paymentChannelId') IS NULL");
      } else {
        filter.add(r"json_extract(t.draft,'$.paymentChannelId') = ?");
        args.add(chId);
      }
    }
    final category = p['categoryId'];
    final lineArgs = <Object?>[view];
    String catFilter = '';
    if (category != null) {
      catFilter =
          ' AND category IN (WITH RECURSIVE sub(id) AS (SELECT ? UNION SELECT c.id FROM categories c JOIN sub ON c.parent=sub.id) SELECT id FROM sub)';
      lineArgs.add(_req(p, 'categoryId'));
      filter.add('v.tx IS NOT NULL');
    }
    final sort = (p['sort'] ?? 'time_desc') as String;
    final orderBy = switch (sort) {
      'time_desc' => 't.utc_us DESC,t.rowid DESC',
      'time_asc' => 't.utc_us ASC,t.rowid ASC',
      'amount_desc' => 'ABS(t.principal) DESC,t.utc_us DESC',
      'amount_asc' => 'ABS(t.principal) ASC,t.utc_us DESC',
      _ => _invalid('sort'),
    };
    final q = (p['query'] as String? ?? '').trim().toLowerCase();
    final currencyFilter = (p['currency'] as String?)?.trim().toUpperCase();
    return (
      whereSql: filter.join(' AND '),
      args: args,
      catFilter: catFilter,
      lineArgs: lineArgs,
      orderBy: orderBy,
      query: q,
      currencyFilter: currencyFilter,
    );
  }

  // Include zero-impact events in the history, but only matching report lines in category totals.
  List<Json> _matching(Json p, {bool trash = false}) {
    final mq = _buildMatchQuery(p, trash: trash);
    final data = rows(
      '''SELECT t.id,t.kind,t.business_day,t.draft,t.principal,t.fee,t.ledger,
      COALESCE(v.expense,0) expense,COALESCE(v.income,0) income
      FROM transactions t LEFT JOIN (
        SELECT tx,SUM(CASE WHEN kind='expense' THEN amount ELSE 0 END) expense,
        SUM(CASE WHEN kind='income' THEN amount ELSE 0 END) income
        FROM report_items WHERE view=? ${mq.catFilter} GROUP BY tx
      ) v ON v.tx=t.id WHERE ${mq.whereSql} ORDER BY ${mq.orderBy}''',
      [...mq.lineArgs, ...mq.args],
    );
    if (mq.query.isEmpty &&
        (mq.currencyFilter == null || mq.currencyFilter!.isEmpty)) {
      return data;
    }
    final catNames = mq.query.isEmpty
        ? const <String, String>{}
        : {
            for (final c in rows('SELECT id,name FROM categories'))
              c['id'] as String: (c['name'] as String).toLowerCase(),
          };
    return data.where((r) {
      final d = _decode(r['draft']);
      if (mq.currencyFilter != null && mq.currencyFilter!.isNotEmpty) {
        final codes = _txCurrencies(d);
        final hasForeign = codes.any((c) => c != 'CNY');
        if (mq.currencyFilter == 'CNY') {
          if (hasForeign) return false;
        } else if (mq.currencyFilter == 'FOREIGN') {
          if (!hasForeign) return false;
        } else {
          if (!codes.contains(mq.currencyFilter)) return false;
        }
      }
      if (mq.query.isEmpty) return true;
      final catId = d['categoryId'] as String?;
      if (catId != null && (catNames[catId]?.contains(mq.query) ?? false)) {
        return true;
      }
      return [
        d['title'],
        d['note'],
        d['merchant'],
        d['tags'],
      ].whereType<Object>().any(
        (s) => s.toString().toLowerCase().contains(mq.query),
      );
    }).toList();
  }

  Set<String> _txCurrencies(Json d) {
    final codes = <String>{};
    void addCode(dynamic v) {
      if (v is String && v.trim().isNotEmpty) {
        codes.add(v.trim().toUpperCase());
      }
    }

    final orig = d['originalMoney'];
    if (orig is Map) addCode(orig['currency']);
    addCode(d['fromCurrency']);
    addCode(d['toCurrency']);
    addCode(d['settleCurrency']);
    addCode(d['toSettleCurrency']);
    addCode(d['currency']);
    final fee = d['fee'];
    if (fee is Map && fee['money'] is Map) {
      addCode((fee['money'] as Map)['currency']);
    }
    return codes;
  }

  List<Json> _byCurrencyTotals(Iterable<Json> list) {
    final curRows = rows(
      'SELECT code,digits,sort_order FROM currencies ORDER BY sort_order ASC, rowid ASC',
    );
    final digitsMap = <String, int>{
      for (final c in curRows)
        (c['code'] as String).toUpperCase(): (c['digits'] as num).toInt(),
    };
    final orderMap = <String, int>{
      for (var i = 0; i < curRows.length; i++)
        (curRows[i]['code'] as String).toUpperCase(): i,
    };

    final expByCur = <String, BigInt>{};
    final incByCur = <String, BigInt>{};

    void addExp(String cur, int minor) {
      if (minor == 0) return;
      expByCur[cur] = (expByCur[cur] ?? BigInt.zero) + BigInt.from(minor);
    }

    void addInc(String cur, int minor) {
      if (minor == 0) return;
      incByCur[cur] = (incByCur[cur] ?? BigInt.zero) + BigInt.from(minor);
    }

    for (final r in list) {
      final kind = r['kind'] as String;
      if (kind == 'adjustment') continue;
      final viewExp = (r['expense'] as num).toInt();
      final viewInc = (r['income'] as num).toInt();
      if (viewExp == 0 && viewInc == 0) continue;

      final d = r['draft'] is Map
          ? Map<String, dynamic>.from(r['draft'] as Map)
          : _decode(r['draft']);
      final principalCny = (r['principal'] as num? ?? 0).toInt();
      final feeCny = (r['fee'] as num? ?? 0).toInt();

      final orig = d['originalMoney'] is Map
          ? Map<String, dynamic>.from(d['originalMoney'] as Map)
          : null;
      final origCur = (orig?['currency'] as String?)?.toUpperCase();
      final origDigits = origCur == null ? 2 : (digitsMap[origCur] ?? 2);

      final fee = d['fee'] is Map
          ? Map<String, dynamic>.from(d['fee'] as Map)
          : null;
      final feeMoney = fee?['money'] is Map
          ? Map<String, dynamic>.from(fee!['money'] as Map)
          : null;
      final feeCur =
          (feeMoney?['currency'] as String?)?.toUpperCase() ?? 'CNY';
      final feeDigits = digitsMap[feeCur] ?? 2;

      if (kind == 'income') {
        if (orig != null && origCur != null && origCur != 'CNY') {
          addInc(origCur, _minorForCurrency(orig, origDigits, zero: true));
        } else {
          addInc('CNY', viewInc);
        }
      } else if (kind == 'expense' || kind == 'prepaid_purchase') {
        if (orig != null && origCur != null && origCur != 'CNY') {
          addExp(origCur, _minorForCurrency(orig, origDigits, zero: true));
        } else {
          addExp('CNY', viewExp);
        }
      } else if (kind == 'transfer') {
        if (feeMoney != null && feeCur != 'CNY' && feeCny > 0) {
          addExp(feeCur, _minorForCurrency(feeMoney, feeDigits, zero: true));
        } else {
          addExp('CNY', viewExp);
        }
      } else if (kind == 'merchant_topup') {
        if (feeCny > 0 && viewExp == feeCny) {
          if (feeMoney != null && feeCur != 'CNY') {
            addExp(feeCur, _minorForCurrency(feeMoney, feeDigits, zero: true));
          } else {
            addExp('CNY', viewExp);
          }
        } else if (orig != null && origCur != null && origCur != 'CNY') {
          addExp(origCur, _minorForCurrency(orig, origDigits, zero: true));
        } else {
          addExp('CNY', viewExp);
        }
      } else if (kind == 'refund') {
        if (orig != null && origCur != null && origCur != 'CNY') {
          final origMinor = _minorForCurrency(orig, origDigits, zero: true);
          addExp(origCur, -origMinor);
          if (feeCny > 0 && viewExp.abs() > principalCny) {
            addExp('CNY', -(viewExp.abs() - principalCny));
          }
        } else {
          addExp('CNY', viewExp);
        }
      } else {
        addExp('CNY', viewExp);
        addInc('CNY', viewInc);
      }
    }

    final codes = {...expByCur.keys, ...incByCur.keys}.toList()
      ..sort((a, b) => (orderMap[a] ?? 999).compareTo(orderMap[b] ?? 999));

    return [
      for (final code in codes)
        if ((expByCur[code] ?? BigInt.zero) != BigInt.zero ||
            (incByCur[code] ?? BigInt.zero) != BigInt.zero)
          {
            'currency': code,
            'digits': digitsMap[code] ?? 2,
            'expense': _fmtBigDigits(
              expByCur[code] ?? BigInt.zero,
              digitsMap[code] ?? 2,
            ),
            'income': _fmtBigDigits(
              incByCur[code] ?? BigInt.zero,
              digitsMap[code] ?? 2,
            ),
            'net': _fmtBigDigits(
              (incByCur[code] ?? BigInt.zero) - (expByCur[code] ?? BigInt.zero),
              digitsMap[code] ?? 2,
            ),
          },
    ];
  }

  Json _totals(Iterable<Json> list) {
    int expense = 0, income = 0, count = 0;
    final dates = <String>{};
    for (final r in list) {
      if (r['kind'] == 'adjustment') continue;
      count++;
      dates.add(r['business_day'] as String);
      expense += r['expense'] as int;
      income += r['income'] as int;
    }
    return {
      'currency': 'CNY',
      'expense': _fmt(expense),
      'income': _fmt(income),
      'net': _fmt(income - expense),
      'transactionCount': count,
      'recordedDays': dates.length,
      'byCurrency': _byCurrencyTotals(list),
    };
  }

  Json search(Json p, {bool trash = false}) {
    final limit = (p['limit'] ?? 30) as int;
    // Never skip or duplicate records if the history changes between pages.
    final revision = one(
      'SELECT COALESCE(MAX(rowid),0) AS rev FROM operations',
    )['rev'];
    final cursor = p['cursor'] as String?;
    if (cursor != null && !cursor.startsWith('$revision:')) {
      _fail('CURSOR_STALE', '数据有变化，请刷新列表');
    }
    final offset = cursor == null ? 0 : int.tryParse(cursor.split(':').last);
    if (limit < 1 || limit > 100 || offset == null || offset < 0) {
      _invalid('pagination');
    }

    final mq = _buildMatchQuery(p, trash: trash);
    final useSqlFastPath = mq.query.isEmpty &&
        (mq.currencyFilter == null || mq.currencyFilter!.isEmpty);

    if (useSqlFastPath) {
      if (mq.catFilter.isEmpty) {
        // Ultra-fast covering-index path (no full-table GROUP BY subquery!).
        final pageIds = rows(
          'SELECT t.id FROM transactions t WHERE ${mq.whereSql} ORDER BY ${mq.orderBy} LIMIT ? OFFSET ?',
          [...mq.args, limit, offset],
        ).map((r) => r['id'] as String).toList();
        final pageTotals = <String, ({int expense, int income})>{};
        if (pageIds.isNotEmpty) {
          final placeholders = List.filled(pageIds.length, '?').join(',');
          for (final r in rows(
            '''SELECT tx,
            SUM(CASE WHEN kind='expense' THEN amount ELSE 0 END) AS expense,
            SUM(CASE WHEN kind='income' THEN amount ELSE 0 END) AS income
            FROM report_items WHERE view=? AND tx IN ($placeholders) GROUP BY tx''',
            [mq.lineArgs.first, ...pageIds],
          )) {
            pageTotals[r['tx'] as String] = (
              expense: (r['expense'] as num).toInt(),
              income: (r['income'] as num).toInt(),
            );
          }
        }
        final countAgg = one(
          '''SELECT COUNT(*) AS totalCount,
          COALESCE(SUM(CASE WHEN t.kind!='adjustment' THEN 1 ELSE 0 END), 0) AS txCount,
          COUNT(DISTINCT CASE WHEN t.kind!='adjustment' THEN t.business_day END) AS recordedDays
          FROM transactions t WHERE ${mq.whereSql}''',
          mq.args,
        );
        final totalCount = (countAgg['totalCount'] as num).toInt();
        int exp = 0;
        int inc = 0;
        List<Json> byCurrency = const [];
        if (!trash && p['skipSummary'] != true) {
          final impactRows = rows(
            '''SELECT t.kind, t.draft, t.principal, t.fee,
            COALESCE(SUM(CASE WHEN r.kind='expense' THEN r.amount ELSE 0 END), 0) AS expense,
            COALESCE(SUM(CASE WHEN r.kind='income' THEN r.amount ELSE 0 END), 0) AS income
            FROM report_items r JOIN transactions t ON t.id=r.tx
            WHERE r.view=? AND t.kind!='adjustment' AND ${mq.whereSql}
            GROUP BY t.id''',
            [mq.lineArgs.first, ...mq.args],
          );
          for (final ir in impactRows) {
            exp += (ir['expense'] as num).toInt();
            inc += (ir['income'] as num).toInt();
          }
          byCurrency = _byCurrencyTotals(impactRows);
        }
        final details = _batchDetails(pageIds);
        return {
          'items': [
            for (final id in pageIds)
              {
                ...details[id]!,
                'matchedExpense': _fmt(pageTotals[id]?.expense ?? 0),
                'matchedIncome': _fmt(pageTotals[id]?.income ?? 0),
              },
          ],
          'totalCount': totalCount,
          'nextCursor': offset >= totalCount - limit
              ? null
              : '$revision:${offset + limit}',
          if (!trash && p['skipSummary'] != true)
            'summary': {
              'currency': 'CNY',
              'expense': _fmt(exp),
              'income': _fmt(inc),
              'net': _fmt(inc - exp),
              'transactionCount': (countAgg['txCount'] as num).toInt(),
              'recordedDays': (countAgg['recordedDays'] as num).toInt(),
              'byCurrency': byCurrency,
            },
        };
      }

      // Fast SQL path with category filter: compute totals via lightweight SQL aggregate and fetch
      // only the current page's IDs (zero full-table draft JSON transfer!).
      final fromClause = '''FROM transactions t LEFT JOIN (
        SELECT tx,SUM(CASE WHEN kind='expense' THEN amount ELSE 0 END) expense,
        SUM(CASE WHEN kind='income' THEN amount ELSE 0 END) income
        FROM report_items WHERE view=? ${mq.catFilter} GROUP BY tx
      ) v ON v.tx=t.id WHERE ${mq.whereSql}''';
      final agg = one(
        '''SELECT COUNT(*) AS totalCount,
        COALESCE(SUM(CASE WHEN t.kind!='adjustment' THEN 1 ELSE 0 END), 0) AS txCount,
        COUNT(DISTINCT CASE WHEN t.kind!='adjustment' THEN t.business_day END) AS recordedDays,
        COALESCE(SUM(CASE WHEN t.kind!='adjustment' THEN COALESCE(v.expense,0) ELSE 0 END), 0) AS expense,
        COALESCE(SUM(CASE WHEN t.kind!='adjustment' THEN COALESCE(v.income,0) ELSE 0 END), 0) AS income
        $fromClause''',
        [...mq.lineArgs, ...mq.args],
      );
      final totalCount = (agg['totalCount'] as num).toInt();
      final pageRows = rows(
        '''SELECT t.id, COALESCE(v.expense,0) expense, COALESCE(v.income,0) income
        $fromClause ORDER BY ${mq.orderBy} LIMIT ? OFFSET ?''',
        [...mq.lineArgs, ...mq.args, limit, offset],
      );
      final details = _batchDetails([
        for (final r in pageRows) r['id'] as String,
      ]);
      final exp = (agg['expense'] as num).toInt();
      final inc = (agg['income'] as num).toInt();
      final byCurrency = (!trash && p['skipSummary'] != true)
          ? _byCurrencyTotals(
              rows(
                '''SELECT t.kind, t.draft, t.principal, t.fee,
                COALESCE(v.expense,0) AS expense, COALESCE(v.income,0) AS income
                $fromClause AND t.kind!='adjustment' AND (COALESCE(v.expense,0)!=0 OR COALESCE(v.income,0)!=0)''',
                [...mq.lineArgs, ...mq.args],
              ),
            )
          : const <Json>[];
      return {
        'items': [
          for (final r in pageRows)
            {
              ...details[r['id'] as String]!,
              'matchedExpense': _fmt(r['expense'] as int),
              'matchedIncome': _fmt(r['income'] as int),
            },
        ],
        'totalCount': totalCount,
        'nextCursor': offset >= totalCount - limit
            ? null
            : '$revision:${offset + limit}',
        if (!trash)
          'summary': {
            'currency': 'CNY',
            'expense': _fmt(exp),
            'income': _fmt(inc),
            'net': _fmt(inc - exp),
            'transactionCount': (agg['txCount'] as num).toInt(),
            'recordedDays': (agg['recordedDays'] as num).toInt(),
            'byCurrency': byCurrency,
          },
      };
    }

    final list = _matching(p, trash: trash);
    final pageSlice = list.skip(offset).take(limit).toList();
    final details = _batchDetails([
      for (final r in pageSlice) r['id'] as String,
    ]);
    return {
      'items': [
        for (final r in pageSlice)
          {
            ...details[r['id'] as String]!,
            'matchedExpense': _fmt(r['expense'] as int),
            'matchedIncome': _fmt(r['income'] as int),
          },
      ],
      'totalCount': list.length,
      'nextCursor': offset >= list.length - limit
          ? null
          : '$revision:${offset + limit}',
      if (!trash && p['skipSummary'] != true) 'summary': _totals(list),
    };
  }

  Json breakdown(Json p) {
    final r = range(p);
    return search({
      ...p,
      'startDate': _date(r.start),
      'endDateExclusive': _date(r.end),
    });
  }

  Json report(String method, Json p) {
    final range = this.range(p);
    final filters = {
      ...p,
      'startDate': _date(range.start),
      'endDateExclusive': _date(range.end),
    };
    final list = _matching(filters);
    var effectiveCut = range.cut;
    for (final r in list) {
      final nextDay = _day(r['business_day'] as String).add(
        const Duration(days: 1),
      );
      if (nextDay.isAfter(effectiveCut)) {
        effectiveCut = nextDay.isAfter(range.end) ? range.end : nextDay;
      }
    }
    final effectiveDays = effectiveCut.difference(range.start).inDays;
    final view = p['view'] ?? 'cash';
    String avg(String key) {
      final value = list.fold<int>(0, (n, r) => n + (r[key] as int));
      final days = effectiveDays;
      return _fmt(
        days == 0 ? 0 : value.sign * ((value.abs() + days ~/ 2) ~/ days),
      );
    }

    final result = {
      ..._totals(list),
      'view': view,
      'startDate': _date(range.start),
      'endDateExclusive': _date(range.end),
      'asOfDate': p['asOfDate'] ?? today,
      'elapsedDays': effectiveDays,
      'dailyAvgExpense': avg('expense'),
      'dailyAvgIncome': avg('income'),
      'unconvertedCount': 0,
    };
    if (method == 'reports.trend') {
      final hour = range.granularity == 'hour',
          month = range.granularity == 'month';
      final groups = <String, List<Json>>{};
      for (final r in list) {
        final t = hour
            ? _decode(r['draft'])['occurredAt'] as String
            : r['business_day'] as String;
        final key = t.substring(
          0,
          hour
              ? 13
              : month
              ? 7
              : 10,
        );
        (groups[key] ??= []).add(r);
      }
      final points = <Json>[];
      for (
        var d = range.start;
        d.isBefore(effectiveCut);
        d = hour
            ? d.add(const Duration(hours: 1))
            : month
            ? DateTime.utc(d.year, d.month + 1)
            : d.add(const Duration(days: 1))
      ) {
        final key = d.toIso8601String().substring(
          0,
          hour
              ? 13
              : month
              ? 7
              : 10,
        );
        points.add({'date': key, ..._totals(groups[key] ?? [])});
      }
      result['granularity'] = range.granularity;
      result['points'] = points;
    }
    if (method == 'reports.categories') {
      final selected = list.map((r) => r['id']).toSet();
      final sums = <String, int>{};
      final counts = <String, Set<String>>{};
      final cats = rows('SELECT * FROM categories');
      final names = {for (final c in cats) c['id']: c};
      final display = {for (final c in cats) c['id']: _decode(c['meta'])};
      final rollup = p['groupBy'] == 'parent';
      if (![null, 'parent', 'category'].contains(p['groupBy'])) {
        _invalid('groupBy');
      }
      bool matches(String id) {
        String? k = id;
        while (k != null) {
          if (p['categoryId'] == null || p['categoryId'] == k) return true;
          k = names[k]?['parent'] as String?;
        }
        return false;
      }

      for (final line in rows(
        '''SELECT i.* FROM report_items i JOIN transactions t ON t.id=i.tx
       WHERE i.view=? AND t.business_day>=? AND t.business_day<?''',
        [view, _date(range.start), _date(range.end)],
      )) {
        var id = line['category'] as String;
        if (!selected.contains(line['tx']) || !matches(id)) continue;
        if (rollup) {
          while (names[id]!['parent'] != null && id != p['categoryId']) {
            id = names[id]!['parent'] as String;
          }
        }
        sums[id] = (sums[id] ?? 0) + (line['amount'] as int);
        (counts[id] ??= {}).add(line['tx'] as String);
      }
      final keys = sums.keys.toList()
        ..sort((a, b) => sums[b]!.compareTo(sums[a]!));
      // A negative bucket (refund) cannot be represented as a pie slice.
      final totals = <String, int>{};
      final negative = <String>{};
      for (final k in keys) {
        final kind = names[k]!['kind'] as String;
        totals[kind] = (totals[kind] ?? 0) + sums[k]!;
        if (sums[k]! < 0) negative.add(kind);
      }
      int? share(String k) {
        final kind = names[k]!['kind'] as String;
        final total = totals[kind]!;
        if (negative.contains(kind) || total <= 0) return null;
        return ((BigInt.from(sums[k]!) * BigInt.from(10000) +
                    BigInt.from(total ~/ 2)) ~/
                BigInt.from(total))
            .toInt();
      }

      result['items'] = [
        for (final k in keys)
          {
            'categoryId': k,
            'name': names[k]!['name'],
            'icon': display[k]!['icon'],
            'color': display[k]!['color'],
            'archived': names[k]!['archived'] == 1,
            'kind': names[k]!['kind'],
            'amount': _fmt(sums[k]!),
            'shareBps': share(k),
            'transactionCount': counts[k]!.length,
          },
      ];
    }
    return result;
  }

  Json compareReport(Json p) {
    final period = (p['period'] ?? 'month') as String;
    final asOf = _day((p['asOfDate'] ?? today) as String);
    final anchor = _day((p['anchorDate'] ?? _date(asOf)) as String);
    final curr = report('reports.categories', p);

    final Json prevParams = {...p};
    if (period == 'day') {
      final prevAnchor = anchor.subtract(const Duration(days: 1));
      prevParams['anchorDate'] = _date(prevAnchor);
      prevParams['asOfDate'] = _date(prevAnchor);
    } else if (period == 'week') {
      final prevAnchor = anchor.subtract(const Duration(days: 7));
      final first = (p['weekStartsOn'] ?? 1) as int;
      final prevStart = prevAnchor.subtract(
        Duration(days: (prevAnchor.weekday - first) % 7),
      );
      final prevEndIncl = prevStart.add(const Duration(days: 6));
      prevParams['anchorDate'] = _date(prevAnchor);
      prevParams['asOfDate'] = _date(prevEndIncl);
    } else if (period == 'month') {
      final prevStart = DateTime.utc(anchor.year, anchor.month - 1, 1);
      final prevEndIncl = DateTime.utc(anchor.year, anchor.month, 0);
      prevParams['anchorDate'] = _date(prevStart);
      prevParams['asOfDate'] = _date(prevEndIncl);
    } else if (period == 'year') {
      final prevStart = DateTime.utc(anchor.year - 1, 1, 1);
      final prevEndIncl = DateTime.utc(anchor.year - 1, 12, 31);
      prevParams['anchorDate'] = _date(prevStart);
      prevParams['asOfDate'] = _date(prevEndIncl);
    } else {
      final r = range(p);
      final span = r.end.difference(r.start).inDays;
      final prevStart = r.start.subtract(Duration(days: span));
      prevParams['startDate'] = _date(prevStart);
      prevParams['endDateExclusive'] = _date(r.start);
      prevParams['asOfDate'] = _date(r.start.subtract(const Duration(days: 1)));
    }
    final prev = report('reports.categories', prevParams);

    int cents(String s) =>
        _minor({'amount': s, 'currency': 'CNY'}, signed: true, zero: true);
    int? changeBps(int c, int pr) {
      if (pr == 0) return null;
      return ((BigInt.from(c - pr) * BigInt.from(10000)) ~/
              BigInt.from(pr.abs()))
          .toInt();
    }

    final cExp = cents(curr['expense'] as String);
    final pExp = cents(prev['expense'] as String);
    final cInc = cents(curr['income'] as String);
    final pInc = cents(prev['income'] as String);

    final prevCatMap = <String, int>{
      for (final it in (prev['items'] as List))
        it['categoryId'] as String: cents(it['amount'] as String),
    };
    final mergedCats = <Json>[
      for (final it in (curr['items'] as List))
        () {
          final cid = it['categoryId'] as String;
          final ca = cents(it['amount'] as String);
          final pa = prevCatMap[cid] ?? 0;
          return {
            ...(it as Json),
            'previousAmount': _fmt(pa),
            'deltaAmount': _fmt(ca - pa),
            'changeBps': changeBps(ca, pa),
          };
        }(),
    ];

    return {
      'current': curr,
      'previous': prev,
      'expenseDelta': _fmt(cExp - pExp),
      'incomeDelta': _fmt(cInc - pInc),
      'netDelta': _fmt((cInc - cExp) - (pInc - pExp)),
      'expenseChangeBps': changeBps(cExp, pExp),
      'incomeChangeBps': changeBps(cInc, pInc),
      'categories': mergedCats,
    };
  }

  Json dashboard(Json p) {
    final today = (p['asOfDate'] ?? this.today) as String;
    final ledgerId = p['ledgerId'];
    final opts = {
      'view': p['view'] ?? 'cash',
      'asOfDate': today,
      'anchorDate': today,
      'weekStartsOn': p['weekStartsOn'] ?? 1,
      if (ledgerId != null && ledgerId != 'all') 'ledgerId': ledgerId,
    };
    final history = search({
      'view': opts['view'],
      if (ledgerId != null && ledgerId != 'all') 'ledgerId': ledgerId,
      'limit': 5,
    });
    return {
      for (final period in ['day', 'week', 'month', 'year'])
        period: report('reports.summary', {...opts, 'period': period}),
      'allTime': history['summary'],
      'recent': history['items'],
      'wallets': walletList({}),
      'pending': pendingList('pending.summary', {
        if (ledgerId != null && ledgerId != 'all') 'ledgerId': ledgerId,
      }),
      'upcoming': calendar({...opts, 'openOnly': true}),
    };
  }
}
