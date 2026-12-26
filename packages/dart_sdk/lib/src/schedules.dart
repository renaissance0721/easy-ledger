part of '../easy_ledger.dart';

const _modes = {'auto_post', 'pending_confirmation', 'remind_only'};
const _closed = {'posted', 'matched', 'skipped'};
const _ruleFields = {
  'frequency',
  'interval',
  'weekdays',
  'dayOfMonth',
  'month',
  'endDate',
  'count',
  'shortMonth',
  'time',
  'offset',
  'rateStrategy',
};
String _after(String day, int days) =>
    _date(_day(day).add(Duration(days: days)));
int _bounded(Json p, String key, int defaultValue, int max, {int min = 1}) {
  final value = p[key] ?? defaultValue;
  if (value is! int || value < min || value > max) _invalid(key);
  return value;
}

Json _normalizeRule(Json p, String start) {
  final d = _day(start);
  final freq = p['frequency'] ?? 'monthly';
  if (![
    'daily',
    'weekdays',
    'weekly',
    'interval_days',
    'interval_weeks',
    'monthly',
    'yearly',
  ].contains(freq)) {
    _invalid('frequency');
  }
  final days = List<int>.from((p['weekdays'] ?? [d.weekday]) as List);
  if (days.isEmpty || days.any((n) => n < 1 || n > 7)) _invalid('weekdays');
  final short = p['shortMonth'] ?? 'last_day';
  if (!['skip', 'last_day'].contains(short)) _invalid('shortMonth');
  final end = p['endDate'] as String?;
  if (end != null && _day(end).isBefore(d)) _invalid('endDate');
  final time = p['time'] ?? '09:00';
  final offset = p['offset'] ?? '+08:00';
  _timestamp('${start}T$time:00$offset');
  final strategy = p['rateStrategy'] ?? 'cached';
  if (!['cached', 'fixed'].contains(strategy)) _invalid('rateStrategy');
  return {
    'frequency': freq,
    'interval': _bounded(p, 'interval', 1, 3650),
    'weekdays': days.toSet().toList()..sort(),
    'shortMonth': short,
    'dayOfMonth': p['dayOfMonth'] == 'last_day'
        ? 'last_day'
        : _bounded(p, 'dayOfMonth', d.day, 31),
    'month': _bounded(p, 'month', d.month, 12),
    'endDate': ?end,
    if (p['count'] != null) 'count': _bounded(p, 'count', 1, 100000),
    'time': time,
    'offset': offset,
    'rateStrategy': strategy,
  };
}

// UTC is only a coordinate system for calendar arithmetic. The stored wall
// clock and explicit offset are applied when producing an actual transaction.
Iterable<String> _dates(Json s, String until) sync* {
  final start = _day(s['startDate'] as String);
  final r = _obj(s['rule']);
  final limit = _day(until);
  final interval = r['interval'] as int;
  final freq = r['frequency'];
  final end = r['endDate'] as String?;
  int n = 0;
  Iterable<DateTime> candidates() sync* {
    if (freq == 'monthly' || freq == 'yearly') {
      final step = freq == 'yearly' ? 12 * interval : interval;
      for (
        int month = freq == 'yearly' ? r['month'] as int : start.month;
        ;
        month += step
      ) {
        final first = DateTime.utc(start.year, month);
        if (!first.isBefore(limit)) return;
        final last = DateTime.utc(start.year, month + 1, 0).day;
        final day = r['dayOfMonth'] == 'last_day'
            ? last
            : r['dayOfMonth'] as int;
        if (day > last && r['shortMonth'] == 'skip') continue;
        yield DateTime.utc(first.year, first.month, min(day, last));
      }
    } else if (freq == 'weekly' ||
        freq == 'weekdays' ||
        freq == 'interval_weeks') {
      final days = freq == 'weekdays'
          ? [1, 2, 3, 4, 5]
          : List<int>.from(r['weekdays'] as List);
      for (
        var monday = start.subtract(Duration(days: start.weekday - 1));
        monday.isBefore(limit);
        monday = monday.add(Duration(days: 7 * interval))
      ) {
        for (final day in days) {
          yield monday.add(Duration(days: day - 1));
        }
      }
    } else {
      for (
        var day = start;
        day.isBefore(limit);
        day = day.add(Duration(days: interval))
      ) {
        yield day;
      }
    }
  }

  for (final date in candidates()) {
    if (date.isBefore(start)) continue;
    final value = _date(date);
    if (!date.isBefore(limit) ||
        end != null && value.compareTo(end) > 0 ||
        r['count'] != null && n >= (r['count'] as int)) {
      return;
    }
    n++;
    if (n > 100000) _invalid('startDate', '计划跨度过大');
    if (value.compareTo((s['effectiveFrom'] ?? s['startDate']) as String) >=
        0) {
      yield value;
    }
  }
}

extension _Scheduling on _Store {
  Json _schedule(Json row) {
    final rule = _decode(row['rule']);
    return {
      'id': row['id'],
      'name': row['name'],
      'version': row['version'],
      'startDate': row['start_date'],
      'mode': row['mode'],
      'status': row['state'],
      'draft': _decode(row['draft']),
      'ledgerId': row['ledger'],
      'effectiveFrom': rule.remove('effectiveFrom') ?? row['start_date'],
      'rule': rule,
      if (row['paused_at'] != null) 'pausedAt': row['paused_at'],
      if (row['subscriptionId'] != null)
        'subscriptionId': row['subscriptionId'],
    };
  }

  static const _query =
      'SELECT s.*,u.id AS subscriptionId FROM schedules s LEFT JOIN subscriptions u ON s.id=u.schedule_id';
  Json _bySchedule(String id) => _schedule(one('$_query WHERE s.id=?', [id]));
  List<Json> _rules(Json p) => rows('$_query ORDER BY s.rowid')
      .map(_schedule)
      .where(
        (s) =>
            (p['ledgerId'] == null ||
                p['ledgerId'] == 'all' ||
                s['ledgerId'] == p['ledgerId']) &&
            (p['scheduleId'] == null || s['id'] == p['scheduleId']),
      )
      .toList();

  bool _draftIsZero(Json d) {
    String? amt;
    final raw = d[d['type'] == 'income' ? 'received' : 'paid'];
    if (raw is Map && raw['amount'] is String) {
      amt = raw['amount'] as String;
    } else if (d['originalMoney'] is Map &&
        (d['originalMoney'] as Map)['amount'] is String) {
      amt = (d['originalMoney'] as Map)['amount'] as String;
    }
    if (amt == null) return false;
    final t = amt.trim();
    return RegExp(r'^\d{1,12}(?:\.\d{1,8})?$').hasMatch(t) &&
        _units(t) == BigInt.zero;
  }

  Json _draftForSchedule(Json d, Json rule, {bool allowZero = false}) {
    if (![
      'income',
      'expense',
      'prepaid_purchase',
      'merchant_topup',
      'transfer',
    ].contains(d['type'])) {
      _invalid('type');
    }
    final input = <String, dynamic>{
      for (final k in _fields)
        if (d[k] != null && k != 'occurredAt') k: d[k],
    };
    input['ledgerId'] ??= 'ledger_daily';
    final zeroDraft = allowZero && _draftIsZero(input);
    if (!zeroDraft &&
        input['originalMoney'] != null &&
        rule['rateStrategy'] == 'fixed' &&
        input['rate'] == null &&
        input['paid'] == null &&
        input['received'] == null) {
      _invalid('rate');
    }
    // Zero-priced subscription drafts (free plans) are validated structurally
    // without calling the positive-amount transaction planner.
    final check = Json.of(input);
    if (zeroDraft) {
      final type = check['type'];
      if (!['expense', 'prepaid_purchase'].contains(type)) _invalid('type');
      final cat = _req(check, 'categoryId');
      _categoryCheck(cat, 'expense');
      final ledger = (check['ledgerId'] ?? 'ledger_daily').toString();
      _ledgerCheck(ledger);
      check['ledgerId'] = ledger;
      final from = check['fromAccountId']?.toString().trim();
      if (from != null && from.isNotEmpty) {
        final acct = _account(from, today);
        check['fromAccountId'] = from;
        check['type'] = acct['prepaid'] == 1 ? 'prepaid_purchase' : 'expense';
      } else {
        check.remove('fromAccountId');
        check['type'] = 'expense';
      }
      if (check['originalMoney'] != null) {
        check['originalMoney'] = _original(check['originalMoney'], zero: true);
      }
      check['paid'] = {'amount': '0.00', 'currency': 'CNY'};
      check.remove('rate');
      check.remove('fx');
      return check;
    }
    // Validate account roles and fees without posting a future or unpriced draft.
    if (check['originalMoney'] != null) {
      _original(check['originalMoney']);
      if (check['rate'] != null) _rate(_req(check, 'rate'));
      check[check['type'] == 'income' ? 'received' : 'paid'] ??= _money(1);
    }
    final planned = plan({...check, 'occurredAt': '${today}T00:00:00Z'});
    for (final k in [
      'type',
      'fromAccountId',
      'toAccountId',
      'categoryId',
      'fee',
    ]) {
      if (planned.draft[k] != null) input[k] = planned.draft[k];
    }
    return input;
  }

  Json _saveSchedule(Json p, {bool managed = false, bool zeroPrice = false}) {
    final old = p['id'] == null ? null : _bySchedule(_req(p, 'id'));
    if (old != null) {
      _checkVersion(p, old['version'] as int);
      if (!managed && old['subscriptionId'] != null) {
        _fail('SUBSCRIPTION_MANAGED', '请在订阅页修改该规则');
      }
    }
    final data = {...?old, ...p};
    final id = old?['id'] as String? ?? _id('sch');
    final start = _req(data, 'startDate');
    final priorRule = _optionalMap(old?['rule']) ?? <String, dynamic>{};
    if (old != null && old['startDate'] != start) {
      final anchor = _day(old['startDate'] as String);
      if (priorRule['dayOfMonth'] == anchor.day) priorRule.remove('dayOfMonth');
      if (priorRule['month'] == anchor.month) priorRule.remove('month');
      if (jsonEncode(priorRule['weekdays']) == '[${anchor.weekday}]') {
        priorRule.remove('weekdays');
      }
    }
    final rule = _normalizeRule({
      ...priorRule,
      ...?_optionalMap(p['rule']),
      for (final k in _ruleFields)
        if (p.containsKey(k)) k: p[k],
    }, start);
    final mode = data['mode'] ?? 'pending_confirmation';
    if (!_modes.contains(mode)) _invalid('mode');
    final d = _draftForSchedule(
      _obj(data['draft']),
      rule,
      allowZero: zeroPrice,
    );
    if (old != null) {
      final effective = p['effectiveFrom'] == null
          ? today
          : _req(p, 'effectiveFrom');
      _day(effective);
      if (effective.compareTo(today) < 0) _invalid('effectiveFrom');
      db.execute(
        "DELETE FROM schedule_occurrences WHERE schedule_id=? AND scheduled_date>=? AND state='scheduled'",
        [id, effective],
      );
      // Freeze outstanding old terms before changing future dates or prices.
      if (old['status'] == 'active') {
        for (final item in _periods(old, effective, today)) {
          if (item['virtual'] == true) {
            final future =
                (item['scheduledDate'] as String).compareTo(today) >= 0;
            _put(
              item,
              future ? 'scheduled' : 'pending',
              reason: 'PREVIOUS_RULE',
            );
          }
        }
      }
      rule['effectiveFrom'] = effective;
    }
    db.execute(
      '''INSERT INTO schedules(id,name,start_date,rule,draft,mode,state,version,ledger,category,source,destination,currency)
      VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET
      name=excluded.name,start_date=excluded.start_date,rule=excluded.rule,draft=excluded.draft,mode=excluded.mode,
      state=excluded.state,version=excluded.version,ledger=excluded.ledger,category=excluded.category,
      source=excluded.source,destination=excluded.destination,currency=excluded.currency''',
      [
        id,
        _req(data, 'name'),
        start,
        jsonEncode(rule),
        jsonEncode(d),
        mode,
        old?['status'] ?? 'active',
        (old?['version'] ?? 0) + 1,
        d['ledgerId'],
        d['categoryId'],
        d['fromAccountId'],
        d['toAccountId'],
        d['originalMoney']?['currency'],
      ],
    );
    return _bySchedule(id);
  }

  Json _setState(Json s, String state, String day, {bool managed = false}) {
    if (s['subscriptionId'] != null && !managed) {
      _fail('SUBSCRIPTION_MANAGED', '请通过订阅页操作');
    }
    _day(day);
    if (s['status'] == state ||
        ['archived', 'ended'].contains(s['status']) && state != 'archived') {
      _fail('NOT_EDITABLE', '计划状态不允许此操作');
    }
    if (s['status'] == 'paused' && state == 'active') {
      for (final item in _periods(s, day, day, generate: true)) {
        if ((item['virtual'] == true || item['status'] == 'due') &&
            (item['scheduledDate'] as String).compareTo(
                  s['pausedAt'] as String,
                ) >=
                0) {
          _put(item, 'skipped', reason: 'PAUSED');
        }
      }
    }
    db.execute(
      'UPDATE schedules SET state=?,paused_at=?,version=version+1 WHERE id=?',
      [state, state == 'paused' ? day : null, s['id']],
    );
    return _bySchedule(s['id'] as String);
  }

  List<Json> _periods(Json s, String until, String asOf, {bool? generate}) {
    final id = s['id'] as String;
    final saved = rows(
      'SELECT * FROM schedule_occurrences WHERE schedule_id=? AND scheduled_date<?',
      [id, until],
    );
    final periods = <String, Json>{};
    Json make(String date, Json? row) {
      final terms = row == null ? <String, dynamic>{} : _decode(row['terms']);
      final status =
          (row == null || row['state'] == 'scheduled'
                  ? (date.compareTo(asOf) > 0 ? 'upcoming' : 'due')
                  : row['state'])
              as String;
      return {
        'occurrenceId': '$id@$date',
        'scheduleId': id,
        'name': s['name'],
        'scheduledDate': date,
        if (s['subscriptionId'] != null) 'subscriptionId': s['subscriptionId'],
        'mode': terms['mode'] ?? s['mode'],
        'time': terms['time'] ?? s['rule']['time'],
        'offset': terms['offset'] ?? s['rule']['offset'],
        'status': status,
        'version': row?['version'] ?? s['version'],
        'virtual': row == null,
        'isOverdue': !_closed.contains(status) && date.compareTo(asOf) < 0,
        'draft': row == null ? s['draft'] : _decode(row['draft']),
        if (row?['reason'] != null) 'reason': row!['reason'],
        if (row?['tx'] != null) 'transactionId': row!['tx'],
      };
    }

    for (final row in saved) {
      final day = row['scheduled_date'] as String;
      periods[day] = make(day, row);
    }
    if (generate ?? s['status'] == 'active') {
      for (final day in _dates(s, until)) {
        periods.putIfAbsent(day, () => make(day, null));
      }
    }
    return periods.values.toList()..sort(_byDay);
  }

  List<Json> calendar(Json p) {
    final asOf = (p['asOfDate'] ?? today) as String;
    _day(asOf);
    final until = (p['endDateExclusive'] ?? _after(asOf, 31)) as String;
    _day(until);
    final start = p['startDate'] as String?;
    if (start != null && !_day(start).isBefore(_day(until))) {
      _invalid('startDate');
    }
    final list = <Json>[];
    for (final s in _rules({...p, 'ledgerId': null})) {
      if (p['openOnly'] == true && s['status'] != 'active') continue;
      for (final item in _periods(s, until, asOf)) {
        if (p['ledgerId'] != null &&
            p['ledgerId'] != 'all' &&
            item['draft']['ledgerId'] != p['ledgerId']) {
          continue;
        }
        if (start != null &&
            (item['scheduledDate'] as String).compareTo(start) < 0) {
          continue;
        }
        if (p['openOnly'] == true && _closed.contains(item['status'])) continue;
        if (p['overdueOnly'] == true && item['isOverdue'] != true) continue;
        if (p['status'] != null && item['status'] != p['status']) continue;
        list.add(item);
      }
    }
    return list..sort(_byDay);
  }

  Json _put(
    Json item,
    String state, {
    String? txId,
    String? reason,
    Json? draft,
  }) {
    final version = (item['version'] as int) + 1;
    db.execute(
      '''INSERT INTO schedule_occurrences(id,schedule_id,scheduled_date,state,draft,reason,version,tx,terms)
      VALUES(?,?,?,?,?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET state=excluded.state,draft=excluded.draft,
      reason=excluded.reason,version=excluded.version,tx=excluded.tx''',
      [
        item['occurrenceId'],
        item['scheduleId'],
        item['scheduledDate'],
        state,
        jsonEncode(draft ?? item['draft']),
        reason,
        version,
        txId,
        jsonEncode({
          for (final k in ['mode', 'time', 'offset']) k: item[k],
        }),
      ],
    );
    return {
      ...item,
      'status': state,
      'virtual': false,
      'version': version,
      'draft': draft ?? item['draft'],
      'isOverdue': !_closed.contains(state) && item['isOverdue'] == true,
      'reason': reason,
      'transactionId': txId,
    };
  }

  Json _execute(Json item, Json p) {
    final d = {..._obj(item['draft']), ...?_optionalMap(p['overrides'])};
    final date = (p['date'] ?? item['scheduledDate']) as String;
    d['occurredAt'] =
        p['occurredAt'] ?? '${date}T${item['time']}:00${item['offset']}';
    for (final k in ['paid', 'received', 'rate', 'originalMoney', 'note']) {
      if (p.containsKey(k)) d[k] = p[k];
    }
    final rawNote = d['note'];
    final existingNote = rawNote is String ? rawNote.trim() : '';
    final scheduleName = (item['name'] as String?)?.trim() ?? '';
    if (existingNote.isEmpty && scheduleName.isNotEmpty) {
      d['note'] = scheduleName;
    }
    if (d['type'] != item['draft']['type'] ||
        d['ledgerId'] != item['draft']['ledgerId']) {
      _invalid('overrides');
    }
    final planned = plan(d);
    final id = _save(null, planned);
    return _put(item, 'posted', txId: id, draft: planned.draft);
  }

  Json _handleOccurrence(String m, Json p) {
    final key = _req(p, 'occurrenceId');
    final parts = key.split('@');
    if (parts.length != 2) _invalid('occurrenceId');
    final s = _bySchedule(parts.first);
    final date = parts.last;
    final item = _periods(
      s,
      _after(date, 1),
      today,
    ).where((i) => i['occurrenceId'] == key).firstOrNull;
    if (item == null) _fail('NOT_FOUND', '无此计划期');
    if (['posted', 'matched'].contains(item['status'])) {
      _fail('OCCURRENCE_ALREADY_POSTED', '本期已经入账', {
        'transactionId': item['transactionId'],
      });
    }
    _checkVersion(p, item['version'] as int);
    if (s['status'] != 'active' || item['status'] == 'skipped') {
      _fail('NOT_EDITABLE', '本期不可操作');
    }
    final beforeRow = rows('SELECT * FROM schedule_occurrences WHERE id=?', [
      key,
    ]).firstOrNull;
    final Json res;
    if (m == 'schedules.skip') {
      res = _put(item, 'skipped');
    } else if (m == 'schedules.execute') {
      res = _execute(item, p);
    } else {
      final t = tx(_req(p, 'transactionId'));
      final d = _decode(t['draft']);
      final requested = _obj(item['draft']);
      if (t['deleted'] == 1 ||
          t['ledger'] != requested['ledgerId'] ||
          t['kind'] != requested['type'] ||
          d['fromAccountId'] != requested['fromAccountId'] ||
          d['toAccountId'] != requested['toAccountId'] ||
          rows('SELECT 1 FROM schedule_occurrences WHERE tx=?', [
            t['id'],
          ]).isNotEmpty) {
        _fail('TRANSACTION_MISMATCH', '交易类型、账户、账本或关联状态不匹配');
      }
      if (p['transactionVersion'] != null) {
        _checkVersion({
          'expectedVersion': p['transactionVersion'],
        }, t['version'] as int);
      }
      res = _put(item, 'matched', txId: t['id'] as String, draft: d);
    }
    previous = {
      'kind': 'occurrenceOp',
      'occurrenceId': key,
      'beforeRow': beforeRow,
      'afterVersion': res['version'],
      'createdTxId': m == 'schedules.execute' ? res['transactionId'] : null,
      'createdTxVersion': m == 'schedules.execute' ? 1 : null,
    };
    return {...res, 'undoOperationId': p['operationId']};
  }

  Json _syncDue(Json p) {
    final asOf = (p['asOfDate'] ?? today) as String;
    if (_day(asOf).isAfter(_day(today))) _invalid('asOfDate');
    final posted = <Json>[], pending = <Json>[];
    var wrote = false;
    for (final i in calendar({
      'asOfDate': asOf,
      'endDateExclusive': _after(asOf, 1),
      'openOnly': true,
      'ledgerId': p['ledgerId'],
      'scheduleId': p['scheduleId'],
    })) {
      if (i['status'] != 'due') {
        pending.add(i);
        continue;
      }
      if (i['mode'] != 'auto_post') {
        pending.add(
          _put(i, i['mode'] == 'remind_only' ? 'reminder' : 'pending'),
        );
        wrote = true;
        continue;
      }
      db.execute('SAVEPOINT post_due');
      try {
        posted.add(_execute(i, {}));
        wrote = true;
      } on LedgerException catch (e) {
        db.execute('ROLLBACK TO post_due');
        pending.add(_put(i, 'pending', reason: e.code));
        wrote = true;
      } finally {
        db.execute('RELEASE post_due');
      }
    }
    _schedulesSyncDueChanged = wrote;
    return {
      'posted': posted,
      'pending': pending,
      'overdue': pending.where((i) => i['isOverdue'] == true).toList(),
      'postedCount': posted.length,
    };
  }

  Json scheduling(String m, Json p) {
    if (m == 'schedules.save') return _saveSchedule(p);
    if (m == 'schedules.syncDue') return _syncDue(p);
    if (m == 'schedules.list' || m == 'schedules.occurrences') {
      final items = m == 'schedules.list'
          ? _rules(p)
                .where((s) => p['status'] == null || s['status'] == p['status'])
                .toList()
          : calendar(p);
      return {'items': items, 'totalCount': items.length};
    }
    if (m.endsWith('.execute') ||
        m.endsWith('.skip') ||
        m.endsWith('.matchTransaction')) {
      return _handleOccurrence(m, p);
    }
    final s = _bySchedule(_req(p, 'id'));
    if (m == 'schedules.detail') return s;
    _checkVersion(p, s['version'] as int);
    return _setState(
      s,
      {
        'schedules.pause': 'paused',
        'schedules.resume': 'active',
        'schedules.end': 'ended',
        'schedules.archive': 'archived',
      }[m]!,
      today,
    );
  }
}

Json? _optionalMap(dynamic value) => value == null ? null : _obj(value);
int _byDay(Json a, Json b) =>
    (a['scheduledDate'] as String).compareTo(b['scheduledDate'] as String);
