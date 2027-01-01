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
      if (draft['originalMoney'] != null) 'originalMoney': draft['originalMoney'],
    };
  }

  Json detail(String id, {bool withRefunds = false}) {
    final t = tx(id);
    final occurrenceRow = rows(
      '''SELECT o.id AS occurrenceId,o.schedule_id AS scheduleId,
      s.id AS subscriptionId,sc.name AS scheduleName
      FROM schedule_occurrences o
      LEFT JOIN subscriptions s ON s.schedule_id=o.schedule_id
      LEFT JOIN schedules sc ON sc.id=o.schedule_id
      WHERE o.tx=?''',
      [id],
    ).firstOrNull;
    final occurrence = occurrenceRow == null
        ? null
        : <String, dynamic>{
            'occurrenceId': occurrenceRow['occurrenceId'],
            'scheduleId': occurrenceRow['scheduleId'],
            'subscriptionId': occurrenceRow['subscriptionId'],
            if ((occurrenceRow['scheduleName'] as String?)?.trim().isNotEmpty ==
                true)
              'scheduleName': occurrenceRow['scheduleName'],
          };
    final entries = rows(
      'SELECT account,delta FROM wallet_entries WHERE tx=? ORDER BY rowid',
      [id],
    );
    final lines = rows('SELECT * FROM report_items WHERE tx=?', [id]);
    final links = _linkedLedgerIds(id, excludePrimary: t['ledger'] as String?);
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
    final settlement = rows(
      'SELECT draft,estimate FROM pending WHERE posted=?',
      [id],
    ).firstOrNull;
    final pocketEntries = rows(
      'SELECT pe.wallet,pe.currency,pe.delta,c.digits FROM wallet_pocket_entries pe JOIN currencies c ON c.code=pe.currency WHERE pe.tx=? ORDER BY pe.rowid',
      [id],
    );
    final canConvertToPending =
        !deleted &&
        !locked &&
        kind == 'expense' &&
        draft['fromAccountId'] != null &&
        occurrence == null &&
        ((draft['settleCurrency'] as String?)?.toUpperCase() ?? 'CNY') ==
            'CNY' &&
        pocketEntries.isEmpty &&
        (rows(
              'SELECT w.prepaid FROM accounts a JOIN wallets w ON a.wallet=w.id WHERE a.id=?',
              [draft['fromAccountId']],
            ).firstOrNull?['prepaid'] !=
            1);
    int total(String v, String k) => lines
        .where((r) => r['view'] == v && r['kind'] == k)
        .fold(0, (n, r) => n + (r['amount'] as int));
    return {
      'id': id,
      'version': t['version'],
      'type': kind,
      'draft': draft,
      'displayTitle': displayTitle(
        draft,
        scheduleName: occurrence?['scheduleName'] as String?,
      ),
      ...?occurrence,
      if (settlement != null)
        'settlement': {
          ..._decode(settlement['draft']),
          'difference': settlement['estimate'] == null
              ? null
              : _money(
                  (t['principal'] as int) - (settlement['estimate'] as int),
                ),
        },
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
      if (draft['paymentChannelId'] != null)
        'paymentChannelId': draft['paymentChannelId'],
      'pocketChanges': [
        for (final pe in pocketEntries)
          {
            'walletId': pe['wallet'],
            'currency': pe['currency'],
            'delta': _moneyCurrency(
              (pe['delta'] as num).toInt(),
              pe['currency'] as String,
              (pe['digits'] as num).toInt(),
            ),
          },
      ],
      'affectedAccountIds': entries.map((e) => e['account']).toList(),
      'ledgerId': t['ledger'] ?? 'ledger_daily',
      'linkedLedgerIds': links,
      'affectedLedgerIds': [t['ledger'] ?? 'ledger_daily', ...links],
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
              if (canConvertToPending) 'convertToPending',
            ],
    };
  }

  /// Batched equivalent of [detail] for list/search pages (eliminates N+1 SQL queries).
  Map<String, Json> _batchDetails(List<String> ids) {
    if (ids.isEmpty) return const {};
    final ph = List.filled(ids.length, '?').join(',');
    final txRows = {
      for (final r in rows('SELECT * FROM transactions WHERE id IN ($ph)', ids))
        r['id'] as String: r,
    };
    final occByTx = <String, Json>{};
    for (final r in rows(
      '''SELECT o.tx,o.id AS occurrenceId,o.schedule_id AS scheduleId,
      s.id AS subscriptionId,sc.name AS scheduleName
      FROM schedule_occurrences o
      LEFT JOIN subscriptions s ON s.schedule_id=o.schedule_id
      LEFT JOIN schedules sc ON sc.id=o.schedule_id
      WHERE o.tx IN ($ph)''',
      ids,
    )) {
      occByTx[r['tx'] as String] = {
        'occurrenceId': r['occurrenceId'],
        'scheduleId': r['scheduleId'],
        'subscriptionId': r['subscriptionId'],
        if ((r['scheduleName'] as String?)?.trim().isNotEmpty == true)
          'scheduleName': r['scheduleName'],
      };
    }
    final entriesByTx = <String, List<Json>>{};
    for (final r in rows(
      'SELECT tx,account,delta FROM wallet_entries WHERE tx IN ($ph) ORDER BY rowid',
      ids,
    )) {
      (entriesByTx[r['tx'] as String] ??= []).add(r);
    }
    final pocketsByTx = <String, List<Json>>{};
    for (final r in rows(
      'SELECT pe.tx,pe.wallet,pe.currency,pe.delta,c.digits FROM wallet_pocket_entries pe JOIN currencies c ON c.code=pe.currency WHERE pe.tx IN ($ph) ORDER BY pe.rowid',
      ids,
    )) {
      (pocketsByTx[r['tx'] as String] ??= []).add(r);
    }
    final linesByTx = <String, List<Json>>{};
    for (final r in rows(
      'SELECT tx,view,kind,amount FROM report_items WHERE tx IN ($ph)',
      ids,
    )) {
      (linesByTx[r['tx'] as String] ??= []).add(r);
    }
    final linksByTx = <String, List<String>>{};
    for (final r in rows(
      'SELECT tx,ledger FROM transaction_ledgers WHERE tx IN ($ph) AND is_primary=0 ORDER BY ledger',
      ids,
    )) {
      (linksByTx[r['tx'] as String] ??= []).add(r['ledger'] as String);
    }
    final childRefundsByTx = <String, Json>{};
    for (final r in rows(
      '''SELECT parent,COALESCE(SUM(principal),0) AS p,COALESCE(SUM(fee),0) AS f,COUNT(*) AS cnt
      FROM transactions WHERE parent IN ($ph) AND deleted=0 GROUP BY parent''',
      ids,
    )) {
      childRefundsByTx[r['parent'] as String] = r;
    }
    final pendingByTx = <String, Json>{};
    for (final r in rows(
      'SELECT posted,draft,estimate FROM pending WHERE posted IN ($ph)',
      ids,
    )) {
      pendingByTx[r['posted'] as String] = r;
    }
    final catNames = {
      for (final c in rows('SELECT id,name FROM categories'))
        c['id'] as String: c['name'] as String,
    };
    final prepaidAccounts = {
      for (final r in rows(
        'SELECT a.id FROM accounts a JOIN wallets w ON a.wallet=w.id WHERE w.prepaid=1',
      ))
        r['id'] as String,
    };

    String titleFor(Json draft, {String? scheduleName}) {
      final note = (draft['note'] as String?)?.trim();
      if (note != null && note.isNotEmpty) return note;
      final sched = scheduleName?.trim();
      if (sched != null && sched.isNotEmpty) return sched;
      final cid = draft['categoryId'];
      if (cid != null && catNames.containsKey(cid)) return catNames[cid]!;
      if (draft['type'] == 'transfer' &&
          draft['fromAccountId'] != null &&
          draft['fromAccountId'] == draft['toAccountId'] &&
          draft['fromCurrency'] != null &&
          draft['toCurrency'] != null &&
          draft['fromCurrency'] != draft['toCurrency']) {
        return '${draft['fromCurrency']} → ${draft['toCurrency']} 换汇';
      }
      return const {
            'transfer': '转账',
            'adjustment': '余额校正',
            'income': '收入',
            'refund': '退款',
            'merchant_topup': '余额充值',
          }[draft['type']] ??
          '支出';
    }

    final result = <String, Json>{};
    for (final id in ids) {
      final t = txRows[id];
      if (t == null) continue;
      final occurrence = occByTx[id];
      final entries = entriesByTx[id] ?? const <Json>[];
      final lines = linesByTx[id] ?? const <Json>[];
      final primaryLedger = (t['ledger'] as String?) ?? 'ledger_daily';
      final links = (linksByTx[id] ?? const <String>[])
          .where((l) => l != primaryLedger)
          .toList();
      final deleted = t['deleted'] == 1;
      final kind = t['kind'] as String;
      final childAgg = childRefundsByTx[id];
      final locked = childAgg != null && ((childAgg['cnt'] as num) > 0);
      final refundableKind = const {
        'expense',
        'prepaid_purchase',
        'merchant_topup',
      }.contains(kind);
      final usedP = (childAgg?['p'] as int?) ?? 0;
      final usedF = (childAgg?['f'] as int?) ?? 0;
      final remP = (t['principal'] as int) - usedP;
      final remF = (t['fee'] as int) - usedF;
      final draft = _decode(t['draft'])..remove('_origin');
      final settlement = pendingByTx[id];
      int total(String v, String k) => lines
          .where((r) => r['view'] == v && r['kind'] == k)
          .fold(0, (n, r) => n + (r['amount'] as int));

      final pocketRows = pocketsByTx[id] ?? const <Json>[];
      final canConvertToPending =
          !deleted &&
          !locked &&
          kind == 'expense' &&
          draft['fromAccountId'] != null &&
          !prepaidAccounts.contains(draft['fromAccountId']) &&
          occurrence == null &&
          ((draft['settleCurrency'] as String?)?.toUpperCase() ?? 'CNY') ==
              'CNY' &&
          pocketRows.isEmpty;
      result[id] = {
        'id': id,
        'version': t['version'],
        'type': kind,
        'draft': draft,
        'displayTitle': titleFor(
          draft,
          scheduleName: occurrence?['scheduleName'] as String?,
        ),
        ...?occurrence,
        if (settlement != null)
          'settlement': {
            ..._decode(settlement['draft']),
            'difference': settlement['estimate'] == null
                ? null
                : _money(
                    (t['principal'] as int) - (settlement['estimate'] as int),
                  ),
          },
        'status': deleted ? 'deleted' : 'posted',
        'syncState': 'local_only',
        'businessDate': t['business_day'],
        'modifiedAt': t['modified_at'],
        if (deleted) 'deletedAt': t['modified_at'],
        'principal': _money(t['principal'] as int),
        'feeAmount': _money(t['fee'] as int),
        'accountChanges': [
          for (final e in entries)
            {'accountId': e['account'], 'delta': _money(e['delta'] as int)},
        ],
        if (draft['paymentChannelId'] != null)
          'paymentChannelId': draft['paymentChannelId'],
        'pocketChanges': [
          for (final pe in (pocketsByTx[id] ?? const <Json>[]))
            {
              'walletId': pe['wallet'],
              'currency': pe['currency'],
              'delta': _moneyCurrency(
                (pe['delta'] as num).toInt(),
                pe['currency'] as String,
                (pe['digits'] as num).toInt(),
              ),
            },
        ],
        'affectedAccountIds': entries.map((e) => e['account']).toList(),
        'ledgerId': primaryLedger,
        'linkedLedgerIds': links,
        'affectedLedgerIds': [primaryLedger, ...links],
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
                if (!deleted && refundableKind && (remP + remF > 0)) 'refund',
                if (canConvertToPending) 'convertToPending',
              ],
      };
    }
    return result;
  }

  String displayTitle(Json draft, {String? scheduleName}) {
    final note = (draft['note'] as String?)?.trim();
    if (note != null && note.isNotEmpty) return note;
    final sched = scheduleName?.trim();
    if (sched != null && sched.isNotEmpty) return sched;
    if (draft['categoryId'] != null) {
      final name = rows('SELECT name FROM categories WHERE id=?', [
        draft['categoryId'],
      ]).firstOrNull?['name'];
      if (name != null) return name as String;
    }
    if (draft['type'] == 'transfer' &&
        draft['fromAccountId'] != null &&
        draft['fromAccountId'] == draft['toAccountId'] &&
        draft['fromCurrency'] != null &&
        draft['toCurrency'] != null &&
        draft['fromCurrency'] != draft['toCurrency']) {
      return '${draft['fromCurrency']} → ${draft['toCurrency']} 换汇';
    }
    return const {
          'transfer': '转账',
          'adjustment': '余额校正',
          'income': '收入',
          'refund': '退款',
          'merchant_topup': '余额充值',
        }[draft['type']] ??
        '支出';
  }

  Json preview(String method, Json p) {
    final input = Map<String, dynamic>.of(p);
    if (method == 'refunds.preview') input['type'] = 'refund';
    if ((method == 'refunds.preview') != (input['type'] == 'refund')) {
      _invalid('type', '退款请使用退款接口');
    }
    final result = _validate(input);
    return _remember(input, result);
  }

  Json _remember(Json input, Json result) {
    final id = _id('pv');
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
    final planned = plan(p, old: old);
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
    if (draft['_pending'] == true) _invalid('previewId');
    if (draft['_batch'] == true) _invalid('previewId', '该预览仅用于批量提交');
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
    final planned = plan(draft, old: old);
    if (p['linkedLedgerIds'] != null) {
      final commitLinks = _normalizeLinkedLedgers(
        p['linkedLedgerIds'],
        planned.draft['ledgerId'] as String,
        requireActive: true,
      );
      if (jsonEncode(commitLinks) != jsonEncode(planned.linkedLedgerIds)) {
        _invalid('linkedLedgerIds', '关联账本与预览结果不一致，请重新预览');
      }
    }
    final priorLinks = old == null ? <Json>[] : _linkRows(old['id'] as String);
    final saved = _save(old, planned);
    return _receipt(saved, old, p, previousLinks: priorLinks);
  }

  Json adjust(Json p) {
    final saved = _save(null, plan({...p, 'type': 'adjustment'}));
    return _receipt(saved, null, p, previousLinks: const []);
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

  List<String> _pockets(String id) => rows(
    'SELECT wallet,currency FROM wallet_pocket_entries WHERE tx=? ORDER BY rowid',
    [id],
  ).map((r) => '${r['wallet']}:${r['currency']}').toList();

  void _checkPrepaidPockets(Iterable<String> pocketKeys) {
    for (final pk in pocketKeys.toSet()) {
      final parts = pk.split(':');
      if (parts.length != 2) continue;
      final wid = parts[0];
      final cur = parts[1];
      final wRows = rows(
        'SELECT w.prepaid,p.opening,c.digits FROM wallets w JOIN wallet_pockets p ON p.wallet=w.id AND p.currency=? JOIN currencies c ON c.code=p.currency WHERE w.id=?',
        [cur, wid],
      );
      if (wRows.isEmpty || wRows.single['prepaid'] != 1) continue;
      final wRow = wRows.single;
      final bad = rows(
        '''SELECT * FROM (
        SELECT t.id,? + SUM(e.delta) OVER (ORDER BY t.utc_us,t.rowid ROWS UNBOUNDED PRECEDING) balance
        FROM wallet_pocket_entries e JOIN transactions t ON e.tx=t.id
        WHERE e.wallet=? AND e.currency=? AND t.deleted=0
      ) WHERE balance<0 LIMIT 1''',
        [wRow['opening'], wid, cur],
      );
      if (bad.isNotEmpty) {
        _fail('INSUFFICIENT_PREPAID', '不可提现余额不足或后续已有消费', {
          'walletId': wid,
          'currency': cur,
          'shortfall': _moneyCurrency(
            -(bad.first['balance'] as int),
            cur,
            (wRow['digits'] as num).toInt(),
          ),
        });
      }
    }
  }

  String _save(
    Json? old,
    _Plan r, {
    String? pendingId,
    List<String>? linkedLedgerIds,
  }) {
    final d = Json.of(r.draft);
    final id = old?['id'] as String? ?? pendingId ?? _id('tx');
    final prior = old == null ? <String>[] : _accounts(id);
    final priorPockets = old == null ? <String>[] : _pockets(id);
    final stamp = _req(d, 'occurredAt');
    if (d['originalId'] != null) {
      d['_origin'] = tx(_req(d, 'originalId'))['draft'];
    }
    final ledgerId = (d['ledgerId'] as String?) ?? 'ledger_daily';
    db.execute(
      '''INSERT INTO transactions(id,version,deleted,kind,business_day,utc_us,parent,draft,principal,fee,modified_at,ledger)
      VALUES(?,?,0,?,?,?,?,?,?,?,?,?)
      ON CONFLICT(id) DO UPDATE SET version=excluded.version,deleted=0,kind=excluded.kind,
      business_day=excluded.business_day,utc_us=excluded.utc_us,parent=excluded.parent,
      draft=excluded.draft,principal=excluded.principal,fee=excluded.fee,modified_at=excluded.modified_at,ledger=excluded.ledger''',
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
        ledgerId,
      ],
    );
    db.execute('DELETE FROM wallet_entries WHERE tx=?', [id]);
    db.execute('DELETE FROM wallet_pocket_entries WHERE tx=?', [id]);
    db.execute('DELETE FROM report_items WHERE tx=?', [id]);
    for (final e in r.deltas.entries) {
      db.execute('INSERT INTO wallet_entries VALUES(?,?,?)', [
        id,
        e.key,
        e.value,
      ]);
    }
    final affectedPockets = <String>{};
    for (final e in r.pocketDeltas.entries) {
      final meta = r.pocketMeta[e.key]!;
      db.execute(
        'INSERT OR IGNORE INTO wallet_pockets(wallet,currency,opening,since_day) VALUES(?,?,0,?)',
        [meta.wallet, meta.currency, stamp.substring(0, 10)],
      );
      db.execute(
        'INSERT INTO wallet_pocket_entries(tx,wallet,currency,delta) VALUES(?,?,?,?)',
        [id, meta.wallet, meta.currency, e.value],
      );
      affectedPockets.add(e.key);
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
    _writeTxLedgers(id, ledgerId, linkedLedgerIds ?? r.linkedLedgerIds);
    _checkBalances([...prior, ...r.deltas.keys]);
    _checkPrepaidPockets([...priorPockets, ...affectedPockets]);
    return id;
  }

  Json _receipt(String id, Json? old, Json p, {List<Json>? previousLinks}) {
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
    previous = old == null
        ? null
        : {...old, '_links': previousLinks ?? _linkRows(id)};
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
      final originalMethod = op['method'];
      if (originalMethod == 'transactions.setLinkedLedgers') {
        return undoSetLinkedLedgers(op);
      }
      if (originalMethod == 'ledgers.setLinkAll') return undoLinkAll(op);
      if (originalMethod == 'transactions.batchCommit') {
        return undoBatch(op);
      }
      if (originalMethod == 'transactions.purge') {
        return _undoPurgeTransaction(op);
      }
      if (originalMethod == 'wallets.purge') {
        return _undoPurgeWallet(op);
      }
      if (originalMethod == 'trash.empty') {
        return _undoEmptyTrash(op);
      }
      if (originalMethod == 'pending.settle') {
        return _undoSettlePending(op);
      }
      if (originalMethod == 'transactions.convertToPending') {
        return _undoConvertToPending(op);
      }
      if (originalMethod == 'schedules.execute' ||
          originalMethod == 'schedules.skip' ||
          originalMethod == 'schedules.matchTransaction' ||
          originalMethod == 'subscriptions.matchTransaction') {
        return _undoOccurrenceOp(op);
      }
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
    final priorLinks = _linkRows(id);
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
      final priorPockets = _pockets(id);
      db.execute(
        'UPDATE transactions SET deleted=1,version=version+1,modified_at=? WHERE id=?',
        [now, id],
      );
      _checkBalances(_accounts(id));
      _checkPrepaidPockets(priorPockets);
    } else {
      if (!undo && old['deleted'] != 1) _fail('NOT_EDITABLE', '只能恢复已删除的交易');
      final d = _decode((target ?? old)['draft']);
      if (d['originalId'] != null &&
          tx(_req(d, 'originalId'))['draft'] != d['_origin']) {
        _fail('DEPENDENT_RECORDS', '原交易已修改，无法直接恢复退款');
      }
      final historicalLinks = target != null && target['_links'] is List
          ? [
              for (final row in target['_links'] as List)
                if (row is Map && row['is_primary'] != 1)
                  row['ledger'] as String,
            ]
          : _linkedLedgerIds(
              id,
              excludePrimary: (d['ledgerId'] as String?) ?? 'ledger_daily',
            );
      _save(old, plan(d, historical: true), linkedLedgerIds: historicalLinks);
    }
    final receipt = _receipt(id, old, p, previousLinks: priorLinks);
    if (undo) {
      _syncUndo = {
        'kind': 'transactions',
        'items': [_captureUndoTransaction(id)],
      };
    }
    return receipt;
  }

  Json _captureUndoTransaction(String id) {
    final row = rows('SELECT * FROM transactions WHERE id=?', [id]).firstOrNull;
    if (row == null) return {'id': id, 'absent': true};
    final pendingRows = rows('SELECT * FROM pending WHERE posted=?', [id]);
    final csvRows = rows('SELECT * FROM csv_imports WHERE tx=?', [id]);
    return {
      'id': id,
      'deleted': row['deleted'] == 1,
      'version': row['version'],
      'draft': _decode(row['draft']),
      'linkedLedgerIds': _linkedLedgerIds(
        id,
        excludePrimary: row['ledger'] as String?,
      ),
      if (pendingRows.isNotEmpty) 'pending': pendingRows,
      if (csvRows.isNotEmpty) 'csvImports': csvRows,
    };
  }

  Json? _captureUndoWallet(String id) {
    final walletRow = rows('SELECT * FROM wallets WHERE id=?', [id]).firstOrNull;
    if (walletRow == null) return null;
    final pockets = rows('SELECT * FROM wallet_pockets WHERE wallet=?', [id]);
    return {
      'wallet': walletRow,
      'accounts': rows('SELECT * FROM accounts WHERE wallet=?', [id]),
      if (pockets.isNotEmpty) 'pockets': pockets,
    };
  }

  Json _snapshotPurgeTx(String id) {
    final row = tx(id);
    return {
      'transaction': row,
      'walletEntries': _walletEntryRows(id),
      'walletPocketEntries': rows(
        'SELECT * FROM wallet_pocket_entries WHERE tx=?',
        [id],
      ),
      'reportItems': _reportItemRows(id),
      'links': _linkRows(id),
      'pending': rows('SELECT * FROM pending WHERE posted=?', [id]),
      'csvImports': rows('SELECT * FROM csv_imports WHERE tx=?', [id]),
    };
  }

  void _restorePurgedTx(Json snap) {
    final t = _obj(snap['transaction']);
    final id = t['id'] as String;
    if (rows('SELECT 1 FROM transactions WHERE id=?', [id]).isNotEmpty) {
      _fail('VERSION_CONFLICT', '交易已存在，无法重复撤销清理', {'id': id});
    }
    db.execute(
      '''INSERT INTO transactions(id,version,deleted,kind,business_day,utc_us,parent,draft,principal,fee,modified_at,ledger)
      VALUES(?,?,?,?,?,?,?,?,?,?,?,?)''',
      [
        id,
        (t['version'] as int) + 1,
        t['deleted'],
        t['kind'],
        t['business_day'],
        t['utc_us'],
        t['parent'],
        t['draft'],
        t['principal'],
        t['fee'],
        now,
        t['ledger'] ?? 'ledger_daily',
      ],
    );
    for (final r in (snap['walletEntries'] as List? ?? const [])) {
      final m = _obj(r);
      db.execute('INSERT INTO wallet_entries(tx,account,delta) VALUES(?,?,?)', [
        id,
        m['account'],
        m['delta'],
      ]);
    }
    for (final r in (snap['walletPocketEntries'] as List? ?? const [])) {
      final m = _obj(r);
      db.execute(
        'INSERT OR IGNORE INTO wallet_pockets(wallet,currency,opening,since_day) VALUES(?,?,0,?)',
        [m['wallet'], m['currency'], t['business_day']],
      );
      db.execute(
        'INSERT INTO wallet_pocket_entries(tx,wallet,currency,delta) VALUES(?,?,?,?)',
        [id, m['wallet'], m['currency'], m['delta']],
      );
    }
    for (final r in (snap['reportItems'] as List? ?? const [])) {
      final m = _obj(r);
      db.execute(
        'INSERT INTO report_items(tx,view,category,kind,amount) VALUES(?,?,?,?,?)',
        [id, m['view'], m['category'], m['kind'], m['amount']],
      );
    }
    final links = (snap['links'] as List? ?? const []).map(_obj).toList();
    if (links.isNotEmpty) {
      _writeTxLedgerRows(id, links);
    } else {
      _writeTxLedgers(id, (t['ledger'] as String?) ?? 'ledger_daily', const []);
    }
    for (final r in (snap['pending'] as List? ?? const [])) {
      final m = _obj(r);
      db.execute(
        '''INSERT OR REPLACE INTO pending(id,version,state,account,category,ordered_us,draft,estimate,modified_at,posted,ledger)
        VALUES(?,?,?,?,?,?,?,?,?,?,?)''',
        [
          m['id'],
          m['version'],
          m['state'],
          m['account'],
          m['category'],
          m['ordered_us'],
          m['draft'],
          m['estimate'],
          m['modified_at'],
          m['posted'],
          m['ledger'] ?? 'ledger_daily',
        ],
      );
    }
    for (final r in (snap['csvImports'] as List? ?? const [])) {
      final m = _obj(r);
      db.execute('INSERT OR IGNORE INTO csv_imports(fingerprint,tx) VALUES(?,?)', [
        m['fingerprint'],
        id,
      ]);
    }
  }

  void _restorePurgedWallet(Json snap) {
    final w = _obj(snap['wallet']);
    final wid = w['id'] as String;
    if (rows('SELECT 1 FROM wallets WHERE id=?', [wid]).isNotEmpty) {
      _fail('VERSION_CONFLICT', '钱包已存在，无法重复撤销清理', {'id': wid});
    }
    db.execute(
      '''INSERT INTO wallets(id,name,version,archived,prepaid,included,meta,deleted,deleted_at)
      VALUES(?,?,?,?,?,?,?,?,?)''',
      [
        wid,
        w['name'],
        (w['version'] as int) + 1,
        w['archived'],
        w['prepaid'],
        w['included'],
        w['meta'],
        w['deleted'],
        w['deleted_at'],
      ],
    );
    for (final r in (snap['accounts'] as List? ?? const [])) {
      final a = _obj(r);
      db.execute(
        'INSERT INTO accounts(id,wallet,currency,opening,since_day) VALUES(?,?,?,?,?)',
        [a['id'], a['wallet'], a['currency'], a['opening'], a['since_day']],
      );
    }
    for (final r in (snap['pockets'] as List? ?? const [])) {
      final p = _obj(r);
      db.execute(
        'INSERT OR IGNORE INTO wallet_pockets(wallet,currency,opening,since_day) VALUES(?,?,?,?)',
        [p['wallet'], p['currency'], p['opening'], p['since_day']],
      );
    }
  }

  Json _undoPurgeTransaction(Json op) {
    final prev = _decode(op['previous']);
    if (prev['kind'] != 'purgeTransaction') _fail('INTERNAL', '交易清理快照不可用');
    final snap = _obj(prev['tx']);
    _restorePurgedTx(snap);
    final id = _obj(snap['transaction'])['id'] as String;
    _syncUndo = {
      'kind': 'transactions',
      'items': [_captureUndoTransaction(id)],
    };
    return {'undone': true, 'id': id};
  }

  Json _undoPurgeWallet(Json op) {
    final prev = _decode(op['previous']);
    if (prev['kind'] != 'purgeWallet') _fail('INTERNAL', '钱包清理快照不可用');
    _restorePurgedWallet(prev);
    final id = _obj(prev['wallet'])['id'] as String;
    final captured = _captureUndoWallet(id);
    if (captured != null) {
      _syncUndo = {
        'kind': 'restore',
        'wallets': [captured],
        'transactions': <Json>[],
      };
    }
    return {'undone': true, 'id': id};
  }

  Json _undoEmptyTrash(Json op) {
    final prev = _decode(op['previous']);
    if (prev['kind'] != 'emptyTrash') _fail('INTERNAL', '清空回收站快照不可用');
    final wallets = (prev['wallets'] as List? ?? const []).map(_obj).toList();
    final txs = (prev['transactions'] as List? ?? const []).map(_obj).toList();
    // 1. Restore wallets/accounts first so FK references from wallet_entries succeed.
    for (final w in wallets) {
      _restorePurgedWallet(w);
    }
    // 2. Restore parent transactions first, then child refunds.
    for (final t in txs) {
      if (_obj(t['transaction'])['parent'] == null) {
        _restorePurgedTx(t);
      }
    }
    for (final t in txs) {
      if (_obj(t['transaction'])['parent'] != null) {
        _restorePurgedTx(t);
      }
    }
    final restoredWalletIds = [
      for (final w in wallets) _obj(w['wallet'])['id'] as String,
    ];
    final restoredTxIds = [
      for (final t in txs)
        if (_obj(t['transaction'])['parent'] == null)
          _obj(t['transaction'])['id'] as String,
      for (final t in txs)
        if (_obj(t['transaction'])['parent'] != null)
          _obj(t['transaction'])['id'] as String,
    ];
    final restoredWalletSnapshots = <Json>[];
    for (final id in restoredWalletIds) {
      final captured = _captureUndoWallet(id);
      if (captured != null) restoredWalletSnapshots.add(captured);
    }
    _syncUndo = {
      'kind': 'restore',
      'wallets': restoredWalletSnapshots,
      'transactions': [
        for (final id in restoredTxIds) _captureUndoTransaction(id),
      ],
    };
    return {
      'undone': true,
      'restoredTransactions': txs.length,
      'restoredWallets': wallets.length,
    };
  }

  Json _undoSettlePending(Json op) {
    final prev = _decode(op['previous']);
    if (prev['kind'] != 'settlePending') _fail('INTERNAL', '实扣快照不可用');
    final id = prev['txId'] as String;
    final expectedTxVer = prev['txAfterVersion'] as int;
    final currentTx = rows('SELECT version,deleted FROM transactions WHERE id=?', [id]);
    if (currentTx.isEmpty ||
        currentTx.single['version'] as int != expectedTxVer ||
        currentTx.single['deleted'] == 1) {
      _fail('VERSION_CONFLICT', '实扣生成的交易已被后续操作修改，无法撤销实扣');
    }
    _checkChildren(id);
    final oldPending = _obj(prev['pending']);
    final currentPending = rows('SELECT version,state FROM pending WHERE id=?', [id]);
    if (currentPending.isEmpty || currentPending.single['state'] != 'settled') {
      _fail('VERSION_CONFLICT', '待扣款状态已变化，无法撤销实扣');
    }
    final affectedAccounts = _accounts(id);
    final affectedPockets = _pockets(id);
    db.execute(
      '''UPDATE pending SET state='pending',posted=NULL,version=version+1,
      account=?,category=?,ordered_us=?,draft=?,estimate=?,modified_at=?,ledger=? WHERE id=?''',
      [
        oldPending['account'],
        oldPending['category'],
        oldPending['ordered_us'],
        oldPending['draft'],
        oldPending['estimate'],
        now,
        oldPending['ledger'] ?? 'ledger_daily',
        id,
      ],
    );
    db.execute('DELETE FROM wallet_entries WHERE tx=?', [id]);
    db.execute('DELETE FROM wallet_pocket_entries WHERE tx=?', [id]);
    db.execute('DELETE FROM report_items WHERE tx=?', [id]);
    db.execute('DELETE FROM transaction_ledgers WHERE tx=?', [id]);
    db.execute('DELETE FROM transactions WHERE id=?', [id]);
    _checkBalances(affectedAccounts);
    _checkPrepaidPockets(affectedPockets);
    _syncUndo = {
      'kind': 'pending',
      'pendingId': id,
      'txId': id,
      'pending': one('SELECT * FROM pending WHERE id=?', [id]),
    };
    return {'undone': true, 'pending': pendingDetail(id)};
  }

  Json _undoConvertToPending(Json op) {
    final prev = _decode(op['previous']);
    if (prev['kind'] != 'convertToPending') {
      _fail('INTERNAL', '转待扣款快照不可用');
    }
    final snap = _obj(prev['tx']);
    final id = _obj(snap['transaction'])['id'] as String;
    final expectedPendingVer = prev['pendingAfterVersion'] as int;
    final currentPending = rows(
      'SELECT version,state FROM pending WHERE id=?',
      [id],
    );
    if (currentPending.isEmpty ||
        currentPending.single['state'] != 'pending' ||
        currentPending.single['version'] as int != expectedPendingVer) {
      _fail('VERSION_CONFLICT', '待扣款状态已变化，无法撤销转换');
    }
    final hadPending = prev['hadPending'] == true;
    if (!hadPending) {
      db.execute('DELETE FROM pending WHERE id=?', [id]);
    }
    _restorePurgedTx(snap);
    if (hadPending) {
      db.execute(
        'UPDATE pending SET version=?,modified_at=? WHERE id=?',
        [expectedPendingVer + 1, now, id],
      );
    }
    _syncUndo = {
      'kind': 'transactions',
      'items': [_captureUndoTransaction(id)],
      if (!hadPending) 'deletePendingIds': [id],
    };
    return {'undone': true, ...detail(id)};
  }

  Json _undoOccurrenceOp(Json op) {
    final prev = _decode(op['previous']);
    if (prev['kind'] != 'occurrenceOp') _fail('INTERNAL', '周期执行快照不可用');
    final key = prev['occurrenceId'] as String;
    final expectedOccVer = prev['afterVersion'] as int;
    final currOcc = rows(
      'SELECT version,tx FROM schedule_occurrences WHERE id=?',
      [key],
    );
    if (currOcc.isEmpty || currOcc.single['version'] as int != expectedOccVer) {
      _fail('VERSION_CONFLICT', '该期计划已被后续操作修改，无法撤销');
    }
    final createdTxId = prev['createdTxId'] as String?;
    final createdTxVer = prev['createdTxVersion'] as int?;
    List<String> affectedAccounts = const [];
    List<String> affectedPockets = const [];
    if (createdTxId != null) {
      final currTx = rows(
        'SELECT version,deleted FROM transactions WHERE id=?',
        [createdTxId],
      );
      if (currTx.isEmpty ||
          currTx.single['version'] as int != createdTxVer ||
          currTx.single['deleted'] == 1) {
        _fail('VERSION_CONFLICT', '该期生成的交易已被后续操作修改，无法撤销');
      }
      _checkChildren(createdTxId);
      affectedAccounts = _accounts(createdTxId);
      affectedPockets = _pockets(createdTxId);
    }
    final beforeRow = prev['beforeRow'];
    if (beforeRow == null) {
      db.execute('DELETE FROM schedule_occurrences WHERE id=?', [key]);
    } else {
      final b = _obj(beforeRow);
      db.execute(
        '''UPDATE schedule_occurrences SET state=?,draft=?,reason=?,version=?,tx=?,terms=? WHERE id=?''',
        [
          b['state'],
          b['draft'],
          b['reason'],
          expectedOccVer + 1,
          b['tx'],
          b['terms'] ?? '{}',
          key,
        ],
      );
    }
    if (createdTxId != null) {
      db.execute('DELETE FROM wallet_entries WHERE tx=?', [createdTxId]);
      db.execute('DELETE FROM wallet_pocket_entries WHERE tx=?', [createdTxId]);
      db.execute('DELETE FROM report_items WHERE tx=?', [createdTxId]);
      db.execute('DELETE FROM transaction_ledgers WHERE tx=?', [createdTxId]);
      db.execute('DELETE FROM transactions WHERE id=?', [createdTxId]);
      _checkBalances(affectedAccounts);
      _checkPrepaidPockets(affectedPockets);
    }
    _syncUndo = {
      'kind': 'occurrence',
      'occurrenceId': key,
      'occurrence': rows(
        'SELECT * FROM schedule_occurrences WHERE id=?',
        [key],
      ).firstOrNull,
      'txId': ?createdTxId,
    };
    return {'undone': true, 'occurrenceId': key};
  }

  void _purgeTxRow(String id) {
    db.execute('DELETE FROM wallet_entries WHERE tx=?', [id]);
    db.execute('DELETE FROM wallet_pocket_entries WHERE tx=?', [id]);
    db.execute('DELETE FROM report_items WHERE tx=?', [id]);
    db.execute('DELETE FROM transaction_ledgers WHERE tx=?', [id]);
    db.execute('DELETE FROM pending WHERE posted=?', [id]);
    db.execute(
      'UPDATE schedule_occurrences SET tx=NULL WHERE tx=?',
      [id],
    );
    db.execute('DELETE FROM transactions WHERE id=?', [id]);
  }

  Json purgeTransaction(Json p) {
    final id = _req(p, 'id');
    final old = tx(id);
    _checkVersion(p, old['version'] as int);
    if (old['deleted'] != 1) _fail('NOT_EDITABLE', '只能彻底删除回收站中的交易');
    final children = rows(
      'SELECT id FROM transactions WHERE parent=? LIMIT 1',
      [id],
    );
    if (children.isNotEmpty) {
      _fail('DEPENDENT_RECORDS', '请先彻底删除该笔交易关联的退款记录');
    }
    previous = {'kind': 'purgeTransaction', 'tx': _snapshotPurgeTx(id)};
    _purgeTxRow(id);
    return {'id': id, 'purged': true, 'undoOperationId': p['operationId']};
  }

  Json emptyTrash(Json p) {
    final txSnaps = <Json>[];
    final walletSnaps = <Json>[];
    // 1. Purge trashed child refunds first so parent rows have no FK blockers.
    final childTxs = rows(
      'SELECT id FROM transactions WHERE deleted=1 AND parent IS NOT NULL',
    );
    int purgedTx = 0;
    for (final row in childTxs) {
      final id = row['id'] as String;
      txSnaps.add(_snapshotPurgeTx(id));
      _purgeTxRow(id);
      purgedTx++;
    }
    final remainingTxs = rows('SELECT id FROM transactions WHERE deleted=1');
    for (final row in remainingTxs) {
      final id = row['id'] as String;
      final stillBlocked = rows(
        'SELECT 1 FROM transactions WHERE parent=? LIMIT 1',
        [id],
      ).isNotEmpty;
      if (!stillBlocked) {
        txSnaps.add(_snapshotPurgeTx(id));
        _purgeTxRow(id);
        purgedTx++;
      }
    }
    // 2. Purge trashed wallets that have zero linked records (Option A).
    final trashed = rows('$_walletQuery WHERE w.deleted=1');
    int purgedWallets = 0;
    int skippedWallets = 0;
    for (final w in trashed) {
      if (w['locked'] == 0) {
        final wid = w['id'] as String;
        walletSnaps.add({
          'wallet': one('SELECT * FROM wallets WHERE id=?', [wid]),
          'accounts': rows('SELECT * FROM accounts WHERE wallet=?', [wid]),
          'pockets': rows('SELECT * FROM wallet_pockets WHERE wallet=?', [wid]),
        });
        db.execute('DELETE FROM accounts WHERE wallet=?', [wid]);
        db.execute('DELETE FROM wallets WHERE id=?', [wid]);
        purgedWallets++;
      } else {
        skippedWallets++;
      }
    }
    if (purgedTx + purgedWallets > 0) {
      previous = {
        'kind': 'emptyTrash',
        'wallets': walletSnaps,
        'transactions': txSnaps,
      };
    }
    return {
      'purgedTransactions': purgedTx,
      'purgedWallets': purgedWallets,
      'skippedWallets': skippedWallets,
      if (purgedTx + purgedWallets > 0) 'undoOperationId': p['operationId'],
    };
  }
}
