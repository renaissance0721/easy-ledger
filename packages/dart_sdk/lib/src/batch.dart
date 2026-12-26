part of '../easy_ledger.dart';

Json _batchSkip(String id, String title, String code, String message) => {
  'id': id,
  'displayTitle': title,
  'code': code,
  'message': message,
};

extension _Batch on _Store {
  Map<String, Json> _accountBalanceInfo() => {
    for (final r in rows(
      '''SELECT a.id AS account,w.id AS walletId,w.name AS walletName,
      a.opening+COALESCE((SELECT SUM(e.delta) FROM wallet_entries e JOIN transactions t ON t.id=e.tx
      WHERE e.account=a.id AND t.deleted=0),0) AS balance
      FROM accounts a JOIN wallets w ON w.id=a.wallet''',
    ))
      r['account'] as String: {
        'walletId': r['walletId'],
        'walletName': r['walletName'],
        'balance': r['balance'] as int,
      },
  };

  String _categorySkipReason(String kind) => switch (kind) {
    'transfer' => '转账涉及多个账户，不能批量修改分类',
    'merchant_topup' => '商家充值涉及手续费或多个账户，不能直接批量修改分类',
    'prepaid_purchase' => '商家余额消费使用预付账户，不能批量修改分类',
    'refund' => '退款沿用原交易分类，不能单独修改',
    'adjustment' => '余额校正不参与收支分类',
    _ => '该交易类型不适用批量修改分类',
  };

  String _accountSkipReason(String kind) => switch (kind) {
    'transfer' => '转账涉及多个账户，不适用批量改账户',
    'merchant_topup' => '商家充值涉及多个账户，不适用批量改账户',
    'prepaid_purchase' => '商家余额消费使用预付账户，不适用普通账户批量改账户',
    'refund' => '退款账户由原交易决定，不适用批量改账户',
    'adjustment' => '余额校正不适用批量改账户',
    _ => '该交易类型不适用批量改账户',
  };

  int _applyBatchItem(
    String action,
    Json row,
    Json d, {
    String? categoryId,
    String? accountId,
    String? ledgerId,
    List<String>? targetLedgerIds,
  }) {
    final id = row['id'] as String;
    final nextVersion = (row['version'] as int) + 1;
    switch (action) {
      case 'change_category':
        d['categoryId'] = categoryId;
        db.execute('UPDATE report_items SET category=? WHERE tx=?', [
          categoryId,
          id,
        ]);
        db.execute(
          'UPDATE transactions SET draft=?,version=?,modified_at=? WHERE id=?',
          [jsonEncode(d), nextVersion, now, id],
        );
      case 'change_account':
        final kind = row['kind'] as String;
        final field = kind == 'expense' ? 'fromAccountId' : 'toAccountId';
        d[field] = accountId;
        final delta = kind == 'expense'
            ? -(row['principal'] as int)
            : row['principal'] as int;
        db.execute('DELETE FROM wallet_entries WHERE tx=?', [id]);
        db.execute(
          'INSERT INTO wallet_entries(tx,account,delta) VALUES(?,?,?)',
          [id, accountId, delta],
        );
        db.execute(
          'UPDATE transactions SET draft=?,version=?,modified_at=? WHERE id=?',
          [jsonEncode(d), nextVersion, now, id],
        );
      case 'change_ledger':
        d['ledgerId'] = ledgerId;
        final oldPrimary = row['ledger'] as String;
        final kept = _linkedLedgerIds(
          id,
          excludePrimary: oldPrimary,
        ).where((l) => l != ledgerId).toList()..sort();
        db.execute(
          'UPDATE transactions SET ledger=?,draft=?,version=?,modified_at=? WHERE id=?',
          [ledgerId, jsonEncode(d), nextVersion, now, id],
        );
        _writeTxLedgers(id, ledgerId!, kept);
      case 'link_ledgers':
        final primary = row['ledger'] as String;
        final current = _linkedLedgerIds(id, excludePrimary: primary).toSet();
        current.addAll(targetLedgerIds!);
        current.remove(primary);
        _writeTxLedgers(id, primary, current.toList()..sort());
        db.execute(
          'UPDATE transactions SET version=?,modified_at=? WHERE id=?',
          [nextVersion, now, id],
        );
      case 'unlink_ledgers':
        final primary = row['ledger'] as String;
        final current = _linkedLedgerIds(
          id,
          excludePrimary: primary,
        ).where((l) => !targetLedgerIds!.contains(l)).toList();
        _writeTxLedgers(id, primary, current);
        db.execute(
          'UPDATE transactions SET version=?,modified_at=? WHERE id=?',
          [nextVersion, now, id],
        );
      case 'delete':
        db.execute(
          'UPDATE transactions SET deleted=1,version=?,modified_at=? WHERE id=?',
          [nextVersion, now, id],
        );
        _checkBalances(_accounts(id));
    }
    return nextVersion;
  }

  /// Validate and apply a batch plan to the current transaction.
  /// Callers wrap previews in a SAVEPOINT and roll the simulated writes back.
  ({Json result, List<Json> snapshots, List<Json> locks}) _executeBatch(
    Json p,
  ) {
    const allowedKeys = {
      'action',
      'transactionIds',
      'ids',
      'filter',
      'skipInapplicable',
      'skipIneligible',
      'categoryId',
      'accountId',
      'ledgerId',
      'ledgerIds',
    };
    for (final key in p.keys) {
      if (!allowedKeys.contains(key)) _invalid(key, '不支持的字段');
    }
    final action = _req(p, 'action');
    const actions = {
      'change_category',
      'change_account',
      'change_ledger',
      'link_ledgers',
      'unlink_ledgers',
      'delete',
    };
    if (!actions.contains(action)) _invalid('action', '不支持的批量操作');
    final skipRaw =
        p['skipInapplicable'] ?? p['skipIneligible'] ?? true;
    if (skipRaw is! bool) _invalid('skipInapplicable', '必须为布尔值');

    final rawIds = p['transactionIds'] ?? p['ids'];
    if (p['transactionIds'] != null && p['ids'] != null) {
      _invalid('ids', 'transactionIds 与 ids 只能提供一个');
    }
    if (rawIds != null && p['filter'] != null) {
      _invalid('filter', 'transactionIds 与 filter 只能二选一');
    }
    final targetRows = <Json>[];
    final missingIds = <String>[];
    final locks = <Json>[];
    if (rawIds != null) {
      final ids = _stringIds(
        rawIds,
        p['transactionIds'] != null ? 'transactionIds' : 'ids',
        allowEmpty: false,
      );
      for (final id in ids) {
        final found = rows('SELECT * FROM transactions WHERE id=?', [id]);
        if (found.isEmpty) {
          missingIds.add(id);
        } else {
          targetRows.add(found.single);
          locks.add({'id': id, 'version': found.single['version'] as int});
        }
      }
    } else if (p['filter'] != null) {
      final filter = _obj(p['filter']);
      final matched = _matching(filter);
      for (final m in matched) {
        final row = tx(m['id'] as String);
        targetRows.add(row);
        locks.add({'id': row['id'], 'version': row['version'] as int});
      }
    } else {
      _invalid('transactionIds', '请指定 transactionIds 或 filter');
    }
    final totalMatched = rawIds != null
        ? locks.length + missingIds.length
        : targetRows.length;

    String? newCategoryId;
    String? categoryKind;
    if (action == 'change_category') {
      newCategoryId = _req(p, 'categoryId');
      final category = rows('SELECT * FROM categories WHERE id=?', [
        newCategoryId,
      ]);
      if (category.isEmpty) _invalid('categoryId', '分类不存在');
      if (category.single['archived'] == 1) {
        _fail('CATEGORY_ARCHIVED', '目标分类已归档');
      }
      categoryKind = category.single['kind'] as String;
    }
    String? newAccountId;
    bool targetPrepaid = false;
    String? targetSince;
    if (action == 'change_account') {
      newAccountId = _req(p, 'accountId');
      final account = rows(
        '''SELECT a.*,w.id AS walletId,w.name AS walletName,w.prepaid,w.archived,w.deleted
        FROM accounts a JOIN wallets w ON a.wallet=w.id WHERE a.id=?''',
        [newAccountId],
      );
      if (account.isEmpty) _invalid('accountId', '账户不存在');
      final a = account.single;
      if (a['deleted'] == 1) {
        _fail('ACCOUNT_ARCHIVED', '目标钱包已在回收站', {'accountId': newAccountId});
      }
      if (a['archived'] == 1) {
        _fail('ACCOUNT_ARCHIVED', '目标账户已归档', {'accountId': newAccountId});
      }
      targetPrepaid = a['prepaid'] == 1;
      targetSince = a['since_day'] as String;
    }
    String? newLedgerId;
    if (action == 'change_ledger') {
      newLedgerId = _req(p, 'ledgerId');
      final ledger = rows('SELECT * FROM ledgers WHERE id=?', [newLedgerId]);
      if (ledger.isEmpty) _invalid('ledgerId', '账本不存在');
      if (ledger.single['archived'] == 1) {
        _fail('NOT_EDITABLE', '目标账本已归档，请先恢复或切换其他账本');
      }
    }
    List<String>? targetLedgerIds;
    if (action == 'link_ledgers' || action == 'unlink_ledgers') {
      final ids = _stringIds(p['ledgerIds'], 'ledgerIds', allowEmpty: false);
      for (final l in ids) {
        final ledger = rows('SELECT archived FROM ledgers WHERE id=?', [l]);
        if (ledger.isEmpty) _invalid('ledgerIds', '账本不存在：$l');
        if (action == 'link_ledgers' && ledger.single['archived'] == 1) {
          _fail('NOT_EDITABLE', '目标账本已归档：$l', {'ledgerId': l});
        }
      }
      targetLedgerIds = ids..sort();
    }

    // Transactions with active child refunds cannot have their core draft fields
    // (category, account, primary ledger) edited or be deleted, matching single-edit
    // rules so refund reports and _origin snapshots never diverge.
    final blockedByRefund = <String>{};
    if (action == 'delete' ||
        action == 'change_category' ||
        action == 'change_account' ||
        action == 'change_ledger') {
      for (final row in targetRows) {
        if (row['deleted'] == 1) continue;
        if (rows(
          'SELECT 1 FROM transactions WHERE parent=? AND deleted=0 LIMIT 1',
          [row['id']],
        ).isNotEmpty) {
          blockedByRefund.add(row['id'] as String);
        }
      }
    }

    final beforeBalances = _accountBalanceInfo();
    final skipped = <Json>[];
    final affectedIds = <String>[];
    final snapshots = <Json>[];
    final touchedAccounts = <String>{};

    for (final row in targetRows) {
      final id = row['id'] as String;
      final d = _decode(row['draft']);
      final title = displayTitle(d);
      if (row['deleted'] == 1) {
        skipped.add(_batchSkip(id, title, 'NOT_EDITABLE', '交易已在回收站'));
        continue;
      }
      String? code;
      String? message;
      switch (action) {
        case 'change_category':
          final kind = row['kind'] as String;
          if (kind != 'expense' && kind != 'income') {
            code = 'NOT_APPLICABLE';
            message = _categorySkipReason(kind);
          } else if (blockedByRefund.contains(id)) {
            code = 'DEPENDENT_RECORDS';
            message = '存在未处理的关联退款，请先处理关联退款后再修改分类';
          } else if (categoryKind != kind) {
            code = 'CATEGORY_KIND_MISMATCH';
            message = kind == 'expense' ? '支出交易只能选择支出分类' : '收入交易只能选择收入分类';
          } else if (d['categoryId'] == newCategoryId) {
            code = 'NO_CHANGE';
            message = '已使用目标分类';
          }
        case 'change_account':
          final kind = row['kind'] as String;
          if (kind != 'expense' && kind != 'income') {
            code = 'NOT_APPLICABLE';
            message = _accountSkipReason(kind);
          } else if (blockedByRefund.contains(id)) {
            code = 'DEPENDENT_RECORDS';
            message = '存在未处理的关联退款，请先处理关联退款后再修改账户';
          } else if (rows('SELECT 1 FROM pending WHERE posted=? LIMIT 1', [
            id,
          ]).isNotEmpty) {
            code = 'NOT_EDITABLE';
            message = '已确认的待扣款只允许修改分类和备注';
          } else {
            final field = kind == 'expense' ? 'fromAccountId' : 'toAccountId';
            final sourceId = d[field];
            final sourceRows = sourceId is String
                ? rows(
                    'SELECT w.prepaid FROM accounts a JOIN wallets w ON w.id=a.wallet WHERE a.id=?',
                    [sourceId],
                  )
                : const <Json>[];
            final sourcePrepaid =
                sourceRows.isNotEmpty && sourceRows.single['prepaid'] == 1;
            if (sourcePrepaid || targetPrepaid) {
              code = 'PREPAID_ACCOUNT';
              message = '涉及商家预付账户，普通资金账户与预付账户不能混合批量改账户';
            } else if (sourceId == newAccountId) {
              code = 'NO_CHANGE';
              message = '已使用目标账户';
            } else if ((row['business_day'] as String).compareTo(targetSince!) <
                0) {
              code = 'INVALID_ARGUMENT';
              message = '交易日期早于目标账户期初日期';
            }
          }
        case 'change_ledger':
          if (row['kind'] == 'refund') {
            code = 'NOT_APPLICABLE';
            message = '退款主账本随原交易决定，不能单独修改';
          } else if (blockedByRefund.contains(id)) {
            code = 'DEPENDENT_RECORDS';
            message = '存在未处理的关联退款，请先处理关联退款后再迁移主账本';
          } else if (row['ledger'] == newLedgerId) {
            code = 'NO_CHANGE';
            message = '主账本已是目标账本';
          }
        case 'link_ledgers':
          final primary = row['ledger'] as String;
          final wanted = targetLedgerIds!.where((l) => l != primary).toSet();
          if (wanted.isEmpty) {
            code = 'PRIMARY_LEDGER_LOCKED';
            message = '目标账本即交易主账本，无需重复关联';
          } else {
            final current = _linkedLedgerIds(
              id,
              excludePrimary: primary,
            ).toSet();
            if (wanted.every(current.contains)) {
              code = 'NO_CHANGE';
              message = '目标账本已关联';
            }
          }
        case 'unlink_ledgers':
          final primary = row['ledger'] as String;
          if (targetLedgerIds!.contains(primary)) {
            code = 'PRIMARY_LEDGER_LOCKED';
            message = '主账本不能解除关联';
          } else {
            final current = _linkedLedgerIds(
              id,
              excludePrimary: primary,
            ).toSet();
            if (!targetLedgerIds.any(current.contains)) {
              code = 'NO_CHANGE';
              message = '未关联目标账本';
            }
          }
        case 'delete':
          if (blockedByRefund.contains(id)) {
            code = 'DEPENDENT_RECORDS';
            message = '存在未处理的关联退款，请先处理关联退款';
          }
      }
      if (code != null) {
        skipped.add(_batchSkip(id, title, code, message!));
        continue;
      }

      final before = Json.of(row);
      final priorLinks = _linkRows(id);
      final priorEntries = _walletEntryRows(id);
      final priorItems = _reportItemRows(id);
      db.execute('SAVEPOINT batch_item');
      try {
        final afterVersion = _applyBatchItem(
          action,
          row,
          d,
          categoryId: newCategoryId,
          accountId: newAccountId,
          ledgerId: newLedgerId,
          targetLedgerIds: targetLedgerIds,
        );
        db.execute('RELEASE batch_item');
        snapshots.add({
          'id': id,
          'transaction': before,
          'links': priorLinks,
          'walletEntries': priorEntries,
          'reportItems': priorItems,
          'afterVersion': afterVersion,
        });
        affectedIds.add(id);
        if (action == 'delete') {
          for (final e in priorEntries) {
            touchedAccounts.add(e['account'] as String);
          }
        } else if (action == 'change_account') {
          for (final e in priorEntries) {
            touchedAccounts.add(e['account'] as String);
          }
          touchedAccounts.add(newAccountId!);
        }
      } on LedgerException catch (e) {
        db.execute('ROLLBACK TO batch_item');
        db.execute('RELEASE batch_item');
        skipped.add(_batchSkip(id, title, e.code, e.message));
      }
    }
    for (final id in missingIds) {
      skipped.add(_batchSkip(id, '', 'NOT_FOUND', '交易不存在'));
    }

    final afterBalances = _accountBalanceInfo();
    final walletDeltas = <Json>[];
    final accounts = touchedAccounts.toList()..sort();
    for (final account in accounts) {
      final after = afterBalances[account];
      if (after == null) continue;
      final before = (beforeBalances[account]?['balance'] as int?) ?? 0;
      final afterBalance = after['balance'] as int;
      walletDeltas.add({
        'accountId': account,
        'walletId': after['walletId'],
        'walletName': after['walletName'],
        'delta': _money(afterBalance - before),
        'beforeBalance': _money(before),
        'afterBalance': _money(afterBalance),
      });
    }

    return (
      result: <String, dynamic>{
        'action': action,
        'totalMatched': totalMatched,
        'affectedCount': affectedIds.length,
        'skippedCount': skipped.length,
        'affectedIds': affectedIds,
        'skippedItems': skipped,
        'walletDeltas': walletDeltas,
      },
      snapshots: snapshots,
      locks: locks,
    );
  }

  Json batchPreview(Json p) {
    final skipRaw = p['skipInapplicable'] ?? true;
    if (skipRaw is! bool) _invalid('skipInapplicable', '必须为布尔值');
    final baseline = _revision();
    db.execute('SAVEPOINT batch_preview');
    try {
      final exec = _executeBatch(p);
      final affected = exec.result['affectedCount'] as int;
      final skipped = exec.result['skippedCount'] as int;
      final canCommit = affected > 0 && (skipRaw || skipped == 0);
      exec.result['canCommit'] = canCommit;
      if (!canCommit) return exec.result;
      return _remember(<String, dynamic>{
        '_batch': true,
        'input': p,
        'locks': exec.locks,
        'baseline': baseline,
        'expected': jsonEncode(_sorted(exec.result)),
      }, exec.result);
    } finally {
      db.execute('ROLLBACK TO batch_preview');
      db.execute('RELEASE batch_preview');
    }
  }

  Json batchCommit(Json p) {
    final previewId = _req(p, 'previewId');
    final pv = previews[previewId];
    if (pv == null ||
        pv.expiry.isBefore(DateTime.now()) ||
        pv.draft['_batch'] != true) {
      _fail('PREVIEW_EXPIRED', '请重新预览批量操作');
    }
    final draft = pv.draft;
    final locks = (draft['locks'] as List).map((e) => _obj(e)).toList();
    for (final lock in locks) {
      final id = lock['id'] as String;
      final expected = lock['version'] as int;
      final current = rows('SELECT version FROM transactions WHERE id=?', [id]);
      if (current.isEmpty || current.single['version'] as int != expected) {
        _fail('VERSION_CONFLICT', '目标交易已变化，请重新预览批量操作', {
          'id': id,
          'expectedVersion': expected,
          if (current.isNotEmpty) 'version': current.single['version'],
        });
      }
    }
    if (_revision() != draft['baseline']) {
      _fail('PREVIEW_EXPIRED', '数据已变化，请重新预览批量操作');
    }
    final input = Json.of(Map<String, dynamic>.from(draft['input'] as Map));
    final exec = _executeBatch(input);
    final actual = jsonEncode(_sorted({...exec.result, 'canCommit': true}));
    if (actual != draft['expected']) {
      _fail('PREVIEW_EXPIRED', '批量预览结果已变化，请重新预览');
    }
    previous = {
      'kind': 'batch',
      'action': exec.result['action'],
      'entries': exec.snapshots,
    };
    final syncParams = <String, dynamic>{};
    for (final key in ['categoryId', 'accountId', 'ledgerId', 'ledgerIds']) {
      if (input[key] != null) syncParams[key] = input[key];
    }
    _syncContext = syncParams;
    return {
      'batchOperationId': p['operationId'],
      'undoOperationId': p['operationId'],
      'action': exec.result['action'],
      'affectedCount': exec.result['affectedCount'],
      'skippedCount': exec.result['skippedCount'],
      'affectedIds': exec.result['affectedIds'],
      'walletBalances': exec.result['walletDeltas'],
    };
  }

  Json undoBatch(Json op) {
    final prev = _decode(op['previous']);
    if (prev['kind'] != 'batch') _fail('INTERNAL', '批次快照不可用');
    final entries = (prev['entries'] as List).map((e) => _obj(e)).toList();
    for (final e in entries) {
      final id = e['id'] as String;
      final expected = e['afterVersion'] as int;
      final current = rows('SELECT version FROM transactions WHERE id=?', [id]);
      if (current.isEmpty || current.single['version'] as int != expected) {
        _fail('VERSION_CONFLICT', '批次中部分交易已被修改，无法撤销', {
          'id': id,
          'expectedVersion': expected,
          if (current.isNotEmpty) 'version': current.single['version'],
        });
      }
    }
    final touched = <String>{};
    final versions = <String, int>{};
    for (final e in entries) {
      final id = e['id'] as String;
      final old = Map<String, dynamic>.from(e['transaction'] as Map);
      final expected = e['afterVersion'] as int;
      final newVersion = expected + 1;
      for (final r in rows('SELECT account FROM wallet_entries WHERE tx=?', [
        id,
      ])) {
        touched.add(r['account'] as String);
      }
      for (final r in e['walletEntries'] as List) {
        touched.add((r as Map)['account'] as String);
      }
      db.execute(
        '''UPDATE transactions SET version=?,deleted=?,kind=?,business_day=?,utc_us=?,parent=?,draft=?,principal=?,fee=?,modified_at=?,ledger=? WHERE id=?''',
        [
          newVersion,
          old['deleted'],
          old['kind'],
          old['business_day'],
          old['utc_us'],
          old['parent'],
          old['draft'],
          old['principal'],
          old['fee'],
          now,
          old['ledger'],
          id,
        ],
      );
      _writeTxLedgerRows(id, (e['links'] as List).map((r) => _obj(r)).toList());
      db.execute('DELETE FROM wallet_entries WHERE tx=?', [id]);
      for (final r in e['walletEntries'] as List) {
        final m = _obj(r);
        db.execute(
          'INSERT INTO wallet_entries(tx,account,delta) VALUES(?,?,?)',
          [id, m['account'], m['delta']],
        );
      }
      db.execute('DELETE FROM report_items WHERE tx=?', [id]);
      for (final r in e['reportItems'] as List) {
        final m = _obj(r);
        db.execute(
          'INSERT INTO report_items(tx,view,category,kind,amount) VALUES(?,?,?,?,?)',
          [id, m['view'], m['category'], m['kind'], m['amount']],
        );
      }
      versions[id] = newVersion;
    }
    _checkBalances(touched);
    _syncUndo = {
      'kind': 'transactions',
      'items': [
        for (final e in entries)
          _captureUndoTransaction(e['id'] as String),
      ],
    };
    return {
      'undone': true,
      'action': prev['action'],
      'affectedCount': entries.length,
      'affectedIds': [for (final e in entries) e['id']],
      'versions': versions,
    };
  }
}
