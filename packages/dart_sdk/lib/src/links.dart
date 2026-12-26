part of '../easy_ledger.dart';

List<String> _stringIds(dynamic raw, String field, {bool allowEmpty = true}) {
  if (raw is! List) _invalid(field, '应为字符串数组');
  final out = <String>[];
  final seen = <String>{};
  for (final value in raw) {
    if (value is! String ||
        value.trim().isEmpty ||
        value.trim().length > 4096) {
      _invalid(field, '数组元素应为非空字符串');
    }
    final id = value.trim();
    if (seen.add(id)) out.add(id);
  }
  if (!allowEmpty && out.isEmpty) _invalid(field, '不能为空');
  return out;
}

extension _Links on _Store {
  int _revision() =>
      one('SELECT COALESCE(MAX(rowid),0) AS rev FROM operations')['rev'] as int;

  /// Non-primary ledgers linked to [txId], in stable lexical order.
  List<String> _linkedLedgerIds(String txId, {String? excludePrimary}) {
    final special = excludePrimary ?? '';
    final found = rows(
      'SELECT ledger FROM transaction_ledgers WHERE tx=? AND is_primary=0 ORDER BY ledger ASC',
      [txId],
    ).map((r) => r['ledger'] as String);
    final unique = <String>{};
    for (final ledger in found) {
      if (ledger != special) unique.add(ledger);
    }
    return unique.toList()..sort();
  }

  /// Full link rows including the primary row, used by undo snapshots.
  List<Json> _linkRows(String txId) => [
    for (final r in rows(
      'SELECT ledger,is_primary FROM transaction_ledgers WHERE tx=? ORDER BY is_primary DESC,ledger ASC',
      [txId],
    ))
      {'ledger': r['ledger'] as String, 'is_primary': r['is_primary'] as int},
  ];

  List<String> _normalizeLinkedLedgers(
    dynamic raw,
    String primary, {
    required bool requireActive,
    String field = 'linkedLedgerIds',
  }) {
    final ids = _stringIds(raw, field);
    final out = <String>{};
    for (final id in ids) {
      if (id == primary) continue;
      final ledger = rows('SELECT archived FROM ledgers WHERE id=?', [id]);
      if (ledger.isEmpty) _invalid(field, '账本不存在：$id');
      if (requireActive && ledger.single['archived'] == 1) {
        _fail('NOT_EDITABLE', '目标账本已归档，请先恢复或切换其他账本', {'ledgerId': id});
      }
      out.add(id);
    }
    return out.toList()..sort();
  }

  /// Replaces the complete relation for one transaction, including its primary row.
  void _writeTxLedgers(
    String txId,
    String primary,
    Iterable<String> linkedLedgers,
  ) {
    db.execute('DELETE FROM transaction_ledgers WHERE tx=?', [txId]);
    db.execute(
      'INSERT INTO transaction_ledgers(tx,ledger,is_primary) VALUES(?,?,1)',
      [txId, primary],
    );
    final seen = <String>{primary};
    final linked =
        linkedLedgers.where((l) => l != primary && seen.add(l)).toList()
          ..sort();
    for (final ledger in linked) {
      db.execute(
        'INSERT INTO transaction_ledgers(tx,ledger,is_primary) VALUES(?,?,0)',
        [txId, ledger],
      );
    }
  }

  /// Restores an exact snapshot of link rows (used by undo).
  void _writeTxLedgerRows(String txId, List<Json> links) {
    db.execute('DELETE FROM transaction_ledgers WHERE tx=?', [txId]);
    for (final row in links) {
      db.execute(
        'INSERT INTO transaction_ledgers(tx,ledger,is_primary) VALUES(?,?,?)',
        [
          txId,
          row['ledger'] as String,
          (row['is_primary'] as int) == 1 ? 1 : 0,
        ],
      );
    }
  }

  List<Json> _walletEntryRows(String txId) => [
    for (final r in rows(
      'SELECT account,delta FROM wallet_entries WHERE tx=? ORDER BY rowid',
      [txId],
    ))
      {'account': r['account'] as String, 'delta': r['delta'] as int},
  ];

  List<Json> _reportItemRows(String txId) => [
    for (final r in rows(
      'SELECT tx,view,category,kind,amount FROM report_items WHERE tx=? ORDER BY rowid',
      [txId],
    ))
      {
        'tx': r['tx'] as String,
        'view': r['view'] as String,
        'category': r['category'] as String,
        'kind': r['kind'] as String,
        'amount': r['amount'] as int,
      },
  ];

  Json setLinkedLedgers(Json p) {
    const allowed = {
      'operationId',
      'id',
      'expectedVersion',
      'linkedLedgerIds',
      'addLedgerIds',
      'removeLedgerIds',
    };
    for (final key in p.keys) {
      if (!allowed.contains(key)) _invalid(key, '不支持的字段');
    }
    final id = _req(p, 'id');
    final old = tx(id);
    _checkVersion(p, old['version'] as int);
    if (old['deleted'] == 1) _fail('NOT_EDITABLE', '交易已在回收站，无法修改关联');
    final hasFull = p['linkedLedgerIds'] != null;
    final hasAdd = p['addLedgerIds'] != null;
    final hasRemove = p['removeLedgerIds'] != null;
    if (!hasFull && !hasAdd && !hasRemove) {
      _invalid('linkedLedgerIds', '请提供关联账本变更');
    }
    if (hasFull && (hasAdd || hasRemove)) {
      _invalid('linkedLedgerIds', '全量替换不能与增量增删同时使用');
    }
    final primary = old['ledger'] as String;
    final current = _linkedLedgerIds(id, excludePrimary: primary);
    final next = current.toSet();
    if (hasFull) {
      next
        ..clear()
        ..addAll(
          _normalizeLinkedLedgers(
            p['linkedLedgerIds'],
            primary,
            requireActive: true,
          ),
        );
    } else {
      final adds = hasAdd
          ? _stringIds(p['addLedgerIds'], 'addLedgerIds')
          : <String>[];
      final removes = hasRemove
          ? _stringIds(p['removeLedgerIds'], 'removeLedgerIds')
          : <String>[];
      if (adds.toSet().intersection(removes.toSet()).isNotEmpty) {
        _invalid('removeLedgerIds', '同一账本不能同时加入与移除');
      }
      for (final ledger in removes) {
        if (ledger == primary) continue;
        if (rows('SELECT 1 FROM ledgers WHERE id=?', [ledger]).isEmpty) {
          _invalid('removeLedgerIds', '账本不存在：$ledger');
        }
      }
      if (adds.isNotEmpty) {
        next.addAll(
          _normalizeLinkedLedgers(
            adds,
            primary,
            requireActive: true,
            field: 'addLedgerIds',
          ),
        );
      }
      // Removing a primary ledger is ignored by this interface.
      next.removeAll(removes.where((l) => l != primary));
    }
    next.remove(primary);
    final nextList = next.toList()..sort();
    final prior = _linkRows(id);
    final afterVersion = (old['version'] as int) + 1;
    db.execute('UPDATE transactions SET version=?,modified_at=? WHERE id=?', [
      afterVersion,
      now,
      id,
    ]);
    _writeTxLedgers(id, primary, nextList);
    previous = {
      'kind': 'setLinkedLedgers',
      'id': id,
      'transaction': old,
      'links': prior,
      'afterVersion': afterVersion,
    };
    return {...detail(id), 'undoOperationId': p['operationId']};
  }

  Json undoSetLinkedLedgers(Json op) {
    final prev = _decode(op['previous']);
    if (prev['kind'] != 'setLinkedLedgers') {
      _fail('INTERNAL', '关联操作快照不可用');
    }
    final id = prev['id'] as String;
    final expected = prev['afterVersion'] as int;
    final current = rows('SELECT version FROM transactions WHERE id=?', [id]);
    if (current.isEmpty || current.single['version'] as int != expected) {
      _fail('VERSION_CONFLICT', '交易已被后续操作修改，无法撤销关联变更', {
        'id': id,
        'expectedVersion': expected,
        if (current.isNotEmpty) 'version': current.single['version'],
      });
    }
    _writeTxLedgerRows(
      id,
      (prev['links'] as List).map((e) => _obj(e)).toList(),
    );
    db.execute('UPDATE transactions SET version=?,modified_at=? WHERE id=?', [
      expected + 1,
      now,
      id,
    ]);
    _syncUndo = {
      'kind': 'transactions',
      'items': [_captureUndoTransaction(id)],
    };
    return detail(id);
  }

  Json setLinkAll(Json p) {
    const allowed = {
      'operationId',
      'sourceLedgerId',
      'targetLedgerId',
      'linked',
    };
    for (final key in p.keys) {
      if (!allowed.contains(key)) _invalid(key, '不支持的字段');
    }
    final source = _req(p, 'sourceLedgerId');
    final target = _req(p, 'targetLedgerId');
    final rawLinked = p['linked'];
    if (rawLinked is! bool) _invalid('linked', '必须为布尔值');
    final linked = rawLinked;
    if (source == target) {
      _invalid('targetLedgerId', '源账本与目标账本不能相同');
    }
    // The source ledger is being modified, so it must be active.
    _ledgerCheck(source);
    if (linked) {
      _ledgerCheck(target);
    } else {
      // Removal may also clean a relation to an archived target ledger.
      _ledgerCheck(target, historical: true);
    }
    final candidates = rows(
      'SELECT id,version FROM transactions WHERE deleted=0 AND ledger=? ORDER BY rowid',
      [source],
    );
    final entries = <Json>[];
    for (final row in candidates) {
      final id = row['id'] as String;
      final prior = _linkRows(id);
      if (linked) {
        if (prior.any((r) => r['ledger'] == target)) continue;
        db.execute(
          'INSERT INTO transaction_ledgers(tx,ledger,is_primary) VALUES(?,?,0)',
          [id, target],
        );
      } else {
        final had = prior.any(
          (r) => r['ledger'] == target && r['is_primary'] == 0,
        );
        if (!had) continue;
        db.execute(
          'DELETE FROM transaction_ledgers WHERE tx=? AND ledger=? AND is_primary=0',
          [id, target],
        );
      }
      final afterVersion = (row['version'] as int) + 1;
      db.execute('UPDATE transactions SET version=?,modified_at=? WHERE id=?', [
        afterVersion,
        now,
        id,
      ]);
      entries.add({'id': id, 'links': prior, 'afterVersion': afterVersion});
    }
    previous = {
      'kind': 'linkAll',
      'linked': linked,
      'sourceLedgerId': source,
      'targetLedgerId': target,
      'entries': entries,
    };
    return {
      'sourceLedgerId': source,
      'targetLedgerId': target,
      'linked': linked,
      'affectedCount': entries.length,
      'affectedIds': [for (final e in entries) e['id']],
      'undoOperationId': p['operationId'],
    };
  }

  Json undoLinkAll(Json op) {
    final prev = _decode(op['previous']);
    if (prev['kind'] != 'linkAll') _fail('INTERNAL', '账本关联快照不可用');
    final entries = (prev['entries'] as List).map((e) => _obj(e)).toList();
    for (final e in entries) {
      final id = e['id'] as String;
      final expected = e['afterVersion'] as int;
      final current = rows('SELECT version FROM transactions WHERE id=?', [id]);
      if (current.isEmpty || current.single['version'] as int != expected) {
        _fail('VERSION_CONFLICT', '整本关联中有交易已被后续操作修改，无法撤销', {
          'id': id,
          'expectedVersion': expected,
          if (current.isNotEmpty) 'version': current.single['version'],
        });
      }
    }
    for (final e in entries) {
      final id = e['id'] as String;
      final expected = e['afterVersion'] as int;
      _writeTxLedgerRows(id, (e['links'] as List).map((r) => _obj(r)).toList());
      db.execute('UPDATE transactions SET version=?,modified_at=? WHERE id=?', [
        expected + 1,
        now,
        id,
      ]);
    }
    _syncUndo = {
      'kind': 'transactions',
      'items': [
        for (final e in entries)
          _captureUndoTransaction(e['id'] as String),
      ],
    };
    return {
      'undone': true,
      'sourceLedgerId': prev['sourceLedgerId'],
      'targetLedgerId': prev['targetLedgerId'],
      'linked': prev['linked'],
      'affectedCount': entries.length,
      'affectedIds': [for (final e in entries) e['id']],
    };
  }
}
