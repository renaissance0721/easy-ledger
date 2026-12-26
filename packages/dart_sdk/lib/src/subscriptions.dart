part of '../easy_ledger.dart';

class _SubCsvPreview {
  final DateTime expires = DateTime.now().add(const Duration(minutes: 30));
  final List<Json> rows;
  _SubCsvPreview(this.rows);
}

class _RunwayBucket {
  final String key;
  final String currency;
  final int digits;
  final String symbol;
  final int balanceMinor;
  int remainingMinor;
  _RunwayBucket({
    required this.key,
    required this.currency,
    required this.digits,
    required this.symbol,
    required this.balanceMinor,
  }) : remainingMinor = balanceMinor;
}

class _RunwayCharge {
  final String date;
  final String bucketKey;
  final int costMinor;
  const _RunwayCharge(this.date, this.bucketKey, this.costMinor);
}

const Map<String, ({String name, String symbol, int digits})>
_subCurrencyPresets = {
  'USD': (name: '美元', symbol: '\$', digits: 2),
  'EUR': (name: '欧元', symbol: '€', digits: 2),
  'JPY': (name: '日元', symbol: '¥', digits: 0),
  'HKD': (name: '港币', symbol: 'HK\$', digits: 2),
  'GBP': (name: '英镑', symbol: '£', digits: 2),
  'CAD': (name: '加元', symbol: 'C\$', digits: 2),
  'AUD': (name: '澳元', symbol: 'A\$', digits: 2),
  'SGD': (name: '新加坡元', symbol: 'S\$', digits: 2),
  'KRW': (name: '韩元', symbol: '₩', digits: 0),
  'CHF': (name: '瑞士法郎', symbol: 'CHF', digits: 2),
  'NZD': (name: '新西兰元', symbol: 'NZ\$', digits: 2),
  'THB': (name: '泰铢', symbol: '฿', digits: 2),
  'MYR': (name: '马来西亚林吉特', symbol: 'RM', digits: 2),
  'TWD': (name: '新台币', symbol: 'NT\$', digits: 0),
  'MOP': (name: '澳门元', symbol: 'MOP\$', digits: 2),
  'PHP': (name: '菲律宾比索', symbol: '₱', digits: 2),
  'IDR': (name: '印尼盾', symbol: 'Rp', digits: 0),
  'VND': (name: '越南盾', symbol: '₫', digits: 0),
  'INR': (name: '印度卢比', symbol: '₹', digits: 2),
  'SEK': (name: '瑞典克朗', symbol: 'kr', digits: 2),
  'NOK': (name: '挪威克朗', symbol: 'kr', digits: 2),
  'DKK': (name: '丹麦克朗', symbol: 'kr', digits: 2),
  'PLN': (name: '波兰兹罗提', symbol: 'zł', digits: 2),
  'CZK': (name: '捷克克朗', symbol: 'Kč', digits: 2),
  'HUF': (name: '匈牙利福林', symbol: 'Ft', digits: 0),
  'RON': (name: '罗马尼亚列伊', symbol: 'lei', digits: 2),
  'BGN': (name: '保加利亚列弗', symbol: 'лв', digits: 2),
  'ISK': (name: '冰岛克朗', symbol: 'kr', digits: 0),
  'TRY': (name: '土耳其里拉', symbol: '₺', digits: 2),
  'RUB': (name: '俄罗斯卢布', symbol: '₽', digits: 2),
  'UAH': (name: '乌克兰格里夫纳', symbol: '₴', digits: 2),
  'MXN': (name: '墨西哥比索', symbol: 'MX\$', digits: 2),
  'BRL': (name: '巴西雷亚尔', symbol: 'R\$', digits: 2),
  'ARS': (name: '阿根廷比索', symbol: 'AR\$', digits: 2),
  'CLP': (name: '智利比索', symbol: 'CL\$', digits: 0),
  'COP': (name: '哥伦比亚比索', symbol: 'CO\$', digits: 0),
  'PEN': (name: '秘鲁索尔', symbol: 'S/', digits: 2),
  'AED': (name: '阿联酋迪拉姆', symbol: 'AED', digits: 2),
  'SAR': (name: '沙特里亚尔', symbol: 'SAR', digits: 2),
  'ILS': (name: '以色列新谢克尔', symbol: '₪', digits: 2),
  'ZAR': (name: '南非兰特', symbol: 'R', digits: 2),
  'EGP': (name: '埃及镑', symbol: 'E£', digits: 2),
  'QAR': (name: '卡塔尔里亚尔', symbol: 'QR', digits: 2),
  'KWD': (name: '科威特第纳尔', symbol: 'KD', digits: 3),
  'BHD': (name: '巴林第纳尔', symbol: 'BD', digits: 3),
  'PKR': (name: '巴基斯坦卢比', symbol: '₨', digits: 2),
  'BDT': (name: '孟加拉塔卡', symbol: '৳', digits: 2),
  'LKR': (name: '斯里兰卡卢比', symbol: 'Rs', digits: 2),
  'KZT': (name: '哈萨克斯坦坚戈', symbol: '₸', digits: 2),
  'MMK': (name: '缅甸元', symbol: 'K', digits: 0),
  'KHR': (name: '柬埔寨瑞尔', symbol: '៛', digits: 0),
  'LAK': (name: '老挝基普', symbol: '₭', digits: 0),
  'MNT': (name: '蒙古图格里克', symbol: '₮', digits: 0),
  'PYG': (name: '巴拉圭瓜拉尼', symbol: '₲', digits: 0),
  'MGA': (name: '马达加斯加阿里亚里', symbol: 'Ar', digits: 0),
  'BIF': (name: '布隆迪法郎', symbol: 'FBu', digits: 0),
};

bool _isZeroAmount(dynamic value) {
  final raw = value is Map ? value['amount'] : value;
  if (raw is! String) return false;
  final t = raw.trim();
  return RegExp(r'^\d{1,12}(?:\.\d{1,8})?$').hasMatch(t) &&
      _units(t) == BigInt.zero;
}

List<List<String>> _parseSubCsv(String data) {
  final text = data.replaceFirst(RegExp('^\uFEFF'), '');
  final rows = <List<String>>[];
  var row = <String>[];
  final cell = StringBuffer();
  var inQuotes = false;
  for (var i = 0; i < text.length; i++) {
    final ch = text[i];
    if (inQuotes) {
      if (ch == '"') {
        if (i + 1 < text.length && text[i + 1] == '"') {
          cell.write('"');
          i++;
        } else {
          inQuotes = false;
        }
      } else {
        cell.write(ch);
      }
    } else if (ch == '"') {
      inQuotes = true;
    } else if (ch == ',') {
      row.add(cell.toString());
      cell.clear();
    } else if (ch == '\r' || ch == '\n') {
      if (ch == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
      row.add(cell.toString());
      cell.clear();
      rows.add(row);
      row = <String>[];
    } else {
      cell.write(ch);
    }
  }
  if (cell.isNotEmpty || row.isNotEmpty) {
    row.add(cell.toString());
    rows.add(row);
  }
  return rows;
}

({String frequency, int interval, bool lifetime})? _parseSubCycle(String raw) {
  final s = raw.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  if (s.isEmpty) return (frequency: 'monthly', interval: 1, lifetime: false);
  switch (s) {
    case 'daily':
      return (frequency: 'daily', interval: 1, lifetime: false);
    case 'weekly':
      return (frequency: 'weekly', interval: 1, lifetime: false);
    case 'monthly':
      return (frequency: 'monthly', interval: 1, lifetime: false);
    case 'quarterly':
      return (frequency: 'monthly', interval: 3, lifetime: false);
    case 'yearly':
    case 'annually':
    case 'annual':
      return (frequency: 'yearly', interval: 1, lifetime: false);
    case 'lifetime':
    case 'one-time':
    case 'one time':
    case 'onetime':
    case 'once':
      return (frequency: 'monthly', interval: 1, lifetime: true);
  }
  final m = RegExp(
    r'^every (\d+) (day|days|week|weeks|month|months|year|years)$',
  ).firstMatch(s);
  if (m == null) return null;
  final n = int.parse(m.group(1)!);
  if (n < 1 || n > 3650) return null;
  final unit = m.group(2)!;
  if (unit.startsWith('day')) {
    return (frequency: 'interval_days', interval: n, lifetime: false);
  }
  if (unit.startsWith('week')) {
    return (frequency: 'interval_weeks', interval: n, lifetime: false);
  }
  if (unit.startsWith('month')) {
    return (frequency: 'monthly', interval: n, lifetime: false);
  }
  return (frequency: 'yearly', interval: n, lifetime: false);
}

String _formatSubCycle(Json sv) {
  if (sv['lifetime'] == true) return 'Lifetime';
  final rule = _obj(sv['rule']);
  final freq = rule['frequency']?.toString() ?? 'monthly';
  final interval = (rule['interval'] as num? ?? 1).toInt();
  return switch (freq) {
    'daily' => interval > 1 ? 'Every $interval days' : 'Daily',
    'weekly' || 'interval_weeks' =>
      interval > 1 ? 'Every $interval weeks' : 'Weekly',
    'interval_days' => 'Every $interval days',
    'monthly' => interval == 1
        ? 'Monthly'
        : (interval == 3 ? 'Quarterly' : 'Every $interval months'),
    'yearly' => interval > 1 ? 'Every $interval years' : 'Yearly',
    _ => 'Monthly',
  };
}

String? _subNextCharge(
  String starts,
  String frequency,
  int interval,
  String? ends,
  String todayDate,
) {
  final start = _day(starts);
  final todayDay = _day(todayDate);
  String candidate;
  if (!start.isBefore(todayDay)) {
    candidate = starts;
  } else if (frequency == 'daily' || frequency == 'interval_days') {
    final diff = todayDay.difference(start).inDays;
    var k = (diff / interval).ceil();
    if (k < 0) k = 0;
    var d = start.add(Duration(days: k * interval));
    while (d.isBefore(todayDay)) {
      k++;
      d = start.add(Duration(days: k * interval));
    }
    candidate = _date(d);
  } else if (frequency == 'weekly' ||
      frequency == 'interval_weeks' ||
      frequency == 'weekdays') {
    final stepDays = frequency == 'weekdays' ? 1 : 7 * interval;
    final diff = todayDay.difference(start).inDays;
    var k = (diff / stepDays).ceil();
    if (k < 0) k = 0;
    var d = start.add(Duration(days: k * stepDays));
    while (d.isBefore(todayDay)) {
      k++;
      d = start.add(Duration(days: k * stepDays));
    }
    candidate = _date(d);
  } else if (frequency == 'monthly') {
    final diffMonths =
        (todayDay.year - start.year) * 12 + todayDay.month - start.month;
    var k = diffMonths <= 0 ? 0 : diffMonths ~/ interval;
    String addMonths(int total) {
      final base = start.year * 12 + (start.month - 1) + total;
      final year = base ~/ 12;
      final month = base % 12 + 1;
      final last = DateTime.utc(year, month + 1, 0).day;
      return _date(DateTime.utc(year, month, min(start.day, last)));
    }

    var c = addMonths(k * interval);
    var guard = 0;
    while (c.compareTo(todayDate) < 0 && guard++ < 10000) {
      k++;
      c = addMonths(k * interval);
    }
    candidate = c;
  } else {
    var k = 0;
    if (todayDay.year > start.year) {
      k = (todayDay.year - start.year) ~/ interval;
    }
    String addYears(int years) {
      final year = start.year + years;
      final last = DateTime.utc(year, start.month + 1, 0).day;
      return _date(DateTime.utc(year, start.month, min(start.day, last)));
    }

    var c = addYears(k * interval);
    var guard = 0;
    while (c.compareTo(todayDate) < 0 && guard++ < 10000) {
      k++;
      c = addYears(k * interval);
    }
    candidate = c;
  }
  if (ends != null && candidate.compareTo(ends) > 0) return null;
  return candidate;
}

extension _Subscriptions on _Store {
  String? _categoryPathName(String? id) {
    if (id == null || id.isEmpty) return null;
    final all = rows('SELECT id,name,parent FROM categories');
    final byId = {for (final r in all) r['id'] as String: r};
    final names = <String>[];
    String? cur = id;
    var guard = 0;
    while (cur != null && guard++ < 32) {
      final row = byId[cur];
      if (row == null) break;
      names.insert(0, row['name'] as String);
      cur = row['parent'] as String?;
    }
    return names.isEmpty ? null : names.join(' / ');
  }

  String _normalizeCategoryKey(String raw) =>
      raw.trim().toLowerCase().replaceAll(RegExp(r'\s*[/>›]\s*'), '/');

  String? _findExpenseCategory(String raw) {
    final key = _normalizeCategoryKey(raw);
    if (key.isEmpty) return null;
    final cats = rows(
      "SELECT id,name,parent FROM categories WHERE kind='expense' AND archived=0",
    );
    final byId = {for (final c in cats) c['id'] as String: c};
    String pathOf(String id) {
      final names = <String>[];
      String? cur = id;
      var guard = 0;
      while (cur != null && guard++ < 32) {
        final row = byId[cur];
        if (row == null) break;
        names.insert(0, row['name'] as String);
        cur = row['parent'] as String?;
      }
      return names.join('/');
    }

    for (final c in cats) {
      final id = c['id'] as String;
      final leaf = _normalizeCategoryKey(c['name'] as String);
      if (leaf == key || _normalizeCategoryKey(pathOf(id)) == key) return id;
      if (key == id.toLowerCase()) return id;
    }
    return null;
  }

  String? _findWalletAccountByName(String raw) {
    final key = raw.trim().toLowerCase();
    if (key.isEmpty) return null;
    final found = rows(
      '''SELECT a.id AS accountId, w.id AS walletId, w.name
         FROM accounts a JOIN wallets w ON w.id=a.wallet
         WHERE w.deleted=0''',
    );
    for (final r in found) {
      if ((r['name'] as String).trim().toLowerCase() == key ||
          (r['walletId'] as String).toLowerCase() == key ||
          (r['accountId'] as String).toLowerCase() == key) {
        return r['accountId'] as String;
      }
    }
    return null;
  }

  String? _resolveWalletRef(dynamic raw) {
    if (raw == null) return null;
    final s = raw.toString().trim();
    if (s.isEmpty ||
        s.toLowerCase() == 'none' ||
        s.toLowerCase() == 'unlinked' ||
        s == '不关联' ||
        s == '不关联账户') {
      return null;
    }
    return _findWalletAccountByName(s);
  }

  Json _subRow(String id) =>
      one('SELECT * FROM subscriptions WHERE id=?', [id]);

  Json _subView(Json row, {bool details = false}) {
    final s = _bySchedule(row['schedule_id'] as String);
    final meta = _decode(row['meta']);
    final rule = _obj(s['rule']);
    final active = s['status'] == 'active';
    final lifetime = meta['lifetime'] == true;
    final used = rows(
      'SELECT scheduled_date FROM schedule_occurrences WHERE schedule_id=? AND state IN (?,?,?)',
      [s['id'], 'posted', 'matched', 'skipped'],
    ).map((e) => e['scheduled_date']).toSet();
    var next = active
        ? _dates(s, '9998-12-31').where((d) => !used.contains(d)).firstOrNull
        : null;
    if (lifetime && next != null && next.compareTo(today) < 0) {
      // Already-purchased lifetime plans do not surface historical reminders.
      next = null;
    }
    final outstanding =
        rows(
              "SELECT MIN(scheduled_date) AS d FROM schedule_occurrences WHERE schedule_id=? AND state IN ('pending','reminder','scheduled')",
              [s['id']],
            ).single['d']
            as String?;
    var nextDate =
        active &&
            outstanding != null &&
            (next == null || outstanding.compareTo(next) < 0)
        ? outstanding
        : next;
    if (lifetime && nextDate != null && nextDate.compareTo(today) < 0) {
      nextDate = null;
    }
    final trial = meta['trialEndDate'] as String?;
    final endDate = meta['endDate'] as String?;
    final rowState = (row['state'] as String?) ?? 'active';
    final trialActive = trial != null && trial.compareTo(today) > 0;
    final String status;
    if (['paused', 'cancelled', 'expired'].contains(rowState)) {
      status = rowState;
    } else if (endDate != null && endDate.compareTo(today) < 0) {
      status = 'expired';
    } else if (lifetime) {
      status = trialActive ? 'trial' : 'active';
    } else if (active && nextDate != null) {
      status = trialActive ? 'trial' : 'active';
    } else if (endDate != null && endDate.compareTo(today) >= 0) {
      // Non-renewing subscription still inside its paid period: even if there
      // is no further charge date, it remains active until endDate passes.
      status = trialActive ? 'trial' : 'active';
    } else {
      status = 'expired';
    }
    final result = <String, dynamic>{
      ...meta,
      'id': row['id'],
      'name': row['service'],
      'scheduleId': s['id'],
      'version': row['version'],
      'status': status,
      'nextChargeDate': nextDate,
      'mode': s['mode'],
      'ledgerId': s['ledgerId'],
      'rule': rule,
      'lifetime': lifetime,
      'billingCycle': lifetime ? 'lifetime' : 'recurring',
      if (nextDate != null)
        'remindOn': _after(nextDate, -(meta['reminderDays'] as int)),
    };
    if (details) {
      final history = [
        for (final t in rows(
          '''SELECT t.id FROM transactions t JOIN schedule_occurrences o ON o.tx=t.id
          WHERE o.schedule_id=? AND t.deleted=0 ORDER BY t.utc_us DESC''',
          [s['id']],
        ))
          detail(t['id'] as String),
      ];
      final paidTotal = one(
        '''SELECT COALESCE(SUM(t.principal),0) AS total FROM schedule_occurrences o
           JOIN transactions t ON t.id=o.tx
           WHERE o.schedule_id=? AND t.deleted=0 AND t.business_day<=?''',
        [s['id'], today],
      )['total'] as int;
      final startDay = _day((meta['startDate'] ?? today) as String);
      final endDay = _day(
        endDate != null && endDate.compareTo(today) < 0 ? endDate : today,
      );
      var months =
          (endDay.year - startDay.year) * 12 +
          endDay.month -
          startDay.month +
          1;
      if (months < 1) months = 1;
      final monthly = paidTotal ~/ months;
      result.addAll({
        'schedule': s,
        'history': history,
        'paidTotal': _money(paidTotal),
        'monthlyAverage': _money(monthly),
        'yearlyAverage': _money(monthly * 12),
        'upcoming': calendar({
          'scheduleId': s['id'],
          'openOnly': true,
          'endDateExclusive': _after(today, 367),
        }),
      });
    }
    return result;
  }

  Json _saveSub(Json p) {
    final old = p['id'] == null ? null : _subRow(_req(p, 'id'));
    if (old != null) {
      _checkVersion(p, old['version'] as int);
      if (['cancelled', 'expired'].contains(old['state'])) {
        _fail('NOT_EDITABLE', '已结束，请新增订阅');
      }
    }
    final id = old?['id'] as String? ?? _id('sub');
    final prior = old == null
        ? null
        : _bySchedule(old['schedule_id'] as String);
    final oldMeta = old == null ? <String, dynamic>{} : _decode(old['meta']);
    final data = {if (old != null) ...oldMeta, ...p};
    final name = p['name'] == null && old != null
        ? old['service'] as String
        : _req(p, 'name');
    final start = _req(data, 'startDate');
    final trialRaw = data['trialEndDate'];
    final trial = (trialRaw is String && trialRaw.trim().isNotEmpty)
        ? trialRaw.trim()
        : null;
    if (trial != null && _day(trial).isBefore(_day(start))) {
      _invalid('trialEndDate');
    }
    final endRaw = data['endDate'];
    String? endDate;
    if (endRaw is String && endRaw.trim().isNotEmpty) {
      endDate = endRaw.trim();
      _day(endDate);
      if (_day(endDate).isBefore(_day(start))) _invalid('endDate');
    }
    final lifetime = p.containsKey('lifetime')
        ? p['lifetime'] == true
        : p.containsKey('billingCycle')
        ? p['billingCycle'] == 'lifetime'
        : p.containsKey('cycle')
        ? p['cycle'] == 'lifetime'
        : (p['rule'] is Map &&
              (p['rule'] as Map)['frequency'] == 'lifetime')
        ? true
        : (old != null && oldMeta['lifetime'] == true);
    final first =
        (p['nextChargeDate'] ??
                (p.containsKey('startDate') || p.containsKey('trialEndDate')
                    ? null
                    : prior?['startDate']) ??
                trial ??
                start)
            as String;
    if (_day(first).isBefore(_day(trial ?? start))) _invalid('nextChargeDate');
    final price = _original(
      p['originalMoney'] ?? p['price'] ?? data['price'],
      zero: true,
    );
    final priceZero = _isZeroAmount(price);
    final rawAccount = data['fromAccountId'];
    final fromAccountId = (rawAccount is String && rawAccount.trim().isNotEmpty)
        ? rawAccount.trim()
        : null;
    Json? accountRow;
    if (fromAccountId != null) {
      accountRow = _account(fromAccountId, today);
    }
    final categoryId = _req(data, 'categoryId');
    _categoryCheck(categoryId, 'expense');
    final ledgerId = (data['ledgerId'] ?? 'ledger_daily') as String;
    _ledgerCheck(ledgerId);
    final rawTags = data['tags'];
    final tags = <String>[];
    if (rawTags is List) {
      for (final t in rawTags) {
        final s = t.toString().trim();
        if (s.isNotEmpty && !tags.contains(s)) tags.add(s);
      }
    } else if (rawTags is String && rawTags.trim().isNotEmpty) {
      for (final t in rawTags.split(RegExp(r'[,，;；]'))) {
        final s = t.trim();
        if (s.isNotEmpty && !tags.contains(s)) tags.add(s);
      }
    }
    final rawUrl = data['url'];
    final url = (rawUrl is String && rawUrl.trim().isNotEmpty)
        ? rawUrl.trim()
        : null;
    final meta = <String, dynamic>{
      'price': price,
      'startDate': start,
      'trialEndDate': ?trial,
      'endDate': ?endDate,
      'reminderDays': _bounded(data, 'reminderDays', 3, 365, min: 0),
      'fromAccountId': ?fromAccountId,
      'categoryId': categoryId,
      'ledgerId': ledgerId,
      'lifetime': lifetime,
      'billingCycle': lifetime ? 'lifetime' : 'recurring',
      if (tags.isNotEmpty) 'tags': tags,
      'url': ?url,
      for (final k in ['merchant', 'note', 'rate'])
        if (data[k] != null) k: data[k] as String,
    };
    final mode = priceZero && p['mode'] == null
        ? 'remind_only'
        : (p['mode'] ?? prior?['mode'] ?? 'pending_confirmation');
    final draft = <String, dynamic>{
      'type': accountRow?['prepaid'] == 1 ? 'prepaid_purchase' : 'expense',
      'note': meta['note'] ?? name,
      'fromAccountId': ?fromAccountId,
      'categoryId': categoryId,
      'ledgerId': ledgerId,
      if (meta['merchant'] != null) 'merchant': meta['merchant'],
      if (priceZero) 'paid': {'amount': '0.00', 'currency': 'CNY'},
      if (price['currency'] == 'CNY') 'paid': price,
      if (price['currency'] != 'CNY') 'originalMoney': price,
      if (!priceZero && price['currency'] != 'CNY' && meta['rate'] != null)
        'rate': meta['rate'],
    };
    if (price['currency'] == 'CNY') draft.remove('rate');
    final requestedRule = <String, dynamic>{
      if (p['rule'] is Map) ...Map<String, dynamic>.from(p['rule'] as Map),
      for (final k in _ruleFields)
        if (p.containsKey(k)) k: p[k],
    };
    Json ruleArgs;
    if (lifetime) {
      ruleArgs = {
        'frequency': 'monthly',
        'interval': 1,
        'dayOfMonth': _day(first).day,
        'shortMonth': 'last_day',
        'count': 1,
        'time': requestedRule['time'] ?? '09:00',
        'offset': requestedRule['offset'] ?? '+08:00',
        'endDate': ?endDate,
      };
    } else {
      if (requestedRule['frequency'] == 'lifetime') {
        requestedRule['frequency'] = 'monthly';
      }
      requestedRule.remove('lifetime');
      if (oldMeta['lifetime'] == true && !p.containsKey('count')) {
        requestedRule['count'] = null;
      }
      requestedRule['endDate'] = endDate;
      ruleArgs = requestedRule;
    }
    final priorRule = prior == null ? const <String, dynamic>{} : _obj(prior['rule']);
    final effFrequency = lifetime
        ? 'monthly'
        : (ruleArgs['frequency']?.toString() ??
              priorRule['frequency']?.toString() ??
              'monthly');
    final effInterval = lifetime
        ? 1
        : (ruleArgs['interval'] is num
              ? (ruleArgs['interval'] as num).toInt()
              : (priorRule['interval'] is num
                    ? (priorRule['interval'] as num).toInt()
                    : 1));
    var noFutureRecurring = false;
    if (!lifetime && endDate != null && endDate.compareTo(today) >= 0) {
      final nextProvided = p['nextChargeDate'];
      if (nextProvided is String && nextProvided.trim().isNotEmpty) {
        noFutureRecurring = nextProvided.trim().compareTo(endDate) > 0;
      } else {
        noFutureRecurring =
            _subNextCharge(
              start,
              effFrequency,
              effInterval,
              endDate,
              today,
            ) ==
            null;
      }
    }
    var s = _saveSchedule({
      if (prior != null) ...{
        'id': prior['id'],
        'expectedVersion': prior['version'],
      },
      'name': name,
      'startDate': first,
      'draft': draft,
      'mode': mode,
      if (p['effectiveFrom'] != null) 'effectiveFrom': p['effectiveFrom'],
      'rule': ruleArgs,
    }, managed: true, zeroPrice: priceZero);
    if (((lifetime && _day(first).isBefore(_day(today))) || noFutureRecurring) &&
        s['status'] == 'active') {
      s = _setState(s, 'ended', today, managed: true);
    }
    final state = p['status'] ?? old?['state'] ?? 'active';
    if (![
          'active',
          'trial',
          'paused',
          'expired',
          'cancelled',
        ].contains(state) ||
        state == 'trial' && trial == null) {
      _invalid('status');
    }
    final desired = state == 'paused'
        ? 'paused'
        : ['expired', 'cancelled'].contains(state)
        ? 'ended'
        : 'active';
    if (desired != s['status'] &&
        !(desired == 'active' &&
            s['status'] == 'ended' &&
            (lifetime || noFutureRecurring))) {
      s = _setState(s, desired, today, managed: true);
    }
    db.execute(
      '''INSERT INTO subscriptions(id,schedule_id,service,meta,state,version) VALUES(?,?,?,?,?,?)
      ON CONFLICT(id) DO UPDATE SET service=excluded.service,meta=excluded.meta,state=excluded.state,version=excluded.version''',
      [id, s['id'], name, jsonEncode(meta), state, (old?['version'] ?? 0) + 1],
    );
    return _subView(_subRow(id));
  }

  Json _subscriptionSummary(List<Json> items, Json p) {
    final asOf = (p['asOfDate'] ?? today) as String;
    final day = _day(asOf);
    final yearStart = _date(DateTime.utc(day.year)),
        yearEnd = _date(DateTime.utc(day.year + 1));
    final month = asOf.substring(0, 7);
    int active = 0,
        monthly = 0,
        yearly = 0,
        historical = 0,
        missing = 0,
        monthMissing = 0;
    final estimates = <Json>[];
    for (final item in items) {
      final s = _bySchedule(item['scheduleId'] as String);
      historical +=
          one(
                '''SELECT COALESCE(SUM(t.principal),0) AS total FROM schedule_occurrences o JOIN transactions t ON t.id=o.tx
        WHERE o.schedule_id=? AND t.deleted=0 AND t.business_day<=?''',
                [s['id'], asOf],
              )['total']
              as int;
      if (!['active', 'trial'].contains(item['status'])) continue;
      active++;
      final money = _obj(item['price']);
      final zero = _isZeroAmount(money);
      final lifetime = item['lifetime'] == true;
      int yearCount = 0, monthCount = 0;
      if (!lifetime) {
        for (final period in _periods(s, yearEnd, asOf)) {
          final date = period['scheduledDate'] as String;
          if (date.compareTo(yearStart) < 0 || period['status'] == 'skipped') {
            continue;
          }
          yearCount++;
          if (date.startsWith(month)) monthCount++;
        }
      }
      final int? cents;
      final Json? quote;
      if (zero) {
        cents = 0;
        quote = null;
      } else if (lifetime) {
        cents = null;
        quote = null;
      } else {
        final priced = _price(
          money,
          asOf,
          rate: money['currency'] == 'CNY' ? null : item['rate'] as String?,
        );
        cents = priced.cents;
        quote = priced.quote;
      }
      if (zero) {
        // Zero-priced free subscriptions never report a missing FX rate.
      } else if (lifetime) {
        // Lifetime purchases are excluded from recurring expected spend.
      } else if (cents == null) {
        missing += yearCount;
        monthMissing += monthCount;
      } else {
        yearly += cents * yearCount;
        monthly += cents * monthCount;
      }
      estimates.add({
        'subscriptionId': item['id'],
        'price': money,
        'quote': quote,
        'monthlyCount': monthCount,
        'annualCount': yearCount,
        'unitCny': cents == null ? null : _money(cents),
      });
    }
    return {
      'activeCount': active,
      'monthlyExpected': _money(monthly),
      'annualExpected': _money(yearly),
      'historicalPaid': _money(historical),
      'unconvertedCount': missing,
      'monthlyUnconvertedCount': monthMissing,
      'estimates': estimates,
    };
  }

  Json? _walletRunway(Json wall) {
    final accountId = wall['accountId'] as String?;
    if (accountId == null) return null;
    final linked = <Json>[];
    for (final r in rows('SELECT * FROM subscriptions ORDER BY rowid')) {
      final meta = _decode(r['meta']);
      if (meta['fromAccountId'] != accountId) continue;
      final sv = _subView(r);
      if (!['active', 'trial'].contains(sv['status'])) continue;
      linked.add(sv);
    }
    if (linked.isEmpty) return null;
    final expires = wall['balanceExpires'] as String?;
    int? daysToExpiry;
    var expiresExpired = false;
    var expiresSoon = false;
    if (expires != null) {
      daysToExpiry = _day(expires).difference(_day(today)).inDays;
      expiresExpired = daysToExpiry < 0;
      expiresSoon = daysToExpiry >= 0 && daysToExpiry <= 14;
    }
    final pockets = <String, Json>{};
    for (final raw in (wall['pockets'] as List? ?? const [])) {
      if (raw is! Map) continue;
      final p = Map<String, dynamic>.from(raw);
      final cur = p['currency'] as String?;
      if (cur == null) continue;
      pockets[cur] = p;
    }
    int? parseCny(dynamic money) {
      if (money is! Map) return null;
      try {
        return _minorForCurrency(
          Map<String, dynamic>.from(money),
          2,
          signed: true,
          zero: true,
        );
      } catch (_) {
        return null;
      }
    }

    final cnyBalance =
        parseCny(wall['cnyBalance']) ?? parseCny(wall['balance']) ?? 0;
    final bucketCharges = <String, List<_RunwayCharge>>{};
    final bucketMeta =
        <String, ({String currency, int digits, String symbol})>{};
    var unpriced = 0;
    String? earliestNext;
    for (final sv in linked) {
      final nc = sv['nextChargeDate'] as String?;
      if (nc != null &&
          nc.compareTo(today) >= 0 &&
          (earliestNext == null || nc.compareTo(earliestNext) < 0)) {
        earliestNext = nc;
      }
      final s = _bySchedule(sv['scheduleId'] as String);
      if (s['status'] != 'active') continue;
      final price = _obj(sv['price']);
      if (_isZeroAmount(price)) continue;
      final cur = price['currency'] as String;
      String key;
      int digits;
      final exact = cur != 'CNY' && pockets.containsKey(cur);
      if (exact) {
        final p = pockets[cur]!;
        key = 'pocket:$cur';
        digits = (p['digits'] as num? ?? 2).toInt();
        bucketMeta.putIfAbsent(
          key,
          () => (
            currency: cur,
            digits: digits,
            symbol: (p['symbol'] ?? cur).toString(),
          ),
        );
      } else {
        key = 'CNY';
        digits = 2;
        bucketMeta.putIfAbsent(
          key,
          () => (currency: 'CNY', digits: 2, symbol: '¥'),
        );
      }
      final horizon = _after(today, 366 * 10);
      List<Json> periods;
      try {
        periods = _periods(s, horizon, today);
      } catch (_) {
        continue;
      }
      final charges = <_RunwayCharge>[];
      for (final occ in periods) {
        final date = occ['scheduledDate'] as String;
        if (date.compareTo(today) < 0) continue;
        final st = occ['status'] as String;
        if (_closed.contains(st) || st == 'skipped') continue;
        int cost;
        if (exact) {
          try {
            cost = _minorForCurrency(price, digits);
          } catch (_) {
            continue;
          }
        } else {
          int? cents;
          try {
            cents = _price(
              price,
              today,
              rate: cur == 'CNY' ? null : sv['rate'] as String?,
            ).cents;
          } catch (_) {
            cents = null;
          }
          if (cents == null) {
            unpriced++;
            charges.clear();
            break;
          }
          cost = cents;
        }
        charges.add(_RunwayCharge(date, key, cost));
        if (charges.length >= 240) break;
      }
      if (charges.isEmpty) continue;
      bucketCharges.putIfAbsent(key, () => []).addAll(charges);
    }

    final buckets = <String, _RunwayBucket>{};
    for (final entry in bucketCharges.entries) {
      final key = entry.key;
      final meta = bucketMeta[key]!;
      int bal;
      if (key.startsWith('pocket:')) {
        final cur = meta.currency;
        final p = pockets[cur]!;
        try {
          bal = _minorForCurrency(
            Map<String, dynamic>.from(p['balance'] as Map),
            meta.digits,
            signed: true,
            zero: true,
          );
        } catch (_) {
          bal = 0;
        }
      } else {
        var total = cnyBalance;
        for (final p in pockets.values) {
          final cur = p['currency'] as String?;
          if (cur == null || cur == 'CNY') continue;
          if (bucketCharges.containsKey('pocket:$cur')) continue;
          final eq = parseCny(p['cnyEquivalent']);
          if (eq != null) total += eq;
        }
        bal = total;
      }
      buckets[key] = _RunwayBucket(
        key: key,
        currency: meta.currency,
        digits: meta.digits,
        symbol: meta.symbol,
        balanceMinor: bal,
      );
    }
    final allCharges = <_RunwayCharge>[
      for (final list in bucketCharges.values) ...list,
    ]..sort((a, b) {
        final c = a.date.compareTo(b.date);
        if (c != 0) return c;
        return a.bucketKey.compareTo(b.bucketKey);
      });
    var supported = 0;
    String? shortfallDate;
    int? shortfallMinor;
    String? shortfallCurrency;
    var shortfallDigits = 2;
    for (final charge in allCharges) {
      final b = buckets[charge.bucketKey]!;
      var available = b.remainingMinor;
      if (expires != null && charge.date.compareTo(expires) > 0) available = 0;
      if (available >= charge.costMinor) {
        b.remainingMinor = available - charge.costMinor;
        supported++;
      } else {
        shortfallDate = charge.date;
        shortfallMinor = charge.costMinor - available;
        shortfallCurrency = b.currency;
        shortfallDigits = b.digits;
        break;
      }
    }
    return {
      'hasActiveSubscriptions': true,
      'nextChargeDate': ?earliestNext,
      'supportedCharges': supported,
      'firstShortfallDate': ?shortfallDate,
      if (shortfallMinor != null && shortfallCurrency != null)
        'shortfall': _moneyCurrency(
          shortfallMinor,
          shortfallCurrency,
          shortfallDigits,
        ),
      'shortfallCurrency': ?shortfallCurrency,
      'unpricedCount': unpriced,
      'balanceExpires': ?expires,
      'expiresExpired': expiresExpired,
      'expiresSoon': expiresSoon,
      'daysToExpiry': ?daysToExpiry,
      'buckets': [
        for (final b in buckets.values)
          {
            'currency': b.currency,
            'digits': b.digits,
            'balance': _moneyCurrency(b.balanceMinor, b.currency, b.digits),
            'remaining': _moneyCurrency(b.remainingMinor, b.currency, b.digits),
          },
      ],
    };
  }

  Json _subCsvPreview(Json p) {
    final text = p['csv'] is String
        ? p['csv'] as String
        : p['text'] is String
        ? p['text'] as String
        : p['path'] is String
        ? utf8.decode(_readFile(p['path'] as String))
        : _invalid('csv', '请提供 CSV 文本或文件路径');
    final lines = _parseSubCsv(text);
    if (lines.isEmpty) _invalid('csv', 'CSV 内容为空');
    final headers = lines.first
        .map(
          (h) => h
              .replaceFirst('\uFEFF', '')
              .trim()
              .toLowerCase()
              .replaceAll(RegExp(r'[\s_\-]+'), ''),
        )
        .toList();
    int col(List<String> names) {
      for (final n in names) {
        final i = headers.indexOf(n);
        if (i >= 0) return i;
      }
      return -1;
    }

    final cols = {
      'name': col(['name']),
      'currency': col(['currency']),
      'price': col(['price']),
      'category': col(['category']),
      'cycle': col(['cycle']),
      'starts': col(['starts', 'start', 'started']),
      'ends': col(['ends', 'end']),
      'tags': col(['tags']),
      'paymentAccount': col(['paymentaccount', 'account']),
      'url': col(['url']),
      'notes': col(['notes', 'note']),
    };
    final errors = <Json>[];
    if (cols['name']! < 0 || cols['price']! < 0) {
      return {
        'previewId': null,
        'totalCount': 0,
        'activeCount': 0,
        'expiredCount': 0,
        'freeCount': 0,
        'missingCurrencies': <String>[],
        'missingWallets': <String>[],
        'missingCategories': <String>[],
        'duplicateNames': <String>[],
        'rows': <Json>[],
        'errors': [
          {
            'row': 1,
            'code': 'INVALID_ARGUMENT',
            'message': '缺少必需的 Name 或 Price 列',
          },
        ],
        'canCommit': false,
      };
    }
    final existingCurrencies = {
      for (final r in rows('SELECT code,digits FROM currencies'))
        r['code'] as String: (r['digits'] as num).toInt(),
    };
    final walletRows = rows(
      'SELECT w.name AS walletName FROM wallets w WHERE w.deleted=0',
    );
    final walletNames = {
      for (final r in walletRows)
        (r['walletName'] as String).trim().toLowerCase(),
    };
    final catRows = rows(
      "SELECT id,name,parent FROM categories WHERE kind='expense' AND archived=0",
    );
    final catById = {for (final c in catRows) c['id'] as String: c};
    String catPath(String id) {
      final names = <String>[];
      String? cur = id;
      var guard = 0;
      while (cur != null && guard++ < 32) {
        final row = catById[cur];
        if (row == null) break;
        names.insert(0, row['name'] as String);
        cur = row['parent'] as String?;
      }
      return names.join('/');
    }

    final catKeys = <String>{
      for (final c in catRows) ...[
        _normalizeCategoryKey(c['name'] as String),
        _normalizeCategoryKey(catPath(c['id'] as String)),
        (c['id'] as String).toLowerCase(),
      ],
    };
    String field(List<String> line, String key) {
      final i = cols[key]!;
      return i >= 0 && i < line.length ? line[i].trim() : '';
    }

    final validRows = <Json>[];
    final missingCurrencies = <String>[];
    final missingWallets = <String>[];
    final missingCategories = <String>[];
    void addUnique(List<String> list, String value) {
      if (value.isNotEmpty && !list.contains(value)) list.add(value);
    }

    for (var i = 1; i < lines.length; i++) {
      final line = lines[i];
      if (line.every((c) => c.trim().isEmpty)) continue;
      final rowNo = i + 1;
      try {
        final name = field(line, 'name');
        if (name.isEmpty) _invalid('name', '订阅名称不能为空');
        final currencyRaw = field(line, 'currency');
        final currency = currencyRaw.isEmpty
            ? 'CNY'
            : currencyRaw.toUpperCase();
        if (!RegExp(r'^[A-Z][A-Z0-9]{2,9}$').hasMatch(currency)) {
          _invalid('currency', '币种代码格式不正确');
        }
        final digits =
            existingCurrencies[currency] ??
            (currency == 'CNY' ? 2 : _subCurrencyPresets[currency]?.digits);
        if (digits == null) {
          _invalid('currency', '暂不支持币种 $currency');
        }
        final priceText = field(line, 'price').replaceAll(',', '');
        final pricePattern = digits == 0
            ? r'^\d{1,12}$'
            : '^\\d{1,12}(?:\\.\\d{1,$digits})?\$';
        if (!RegExp(pricePattern).hasMatch(priceText)) {
          _invalid('price', '价格格式或精度不正确');
        }
        final price = {'amount': priceText, 'currency': currency};
        final cycleRaw = field(line, 'cycle');
        final cycle = _parseSubCycle(cycleRaw);
        if (cycle == null) _invalid('cycle', '无法识别的扣款周期');
        final startsRaw = field(line, 'starts');
        final starts = startsRaw.isEmpty ? today : startsRaw;
        _day(starts);
        final endsRaw = field(line, 'ends');
        String? ends;
        if (endsRaw.isNotEmpty) {
          _day(endsRaw);
          if (endsRaw.compareTo(starts) < 0) {
            _invalid('ends', '结束日期早于开始日期');
          }
          ends = endsRaw;
        }
        final tags = field(line, 'tags')
            .split(RegExp(r'[,，;；]'))
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toSet()
            .toList();
        final paymentAccount = field(line, 'paymentAccount');
        final category = field(line, 'category');
        final url = field(line, 'url');
        final notes = field(line, 'notes');
        final isZero = _isZeroAmount(price);
        String status;
        String? nextCharge;
        if (ends != null && ends.compareTo(today) < 0) {
          status = 'expired';
          nextCharge = null;
        } else if (cycle.lifetime) {
          status = 'active';
          nextCharge = starts.compareTo(today) >= 0 ? starts : null;
        } else {
          nextCharge = _subNextCharge(
            starts,
            cycle.frequency,
            cycle.interval,
            ends,
            today,
          );
          // Only an already-past end date is expired. A subscription inside
          // its final paid period (ends >= today) stays active even when the
          // next cycle date would fall after ends (no further renewals).
          status = ends != null && ends.compareTo(today) < 0
              ? 'expired'
              : (ends != null && ends.compareTo(today) >= 0)
              ? 'active'
              : (nextCharge == null ? 'expired' : 'active');
        }
        if (currency != 'CNY' && !existingCurrencies.containsKey(currency)) {
          addUnique(missingCurrencies, currency);
        }
        if (paymentAccount.isNotEmpty &&
            !walletNames.contains(paymentAccount.toLowerCase())) {
          addUnique(missingWallets, paymentAccount);
        }
        if (category.isNotEmpty &&
            !catKeys.contains(_normalizeCategoryKey(category))) {
          addUnique(missingCategories, category);
        }
        validRows.add({
          'row': rowNo,
          'name': name,
          'currency': currency,
          'price': price,
          'priceZero': isZero,
          'category': category,
          'cycle': cycleRaw,
          'frequency': cycle.frequency,
          'interval': cycle.interval,
          'lifetime': cycle.lifetime,
          'starts': starts,
          'ends': ends,
          'nextChargeDate': nextCharge,
          'status': status,
          'tags': tags,
          'paymentAccount': paymentAccount,
          'url': url,
          'notes': notes,
        });
      } on LedgerException catch (e) {
        errors.add({
          'row': rowNo,
          'code': e.code,
          'message': e.message,
          ...e.details,
        });
      } catch (_) {
        errors.add({
          'row': rowNo,
          'code': 'INVALID_ARGUMENT',
          'message': '该行数据格式不正确',
        });
      }
    }
    final nameCounts = <String, int>{};
    final displayName = <String, String>{};
    for (final r in validRows) {
      final key = (r['name'] as String).trim().toLowerCase();
      nameCounts[key] = (nameCounts[key] ?? 0) + 1;
      displayName.putIfAbsent(key, () => r['name'] as String);
    }
    final existingNames = <String>{
      for (final r in rows('SELECT service FROM subscriptions'))
        (r['service'] as String).trim().toLowerCase(),
    };
    final duplicates = [
      for (final e in nameCounts.entries)
        if (e.value > 1 || existingNames.contains(e.key)) displayName[e.key]!,
    ];
    final previewId = _id('subcsv');
    if (validRows.isNotEmpty) {
      subCsvPreviews.removeWhere((_, v) => v.expires.isBefore(DateTime.now()));
      if (subCsvPreviews.length >= 4) {
        subCsvPreviews.remove(subCsvPreviews.keys.first);
      }
      subCsvPreviews[previewId] = _SubCsvPreview(validRows);
    }
    return {
      'previewId': validRows.isEmpty ? null : previewId,
      'totalCount': validRows.length,
      'activeCount': validRows.where((r) => r['status'] == 'active').length,
      'expiredCount': validRows.where((r) => r['status'] == 'expired').length,
      'freeCount': validRows.where((r) => r['priceZero'] == true).length,
      'missingCurrencies': missingCurrencies,
      'missingWallets': missingWallets,
      'missingCategories': missingCategories,
      'duplicateNames': duplicates,
      'rows': validRows,
      'errors': errors,
      'canCommit': validRows.isNotEmpty,
    };
  }

  Json _subCsvCommit(Json p) {
    final previewId = _req(p, 'previewId');
    final preview = subCsvPreviews[previewId];
    if (preview == null || preview.expires.isBefore(DateTime.now())) {
      _fail('PREVIEW_EXPIRED', '请重新核对订阅导入预览');
    }
    final includeExpired = p['skipExpired'] == true
        ? false
        : p['includeExpired'] != false;
    final enableCurrencies =
        p['enableMissingCurrencies'] as bool? ??
        p['autoEnableCurrencies'] as bool? ??
        p['autoCreateCurrencies'] as bool? ??
        true;
    final createMissingCategories =
        p['createMissingCategories'] == true ||
        p['autoCreateCategories'] == true;
    final defaultCategoryRaw = p['defaultCategoryId']?.toString().trim();
    final walletMapping =
        _optionalMap(p['walletMapping']) ??
        _optionalMap(p['walletMappings']) ??
        _optionalMap(p['accountMapping']) ??
        <String, dynamic>{};
    final defaultWalletRaw = p['defaultWalletId'];
    final createdIds = <String>[];
    final addedCurrencies = <String>[];
    final createdCategories = <String>[];
    final skippedExpired = <String>[];
    final skippedErrors = <Json>[];
    var unlinkedCount = 0;
    String? resolveDefaultCategory() {
      if (defaultCategoryRaw != null && defaultCategoryRaw.isNotEmpty) {
        final found = _findExpenseCategory(defaultCategoryRaw);
        if (found != null) return found;
      }
      final fallback = rows(
        "SELECT id FROM categories WHERE kind='expense' AND archived=0 ORDER BY CASE WHEN id='cat_other' THEN 0 ELSE 1 END, rowid",
      );
      return fallback.isEmpty ? null : fallback.first['id'] as String;
    }

    for (final row in preview.rows) {
      final name = row['name'] as String;
      final status = row['status'] as String;
      if (status == 'expired' && !includeExpired) {
        skippedExpired.add(name);
        continue;
      }
      try {
        final currency = row['currency'] as String;
        var curExists = rows(
          'SELECT 1 FROM currencies WHERE code=?',
          [currency],
        ).isNotEmpty;
        if (!curExists && currency != 'CNY') {
          final preset = _subCurrencyPresets[currency];
          if (preset == null || !enableCurrencies) {
            skippedErrors.add({
              'name': name,
              'code': 'UNSUPPORTED_CURRENCY',
              'message': '缺少币种 $currency',
            });
            continue;
          }
          final nextOrder =
              (one(
                            'SELECT COALESCE(MAX(sort_order),0)+1 AS n FROM currencies',
                          )['n']
                          as num)
                      .toInt();
          db.execute(
            'INSERT INTO currencies(code,name,symbol,digits,sort_order) VALUES(?,?,?,?,?)',
            [currency, preset.name, preset.symbol, preset.digits, nextOrder],
          );
          addedCurrencies.add(currency);
          curExists = true;
        }
        if (!curExists) {
          skippedErrors.add({
            'name': name,
            'code': 'UNSUPPORTED_CURRENCY',
            'message': '缺少币种 $currency',
          });
          continue;
        }
        final rawCategory = row['category'] as String;
        String? categoryId;
        if (rawCategory.isNotEmpty) {
          categoryId = _findExpenseCategory(rawCategory);
        }
        if (categoryId == null &&
            rawCategory.isNotEmpty &&
            createMissingCategories) {
          final created = saveCategory('categories.save', {
            'name': rawCategory,
            'kind': 'expense',
          });
          categoryId = created['id'] as String;
          createdCategories.add(rawCategory);
        }
        categoryId ??= resolveDefaultCategory();
        if (categoryId == null) {
          skippedErrors.add({
            'name': name,
            'code': 'INVALID_ARGUMENT',
            'message': '找不到可用的支出分类',
          });
          continue;
        }
        final rawAccount = row['paymentAccount'] as String;
        String? accountId;
        if (rawAccount.isNotEmpty) {
          accountId = _findWalletAccountByName(rawAccount);
          if (accountId == null) {
            for (final e in walletMapping.entries) {
              if (e.key.trim().toLowerCase() == rawAccount.toLowerCase()) {
                accountId = _resolveWalletRef(e.value);
                break;
              }
            }
          }
        }
        accountId ??= _resolveWalletRef(defaultWalletRaw);
        if (accountId == null) unlinkedCount++;
        final starts = row['starts'] as String;
        final ends = row['ends'] as String?;
        final lifetime = row['lifetime'] == true;
        final frequency = row['frequency'] as String;
        final interval = row['interval'] as int;
        final priceZero = row['priceZero'] == true;
        final tags = (row['tags'] as List? ?? const [])
            .map((e) => e.toString())
            .toList();
        final url = row['url'] as String? ?? '';
        final notes = row['notes'] as String? ?? '';
        final nextCharge = row['nextChargeDate'] as String?;
        final saved = _saveSub({
          'name': name,
          'price': Map<String, dynamic>.from(row['price'] as Map),
          'categoryId': categoryId,
          'ledgerId': 'ledger_daily',
          'fromAccountId': ?accountId,
          'startDate': starts,
          'endDate': ?ends,
          if (tags.isNotEmpty) 'tags': tags,
          if (url.isNotEmpty) 'url': url,
          if (notes.isNotEmpty) 'note': notes,
          'reminderDays': 3,
          'mode': priceZero ? 'remind_only' : 'pending_confirmation',
          'lifetime': lifetime,
          'billingCycle': lifetime ? 'lifetime' : 'recurring',
          if (!lifetime && nextCharge != null) 'nextChargeDate': nextCharge,
          if (status == 'expired') 'status': 'expired',
          'rule': {
            'frequency': lifetime ? 'monthly' : frequency,
            'interval': lifetime ? 1 : interval,
            if (!lifetime && frequency == 'monthly')
              'dayOfMonth': _day(starts).day,
            if (!lifetime && frequency == 'monthly') 'shortMonth': 'last_day',
            if (!lifetime && frequency == 'yearly') ...{
              'month': _day(starts).month,
              'dayOfMonth': _day(starts).day,
            },
            'time': '09:00',
            'offset': '+08:00',
          },
        });
        createdIds.add(saved['id'] as String);
      } on LedgerException catch (e) {
        skippedErrors.add({
          'name': name,
          'code': e.code,
          'message': e.message,
        });
      }
    }
    subCsvPreviews.remove(previewId);
    return {
      'importedCount': createdIds.length,
      'imported': createdIds.length,
      'createdIds': createdIds,
      'skippedExpired': skippedExpired.length,
      'skippedCount': skippedExpired.length + skippedErrors.length,
      'errors': skippedErrors,
      'currenciesAdded': addedCurrencies,
      'categoriesCreated': createdCategories,
      'unlinkedCount': unlinkedCount,
    };
  }

  Json _subCsvExport(Json p) {
    final ledgerFilter = p['ledgerId'] as String?;
    final list = rows('SELECT * FROM subscriptions ORDER BY rowid')
        .map((r) => _subView(r))
        .where(
          (s) =>
              ledgerFilter == null ||
              ledgerFilter == 'all' ||
              s['ledgerId'] == ledgerFilter,
        )
        .toList();
    final accountWallet = <String, String>{};
    for (final r in rows(
      'SELECT a.id AS accountId, w.name AS walletName FROM accounts a JOIN wallets w ON w.id=a.wallet',
    )) {
      accountWallet[r['accountId'] as String] = r['walletName'] as String;
    }
    final records = <List<String>>[
      [
        'Name',
        'Currency',
        'Price',
        'Category',
        'Cycle',
        'Starts',
        'Ends',
        'Tags',
        'Payment Account',
        'URL',
        'Notes',
      ],
    ];
    for (final s in list) {
      final price = _obj(s['price']);
      final accountId = s['fromAccountId'] as String?;
      records.add([
        s['name'] as String? ?? '',
        price['currency'] as String? ?? 'CNY',
        price['amount'] as String? ?? '0',
        _categoryPathName(s['categoryId'] as String?) ?? '',
        _formatSubCycle(s),
        s['startDate'] as String? ?? '',
        s['endDate'] as String? ?? '',
        ((s['tags'] as List? ?? const []).map((e) => e.toString()).join(', ')),
        accountId == null ? '' : (accountWallet[accountId] ?? ''),
        s['url'] as String? ?? '',
        s['note'] as String? ?? '',
      ]);
    }
    final csv = _csv(records);
    String? writtenPath;
    if (p['path'] is String && (p['path'] as String).trim().isNotEmpty) {
      final path = (p['path'] as String).trim();
      _newFile(path, utf8.encode(csv));
      writtenPath = path;
    }
    return {
      'csv': csv,
      'path': ?writtenPath,
      'count': list.length,
      'rowCount': list.length,
    };
  }

  Json subscription(String m, Json p) {
    if (m == 'subscriptions.save') return _saveSub(p);
    if (m == 'subscriptions.importCsvPreview') return _subCsvPreview(p);
    if (m == 'subscriptions.importCsvCommit') return _subCsvCommit(p);
    if (m == 'subscriptions.exportCsv') return _subCsvExport(p);
    if (m == 'subscriptions.list' || m == 'subscriptions.summary') {
      final items = rows('SELECT * FROM subscriptions ORDER BY rowid')
          .map((r) => _subView(r))
          .where(
            (s) =>
                (p['ledgerId'] == null ||
                    p['ledgerId'] == 'all' ||
                    s['ledgerId'] == p['ledgerId']) &&
                (p['status'] == null || s['status'] == p['status']),
          )
          .toList();
      return m == 'subscriptions.list'
          ? {'items': items, 'totalCount': items.length}
          : _subscriptionSummary(items, p);
    }
    final id = _req(p, 'id');
    final row = _subRow(id);
    if (m == 'subscriptions.detail') return _subView(row, details: true);
    _checkVersion(p, row['version'] as int);
    final s = _bySchedule(row['schedule_id'] as String);
    if (m == 'subscriptions.matchTransaction') {
      final key = _req(p, 'occurrenceId');
      if (!key.startsWith("${s['id']}@")) _invalid('occurrenceId');
      final version =
          p['occurrenceVersion'] ??
          rows('SELECT version FROM schedule_occurrences WHERE id=?', [
            key,
          ]).firstOrNull?['version'] ??
          s['version'];
      final matched = _handleOccurrence(m, {...p, 'expectedVersion': version});
      return {
        ..._subView(row),
        'occurrence': matched,
        'undoOperationId': matched['undoOperationId'],
      };
    }
    final state = {
      'subscriptions.cancel': 'cancelled',
      'subscriptions.resume': 'active',
      'subscriptions.pause': 'paused',
    }[m]!;
    _setState(s, state == 'cancelled' ? 'ended' : state, today, managed: true);
    db.execute(
      'UPDATE subscriptions SET state=?,version=version+1 WHERE id=?',
      [state, id],
    );
    return _subView(_subRow(id));
  }
}
