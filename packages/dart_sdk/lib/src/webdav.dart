part of '../easy_ledger.dart';

// Device state is never attached to the business database. A persistent
// password requires a caller-supplied wrapping key from platform secure storage.
class _DavConfig {
  Database? db;
  Json config = {};
  String? password;
  Uint8List? sealed;
  late String prefix;
  void open(String? path) {
    if (db != null) return;
    final device = path == null
        ? sqlite3.openInMemory()
        : sqlite3.open('$path.device.sqlite');
    device.execute(
      '''CREATE TABLE IF NOT EXISTS receipts(id TEXT PRIMARY KEY,request TEXT,response TEXT);
      CREATE TABLE IF NOT EXISTS settings(id INTEGER PRIMARY KEY,owner TEXT,meta TEXT,secret BLOB);''',
    );
    device.execute("INSERT OR IGNORE INTO settings VALUES(1,?,'{}',NULL)", [
      _id('el'),
    ]);
    final row = device.select('SELECT * FROM settings WHERE id=1').single;
    prefix = "${row['owner']}-";
    config = _decode(row['meta']);
    sealed = row['secret'] as Uint8List?;
    db = device;
  }

  void close() => db?.close();
  Json view() => {
    ...config,
    'version': config['version'] ?? 0,
    'hasPassword': password != null || sealed != null,
    'persistentPassword': sealed != null,
  };

  Future<Json> save(Json p) async {
    if (config.isNotEmpty || p['expectedVersion'] != null) {
      _checkVersion(p, (config['version'] ?? 0) as int);
    }
    final d = {...config, ...p};
    final uri = Uri.tryParse(_req(d, 'url'));
    if (uri == null ||
        !uri.hasAuthority ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        !(uri.scheme == 'https' ||
            uri.scheme == 'http' && ['127.0.0.1', '::1'].contains(uri.host))) {
      _invalid('url', '请使用不带凭据的 HTTPS 地址');
    }
    final dir = (d['directory'] ?? 'EasyLedger') as String;
    final parts = dir.split('/').where((s) => s.isNotEmpty).toList();
    if (parts.isEmpty ||
        parts.any(
          (s) => s == '.' || s == '..' || s.contains('\\') || s.contains('%'),
        )) {
      _invalid('directory');
    }
    final next = <String, dynamic>{
      'url': uri.toString(),
      'directory': parts.join('/'),
      'username': (d['username'] ?? '') as String,
      'retention': _bounded(d, 'retention', 5, 365),
      'encrypted': (d['encrypted'] ?? true) as bool,
      'version': ((config['version'] ?? 0) as int) + 1,
    };
    final reset =
        next['url'] != config['url'] ||
        next['username'] != config['username'] ||
        p.containsKey('password');
    String? pass = reset ? p['password'] as String? : password;
    if (pass == '') pass = null;
    Uint8List? protected = reset ? null : sealed;
    if (pass != null && p['credentialKey'] != null) {
      protected = await _seal(utf8.encode(pass), _req(p, 'credentialKey'));
    }
    db!.execute('UPDATE settings SET meta=?,secret=? WHERE id=1', [
      jsonEncode(next),
      protected,
    ]);
    config = next;
    password = pass;
    sealed = protected;
    return view();
  }

  Future<void> unlock(Json p) async {
    if (config.isEmpty) _fail('WEBDAV_CONFIG', '请先设置远程目录');
    if (password == null && sealed != null) {
      password = utf8.decode(
        await _openEnvelope(sealed!, p['credentialKey'] as String?),
      );
    }
  }
}

final _davName = RegExp(
  r'^el_[A-Za-z0-9_-]{22}-[0-9]{15,20}-copy_[A-Za-z0-9_-]{22}\.elb$',
);

class _DavClient {
  final _DavConfig state;
  final HttpClient client;
  _DavClient(this.state, {Json? proxy})
    : client = _buildHttpClient(
        proxy: proxy,
        connectionTimeout: const Duration(seconds: 12),
      );
  Uri uri([String? name, int? depth]) {
    final base = Uri.parse(state.config['url'] as String);
    final dirs = (state.config['directory'] as String).split('/');
    return base.replace(
      pathSegments: [
        ...base.pathSegments.where((p) => p.isNotEmpty),
        ...dirs.take(depth ?? dirs.length),
        name ?? '',
      ],
    );
  }

  Future<({int status, Uint8List body})> request(
    String method,
    Uri url, {
    List<int>? bytes,
    String? depth,
  }) async {
    Future<({int status, Uint8List body})> send() async {
      final req = await client.openUrl(method, url);
      req.followRedirects = false;
      if (state.password != null) {
        final login = "${state.config['username']}:${state.password}";
        req.headers.set(
          'Authorization',
          'Basic ${base64Encode(utf8.encode(login))}',
        );
      }
      if (depth != null) req.headers.set('Depth', depth);
      if (method == 'PUT') req.headers.set('If-None-Match', '*');
      if (bytes != null) {
        req.contentLength = bytes.length;
        req.add(bytes);
      }
      final response = await req.close();
      final body = BytesBuilder();
      await for (final block in response) {
        if (body.length + block.length > _maxBytes) {
          _fail('FILE_TOO_LARGE', '远程文件过大');
        }
        body.add(block);
      }
      final status = response.statusCode;
      if (status < 200 || status >= 300) {
        if (!(method == 'PROPFIND' && status == 404 ||
            method == 'MKCOL' && status == 405)) {
          _fail('WEBDAV_ERROR', 'WebDAV 请求失败', {
            'status': status,
            'method': method,
          });
        }
      }
      return (status: status, body: body.takeBytes());
    }

    try {
      return await send().timeout(const Duration(seconds: 90));
    } on LedgerException {
      rethrow;
    } catch (_) {
      throw const LedgerException('WEBDAV_ERROR', '连接失败或超时，请检查网络和配置', {}, true);
    }
  }

  Future<List<String>> list({bool create = false}) async {
    var r = await request('PROPFIND', uri(), depth: '1');
    if (r.status == 404 && create) {
      final count = (state.config['directory'] as String).split('/').length;
      for (int i = 1; i <= count; i++) {
        await request('MKCOL', uri(null, i));
      }
      r = await request('PROPFIND', uri(), depth: '1');
    }
    if (r.status == 404) _fail('WEBDAV_ERROR', '远程目录不存在');
    try {
      final text = utf8.decode(r.body);
      if (text.contains('<!DOCTYPE')) throw const FormatException();
      final doc = XmlDocument.parse(text);
      if (doc.rootElement.name.local != 'multistatus') {
        throw const FormatException();
      }
      final names = <String>{};
      for (final e in doc.descendants.whereType<XmlElement>().where(
        (e) => e.name.local == 'href',
      )) {
        final href = uri().resolve(e.innerText.trim());
        if (href.origin != uri().origin || href.pathSegments.isEmpty) continue;
        final name = href.pathSegments.last;
        if (_davName.hasMatch(name) && href.path == uri(name).path) {
          names.add(name);
        }
      }
      return names.toList()
        ..sort((a, b) => b.substring(26).compareTo(a.substring(26)));
    } catch (_) {
      _fail('WEBDAV_ERROR', '无法识别 WebDAV 目录列表');
    }
  }
}

extension _WebDav on _Store {
  Future<Json> webdav(String method, Json p) async {
    if (method == 'backup.webdavConfigGet') return dav.view();
    if (method == 'backup.webdavConfigSave') return dav.save(p);
    if (![
      'backup.webdavTest',
      'backup.webdavList',
      'backup.webdavUpload',
      'backup.webdavInspect',
      'backup.webdavRestore',
    ].contains(method)) {
      _fail('UNKNOWN_METHOD', '未知备份操作');
    }
    await dav.unlock(p);
    final c = _DavClient(dav, proxy: networkProxyGet());
    try {
      if (method == 'backup.webdavTest' || method == 'backup.webdavList') {
        final names = await c.list(create: method == 'backup.webdavTest');
        return {
          'ok': true,
          'items': [
            for (final name in names)
              {'name': name, 'owned': name.startsWith(dav.prefix)},
          ],
        };
      }
      if (method == 'backup.webdavUpload') {
        final pass = _password(
          p,
          defaultEncrypted: dav.config['encrypted'] == true,
        );
        final backup = await _makeBackup(pass);
        final name = _name();
        await c.list(create: true);
        await c.request('PUT', c.uri(name), bytes: backup.bytes);
        final check = await c.request('GET', c.uri(name));
        if (_digest(check.body) != _digest(backup.bytes)) _corrupt();
        final deleted = <String>[];
        final failed = <String>[];
        try {
          final names = await c.list();
          if (names.contains(name)) {
            final previous = names.where(
              (n) => n.startsWith(dav.prefix) && n != name,
            );
            for (final old in previous.skip(
              (dav.config['retention'] as int) - 1,
            )) {
              try {
                await c.request('DELETE', c.uri(old));
                deleted.add(old);
              } on LedgerException {
                failed.add(old);
              }
            }
          }
        } on LedgerException {
          failed.add('PROPFIND');
        }
        return {
          'name': name,
          'manifest': backup.manifest,
          'deleted': deleted,
          'cleanupFailed': failed,
        };
      }
      final name = _req(p, 'name');
      if (!_davName.hasMatch(name)) _invalid('name');
      final r = await c.request('GET', c.uri(name));
      return await _inspectOrRestore(
        p,
        r.body,
        c.uri(name).toString(),
        restore: method == 'backup.webdavRestore',
      );
    } finally {
      c.client.close(force: true);
    }
  }
}
