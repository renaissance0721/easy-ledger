part of '../easy_ledger.dart';

const _kdfRounds = 600000;
const _backupFormat = 'easy-ledger-snapshot';
Never _corrupt() => _fail('BACKUP_CORRUPTED', '备份不完整、格式不受支持或校验失败');
Never _wrongKey() => _fail('WRONG_PASSPHRASE', '请输入正确的备份或设备口令');
List<int> _randomBytes(int size) =>
    List<int>.generate(size, (_) => _random.nextInt(256));
Future<crypt.SecretKey> _key(String password, List<int> salt) async {
  if (password.isEmpty) _wrongKey();
  return crypt.Pbkdf2(
    macAlgorithm: crypt.Hmac.sha256(),
    iterations: _kdfRounds,
    bits: 256,
  ).deriveKeyFromPassword(password: password, nonce: salt);
}

// ELB1 | SHA-256(payload) | mode | [salt, nonce, AES-GCM ciphertext and tag] or ZIP.
// The outer checksum detects damaged files before requesting a password.
Future<Uint8List> _seal(List<int> data, String? password) async {
  final builder = BytesBuilder();
  builder.addByte(password == null ? 0 : 1);
  if (password == null) {
    builder.add(data);
  } else {
    final salt = _randomBytes(16);
    final box = await crypt.AesGcm.with256bits().encrypt(
      data,
      secretKey: await _key(password, salt),
      aad: utf8.encode(_backupFormat),
    );
    builder.add(salt);
    builder.add(box.concatenation());
  }
  final bytes = builder.takeBytes();
  return (BytesBuilder()
        ..add(ascii.encode('ELB1'))
        ..add(sha256.convert(bytes).bytes)
        ..add(bytes))
      .takeBytes();
}

Future<Uint8List> _openEnvelope(Uint8List file, String? password) async {
  if (file.length < 38 ||
      ascii.decode(file.sublist(0, 4), allowInvalid: true) != 'ELB1') {
    _corrupt();
  }
  final data = Uint8List.sublistView(file, 36);
  if (_digest(data) !=
      file
          .sublist(4, 36)
          .map((b) => b.toRadixString(16).padLeft(2, '0'))
          .join()) {
    _corrupt();
  }
  if (data[0] == 0) return Uint8List.sublistView(data, 1);
  if (data[0] != 1 || data.length < 46) _corrupt();
  if (password == null) _wrongKey();
  final box = crypt.SecretBox.fromConcatenation(
    data.sublist(17),
    nonceLength: 12,
    macLength: 16,
  );
  try {
    return Uint8List.fromList(
      await crypt.AesGcm.with256bits().decrypt(
        box,
        secretKey: await _key(password, data.sublist(1, 17)),
        aad: utf8.encode(_backupFormat),
      ),
    );
  } on crypt.SecretBoxAuthenticationError {
    _wrongKey();
  }
}

extension _Backup on _Store {
  Json _summary() => {
    'counts': {
      for (final t in [..._tables, 'operations'])
        t: one('SELECT COUNT(*) AS n FROM $t')['n'],
    },
    'balances': _balances(),
  };
  String _backupFolder(Json p) {
    if (p['directory'] != null) return _req(p, 'directory');
    if (filePath == null) _invalid('directory', '内存账本请指定备份目录');
    return paths.join(paths.dirname(filePath!), 'EasyLedgerBackups');
  }

  String _name() =>
      '${dav.prefix}${DateTime.now().toUtc().microsecondsSinceEpoch}-${_id("copy")}.elb';
  String? _password(Json p, {bool defaultEncrypted = false}) {
    final value = p['passphrase'] as String?;
    final encrypt = p['encrypted'] ?? (value != null || defaultEncrypted);
    if (encrypt == false && value != null) {
      _invalid('encrypted', '已提供口令，不能同时关闭加密');
    }
    if (encrypt == true && (value == null || value.isEmpty)) _wrongKey();
    return value;
  }

  Future<({Uint8List bytes, Json manifest})> _makeBackup(
    String? password,
  ) async {
    final temp = Directory.systemTemp.createTempSync('easy-ledger-snapshot-');
    try {
      final file = paths.join(temp.path, 'snapshot.sqlite');
      db.execute('VACUUM INTO ?', [file]);
      // Never leak device sync tokens/outbox/conflicts into portable backups.
      final scrub = sqlite3.open(file);
      try {
        scrub.execute('DELETE FROM sync_state');
        scrub.execute('DELETE FROM sync_outbox');
        scrub.execute('DELETE FROM sync_conflicts');
        scrub.execute('VACUUM');
      } finally {
        scrub.close();
      }
      final data = _readFile(file);
      final snapshot = sqlite3.open(file, mode: OpenMode.readOnly);
      late final Json manifest;
      try {
        manifest = {
          'format': _backupFormat,
          'version': 1,
          'dbVersion': snapshot.userVersion,
          'appVersion': _sdkVersion,
          'exportedAt': now,
          'encrypted': password != null,
          'sha256': _digest(data),
          ..._Store(snapshot, fixedToday)._summary(),
        };
      } finally {
        snapshot.close();
      }
      final metadata = utf8.encode(jsonEncode(manifest));
      if (metadata.length + data.length > _maxBytes) {
        _fail('FILE_TOO_LARGE', '快照与清单超过文件上限');
      }
      final zip = _zip({'manifest.json': metadata, 'ledger.sqlite': data});
      if (zip.length + 81 > _maxBytes) _fail('FILE_TOO_LARGE', '备份超过文件上限');
      return (bytes: await _seal(zip, password), manifest: manifest);
    } finally {
      temp.deleteSync(recursive: true);
    }
  }

  Future<Json> _inspectOrRestore(
    Json p,
    Uint8List bytes,
    String source, {
    required bool restore,
  }) async {
    final digest = _digest(bytes);
    final baseline = _baseline();
    final token = restore ? _req(p, 'previewId') : _id('inspect');
    final ticket = inspections[token];
    if (restore &&
        (ticket == null ||
            ticket['digest'] != digest ||
            ticket['source'] != source ||
            ticket['baseline'] != baseline ||
            DateTime.now().isAfter(ticket['expires'] as DateTime))) {
      _fail('PREVIEW_EXPIRED', '备份文件或本机数据已变化，请重新核对');
    }
    final zip = await _openEnvelope(bytes, p['passphrase'] as String?);
    final temp = Directory.systemTemp.createTempSync('easy-ledger-check-');
    Database? candidate;
    late final Json manifest;
    late final Json summary;
    late final Uint8List snapshot;
    late final _Tables data;
    late final List<Json> operations;
    try {
      final contents = _unzip(zip, {'manifest.json', 'ledger.sqlite'});
      manifest = _decode(utf8.decode(contents['manifest.json']!));
      snapshot = contents['ledger.sqlite']!;
      final rawVersion = manifest['dbVersion'];
      final version = rawVersion is int ? rawVersion : -1;
      final legacy5 = version == 5;
      if (manifest['format'] != _backupFormat ||
          manifest['version'] != 1 ||
          (version != 5 && version != 6 && version != 7 && version != 8) ||
          manifest['sha256'] != _digest(snapshot) ||
          manifest['encrypted'] != (bytes[36] == 1)) {
        _corrupt();
      }
      final file = paths.join(temp.path, 'inspect.sqlite');
      File(file).writeAsBytesSync(snapshot);
      final verified = sqlite3.open(file, mode: OpenMode.readOnly);
      try {
        verified.execute('PRAGMA trusted_schema=OFF');
        if (verified.userVersion != version ||
            verified.select('PRAGMA application_id').single.values.first !=
                0x454C4447 ||
            verified.select('PRAGMA integrity_check').single.values.first !=
                'ok') {
          _corrupt();
        }
      } finally {
        verified.close();
      }
      final writable = sqlite3.open(file);
      candidate = writable;
      writable.execute('PRAGMA trusted_schema=OFF');
      if (version < 8) {
        // Legacy DB v5/v6/v7 snapshots are upgraded inside the temporary copy only.
        writable.execute('BEGIN IMMEDIATE');
        try {
          if (version < 6) writable.execute(_upgrade6);
          if (version < 7) writable.execute(_upgrade7);
          if (version < 8) _applyUpgrade8(writable);
          writable.execute('COMMIT');
        } catch (_) {
          writable.execute('ROLLBACK');
          rethrow;
        }
      }
      final test = _Store(writable, fixedToday);
      if (writable.userVersion != 8) {
        _corrupt();
      }
      // Reject additional executable schema and unexpected columns before copying.
      final expected = sqlite3.openInMemory();
      try {
        _Store(expected, fixedToday).init(null);
        const sql =
            "SELECT name,type,sql FROM sqlite_master WHERE name NOT LIKE 'sqlite_%' ORDER BY name";
        if (_hashJson(expected.select(sql).map((r) => Json.of(r)).toList()) !=
            _hashJson(test.rows(sql))) {
          // Older migrations may have different CREATE text but must have the same columns.
          if (test
                      .rows(
                        "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'",
                      )
                      .length !=
                  _tables.length + 1 + _SyncEngine._syncTables.length ||
              test
                  .rows(
                    "SELECT 1 FROM sqlite_master WHERE type IN ('view','trigger') OR sql LIKE 'CREATE VIRTUAL%'",
                  )
                  .isNotEmpty) {
            _corrupt();
          }
          for (final table in [
            ..._tables,
            'operations',
            ..._SyncEngine._syncTables,
          ]) {
            if (_hashJson(test._columns(table)) != _hashJson(_columns(table))) {
              _corrupt();
            }
          }
        }
      } finally {
        expected.close();
      }
      test._validateData();
      final normalized = test._summary();
      const v8Tables = {
        'wallet_pockets',
        'wallet_pocket_entries',
        'payment_channels',
        'payment_channel_wallets',
      };
      final counts = {
        for (final e in (normalized['counts'] as Map).entries)
          if (!(legacy5 && e.key == 'transaction_ledgers') &&
              !(version < 8 && v8Tables.contains(e.key)))
            e.key: e.value,
      };
      if (_hashJson(counts) != _hashJson(manifest['counts']) ||
          _hashJson(normalized['balances']) !=
              _hashJson(manifest['balances'])) {
        _corrupt();
      }
      summary = normalized;
      data = test._snapshot();
      operations = test.rows('SELECT * FROM operations ORDER BY rowid');
    } catch (_) {
      _corrupt();
    } finally {
      candidate?.close();
      temp.deleteSync(recursive: true);
    }
    if (!restore) {
      if (inspections.length >= 16) inspections.remove(inspections.keys.first);
      inspections[token] = {
        'digest': digest,
        'source': source,
        'baseline': baseline,
        'expires': DateTime.now().add(const Duration(minutes: 10)),
      };
      return {
        'previewId': token,
        'manifest': manifest,
        'backup': summary,
        'current': _summary(),
        'sha256': digest,
      };
    }
    if (p['copyPath'] != null) {
      final target = _req(p, 'copyPath');
      if (File('$target-wal').existsSync() ||
          File('$target-shm').existsSync()) {
        _fail('FILE_EXISTS', '目标存在旧数据库日志');
      }
      // Recreate using only the local trusted schema.
      final folder = Directory.systemTemp.createTempSync('easy-ledger-copy-');
      try {
        final output = paths.join(folder.path, 'copy.sqlite');
        final copy = _Store(sqlite3.openInMemory(), fixedToday);
        try {
          copy.init(null);
          copy._replaceBackup(data, operations);
          copy.db.execute('VACUUM INTO ?', [output]);
        } finally {
          copy.db.close();
        }
        _newFile(target, _readFile(output));
      } finally {
        folder.deleteSync(recursive: true);
      }
      return {'restored': true, 'copyPath': target, ...summary};
    }
    if (p['overwrite'] != true) _invalid('overwrite', '请确认覆盖或指定副本路径');
    final emergency = paths.join(_backupFolder(p), 'emergency-${_name()}');
    final rescue = await _makeBackup(p['passphrase'] as String?);
    _newFile(emergency, rescue.bytes);
    _replaceBackup(data, operations, baseline: baseline);
    _pauseSyncAfterRestore();
    imports.clear();
    previews.clear();
    inspections.clear();
    return {'restored': true, 'emergencyPath': emergency, ...summary};
  }

  void _replaceBackup(_Tables data, List<Json> ops, {String? baseline}) {
    db.execute('BEGIN IMMEDIATE');
    try {
      if (baseline != null && _baseline() != baseline) {
        _fail('PREVIEW_EXPIRED', '本机账本已变更');
      }
      _replaceTables(data);
      db.execute('DELETE FROM operations');
      final columns = _columns('operations');
      for (final op in ops) {
        _insertRow('operations', columns, op);
      }
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }

  Future<Json> maintenance(String method, Json p) async {
    dav.open(filePath);
    const writes = {
      'export.fullZip',
      'export.transactionsCsv',
      'backup.createLocal',
      'backup.restoreLocal',
      'backup.webdavConfigSave',
      'backup.webdavUpload',
      'backup.webdavRestore',
    };
    final mutation = writes.contains(method);
    final id = mutation ? _req(p, 'operationId') : '';
    final request = _hashJson([
      method,
      p['passphrase'] != null,
      {
        for (final e in p.entries)
          if (!['password', 'passphrase', 'credentialKey'].contains(e.key))
            e.key: e.value,
      },
    ]);
    if (mutation) {
      final existing = dav.db!.select('SELECT * FROM receipts WHERE id=?', [
        id,
      ]);
      if (existing.isNotEmpty) {
        if (existing.first['request'] != request) {
          _fail('IDEMPOTENCY_CONFLICT', '操作编号已使用');
        }
        return _decode(existing.first['response']);
      }
    }
    late final Json reply;
    if (method.startsWith('export.')) {
      reply = run(method, p);
    } else if (method == 'backup.createLocal') {
      final password = _password(p);
      final target = p['path'] == null
          ? paths.join(_backupFolder(p), _name())
          : _req(p, 'path');
      final backup = await _makeBackup(password);
      _newFile(target, backup.bytes);
      reply = {
        'path': target,
        'manifest': backup.manifest,
        'sha256': _digest(backup.bytes),
      };
    } else if (method == 'backup.listLocal') {
      final dir = Directory(_backupFolder(p));
      final list = dir.existsSync()
          ? dir
                .listSync(followLinks: false)
                .whereType<File>()
                .where((f) => f.path.endsWith('.elb'))
                .toList()
          : <File>[];
      list.sort((a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()));
      reply = {
        'items': [
          for (final f in list)
            {
              'path': f.path,
              'size': f.lengthSync(),
              'modifiedAt': f.lastModifiedSync().toUtc().toIso8601String(),
            },
        ],
      };
    } else if (method == 'backup.inspect' || method == 'backup.restoreLocal') {
      final path = _req(p, 'path');
      reply = await _inspectOrRestore(
        p,
        _readFile(path),
        path,
        restore: method == 'backup.restoreLocal',
      );
    } else {
      reply = await webdav(method, p);
    }
    if (mutation) {
      dav.db!.execute('INSERT INTO receipts VALUES(?,?,?)', [
        id,
        request,
        jsonEncode(reply),
      ]);
    }
    return reply;
  }
}
