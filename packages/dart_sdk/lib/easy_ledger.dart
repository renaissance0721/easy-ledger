/// Offline ledger. All database access runs on a dedicated isolate.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart' show sha256;
import 'package:cryptography/cryptography.dart' as crypt;
import 'package:csv/csv.dart';
import 'package:path/path.dart' as paths;
import 'package:xml/xml.dart';

import 'package:sqlite3/sqlite3.dart';

part 'src/database.dart';
part 'src/catalog.dart';
part 'src/accounting.dart';
part 'src/history.dart';
part 'src/reports.dart';
part 'src/demo.dart';
part 'src/rates.dart';
part 'src/schedules.dart';
part 'src/subscriptions.dart';
part 'src/migration.dart';
part 'src/backup.dart';
part 'src/webdav.dart';
part 'src/pending.dart';
part 'src/links.dart';
part 'src/batch.dart';
part 'src/sync.dart';

typedef Json = Map<String, dynamic>;
const _sdkVersion = '0.4.0-dev.1';

class LedgerException implements Exception {
  final String code, message;
  final Json details;
  final bool retryable;
  const LedgerException(
    this.code,
    this.message, [
    this.details = const {},
    this.retryable = false,
  ]);

  Json toJson() => {
    'code': code,
    'message': message,
    'details': details,
    'fieldErrors': {if (details['field'] != null) details['field']: message},
    'retryable': retryable,
  };
  @override
  String toString() => '$code: $message';
}

final _random = Random.secure();
String _id(String prefix) =>
    '${prefix}_${base64Url.encode(List.generate(16, (_) => _random.nextInt(256))).replaceAll('=', '')}';

HttpClient _buildHttpClient({
  Json? proxy,
  Duration connectionTimeout = const Duration(seconds: 12),
}) {
  final client = HttpClient()..connectionTimeout = connectionTimeout;
  final mode = (proxy?['mode'] ?? 'system').toString();
  if (mode == 'direct') {
    client.findProxy = (_) => 'DIRECT';
  } else if (mode == 'http') {
    final host = (proxy?['host'] ?? '').toString().trim();
    final port = (proxy?['port'] as num? ?? 0).toInt();
    if (host.isNotEmpty && port > 0 && port <= 65535) {
      client.findProxy = (uri) {
        final h = uri.host.toLowerCase();
        if (h == '127.0.0.1' || h == 'localhost' || h == '::1') {
          return 'DIRECT';
        }
        return 'PROXY $host:$port';
      };
    }
  } else {
    client.findProxy = HttpClient.findProxyFromEnvironment;
  }
  return client;
}

/// Use a single instance per database and close it when the application exits.
class EasyLedger {
  late final SendPort _worker;
  final _pending = <int, Completer<Json>>{};
  int _seq = 0;
  Future<void>? _closing;
  Future<void>? _syncRunInFlight;
  bool _stopped = false;
  EasyLedger._();

  static String operationId() => _id('op');

  /// Preserve the calendar date displayed in the form, including its offset.
  static String timestamp([DateTime? value]) {
    final t = value ?? DateTime.now();
    if (t.isUtc) return t.toIso8601String();
    final minutes = t.timeZoneOffset.inMinutes;
    String padded(int n) => n.toString().padLeft(2, '0');
    final offset =
        '${padded(minutes.abs() ~/ 60)}:${padded(minutes.abs() % 60)}';
    return '${t.toIso8601String()}${minutes < 0 ? '-' : '+'}$offset';
  }

  static Future<EasyLedger> open({required String path, String? today}) {
    if (path.trim().isEmpty || path == ':memory:') {
      throw ArgumentError.value(path, 'path');
    }
    return _start(File(path).absolute.path, false, today);
  }

  /// Isolated in-memory SQLite, using exactly the same rules as a real file.
  static Future<EasyLedger> mock({bool seeded = true, String? today}) =>
      _start(null, seeded, today);

  static Future<EasyLedger> _start(
    String? path,
    bool seeded,
    String? today,
  ) async {
    final port = ReceivePort();
    final client = EasyLedger._();
    final ready = Completer<EasyLedger>();
    port.listen((dynamic msg) {
      if (msg is SendPort) {
        client._worker = msg;
        ready.complete(client);
      } else if (msg is (int, Object)) {
        final (index, value) = msg;
        if (index == 0) {
          ready.completeError(value);
        } else {
          final c = client._pending.remove(index)!;
          if (value is Json) {
            c.complete(value);
          } else {
            c.completeError(value);
          }
        }
      } else {
        client._stopped = true;
        const error = LedgerException('ENGINE_STOPPED', '本地引擎已关闭');
        if (!ready.isCompleted) ready.completeError(error);
        for (final c in client._pending.values) {
          c.completeError(error);
        }
        client._pending.clear();
        port.close();
      }
    });
    try {
      await Isolate.spawn(
        _serve,
        (port.sendPort, path, seeded, today),
        onExit: port.sendPort,
        onError: port.sendPort,
        debugName: 'easy_ledger',
      );
      return await ready.future;
    } catch (_) {
      port.close();
      rethrow;
    }
  }

  /// Arguments and results must be JSON-compatible. Reuse operationId for a retry.
  Future<Json> call(String method, [Json args = const {}]) async {
    if (method.startsWith('_')) _fail('UNKNOWN_METHOD', '未公开的操作');
    if (!method.startsWith('backup.') &&
        !method.startsWith('sync.') &&
        _containsCredential(args)) {
      _invalid('credentials', '请仅在专用备份或同步设置中提供凭据');
    }
    if (_closing != null || _stopped) {
      throw const LedgerException('ENGINE_STOPPED', '本地引擎已关闭');
    }
    // Never wait on the network in the SQL worker or hold a database lock.
    if (method == 'rates.refresh') {
      final lookup = await _send('_lookup', args);
      final proxy = await _send('network.proxyGet', const {});
      final quote = await _fetchRate(lookup, proxy: proxy);
      if (_closing != null || _stopped) _fail('ENGINE_STOPPED', '本地引擎已关闭');
      return _send('_cacheRate', quote);
    }
    if (const {
      'sync.bindPreview',
      'sync.bindConfirm',
      'sync.run',
      'sync.devices.list',
      'sync.devices.revoke',
      'sync.devices.delete',
      'sync.scheduler.configure',
      'sync.scheduler.runs',
    }.contains(method)) {
      return _runSyncNetworkCall(method, args);
    }
    return _send(method, args);
  }

  /// Executes sync HTTP calls OUTSIDE the SQLite Isolate so local reads/writes
  /// (like opening Transaction Details) are NEVER blocked by network latency.
  Future<Json> _runSyncNetworkCall(String method, Json args) async {
    if (method == 'sync.run') {
      // Serialize overlapping sync.run calls without blocking any other SQL queries.
      while (_syncRunInFlight != null) {
        await _syncRunInFlight;
      }
      final gate = Completer<void>();
      _syncRunInFlight = gate.future;
      try {
        return await _execSyncRun(args);
      } finally {
        _syncRunInFlight = null;
        gate.complete();
      }
    }
    if (method == 'sync.bindPreview') {
      final prep = await _send('_syncPrepareBindPreview', args);
      final bindRes = await _syncHttpRequest(
        'POST',
        '${prep['serverUrl']}/api/v1/devices/bind',
        proxy: Map<String, dynamic>.from(prep['proxy'] as Map),
        body: {
          'secret': prep['secret'],
          'deviceId': prep['deviceId'],
          'deviceName': prep['deviceName'],
          'platform': prep['platform'],
        },
      );
      return {
        'serverUrl': prep['serverUrl'],
        'deviceId': prep['deviceId'],
        'deviceName': prep['deviceName'],
        'deviceToken': bindRes['deviceToken'],
        'baselineEpoch': bindRes['baselineEpoch'],
        'latestSeq': bindRes['latestSeq'],
        'cloudSchedulerEnabled': bindRes['cloudSchedulerEnabled'] == true,
        'cloudTakeoverDate': bindRes['cloudTakeoverDate'],
        'localSummary': prep['localSummary'],
        'serverSummary': bindRes['serverSummary'],
      };
    }
    if (method == 'sync.bindConfirm') {
      final prep = await _send('_syncPrepareBindConfirm', args);
      final boot = await _syncHttpRequest(
        'POST',
        '${prep['serverUrl']}/api/v1/sync/bootstrap',
        proxy: Map<String, dynamic>.from(prep['proxy'] as Map),
        bearer: prep['deviceToken'] as String,
        body: {
          'mode': prep['mode'],
          'cloudSchedulerEnabled': prep['cloudSchedulerEnabled'],
          'cloudTakeoverDate': prep['cloudTakeoverDate'],
          if (prep['snapshot'] != null) 'snapshot': prep['snapshot'],
        },
      );
      if (_closing != null || _stopped) _fail('ENGINE_STOPPED', '本地引擎已关闭');
      return _send('_syncCommitBindConfirm', {
        ...args,
        'serverUrl': prep['serverUrl'],
        'deviceId': prep['deviceId'],
        'deviceName': prep['deviceName'],
        'deviceToken': prep['deviceToken'],
        'mode': prep['mode'],
        'boot': boot,
      });
    }
    final auth = await _send('_syncPrepareAuth', args);
    final serverUrl = auth['serverUrl'] as String;
    final token = auth['token'] as String;
    final proxy = Map<String, dynamic>.from(auth['proxy'] as Map);
    if (method == 'sync.devices.list') {
      return _syncHttpRequest(
        'GET',
        '$serverUrl/api/v1/devices',
        proxy: proxy,
        bearer: token,
      );
    }
    if (method == 'sync.devices.revoke') {
      final deviceId = _req(args, 'deviceId');
      return _syncHttpRequest(
        'POST',
        '$serverUrl/api/v1/devices/revoke',
        proxy: proxy,
        bearer: token,
        body: {'deviceId': deviceId},
      );
    }
    if (method == 'sync.devices.delete') {
      final deviceId = _req(args, 'deviceId');
      return _syncHttpRequest(
        'POST',
        '$serverUrl/api/v1/devices/delete',
        proxy: proxy,
        bearer: token,
        body: {'deviceId': deviceId},
      );
    }
    if (method == 'sync.scheduler.runs') {
      return _syncHttpRequest(
        'GET',
        '$serverUrl/api/v1/sync/scheduler/runs',
        proxy: proxy,
        bearer: token,
      );
    }
    if (method == 'sync.scheduler.configure') {
      final res = await _syncHttpRequest(
        'POST',
        '$serverUrl/api/v1/sync/scheduler',
        proxy: proxy,
        bearer: token,
        body: {
          if (args['enabled'] is bool) 'enabled': args['enabled'],
          if (args['takeoverDate'] is String)
            'takeoverDate': args['takeoverDate'],
          if (args['runNow'] == true) 'runNow': true,
          if (args['asOfDate'] is String) 'asOfDate': args['asOfDate'],
        },
      );
      if (_closing != null || _stopped) _fail('ENGINE_STOPPED', '本地引擎已关闭');
      return _send('_syncSaveSchedulerState', {'res': res});
    }
    _fail('UNKNOWN_METHOD', '未知同步操作：$method');
  }

  Future<Json> _execSyncRun(Json args) async {
    final prep = await _send('_syncPrepareRun', args);
    final serverUrl = prep['serverUrl'] as String;
    final deviceId = prep['deviceId'] as String;
    final baselineEpoch = prep['baselineEpoch'] as String;
    final lastSeq = (prep['lastSeq'] as num).toInt();
    final token = prep['token'] as String;
    final proxy = Map<String, dynamic>.from(prep['proxy'] as Map);
    final outbox = (prep['outbox'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();

    int pushedCount = 0;
    int newConflicts = 0;

    try {
      // 1. Push outbox changes (non-blocking HTTP!)
      if (outbox.isNotEmpty) {
        final pushRes = await _syncHttpRequest(
          'POST',
          '$serverUrl/api/v1/sync/push',
          proxy: proxy,
          bearer: token,
          body: {
            'deviceId': deviceId,
            'baselineEpoch': baselineEpoch,
            'changes': outbox,
          },
        );
        if (_closing != null || _stopped) _fail('ENGINE_STOPPED', '本地引擎已关闭');
        final appliedPush = await _send('_syncApplyPush', {'pushRes': pushRes});
        pushedCount = (appliedPush['pushedCount'] as num).toInt();
        newConflicts = (appliedPush['newConflicts'] as num).toInt();
      }

      // 2. Pull remote changes since lastSeq (non-blocking HTTP!)
      final pullRes = await _syncHttpRequest(
        'GET',
        '$serverUrl/api/v1/sync/pull?sinceSeq=$lastSeq&baselineEpoch=${Uri.encodeQueryComponent(baselineEpoch)}${newConflicts > 0 ? '&snapshot=1' : ''}',
        proxy: proxy,
        bearer: token,
      );
      if (_closing != null || _stopped) _fail('ENGINE_STOPPED', '本地引擎已关闭');
      final appliedPull = await _send('_syncApplyPull', {
        'pullRes': pullRes,
        'deviceId': deviceId,
        'baselineEpoch': baselineEpoch,
        'lastSeq': lastSeq,
      });
      var rebuilt = appliedPull['rebuilt'] == true;
      final pulledCount = (appliedPull['pulledCount'] as num).toInt();
      final nextEpoch = (appliedPull['baselineEpoch'] ?? baselineEpoch) as String;

      // 3. If incremental replay flagged divergence, perform one authoritative snapshot align.
      if (appliedPull['needsFullAlign'] == true) {
        final fullRes = await _syncHttpRequest(
          'GET',
          '$serverUrl/api/v1/sync/pull?sinceSeq=0&baselineEpoch=${Uri.encodeQueryComponent(nextEpoch)}&snapshot=1',
          proxy: proxy,
          bearer: token,
        );
        if (_closing != null || _stopped) _fail('ENGINE_STOPPED', '本地引擎已关闭');
        await _send('_syncApplyFullAlign', {'fullRes': fullRes});
        rebuilt = true;
      }

      final status = await _send('sync.status', const {});
      return {
        'pushedCount': pushedCount,
        'pulledCount': pulledCount,
        'conflictCount': newConflicts,
        'rebuilt': rebuilt,
        'status': status,
      };
    } on LedgerException catch (e) {
      if (_closing == null && !_stopped) {
        try {
          await _send('_syncRecordError', {'message': e.message});
        } catch (_) {}
      }
      rethrow;
    }
  }

  /// Internal server-only bridge for EasyLedgerSyncServer (snapshot & remote replay).
  Future<Json> serverCall(String method, [Json args = const {}]) async {
    if (!method.startsWith('_sync')) {
      _fail('UNKNOWN_METHOD', '仅支持同步服务端内部操作');
    }
    if (_closing != null || _stopped) {
      throw const LedgerException('ENGINE_STOPPED', '本地引擎已关闭');
    }
    return _send(method, args);
  }

  Future<Json> _send(String method, Json args) {
    final n = ++_seq;
    final c = _pending[n] = Completer<Json>();
    _worker.send((n, method, args));
    return c.future;
  }

  Future<void> close() =>
      _closing ??= _stopped ? Future.value() : _send('_close', {}).then((_) {});
}

void _serve((SendPort, String?, bool, String?) init) async {
  final (out, path, seeded, today) = init;
  late final _Store store;
  Database? database;
  try {
    if (path != null) File(path).parent.createSync(recursive: true);
    database = path == null ? sqlite3.openInMemory() : sqlite3.open(path);
    store = _Store(database, today);
    store.init(path);
    if (seeded) store.demo();
  } catch (e) {
    database?.close();
    out.send((0, _error(e)));
    return;
  }
  final requests = ReceivePort();
  out.send(requests.sendPort);
  // Serialize asynchronous maintenance with the ordinary SQL operations.
  await for (final message in requests) {
    final (n, method, args) = message as (int, String, Json);
    try {
      if (method == '_close') {
        requests.close();
        store.dav.close();
        store.db.close();
        out.send((n, <String, dynamic>{}));
        return;
      }
      final result =
          method.startsWith('network.')
          ? store.networkCall(method, args)
          : (method.startsWith('sync.') ||
                  const {
                    '_syncPrepareBindPreview',
                    '_syncPrepareBindConfirm',
                    '_syncCommitBindConfirm',
                    '_syncPrepareAuth',
                    '_syncPrepareRun',
                    '_syncApplyPush',
                    '_syncApplyPull',
                    '_syncApplyFullAlign',
                    '_syncRecordError',
                    '_syncSaveSchedulerState',
                  }.contains(method))
          ? await store.syncCall(method, args)
          : method.startsWith('backup.') ||
              (method.startsWith('export.') && args.containsKey('operationId'))
          ? await store.maintenance(method, args)
          : store.run(method, args);
      out.send((n, result));
    } catch (e) {
      out.send((n, _error(e)));
    }
  }
}

LedgerException _error(Object e) {
  if (e is LedgerException) return e;
  if (e is SqliteException) {
    if (e.resultCode == 5 || e.resultCode == 6) {
      return const LedgerException('BUSY', '数据库繁忙，请重试', {}, true);
    }
    return LedgerException('STORAGE_ERROR', '本地数据库读写失败', {
      'sqliteCode': e.extendedResultCode,
    });
  }
  if (e is FileSystemException) {
    return const LedgerException('STORAGE_ERROR', '无法访问数据库目录');
  }
  if (e is FormatException ||
      e is TypeError ||
      e is JsonUnsupportedObjectError) {
    return const LedgerException('INVALID_ARGUMENT', '请检查字段类型或格式');
  }
  return LedgerException('INTERNAL', '本地引擎发生错误', {
    'type': e.runtimeType.toString(),
  });
}

bool _containsCredential(Object? v) {
  if (v is List) return v.any(_containsCredential);
  if (v is! Map) return false;
  return v.entries.any(
    (e) =>
        const {
          'password',
          'passphrase',
          'credentialkey',
          'apikey',
          'token',
          'accesstoken',
          'refreshtoken',
          'authorization',
          'webdavpassword',
        }.contains(
          e.key.toString().toLowerCase().replaceAll(RegExp('[-_]'), ''),
        ) ||
        _containsCredential(e.value),
  );
}

Never _fail(String code, String msg, [Json data = const {}]) =>
    throw LedgerException(code, msg, data);
Never _invalid(String field, [String msg = '请检查输入']) =>
    _fail('INVALID_ARGUMENT', msg, {'field': field});
String _req(Json j, String key) {
  final s = j[key];
  if (s is! String || s.trim().isEmpty || s.length > 4096) {
    _invalid(key, '缺少字段或格式不正确');
  }
  return s.trim();
}

Json _obj(dynamic v) =>
    v is Map ? Map<String, dynamic>.from(v) : _invalid('object');
Json _decode(dynamic text) => _obj(jsonDecode(text as String));
String _date(DateTime d) => d.toIso8601String().substring(0, 10);
DateTime _day(String s) {
  final d = DateTime.tryParse('${s}T00:00:00Z');
  if (d == null ||
      s.length != 10 ||
      _date(d) != s ||
      d.year < 1900 ||
      d.year > 9998) {
    _invalid('date', '日期应为 YYYY-MM-DD');
  }
  return d;
}

DateTime _timestamp(String s) {
  final d = DateTime.tryParse(s);
  if (d == null ||
      !RegExp(
        r'^\d{4}-\d\d-\d\dT(?:[01]\d|2[0-3]):[0-5]\d:[0-5]\d(?:\.\d{1,6})?(?:Z|[+-](?:[01]\d|2[0-3]):[0-5]\d)$',
      ).hasMatch(s)) {
    _invalid('occurredAt', '请携带时间与时区偏移');
  }
  _day(s.substring(0, 10));
  return d;
}

int _minor(dynamic value, {bool signed = false, bool zero = false}) {
  final m = _obj(value);
  if (m['currency'] != 'CNY') {
    _fail('UNSUPPORTED_CURRENCY', '账户金额须用 CNY，外币标价请填 originalMoney');
  }
  final s = _req(m, 'amount');
  if (!RegExp(r'^-?\d{1,12}(?:\.\d{1,2})?$').hasMatch(s)) {
    _invalid('amount', '金额须为十进制字符串，最多两位小数');
  }
  final parts = s.replaceFirst('-', '').split('.');
  final cents =
      int.parse(parts.first) * 100 +
      (parts.length == 2 ? int.parse(parts.last.padRight(2, '0')) : 0);
  if (!zero && cents == 0 || !signed && s.startsWith('-')) {
    _invalid('amount', '金额不符合交易要求');
  }
  return s.startsWith('-') ? -cents : cents;
}

String _fmt(int n) =>
    '${n < 0 ? '-' : ''}${n.abs() ~/ 100}.${(n.abs() % 100).toString().padLeft(2, '0')}';
Json _money(int n) => {'amount': _fmt(n), 'currency': 'CNY'};
void _checkVersion(Json p, int actual) {
  if (p['expectedVersion'] != actual) {
    _fail('VERSION_CONFLICT', '记录已变化，请重新查看', {'version': actual});
  }
}
