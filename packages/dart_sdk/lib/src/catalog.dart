part of '../easy_ledger.dart';

const _walletQuery = '''
 SELECT w.*,a.id AS account,a.opening,a.since_day,
 a.opening+COALESCE((SELECT SUM(e.delta) FROM wallet_entries e JOIN transactions t ON e.tx=t.id WHERE e.account=a.id AND t.deleted=0),0) AS balance
 FROM wallets w JOIN accounts a ON w.id=a.wallet
''';
Json _walletView(Json w) => {
  ..._decode(w['meta']),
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

extension _Catalog on _Store {
  Json wallet(String id) =>
      _walletView(one('$_walletQuery WHERE w.id=?', [id]));
  Json walletList(Json p) {
    final all = rows('$_walletQuery ORDER BY w.rowid');
    int available = 0, prepaid = 0;
    for (final w in all) {
      if (w['prepaid'] == 1) {
        prepaid += w['balance'] as int;
      } else if (w['included'] == 1) {
        available += w['balance'] as int;
      }
    }
    return {
      'items': all
          .where((w) => p['includeArchived'] == true || w['archived'] == 0)
          .map(_walletView)
          .toList(),
      'available': _money(available),
      'prepaid': _money(prepaid),
    };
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
      _checkVersion(p, prev['version'] as int);
      for (final k in ['prepaid', 'opening', 'openingDate', 'accountId']) {
        if (p.containsKey(k) &&
            jsonEncode(_sorted(p[k])) != jsonEncode(_sorted(prev[k]))) {
          _invalid(k, '账户属性或期初不可改写，请使用余额校正');
        }
      }
    }
    final data = {...prev, ...p};
    final name = _req(data, 'name');
    final type = (data['type'] ?? 'custom') as String;
    final bool? withdrawable = data['withdrawable'] as bool?;
    final prepaid =
        (data['prepaid'] ??
                (withdrawable == null ? type == 'merchant' : !withdrawable))
            as bool;
    if (withdrawable == prepaid) {
      _invalid('withdrawable', '可提现属性与预付记账规则冲突');
    }
    final archived = method == 'wallets.archive' || data['archived'] == true;
    final include = !prepaid && data['includeInAssets'] != false;
    final meta = jsonEncode({
      'type': type,
      'withdrawable': !prepaid,
      'currency': 'CNY',
      for (final k in [
        'institution',
        'alias',
        'last4',
        'icon',
        'color',
        'note',
        'url',
      ])
        if (data[k] != null) k: data[k] as String,
    });
    final args = [
      name,
      archived ? 1 : 0,
      prepaid ? 1 : 0,
      include ? 1 : 0,
      meta,
      id,
    ];
    if (create) {
      final opening = p['opening'] == null
          ? 0
          : _minor(p['opening'], signed: !prepaid, zero: true);
      final since = (p['openingDate'] ?? today) as String;
      _day(since);
      if (since.compareTo(today) > 0) _invalid('openingDate');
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
    } else {
      db.execute(
        'UPDATE wallets SET name=?,archived=?,prepaid=?,included=?,meta=?,version=version+1 WHERE id=?',
        args,
      );
    }
    return wallet(id);
  }

  Json _category(Json c) => {
    ..._decode(c['meta']),
    'id': c['id'],
    'name': c['name'],
    'kind': c['kind'],
    'parentId': c['parent'],
    'archived': c['archived'] == 1,
    'version': c['version'],
  };
  Json categoryTree(Json p) {
    final all = rows(
      'SELECT * FROM categories ORDER BY rowid',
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
    db.execute(
      '''INSERT INTO categories VALUES(?,?,?,?,?,?,?)
      ON CONFLICT(id) DO UPDATE SET name=excluded.name,parent=excluded.parent,meta=excluded.meta,archived=excluded.archived,version=excluded.version''',
      [
        id,
        _req(data, 'name'),
        kind,
        data['parentId'],
        jsonEncode(meta),
        archived ? 1 : 0,
        (old['version'] ?? 0) + 1,
      ],
    );
    return _category(one('SELECT * FROM categories WHERE id=?', [id]));
  }

  Json template(String method, Json p) {
    Json unpack(Json r) => {
      ...r,
      'archived': r['archived'] == 1,
      'draft': _decode(r['draft']),
    };
    if (method == 'templates.list') {
      return {
        'items': rows(
          'SELECT * FROM templates WHERE archived=0 ORDER BY rowid DESC',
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
              'SELECT 1 FROM accounts a JOIN wallets w ON a.wallet=w.id WHERE a.id=? AND w.archived=0',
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
      db.execute(
        'UPDATE templates SET archived=1,version=version+1 WHERE id=?',
        [id],
      );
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
