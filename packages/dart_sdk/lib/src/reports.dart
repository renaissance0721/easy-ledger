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

  // Include zero-impact events in the history, but only matching report lines in category totals.
  List<Json> _matching(Json p, {bool trash = false}) {
    final view = p['view'] ?? 'cash';
    if (view != 'cash' && view != 'consumption') _invalid('view');
    if (p['ledgerId'] != null && p['ledgerId'] != 'ledger_daily') {
      _invalid('ledgerId');
    }
    final filter = ['t.deleted=?'];
    final args = <Object?>[trash ? 1 : 0];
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
    for (final (key, col) in [
      ('accountId', 'a.id'),
      ('walletId', 'a.wallet'),
    ]) {
      if (p[key] != null) {
        filter.add(
          'EXISTS(SELECT 1 FROM wallet_entries we JOIN accounts a ON a.id=we.account WHERE we.tx=t.id AND $col=?)',
        );
        args.add(_req(p, key));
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
    final q = (p['query'] as String? ?? '').trim().toLowerCase();
    final data = rows(
      '''SELECT t.id,t.kind,t.business_day,t.draft,t.principal,t.fee,
      COALESCE(v.expense,0) expense,COALESCE(v.income,0) income
      FROM transactions t LEFT JOIN (
        SELECT tx,SUM(CASE WHEN kind='expense' THEN amount ELSE 0 END) expense,
        SUM(CASE WHEN kind='income' THEN amount ELSE 0 END) income
        FROM report_items WHERE view=? $catFilter GROUP BY tx
      ) v ON v.tx=t.id WHERE ${filter.join(' AND ')} ORDER BY t.utc_us DESC,t.rowid DESC''',
      [...lineArgs, ...args],
    );
    if (q.isEmpty) return data;
    return data.where((r) {
      final d = _decode(r['draft']);
      return [
        d['title'],
        d['note'],
        d['merchant'],
        d['tags'],
      ].whereType<Object>().any((s) => s.toString().toLowerCase().contains(q));
    }).toList();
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
    final list = _matching(p, trash: trash);
    return {
      'items': [
        for (final r in list.skip(offset).take(limit))
          {
            ...detail(r['id'] as String),
            'matchedExpense': _fmt(r['expense'] as int),
            'matchedIncome': _fmt(r['income'] as int),
          },
      ],
      'totalCount': list.length,
      'nextCursor': offset >= list.length - limit
          ? null
          : '$revision:${offset + limit}',
      if (!trash) 'summary': _totals(list),
    };
  }

  Json breakdown(Json p) {
    final r = range(p);
    return search({
      ...p,
      'startDate': _date(r.start),
      'endDateExclusive': _date(r.cut),
    });
  }

  Json report(String method, Json p) {
    final range = this.range(p);
    final filters = {
      ...p,
      'startDate': _date(range.start),
      'endDateExclusive': _date(range.cut),
    };
    final list = _matching(filters);
    final view = p['view'] ?? 'cash';
    String avg(String key) {
      final value = list.fold<int>(0, (n, r) => n + (r[key] as int));
      final days = range.days;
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
      'elapsedDays': range.days,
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
        d.isBefore(range.cut);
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
        [view, _date(range.start), _date(range.cut)],
      )) {
        final id = line['category'] as String;
        if (!selected.contains(line['tx']) || !matches(id)) continue;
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

  Json dashboard(Json p) {
    final today = (p['asOfDate'] ?? this.today) as String;
    final opts = {
      'view': p['view'] ?? 'cash',
      'asOfDate': today,
      'anchorDate': today,
      'weekStartsOn': p['weekStartsOn'] ?? 1,
    };
    final history = search({
      'view': opts['view'],
      'endDateExclusive': _date(_day(today).add(const Duration(days: 1))),
      'limit': 5,
    });
    return {
      for (final period in ['day', 'week', 'month', 'year'])
        period: report('reports.summary', {...opts, 'period': period}),
      'allTime': history['summary'],
      'recent': history['items'],
      'wallets': walletList({}),
      'upcoming': [],
    };
  }
}
