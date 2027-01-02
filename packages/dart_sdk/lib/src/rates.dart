part of '../easy_ledger.dart';

const _stablecoinPeg = <String, String>{
  'USDT': 'USD',
  'USDC': 'USD',
  'FDUSD': 'USD',
  'DAI': 'USD',
  'USDE': 'USD',
  'PYUSD': 'USD',
  'TUSD': 'USD',
  'EURC': 'EUR',
  'EURT': 'EUR',
};

const _coinGeckoIds = <String, String>{
  'BTC': 'bitcoin',
  'ETH': 'ethereum',
  'SOL': 'solana',
  'BNB': 'binancecoin',
  'TRX': 'tron',
  'TON': 'the-open-network',
  'XRP': 'ripple',
  'DOGE': 'dogecoin',
  'ADA': 'cardano',
  'AVAX': 'avalanche-2',
  'LTC': 'litecoin',
  'SUI': 'sui',
  'USDT': 'tether',
  'USDC': 'usd-coin',
  'EURC': 'euro-coin',
};

String _formatRateNumber(num value) {
  if (!value.isFinite || value <= 0) throw const FormatException();
  final direct = value.toString();
  final raw = direct.contains('e') || direct.contains('E')
      ? value.toDouble().toStringAsFixed(12)
      : direct;
  final trimmed = raw.contains('.')
      ? raw.replaceFirst(RegExp(r'\.?0+$'), '')
      : raw;
  return _rate(trimmed.isEmpty ? '0' : trimmed);
}

final _maxInt64 = BigInt.parse('9223372036854775807');
final _minInt64 = BigInt.parse('-9223372036854775808');

int _safeInt64(
  BigInt value, {
  String field = 'amount',
  String msg = '金额超出支持范围',
}) {
  if (value > _maxInt64 || value < _minInt64) {
    _invalid(field, msg);
  }
  return value.toInt();
}

int _safeAddInt64(
  int a,
  int b, {
  String field = 'amount',
  String msg = '金额累计超出支持范围',
}) => _safeInt64(BigInt.from(a) + BigInt.from(b), field: field, msg: msg);

String _fmtBigDigits(BigInt minor, int digits) {
  final sign = minor.isNegative ? '-' : '';
  final abs = minor.abs();
  if (digits == 0) return '$sign$abs';
  final s = abs.toString().padLeft(digits + 1, '0');
  return '$sign${s.substring(0, s.length - digits)}.${s.substring(s.length - digits)}';
}

/// Pure parsers for online rate responses (exposed for deterministic unit tests).
Json parseCoinGeckoLatestQuote({
  required String code,
  required String geckoId,
  required Object? decoded,
  required String fallbackToday,
}) {
  if (decoded is! Map) throw const FormatException();
  final coin = decoded[geckoId];
  if (coin is! Map || coin['cny'] is! num) throw const FormatException();
  final rate = _formatRateNumber(coin['cny'] as num);
  String date = fallbackToday;
  final updated = coin['last_updated_at'];
  if (updated is num && updated > 0) {
    final dt = DateTime.fromMillisecondsSinceEpoch(
      (updated.toDouble() * 1000).round(),
      isUtc: true,
    );
    final parsedDate = _date(dt);
    // Clamp minor UTC/local clock skew to fallbackToday while preserving older update dates.
    date = parsedDate.compareTo(fallbackToday) > 0 ? fallbackToday : parsedDate;
  }
  _day(date);
  return {'code': code, 'date': date, 'rate': rate, 'source': 'coingecko'};
}

Json parseCoinGeckoHistoricalQuote({
  required String code,
  required String requestedDate,
  required Object? decoded,
}) {
  _day(requestedDate);
  if (decoded is! Map) throw const FormatException();
  final marketData = decoded['market_data'];
  if (marketData is! Map) throw const FormatException();
  final currentPrice = marketData['current_price'];
  if (currentPrice is! Map || currentPrice['cny'] is! num) {
    throw const FormatException();
  }
  final rate = _formatRateNumber(currentPrice['cny'] as num);
  return {
    'code': code,
    'date': requestedDate,
    'rate': rate,
    'source': 'coingecko',
  };
}

String _toCoinGeckoHistoryDate(String ymd) {
  _day(ymd);
  return '${ymd.substring(8, 10)}-${ymd.substring(5, 7)}-${ymd.substring(0, 4)}';
}

// Public reference rates only. No wallet, amount, merchant or note leaves the device.
Future<Json> _fetchRate(Json lookup, {Json? proxy}) async {
  final client = _buildHttpClient(
    proxy: proxy,
    connectionTimeout: const Duration(seconds: 6),
  );
  final code = lookup['code'] as String;
  final reqDate = lookup['date'] as String?;
  final storeToday =
      (lookup['today'] as String?) ?? _date(DateTime.now().toUtc());

  Future<Uint8List> getBytes(Uri uri, {int maxBytes = 65536}) async {
    final request = await client.getUrl(uri);
    request.followRedirects = false;
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    request.headers.set(HttpHeaders.userAgentHeader, 'EasyLedger/0.4');
    final response = await request.close();
    if (response.statusCode != 200) throw const FormatException();
    final bytes = <int>[];
    await for (final block in response) {
      if (bytes.length + block.length > maxBytes) throw const FormatException();
      bytes.addAll(block);
    }
    return Uint8List.fromList(bytes);
  }

  Future<Json> fetchFrankfurter(String baseCode, String sourceName) async {
    final uri = Uri.https('api.frankfurter.dev', '/v2/rates', {
      'base': baseCode,
      'quotes': 'CNY',
      'date': ?reqDate,
    });
    final bytes = await getBytes(uri);
    final row = (jsonDecode(utf8.decode(bytes)) as List).single as Map;
    if (row['base'] != baseCode ||
        row['quote'] != 'CNY' ||
        row['rate'] is! num) {
      throw const FormatException();
    }
    final date = row['date'] as String;
    _day(date);
    if (reqDate != null && date.compareTo(reqDate) > 0) {
      throw const FormatException();
    }
    final rate = _formatRateNumber(row['rate'] as num);
    return {'code': code, 'date': date, 'rate': rate, 'source': sourceName};
  }

  Future<Json> fetchCoinGecko(String geckoId) async {
    final isHistorical =
        reqDate != null && reqDate.compareTo(storeToday) < 0;
    if (isHistorical) {
      // Historical crypto lookups MUST hit the historical endpoint and NEVER
      // stamp today's spot price onto a past date.
      final uri = Uri.https(
        'api.coingecko.com',
        '/api/v3/coins/$geckoId/history',
        {
          'date': _toCoinGeckoHistoryDate(reqDate),
          'localization': 'false',
        },
      );
      final bytes = await getBytes(uri, maxBytes: 262144);
      final decoded = jsonDecode(utf8.decode(bytes));
      return parseCoinGeckoHistoricalQuote(
        code: code,
        requestedDate: reqDate,
        decoded: decoded,
      );
    }
    final uri = Uri.https('api.coingecko.com', '/api/v3/simple/price', {
      'ids': geckoId,
      'vs_currencies': 'cny',
      'include_last_updated_at': 'true',
    });
    final bytes = await getBytes(uri);
    final decoded = jsonDecode(utf8.decode(bytes));
    return parseCoinGeckoLatestQuote(
      code: code,
      geckoId: geckoId,
      decoded: decoded,
      fallbackToday: storeToday,
    );
  }

  Future<Json> fetch() async {
    final pegBase = _stablecoinPeg[code];
    if (pegBase != null) {
      return fetchFrankfurter(pegBase, 'fiat_peg');
    }
    final geckoId = _coinGeckoIds[code];
    if (geckoId != null) {
      return fetchCoinGecko(geckoId);
    }
    return fetchFrankfurter(code, 'frankfurter');
  }

  try {
    return await fetch().timeout(const Duration(seconds: 10));
  } catch (_) {
    throw const LedgerException(
      'RATE_UNAVAILABLE',
      '未取得在线报价，请使用已有汇率、手动输入或保留待确认',
      {},
      true,
    );
  } finally {
    client.close(force: true);
  }
}

String _rate(String s) {
  if (!RegExp(r'^\d{1,12}(?:\.\d{1,12})?$').hasMatch(s) ||
      _units(s) == BigInt.zero) {
    _invalid('rate', '汇率须大于零，最多 12 位小数');
  }
  return s;
}

BigInt _units(String text) => BigInt.parse(text.replaceAll('.', ''));
BigInt _scale(String text) =>
    BigInt.from(10).pow(text.contains('.') ? text.split('.').last.length : 0);
BigInt _rounded(BigInt n, BigInt d) => (n + d ~/ BigInt.two) ~/ d;
String _effective(int cents, String original) {
  final v = _rounded(
    BigInt.from(cents) * _scale(original) * BigInt.from(10).pow(10),
    _units(original),
  ).toString().padLeft(13, '0');
  return '${v.substring(0, v.length - 12)}.${v.substring(v.length - 12)}'
      .replaceFirst(RegExp(r'\.?0+$'), '');
}

String _fmtDigits(int minor, int digits) {
  final sign = minor < 0 ? '-' : '';
  final abs = minor.abs();
  if (digits == 0) return '$sign$abs';
  final s = abs.toString().padLeft(digits + 1, '0');
  return '$sign${s.substring(0, s.length - digits)}.${s.substring(s.length - digits)}';
}

Json _moneyCurrency(int minor, String code, int digits) => {
  'amount': _fmtDigits(minor, digits),
  'currency': code,
};

int _minorForCurrency(
  dynamic value,
  int digits, {
  bool signed = false,
  bool zero = false,
}) {
  final raw = value is Map ? value['amount'] : value;
  if (raw is! String) _invalid('amount', '金额格式无效');
  final text = raw.trim();
  final pattern = digits == 0
      ? (signed ? r'^-?\d{1,12}$' : r'^\d{1,12}$')
      : (signed
            ? '^(-?\\d{1,12})(?:\\.(\\d{1,$digits}))?\$'
            : '^(\\d{1,12})(?:\\.(\\d{1,$digits}))?\$');
  final m = RegExp(pattern).firstMatch(text);
  if (m == null) _invalid('amount', '请检查金额和币种精度');
  final neg = text.startsWith('-');
  final parts = (neg ? text.substring(1) : text).split('.');
  final whole = BigInt.parse(parts[0]);
  final frac = digits == 0
      ? BigInt.zero
      : BigInt.parse((parts.length > 1 ? parts[1] : '').padRight(digits, '0'));
  final scale = BigInt.from(10).pow(digits);
  final absTotal = whole * scale + frac;
  final total = _safeInt64(neg ? -absTotal : absTotal);
  if (!zero && total == 0) _invalid('amount', '金额须大于零');
  if (!signed && total < 0) _invalid('amount', '金额不能为负');
  return total;
}

extension _Rates on _Store {
  Json _currencyRow(String code) {
    final found = rows('SELECT * FROM currencies WHERE code=?', [code]);
    if (found.isEmpty) _fail('UNSUPPORTED_CURRENCY', '请先添加币种 $code');
    return found.single;
  }

  Json rates(String method, Json p) {
    if (method == 'currencies.list') {
      return {
        'base': 'CNY',
        'items': rows('SELECT * FROM currencies ORDER BY sort_order ASC, rowid ASC'),
      };
    }
    if (method == 'currencies.reorder') {
      final rawCodes = p['codes'];
      if (rawCodes is! List || rawCodes.isEmpty) {
        _invalid('codes', '请提供币种顺序列表');
      }
      final existing = rows(
        'SELECT code FROM currencies ORDER BY sort_order ASC, rowid ASC',
      ).map((r) => r['code'] as String).toList();
      final existingSet = existing.toSet();
      final ordered = <String>[];
      for (final item in rawCodes) {
        final c = item.toString().trim().toUpperCase();
        if (!existingSet.contains(c)) _invalid('codes', '未知币种：$c');
        if (!ordered.contains(c)) ordered.add(c);
      }
      for (final c in existing) {
        if (!ordered.contains(c)) ordered.add(c);
      }
      for (var i = 0; i < ordered.length; i++) {
        db.execute('UPDATE currencies SET sort_order=? WHERE code=?', [
          i,
          ordered[i],
        ]);
      }
      return {
        'base': 'CNY',
        'items': rows('SELECT * FROM currencies ORDER BY sort_order ASC, rowid ASC'),
      };
    }
    final code = _req(p, 'code');
    if (!RegExp(r'^[A-Z][A-Z0-9]{2,9}$').hasMatch(code)) _invalid('code');
    final currency = rows('SELECT * FROM currencies WHERE code=?', [code]);
    if (method == 'currencies.add') {
      if (currency.isNotEmpty) _invalid('code', '该币种已存在');
      final digits = p['digits'] ?? 2;
      if (digits is! int || digits < 0 || digits > 8) _invalid('digits');
      final nextOrder =
          (one('SELECT COALESCE(MAX(sort_order),0)+1 AS n FROM currencies')['n']
                  as num)
              .toInt();
      db.execute(
        'INSERT INTO currencies(code,name,symbol,digits,sort_order) VALUES(?,?,?,?,?)',
        [
          code,
          _req(p, 'name'),
          p['symbol'] == null ? code : _req(p, 'symbol'),
          digits,
          nextOrder,
        ],
      );
      return one('SELECT * FROM currencies WHERE code=?', [code]);
    }
    if (method == 'currencies.remove') {
      if (code == 'CNY') _fail('NOT_EDITABLE', '基准币种 CNY 不可移除');
      if (currency.isEmpty) _fail('NOT_FOUND', '币种不存在');
      final used = rows(
        'SELECT 1 FROM transactions WHERE draft LIKE ? LIMIT 1',
        ['%"currency":"$code"%'],
      );
      final usedPending = rows(
        'SELECT 1 FROM pending WHERE draft LIKE ? LIMIT 1',
        ['%"currency":"$code"%'],
      );
      final usedPocket = rows(
        'SELECT 1 FROM wallet_pockets WHERE currency=? UNION ALL SELECT 1 FROM wallet_pocket_entries WHERE currency=? LIMIT 1',
        [code, code],
      );
      if (used.isNotEmpty ||
          usedPending.isNotEmpty ||
          usedPocket.isNotEmpty ||
          rows(
            r"""SELECT 1 FROM schedules WHERE currency=? UNION ALL SELECT 1 FROM schedule_occurrences
          WHERE state IN ('scheduled','reminder','pending') AND json_extract(draft,'$.originalMoney.currency')=? LIMIT 1""",
            [code, code],
          ).isNotEmpty) {
        _fail('DEPENDENT_RECORDS', '该币种已被钱包、交易、计划或待扣款使用，无法移除');
      }
      db.execute('DELETE FROM rates WHERE code=?', [code]);
      db.execute('DELETE FROM currencies WHERE code=?', [code]);
      return {'code': code, 'removed': true};
    }
    if (currency.isEmpty || code == 'CNY') {
      _fail('UNSUPPORTED_CURRENCY', '请先添加原币，汇率以人民币为目标');
    }
    final date = p['date'] == null ? today : _req(p, 'date');
    _day(date);
    final lookupDate = date.compareTo(today) > 0 ? today : date;
    if (method == '_lookup') {
      return {'code': code, 'date': lookupDate, 'today': today};
    }
    if (method == 'rates.get') return {'quote': _quote(code, lookupDate)};
    if (!_applyingRemoteSync && date.compareTo(today) > 0) _invalid('date');
    if (method == 'rates.deleteManual') {
      db.execute(
        "DELETE FROM rates WHERE code=? AND day=? AND source='manual'",
        [code, date],
      );
      return {'code': code, 'date': date, 'quote': _quote(code, date)};
    }
    final rate = _rate(_req(p, 'rate'));
    final requestedSource = p['source'] is String ? p['source'] as String : null;
    final source = method == '_cacheRate'
        ? (const {'frankfurter', 'coingecko', 'fiat_peg'}.contains(requestedSource)
              ? requestedSource!
              : 'frankfurter')
        : 'manual';
    final fetched = now;
    db.execute('INSERT OR REPLACE INTO rates VALUES(?,?,?,?,?)', [
      code,
      date,
      rate,
      source,
      fetched,
    ]);
    return {
      'code': code,
      'date': date,
      'rate': rate,
      'source': source,
      'fetchedAt': fetched,
    };
  }

  Json? _quote(String code, String date) {
    final found = rows(
      """SELECT code,day AS date,rate,source,fetched AS fetchedAt FROM rates
      WHERE code=? AND day<=? ORDER BY day DESC,source='manual' DESC LIMIT 1""",
      [code, date],
    );
    return found.firstOrNull;
  }

  Json _original(dynamic value, {bool zero = false}) {
    final money = _obj(value);
    final code = _req(money, 'currency');
    final currencies = rows('SELECT digits FROM currencies WHERE code=?', [
      code,
    ]);
    if (currencies.isEmpty) _fail('UNSUPPORTED_CURRENCY', '请先添加原币');
    final digits = (currencies.single['digits'] as num).toInt();
    final amount = _req(money, 'amount');
    if (!RegExp(r'^\d{1,12}(?:\.\d{1,8})?$').hasMatch(amount) ||
        (amount.contains('.') && amount.split('.').last.length > digits) ||
        (!zero && _units(amount) == BigInt.zero)) {
      _invalid('originalMoney', '请检查标价和币种精度');
    }
    // Enforce unified int64 minor-unit bounds before persisting originalMoney.
    _minorForCurrency(amount, digits, zero: zero);
    return {'currency': code, 'amount': amount};
  }

  // Prices are positive. Round only once at the CNY cent boundary.
  ({int? cents, Json? quote}) _price(
    Json money,
    String date, {
    String? rate,
    bool unpriced = false,
  }) {
    final code = money['currency'] as String;
    if (code == 'CNY') {
      if (rate != null || unpriced) _invalid('rate');
      return (cents: _minor(money), quote: null);
    }
    if (unpriced && rate != null) _invalid('rate');
    final quote = unpriced
        ? null
        : rate == null
        ? _quote(code, date)
        : {'code': code, 'date': date, 'source': 'manual', 'rate': _rate(rate)};
    if (quote == null) return (cents: null, quote: null);
    final amount = money['amount'] as String;
    final factor = quote['rate'] as String;
    final n = _rounded(
      _units(amount) * _units(factor) * BigInt.from(100),
      _scale(amount) * _scale(factor),
    );
    if (n == BigInt.zero || n >= BigInt.from(100000000000000)) {
      _invalid('originalMoney', '折算金额超出可记账范围，请手填实际金额');
    }
    return (cents: n.toInt(), quote: quote);
  }

  void _applyCurrency(Json draft, String day) {
    if (draft['originalMoney'] == null) {
      if (draft['rate'] != null) _invalid('originalMoney');
      return;
    }
    if (![
      'expense',
      'income',
      'prepaid_purchase',
      'merchant_topup',
    ].contains(draft['type'])) {
      _invalid('originalMoney');
    }
    final original = _original(draft['originalMoney']);
    draft['originalMoney'] = original;
    final field = draft['type'] == 'income' ? 'received' : 'paid';
    final rate = draft.remove('rate') as String?;
    if (draft[field] != null) {
      final cents = _minor(draft[field]);
      draft['fx'] = {
        'source': 'actual',
        'rate': _effective(cents, original['amount'] as String),
      };
    } else {
      final price = _price(original, day, rate: rate);
      if (price.cents == null) _fail('RATE_REQUIRED', '请填写实付或汇率，也可先保存为待扣款');
      draft[field] = _money(price.cents!);
      if (price.quote != null) draft['fx'] = price.quote;
    }
  }
}
