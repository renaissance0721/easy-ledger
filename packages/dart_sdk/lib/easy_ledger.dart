/// Offline ledger. All database access runs on a dedicated isolate.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:sqlite3/sqlite3.dart';

part 'src/database.dart';
part 'src/catalog.dart';
part 'src/accounting.dart';
part 'src/history.dart';
part 'src/reports.dart';
part 'src/demo.dart';

typedef Json = Map<String, dynamic>;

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

/// Use a single instance per database and close it when the application exits.
class EasyLedger {
  late final SendPort _worker;
  final _pending = <int, Completer<Json>>{};
  int _seq = 0;
  Future<void>? _closing;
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

  static Future<EasyLedger> open({required String path}) {
    if (path.trim().isEmpty || path == ':memory:') {
      throw ArgumentError.value(path, 'path');
    }
    return _start(File(path).absolute.path, false, null);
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

void _serve((SendPort, String?, bool, String?) init) {
  final (out, path, seeded, today) = init;
  late final _Store store;
  Database? database;
  try {
    if (path != null) File(path).parent.createSync(recursive: true);
    database = path == null ? sqlite3.openInMemory() : sqlite3.open(path);
    store = _Store(database, today);
    store.init();
    if (seeded) store.demo();
  } catch (e) {
    database?.close();
    out.send((0, _error(e)));
    return;
  }
  final requests = ReceivePort();
  out.send(requests.sendPort);
  requests.listen((dynamic message) {
    final (n, method, args) = message as (int, String, Json);
    try {
      if (method == '_close') {
        requests.close();
        store.db.close();
        out.send((n, <String, dynamic>{}));
        return;
      }
      out.send((n, store.run(method, args)));
    } catch (e) {
      out.send((n, _error(e)));
    }
  });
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
  if (m['currency'] != 'CNY') _fail('UNSUPPORTED_CURRENCY', '第一阶段仅支持 CNY');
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
