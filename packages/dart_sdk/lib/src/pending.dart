part of '../easy_ledger.dart';

extension _Pending on _Store {
  Json _pendingView(Json row) {
    final d = _decode(row['draft']);
    final open = row['state'] == 'pending';
    return {
      ...d,
      'id': row['id'],
      'version': row['version'],
      'status': row['state'],
      'ledgerId': row['ledger'] ?? d['ledgerId'] ?? 'ledger_daily',
      'displayTitle': displayTitle(d),
      'modifiedAt': row['modified_at'],
      if (!open && row['posted'] != null) ...{
        'transactionId': row['posted'],
        if (row['txVersion'] != null) 'transactionVersion': row['txVersion'],
        'transactionStatus': row['deleted'] == 1 ? 'deleted' : 'posted',
        'paid': _money(row['principal'] as int),
        'settledAt': _decode(row['postedDraft'])['occurredAt'],
        'difference': row['estimate'] == null
            ? null
            : _money((row['principal'] as int) - (row['estimate'] as int)),
      },
      'allowedActions': open
          ? [
              'update',
              'cancel',
              'settle',
              if (d['originalMoney'] != null &&
                  d['originalMoney']['currency'] != 'CNY')
                'refreshRate',
            ]
          : [
              if (row['state'] == 'settled' &&
                  row['posted'] != null &&
                  row['deleted'] == 0 &&
                  ((row['childRefundCount'] as num?) ?? 0) == 0 &&
                  ((row['occCount'] as num?) ?? 0) == 0)
                'unsettle',
            ],
    };
  }

  static const _select =
      '''SELECT h.*,t.deleted,t.principal,t.version AS txVersion,t.draft AS postedDraft,
      (SELECT COUNT(*) FROM transactions r WHERE r.parent=h.posted AND r.deleted=0) AS childRefundCount,
      (SELECT COUNT(*) FROM schedule_occurrences o WHERE o.tx=h.posted) AS occCount
      FROM pending h LEFT JOIN transactions t ON t.id=h.posted''';
  Json pendingDetail(String id) =>
      _pendingView(one('$_select WHERE h.id=?', [id]));

  Json pendingList(String method, Json p) {
    final summary = method == 'pending.summary';
    final state = p['status'] ?? 'pending';
    if (!['pending', 'settled', 'cancelled', 'all'].contains(state) ||
        summary && state != 'pending') {
      _invalid('status');
    }
    final filters = <String>[];
    final args = <Object?>[];
    if (state != 'all') {
      filters.add('h.state=?');
      args.add(state);
    }
    if (p['fromAccountId'] != null) {
      filters.add('h.account=?');
      args.add(_req(p, 'fromAccountId'));
    }
    if (p['ledgerId'] != null && p['ledgerId'] != 'all') {
      filters.add('h.ledger=?');
      args.add(_req(p, 'ledgerId'));
    }
    final where = filters.isEmpty ? '' : 'WHERE ${filters.join(" AND ")}';
    final list = rows(
      '$_select $where ORDER BY h.ordered_us DESC,h.rowid DESC',
      args,
    );
    if (!summary) {
      return {
        'items': list.map(_pendingView).toList(),
        'totalCount': list.length,
      };
    }
    final unpriced = <Json>[];
    var held = 0;
    for (final row in list) {
      if (row['estimate'] == null) {
        unpriced.add({
          'id': row['id'],
          'originalMoney': _decode(row['draft'])['originalMoney'],
        });
      } else {
        held += row['estimate'] as int;
      }
    }
    return {
      'pendingCount': list.length,
      'pendingAmount': _money(held),
      'unpricedPendingCount': unpriced.length,
      'availableComplete': unpriced.isEmpty,
      'unpriced': unpriced,
    };
  }

  Json _openPending(Json p) {
    final record = pendingDetail(_req(p, 'id'));
    _checkVersion(p, record['version'] as int);
    if (record['status'] != 'pending') _fail('PENDING_CLOSED', '这笔待扣款已处理');
    return record;
  }

  Json changePending(String method, Json p) {
    if (method == 'pending.reopen') {
      final record = pendingDetail(_req(p, 'id'));
      _checkVersion(p, record['version'] as int);
      if (record['status'] != 'cancelled') {
        _fail('NOT_EDITABLE', '只能恢复已取消的待扣款');
      }
      db.execute(
        "UPDATE pending SET state='pending',version=version+1,modified_at=? WHERE id=?",
        [now, record['id']],
      );
      return pendingDetail(record['id'] as String);
    }
    final create = method == 'pending.create';
    final refresh = method == 'pending.refreshRate';
    if (create && p['id'] != null) _invalid('id');
    final old = create ? <String, dynamic>{} : _openPending(p);
    final id = create ? _id('tx') : old['id'] as String;
    if (method == 'pending.cancel') {
      db.execute(
        "UPDATE pending SET state='cancelled',version=version+1,modified_at=? WHERE id=?",
        [now, id],
      );
      return pendingDetail(id);
    }
    for (final key in p.keys) {
      if (![
        'id',
        'operationId',
        'expectedVersion',
        'rate',
        if (!refresh) ...[
          'originalMoney',
          'estimatedPaid',
          'unpriced',
          'fromAccountId',
          'categoryId',
          'ledgerId',
          'note',
          'orderedAt',
        ],
      ].contains(key)) {
        _invalid(key);
      }
    }
    final data = {...old, ...p};
    final account = _req(data, 'fromAccountId');
    final category = _req(data, 'categoryId');
    final ordered = _req(data, 'orderedAt');
    final stamp = _timestamp(ordered);
    final day = ordered.substring(0, 10);
    if (day.compareTo(today) > 0) _invalid('orderedAt', '下单日期不能晚于今天');
    if (_account(account, day)['prepaid'] == 1) {
      _invalid('fromAccountId', '待扣款需使用普通资金账户');
    }
    final ledgerId = (data['ledgerId'] as String?) ?? 'ledger_daily';
    _ledgerCheck(ledgerId);
    _categoryCheck(category, 'expense');
    final d = <String, dynamic>{
      'orderedAt': ordered,
      'categoryId': category,
      'fromAccountId': account,
      'ledgerId': ledgerId,
      if (data['note'] != null) 'note': (data['note'] as String).trim(),
    };
    final original = data['originalMoney'] == null
        ? null
        : _original(data['originalMoney']);
    d['originalMoney'] = original;
    final reprice =
        create ||
        refresh ||
        (old['quote']?['fetchedAt'] != null && old['orderedAt'] != ordered) ||
        p.containsKey('estimatedPaid') ||
        p.containsKey('rate') ||
        p.containsKey('unpriced') ||
        jsonEncode(original) != jsonEncode(old['originalMoney']);
    int? estimate;
    if (!reprice) {
      if (old['estimatedPaid'] != null) estimate = _minor(old['estimatedPaid']);
      d['quote'] = old['quote'];
    } else if (p['estimatedPaid'] != null) {
      if (p['rate'] != null || p['unpriced'] == true) _invalid('estimatedPaid');
      estimate = _minor(p['estimatedPaid']);
      d['quote'] = null;
    } else {
      if (original == null || refresh && original['currency'] == 'CNY') {
        _invalid('originalMoney', '请填写预计扣款或原币标价');
      }
      final price = _price(
        original,
        refresh ? today : day,
        rate: p['rate'] as String?,
        unpriced: p['unpriced'] == true,
      );
      if (refresh && price.cents == null) {
        _fail('RATE_REQUIRED', '没有可用汇率，已保留原估算');
      }
      estimate = price.cents;
      d['quote'] = price.quote;
    }
    d['estimatedPaid'] = estimate == null ? null : _money(estimate);
    if (create) {
      db.execute(
        """INSERT INTO pending(id,version,state,account,category,ordered_us,draft,estimate,modified_at,ledger)
        VALUES(?,1,'pending',?,?,?,?,?,?,?)""",
        [
          id,
          account,
          category,
          stamp.microsecondsSinceEpoch,
          jsonEncode(d),
          estimate,
          now,
          ledgerId,
        ],
      );
    } else {
      db.execute(
        """UPDATE pending SET version=version+1,account=?,category=?,ordered_us=?,draft=?,estimate=?,modified_at=?,ledger=?
        WHERE id=?""",
        [
          account,
          category,
          stamp.microsecondsSinceEpoch,
          jsonEncode(d),
          estimate,
          now,
          ledgerId,
          id,
        ],
      );
    }
    return pendingDetail(id);
  }

  Json settle(String method, Json p) {
    final commit = method == 'pending.settle';
    final pv = commit ? previews[_req(p, 'previewId')] : null;
    if (commit && (pv == null || pv.expiry.isBefore(DateTime.now()))) {
      _fail('PREVIEW_EXPIRED', '请重新预览');
    }
    if (commit && pv!.draft['_pending'] != true) _invalid('previewId');
    final h = _openPending(p);
    final id = h['id'] as String;
    if (commit &&
        (pv!.draft['id'] != id ||
            pv.draft['expectedVersion'] != h['version'])) {
      _invalid('previewId');
    }
    for (final key in p.keys) {
      if (![
        'id',
        'expectedVersion',
        if (commit) ...[
          'operationId',
          'previewId',
        ] else ...[
          'paid',
          'settledAt',
        ],
      ].contains(key)) {
        _invalid(key);
      }
    }
    final input = pv?.draft ?? p;
    final at = _req(input, 'settledAt');
    if (_timestamp(at).isBefore(_timestamp(h['orderedAt'] as String))) {
      _invalid('settledAt', '实扣时间不能早于下单时间');
    }
    final money = input['paid'] ?? h['estimatedPaid'];
    if (money == null) _invalid('paid', '请输入银行实际扣款金额');
    final paid = _minor(money);
    final r = plan({
      'type': 'expense',
      'occurredAt': at,
      'ledgerId': h['ledgerId'] ?? 'ledger_daily',
      'fromAccountId': h['fromAccountId'],
      'categoryId': h['categoryId'],
      'note': h['note'],
      'paid': _money(paid),
      'originalMoney': h['originalMoney'],
    });
    final result = {
      ...r.result(),
      'pendingId': id,
      'estimatedPaid': h['estimatedPaid'],
      'difference': h['estimatedPaid'] == null
          ? null
          : _money(paid - _minor(h['estimatedPaid'])),
    };
    if (!commit) return _remember({...p, '_pending': true}, result);
    if (jsonEncode(pv!.result) != jsonEncode(result)) {
      _fail('PREVIEW_EXPIRED', '扣款信息已变更');
    }
    // The same transaction atomically replaces the reservation, including its ID.
    final oldPendingRow = one('SELECT * FROM pending WHERE id=?', [id]);
    _save(null, r, pendingId: id);
    db.execute(
      "UPDATE pending SET state='settled',posted=id,version=version+1,modified_at=? WHERE id=?",
      [now, id],
    );
    previous = {
      'kind': 'settlePending',
      'pending': oldPendingRow,
      'txId': id,
      'txAfterVersion': 1,
    };
    return {
      ...detail(id),
      'pending': pendingDetail(id),
      'undoOperationId': p['operationId'],
    };
  }

  Json convertToPending(Json p) {
    const allowedKeys = {
      'id',
      'expectedVersion',
      'operationId',
      'fromAccountId',
      'categoryId',
      'ledgerId',
      'orderedAt',
      'note',
      'originalMoney',
      'estimatedPaid',
      'rate',
      'unpriced',
    };
    for (final key in p.keys) {
      if (!allowedKeys.contains(key)) _invalid(key);
    }
    final id = _req(p, 'id');
    final old = tx(id);
    _checkVersion(p, old['version'] as int);
    if (old['deleted'] == 1) _fail('NOT_EDITABLE', '已删除的交易不能转为待扣款');
    if (old['kind'] != 'expense') _fail('NOT_EDITABLE', '仅普通支出交易可转为待扣款');
    _checkChildren(id);
    if (rows('SELECT 1 FROM schedule_occurrences WHERE tx=? LIMIT 1', [
      id,
    ]).isNotEmpty) {
      _fail('NOT_EDITABLE', '关联周期计划的交易不能转为待扣款');
    }
    final txDraft = _decode(old['draft']);
    final origSettleCur =
        (txDraft['settleCurrency'] as String?)?.toUpperCase() ?? 'CNY';
    if (origSettleCur != 'CNY' ||
        rows('SELECT 1 FROM wallet_pocket_entries WHERE tx=? LIMIT 1', [
          id,
        ]).isNotEmpty) {
      _fail('NOT_EDITABLE', '外币原币直扣交易暂不支持转为待扣款');
    }

    final existingPending = rows(
      'SELECT * FROM pending WHERE id=?',
      [id],
    ).firstOrNull;
    final hasOverrides = const {
      'fromAccountId',
      'categoryId',
      'ledgerId',
      'orderedAt',
      'note',
      'originalMoney',
      'estimatedPaid',
      'rate',
      'unpriced',
    }.any(p.containsKey);

    late final String account;
    late final String category;
    late final String ledgerId;
    late final int orderedUs;
    late final Json pendingDraft;
    int? estimate;

    if (!hasOverrides &&
        existingPending != null &&
        existingPending['state'] == 'settled') {
      final origPendingDraft = _decode(existingPending['draft']);
      account = (existingPending['account'] as String?) ??
          _req(txDraft, 'fromAccountId');
      category = (txDraft['categoryId'] as String?) ??
          (existingPending['category'] as String);
      ledgerId = (old['ledger'] as String?) ??
          (existingPending['ledger'] as String?) ??
          'ledger_daily';
      orderedUs = existingPending['ordered_us'] as int;
      estimate = existingPending['estimate'] as int?;
      pendingDraft = Json.of(origPendingDraft);
      pendingDraft['fromAccountId'] = account;
      pendingDraft['categoryId'] = category;
      pendingDraft['ledgerId'] = ledgerId;
      final latestNote = (txDraft['note'] as String?)?.trim();
      if (latestNote != null && latestNote.isNotEmpty) {
        pendingDraft['note'] = latestNote;
      } else {
        pendingDraft.remove('note');
      }
      _ledgerCheck(ledgerId);
      _categoryCheck(category, 'expense');
      if (_account(account, (pendingDraft['orderedAt'] as String).substring(0, 10))['prepaid'] ==
          1) {
        _invalid('fromAccountId', '待扣款需使用普通资金账户');
      }
    } else {
      final existingDraft = existingPending == null
          ? null
          : _decode(existingPending['draft']);
      final rawAccount = p.containsKey('fromAccountId')
          ? p['fromAccountId']
          : txDraft['fromAccountId'];
      if (rawAccount is! String || rawAccount.trim().isEmpty) {
        _invalid('fromAccountId', '待扣款需关联普通资金账户');
      }
      account = rawAccount.trim();
      final rawCategory = p.containsKey('categoryId')
          ? p['categoryId']
          : txDraft['categoryId'];
      if (rawCategory is! String || rawCategory.trim().isEmpty) {
        _invalid('categoryId', '请选择支出分类');
      }
      category = rawCategory.trim();
      final rawOrdered = p.containsKey('orderedAt')
          ? p['orderedAt']
          : (existingDraft?['orderedAt'] ?? txDraft['occurredAt']);
      if (rawOrdered is! String || rawOrdered.trim().isEmpty) {
        _invalid('orderedAt', '缺少下单时间');
      }
      final ordered = rawOrdered.trim();
      final stamp = _timestamp(ordered);
      final day = ordered.substring(0, 10);
      if (day.compareTo(today) > 0) _invalid('orderedAt', '下单日期不能晚于今天');
      if (_account(account, day)['prepaid'] == 1) {
        _invalid('fromAccountId', '待扣款需使用普通资金账户');
      }
      ledgerId = (p['ledgerId'] as String?)?.trim().isNotEmpty == true
          ? (p['ledgerId'] as String).trim()
          : ((old['ledger'] as String?) ??
              (txDraft['ledgerId'] as String?) ??
              'ledger_daily');
      _ledgerCheck(ledgerId);
      _categoryCheck(category, 'expense');
      orderedUs = stamp.microsecondsSinceEpoch;

      final rawNote = p.containsKey('note') ? p['note'] : txDraft['note'];
      final noteTrim = rawNote is String ? rawNote.trim() : '';
      final d = <String, dynamic>{
        'orderedAt': ordered,
        'categoryId': category,
        'fromAccountId': account,
        'ledgerId': ledgerId,
        if (noteTrim.isNotEmpty) 'note': noteTrim,
      };
      final rawOriginal = p.containsKey('originalMoney')
          ? p['originalMoney']
          : txDraft['originalMoney'];
      final original = rawOriginal == null ? null : _original(rawOriginal);
      d['originalMoney'] = original;

      final hasPricingOverride = const {
        'originalMoney',
        'estimatedPaid',
        'rate',
        'unpriced',
      }.any(p.containsKey);

      if (!hasPricingOverride &&
          existingPending != null &&
          existingPending['state'] == 'settled') {
        estimate = existingPending['estimate'] as int?;
        d['originalMoney'] = existingDraft?['originalMoney'];
        d['quote'] = existingDraft?['quote'];
        d['estimatedPaid'] = estimate == null ? null : _money(estimate);
      } else if (!hasPricingOverride) {
        estimate = old['principal'] as int;
        d['estimatedPaid'] = _money(estimate);
        final fx = txDraft['fx'];
        d['quote'] =
            (fx is Map && fx['source'] != 'actual') ? Map<String, dynamic>.from(fx) : null;
      } else if (p['estimatedPaid'] != null) {
        if (p['rate'] != null || p['unpriced'] == true) {
          _invalid('estimatedPaid');
        }
        estimate = _minor(p['estimatedPaid']);
        d['quote'] = null;
        d['estimatedPaid'] = _money(estimate);
      } else if (p['unpriced'] == true || p['rate'] != null || original != null) {
        if (original == null) {
          _invalid('originalMoney', '请填写预计扣款或原币标价');
        }
        final price = _price(
          original,
          day,
          rate: p['rate'] as String?,
          unpriced: p['unpriced'] == true,
        );
        estimate = price.cents;
        d['quote'] = price.quote;
        d['estimatedPaid'] = estimate == null ? null : _money(estimate);
      } else {
        estimate = old['principal'] as int;
        d['quote'] = null;
        d['estimatedPaid'] = _money(estimate);
      }
      pendingDraft = d;
    }

    final txSnap = _snapshotPurgeTx(id);
    final nextPendingVer = existingPending == null
        ? 1
        : (existingPending['version'] as int) + 1;
    previous = {
      'kind': 'convertToPending',
      'tx': txSnap,
      'hadPending': existingPending != null,
      'pendingAfterVersion': nextPendingVer,
    };

    final affectedAccounts = _accounts(id);
    final affectedPockets = _pockets(id);
    // Clear pending.posted FK before deleting the transaction row.
    if (existingPending != null) {
      db.execute(
        '''UPDATE pending SET state='pending',posted=NULL,version=?,
        account=?,category=?,ordered_us=?,draft=?,estimate=?,modified_at=?,ledger=?
        WHERE id=?''',
        [
          nextPendingVer,
          account,
          category,
          orderedUs,
          jsonEncode(pendingDraft),
          estimate,
          now,
          ledgerId,
          id,
        ],
      );
    }
    db.execute('DELETE FROM wallet_entries WHERE tx=?', [id]);
    db.execute('DELETE FROM wallet_pocket_entries WHERE tx=?', [id]);
    db.execute('DELETE FROM report_items WHERE tx=?', [id]);
    db.execute('DELETE FROM transaction_ledgers WHERE tx=?', [id]);
    db.execute('DELETE FROM csv_imports WHERE tx=?', [id]);
    db.execute('DELETE FROM transactions WHERE id=?', [id]);
    if (existingPending == null) {
      db.execute(
        '''INSERT INTO pending(id,version,state,account,category,ordered_us,draft,estimate,modified_at,posted,ledger)
        VALUES(?,1,'pending',?,?,?,?,?,?,NULL,?)''',
        [
          id,
          account,
          category,
          orderedUs,
          jsonEncode(pendingDraft),
          estimate,
          now,
          ledgerId,
        ],
      );
    }
    _checkBalances(affectedAccounts);
    _checkPrepaidPockets(affectedPockets);
    return {
      ...pendingDetail(id),
      'convertedFromTransactionId': id,
      'undoOperationId': p['operationId'],
    };
  }
}
