part of '../easy_ledger.dart';

/// Local sync engine, outbox queue, conflict manager, and VPS HTTP client (Phase 4, DB v7).
extension _SyncEngine on _Store {
  static const _syncTables = {'sync_state', 'sync_outbox', 'sync_conflicts'};

  bool get _syncEnabled => _syncGet('enabled') == 'true';

  String _syncGet(String key, [String fallback = '']) {
    final r = rows('SELECT value FROM sync_state WHERE key=?', [key]);
    return r.isEmpty ? fallback : r.first['value'] as String;
  }

  void _syncSet(String key, String value) {
    db.execute('INSERT OR REPLACE INTO sync_state(key,value) VALUES(?,?)', [
      key,
      value,
    ]);
  }

  void _syncDelete(String key) {
    db.execute('DELETE FROM sync_state WHERE key=?', [key]);
  }

  void _pauseSyncAfterRestore() {
    if (!_syncEnabled) return;
    db.execute('DELETE FROM sync_outbox');
    db.execute('DELETE FROM sync_conflicts');
    _syncSet('paused_after_restore', 'true');
    _syncDelete('baseline_epoch');
    _syncSet('last_seq', '0');
  }

  Future<String?> _sealSyncToken(String token, String? credentialKey) async {
    if (credentialKey == null || credentialKey.trim().isEmpty) return null;
    final algo = crypt.AesGcm.with256bits();
    final key = crypt.SecretKey(
      sha256.convert(utf8.encode('easy-ledger-sync-v1:$credentialKey')).bytes,
    );
    final nonce = List<int>.generate(12, (_) => _random.nextInt(256));
    final box = await algo.encrypt(
      utf8.encode(token),
      secretKey: key,
      nonce: nonce,
    );
    return base64Encode([...nonce, ...box.cipherText, ...box.mac.bytes]);
  }

  Future<String?> _unsealSyncToken(String? credentialKey) async {
    if (_sessionSyncToken != null && _sessionSyncToken!.isNotEmpty) {
      return _sessionSyncToken;
    }
    final sealed = _syncGet('sealed_token');
    if (sealed.isEmpty) return null;
    if (credentialKey == null || credentialKey.trim().isEmpty) return null;
    try {
      final raw = base64Decode(sealed);
      if (raw.length < 28) return null;
      final algo = crypt.AesGcm.with256bits();
      final key = crypt.SecretKey(
        sha256.convert(utf8.encode('easy-ledger-sync-v1:$credentialKey')).bytes,
      );
      final box = crypt.SecretBox(
        raw.sublist(12, raw.length - 16),
        nonce: raw.sublist(0, 12),
        mac: crypt.Mac(raw.sublist(raw.length - 16)),
      );
      final plain = await algo.decrypt(box, secretKey: key);
      final token = utf8.decode(plain);
      _sessionSyncToken = token;
      return token;
    } catch (_) {
      return null;
    }
  }

  /// Called at the end of `_write` inside the same SQLite transaction when sync is active.
  void _recordSyncOutbox({
    required String opId,
    required String method,
    required Json args,
    required Json reply,
    Json? previewDraft,
  }) {
    if (!_syncEnabled || _applyingRemoteSync) return;
    if (_syncGet('paused_after_restore') == 'true') return;
    if (method.startsWith('sync.') || method.startsWith('_sync')) return;

    String syncMethod = method;
    Json syncArgs = Json.of(args);
    String entityType = '';
    String entityId = '';
    Json? localSnapshot;

    if (method == 'transactions.commit' || method == 'refunds.commit') {
      final id = reply['id'] as String?;
      if (id == null) return;
      final isEdit = previewDraft?['id'] != null;
      syncMethod = '_syncTxCommit';
      syncArgs = {
        'operationId': opId,
        'id': id,
        'isEdit': isEdit,
        if (isEdit) 'expectedVersion': args['expectedVersion'],
        'draft': reply['draft'],
        'linkedLedgerIds': reply['linkedLedgerIds'] ?? const <String>[],
      };
      entityType = 'transaction';
      entityId = id;
      localSnapshot = reply;
    } else if (method == 'transactions.batchCommit') {
      final affected = (reply['affectedIds'] as List? ?? const [])
          .map((e) => e.toString())
          .toList();
      if (affected.isEmpty) return;
      final params = _optionalMap(_syncContext) ?? const <String, dynamic>{};
      syncMethod = '_syncBatchCommit';
      syncArgs = {
        'action': reply['action'],
        'ids': affected,
        for (final k in ['categoryId', 'accountId', 'ledgerId', 'ledgerIds'])
          if (params[k] != null) k: params[k],
      };
      entityType = 'batch';
      entityId = opId;
      localSnapshot = reply;
    } else if (method == 'transactions.purge') {
      final id = (args['id'] ?? reply['id'] ?? '').toString();
      if (id.isEmpty) return;
      syncMethod = '_syncPurgeTransaction';
      syncArgs = {'id': id};
      entityType = 'transaction';
      entityId = id;
      localSnapshot = reply;
    } else if (method == 'wallets.purge') {
      final id = (args['id'] ?? reply['id'] ?? '').toString();
      if (id.isEmpty) return;
      syncMethod = '_syncPurgeWallet';
      syncArgs = {'id': id};
      entityType = 'wallet';
      entityId = id;
      localSnapshot = reply;
    } else if (method == 'trash.empty') {
      final txIds = <String>[];
      final walletIds = <String>[];
      final prev = previous;
      if (prev != null && prev['kind'] == 'emptyTrash') {
        for (final item in (prev['transactions'] as List? ?? const [])) {
          if (item is Map) {
            final tx = item['transaction'];
            if (tx is Map && tx['id'] is String) {
              txIds.add(tx['id'] as String);
            }
          }
        }
        for (final item in (prev['wallets'] as List? ?? const [])) {
          if (item is Map) {
            final w = item['wallet'];
            if (w is Map && w['id'] is String) {
              walletIds.add(w['id'] as String);
            }
          }
        }
      }
      if (txIds.isEmpty && walletIds.isEmpty) return;
      syncMethod = '_syncEmptyTrash';
      syncArgs = {'transactionIds': txIds, 'walletIds': walletIds};
      entityType = 'trash';
      entityId = opId;
      localSnapshot = reply;
    } else if (method == 'operations.undo') {
      final undo = _syncUndo;
      if (undo == null) return;
      syncMethod = '_syncApplyUndo';
      syncArgs = Json.of(undo);
      entityType = 'undo';
      entityId = opId;
      localSnapshot = reply;
    } else if (method == 'schedules.syncDue') {
      if (!_schedulesSyncDueChanged) return;
      syncMethod = '_syncMergeSnapshot';
      syncArgs = {'snapshot': _snapshot()};
      entityType = 'snapshot';
      entityId = opId;
    } else if (method == 'transactions.delete' ||
        method == 'trash.restore' ||
        method == 'transactions.setLinkedLedgers') {
      entityType = 'transaction';
      entityId = (args['id'] ?? reply['id'] ?? '').toString();
      localSnapshot = reply;
    } else if (method == 'accounts.adjust') {
      final id = reply['id'] as String?;
      if (id == null) return;
      syncMethod = '_syncTxCommit';
      syncArgs = {
        'operationId': opId,
        'id': id,
        'isEdit': false,
        'draft': reply['draft'],
        'linkedLedgerIds': reply['linkedLedgerIds'] ?? const <String>[],
      };
      entityType = 'transaction';
      entityId = id;
      localSnapshot = reply;
    } else if (method == 'wallets.save' ||
        method == 'accounts.open' ||
        method == 'paymentChannels.save' ||
        method == 'categories.save' ||
        method == 'ledgers.save' ||
        method == 'templates.save' ||
        (method == 'schedules.save' && args['id'] == null) ||
        method == 'subscriptions.save') {
      final id = reply['id'] as String?;
      if (id != null && syncArgs['id'] == null) {
        syncArgs['_forcedId'] = id;
        if (reply['accountId'] != null) {
          syncArgs['_forcedAccountId'] = reply['accountId'];
        }
        if (method == 'subscriptions.save' && reply['scheduleId'] != null) {
          syncArgs['_forcedScheduleId'] = reply['scheduleId'];
        }
      }
      if ((method == 'wallets.save' || method == 'accounts.open') &&
          syncArgs['openingDate'] == null &&
          reply['openingDate'] != null) {
        syncArgs['openingDate'] = reply['openingDate'];
      }
      entityType = method.split('.').first;
      entityId = id ?? '';
      localSnapshot = reply;
    } else if (method == 'wallets.savePocket') {
      final walletId = (args['walletId'] ?? reply['id'] ?? '').toString();
      if (syncArgs['openingDate'] == null && reply['pockets'] is List) {
        final code = (args['currency'] ?? '').toString().toUpperCase();
        for (final p in reply['pockets'] as List) {
          if (p is Map && p['currency'] == code && p['openingDate'] != null) {
            syncArgs['openingDate'] = p['openingDate'];
            break;
          }
        }
      }
      entityType = 'wallets';
      entityId = walletId;
      localSnapshot = reply;
    } else if (method == 'rates.save' || method == 'rates.deleteManual') {
      if (syncArgs['date'] == null && reply['date'] != null) {
        syncArgs['date'] = reply['date'];
      }
      entityType = 'rates';
      entityId = '${syncArgs['code'] ?? ''}@${syncArgs['date'] ?? ''}';
      localSnapshot = reply;
    } else if ((method == 'schedules.save' && args['id'] != null) ||
        method == 'schedules.pause' ||
        method == 'schedules.resume' ||
        method == 'schedules.end' ||
        method == 'schedules.archive') {
      final id = (reply['id'] ?? args['id'] ?? '').toString();
      if (id.isEmpty) return;
      final schedRow = rows('SELECT * FROM schedules WHERE id=?', [id]).firstOrNull;
      if (schedRow == null) return;
      final occRows = rows(
        'SELECT * FROM schedule_occurrences WHERE schedule_id=?',
        [id],
      );
      syncMethod = '_syncScheduleState';
      syncArgs = {
        'operationId': opId,
        'id': id,
        if (args['expectedVersion'] != null)
          'expectedVersion': args['expectedVersion'],
        'schedule': schedRow,
        'occurrences': occRows,
      };
      entityType = 'schedules';
      entityId = id;
      localSnapshot = reply;
    } else if (method == 'schedules.execute' ||
        method == 'schedules.skip' ||
        method == 'schedules.matchTransaction' ||
        method == 'subscriptions.matchTransaction') {
      final occId = (args['occurrenceId'] ??
              reply['occurrenceId'] ??
              (reply['occurrence'] is Map
                  ? (reply['occurrence'] as Map)['occurrenceId']
                  : null) ??
              '')
          .toString();
      if (occId.isEmpty) return;
      final occRow = rows(
        'SELECT * FROM schedule_occurrences WHERE id=?',
        [occId],
      ).firstOrNull;
      if (occRow == null) return;
      Json? createdTx;
      if (method == 'schedules.execute') {
        final txId = (occRow['tx'] ?? reply['transactionId'] ?? '').toString();
        if (txId.isNotEmpty &&
            rows('SELECT 1 FROM transactions WHERE id=?', [txId]).isNotEmpty) {
          final txDetail = detail(txId);
          createdTx = {
            'id': txId,
            'draft': txDetail['draft'],
            'linkedLedgerIds': txDetail['linkedLedgerIds'] ?? const <String>[],
          };
        }
      }
      syncMethod = '_syncOccurrenceOp';
      syncArgs = {
        'operationId': opId,
        'action': method.split('.').last,
        if (method == 'subscriptions.matchTransaction') 'isSubscription': true,
        'occurrenceId': occId,
        if (args['expectedVersion'] != null)
          'expectedVersion': args['expectedVersion'],
        'occurrence': occRow,
        'createdTx': ?createdTx,
      };
      entityType = 'occurrence';
      entityId = occId;
      localSnapshot = reply;
    } else if (method == 'ledgers.setLinkAll') {
      final affected = (reply['affectedIds'] as List? ?? const [])
          .map((e) => e.toString())
          .where((e) => e.isNotEmpty)
          .toList();
      if (affected.isEmpty) return;
      syncMethod = '_syncLinkAll';
      syncArgs = {
        'operationId': opId,
        'sourceLedgerId': reply['sourceLedgerId'],
        'targetLedgerId': reply['targetLedgerId'],
        'linked': reply['linked'] == true,
        'ids': affected,
      };
      entityType = 'ledgers';
      entityId = (reply['sourceLedgerId'] ?? '').toString();
      localSnapshot = reply;
    } else if (method == 'import.rollback') {
      final ctx = _optionalMap(_syncContext);
      final removed = ctx == null ? null : _optionalMap(ctx['removed']);
      if (removed == null || removed.isEmpty) return;
      syncMethod = '_syncImportRollback';
      syncArgs = {'operationId': opId, 'removed': removed};
      entityType = 'import';
      entityId = opId;
      localSnapshot = reply;
    } else if (method == 'pending.create' ||
        method == 'pending.update' ||
        method == 'pending.cancel' ||
        method == 'pending.reopen' ||
        method == 'pending.refreshRate') {
      final id = (reply['id'] ?? args['id'] ?? '').toString();
      if (id.isEmpty) return;
      final row = rows('SELECT * FROM pending WHERE id=?', [id]).firstOrNull;
      if (row == null) return;
      syncMethod = '_syncPendingSave';
      syncArgs = {
        'operationId': opId,
        'id': id,
        'isCreate': method == 'pending.create',
        if (args['expectedVersion'] != null)
          'expectedVersion': args['expectedVersion'],
        'row': row,
      };
      entityType = 'pending';
      entityId = id;
      localSnapshot = reply;
    } else if (method == 'pending.settle') {
      final id = (reply['id'] ?? args['id'] ?? '').toString();
      if (id.isEmpty) return;
      final pendingRow =
          rows('SELECT * FROM pending WHERE id=?', [id]).firstOrNull;
      if (pendingRow == null) return;
      syncMethod = '_syncPendingSettle';
      syncArgs = {
        'operationId': opId,
        'id': id,
        if (args['expectedVersion'] != null)
          'expectedVersion': args['expectedVersion'],
        'draft': reply['draft'],
        'linkedLedgerIds': reply['linkedLedgerIds'] ?? const <String>[],
        'pending': pendingRow,
      };
      entityType = 'pending';
      entityId = id;
      localSnapshot = reply;
    } else if (method == 'transactions.convertToPending') {
      final id = (reply['id'] ?? args['id'] ?? '').toString();
      if (id.isEmpty) return;
      final pendingRow =
          rows('SELECT * FROM pending WHERE id=?', [id]).firstOrNull;
      if (pendingRow == null) return;
      syncMethod = '_syncConvertToPending';
      syncArgs = {
        'operationId': opId,
        'id': id,
        if (args['expectedVersion'] != null)
          'expectedVersion': args['expectedVersion'],
        'pending': pendingRow,
      };
      entityType = 'pending';
      entityId = id;
      localSnapshot = reply;
    } else if (method == 'import.commitZip' ||
        method == 'import.commitCsv' ||
        method == 'subscriptions.importCsvCommit') {
      // Complex multi-row or preview-bound mutations sync via authoritative merge snapshot.
      syncMethod = '_syncMergeSnapshot';
      syncArgs = {'snapshot': _snapshot()};
      entityType = 'snapshot';
      entityId = opId;
    } else {
      entityType = method.split('.').first;
      entityId = (args['id'] ?? reply['id'] ?? '').toString();
      localSnapshot = reply;
    }

    db.execute(
      '''INSERT OR IGNORE INTO sync_outbox(op_id,method,args_json,entity_type,entity_id,local_snapshot,created_at)
         VALUES(?,?,?,?,?,?,?)''',
      [
        opId,
        syncMethod,
        jsonEncode(syncArgs),
        entityType,
        entityId,
        localSnapshot == null ? null : jsonEncode(localSnapshot),
        now,
      ],
    );
  }

  Json syncStatus() {
    final enabled = _syncEnabled;
    final pendingCount =
        (one('SELECT COUNT(*) AS c FROM sync_outbox')['c'] as num).toInt();
    final conflictCount =
        (one("SELECT COUNT(*) AS c FROM sync_conflicts WHERE status='open'")['c']
                as num)
            .toInt();
    final pausedAfterRestore = _syncGet('paused_after_restore') == 'true';
    final lastError = _syncGet('last_error');
    String state;
    if (!enabled) {
      state = 'local_only';
    } else if (pausedAfterRestore) {
      state = 'needs_rebind';
    } else if (conflictCount > 0) {
      state = 'conflict';
    } else if (lastError.isNotEmpty) {
      state = 'offline';
    } else if (pendingCount > 0) {
      state = 'pending';
    } else {
      state = 'synced';
    }
    return {
      'enabled': enabled,
      'state': state,
      'serverUrl': _syncGet('server_url'),
      'deviceId': _syncGet('device_id'),
      'deviceName': _syncGet('device_name'),
      'baselineEpoch': _syncGet('baseline_epoch'),
      'lastSeq': int.tryParse(_syncGet('last_seq', '0')) ?? 0,
      'pendingCount': pendingCount,
      'conflictCount': conflictCount,
      'lastSyncedAt': _syncGet('last_synced_at').isEmpty
          ? null
          : _syncGet('last_synced_at'),
      'pausedAfterRestore': pausedAfterRestore,
      'cloudSchedulerEnabled': _syncGet('cloud_scheduler_enabled') == 'true',
      'cloudTakeoverDate': _syncGet('cloud_takeover_date').isEmpty
          ? null
          : _syncGet('cloud_takeover_date'),
      'hasPersistentToken': _syncGet('sealed_token').isNotEmpty,
      'hasSessionToken': _sessionSyncToken != null && _sessionSyncToken!.isNotEmpty,
      'lastError': lastError.isEmpty ? null : lastError,
    };
  }

  Json _syncConflictsList(Json p) {
    final includeResolved = p['includeResolved'] == true;
    final list = rows(
      includeResolved
          ? 'SELECT * FROM sync_conflicts ORDER BY created_at DESC'
          : "SELECT * FROM sync_conflicts WHERE status='open' ORDER BY created_at DESC",
    );
    final openCount =
        (one("SELECT COUNT(*) AS c FROM sync_conflicts WHERE status='open'")['c']
                as num)
            .toInt();
    return {
      'openCount': openCount,
      'items': [
        for (final r in list)
          {
            'id': r['id'],
            'opId': r['op_id'],
            'code': r['code'],
            'message': r['message'],
            'entityType': r['entity_type'],
            'entityId': r['entity_id'],
            'method': r['method'],
            'args': _decode(r['args_json']),
            'localSnapshot': r['local_snapshot'] == null
                ? null
                : _decode(r['local_snapshot']),
            'remoteSnapshot': r['remote_snapshot'] == null
                ? null
                : _decode(r['remote_snapshot']),
            'status': r['status'],
            'resolution': r['resolution'],
            'createdAt': r['created_at'],
            'resolvedAt': r['resolved_at'],
          },
      ],
    };
  }

  int? _currentEntityVersion(String entityType, String entityId) {
    if (entityId.isEmpty) return null;
    final table = switch (entityType) {
      'transaction' => 'transactions',
      'pending' => 'pending',
      'wallets' => 'wallets',
      'categories' => 'categories',
      'ledgers' => 'ledgers',
      'paymentChannels' => 'payment_channels',
      'templates' => 'templates',
      'schedules' => 'schedules',
      'subscriptions' => 'subscriptions',
      'occurrence' => 'schedule_occurrences',
      _ => null,
    };
    if (table == null) return null;
    final found = rows('SELECT version FROM $table WHERE id=?', [entityId]);
    if (found.isEmpty) return null;
    return (found.single['version'] as num?)?.toInt();
  }

  Json _syncResolveConflict(Json p) {
    final conflictId = _req(p, 'conflictId');
    final resolution = _req(p, 'resolution');
    if (!const {'keep_local', 'keep_remote', 'keep_both'}.contains(resolution)) {
      _invalid('resolution', '仅支持 keep_local / keep_remote / keep_both');
    }
    final row = one('SELECT * FROM sync_conflicts WHERE id=?', [conflictId]);
    if (row['status'] != 'open') {
      _fail('NOT_EDITABLE', '该冲突已处理');
    }
    final entityType = row['entity_type'] as String;
    final entityId = row['entity_id'] as String;
    final origMethod = (row['method'] as String? ?? '').trim();
    final origArgs = _decode(row['args_json']);
    final localSnap = row['local_snapshot'] == null
        ? null
        : _decode(row['local_snapshot']);
    final remoteSnap = row['remote_snapshot'] == null
        ? null
        : _decode(row['remote_snapshot']);

    String? createdCopyId;
    if (resolution == 'keep_remote') {
      // Ensure local reflects remote snapshot (already applied on pull; re-apply if needed).
      if (entityType == 'transaction' && remoteSnap != null) {
        final draft = _obj(remoteSnap['draft']);
        final links = (remoteSnap['linkedLedgerIds'] as List? ?? const [])
            .map((e) => e.toString())
            .toList();
        _applyingRemoteSync = true;
        try {
          final existing = rows('SELECT * FROM transactions WHERE id=?', [entityId]).firstOrNull;
          if (remoteSnap['status'] == 'deleted') {
            if (existing != null) {
              db.execute(
                'UPDATE transactions SET deleted=1,version=?,modified_at=? WHERE id=?',
                [remoteSnap['version'] ?? (existing['version'] as int) + 1, now, entityId],
              );
            }
          } else {
            final planned = plan(draft, historical: true, old: existing);
            _save(existing, planned, pendingId: entityId, linkedLedgerIds: links);
            if (remoteSnap['version'] is int) {
              db.execute('UPDATE transactions SET version=? WHERE id=?', [
                remoteSnap['version'],
                entityId,
              ]);
            }
          }
        } finally {
          _applyingRemoteSync = false;
        }
      }
    } else if (resolution == 'keep_local') {
      if (entityType == 'transaction' && localSnap != null) {
        final existing = rows('SELECT * FROM transactions WHERE id=?', [entityId]).firstOrNull;
        final draft = _obj(localSnap['draft']);
        final links = (localSnap['linkedLedgerIds'] as List? ?? const [])
            .map((e) => e.toString())
            .toList();
        final planned = plan(draft, historical: true, old: existing);
        final savedId = _save(existing, planned, pendingId: entityId, linkedLedgerIds: links);
        final latest = detail(savedId);
        // Enqueue overwrite to outbox with current server version as expectedVersion!
        final baseVer = (remoteSnap?['version'] as int?) ?? (existing?['version'] as int?);
        final resOpId = _id('op_res');
        db.execute(
          '''INSERT OR IGNORE INTO sync_outbox(op_id,method,args_json,entity_type,entity_id,local_snapshot,created_at)
             VALUES(?,?,?,?,?,?,?)''',
          [
            resOpId,
            '_syncTxCommit',
            jsonEncode({
              'operationId': resOpId,
              'id': savedId,
              'isEdit': existing != null,
              'expectedVersion': ?baseVer,
              'draft': latest['draft'],
              'linkedLedgerIds': latest['linkedLedgerIds'] ?? const <String>[],
            }),
            'transaction',
            savedId,
            jsonEncode(latest),
            now,
          ],
        );
      } else if (origMethod.isNotEmpty) {
        final resOpId = _id('op_res');
        final retryArgs = Json.of(origArgs);
        if (retryArgs.containsKey('operationId')) {
          retryArgs['operationId'] = resOpId;
        }
        final baseVer =
            (remoteSnap?['version'] as int?) ??
            _currentEntityVersion(entityType, entityId);
        if (retryArgs.containsKey('expectedVersion') && baseVer != null) {
          retryArgs['expectedVersion'] = baseVer;
        }
        if (origMethod == '_syncPendingSettle' ||
            origMethod == '_syncConvertToPending') {
          retryArgs['force'] = true;
        }
        final applied = _syncApplyRemoteChange({
          'opId': resOpId,
          'method': origMethod,
          'args': retryArgs,
          'entityType': entityType,
          'entityId': entityId,
        });
        db.execute(
          '''INSERT OR IGNORE INTO sync_outbox(op_id,method,args_json,entity_type,entity_id,local_snapshot,created_at)
             VALUES(?,?,?,?,?,?,?)''',
          [
            resOpId,
            origMethod,
            jsonEncode(retryArgs),
            entityType,
            entityId,
            jsonEncode(applied),
            now,
          ],
        );
      }
    } else if (resolution == 'keep_both') {
      if (entityType != 'transaction' || localSnap == null) {
        _fail('NOT_EDITABLE', '该类型冲突仅支持选择「保留本机」或「采用云端」');
      }
      final draft = Json.of(_obj(localSnap['draft']));
      draft.remove('id');
      final note = (draft['note'] as String? ?? '').trim();
      draft['note'] = note.isEmpty ? '冲突保留副本' : '$note（冲突副本）';
      final links = (localSnap['linkedLedgerIds'] as List? ?? const [])
          .map((e) => e.toString())
          .toList();
      final planned = plan(draft, historical: true);
      final copyId = _save(null, planned, linkedLedgerIds: links);
      createdCopyId = copyId;
      final copyDetail = detail(copyId);
      final copyOpId = _id('op_copy');
      db.execute(
        '''INSERT OR IGNORE INTO sync_outbox(op_id,method,args_json,entity_type,entity_id,local_snapshot,created_at)
           VALUES(?,?,?,?,?,?,?)''',
        [
          copyOpId,
          '_syncTxCommit',
          jsonEncode({
            'operationId': copyOpId,
            'id': copyId,
            'isEdit': false,
            'draft': copyDetail['draft'],
            'linkedLedgerIds': copyDetail['linkedLedgerIds'] ?? const <String>[],
          }),
          'transaction',
          copyId,
          jsonEncode(copyDetail),
          now,
        ],
      );
    }

    db.execute(
      "UPDATE sync_conflicts SET status='resolved',resolution=?,resolved_at=? WHERE id=?",
      [resolution, now, conflictId],
    );
    return {
      'resolved': true,
      'conflictId': conflictId,
      'resolution': resolution,
      'createdCopyId': ?createdCopyId,
      'status': syncStatus(),
    };
  }

  Json _syncDisconnect() {
    _sessionSyncToken = null;
    db.execute('DELETE FROM sync_outbox');
    db.execute('DELETE FROM sync_conflicts');
    db.execute(
      "DELETE FROM sync_state WHERE key NOT LIKE 'proxy_%' AND key NOT IN ('display_timezone','dashboard_wallet_ids','active_ledger_id')",
    );
    return syncStatus();
  }

  Json networkProxyGet() {
    final mode = _syncGet('proxy_mode', 'system');
    final host = _syncGet('proxy_host', '127.0.0.1');
    final port = int.tryParse(_syncGet('proxy_port', '7897')) ?? 7897;
    return {
      'mode': const {'system', 'direct', 'http'}.contains(mode) ? mode : 'system',
      'host': host,
      'port': port,
    };
  }

  Json networkProxySave(Json p) {
    final mode = (p['mode'] ?? 'system').toString().trim();
    if (!const {'system', 'direct', 'http'}.contains(mode)) {
      _invalid('mode', '代理模式仅支持 system / direct / http');
    }
    var host = (p['host'] ?? _syncGet('proxy_host', '127.0.0.1'))
        .toString()
        .trim();
    host = host.replaceFirst(RegExp(r'^https?://', caseSensitive: false), '');
    host = host.replaceAll(RegExp(r'/.*$'), '');
    final rawPort = p['port'] ?? (int.tryParse(_syncGet('proxy_port', '7897')) ?? 7897);
    final port = rawPort is int ? rawPort : int.tryParse(rawPort.toString()) ?? 0;
    if (mode == 'http') {
      if (host.isEmpty || host.contains(RegExp(r'\s'))) {
        _invalid('host', '请输入有效的代理主机地址（如 127.0.0.1）');
      }
      if (port < 1 || port > 65535) {
        _invalid('port', '代理端口需在 1 ~ 65535 之间');
      }
    }
    db.execute('BEGIN IMMEDIATE');
    try {
      _syncSet('proxy_mode', mode);
      if (host.isNotEmpty) _syncSet('proxy_host', host);
      if (port >= 1 && port <= 65535) _syncSet('proxy_port', '$port');
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
    return networkProxyGet();
  }

  Json networkTimezoneGet() {
    final tz = _syncGet('display_timezone', 'system');
    return {'timezone': tz.isEmpty ? 'system' : tz};
  }

  Json networkTimezoneSave(Json p) {
    final tz = (p['timezone'] ?? 'system').toString().trim();
    if (tz != 'system' &&
        !RegExp(r'^[+-](?:0\d|1[0-4]):(?:00|30|45)$').hasMatch(tz)) {
      _invalid('timezone', '时区格式无效，应为 system 或如 +08:00');
    }
    db.execute('BEGIN IMMEDIATE');
    try {
      _syncSet('display_timezone', tz);
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
    return networkTimezoneGet();
  }

  Json networkDashboardWalletsGet() {
    final raw = _syncGet('dashboard_wallet_ids', '');
    if (raw.isEmpty) return {'walletIds': <String>[]};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return {
          'walletIds': decoded.map((e) => e.toString()).take(3).toList(),
        };
      }
    } catch (_) {}
    return {'walletIds': <String>[]};
  }

  Json networkDashboardWalletsSave(Json p) {
    final raw = p['walletIds'];
    if (raw is! List) _invalid('walletIds', '需提供钱包 ID 列表');
    final ids = <String>[];
    for (final item in raw) {
      final s = item.toString().trim();
      if (s.isNotEmpty && !ids.contains(s)) ids.add(s);
    }
    if (ids.length > 3) {
      _invalid('walletIds', '首页最多展示 3 个钱包');
    }
    db.execute('BEGIN IMMEDIATE');
    try {
      _syncSet('dashboard_wallet_ids', jsonEncode(ids));
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
    return networkDashboardWalletsGet();
  }

  Json networkActiveLedgerGet() {
    final raw = _syncGet('active_ledger_id', '').trim();
    if (raw.isEmpty) {
      return {'hasSaved': false, 'ledgerId': null};
    }
    return {'hasSaved': true, 'ledgerId': raw};
  }

  Json networkActiveLedgerSave(Json p) {
    final raw = p['ledgerId'];
    final String value;
    if (raw == null) {
      value = 'all';
    } else if (raw is String) {
      final trimmed = raw.trim();
      value = trimmed.isEmpty ? 'all' : trimmed;
    } else {
      _invalid('ledgerId', '账本 ID 格式无效');
    }
    db.execute('BEGIN IMMEDIATE');
    try {
      _syncSet('active_ledger_id', value);
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
    return networkActiveLedgerGet();
  }

  Json networkCall(String method, Json p) {
    if (method == 'network.proxyGet') return networkProxyGet();
    if (method == 'network.proxySave') return networkProxySave(p);
    if (method == 'network.timezoneGet') return networkTimezoneGet();
    if (method == 'network.timezoneSave') return networkTimezoneSave(p);
    if (method == 'network.dashboardWalletsGet') {
      return networkDashboardWalletsGet();
    }
    if (method == 'network.dashboardWalletsSave') {
      return networkDashboardWalletsSave(p);
    }
    if (method == 'network.activeLedgerGet') {
      return networkActiveLedgerGet();
    }
    if (method == 'network.activeLedgerSave') {
      return networkActiveLedgerSave(p);
    }
    _fail('UNKNOWN_METHOD', '未知网络设置操作：$method');
  }

  // ==================== INTERNAL SERVER / PEER REPLAY HELPERS ====================

  Json _syncExportFullSnapshot() => {
    'snapshot': _snapshot(),
    'summary': _summary(),
  };

  Json _syncApplyFullSnapshot(Json p) {
    final raw = Map<String, dynamic>.from(p['snapshot'] as Map);
    final tables = <String, List<Json>>{
      for (final t in _tables)
        t: (raw[t] as List? ?? const [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList(),
    };
    _applyingRemoteSync = true;
    try {
      _replaceTables(tables);
      imports.clear();
      previews.clear();
      inspections.clear();
    } finally {
      _applyingRemoteSync = false;
    }
    return {'applied': true, 'summary': _summary()};
  }

  void _dropConflictingScheduleDuplicates(_Tables tables) {
    final incomingOccs = tables['schedule_occurrences'];
    if (incomingOccs == null || incomingOccs.isEmpty) return;
    final droppedTxIds = <String>{};
    for (final occ in incomingOccs) {
      final occId = occ['id'];
      final incomingTx = occ['tx'];
      if (occId is! String || incomingTx is! String || incomingTx.isEmpty) {
        continue;
      }
      final existing = rows(
        'SELECT state,tx FROM schedule_occurrences WHERE id=?',
        [occId],
      ).firstOrNull;
      if (existing == null) continue;
      final state = existing['state'];
      if (state != 'posted' && state != 'matched') continue;
      final existingTx = existing['tx'];
      if (existingTx is! String || existingTx.isEmpty) continue;
      if (existingTx == incomingTx) continue;
      final existingTxRow = rows(
        'SELECT deleted FROM transactions WHERE id=?',
        [existingTx],
      ).firstOrNull;
      if (existingTxRow == null || existingTxRow['deleted'] == 1) continue;
      droppedTxIds.add(incomingTx);
    }
    if (droppedTxIds.isEmpty) return;
    tables['transactions']?.removeWhere(
      (r) => droppedTxIds.contains(r['id']),
    );
    tables['wallet_entries']?.removeWhere(
      (r) => droppedTxIds.contains(r['tx']),
    );
    tables['wallet_pocket_entries']?.removeWhere(
      (r) => droppedTxIds.contains(r['tx']),
    );
    tables['report_items']?.removeWhere(
      (r) => droppedTxIds.contains(r['tx']),
    );
    tables['transaction_ledgers']?.removeWhere(
      (r) => droppedTxIds.contains(r['tx']),
    );
    tables['csv_imports']?.removeWhere(
      (r) => droppedTxIds.contains(r['tx']),
    );
    tables['pending']?.removeWhere(
      (r) => droppedTxIds.contains(r['posted']),
    );
    tables['schedule_occurrences']?.removeWhere(
      (r) => droppedTxIds.contains(r['tx']),
    );
  }

  int _reconcileMergedStateTransitions(_Tables tables) {
    var updated = 0;
    for (final row in tables['pending'] ?? const <Json>[]) {
      final id = row['id'];
      if (id is! String || id.isEmpty) continue;
      if (row['state'] != 'settled' || row['posted'] != id) continue;
      final existing = rows(
        'SELECT version,state,posted FROM pending WHERE id=?',
        [id],
      ).firstOrNull;
      if (existing == null || existing['state'] != 'pending') continue;
      if (rows('SELECT 1 FROM transactions WHERE id=?', [id]).isEmpty) {
        continue;
      }
      final existingVer = (existing['version'] as num?)?.toInt() ?? 1;
      final incomingVer = (row['version'] as num?)?.toInt() ?? existingVer + 1;
      final nextVer = incomingVer > existingVer ? incomingVer : existingVer + 1;
      db.execute(
        "UPDATE pending SET state='settled',posted=id,version=?,modified_at=? WHERE id=?",
        [nextVer, row['modified_at'] ?? now, id],
      );
      updated++;
    }
    const openOccStates = {'scheduled', 'reminder', 'pending'};
    const closedOccStates = {'posted', 'skipped', 'matched'};
    for (final row in tables['schedule_occurrences'] ?? const <Json>[]) {
      final id = row['id'];
      final nextState = row['state'];
      if (id is! String || id.isEmpty || !closedOccStates.contains(nextState)) {
        continue;
      }
      final existing = rows(
        'SELECT version,state FROM schedule_occurrences WHERE id=?',
        [id],
      ).firstOrNull;
      if (existing == null || !openOccStates.contains(existing['state'])) {
        continue;
      }
      final txId = row['tx'];
      if (txId is String &&
          txId.isNotEmpty &&
          rows('SELECT 1 FROM transactions WHERE id=?', [txId]).isEmpty) {
        continue;
      }
      final existingVer = (existing['version'] as num?)?.toInt() ?? 1;
      final incomingVer = (row['version'] as num?)?.toInt() ?? existingVer + 1;
      final nextVer = incomingVer > existingVer ? incomingVer : existingVer + 1;
      db.execute(
        '''UPDATE schedule_occurrences
           SET state=?,draft=?,reason=?,version=?,tx=?,terms=?
           WHERE id=?''',
        [
          nextState,
          row['draft'],
          row['reason'],
          nextVer,
          txId,
          row['terms'] ?? '{}',
          id,
        ],
      );
      updated++;
    }
    return updated;
  }

  Json _syncMergeSnapshot(Json p) {
    final raw = Map<String, dynamic>.from(p['snapshot'] as Map);
    final tables = <String, List<Json>>{
      for (final t in _tables)
        t: (raw[t] as List? ?? const [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList(),
    };
    _dropConflictingScheduleDuplicates(tables);
    final errors = <Json>[];
    _applyingRemoteSync = true;
    try {
      final res = _merge(tables, errors);
      final reconciled = _reconcileMergedStateTransitions(tables);
      if (errors.isNotEmpty) {
        // Fallback: if row-level conflicts exist during merge, skip conflicting rows cleanly.
        return {
          'added': (res['added'] as int) + reconciled,
          'skipped': (res['skipped'] as int) + errors.length,
          'errors': errors,
        };
      }
      if (reconciled > 0) {
        return {
          'added': (res['added'] as int) + reconciled,
          'skipped': res['skipped'],
        };
      }
      return res;
    } finally {
      _applyingRemoteSync = false;
    }
  }

  Json _syncPurgeTransaction(Json args) {
    final id = _req(args, 'id');
    final row = rows(
      'SELECT * FROM transactions WHERE id=?',
      [id],
    ).firstOrNull;
    if (row == null) {
      return {'id': id, 'purged': true, 'alreadyAbsent': true};
    }
    if (rows(
      'SELECT 1 FROM transactions WHERE parent=? LIMIT 1',
      [id],
    ).isNotEmpty) {
      _fail('DEPENDENT_RECORDS', '请先彻底删除该笔交易关联的退款记录');
    }
    if (row['deleted'] != 1) {
      db.execute(
        'UPDATE transactions SET deleted=1,version=version+1,modified_at=? WHERE id=?',
        [now, id],
      );
    }
    _purgeTxRow(id);
    return {'id': id, 'purged': true};
  }

  Json _syncPurgeWallet(Json args, {bool skipLocked = false}) {
    final id = _req(args, 'id');
    final exists = rows('SELECT 1 FROM wallets WHERE id=?', [id]);
    if (exists.isEmpty) {
      return {'id': id, 'purged': true, 'alreadyAbsent': true};
    }
    final raw = rows('$_walletQuery WHERE w.id=?', [id]).firstOrNull;
    if (raw == null) {
      db.execute('DELETE FROM accounts WHERE wallet=?', [id]);
      db.execute('DELETE FROM wallets WHERE id=?', [id]);
      return {'id': id, 'purged': true};
    }
    if (raw['locked'] != 0) {
      if (skipLocked) return {'id': id, 'purged': false, 'skipped': true};
      _fail('DEPENDENT_RECORDS', '该钱包仍有关联交易、计划或待扣记录，无法彻底删除');
    }
    if (raw['deleted'] != 1) {
      db.execute(
        'UPDATE wallets SET deleted=1,deleted_at=?,version=version+1 WHERE id=?',
        [now, id],
      );
    }
    db.execute('DELETE FROM accounts WHERE wallet=?', [id]);
    db.execute('DELETE FROM wallets WHERE id=?', [id]);
    return {'id': id, 'purged': true};
  }

  Json _syncEmptyTrash(Json args) {
    final rawTxIds = args['transactionIds'];
    final rawWalletIds = args['walletIds'];
    final txIds = rawTxIds is List
        ? rawTxIds.map((e) => e.toString()).where((e) => e.isNotEmpty).toSet()
        : <String>{};
    final walletIds = rawWalletIds is List
        ? rawWalletIds.map((e) => e.toString()).where((e) => e.isNotEmpty).toSet()
        : <String>{};
    final childTxs = <String>[];
    final parentTxs = <String>[];
    for (final id in txIds) {
      final row = rows(
        'SELECT parent FROM transactions WHERE id=?',
        [id],
      ).firstOrNull;
      if (row == null) continue;
      if (row['parent'] != null) {
        childTxs.add(id);
      } else {
        parentTxs.add(id);
      }
    }
    var purgedTx = 0;
    for (final id in [...childTxs, ...parentTxs]) {
      final row = rows(
        'SELECT deleted FROM transactions WHERE id=?',
        [id],
      ).firstOrNull;
      if (row == null) continue;
      if (rows(
        'SELECT 1 FROM transactions WHERE parent=? LIMIT 1',
        [id],
      ).isNotEmpty) {
        continue;
      }
      if (row['deleted'] != 1) {
        db.execute(
          'UPDATE transactions SET deleted=1,version=version+1,modified_at=? WHERE id=?',
          [now, id],
        );
      }
      _purgeTxRow(id);
      purgedTx++;
    }
    var purgedWallets = 0;
    for (final id in walletIds) {
      final res = _syncPurgeWallet({'id': id}, skipLocked: true);
      if (res['purged'] == true && res['alreadyAbsent'] != true) {
        purgedWallets++;
      }
    }
    return {
      'purgedTransactions': purgedTx,
      'purgedWallets': purgedWallets,
      'purged': true,
    };
  }

  Json _syncRestoreWalletSnapshot(Json snapshot) {
    final w = _obj(snapshot['wallet']);
    final id = _req(w, 'id');
    if (rows('SELECT 1 FROM wallets WHERE id=?', [id]).isNotEmpty) {
      return {'id': id, 'restored': false, 'alreadyPresent': true};
    }
    db.execute(
      '''INSERT INTO wallets(id,name,version,archived,prepaid,included,meta,deleted,deleted_at)
      VALUES(?,?,?,?,?,?,?,?,?)''',
      [
        id,
        w['name'],
        w['version'],
        w['archived'],
        w['prepaid'],
        w['included'],
        w['meta'],
        w['deleted'],
        w['deleted_at'],
      ],
    );
    for (final raw in (snapshot['accounts'] as List? ?? const [])) {
      if (raw is! Map) continue;
      final a = _obj(raw);
      db.execute(
        '''INSERT OR REPLACE INTO accounts(id,wallet,currency,opening,since_day)
        VALUES(?,?,?,?,?)''',
        [a['id'], a['wallet'] ?? id, a['currency'], a['opening'], a['since_day']],
      );
    }
    for (final raw in (snapshot['pockets'] as List? ?? const [])) {
      if (raw is! Map) continue;
      final pk = _obj(raw);
      db.execute(
        '''INSERT OR IGNORE INTO wallet_pockets(wallet,currency,opening,since_day)
        VALUES(?,?,?,?)''',
        [pk['wallet'] ?? id, pk['currency'], pk['opening'], pk['since_day']],
      );
    }
    return {'id': id, 'restored': true};
  }

  void _syncRestoreTxAncillary(String txId, Json item) {
    for (final raw in (item['pending'] as List? ?? const [])) {
      if (raw is! Map) continue;
      final m = _obj(raw);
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
          m['posted'] ?? txId,
          m['ledger'] ?? 'ledger_daily',
        ],
      );
    }
    for (final raw in (item['csvImports'] as List? ?? const [])) {
      if (raw is! Map) continue;
      final m = _obj(raw);
      db.execute(
        'INSERT OR IGNORE INTO csv_imports(fingerprint,tx) VALUES(?,?)',
        [m['fingerprint'], m['tx'] ?? txId],
      );
    }
  }

  Json _syncApplyUndoTransactionState(Json item) {
    final id = _req(item, 'id');
    if (item['absent'] == true) {
      if (rows('SELECT 1 FROM transactions WHERE id=?', [id]).isEmpty) {
        return {'id': id, 'deleted': true, 'alreadyAbsent': true};
      }
      _purgeTxRow(id);
      return {'id': id, 'deleted': true};
    }
    final existing = rows(
      'SELECT * FROM transactions WHERE id=?',
      [id],
    ).firstOrNull;
    if (item['deleted'] == true) {
      final version = item['version'] is num
          ? (item['version'] as num).toInt()
          : (existing == null ? 1 : (existing['version'] as int) + 1);
      if (existing == null) {
        final draft = _obj(item['draft']);
        final links = (item['linkedLedgerIds'] as List? ?? const [])
            .map((e) => e.toString())
            .toList();
        final planned = plan(draft, historical: true);
        final savedId = _save(
          null,
          planned,
          pendingId: id,
          linkedLedgerIds: links,
        );
        db.execute(
          'UPDATE transactions SET deleted=1,version=?,modified_at=? WHERE id=?',
          [version, now, savedId],
        );
        _syncRestoreTxAncillary(savedId, item);
        return {'id': id, 'deleted': true, 'recreated': true};
      }
      db.execute(
        'UPDATE transactions SET deleted=1,version=?,modified_at=? WHERE id=?',
        [version, now, id],
      );
      _syncRestoreTxAncillary(id, item);
      return {'id': id, 'deleted': true};
    }
    final draft = _obj(item['draft']);
    final links = (item['linkedLedgerIds'] as List? ?? const [])
        .map((e) => e.toString())
        .toList();
    final planned = plan(draft, historical: true, old: existing);
    final savedId = _save(
      existing,
      planned,
      pendingId: id,
      linkedLedgerIds: links,
    );
    if (item['version'] is num) {
      db.execute('UPDATE transactions SET version=? WHERE id=?', [
        (item['version'] as num).toInt(),
        savedId,
      ]);
    }
    _syncRestoreTxAncillary(savedId, item);
    return detail(savedId);
  }

  Json _syncApplyUndo(Json args) {
    final kind = (args['kind'] ?? '').toString();
    if (kind == 'transactions') {
      for (final rawId in (args['deletePendingIds'] as List? ?? const [])) {
        final pid = rawId.toString();
        if (pid.isNotEmpty) {
          db.execute('DELETE FROM pending WHERE id=?', [pid]);
        }
      }
      var count = 0;
      for (final raw in (args['items'] as List? ?? const [])) {
        if (raw is Map) {
          _syncApplyUndoTransactionState(_obj(raw));
          count++;
        }
      }
      return {'applied': true, 'count': count};
    }
    if (kind == 'restore') {
      var wallets = 0;
      var txs = 0;
      for (final raw in (args['wallets'] as List? ?? const [])) {
        if (raw is Map) {
          _syncRestoreWalletSnapshot(_obj(raw));
          wallets++;
        }
      }
      for (final raw in (args['transactions'] as List? ?? const [])) {
        if (raw is Map) {
          _syncApplyUndoTransactionState(_obj(raw));
          txs++;
        }
      }
      return {'applied': true, 'wallets': wallets, 'count': txs};
    }
    if (kind == 'pending') {
      final txId = (args['txId'] ?? args['pendingId'] ?? '').toString();
      if (txId.isNotEmpty &&
          rows('SELECT 1 FROM transactions WHERE id=?', [txId]).isNotEmpty) {
        _purgeTxRow(txId);
      }
      final rawPending = args['pending'];
      if (rawPending is Map) {
        final m = _obj(rawPending);
        db.execute(
          '''INSERT INTO pending(id,version,state,account,category,ordered_us,draft,estimate,modified_at,posted,ledger)
          VALUES(?,?,?,?,?,?,?,?,?,?,?)
          ON CONFLICT(id) DO UPDATE SET
          version=excluded.version,state=excluded.state,account=excluded.account,
          category=excluded.category,ordered_us=excluded.ordered_us,draft=excluded.draft,
          estimate=excluded.estimate,modified_at=excluded.modified_at,
          posted=excluded.posted,ledger=excluded.ledger''',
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
      return {'applied': true};
    }
    if (kind == 'occurrence') {
      final txId = args['txId']?.toString();
      if (txId != null && txId.isNotEmpty) {
        final txRow = rows(
          'SELECT 1 FROM transactions WHERE id=?',
          [txId],
        ).firstOrNull;
        if (txRow != null) {
          if (rows(
            'SELECT 1 FROM transactions WHERE parent=? LIMIT 1',
            [txId],
          ).isNotEmpty) {
            _fail('DEPENDENT_RECORDS', '请先处理关联退款');
          }
          _purgeTxRow(txId);
        }
      }
      final key = _req(args, 'occurrenceId');
      final rawOcc = args['occurrence'];
      if (rawOcc is Map) {
        final o = _obj(rawOcc);
        db.execute(
          '''INSERT INTO schedule_occurrences(id,schedule_id,scheduled_date,state,draft,reason,version,tx,terms)
          VALUES(?,?,?,?,?,?,?,?,?)
          ON CONFLICT(id) DO UPDATE SET
          schedule_id=excluded.schedule_id,scheduled_date=excluded.scheduled_date,
          state=excluded.state,draft=excluded.draft,reason=excluded.reason,
          version=excluded.version,tx=excluded.tx,terms=excluded.terms''',
          [
            o['id'],
            o['schedule_id'],
            o['scheduled_date'],
            o['state'],
            o['draft'],
            o['reason'],
            o['version'],
            o['tx'],
            o['terms'] ?? '{}',
          ],
        );
      } else {
        db.execute('DELETE FROM schedule_occurrences WHERE id=?', [key]);
      }
      return {'applied': true};
    }
    _fail('INVALID_ARGUMENT', '未知撤销同步类型：$kind');
  }

  Json _syncApplyRemoteChange(Json p) {
    final method = _req(p, 'method');
    final args = Map<String, dynamic>.from(p['args'] as Map? ?? const {});
    _applyingRemoteSync = true;
    try {
      if (method == '_syncMergeSnapshot') {
        return _syncMergeSnapshot(args);
      }
      if (method == '_syncBatchCommit') {
        final exec = _executeBatch({...args, 'skipIneligible': true});
        return {...exec.result, 'applied': true};
      }
      if (method == '_syncPurgeTransaction') {
        return _syncPurgeTransaction(args);
      }
      if (method == '_syncPurgeWallet') {
        return _syncPurgeWallet(args);
      }
      if (method == '_syncEmptyTrash') {
        return _syncEmptyTrash(args);
      }
      if (method == '_syncApplyUndo') {
        return _syncApplyUndo(args);
      }
      if (method == '_syncImportRollback') {
        final removed = _optionalMap(args['removed']) ?? const <String, dynamic>{};
        var deletedCount = 0;
        // 1. Remove leaf/dependent tables referencing transactions first.
        for (final table in [
          'csv_imports',
          'schedule_occurrences',
          'subscriptions',
          'schedules',
          'pending',
        ]) {
          final entries = removed[table];
          if (entries is! List) continue;
          for (final raw in entries) {
            if (raw is! Map) continue;
            final keyMap = _obj(raw);
            if (keyMap.isEmpty) continue;
            final where = keyMap.keys.map((k) => '$k=?').join(' AND ');
            db.execute('SAVEPOINT sp_rb');
            try {
              db.execute('DELETE FROM $table WHERE $where', keyMap.values.toList());
              deletedCount++;
            } catch (_) {
              db.execute('ROLLBACK TO sp_rb');
            } finally {
              db.execute('RELEASE sp_rb');
            }
          }
        }
        // 2. Purge rolled-back transactions (child refunds first, then parents).
        final txEntries = removed['transactions'];
        if (txEntries is List) {
          final ids = [
            for (final raw in txEntries)
              if (raw is Map && raw['id'] is String) raw['id'] as String,
          ];
          final childTxs = <String>[];
          final parentTxs = <String>[];
          for (final id in ids) {
            final row = rows(
              'SELECT parent FROM transactions WHERE id=?',
              [id],
            ).firstOrNull;
            if (row == null) continue;
            if (row['parent'] != null) {
              childTxs.add(id);
            } else {
              parentTxs.add(id);
            }
          }
          for (final id in [...childTxs, ...parentTxs]) {
            if (rows('SELECT 1 FROM transactions WHERE parent=? LIMIT 1', [id])
                .isNotEmpty) {
              continue;
            }
            if (rows('SELECT 1 FROM transactions WHERE id=?', [id]).isEmpty) {
              continue;
            }
            _purgeTxRow(id);
            deletedCount++;
          }
        }
        // 3. Remove remaining catalog rows in reverse dependency order, skipping any in-use rows.
        for (final table in [
          'templates',
          'categories',
          'payment_channel_wallets',
          'payment_channels',
          'wallet_pockets',
          'accounts',
          'wallets',
          'ledgers',
          'rates',
          'currencies',
        ]) {
          final entries = removed[table];
          if (entries is! List) continue;
          for (final raw in entries) {
            if (raw is! Map) continue;
            final keyMap = _obj(raw);
            if (keyMap.isEmpty) continue;
            final where = keyMap.keys.map((k) => '$k=?').join(' AND ');
            db.execute('SAVEPOINT sp_rb');
            try {
              db.execute('DELETE FROM $table WHERE $where', keyMap.values.toList());
              deletedCount++;
            } catch (_) {
              db.execute('ROLLBACK TO sp_rb');
            } finally {
              db.execute('RELEASE sp_rb');
            }
          }
        }
        return {'rolledBack': true, 'deletedCount': deletedCount};
      }
      if (method == '_syncLinkAll') {
        final target = _req(args, 'targetLedgerId');
        final linked = args['linked'] == true;
        final ids = (args['ids'] as List? ?? const [])
            .map((e) => e.toString())
            .where((e) => e.isNotEmpty)
            .toList();
        var affected = 0;
        if (rows('SELECT 1 FROM ledgers WHERE id=?', [target]).isNotEmpty) {
          for (final id in ids) {
            final row = rows(
              'SELECT ledger,deleted,version FROM transactions WHERE id=?',
              [id],
            ).firstOrNull;
            if (row == null || row['deleted'] == 1 || row['ledger'] == target) {
              continue;
            }
            final exists = rows(
              'SELECT 1 FROM transaction_ledgers WHERE tx=? AND ledger=? AND is_primary=0',
              [id, target],
            ).isNotEmpty;
            if (linked && !exists) {
              db.execute(
                'INSERT OR IGNORE INTO transaction_ledgers(tx,ledger,is_primary) VALUES(?,?,0)',
                [id, target],
              );
              db.execute(
                'UPDATE transactions SET version=version+1,modified_at=? WHERE id=?',
                [now, id],
              );
              affected++;
            } else if (!linked && exists) {
              db.execute(
                'DELETE FROM transaction_ledgers WHERE tx=? AND ledger=? AND is_primary=0',
                [id, target],
              );
              db.execute(
                'UPDATE transactions SET version=version+1,modified_at=? WHERE id=?',
                [now, id],
              );
              affected++;
            }
          }
        }
        return {'applied': true, 'affectedCount': affected};
      }
      if (method == '_syncScheduleState') {
        final id = _req(args, 'id');
        final s = _obj(args['schedule']);
        final existing = rows(
          'SELECT * FROM schedules WHERE id=?',
          [id],
        ).firstOrNull;
        if (existing != null && args['expectedVersion'] != null) {
          _checkVersion(
            {'expectedVersion': args['expectedVersion']},
            existing['version'] as int,
          );
        }
        if (existing == null) {
          db.execute(
            '''INSERT INTO schedules(id,name,start_date,rule,draft,mode,state,version,paused_at,ledger,category,source,destination,currency)
            VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?)''',
            [
              id,
              s['name'],
              s['start_date'],
              s['rule'],
              s['draft'],
              s['mode'],
              s['state'],
              (s['version'] as num?)?.toInt() ?? 1,
              s['paused_at'],
              s['ledger'],
              s['category'],
              s['source'],
              s['destination'],
              s['currency'],
            ],
          );
        } else {
          db.execute(
            '''UPDATE schedules
            SET name=?,start_date=?,rule=?,draft=?,mode=?,state=?,version=version+1,paused_at=?,
                ledger=?,category=?,source=?,destination=?,currency=?
            WHERE id=?''',
            [
              s['name'],
              s['start_date'],
              s['rule'],
              s['draft'],
              s['mode'],
              s['state'],
              s['paused_at'],
              s['ledger'],
              s['category'],
              s['source'],
              s['destination'],
              s['currency'],
              id,
            ],
          );
        }
        final incomingOccs = (args['occurrences'] as List? ?? const [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        final incomingIds = {
          for (final o in incomingOccs)
            if (o['id'] is String) o['id'] as String,
        };
        for (final existingOcc in rows(
          "SELECT id FROM schedule_occurrences WHERE schedule_id=? AND state='scheduled'",
          [id],
        )) {
          final oid = existingOcc['id'] as String;
          if (!incomingIds.contains(oid)) {
            db.execute('DELETE FROM schedule_occurrences WHERE id=?', [oid]);
          }
        }
        for (final o in incomingOccs) {
          final oid = o['id'];
          if (oid is! String || oid.isEmpty) continue;
          final state = (o['state'] ?? '').toString();
          if (o['tx'] != null) continue; // posted/matched rows are managed by _syncOccurrenceOp / syncDue
          final cur = rows(
            'SELECT state FROM schedule_occurrences WHERE id=?',
            [oid],
          ).firstOrNull;
          if (cur != null &&
              (cur['state'] == 'posted' || cur['state'] == 'matched')) {
            continue;
          }
          db.execute(
            '''INSERT INTO schedule_occurrences(id,schedule_id,scheduled_date,state,draft,reason,version,tx,terms)
            VALUES(?,?,?,?,?,?,?,?,?)
            ON CONFLICT(id) DO UPDATE SET
            state=excluded.state,draft=excluded.draft,reason=excluded.reason,
            version=excluded.version,terms=excluded.terms''',
            [
              oid,
              id,
              o['scheduled_date'],
              state,
              o['draft'],
              o['reason'],
              o['version'],
              null,
              o['terms'] ?? '{}',
            ],
          );
        }
        return _bySchedule(id);
      }
      if (method == '_syncOccurrenceOp') {
        final occId = _req(args, 'occurrenceId');
        final action = (args['action'] ?? '').toString();
        final occRow = _obj(args['occurrence']);
        final createdTx = _optionalMap(args['createdTx']);
        final existing = rows(
          'SELECT * FROM schedule_occurrences WHERE id=?',
          [occId],
        ).firstOrNull;
        if (existing != null) {
          final st = existing['state'];
          if (st == 'posted' || st == 'matched') {
            if (createdTx != null && existing['tx'] == createdTx['id']) {
              return {'occurrenceId': occId, 'status': st, 'applied': true};
            }
            if (action == 'matchTransaction' &&
                occRow['tx'] != null &&
                existing['tx'] == occRow['tx']) {
              return {'occurrenceId': occId, 'status': st, 'applied': true};
            }
            _fail('OCCURRENCE_ALREADY_POSTED', '本期已在另一台设备入账', {
              'transactionId': existing['tx'],
            });
          }
          if (st == 'skipped') {
            if (action == 'skip') {
              return {'occurrenceId': occId, 'status': 'skipped', 'applied': true};
            }
            _fail('NOT_EDITABLE', '本期已在另一台设备跳过');
          }
          if (args['expectedVersion'] != null) {
            _checkVersion(
              {'expectedVersion': args['expectedVersion']},
              existing['version'] as int,
            );
          }
        }
        if (createdTx != null) {
          final txId = _req(createdTx, 'id');
          if (rows('SELECT 1 FROM transactions WHERE id=?', [txId]).isEmpty) {
            final draft = _obj(createdTx['draft']);
            final links = (createdTx['linkedLedgerIds'] as List? ?? const [])
                .map((e) => e.toString())
                .toList();
            final planned = plan(
              {...draft, 'linkedLedgerIds': links},
              historical: true,
            );
            _save(null, planned, pendingId: txId, linkedLedgerIds: links);
          }
        }
        final txRef = occRow['tx']?.toString();
        if (txRef != null &&
            txRef.isNotEmpty &&
            rows('SELECT 1 FROM transactions WHERE id=?', [txRef]).isEmpty) {
          _fail('NOT_FOUND', '匹配的目标交易不存在');
        }
        final nextVer = existing == null
            ? ((occRow['version'] as num?)?.toInt() ?? 1)
            : (existing['version'] as int) + 1;
        db.execute(
          '''INSERT INTO schedule_occurrences(id,schedule_id,scheduled_date,state,draft,reason,version,tx,terms)
          VALUES(?,?,?,?,?,?,?,?,?)
          ON CONFLICT(id) DO UPDATE SET
          state=excluded.state,draft=excluded.draft,reason=excluded.reason,
          version=excluded.version,tx=excluded.tx,terms=excluded.terms''',
          [
            occId,
            occRow['schedule_id'],
            occRow['scheduled_date'],
            occRow['state'],
            occRow['draft'],
            occRow['reason'],
            nextVer,
            occRow['tx'],
            occRow['terms'] ?? '{}',
          ],
        );
        return {
          'occurrenceId': occId,
          'status': occRow['state'],
          'version': nextVer,
          'transactionId': occRow['tx'],
          'applied': true,
        };
      }
      if (method == '_syncPendingSave') {
        final id = _req(args, 'id');
        final isCreate = args['isCreate'] == true;
        final row = _obj(args['row']);
        final existing = rows(
          'SELECT * FROM pending WHERE id=?',
          [id],
        ).firstOrNull;
        if (isCreate) {
          if (existing != null) return pendingDetail(id);
          db.execute(
            '''INSERT INTO pending(id,version,state,account,category,ordered_us,draft,estimate,modified_at,posted,ledger)
            VALUES(?,?,?,?,?,?,?,?,?,?,?)''',
            [
              id,
              (row['version'] as num?)?.toInt() ?? 1,
              row['state'] ?? 'pending',
              row['account'],
              row['category'],
              row['ordered_us'],
              row['draft'],
              row['estimate'],
              row['modified_at'] ?? now,
              row['posted'],
              row['ledger'] ?? 'ledger_daily',
            ],
          );
          return pendingDetail(id);
        }
        if (existing == null) {
          db.execute(
            '''INSERT INTO pending(id,version,state,account,category,ordered_us,draft,estimate,modified_at,posted,ledger)
            VALUES(?,?,?,?,?,?,?,?,?,?,?)''',
            [
              id,
              (row['version'] as num?)?.toInt() ?? 1,
              row['state'] ?? 'pending',
              row['account'],
              row['category'],
              row['ordered_us'],
              row['draft'],
              row['estimate'],
              row['modified_at'] ?? now,
              row['posted'],
              row['ledger'] ?? 'ledger_daily',
            ],
          );
          return pendingDetail(id);
        }
        if (existing['state'] == 'settled' && row['state'] != 'settled') {
          _fail('PENDING_CLOSED', '该待扣款已在另一台设备确认实扣');
        }
        if (args['expectedVersion'] != null) {
          _checkVersion(
            {'expectedVersion': args['expectedVersion']},
            existing['version'] as int,
          );
        }
        db.execute(
          '''UPDATE pending
          SET version=version+1,state=?,account=?,category=?,ordered_us=?,draft=?,estimate=?,modified_at=?,posted=?,ledger=?
          WHERE id=?''',
          [
            row['state'],
            row['account'],
            row['category'],
            row['ordered_us'],
            row['draft'],
            row['estimate'],
            row['modified_at'] ?? now,
            row['posted'],
            row['ledger'] ?? 'ledger_daily',
            id,
          ],
        );
        return pendingDetail(id);
      }
      if (method == '_syncPendingSettle') {
        final id = _req(args, 'id');
        final draft = _obj(args['draft']);
        final links = (args['linkedLedgerIds'] as List? ?? const [])
            .map((e) => e.toString())
            .toList();
        final pendingRow = _obj(args['pending']);
        final existingPending = rows(
          'SELECT * FROM pending WHERE id=?',
          [id],
        ).firstOrNull;
        final existingTx = rows(
          'SELECT * FROM transactions WHERE id=?',
          [id],
        ).firstOrNull;
        if (existingPending != null) {
          if (existingPending['state'] == 'settled') {
            _fail('PENDING_CLOSED', '该待扣款已在另一台设备确认实扣');
          }
          if (existingPending['state'] == 'cancelled' && args['force'] != true) {
            _fail('PENDING_CLOSED', '该待扣款已在另一台设备取消');
          }
          if (args['expectedVersion'] != null) {
            _checkVersion(
              {'expectedVersion': args['expectedVersion']},
              existingPending['version'] as int,
            );
          }
        }
        if (existingTx == null) {
          final planned = plan(
            {...draft, 'linkedLedgerIds': links},
            historical: true,
          );
          _save(null, planned, pendingId: id, linkedLedgerIds: links);
        }
        if (existingPending != null) {
          db.execute(
            "UPDATE pending SET state='settled',posted=id,version=version+1,modified_at=? WHERE id=?",
            [pendingRow['modified_at'] ?? now, id],
          );
        } else {
          db.execute(
            '''INSERT INTO pending(id,version,state,account,category,ordered_us,draft,estimate,modified_at,posted,ledger)
            VALUES(?,?,'settled',?,?,?,?,?,?,?,?)''',
            [
              id,
              (pendingRow['version'] as num?)?.toInt() ?? 2,
              pendingRow['account'],
              pendingRow['category'],
              pendingRow['ordered_us'],
              pendingRow['draft'],
              pendingRow['estimate'],
              pendingRow['modified_at'] ?? now,
              id,
              pendingRow['ledger'] ?? 'ledger_daily',
            ],
          );
        }
        return {...detail(id), 'pending': pendingDetail(id)};
      }
      if (method == '_syncConvertToPending') {
        final id = _req(args, 'id');
        final pendingRow = _obj(args['pending']);
        final existingTx = rows(
          'SELECT * FROM transactions WHERE id=?',
          [id],
        ).firstOrNull;
        if (existingTx != null) {
          if (args['expectedVersion'] != null && args['force'] != true) {
            _checkVersion(
              {'expectedVersion': args['expectedVersion']},
              existingTx['version'] as int,
            );
          }
          if (rows(
            'SELECT 1 FROM transactions WHERE parent=? AND deleted=0 LIMIT 1',
            [id],
          ).isNotEmpty) {
            _fail('DEPENDENT_RECORDS', '请先处理关联退款');
          }
          db.execute(
            "UPDATE pending SET state='pending',posted=NULL WHERE posted=?",
            [id],
          );
          _purgeTxRow(id);
        }
        db.execute(
          '''INSERT INTO pending(id,version,state,account,category,ordered_us,draft,estimate,modified_at,posted,ledger)
          VALUES(?,?,'pending',?,?,?,?,?,?,NULL,?)
          ON CONFLICT(id) DO UPDATE SET
          version=excluded.version,state='pending',account=excluded.account,
          category=excluded.category,ordered_us=excluded.ordered_us,draft=excluded.draft,
          estimate=excluded.estimate,modified_at=excluded.modified_at,
          posted=NULL,ledger=excluded.ledger''',
          [
            id,
            (pendingRow['version'] as num?)?.toInt() ?? 1,
            pendingRow['account'],
            pendingRow['category'],
            pendingRow['ordered_us'],
            pendingRow['draft'],
            pendingRow['estimate'],
            pendingRow['modified_at'] ?? now,
            pendingRow['ledger'] ?? 'ledger_daily',
          ],
        );
        return pendingDetail(id);
      }
      if (method == '_syncTxCommit') {
        final txId = _req(args, 'id');
        final isEdit = args['isEdit'] == true;
        final draft = Map<String, dynamic>.from(args['draft'] as Map);
        final links = (args['linkedLedgerIds'] as List? ?? const [])
            .map((e) => e.toString())
            .toList();
        final existing = rows(
          'SELECT * FROM transactions WHERE id=?',
          [txId],
        ).firstOrNull;
        if (isEdit) {
          if (existing == null) _fail('NOT_FOUND', '云端找不到该交易，可能已被清理');
          if (existing['deleted'] == 1) {
            _fail('NOT_EDITABLE', '该交易已在另一台设备被移入回收站');
          }
          if (args['expectedVersion'] != null) {
            _checkVersion(
              {'expectedVersion': args['expectedVersion']},
              existing['version'] as int,
            );
          }
          _checkChildren(txId);
        } else if (existing != null) {
          // Idempotent create with same ID already present
          return detail(txId);
        }
        final planned = plan(
          {...draft, 'linkedLedgerIds': links},
          historical: true,
          old: isEdit ? existing : null,
        );
        final savedId = _save(
          isEdit ? existing : null,
          planned,
          pendingId: txId,
          linkedLedgerIds: links,
        );
        return detail(savedId);
      }

      // Self-contained entity mutations with forced IDs for exact cross-device identity
      if (args.containsKey('_forcedId')) {
        final forcedId = args.remove('_forcedId') as String;
        final forcedAcctId = args.remove('_forcedAccountId') as String?;
        final forcedScheduleId = args.remove('_forcedScheduleId') as String?;
        if (method == 'wallets.save' || method == 'accounts.open') {
          if (rows('SELECT 1 FROM wallets WHERE id=?', [forcedId]).isNotEmpty) {
            return wallet(forcedId);
          }
          final res = saveWallet(method, args);
          final genId = res['id'] as String;
          final genAcct = res['accountId'] as String;
          db.execute('PRAGMA defer_foreign_keys=ON');
          db.execute('UPDATE wallets SET id=? WHERE id=?', [forcedId, genId]);
          db.execute('UPDATE accounts SET wallet=? WHERE wallet=?', [forcedId, genId]);
          if (forcedAcctId != null) {
            db.execute('UPDATE accounts SET id=? WHERE id=?', [forcedAcctId, genAcct]);
          }
          return wallet(forcedId);
        }
        if (method == 'categories.save') {
          if (rows('SELECT 1 FROM categories WHERE id=?', [forcedId]).isNotEmpty) {
            return _category(one('SELECT * FROM categories WHERE id=?', [forcedId]));
          }
          final res = saveCategory(method, args);
          final genId = res['id'] as String;
          db.execute('UPDATE categories SET id=? WHERE id=?', [forcedId, genId]);
          return _category(one('SELECT * FROM categories WHERE id=?', [forcedId]));
        }
        if (method == 'ledgers.save') {
          if (rows('SELECT 1 FROM ledgers WHERE id=?', [forcedId]).isNotEmpty) {
            return ledgerList({'includeArchived': true});
          }
          final res = saveLedger(method, args);
          final genId = res['id'] as String;
          db.execute('UPDATE ledgers SET id=? WHERE id=?', [forcedId, genId]);
          return res..['id'] = forcedId;
        }
        if (method == 'paymentChannels.save') {
          if (rows('SELECT 1 FROM payment_channels WHERE id=?', [forcedId]).isNotEmpty) {
            return _paymentChannelView(forcedId);
          }
          final res = savePaymentChannel(method, args);
          final genId = res['id'] as String;
          db.execute('PRAGMA defer_foreign_keys=ON');
          db.execute('UPDATE payment_channels SET id=? WHERE id=?', [forcedId, genId]);
          db.execute('UPDATE payment_channel_wallets SET channel_id=? WHERE channel_id=?', [forcedId, genId]);
          return _paymentChannelView(forcedId);
        }
        if (method == 'templates.save') {
          if (rows('SELECT 1 FROM templates WHERE id=?', [forcedId]).isNotEmpty) {
            final row = one('SELECT * FROM templates WHERE id=?', [forcedId]);
            return {
              ...row,
              'archived': row['archived'] == 1,
              'draft': _decode(row['draft']),
            };
          }
          final res = template(method, args);
          final genId = res['id'] as String;
          db.execute('UPDATE templates SET id=? WHERE id=?', [forcedId, genId]);
          return res..['id'] = forcedId;
        }
        if (method == 'schedules.save') {
          if (rows('SELECT 1 FROM schedules WHERE id=?', [forcedId]).isNotEmpty) {
            return _bySchedule(forcedId);
          }
          final res = scheduling(method, args);
          final genId = res['id'] as String;
          db.execute('PRAGMA defer_foreign_keys=ON');
          db.execute('UPDATE schedules SET id=? WHERE id=?', [forcedId, genId]);
          db.execute('UPDATE schedule_occurrences SET schedule_id=? WHERE schedule_id=?', [forcedId, genId]);
          return _bySchedule(forcedId);
        }
        if (method == 'subscriptions.save') {
          if (rows('SELECT 1 FROM subscriptions WHERE id=?', [forcedId]).isNotEmpty) {
            return _subView(one('SELECT * FROM subscriptions WHERE id=?', [forcedId]));
          }
          final res = subscription(method, args);
          final genId = res['id'] as String;
          final genSchedId = res['scheduleId'] as String?;
          db.execute('PRAGMA defer_foreign_keys=ON');
          db.execute('UPDATE subscriptions SET id=? WHERE id=?', [forcedId, genId]);
          if (forcedScheduleId != null &&
              genSchedId != null &&
              rows('SELECT 1 FROM schedules WHERE id=?', [forcedScheduleId]).isEmpty) {
            db.execute('UPDATE schedules SET id=? WHERE id=?', [forcedScheduleId, genSchedId]);
            db.execute('UPDATE subscriptions SET schedule_id=? WHERE id=?', [forcedScheduleId, forcedId]);
            db.execute('UPDATE schedule_occurrences SET schedule_id=? WHERE schedule_id=?', [forcedScheduleId, genSchedId]);
          }
          return _subView(one('SELECT * FROM subscriptions WHERE id=?', [forcedId]));
        }
      }

      return route(method, args);
    } finally {
      _applyingRemoteSync = false;
    }
  }

  // ==================== PURE-LOCAL SYNC HANDLERS (ZERO HTTP IN WORKER) ====================

  Future<Json> syncCall(String method, Json p) async {
    if (method == 'sync.status') return syncStatus();
    if (method == 'sync.conflicts.list') return _syncConflictsList(p);
    if (method == 'sync.conflicts.resolve') {
      db.execute('BEGIN IMMEDIATE');
      try {
        final res = _syncResolveConflict(p);
        db.execute('COMMIT');
        return res;
      } catch (_) {
        db.execute('ROLLBACK');
        rethrow;
      }
    }
    if (method == 'sync.disconnect') {
      db.execute('BEGIN IMMEDIATE');
      try {
        final res = _syncDisconnect();
        db.execute('COMMIT');
        return res;
      } catch (_) {
        db.execute('ROLLBACK');
        rethrow;
      }
    }
    if (method == '_syncPrepareBindPreview') {
      final serverUrl = _normalizeServerUrl(_req(p, 'serverUrl'));
      final secret = _req(p, 'secret');
      final deviceName = (p['deviceName'] as String? ?? '本机设备').trim();
      final platform =
          (p['platform'] as String? ?? Platform.operatingSystem).trim();
      final existingDeviceId = _syncGet('device_id');
      final deviceId = (p['deviceId'] as String?)?.trim().isNotEmpty == true
          ? (p['deviceId'] as String).trim()
          : (existingDeviceId.isNotEmpty ? existingDeviceId : _id('dev'));
      return {
        'serverUrl': serverUrl,
        'secret': secret,
        'deviceId': deviceId,
        'deviceName': deviceName,
        'platform': platform,
        'proxy': networkProxyGet(),
        'localSummary': _summary(),
      };
    }
    if (method == '_syncPrepareBindConfirm') {
      final serverUrl = _normalizeServerUrl(_req(p, 'serverUrl'));
      final deviceId = _req(p, 'deviceId');
      final deviceName = (p['deviceName'] as String? ?? '本机设备').trim();
      final deviceToken = _req(p, 'deviceToken');
      final mode = (p['mode'] as String? ?? 'merge').trim();
      final cloudSchedulerEnabled = p['cloudSchedulerEnabled'] == true;
      final cloudTakeoverDate = (p['cloudTakeoverDate'] as String?) ?? today;
      return {
        'serverUrl': serverUrl,
        'deviceId': deviceId,
        'deviceName': deviceName,
        'deviceToken': deviceToken,
        'mode': mode,
        'cloudSchedulerEnabled': cloudSchedulerEnabled,
        'cloudTakeoverDate': cloudTakeoverDate,
        'proxy': networkProxyGet(),
        if (mode == 'upload_local' || mode == 'merge') 'snapshot': _snapshot(),
      };
    }
    if (method == '_syncCommitBindConfirm') {
      final serverUrl = _req(p, 'serverUrl');
      final deviceId = _req(p, 'deviceId');
      final deviceName = (p['deviceName'] as String? ?? '本机设备').trim();
      final deviceToken = _req(p, 'deviceToken');
      final mode = (p['mode'] as String? ?? 'merge').trim();
      final credentialKey = p['credentialKey'] as String?;
      final boot = Map<String, dynamic>.from(p['boot'] as Map);

      final sealed = await _sealSyncToken(deviceToken, credentialKey);
      _sessionSyncToken = deviceToken;

      db.execute('BEGIN IMMEDIATE');
      try {
        if (mode == 'use_remote' || mode == 'merge') {
          _syncApplyFullSnapshot({'snapshot': boot['snapshot']});
        }
        db.execute('DELETE FROM sync_outbox');
        db.execute('DELETE FROM sync_conflicts');
        _syncSet('enabled', 'true');
        _syncSet('server_url', serverUrl);
        _syncSet('device_id', deviceId);
        _syncSet('device_name', deviceName);
        _syncSet('baseline_epoch', (boot['baselineEpoch'] ?? '').toString());
        _syncSet('last_seq', '${boot['latestSeq'] ?? 0}');
        _syncSet('last_synced_at', now);
        _syncSet(
          'cloud_scheduler_enabled',
          (boot['cloudSchedulerEnabled'] == true).toString(),
        );
        _syncSet(
          'cloud_takeover_date',
          (boot['cloudTakeoverDate'] ?? '').toString(),
        );
        _syncSet('paused_after_restore', 'false');
        _syncDelete('last_error');
        if (sealed != null) {
          _syncSet('sealed_token', sealed);
        } else {
          _syncDelete('sealed_token');
        }
        db.execute('COMMIT');
      } catch (_) {
        db.execute('ROLLBACK');
        rethrow;
      }

      return {
        'bound': true,
        'mode': mode,
        'status': syncStatus(),
      };
    }
    if (method == '_syncPrepareAuth') {
      if (!_syncEnabled) _fail('SYNC_CONFIG', '尚未绑定多端同步服务器');
      final token = await _requireSyncToken(p);
      return {
        'serverUrl': _syncGet('server_url'),
        'token': token,
        'proxy': networkProxyGet(),
      };
    }
    if (method == '_syncPrepareRun') {
      if (!_syncEnabled) {
        _fail('SYNC_CONFIG', '尚未绑定多端同步服务器');
      }
      if (_syncGet('paused_after_restore') == 'true') {
        _fail('SYNC_REBUILD_REQUIRED', '整库覆盖恢复后已暂停同步，请重新绑定同步基线');
      }
      final token = await _requireSyncToken(p);
      final outbox = rows('SELECT * FROM sync_outbox ORDER BY id ASC');
      return {
        'serverUrl': _syncGet('server_url'),
        'deviceId': _syncGet('device_id'),
        'baselineEpoch': _syncGet('baseline_epoch'),
        'lastSeq': int.tryParse(_syncGet('last_seq', '0')) ?? 0,
        'token': token,
        'proxy': networkProxyGet(),
        'outbox': [
          for (final r in outbox)
            {
              'opId': r['op_id'],
              'method': r['method'],
              'args': _decode(r['args_json']),
              'entityType': r['entity_type'],
              'entityId': r['entity_id'],
              if (r['local_snapshot'] != null)
                'localSnapshot': _decode(r['local_snapshot']),
              'createdAt': r['created_at'],
            },
        ],
      };
    }
    if (method == '_syncApplyPush') {
      final pushRes = Map<String, dynamic>.from(p['pushRes'] as Map);
      final accepted = (pushRes['accepted'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      final conflicts = (pushRes['conflicts'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      int pushedCount = 0;
      int newConflicts = 0;
      db.execute('BEGIN IMMEDIATE');
      try {
        for (final a in accepted) {
          db.execute('DELETE FROM sync_outbox WHERE op_id=?', [a['opId']]);
          pushedCount++;
        }
        for (final c in conflicts) {
          db.execute('DELETE FROM sync_outbox WHERE op_id=?', [c['opId']]);
          db.execute(
            '''INSERT OR REPLACE INTO sync_conflicts(
               id,op_id,code,message,entity_type,entity_id,method,args_json,
               local_snapshot,remote_snapshot,status,created_at
             ) VALUES(?,?,?,?,?,?,?,?,?,?,'open',?)''',
            [
              _id('conf'),
              c['opId'],
              c['code'],
              c['message'],
              c['entityType'] ?? '',
              c['entityId'] ?? '',
              c['method'] ?? '',
              jsonEncode(c['args'] ?? const {}),
              c['localSnapshot'] == null ? null : jsonEncode(c['localSnapshot']),
              c['remoteSnapshot'] == null
                  ? null
                  : jsonEncode(c['remoteSnapshot']),
              now,
            ],
          );
          newConflicts++;
        }
        db.execute('COMMIT');
      } catch (_) {
        db.execute('ROLLBACK');
        rethrow;
      }
      return {'pushedCount': pushedCount, 'newConflicts': newConflicts};
    }
    if (method == '_syncApplyPull') {
      final pullRes = Map<String, dynamic>.from(p['pullRes'] as Map);
      final deviceId = p['deviceId'] as String;
      var baselineEpoch = p['baselineEpoch'] as String;
      var lastSeq = (p['lastSeq'] as num).toInt();
      final rebuildRequired = pullRes['rebuildRequired'] == true;
      final remoteChanges = (pullRes['changes'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      final remoteSnapshot = pullRes['snapshot'];

      bool rebuilt = false;
      int pulledCount = 0;
      db.execute('BEGIN IMMEDIATE');
      try {
        if (rebuildRequired || remoteSnapshot is Map) {
          _syncApplyFullSnapshot({
            'snapshot': Map<String, dynamic>.from(remoteSnapshot as Map),
          });
          rebuilt = rebuildRequired;
          pulledCount =
              remoteChanges.where((c) => c['deviceId'] != deviceId).length;
        } else {
          for (final ch in remoteChanges) {
            if (ch['deviceId'] == deviceId) continue;
            try {
              _syncApplyRemoteChange({
                'opId': ch['opId'],
                'method': ch['method'],
                'args': ch['args'],
                'entityType': ch['entityType'],
                'entityId': ch['entityId'],
              });
              pulledCount++;
            } on LedgerException {
              rebuilt = true;
            }
          }
        }
        baselineEpoch = (pullRes['baselineEpoch'] ?? baselineEpoch).toString();
        lastSeq = (pullRes['latestSeq'] as num? ?? lastSeq).toInt();
        _syncSet('baseline_epoch', baselineEpoch);
        _syncSet('last_seq', '$lastSeq');
        _syncSet('last_synced_at', now);
        _syncSet(
          'cloud_scheduler_enabled',
          (pullRes['cloudSchedulerEnabled'] == true).toString(),
        );
        _syncDelete('last_error');
        db.execute('COMMIT');
      } catch (_) {
        db.execute('ROLLBACK');
        rethrow;
      }
      return {
        'rebuilt': rebuilt,
        'pulledCount': pulledCount,
        'baselineEpoch': baselineEpoch,
        'lastSeq': lastSeq,
        'needsFullAlign': rebuilt && remoteSnapshot == null,
      };
    }
    if (method == '_syncApplyFullAlign') {
      final fullRes = Map<String, dynamic>.from(p['fullRes'] as Map);
      if (fullRes['snapshot'] is Map) {
        db.execute('BEGIN IMMEDIATE');
        try {
          _syncApplyFullSnapshot({
            'snapshot': Map<String, dynamic>.from(fullRes['snapshot'] as Map),
          });
          if (fullRes['latestSeq'] != null) {
            _syncSet('last_seq', '${fullRes['latestSeq']}');
          }
          db.execute('COMMIT');
        } catch (_) {
          db.execute('ROLLBACK');
          rethrow;
        }
      }
      return {'ok': true};
    }
    if (method == '_syncRecordError') {
      final msg = (p['message'] ?? '').toString();
      db.execute('BEGIN IMMEDIATE');
      try {
        _syncSet('last_error', msg);
        db.execute('COMMIT');
      } catch (_) {
        db.execute('ROLLBACK');
      }
      return {'ok': true};
    }
    if (method == '_syncSaveSchedulerState') {
      final res = Map<String, dynamic>.from(p['res'] as Map);
      db.execute('BEGIN IMMEDIATE');
      try {
        _syncSet(
          'cloud_scheduler_enabled',
          (res['cloudSchedulerEnabled'] == true).toString(),
        );
        if (res['cloudTakeoverDate'] is String) {
          _syncSet('cloud_takeover_date', res['cloudTakeoverDate'] as String);
        }
        db.execute('COMMIT');
      } catch (_) {
        db.execute('ROLLBACK');
        rethrow;
      }
      return res;
    }
    _fail('UNKNOWN_METHOD', '未知同步操作：$method');
  }

  String _normalizeServerUrl(String raw) {
    final s = raw.trim().replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.tryParse(s);
    if (uri == null ||
        !uri.hasScheme ||
        (uri.scheme != 'http' && uri.scheme != 'https')) {
      _invalid('serverUrl', '请输入有效的 http:// 或 https:// 服务端地址');
    }
    return s;
  }

  Future<String> _requireSyncToken(Json p) async {
    final overrideToken = (p['deviceToken'] as String?)?.trim();
    if (overrideToken != null && overrideToken.isNotEmpty) {
      _sessionSyncToken = overrideToken;
      return overrideToken;
    }
    final token = await _unsealSyncToken(p['credentialKey'] as String?);
    if (token == null || token.isEmpty) {
      _fail('SYNC_UNAUTHORIZED', '未解锁设备同步凭据，请重新验证或提供设备安全密钥');
    }
    return token;
  }
}

/// Top-level non-blocking HTTP helper executed OUTSIDE the SQLite Isolate.
Future<Json> _syncHttpRequest(
  String httpMethod,
  String url, {
  required Json proxy,
  String? bearer,
  Json? body,
}) async {
  final client = _buildHttpClient(
    proxy: proxy,
    connectionTimeout: const Duration(seconds: 15),
  );
  try {
    final uri = Uri.parse(url);
    final req = await client.openUrl(httpMethod, uri);
    req.headers.set(HttpHeaders.acceptHeader, 'application/json');
    if (bearer != null && bearer.isNotEmpty) {
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $bearer');
    }
    if (body != null) {
      req.headers.contentType = ContentType.json;
      final rawBytes = utf8.encode(jsonEncode(body));
      if (rawBytes.length >= 4096) {
        final compressed = gzip.encode(rawBytes);
        req.headers.set(HttpHeaders.contentEncodingHeader, 'gzip');
        req.contentLength = compressed.length;
        req.add(compressed);
      } else {
        req.contentLength = rawBytes.length;
        req.add(rawBytes);
      }
    }
    final resp = await req.close().timeout(const Duration(seconds: 60));
    final raw = await utf8.decoder.bind(resp).join();
    final decoded = raw.trim().isEmpty ? <String, dynamic>{} : _decode(raw);
    if (resp.statusCode >= 200 && resp.statusCode < 300) {
      return decoded;
    }
    final code = (decoded['code'] ?? 'SYNC_ERROR').toString();
    final msg =
        (decoded['message'] ?? '同步服务端返回 HTTP ${resp.statusCode}').toString();
    throw LedgerException(code, msg, {
      'status': resp.statusCode,
      if (decoded['details'] is Map)
        ...Map<String, dynamic>.from(decoded['details'] as Map),
    }, resp.statusCode >= 500);
  } on LedgerException {
    rethrow;
  } on TimeoutException {
    throw const LedgerException(
      'SYNC_OFFLINE',
      '连接同步服务器超时，已保持离线模式',
      {},
      true,
    );
  } on SocketException catch (e) {
    throw LedgerException('SYNC_OFFLINE', '无法连接同步服务器：${e.message}', {}, true);
  } catch (e) {
    throw LedgerException('SYNC_ERROR', '同步请求失败：$e');
  } finally {
    client.close(force: true);
  }
}
