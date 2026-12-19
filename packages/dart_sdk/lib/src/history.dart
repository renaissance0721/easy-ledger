part of '../easy_ledger.dart';

extension _History on _Store {
  Json tx(String id) => one('SELECT * FROM transactions WHERE id=?', [id]);

  // Read the refund list in the same SQLite snapshot as the original.
  // Return summaries only, so list pages never recursively expand children.
  List<Json> _refunds(String id) => [
    for (final row in rows(
      '''SELECT id, business_day, draft, principal, fee
      FROM transactions WHERE parent=? AND deleted=0
      ORDER BY utc_us DESC,rowid DESC''',
      [id],
    ))
      _refundSummary(row),
  ];

  Json _refundSummary(Json row) {
    final draft = _decode(row['draft']);
    return {
      'id': row['id'],
      'businessDate': row['business_day'],
      'occurredAt': draft['occurredAt'],
      'toAccountId': draft['toAccountId'],
      'principal': _money(row['principal'] as int),
      'refundFee': _money(row['fee'] as int),
      'received': draft['received'],
    };
  }

  Json detail(String id, {bool withRefunds = false}) {
    final t = tx(id);
    final entries = rows(
      'SELECT account,delta FROM wallet_entries WHERE tx=? ORDER BY rowid',
      [id],
    );
    final lines = rows('SELECT * FROM report_items WHERE tx=?', [id]);
    final deleted = t['deleted'] == 1;
    final kind = t['kind'] as String;
    final locked = rows(
      'SELECT 1 FROM transactions WHERE parent=? AND deleted=0 LIMIT 1',
      [id],
    ).isNotEmpty;
    final refund =
        !deleted &&
            ['expense', 'prepaid_purchase', 'merchant_topup'].contains(kind)
        ? refundContext(id)
        : null;
    final draft = _decode(t['draft'])..remove('_origin');
    int total(String v, String k) => lines
        .where((r) => r['view'] == v && r['kind'] == k)
        .fold(0, (n, r) => n + (r['amount'] as int));
    return {
      'id': id,
      'version': t['version'],
      'type': kind,
      'draft': draft,
      'status': deleted ? 'deleted' : 'posted',
      'syncState': 'local_only',
      'businessDate': t['business_day'],
      'modifiedAt': t['modified_at'],
      // No operation may mutate a deleted row except restoring it.
      if (deleted) 'deletedAt': t['modified_at'],
      if (withRefunds) ...{
        'relatedRefunds': locked ? _refunds(id) : <Json>[],
        'refundContext': refund,
      },
      'principal': _money(t['principal'] as int),
      'feeAmount': _money(t['fee'] as int),
      'accountChanges': [
        for (final e in entries)
          {'accountId': e['account'], 'delta': _money(e['delta'] as int)},
      ],
      'affectedAccountIds': entries.map((e) => e['account']).toList(),
      'affectedLedgerIds': ['ledger_daily'],
      'reportImpact': {
        for (final v in ['cash', 'consumption'])
          v: {
            'expenseDelta': _money(total(v, 'expense')),
            'incomeDelta': _money(total(v, 'income')),
          },
      },
      'allowedActions': deleted
          ? ['restore']
          : [
              if (!locked && kind != 'refund') 'edit',
              if (!locked) 'delete',
              if (refund != null &&
                  (_minor(refund['remainingPrincipal'], zero: true) +
                          _minor(refund['remainingFee'], zero: true) >
                      0))
                'refund',
            ],
    };
  }

  Json preview(String method, Json p) {
    final input = Map<String, dynamic>.of(p);
    if (method == 'refunds.preview') input['type'] = 'refund';
    if ((method == 'refunds.preview') != (input['type'] == 'refund')) {
      _invalid('type', '退款请使用退款接口');
    }
    final id = _id('pv');
    final result = _validate(input);
    previews.removeWhere((_, v) => v.expiry.isBefore(DateTime.now()));
    if (previews.length >= 128) previews.remove(previews.keys.first);
    previews[id] = (
      expiry: DateTime.now().add(const Duration(minutes: 10)),
      draft: input,
      result: result,
    );
    return {...result, 'previewId': id};
  }

  Json _validate(Json p) {
    final old = p['id'] == null ? null : tx(_req(p, 'id'));
    if (old != null) {
      _checkVersion(p, old['version'] as int);
      if (old['deleted'] == 1 ||
          old['kind'] == 'refund' ||
          p['type'] == 'refund') {
        _fail('NOT_EDITABLE', '该记录不可编辑');
      }
      _checkChildren(old['id'] as String);
    }
    final planned = plan(p);
    final result = planned.result();
    // Simulate the exact write (including historical prepaid balances).
    db.execute('SAVEPOINT simulate');
    try {
      _save(old, planned);
    } finally {
      db.execute('ROLLBACK TO simulate');
      db.execute('RELEASE simulate');
    }
    return result;
  }

  Json commit(String method, Json p) {
    final pv = previews[_req(p, 'previewId')];
    if (pv == null || pv.expiry.isBefore(DateTime.now())) {
      _fail('PREVIEW_EXPIRED', '请重新预览');
    }
    final draft = pv.draft;
    if ((draft['type'] == 'refund') != (method == 'refunds.commit')) {
      _invalid('previewId');
    }
    if (draft['id'] != null &&
        p['expectedVersion'] != draft['expectedVersion']) {
      _invalid('expectedVersion');
    }
    if (jsonEncode(_validate(draft)) != jsonEncode(pv.result)) {
      _fail('PREVIEW_EXPIRED', '预览已变更');
    }
    final old = draft['id'] == null ? null : tx(_req(draft, 'id'));
    final saved = _save(old, plan(draft));
    return _receipt(saved, old, p);
  }

  Json adjust(Json p) {
    final saved = _save(null, plan({...p, 'type': 'adjustment'}));
    return _receipt(saved, null, p);
  }

  void _checkChildren(String id) {
    final deps = rows(
      'SELECT id FROM transactions WHERE parent=? AND deleted=0',
      [id],
    );
    if (deps.isNotEmpty) {
      _fail('DEPENDENT_RECORDS', '请先处理关联退款', {
        'ids': deps.map((d) => d['id']).toList(),
      });
    }
  }

  // A backdated change must not leave the prepaid account negative at any point.
  void _checkBalances(Iterable<String> ids) {
    for (final id in ids.toSet()) {
      final a = one(
        'SELECT a.opening,w.prepaid FROM accounts a JOIN wallets w ON a.wallet=w.id WHERE a.id=?',
        [id],
      );
      if (a['prepaid'] != 1) continue;
      final bad = rows(
        '''SELECT * FROM (
        SELECT t.id,? + SUM(e.delta) OVER (ORDER BY t.utc_us,t.rowid ROWS UNBOUNDED PRECEDING) balance
        FROM wallet_entries e JOIN transactions t ON e.tx=t.id
        WHERE e.account=? AND t.deleted=0
      ) WHERE balance<0 LIMIT 1''',
        [a['opening'], id],
      );
      if (bad.isNotEmpty) {
        _fail('INSUFFICIENT_PREPAID', '商家余额不足或后续已有消费', {
          'accountId': id,
          'shortfall': _money(-(bad.first['balance'] as int)),
        });
      }
    }
  }

  List<String> _accounts(String id) => rows(
    'SELECT account FROM wallet_entries WHERE tx=? ORDER BY rowid',
    [id],
  ).map((r) => r['account'] as String).toList();

  String _save(Json? old, _Plan r) {
    final d = Json.of(r.draft);
    final id = old?['id'] as String? ?? _id('tx');
    final prior = old == null ? <String>[] : _accounts(id);
    final stamp = _req(d, 'occurredAt');
    if (d['originalId'] != null) {
      d['_origin'] = tx(_req(d, 'originalId'))['draft'];
    }
    db.execute(
      '''INSERT INTO transactions VALUES(?,?,0,?,?,?,?,?,?,?,?)
      ON CONFLICT(id) DO UPDATE SET version=excluded.version,deleted=0,kind=excluded.kind,
      business_day=excluded.business_day,utc_us=excluded.utc_us,parent=excluded.parent,
      draft=excluded.draft,principal=excluded.principal,fee=excluded.fee,modified_at=excluded.modified_at''',
      [
        id,
        (old?['version'] ?? 0) + 1,
        d['type'],
        stamp.substring(0, 10),
        _timestamp(stamp).microsecondsSinceEpoch,
        d['originalId'],
        jsonEncode(d),
        r.principal,
        r.fee,
        now,
      ],
    );
    db.execute('DELETE FROM wallet_entries WHERE tx=?', [id]);
    db.execute('DELETE FROM report_items WHERE tx=?', [id]);
    for (final e in r.deltas.entries) {
      db.execute('INSERT INTO wallet_entries VALUES(?,?,?)', [
        id,
        e.key,
        e.value,
      ]);
    }
    for (final i in r.items) {
      db.execute('INSERT INTO report_items VALUES(?,?,?,?,?)', [
        id,
        i.view,
        i.category,
        i.kind,
        i.amount,
      ]);
    }
    _checkBalances([...prior, ...r.deltas.keys]);
    return id;
  }

  Json _receipt(String id, Json? old, Json p) {
    final result = detail(id);
    final affected = (result['affectedAccountIds'] as List)
        .cast<String>()
        .toSet();
    if (old != null) {
      final d = _decode(old['draft']);
      for (final k in ['accountId', 'fromAccountId', 'toAccountId']) {
        if (d[k] != null) affected.add(d[k] as String);
      }
    }
    previous = old;
    return {
      ...result,
      'affectedAccountIds': affected.toList(),
      'undoOperationId': p['operationId'],
    };
  }

  Json change(String method, Json p) {
    final undo = method == 'operations.undo';
    Json? target;
    late final String id;
    int? version;
    if (undo) {
      final op = one('SELECT * FROM operations WHERE id=?', [
        _req(p, 'undoOperationId'),
      ]);
      final response = _decode(op['response']);
      if (response['undoOperationId'] == null) {
        _fail('NOT_EDITABLE', '只支持撤销交易操作');
      }
      id = response['id'] as String;
      version = response['version'] as int;
      if (op['previous'] != null) target = _decode(op['previous']);
    } else {
      id = _req(p, 'id');
    }
    final old = tx(id);
    _checkVersion(
      undo ? {'expectedVersion': version} : p,
      old['version'] as int,
    );
    _checkChildren(id);
    final deleting = undo
        ? target == null || target['deleted'] == 1
        : method == 'transactions.delete';
    if (deleting) {
      if (old['deleted'] == 1) _fail('NOT_EDITABLE', '交易已在回收站');
      db.execute(
        'UPDATE transactions SET deleted=1,version=version+1,modified_at=? WHERE id=?',
        [now, id],
      );
      _checkBalances(_accounts(id));
    } else {
      if (!undo && old['deleted'] != 1) _fail('NOT_EDITABLE', '只能恢复已删除的交易');
      final d = _decode((target ?? old)['draft']);
      if (d['originalId'] != null &&
          tx(_req(d, 'originalId'))['draft'] != d['_origin']) {
        _fail('DEPENDENT_RECORDS', '原交易已修改，无法直接恢复退款');
      }
      _save(old, plan(d, historical: true));
    }
    return _receipt(id, old, p);
  }
}
