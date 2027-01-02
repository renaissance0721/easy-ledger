import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:easy_ledger/easy_ledger.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

/// Self-hosted optional VPS sync server for Easy Ledger (Phase 4).
///
/// Reuses `EasyLedger` (`packages/dart_sdk`) directly as the canonical accounting
/// engine so server-side validation (refund quotas, prepaid balances, cross-ledger
/// deduplication, and cloud recurring schedule execution) is 100% identical to local.
class EasyLedgerSyncServer {
  final String dataDir;
  final String masterSecret;
  final String? fixedToday;
  final bool stripSubscriptionsOnMerge;

  late final EasyLedger _ledger;
  late final Database _meta;
  HttpServer? _http;
  Timer? _schedulerTimer;
  bool _closed = false;

  EasyLedgerSyncServer({
    required this.dataDir,
    required this.masterSecret,
    this.fixedToday,
    this.stripSubscriptionsOnMerge = false,
  });

  int get port => _http?.port ?? 0;
  String get baseUrl => 'http://127.0.0.1:$port';

  Future<void> start({
    String host = '0.0.0.0',
    int port = 8787,
    Duration? cloudSchedulerInterval,
  }) async {
    final dir = Directory(dataDir);
    if (!dir.existsSync()) dir.createSync(recursive: true);

    final ledgerPath = p.join(dataDir, 'canonical_ledger.sqlite');
    _ledger = await EasyLedger.open(path: ledgerPath, today: fixedToday);

    final metaPath = p.join(dataDir, 'sync_meta.sqlite');
    _meta = sqlite3.open(metaPath);
    _meta.execute('PRAGMA journal_mode=WAL');
    _meta.execute('PRAGMA busy_timeout=5000');
    _initMetaSchema();

    _http = await HttpServer.bind(host, port);
    _http!.listen(_handleRequest);

    if (cloudSchedulerInterval != null &&
        cloudSchedulerInterval > Duration.zero) {
      _schedulerTimer = Timer.periodic(cloudSchedulerInterval, (_) {
        if (_cloudSchedulerEnabled) {
          runCloudScheduler();
        }
      });
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _schedulerTimer?.cancel();
    await _http?.close(force: true);
    await _ledger.close();
    _meta.close();
  }

  void _initMetaSchema() {
    _meta.execute('''
      CREATE TABLE IF NOT EXISTS sync_settings(
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      );
      CREATE TABLE IF NOT EXISTS sync_devices(
        device_id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        platform TEXT NOT NULL,
        token_hash TEXT NOT NULL UNIQUE,
        pending_token_hash TEXT,
        pending_name TEXT,
        pending_platform TEXT,
        created_at TEXT NOT NULL,
        last_seen_at TEXT NOT NULL,
        revoked INTEGER NOT NULL DEFAULT 0
      );
      CREATE TABLE IF NOT EXISTS sync_log(
        seq INTEGER PRIMARY KEY AUTOINCREMENT,
        op_id TEXT NOT NULL UNIQUE,
        device_id TEXT NOT NULL,
        method TEXT NOT NULL,
        args_json TEXT NOT NULL,
        result_json TEXT NOT NULL,
        entity_type TEXT NOT NULL DEFAULT '',
        entity_id TEXT NOT NULL DEFAULT '',
        created_at TEXT NOT NULL
      );
      CREATE TABLE IF NOT EXISTS cloud_runs(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        ran_at TEXT NOT NULL,
        as_of_date TEXT NOT NULL,
        posted_count INTEGER NOT NULL,
        pending_count INTEGER NOT NULL,
        summary_json TEXT NOT NULL
      );
    ''');
    final devCols = _meta
        .select('PRAGMA table_info(sync_devices)')
        .map((r) => r['name'] as String)
        .toSet();
    if (!devCols.contains('pending_token_hash')) {
      _meta.execute('ALTER TABLE sync_devices ADD COLUMN pending_token_hash TEXT');
    }
    if (!devCols.contains('pending_name')) {
      _meta.execute('ALTER TABLE sync_devices ADD COLUMN pending_name TEXT');
    }
    if (!devCols.contains('pending_platform')) {
      _meta.execute('ALTER TABLE sync_devices ADD COLUMN pending_platform TEXT');
    }
    _setSettingIfAbsent('baseline_epoch', _randomToken(12));
    _setSettingIfAbsent('cloud_scheduler_enabled', 'false');
    _setSettingIfAbsent('tombstone_retention_days', '30');
    _setSettingIfAbsent('min_valid_seq', '0');
  }

  void _setSettingIfAbsent(String k, String v) {
    _meta.execute(
      'INSERT OR IGNORE INTO sync_settings(key,value) VALUES(?,?)',
      [k, v],
    );
  }

  String _getSetting(String k, [String fallback = '']) {
    final rows = _meta.select(
      'SELECT value FROM sync_settings WHERE key=?',
      [k],
    );
    return rows.isEmpty ? fallback : rows.first['value'] as String;
  }

  void _setSetting(String k, String v) {
    _meta.execute(
      'INSERT OR REPLACE INTO sync_settings(key,value) VALUES(?,?)',
      [k, v],
    );
  }

  String get _baselineEpoch => _getSetting('baseline_epoch', 'ep_init');
  bool get _cloudSchedulerEnabled =>
      _getSetting('cloud_scheduler_enabled') == 'true';
  int get _minValidSeq => int.tryParse(_getSetting('min_valid_seq', '0')) ?? 0;

  int get _latestSeq {
    final r = _meta.select('SELECT COALESCE(MAX(seq),0) AS s FROM sync_log');
    return (r.first['s'] as num).toInt();
  }

  String _nowIso() => DateTime.now().toUtc().toIso8601String();

  String _sha256(String s) => sha256.convert(utf8.encode(s)).toString();

  String _randomToken(int byteLen) {
    final rng = Random.secure();
    final bytes = List<int>.generate(byteLen, (_) => rng.nextInt(256));
    return base64UrlEncode(bytes).replaceAll('=', '');
  }

  Future<void> _handleRequest(HttpRequest req) async {
    req.response.headers.contentType = ContentType.json;
    try {
      final path = req.uri.path;
      final method = req.method;

      if (method == 'GET' && path == '/health') {
        _sendJson(req, 200, {
          'ok': true,
          'service': 'easy-ledger-sync',
          'version': '0.4.19',
          'dbVersion': 8,
          'baselineEpoch': _baselineEpoch,
          'latestSeq': _latestSeq,
          'cloudSchedulerEnabled': _cloudSchedulerEnabled,
        });
        return;
      }

      if (method == 'POST' && path == '/api/v1/devices/bind') {
        final body = await _readJsonBody(req);
        await _handleBindDevice(req, body);
        return;
      }

      // All remaining endpoints require a valid, non-revoked device Bearer token
      // (or masterSecret for administrative queries).
      // Preview-issued pending tokens are accepted ONLY for /api/v1/sync/bootstrap.
      final authDevice = _authenticate(
        req,
        allowPending: method == 'POST' && path == '/api/v1/sync/bootstrap',
      );
      if (authDevice == null) {
        _sendJson(req, 401, {
          'code': 'SYNC_UNAUTHORIZED',
          'message': '同步凭据无效或设备已被吊销，请重新绑定设备',
        });
        return;
      }

      if (method == 'GET' && path == '/api/v1/devices') {
        final list = _meta.select(
          'SELECT device_id,name,platform,created_at,last_seen_at,revoked FROM sync_devices ORDER BY created_at DESC',
        );
        _sendJson(req, 200, {
          'items': [
            for (final r in list)
              {
                'deviceId': r['device_id'],
                'name': r['name'],
                'platform': r['platform'],
                'createdAt': r['created_at'],
                'lastSeenAt': r['last_seen_at'],
                'revoked': r['revoked'] == 1,
                'current': r['device_id'] == authDevice,
              },
          ],
        });
        return;
      }

      if (method == 'POST' && path == '/api/v1/devices/revoke') {
        final body = await _readJsonBody(req);
        final targetId = (body['deviceId'] ?? '').toString().trim();
        if (targetId.isEmpty) {
          _sendJson(req, 400, {
            'code': 'INVALID_ARGUMENT',
            'message': '缺少 deviceId',
          });
          return;
        }
        _meta.execute(
          'UPDATE sync_devices SET revoked=1 WHERE device_id=?',
          [targetId],
        );
        _sendJson(req, 200, {'revoked': true, 'deviceId': targetId});
        return;
      }

      if (method == 'POST' && path == '/api/v1/devices/delete') {
        final body = await _readJsonBody(req);
        final targetId = (body['deviceId'] ?? '').toString().trim();
        if (targetId.isEmpty) {
          _sendJson(req, 400, {
            'code': 'INVALID_ARGUMENT',
            'message': '缺少 deviceId',
          });
          return;
        }
        if (targetId == authDevice) {
          _sendJson(req, 400, {
            'code': 'NOT_EDITABLE',
            'message': '不能删除当前正在同步的设备',
          });
          return;
        }
        final found = _meta.select(
          'SELECT revoked FROM sync_devices WHERE device_id=?',
          [targetId],
        );
        if (found.isEmpty) {
          _sendJson(req, 404, {
            'code': 'NOT_FOUND',
            'message': '找不到该设备记录',
          });
          return;
        }
        if (found.first['revoked'] != 1) {
          _sendJson(req, 400, {
            'code': 'DEVICE_NOT_REVOKED',
            'message': '只能彻底删除已吊销的设备，请先吊销该设备',
          });
          return;
        }
        _meta.execute(
          'DELETE FROM sync_devices WHERE device_id=?',
          [targetId],
        );
        _sendJson(req, 200, {'deleted': true, 'deviceId': targetId});
        return;
      }

      if (method == 'GET' && path == '/api/v1/sync/summary') {
        final summary = await _ledger.serverCall('_syncSnapshotSummary');
        _sendJson(req, 200, {
          ...summary,
          'baselineEpoch': _baselineEpoch,
          'latestSeq': _latestSeq,
          'cloudSchedulerEnabled': _cloudSchedulerEnabled,
          'cloudTakeoverDate': _getSetting('cloud_takeover_date'),
        });
        return;
      }

      if (method == 'POST' && path == '/api/v1/sync/bootstrap') {
        final body = await _readJsonBody(req);
        await _handleBootstrap(req, authDevice, body);
        return;
      }

      if (method == 'POST' && path == '/api/v1/sync/push') {
        final body = await _readJsonBody(req);
        await _handlePush(req, authDevice, body);
        return;
      }

      if (method == 'GET' && path == '/api/v1/sync/pull') {
        await _handlePull(req);
        return;
      }

      if (method == 'POST' && path == '/api/v1/sync/scheduler') {
        final body = await _readJsonBody(req);
        if (body['enabled'] is bool) {
          _setSetting(
            'cloud_scheduler_enabled',
            (body['enabled'] as bool) ? 'true' : 'false',
          );
        }
        if (body['takeoverDate'] is String) {
          _setSetting('cloud_takeover_date', body['takeoverDate'] as String);
        }
        Json? runResult;
        if (body['runNow'] == true) {
          runResult = await runCloudScheduler(
            asOfDate: body['asOfDate'] as String?,
          );
        }
        _sendJson(req, 200, {
          'cloudSchedulerEnabled': _cloudSchedulerEnabled,
          'cloudTakeoverDate': _getSetting('cloud_takeover_date'),
          if (runResult != null) 'lastRun': runResult,
        });
        return;
      }

      if (method == 'GET' && path == '/api/v1/sync/scheduler/runs') {
        final list = _meta.select(
          'SELECT id,ran_at,as_of_date,posted_count,pending_count,summary_json FROM cloud_runs ORDER BY id DESC LIMIT 30',
        );
        _sendJson(req, 200, {
          'cloudSchedulerEnabled': _cloudSchedulerEnabled,
          'cloudTakeoverDate': _getSetting('cloud_takeover_date'),
          'items': [
            for (final r in list)
              {
                'id': r['id'],
                'ranAt': r['ran_at'],
                'asOfDate': r['as_of_date'],
                'postedCount': r['posted_count'],
                'pendingCount': r['pending_count'],
                'summary': jsonDecode(r['summary_json'] as String),
              },
          ],
        });
        return;
      }

      _sendJson(req, 404, {
        'code': 'NOT_FOUND',
        'message': '未知同步接口：$method $path',
      });
    } on LedgerException catch (e) {
      _sendJson(req, 400, {
        'code': e.code,
        'message': e.message,
        'details': e.details,
      });
    } catch (e) {
      _sendJson(req, 500, {
        'code': 'INTERNAL',
        'message': '同步服务端异常：$e',
      });
    }
  }

  String? _authenticate(HttpRequest req, {bool allowPending = false}) {
    final header = req.headers.value(HttpHeaders.authorizationHeader) ?? '';
    if (!header.startsWith('Bearer ')) return null;
    final token = header.substring(7).trim();
    if (token.isEmpty) return null;
    if (token == masterSecret) return '_admin';
    final hash = _sha256(token);
    final found = _meta.select(
      'SELECT device_id,revoked FROM sync_devices WHERE token_hash=?',
      [hash],
    );
    if (found.isNotEmpty) {
      if (found.first['revoked'] == 1) return null;
      final deviceId = found.first['device_id'] as String;
      _meta.execute(
        'UPDATE sync_devices SET last_seen_at=? WHERE device_id=?',
        [_nowIso(), deviceId],
      );
      return deviceId;
    }
    if (allowPending) {
      final pending = _meta.select(
        'SELECT device_id FROM sync_devices WHERE pending_token_hash=?',
        [hash],
      );
      if (pending.isNotEmpty) {
        return pending.first['device_id'] as String;
      }
    }
    return null;
  }

  Future<void> _handleBindDevice(HttpRequest req, Json body) async {
    final secret = (body['secret'] ?? '').toString();
    if (secret != masterSecret) {
      _sendJson(req, 401, {
        'code': 'SYNC_UNAUTHORIZED',
        'message': '服务端访问口令错误',
      });
      return;
    }
    final deviceId = (body['deviceId'] ?? '').toString().trim();
    final deviceName = (body['deviceName'] ?? '未命名设备').toString().trim();
    final platform = (body['platform'] ?? 'unknown').toString().trim();
    if (deviceId.isEmpty) {
      _sendJson(req, 400, {
        'code': 'INVALID_ARGUMENT',
        'message': '缺少 deviceId',
      });
      return;
    }
    final token = 'eldev_${_randomToken(24)}';
    final tokenHash = _sha256(token);
    final now = _nowIso();
    final existing = _meta.select(
      'SELECT revoked FROM sync_devices WHERE device_id=?',
      [deviceId],
    );
    if (existing.isNotEmpty && existing.first['revoked'] == 0) {
      // Never overwrite an already-active device's token during preview;
      // only promote pending_token_hash when /api/v1/sync/bootstrap confirms!
      _meta.execute(
        '''UPDATE sync_devices
           SET pending_token_hash=?, pending_name=?, pending_platform=?
           WHERE device_id=?''',
        [tokenHash, deviceName, platform, deviceId],
      );
    } else {
      _meta.execute(
        '''INSERT INTO sync_devices(device_id,name,platform,token_hash,pending_token_hash,pending_name,pending_platform,created_at,last_seen_at,revoked)
           VALUES(?,?,?,?,NULL,NULL,NULL,?,?,0)
           ON CONFLICT(device_id) DO UPDATE SET
             name=excluded.name,platform=excluded.platform,
             token_hash=excluded.token_hash,pending_token_hash=NULL,
             pending_name=NULL,pending_platform=NULL,
             last_seen_at=excluded.last_seen_at,revoked=0''',
        [deviceId, deviceName, platform, tokenHash, now, now],
      );
    }
    final summary = await _ledger.serverCall('_syncSnapshotSummary');
    _sendJson(req, 200, {
      'deviceId': deviceId,
      'deviceToken': token,
      'baselineEpoch': _baselineEpoch,
      'latestSeq': _latestSeq,
      'cloudSchedulerEnabled': _cloudSchedulerEnabled,
      'cloudTakeoverDate': _getSetting('cloud_takeover_date'),
      'serverSummary': summary,
    });
  }

  Future<void> _handleBootstrap(
    HttpRequest req,
    String deviceId,
    Json body,
  ) async {
    final mode = (body['mode'] ?? 'merge').toString();
    // Promote pending preview token to active token upon confirmed bootstrap.
    final authHeader = req.headers.value(HttpHeaders.authorizationHeader) ?? '';
    if (authHeader.startsWith('Bearer ')) {
      final bearerHash = _sha256(authHeader.substring(7).trim());
      _meta.execute(
        '''UPDATE sync_devices
           SET token_hash=pending_token_hash,
               name=COALESCE(NULLIF(pending_name,''), name),
               platform=COALESCE(NULLIF(pending_platform,''), platform),
               pending_token_hash=NULL,
               pending_name=NULL,
               pending_platform=NULL,
               revoked=0,
               last_seen_at=?
           WHERE device_id=? AND pending_token_hash=?''',
        [_nowIso(), deviceId, bearerHash],
      );
    }
    if (body['cloudSchedulerEnabled'] is bool) {
      _setSetting(
        'cloud_scheduler_enabled',
        (body['cloudSchedulerEnabled'] as bool) ? 'true' : 'false',
      );
    }
    if (body['cloudTakeoverDate'] is String) {
      _setSetting('cloud_takeover_date', body['cloudTakeoverDate'] as String);
    }

    if (mode == 'upload_local') {
      final rawSnapshot = Map<String, dynamic>.from(body['snapshot'] as Map);
      final snapshot = stripSubscriptionsOnMerge
          ? _sanitizeSnapshotMap(rawSnapshot)
          : rawSnapshot;
      await _ledger.serverCall('_syncApplyFullSnapshot', {'snapshot': snapshot});
      final nextEpoch = 'ep_${_randomToken(10)}';
      _setSetting('baseline_epoch', nextEpoch);
      _meta.execute('DELETE FROM sync_log');
      _setSetting('min_valid_seq', '0');
    } else if (mode == 'merge') {
      final snapshot = body['snapshot'];
      if (snapshot is Map) {
        final normalized = Map<String, dynamic>.from(snapshot);
        final payload = stripSubscriptionsOnMerge
            ? _sanitizeSnapshotMap(normalized)
            : normalized;
        final merged = await _ledger.serverCall('_syncMergeSnapshot', {
          'snapshot': payload,
        });
        if ((merged['added'] as num? ?? 0) > 0) {
          _meta.execute(
            '''INSERT OR IGNORE INTO sync_log(op_id,device_id,method,args_json,result_json,entity_type,entity_id,created_at)
               VALUES(?,?,?,?,?,?,?,?)''',
            [
              'bootstrap_${_randomToken(8)}',
              deviceId,
              '_syncMergeSnapshot',
              '{}',
              jsonEncode(merged),
              'snapshot',
              'merge',
              _nowIso(),
            ],
          );
        }
      }
    } else if (mode != 'use_remote') {
      _sendJson(req, 400, {
        'code': 'INVALID_ARGUMENT',
        'message': '不支持的初始化模式：$mode',
      });
      return;
    }

    final needSnapshot = mode != 'upload_local';
    final full = needSnapshot
        ? await _ledger.serverCall('_syncExportFullSnapshot')
        : null;
    final summary = await _ledger.serverCall('_syncSnapshotSummary');
    _sendJson(req, 200, {
      'mode': mode,
      'baselineEpoch': _baselineEpoch,
      'latestSeq': _latestSeq,
      'cloudSchedulerEnabled': _cloudSchedulerEnabled,
      'cloudTakeoverDate': _getSetting('cloud_takeover_date'),
      'serverSummary': summary,
      if (full != null) 'snapshot': full['snapshot'],
    });
  }

  Future<void> _handlePush(
    HttpRequest req,
    String deviceId,
    Json body,
  ) async {
    final clientEpoch = (body['baselineEpoch'] ?? '').toString();
    if (clientEpoch != _baselineEpoch) {
      _sendJson(req, 409, {
        'code': 'SYNC_REBUILD_REQUIRED',
        'message': '服务端同步基线已更新，请先拉取最新快照重建基线',
        'baselineEpoch': _baselineEpoch,
        'latestSeq': _latestSeq,
      });
      return;
    }

    final rawChanges = (body['changes'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();

    final accepted = <Json>[];
    final conflicts = <Json>[];

    for (final ch in rawChanges) {
      final opId = (ch['opId'] ?? '').toString();
      final method = (ch['method'] ?? '').toString();
      final args = Map<String, dynamic>.from(ch['args'] as Map? ?? const {});
      final entityType = (ch['entityType'] ?? '').toString();
      final entityId = (ch['entityId'] ?? '').toString();
      final localSnap = ch['localSnapshot'];

      if (opId.isEmpty || method.isEmpty) continue;

      // Idempotent duplicate check by opId
      final existing = _meta.select(
        'SELECT seq,result_json FROM sync_log WHERE op_id=?',
        [opId],
      );
      if (existing.isNotEmpty) {
        accepted.add({
          'opId': opId,
          'seq': existing.first['seq'],
          'deduplicated': true,
          'result': jsonDecode(existing.first['result_json'] as String),
        });
        continue;
      }

      try {
        Json effectiveArgs = args;
        Json result;
        if (stripSubscriptionsOnMerge &&
            (method.startsWith('subscriptions.') ||
                (method == '_syncOccurrenceOp' &&
                    args['isSubscription'] == true))) {
          result = const {'ignored': true, 'reason': 'subscriptions_disabled'};
        } else {
          if (stripSubscriptionsOnMerge &&
              method == '_syncMergeSnapshot' &&
              args['snapshot'] is Map) {
            effectiveArgs = {
              ...args,
              'snapshot': _sanitizeSnapshotMap(
                Map<String, dynamic>.from(args['snapshot'] as Map),
              ),
            };
          }
          result = await _ledger.serverCall('_syncApplyRemoteChange', {
            'opId': opId,
            'method': method,
            'args': effectiveArgs,
            'entityType': entityType,
            'entityId': entityId,
          });
        }
        final now = _nowIso();
        _meta.execute(
          '''INSERT INTO sync_log(op_id,device_id,method,args_json,result_json,entity_type,entity_id,created_at)
             VALUES(?,?,?,?,?,?,?,?)''',
          [
            opId,
            deviceId,
            method,
            jsonEncode(effectiveArgs),
            jsonEncode(result),
            entityType,
            entityId,
            now,
          ],
        );
        final seq = _latestSeq;
        accepted.add({
          'opId': opId,
          'seq': seq,
          'deduplicated': false,
          'result': result,
        });
      } on LedgerException catch (e) {
        Json? remoteSnap;
        if (entityType == 'transaction' && entityId.isNotEmpty) {
          try {
            remoteSnap = await _ledger.call('transactions.detail', {
              'id': entityId,
            });
          } catch (_) {}
        } else if (entityType == 'pending' && entityId.isNotEmpty) {
          try {
            remoteSnap = await _ledger.call('pending.detail', {
              'id': entityId,
            });
          } catch (_) {}
        } else if (entityType == 'wallets' && entityId.isNotEmpty) {
          try {
            remoteSnap = await _ledger.call('wallets.detail', {
              'id': entityId,
            });
          } catch (_) {}
        } else if (entityType == 'schedules' && entityId.isNotEmpty) {
          try {
            remoteSnap = await _ledger.call('schedules.detail', {
              'id': entityId,
            });
          } catch (_) {}
        }
        conflicts.add({
          'opId': opId,
          'code': e.code,
          'message': e.message,
          'details': e.details,
          'entityType': entityType,
          'entityId': entityId,
          'method': method,
          'args': args,
          'localSnapshot': localSnap,
          'remoteSnapshot': remoteSnap,
        });
      }
    }

    _sendJson(req, 200, {
      'baselineEpoch': _baselineEpoch,
      'latestSeq': _latestSeq,
      'accepted': accepted,
      'conflicts': conflicts,
    });
  }

  Future<void> _handlePull(HttpRequest req) async {
    final sinceSeq = int.tryParse(req.uri.queryParameters['sinceSeq'] ?? '0') ?? 0;
    final clientEpoch = req.uri.queryParameters['baselineEpoch'] ?? '';
    final forceSnapshot = req.uri.queryParameters['snapshot'] == '1';

    if (clientEpoch != _baselineEpoch || sinceSeq < _minValidSeq) {
      final full = await _ledger.serverCall('_syncExportFullSnapshot');
      _sendJson(req, 200, {
        'rebuildRequired': true,
        'baselineEpoch': _baselineEpoch,
        'latestSeq': _latestSeq,
        'cloudSchedulerEnabled': _cloudSchedulerEnabled,
        'changes': const [],
        'snapshot': full['snapshot'],
      });
      return;
    }

    final rows = _meta.select(
      'SELECT seq,op_id,device_id,method,args_json,result_json,entity_type,entity_id,created_at FROM sync_log WHERE seq>? ORDER BY seq ASC',
      [sinceSeq],
    );
    final hasSnapshotMerge =
        forceSnapshot || rows.any((r) => r['method'] == '_syncMergeSnapshot');

    Json? snapshot;
    if (hasSnapshotMerge) {
      snapshot = (await _ledger.serverCall('_syncExportFullSnapshot'))['snapshot'] as Json;
    }

    _sendJson(req, 200, {
      'rebuildRequired': false,
      'baselineEpoch': _baselineEpoch,
      'latestSeq': _latestSeq,
      'cloudSchedulerEnabled': _cloudSchedulerEnabled,
      'changes': [
        for (final r in rows)
          {
            'seq': r['seq'],
            'opId': r['op_id'],
            'deviceId': r['device_id'],
            'method': r['method'],
            'args': jsonDecode(r['args_json'] as String),
            'result': jsonDecode(r['result_json'] as String),
            'entityType': r['entity_type'],
            'entityId': r['entity_id'],
            'createdAt': r['created_at'],
          },
      ],
      if (snapshot != null) 'snapshot': snapshot,
    });
  }

  /// Runs cloud recurring schedule & subscription execution on the VPS using
  /// the canonical SDK `schedules.syncDue` (stable occurrenceId prevents double-posting).
  Future<Json> runCloudScheduler({String? asOfDate}) async {
    final opId = 'cloud_syncdue_${_randomToken(8)}';
    final res = await _ledger.call('schedules.syncDue', {
      'operationId': opId,
      if (asOfDate != null) 'asOfDate': asOfDate,
    });
    final postedCount = (res['postedCount'] as num? ?? 0).toInt();
    final pendingList = (res['pending'] as List? ?? const []);
    final ranAt = _nowIso();
    final dateStr = asOfDate ??
        fixedToday ??
        DateTime.now().toIso8601String().substring(0, 10);

    _meta.execute(
      'INSERT INTO cloud_runs(ran_at,as_of_date,posted_count,pending_count,summary_json) VALUES(?,?,?,?,?)',
      [
        ranAt,
        dateStr,
        postedCount,
        pendingList.length,
        jsonEncode({
          'postedCount': postedCount,
          'pendingCount': pendingList.length,
          'posted': res['posted'] ?? const [],
        }),
      ],
    );

    if (postedCount > 0) {
      // Broadcast the authoritative snapshot change so devices pull the posted occurrence.
      _meta.execute(
        '''INSERT OR IGNORE INTO sync_log(op_id,device_id,method,args_json,result_json,entity_type,entity_id,created_at)
           VALUES(?,?,?,?,?,?,?,?)''',
        [
          opId,
          '_cloud_scheduler',
          '_syncMergeSnapshot',
          jsonEncode({'asOfDate': dateStr}),
          jsonEncode({'postedCount': postedCount}),
          'schedule',
          dateStr,
          ranAt,
        ],
      );
    }

    return {
      'ranAt': ranAt,
      'asOfDate': dateStr,
      'postedCount': postedCount,
      'pendingCount': pendingList.length,
    };
  }

  Json _sanitizeSnapshotMap(Json raw) {
    final sanitized = Map<String, dynamic>.from(raw);
    final blockedScheduleIds = <String>{};
    final rawSubs = sanitized['subscriptions'];
    if (rawSubs is List) {
      for (final item in rawSubs) {
        if (item is Map) {
          final sid = (item['schedule_id'] ?? '').toString().trim();
          if (sid.isNotEmpty) blockedScheduleIds.add(sid);
        }
      }
    }
    sanitized['subscriptions'] = const <dynamic>[];
    if (blockedScheduleIds.isNotEmpty) {
      final rawScheds = sanitized['schedules'];
      if (rawScheds is List) {
        sanitized['schedules'] = rawScheds
            .where((item) =>
                item is! Map || !blockedScheduleIds.contains(item['id']?.toString()))
            .toList();
      }
      final rawOccs = sanitized['schedule_occurrences'];
      if (rawOccs is List) {
        sanitized['schedule_occurrences'] = rawOccs
            .where((item) =>
                item is! Map ||
                !blockedScheduleIds.contains(item['schedule_id']?.toString()))
            .toList();
      }
    }
    return sanitized;
  }

  Future<Json> _readJsonBody(HttpRequest req) async {
    final isGzip = (req.headers.value(HttpHeaders.contentEncodingHeader) ?? '')
        .toLowerCase()
        .contains('gzip');
    final stream = isGzip ? req.cast<List<int>>().transform(gzip.decoder) : req;
    final raw = await utf8.decoder.bind(stream).join();
    if (raw.trim().isEmpty) return <String, dynamic>{};
    final decoded = jsonDecode(raw);
    return decoded is Map ? Map<String, dynamic>.from(decoded) : <String, dynamic>{};
  }

  void _sendJson(HttpRequest req, int status, Json body) {
    final res = req.response;
    res.statusCode = status;
    res.headers.contentType = ContentType.json;
    final bytes = utf8.encode(jsonEncode(body));
    final acceptEnc =
        (req.headers.value(HttpHeaders.acceptEncodingHeader) ?? '')
            .toLowerCase();
    if (bytes.length >= 1024 && acceptEnc.contains('gzip')) {
      final compressed = gzip.encode(bytes);
      res.headers.set(HttpHeaders.contentEncodingHeader, 'gzip');
      res.headers.set(HttpHeaders.varyHeader, 'Accept-Encoding');
      res.contentLength = compressed.length;
      res.add(compressed);
    } else {
      res.contentLength = bytes.length;
      res.add(bytes);
    }
    res.close();
  }
}
