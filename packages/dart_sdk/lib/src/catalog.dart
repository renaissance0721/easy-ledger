part of '../easy_ledger.dart';

const _types = {
  'bank': '银行卡',
  'bank_account': '银行账户',
  'cash': '现金',
  'wechat': '微信',
  'alipay': '支付宝',
  'wise': 'Wise',
  'paypal': 'PayPal',
  'crypto_exchange': '交易所',
  'crypto_card': 'U卡',
  'merchant_withdrawable': '可提现余额账户',
  'merchant': '不可提现余额账户',
  'custom': '自定义钱包',
};
Json walletTypes() => {
  'items': [
    for (final e in _types.entries)
      {
        'type': e.key,
        'name': e.value,
        'prepaid': e.key == 'custom' ? null : e.key == 'merchant',
      },
  ],
};

const _walletQuery = r'''
 SELECT w.*,a.id AS account,a.opening,a.since_day,
 EXISTS(SELECT 1 FROM wallet_entries WHERE account=a.id) OR
 EXISTS(SELECT 1 FROM wallet_pocket_entries WHERE wallet=w.id) OR
 EXISTS(SELECT 1 FROM pending WHERE account=a.id) OR
 EXISTS(SELECT 1 FROM schedules WHERE source=a.id OR destination=a.id) OR
 EXISTS(SELECT 1 FROM schedule_occurrences WHERE state IN ('scheduled','reminder','pending')
   AND a.id IN (json_extract(draft,'$.fromAccountId'),json_extract(draft,'$.toAccountId'))) AS locked,
 (SELECT COUNT(*) FROM schedules WHERE source=a.id OR destination=a.id) AS plans,
 ((SELECT COUNT(*) FROM wallet_entries WHERE account=a.id) +
  (SELECT COUNT(DISTINCT pe.tx) FROM wallet_pocket_entries pe
    WHERE pe.wallet=w.id AND NOT EXISTS(SELECT 1 FROM wallet_entries we WHERE we.tx=pe.tx AND we.account=a.id))) AS tx_count,
 (SELECT COUNT(*) FROM pending WHERE account=a.id) AS pending_all,
 COALESCE(h.amount,0) AS held, COALESCE(h.n,0) AS holds, COALESCE(h.missing,0) AS missing,
 a.opening+COALESCE((SELECT SUM(e.delta) FROM wallet_entries e JOIN transactions t ON e.tx=t.id WHERE e.account=a.id AND t.deleted=0),0) AS balance
 FROM wallets w JOIN accounts a ON w.id=a.wallet
 LEFT JOIN (SELECT account, SUM(estimate) amount, COUNT(*) n, COUNT(*)-COUNT(estimate) missing
 FROM pending WHERE state='pending' GROUP BY account) h ON h.account=a.id
''';
Json _walletView(Json w) {
  final meta = _decode(w['meta']);
  final type = meta['type'];
  return {
    ...meta,
    'typeConflict':
        !_types.containsKey(type) ||
        type != 'custom' && (type == 'merchant') != (w['prepaid'] == 1),
    'canReconfigure': w['locked'] == 0,
    'canPurge': w['locked'] == 0,
    'linkedRecordCount':
        (w['tx_count'] as int) +
        (w['pending_all'] as int) +
        (w['plans'] as int),
    'deleted': w['deleted'] == 1,
    if (w['deleted_at'] != null) 'deletedAt': w['deleted_at'],
    'pendingAmount': _money(w['held'] as int),
    'pendingCount': w['holds'],
    'unpricedPendingCount': w['missing'],
    'availableComplete': w['missing'] == 0,
    'availableBalance': _money((w['balance'] as int) - (w['held'] as int)),
    'id': w['id'],
    'name': w['name'],
    'version': w['version'],
    'archived': w['archived'] == 1,
    'prepaid': w['prepaid'] == 1,
    'includeInAssets': w['included'] == 1,
    'accountId': w['account'],
    'opening': _money(w['opening'] as int),
    'openingDate': w['since_day'],
    'balance': _money(w['balance'] as int),
  };
}

extension _Catalog on _Store {
  Map<String, List<Json>> _loadWalletPockets(Iterable<String> walletIds) {
    final ids = walletIds.toSet().toList();
    if (ids.isEmpty) return const {};
    final ph = List.filled(ids.length, '?').join(',');
    final pocketRows = rows(
      '''SELECT p.wallet,p.currency,p.opening,p.since_day,c.symbol,c.digits,c.name AS currency_name,
         p.opening+COALESCE((SELECT SUM(e.delta) FROM wallet_pocket_entries e
           JOIN transactions t ON e.tx=t.id
           WHERE e.wallet=p.wallet AND e.currency=p.currency AND t.deleted=0),0) AS balance,
         (SELECT COUNT(*) FROM wallet_pocket_entries e
           WHERE e.wallet=p.wallet AND e.currency=p.currency) AS entry_count
         FROM wallet_pockets p
         JOIN currencies c ON c.code=p.currency
         WHERE p.wallet IN ($ph)
         ORDER BY c.sort_order ASC, c.rowid ASC''',
      ids,
    );
    final quoteCache = <String, Json?>{};
    Json? latestQuote(String code) =>
        quoteCache.putIfAbsent(code, () => _quote(code, today));

    final out = <String, List<Json>>{};
    for (final r in pocketRows) {
      final wid = r['wallet'] as String;
      final code = r['currency'] as String;
      final digits = (r['digits'] as num).toInt();
      final balMinor = (r['balance'] as num).toInt();
      final openMinor = (r['opening'] as num).toInt();
      final entryCount = (r['entry_count'] as num).toInt();
      final quote = latestQuote(code);
      int? cnyCents;
      if (balMinor == 0) {
        cnyCents = 0;
      } else if (quote != null) {
        final factor = quote['rate'] as String;
        final absStr = _fmtDigits(balMinor.abs(), digits);
        final n = _rounded(
          _units(absStr) * _units(factor) * BigInt.from(100),
          _scale(absStr) * _scale(factor),
        );
        final signedN = balMinor < 0 ? -n : n;
        cnyCents = (signedN <= _maxInt64 && signedN >= _minInt64)
            ? signedN.toInt()
            : null;
      }
      (out[wid] ??= []).add({
        'currency': code,
        'currencyName': r['currency_name'],
        'symbol': r['symbol'],
        'digits': digits,
        'opening': _moneyCurrency(openMinor, code, digits),
        'openingDate': r['since_day'],
        'balance': _moneyCurrency(balMinor, code, digits),
        'cnyEquivalent': cnyCents == null ? null : _money(cnyCents),
        'cnyCents': cnyCents,
        'rate': quote?['rate'],
        'rateDate': quote?['date'],
        'priced': cnyCents != null,
        'canRemove': entryCount == 0,
      });
    }
    return out;
  }

  Json _hydrateWallet(Json raw, Map<String, List<Json>> pocketsByWallet) {
    final base = _walletView(raw);
    final wid = raw['id'] as String;
    final cnyCents = raw['balance'] as int;
    final held = raw['held'] as int;
    final missingPending = raw['missing'] as int;
    final foreignPockets = pocketsByWallet[wid] ?? const <Json>[];
    var totalCnyCents = cnyCents;
    var unpricedPockets = 0;
    final cleanForeign = <Json>[];
    for (final p in foreignPockets) {
      final eq = p['cnyCents'] as int?;
      if (eq == null) {
        unpricedPockets++;
      } else {
        totalCnyCents += eq;
      }
      cleanForeign.add({
        for (final e in p.entries)
          if (e.key != 'cnyCents') e.key: e.value,
      });
    }
    final cnyEmptyUnused =
        cnyCents == 0 &&
        (raw['opening'] as int) == 0 &&
        (raw['tx_count'] as int) == 0 &&
        (raw['pending_all'] as int) == 0;
    final canHideCny = cnyEmptyUnused && cleanForeign.isNotEmpty;
    final hideCny = base['hideCny'] == true && canHideCny;
    final allPockets = <Json>[
      if (!hideCny)
        {
          'currency': 'CNY',
          'currencyName': '人民币',
          'symbol': '¥',
          'digits': 2,
          'opening': _money(raw['opening'] as int),
          'openingDate': raw['since_day'],
          'balance': _money(cnyCents),
          'cnyEquivalent': _money(cnyCents),
          'rate': '1',
          'rateDate': today,
          'priced': true,
          'canRemove': canHideCny,
        },
      ...cleanForeign,
    ];
    final isMultiCurrency = allPockets.length > 1;
    final view = <String, dynamic>{
      ...base,
      'cnyBalance': _money(cnyCents),
      'balance': _money(totalCnyCents),
      'availableBalance': _money(totalCnyCents - held),
      'unpricedPocketCount': unpricedPockets,
      'availableComplete': missingPending == 0 && unpricedPockets == 0,
      'multiCurrency': isMultiCurrency,
      'pockets': allPockets,
    };
    if (raw['prepaid'] == 1) {
      final runway = _walletRunway(view);
      if (runway != null) view['runway'] = runway;
    }
    return view;
  }

  Json wallet(String id) {
    final raw = one('$_walletQuery WHERE w.id=?', [id]);
    final pockets = _loadWalletPockets([id]);
    return _hydrateWallet(raw, pockets);
  }

  Json walletList(Json p) {
    final all = rows(
      r"$_walletQuery WHERE w.deleted=0 ORDER BY w.prepaid ASC, COALESCE(CAST(json_extract(w.meta,'$.sortOrder') AS INTEGER), 1000000 + w.rowid) ASC, w.rowid ASC"
          .replaceFirst(r'$_walletQuery', _walletQuery),
    );
    final pockets = _loadWalletPockets(all.map((w) => w['id'] as String));
    int available = 0, prepaid = 0, held = 0, missing = 0, count = 0;
    final hydrated = <Json>[];
    for (final w in all) {
      final view = _hydrateWallet(w, pockets);
      final totalCents = _minor(view['balance'], signed: true, zero: true);
      final unpricedPockets = view['unpricedPocketCount'] as int;
      if (w['prepaid'] == 1) {
        prepaid += totalCents;
      } else if (w['included'] == 1) {
        available += totalCents;
        held += w['held'] as int;
        missing += (w['missing'] as int) + unpricedPockets;
        count += w['holds'] as int;
      }
      if (p['includeArchived'] == true || w['archived'] == 0) {
        hydrated.add(view);
      }
    }
    return {
      'items': hydrated,
      'balance': _money(available),
      'available': _money(available - held),
      'pendingAmount': _money(held),
      'pendingCount': count,
      'unpricedPendingCount': missing,
      'availableComplete': missing == 0,
      'prepaid': _money(prepaid),
    };
  }

  Json saveWalletPocket(Json p) {
    final walletId = _req(p, 'walletId');
    final w = wallet(walletId);
    if (w['deleted'] == true) _fail('NOT_EDITABLE', '钱包已在回收站，请先恢复');
    if (p['expectedVersion'] != null) {
      _checkVersion(p, w['version'] as int);
    }
    final code = _req(p, 'currency').toUpperCase();
    if (code == 'CNY') {
      final rawMeta = _decode(
        one('SELECT meta FROM wallets WHERE id=?', [walletId])['meta'],
      );
      rawMeta.remove('hideCny');
      final prepaid = w['prepaid'] == true;
      if (p['opening'] != null) {
        final openCents = _minor(
          {'amount': p['opening'].toString(), 'currency': 'CNY'},
          signed: !prepaid,
          zero: true,
        );
        final used = rows(
          'SELECT 1 FROM wallet_entries WHERE account=? LIMIT 1',
          [w['accountId']],
        );
        if (used.isEmpty || p['reconfigure'] == true) {
          db.execute('UPDATE accounts SET opening=? WHERE wallet=?', [
            openCents,
            walletId,
          ]);
        }
      }
      db.execute('UPDATE wallets SET meta=?,version=version+1 WHERE id=?', [
        jsonEncode(rawMeta),
        walletId,
      ]);
      return wallet(walletId);
    }
    final cur = _currencyRow(code);
    final digits = (cur['digits'] as num).toInt();
    final prepaid = w['prepaid'] == true;
    final opening = p['opening'] == null
        ? 0
        : _minorForCurrency(p['opening'], digits, signed: !prepaid, zero: true);
    final since = (p['openingDate'] ?? today) as String;
    _day(since);
    if (!_applyingRemoteSync && since.compareTo(today) > 0) {
      _invalid('openingDate');
    }
    final existing = rows(
      'SELECT * FROM wallet_pockets WHERE wallet=? AND currency=?',
      [walletId, code],
    );
    if (existing.isNotEmpty) {
      final used = rows(
        'SELECT 1 FROM wallet_pocket_entries WHERE wallet=? AND currency=? LIMIT 1',
        [walletId, code],
      );
      if (used.isNotEmpty && p['reconfigure'] != true) {
        _fail('DEPENDENT_RECORDS', '该币种已有流水，请使用余额校正修改余额');
      }
      db.execute(
        'UPDATE wallet_pockets SET opening=?,since_day=? WHERE wallet=? AND currency=?',
        [opening, since, walletId, code],
      );
    } else {
      db.execute(
        'INSERT INTO wallet_pockets(wallet,currency,opening,since_day) VALUES(?,?,?,?)',
        [walletId, code, opening, since],
      );
    }
    db.execute('UPDATE wallets SET version=version+1 WHERE id=?', [walletId]);
    return wallet(walletId);
  }

  Json removeWalletPocket(Json p) {
    final walletId = _req(p, 'walletId');
    final w = wallet(walletId);
    if (p['expectedVersion'] != null) {
      _checkVersion(p, w['version'] as int);
    }
    final code = _req(p, 'currency').toUpperCase();
    if (code == 'CNY') {
      final raw = one('$_walletQuery WHERE w.id=?', [walletId]);
      final foreignCount =
          (one(
                    'SELECT COUNT(*) AS c FROM wallet_pockets WHERE wallet=?',
                    [walletId],
                  )['c']
                  as num)
              .toInt();
      if (foreignCount == 0) {
        _fail('NOT_EDITABLE', '钱包至少需要保留一种币种');
      }
      if ((raw['balance'] as int) != 0 ||
          (raw['opening'] as int) != 0 ||
          (raw['tx_count'] as int) != 0 ||
          (raw['pending_all'] as int) != 0) {
        _fail('DEPENDENT_RECORDS', '人民币余额非零或已有流水，无法移除');
      }
      final rawMeta = _decode(raw['meta']);
      rawMeta['hideCny'] = true;
      db.execute('UPDATE wallets SET meta=?,version=version+1 WHERE id=?', [
        jsonEncode(rawMeta),
        walletId,
      ]);
      return wallet(walletId);
    }
    final existing = rows(
      'SELECT 1 FROM wallet_pockets WHERE wallet=? AND currency=?',
      [walletId, code],
    );
    if (existing.isEmpty) _fail('NOT_FOUND', '钱包未启用该币种');
    final used = rows(
      'SELECT 1 FROM wallet_pocket_entries WHERE wallet=? AND currency=? LIMIT 1',
      [walletId, code],
    );
    if (used.isNotEmpty) {
      _fail('DEPENDENT_RECORDS', '该币种已有交易流水，无法移除');
    }
    db.execute('DELETE FROM wallet_pockets WHERE wallet=? AND currency=?', [
      walletId,
      code,
    ]);
    final remainingForeign =
        (one(
                  'SELECT COUNT(*) AS c FROM wallet_pockets WHERE wallet=?',
                  [walletId],
                )['c']
                as num)
            .toInt();
    if (remainingForeign == 0) {
      final rawMeta = _decode(
        one('SELECT meta FROM wallets WHERE id=?', [walletId])['meta'],
      );
      rawMeta.remove('hideCny');
      db.execute('UPDATE wallets SET meta=?,version=version+1 WHERE id=?', [
        jsonEncode(rawMeta),
        walletId,
      ]);
    } else {
      db.execute('UPDATE wallets SET version=version+1 WHERE id=?', [walletId]);
    }
    return wallet(walletId);
  }

  Json reorderWallets(Json p) {
    final rawIds = p['ids'];
    if (rawIds is! List || rawIds.isEmpty) {
      _invalid('ids', '请提供钱包顺序列表');
    }
    final existing = rows(
      r"SELECT id,meta FROM wallets WHERE deleted=0 ORDER BY prepaid ASC, COALESCE(CAST(json_extract(meta,'$.sortOrder') AS INTEGER), 1000000 + rowid) ASC, rowid ASC",
    );
    final byId = {for (final r in existing) r['id'] as String: r};
    final ordered = <String>[];
    for (final item in rawIds) {
      final id = item.toString().trim();
      if (!byId.containsKey(id)) _invalid('ids', '找不到钱包：$id');
      if (!ordered.contains(id)) ordered.add(id);
    }
    for (final r in existing) {
      final id = r['id'] as String;
      if (!ordered.contains(id)) ordered.add(id);
    }
    for (var i = 0; i < ordered.length; i++) {
      final id = ordered[i];
      final meta = _decode(byId[id]!['meta']);
      meta['sortOrder'] = i;
      db.execute('UPDATE wallets SET meta=?,version=version+1 WHERE id=?', [
        jsonEncode(meta),
        id,
      ]);
    }
    return walletList({'includeArchived': true});
  }

  Json reorderPaymentChannels(Json p) {
    final rawIds = p['ids'];
    if (rawIds is! List || rawIds.isEmpty) {
      _invalid('ids', '请提供支付渠道顺序列表');
    }
    final existing = rows(
      'SELECT id FROM payment_channels ORDER BY sort_order ASC, rowid ASC',
    ).map((r) => r['id'] as String).toList();
    final existingSet = existing.toSet();
    final ordered = <String>[];
    for (final item in rawIds) {
      final id = item.toString().trim();
      if (!existingSet.contains(id)) _invalid('ids', '找不到支付渠道：$id');
      if (!ordered.contains(id)) ordered.add(id);
    }
    for (final id in existing) {
      if (!ordered.contains(id)) ordered.add(id);
    }
    for (var i = 0; i < ordered.length; i++) {
      db.execute(
        'UPDATE payment_channels SET sort_order=?,version=version+1 WHERE id=?',
        [i, ordered[i]],
      );
    }
    return paymentChannelList({'includeArchived': true});
  }

  Json paymentChannelList(Json p) {
    final includeArchived = p['includeArchived'] == true;
    final channels = rows(
      'SELECT * FROM payment_channels ${includeArchived ? '' : 'WHERE archived=0 '}ORDER BY archived ASC, sort_order ASC, rowid ASC',
    );
    final bindings = rows(
      'SELECT channel_id, wallet_id FROM payment_channel_wallets ORDER BY sort_order ASC, rowid ASC',
    );
    final byChannel = <String, List<String>>{};
    for (final b in bindings) {
      (byChannel[b['channel_id'] as String] ??= []).add(
        b['wallet_id'] as String,
      );
    }
    final usageCounts = <String, int>{};
    for (final r in rows(
      r"""SELECT json_extract(draft,'$.paymentChannelId') AS cid, COUNT(*) AS cnt
         FROM transactions WHERE deleted=0 AND json_extract(draft,'$.paymentChannelId') IS NOT NULL
         GROUP BY cid""",
    )) {
      final cid = r['cid'] as String?;
      if (cid != null) usageCounts[cid] = (r['cnt'] as num).toInt();
    }
    return {
      'items': [
        for (final c in channels)
          {
            'id': c['id'],
            'name': c['name'],
            'icon': c['icon'],
            'color': c['color'],
            'archived': c['archived'] == 1,
            'version': c['version'],
            'sortOrder': c['sort_order'],
            'walletIds': byChannel[c['id'] as String] ?? const <String>[],
            'usageCount': usageCounts[c['id'] as String] ?? 0,
          },
      ],
    };
  }

  Json _paymentChannelView(String id) {
    final c = one('SELECT * FROM payment_channels WHERE id=?', [id]);
    final wids = rows(
      'SELECT wallet_id FROM payment_channel_wallets WHERE channel_id=? ORDER BY sort_order ASC, rowid ASC',
      [id],
    ).map((r) => r['wallet_id'] as String).toList();
    final usage =
        (one(
                  r"""SELECT COUNT(*) AS cnt FROM transactions
                     WHERE deleted=0 AND json_extract(draft,'$.paymentChannelId')=?""",
                  [id],
                )['cnt']
                as num)
            .toInt();
    return {
      'id': c['id'],
      'name': c['name'],
      'icon': c['icon'],
      'color': c['color'],
      'archived': c['archived'] == 1,
      'version': c['version'],
      'sortOrder': c['sort_order'],
      'walletIds': wids,
      'usageCount': usage,
    };
  }

  Json savePaymentChannel(String method, Json p) {
    final create = p['id'] == null;
    if (create && method == 'paymentChannels.archive') _invalid('id');
    final id = create ? _id('pch') : _req(p, 'id');
    final prev = create ? null : _paymentChannelView(id);
    if (prev != null) _checkVersion(p, prev['version'] as int);
    if (method == 'paymentChannels.archive') {
      final archived = (p['archived'] ?? true) == true;
      db.execute(
        'UPDATE payment_channels SET archived=?,version=version+1 WHERE id=?',
        [archived ? 1 : 0, id],
      );
      return _paymentChannelView(id);
    }
    final name = _req(p, 'name');
    final icon = ((p['icon'] ?? prev?['icon'] ?? 'payment') as String).trim();
    final color = ((p['color'] ?? prev?['color'] ?? '#0F766E') as String).trim();
    final archived = p.containsKey('archived')
        ? p['archived'] == true
        : (prev?['archived'] == true);
    if (create) {
      final nextOrder =
          (one(
                    'SELECT COALESCE(MAX(sort_order),-1)+1 AS n FROM payment_channels',
                  )['n']
                  as num)
              .toInt();
      db.execute(
        'INSERT INTO payment_channels(id,name,icon,color,archived,version,sort_order) VALUES(?,?,?,?,?,1,?)',
        [id, name, icon.isEmpty ? 'payment' : icon, color.isEmpty ? '#0F766E' : color, archived ? 1 : 0, nextOrder],
      );
    } else {
      db.execute(
        'UPDATE payment_channels SET name=?,icon=?,color=?,archived=?,version=version+1 WHERE id=?',
        [name, icon.isEmpty ? 'payment' : icon, color.isEmpty ? '#0F766E' : color, archived ? 1 : 0, id],
      );
    }
    if (p.containsKey('walletIds')) {
      final rawWallets = p['walletIds'];
      if (rawWallets is! List) _invalid('walletIds', '绑定钱包格式无效');
      final walletIds = <String>[];
      for (final item in rawWallets) {
        final wid = item.toString().trim();
        if (wid.isEmpty || walletIds.contains(wid)) continue;
        if (rows('SELECT 1 FROM wallets WHERE id=? AND deleted=0', [
          wid,
        ]).isEmpty) {
          _invalid('walletIds', '包含无效或已删除钱包：$wid');
        }
        walletIds.add(wid);
      }
      db.execute('DELETE FROM payment_channel_wallets WHERE channel_id=?', [
        id,
      ]);
      for (var i = 0; i < walletIds.length; i++) {
        db.execute(
          'INSERT INTO payment_channel_wallets(channel_id,wallet_id,sort_order) VALUES(?,?,?)',
          [id, walletIds[i], i],
        );
      }
    }
    return _paymentChannelView(id);
  }

  Json removePaymentChannel(Json p) {
    final id = _req(p, 'id');
    final prev = _paymentChannelView(id);
    _checkVersion(p, prev['version'] as int);
    if ((prev['usageCount'] as int) > 0) {
      _fail('DEPENDENT_RECORDS', '该支付渠道已被交易使用，请改为归档');
    }
    db.execute('DELETE FROM payment_channel_wallets WHERE channel_id=?', [id]);
    db.execute('DELETE FROM payment_channels WHERE id=?', [id]);
    return {'id': id, 'removed': true};
  }

  Json saveWallet(String method, Json p) {
    final create = p['id'] == null;
    if (create && method == 'wallets.archive' ||
        !create && method == 'accounts.open') {
      _invalid('id');
    }
    if (p['currency'] != null && p['currency'] != 'CNY') {
      _fail('UNSUPPORTED_CURRENCY', '当前仅支持 CNY');
    }
    final id = create ? _id('w') : _req(p, 'id');
    final prev = create ? <String, dynamic>{} : wallet(id);
    if (!create) {
      if (prev['deleted'] == 1 || prev['deleted'] == true) {
        _fail('NOT_EDITABLE', '钱包已在回收站，请先恢复');
      }
      _checkVersion(p, prev['version'] as int);
      if (p.containsKey('opening') && p['opening'] == null) _invalid('opening');
      if (p.containsKey('openingDate') && p['openingDate'] == null) {
        _invalid('openingDate');
      }
      for (final k in [
        'accountId',
        if (p['reconfigure'] != true) ...['opening', 'openingDate'],
      ]) {
        if (p.containsKey(k) &&
            jsonEncode(_sorted(p[k])) != jsonEncode(_sorted(prev[k]))) {
          _invalid(k, '账户属性或期初不可改写，请使用余额校正');
        }
      }
    }
    final data = {...prev, ...p};
    final name = _req(data, 'name');
    final type = (data['type'] ?? 'custom') as String;
    final legacy =
        prev['typeConflict'] == true &&
        type == prev['type'] &&
        p['reconfigure'] != true;
    if (!_types.containsKey(type) && !legacy) _invalid('type', '请选择已有类型或自定义钱包');
    final explicit = p['prepaid'] as bool?;
    final withdrawable = p['withdrawable'] as bool?;
    final prepaid = legacy
        ? prev['prepaid'] as bool
        : type == 'custom'
        ? explicit ??
              (withdrawable != null
                  ? !withdrawable
                  : (prev['prepaid'] as bool? ?? false))
        : type == 'merchant';
    if ((explicit != null && explicit != prepaid) || withdrawable == prepaid) {
      _fail('WALLET_TYPE_CONFLICT', '钱包类型与资金性质不一致', {
        'field': 'type',
        'prepaid': prepaid,
      });
    }
    final changing = !create && prepaid != prev['prepaid'];
    if (changing && p['reconfigure'] != true) _invalid('type', '请确认变更账户性质');
    if (!create && p['reconfigure'] == true && prev['canReconfigure'] != true) {
      _fail('DEPENDENT_RECORDS', '已有交易或预付记录，只能修改同一资金性质的类型，期初请用余额校正');
    }
    final archived = method == 'wallets.archive' || data['archived'] == true;
    if (archived && (prev['pendingCount'] as int? ?? 0) > 0) {
      _fail('DEPENDENT_RECORDS', '请先处理待扣款');
    }
    final include =
        !prepaid &&
        (changing ? p['includeInAssets'] : data['includeInAssets']) != false;
    String? balanceExpires;
    final rawExpires = data['balanceExpires'];
    if (rawExpires != null) {
      if (rawExpires is! String) _invalid('balanceExpires');
      final trimmed = rawExpires.trim();
      if (trimmed.isNotEmpty) {
        _day(trimmed);
        balanceExpires = trimmed;
      }
    }
    List<String> boundCategoryIds = const [];
    if (p.containsKey('boundCategoryIds')) {
      final rawBound = p['boundCategoryIds'];
      if (rawBound != null && rawBound is! List) {
        _invalid('boundCategoryIds', '绑定分类格式无效');
      }
      final cleaned = <String>[];
      for (final item in (rawBound as List? ?? const [])) {
        final cid = item.toString().trim();
        if (cid.isEmpty || cleaned.contains(cid)) continue;
        final cRow = rows('SELECT kind FROM categories WHERE id=?', [cid]);
        if (cRow.isEmpty || cRow.single['kind'] != 'expense') {
          _invalid('boundCategoryIds', '钱包仅支持绑定有效的支出分类');
        }
        cleaned.add(cid);
      }
      boundCategoryIds = cleaned;
    } else if (!create && prev['boundCategoryIds'] is List) {
      boundCategoryIds = [
        for (final item in prev['boundCategoryIds'] as List)
          if (item.toString().trim().isNotEmpty) item.toString().trim(),
      ];
    }
    int? resolvedSortOrder = data['sortOrder'] is int
        ? data['sortOrder'] as int
        : null;
    if (create && resolvedSortOrder == null) {
      final maxRow = one(
        r"SELECT MAX(CAST(json_extract(meta,'$.sortOrder') AS INTEGER)) AS m FROM wallets WHERE deleted=0 AND prepaid=?",
        [prepaid ? 1 : 0],
      );
      if (maxRow['m'] != null) {
        resolvedSortOrder = (maxRow['m'] as num).toInt() + 1;
      }
    }
    final meta = jsonEncode({
      'type': type,
      'withdrawable': !prepaid,
      'currency': 'CNY',
      'sortOrder': ?resolvedSortOrder,
      if (data['hideCny'] == true) 'hideCny': true,
      if (boundCategoryIds.isNotEmpty) 'boundCategoryIds': boundCategoryIds,
      'balanceExpires': ?balanceExpires,
      for (final k in [
        'institution',
        'alias',
        'last4',
        'country',
        'phone',
        'accountDetail',
        'accountDetail2',
        'icon',
        'color',
        'note',
        'url',
      ])
        if (data[k] != null && data[k].toString().trim().isNotEmpty)
          k: data[k].toString().trim(),
    });
    final args = [
      name,
      archived ? 1 : 0,
      prepaid ? 1 : 0,
      include ? 1 : 0,
      meta,
      id,
    ];
    if (create || p['reconfigure'] == true) {
      final opening = data['opening'] == null
          ? 0
          : _minor(data['opening'], signed: !prepaid, zero: true);
      final since = (data['openingDate'] ?? today) as String;
      _day(since);
      if (!_applyingRemoteSync && since.compareTo(today) > 0) {
        _invalid('openingDate');
      }
      if (!create) {
        db.execute('UPDATE accounts SET opening=?,since_day=? WHERE wallet=?', [
          opening,
          since,
          id,
        ]);
      } else {
        db.execute(
          'INSERT INTO wallets(name,archived,prepaid,included,meta,id,version) VALUES(?,?,?,?,?,?,1)',
          args,
        );
        db.execute("INSERT INTO accounts VALUES(?,?,'CNY',?,?)", [
          _id('acct'),
          id,
          opening,
          since,
        ]);
      }
    }
    if (!create) {
      db.execute(
        'UPDATE wallets SET name=?,archived=?,prepaid=?,included=?,meta=?,version=version+1 WHERE id=?',
        args,
      );
    }
    return wallet(id);
  }

  Json trashedWallets() {
    final all = rows(
      '$_walletQuery WHERE w.deleted=1 ORDER BY w.deleted_at DESC, w.rowid DESC',
    );
    final pockets = _loadWalletPockets(all.map((w) => w['id'] as String));
    return {'items': all.map((w) => _hydrateWallet(w, pockets)).toList()};
  }

  Json changeWalletTrash(String method, Json p) {
    final id = _req(p, 'id');
    final prev = wallet(id);
    _checkVersion(p, prev['version'] as int);
    if (method == 'wallets.delete') {
      if (prev['deleted'] == true) _fail('NOT_EDITABLE', '钱包已在回收站');
      if ((prev['pendingCount'] as int? ?? 0) > 0) {
        _fail('DEPENDENT_RECORDS', '请先处理该钱包的待扣款');
      }
      db.execute(
        'UPDATE wallets SET deleted=1,deleted_at=?,version=version+1 WHERE id=?',
        [now, id],
      );
      return wallet(id);
    }
    if (method == 'wallets.restore') {
      if (prev['deleted'] != true) _fail('NOT_EDITABLE', '只能恢复回收站中的钱包');
      db.execute(
        'UPDATE wallets SET deleted=0,deleted_at=NULL,version=version+1 WHERE id=?',
        [id],
      );
      return wallet(id);
    }
    // wallets.purge (Option A: only when zero linked transactions & pending records)
    if (prev['deleted'] != true) _fail('NOT_EDITABLE', '请先将钱包移入回收站');
    if (prev['canPurge'] != true) {
      _fail('DEPENDENT_RECORDS', '该钱包仍有关联交易、计划或待扣记录，无法彻底删除');
    }
    previous = {
      'kind': 'purgeWallet',
      'wallet': one('SELECT * FROM wallets WHERE id=?', [id]),
      'accounts': rows('SELECT * FROM accounts WHERE wallet=?', [id]),
      'pockets': rows('SELECT * FROM wallet_pockets WHERE wallet=?', [id]),
    };
    db.execute('DELETE FROM accounts WHERE wallet=?', [id]);
    db.execute('DELETE FROM wallets WHERE id=?', [id]);
    return {'id': id, 'purged': true, 'undoOperationId': p['operationId']};
  }

  Json _category(Json c) => {
    ..._decode(c['meta']),
    'id': c['id'],
    'name': c['name'],
    'kind': c['kind'],
    'parentId': c['parent'],
    'archived': c['archived'] == 1,
    'version': c['version'],
    'sortOrder': c['sort_order'] ?? 0,
  };
  Json categoryTree(Json p) {
    final all = rows(
      'SELECT * FROM categories ORDER BY sort_order ASC, rowid ASC',
    ).map(_category).toList();
    final list = all
        .where(
          (c) =>
              (p['includeArchived'] == true || !(c['archived'] as bool)) &&
              (p['kind'] == null || c['kind'] == p['kind']),
        )
        .toList();
    List<Json> children(String? parent) => [
      for (final c in list)
        if (c['parentId'] == parent)
          {...c, 'children': children(c['id'] as String)},
    ];
    return {'items': list, 'tree': children(null)};
  }

  Json saveCategory(String method, Json p) {
    final create = p['id'] == null;
    if (create && method == 'categories.archive') _invalid('id');
    final id = create ? _id('cat') : _req(p, 'id');
    final old = create
        ? <String, dynamic>{}
        : _category(one('SELECT * FROM categories WHERE id=?', [id]));
    final data = {...old, ...p};
    if (!create) _checkVersion(p, old['version'] as int);
    final kind = _req(data, 'kind');
    if (!['income', 'expense'].contains(kind) ||
        !create && old['kind'] != kind) {
      _invalid('kind');
    }
    final archived = method == 'categories.archive' || data['archived'] == true;
    if (archived &&
        rows(
          "SELECT 1 FROM pending WHERE category=? AND state='pending' LIMIT 1",
          [id],
        ).isNotEmpty) {
      _fail('DEPENDENT_RECORDS', '请先处理该分类的待扣款');
    }
    if (archived &&
        rows('SELECT id FROM categories WHERE parent=? AND archived=0', [
          id,
        ]).isNotEmpty) {
      _fail('DEPENDENT_RECORDS', '请先归档或移动子分类');
    }
    String? parent = data['parentId'] as String?;
    final seen = {id};
    while (parent != null) {
      if (!seen.add(parent)) _invalid('parentId', '分类不能循环引用');
      final row = one('SELECT * FROM categories WHERE id=?', [parent]);
      if (row['kind'] != kind || row['archived'] == 1 && !archived) {
        _invalid('parentId');
      }
      parent = row['parent'] as String?;
    }
    final meta = {
      for (final k in ['icon', 'color'])
        if (data[k] != null) k: data[k] as String,
    };
    final int sortOrder;
    if (create) {
      final maxRow = one(
        'SELECT COALESCE(MAX(sort_order),0) AS m FROM categories WHERE kind=? AND ((parent IS NULL AND ? IS NULL) OR parent=?)',
        [kind, data['parentId'], data['parentId']],
      );
      sortOrder = (maxRow['m'] as int) + 1;
    } else {
      sortOrder = (old['sortOrder'] as int?) ?? 0;
    }
    db.execute(
      '''INSERT INTO categories(id,name,kind,parent,meta,archived,version,sort_order) VALUES(?,?,?,?,?,?,?,?)
      ON CONFLICT(id) DO UPDATE SET name=excluded.name,parent=excluded.parent,meta=excluded.meta,archived=excluded.archived,version=excluded.version''',
      [
        id,
        _req(data, 'name'),
        kind,
        data['parentId'],
        jsonEncode(meta),
        archived ? 1 : 0,
        (old['version'] ?? 0) + 1,
        sortOrder,
      ],
    );
    return _category(one('SELECT * FROM categories WHERE id=?', [id]));
  }

  Json reorderCategories(Json p) {
    final kind = _req(p, 'kind');
    if (!['income', 'expense'].contains(kind)) _invalid('kind');
    final parentId = p['parentId'] as String?;
    final rawIds = p['orderedIds'];
    if (rawIds is! List || rawIds.isEmpty) _invalid('orderedIds');
    final orderedIds = rawIds.map((e) => e.toString()).toList();
    if (orderedIds.toSet().length != orderedIds.length) _invalid('orderedIds');
    for (int i = 0; i < orderedIds.length; i++) {
      final row = one('SELECT * FROM categories WHERE id=?', [orderedIds[i]]);
      if (row['kind'] != kind || row['parent'] != parentId) {
        _invalid('orderedIds', '只能在同一父分类与收支类型内排序');
      }
      db.execute('UPDATE categories SET sort_order=? WHERE id=?', [
        i + 1,
        orderedIds[i],
      ]);
    }
    return categoryTree({'kind': kind, 'includeArchived': true});
  }

  Json _ledgerView(Json r) => {
    'id': r['id'],
    'name': r['name'],
    'description': r['description'] ?? '',
    'icon': r['icon'] ?? 'book',
    'color': r['color'] ?? '#0F766E',
    'archived': r['archived'] == 1,
    'isDefault': r['is_default'] == 1,
    'version': r['version'] ?? 1,
    'sortOrder': r['sort_order'] ?? 0,
    'transactionCount': r['tx_count'] ?? 0,
  };

  Json ledgerList(Json p) {
    final includeArchived = p['includeArchived'] == true;
    final list = rows(
      '''SELECT l.*, (SELECT COUNT(*) FROM transactions t JOIN transaction_ledgers tl ON tl.tx=t.id WHERE tl.ledger=l.id AND t.deleted=0) AS tx_count
         FROM ledgers l ${includeArchived ? '' : 'WHERE l.archived=0'}
         ORDER BY l.is_default DESC, l.sort_order ASC, l.rowid ASC''',
    );
    return {'items': list.map(_ledgerView).toList()};
  }

  Json saveLedger(String method, Json p) {
    final create = p['id'] == null;
    if (create && method == 'ledgers.archive') _invalid('id');
    final id = create ? _id('ledger') : _req(p, 'id');
    final prev = create
        ? <String, dynamic>{}
        : _ledgerView(
            one(
              '''SELECT l.*, (SELECT COUNT(*) FROM transactions t JOIN transaction_ledgers tl ON tl.tx=t.id WHERE tl.ledger=l.id AND t.deleted=0) AS tx_count
                 FROM ledgers l WHERE l.id=?''',
              [id],
            ),
          );
    if (!create) _checkVersion(p, prev['version'] as int);
    final data = {...prev, ...p};
    final name = _req(data, 'name');
    final description = (data['description'] ?? '').toString().trim();
    final icon = (data['icon'] ?? 'book').toString().trim();
    final color = (data['color'] ?? '#0F766E').toString().trim();
    final archived = method == 'ledgers.archive'
        ? (p['archived'] ?? true) == true
        : data['archived'] == true;
    if (!create && prev['isDefault'] == true && archived) {
      _fail('NOT_EDITABLE', '默认日常账本不可归档');
    }
    if (!create && archived) {
      final openPending = rows(
        "SELECT 1 FROM pending WHERE ledger=? AND state='pending' LIMIT 1",
        [id],
      );
      if (openPending.isNotEmpty) {
        _fail('DEPENDENT_RECORDS', '请先处理该账本下的待扣款');
      }
    }
    if (create) {
      final maxOrder =
          one('SELECT COALESCE(MAX(sort_order),0) AS m FROM ledgers')['m']
              as int;
      db.execute(
        '''INSERT INTO ledgers(id,name,description,icon,color,archived,is_default,version,sort_order)
           VALUES(?,?,?,?,?,?,0,1,?)''',
        [id, name, description, icon, color, archived ? 1 : 0, maxOrder + 1],
      );
    } else {
      db.execute(
        '''UPDATE ledgers SET name=?,description=?,icon=?,color=?,archived=?,version=version+1
           WHERE id=?''',
        [name, description, icon, color, archived ? 1 : 0, id],
      );
    }
    return _ledgerView(
      one(
        '''SELECT l.*, (SELECT COUNT(*) FROM transactions t JOIN transaction_ledgers tl ON tl.tx=t.id WHERE tl.ledger=l.id AND t.deleted=0) AS tx_count
           FROM ledgers l WHERE l.id=?''',
        [id],
      ),
    );
  }

  Json removeUnusedCategory(Json p) {
    final id = _req(p, 'id');
    final old = _category(one('SELECT * FROM categories WHERE id=?', [id]));
    _checkVersion(p, old['version'] as int);
    if (rows('SELECT 1 FROM categories WHERE parent=? LIMIT 1', [
          id,
        ]).isNotEmpty ||
        rows(
          r"""SELECT 1 FROM schedules WHERE category=? OR json_extract(draft,'$.fee.categoryId')=?
          UNION ALL SELECT 1 FROM schedule_occurrences WHERE state IN ('scheduled','reminder','pending')
          AND ? IN (json_extract(draft,'$.categoryId'),json_extract(draft,'$.fee.categoryId')) LIMIT 1""",
          [id, id, id],
        ).isNotEmpty ||
        rows('SELECT 1 FROM report_items WHERE category=? LIMIT 1', [
          id,
        ]).isNotEmpty ||
        rows('SELECT 1 FROM pending WHERE category=? LIMIT 1', [
          id,
        ]).isNotEmpty) {
      _fail('DEPENDENT_RECORDS', '该分类已有子分类或关联记录，无法移除');
    }
    db.execute('DELETE FROM categories WHERE id=?', [id]);
    for (final w in rows('SELECT id,meta FROM wallets')) {
      final meta = _decode(w['meta']);
      final bound = meta['boundCategoryIds'];
      if (bound is List && bound.contains(id)) {
        final next = bound.where((e) => e != id).toList();
        if (next.isEmpty) {
          meta.remove('boundCategoryIds');
        } else {
          meta['boundCategoryIds'] = next;
        }
        db.execute('UPDATE wallets SET meta=?,version=version+1 WHERE id=?', [
          jsonEncode(meta),
          w['id'],
        ]);
      }
    }
    return {'id': id, 'removed': true};
  }

  Json removeUnusedLedger(Json p) {
    final id = _req(p, 'id');
    final old = _ledgerView(
      one(
        '''SELECT l.*, (SELECT COUNT(*) FROM transactions t JOIN transaction_ledgers tl ON tl.tx=t.id WHERE tl.ledger=l.id AND t.deleted=0) AS tx_count
           FROM ledgers l WHERE l.id=?''',
        [id],
      ),
    );
    _checkVersion(p, old['version'] as int);
    if (old['isDefault'] == true) {
      _fail('NOT_EDITABLE', '默认日常账本不可删除');
    }
    if (rows('SELECT 1 FROM transaction_ledgers WHERE ledger=? LIMIT 1', [
      id,
    ]).isNotEmpty) {
      _fail('DEPENDENT_RECORDS', '该账本仍存在交易或跨账本关联，请先解除关联后再移除', {'ledgerId': id});
    }
    if (rows('SELECT 1 FROM transactions WHERE ledger=? LIMIT 1', [
          id,
        ]).isNotEmpty ||
        rows(
          r"""SELECT 1 FROM schedules WHERE ledger=? UNION ALL SELECT 1 FROM schedule_occurrences
        WHERE state IN ('scheduled','reminder','pending') AND json_extract(draft,'$.ledgerId')=? LIMIT 1""",
          [id, id],
        ).isNotEmpty ||
        rows('SELECT 1 FROM pending WHERE ledger=? LIMIT 1', [id]).isNotEmpty) {
      _fail('DEPENDENT_RECORDS', '该账本已有交易或待扣记录，无法移除');
    }
    db.execute('DELETE FROM ledgers WHERE id=?', [id]);
    return {'id': id, 'removed': true};
  }

  Json template(String method, Json p) {
    Json unpack(Json r) => {
      ...r,
      'archived': r['archived'] == 1,
      'draft': _decode(r['draft']),
    };
    if (method == 'templates.list') {
      final includeArchived = p['includeArchived'] == true;
      return {
        'items': rows(
          'SELECT * FROM templates ${includeArchived ? '' : 'WHERE archived=0 '}ORDER BY archived ASC, rowid DESC',
        ).map(unpack).toList(),
      };
    }
    final id = p['id'] == null ? _id('tpl') : _req(p, 'id');
    final old = p['id'] == null
        ? null
        : unpack(one('SELECT * FROM templates WHERE id=?', [id]));
    if (method == 'templates.instantiate') {
      if (old == null || old['archived'] == true) _fail('NOT_FOUND', '模板不可用');
      final draft = _obj(old['draft']);
      final needs = <String>[];
      for (final k in ['fromAccountId', 'toAccountId']) {
        if (draft[k] != null &&
            rows(
              'SELECT 1 FROM accounts a JOIN wallets w ON a.wallet=w.id WHERE a.id=? AND w.archived=0 AND w.deleted=0',
              [draft[k]],
            ).isEmpty) {
          draft.remove(k);
          needs.add(k);
        }
      }
      if (draft['categoryId'] != null &&
          rows('SELECT 1 FROM categories WHERE id=? AND archived=0', [
            draft['categoryId'],
          ]).isEmpty) {
        draft.remove('categoryId');
        needs.add('categoryId');
      }
      return {
        'draft': {
          ...draft,
          'templateId': id,
          if (p['occurredAt'] != null) 'occurredAt': p['occurredAt'],
        },
        'needsInput': needs,
      };
    }
    if (old != null) _checkVersion(p, old['version'] as int);
    if (method == 'templates.archive') {
      if (old == null) _invalid('id');
      final archived = (p['archived'] ?? true) == true;
      db.execute(
        'UPDATE templates SET archived=?,version=version+1 WHERE id=?',
        [archived ? 1 : 0, id],
      );
    } else if (method == 'templates.remove') {
      if (old == null) _invalid('id');
      db.execute('DELETE FROM templates WHERE id=?', [id]);
      return {'id': id, 'removed': true};
    } else {
      final src = p['transactionId'] == null
          ? _obj(p['draft'])
          : _obj(detail(_req(p, 'transactionId'))['draft']);
      if (![
        'income',
        'expense',
        'merchant_topup',
        'transfer',
        'prepaid_purchase',
      ].contains(src['type'])) {
        _invalid('type');
      }
      final draft = {
        for (final k in _fields)
          if (src[k] != null &&
              !(src['originalMoney'] != null &&
                  ['rate', 'received', 'paid'].contains(k)) &&
              !['occurredAt', 'timeZone', 'templateId'].contains(k))
            k: src[k],
      };
      db.execute(
        '''INSERT INTO templates VALUES(?,?,?,?,0) ON CONFLICT(id) DO UPDATE SET name=excluded.name,draft=excluded.draft,version=excluded.version''',
        [id, _req(p, 'name'), jsonEncode(draft), (old?['version'] ?? 0) + 1],
      );
    }
    return unpack(one('SELECT * FROM templates WHERE id=?', [id]));
  }
}
