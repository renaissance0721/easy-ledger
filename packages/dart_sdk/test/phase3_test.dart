import 'dart:convert';
import 'dart:io';
import 'package:easy_ledger/easy_ledger.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';
import 'ledger_test.dart' show m, submit, error, writeArgs;

void main() {
  late Directory dir;
  late EasyLedger db;
  late Json bank;
  String file(String name) => '${dir.path}/$name';
  Future<Json> write(String method, Json args) =>
      db.call(method, writeArgs(args));
  Json ref(Json r) => {'id': r['id'], 'expectedVersion': r['version']};
  Json occ(Json r) => {
    'occurrenceId': r['occurrenceId'],
    'expectedVersion': r['version'],
  };
  Json draft([String amount = '10']) => {
    'type': 'expense',
    'categoryId': 'cat_service',
    'fromAccountId': bank['accountId'],
    'paid': m(amount),
  };
  Json schedule(String frequency, {String mode = 'auto_post'}) => {
    'name': '家庭支出',
    'frequency': frequency,
    'startDate': '2026-12-01',
    'mode': mode,
    'draft': draft(),
  };
  Json sub() => {
    'name': '服务',
    'price': {'currency': 'USD', 'amount': '10'},
    'mode': 'auto_post',
    'startDate': '2026-01-01',
    'fromAccountId': bank['accountId'],
    'categoryId': 'cat_service',
  };
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('easy_phase3_');
    db = await EasyLedger.mock(today: '2026-12-19', seeded: false);
    bank = await write('wallets.save', {
      'name': '银行卡',
      'type': 'bank',
      'opening': m('1000'),
      'openingDate': '2025-01-01',
    });
  });
  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  test(
    'DB v4 upgrades once, creates recoverable pre-v6 snapshot and preserves existing data',
    () async {
      final path = file('old.sqlite');
      final first = await EasyLedger.open(path: path);
      await first.call(
        'wallets.save',
        writeArgs({'name': 'old', 'opening': m('34')}),
      );
      await first.close();
      final v4 = sqlite3.open(path);
      v4.execute(
        'DROP TABLE csv_imports; DROP TABLE schedule_occurrences; DROP TABLE subscriptions; DROP TABLE schedules; PRAGMA user_version=4;',
      );
      v4.close();
      for (var i = 0; i < 2; i++) {
        final upgraded = await EasyLedger.open(path: path);
        expect((await upgraded.call('wallets.list'))['balance'], m('34.00'));
        expect((await upgraded.call('schedules.list'))['items'], isEmpty);
        await upgraded.close();
      }
      final snap = dir.listSync().singleWhere(
        (f) => f.path.contains('before-v8-'),
      );
      final before = sqlite3.open(snap.path, mode: OpenMode.readOnly);
      final after = sqlite3.open(path, mode: OpenMode.readOnly);
      expect(before.userVersion, 4);
      expect(after.userVersion, 8);
      before.close();
      after.close();
    },
  );
  for (final version in [2, 3]) {
    test(
      'DB v$version resumes partial migrations with existing columns',
      () async {
        final path = file('partial.sqlite');
        final original = await EasyLedger.open(path: path);
        await original.close();
        final raw = sqlite3.open(path);
        raw.execute('DROP TABLE csv_imports; PRAGMA user_version=$version');
        raw.close();
        final upgraded = await EasyLedger.open(path: path);
        await upgraded.close();
        final after = sqlite3.open(path);
        expect(after.userVersion, 8);
        expect(after.select('SELECT * FROM csv_imports'), isEmpty);
        expect(after.select('SELECT * FROM ledgers'), hasLength(1));
        after.close();
        expect(
          dir.listSync().where((f) => f.path.contains('before-v8-')),
          hasLength(1),
        );
      },
    );
  }
  test(
    'A10 future price changes preserve intervening terms and the original anchor',
    () async {
      final s = await write('schedules.save', {
        ...schedule('daily'),
        'startDate': '2026-12-19',
        'count': 3,
      });
      final changed = await write('schedules.save', {
        ...ref(s),
        'effectiveFrom': '2026-12-21',
        'draft': draft('12'),
      });
      final periods = (await db.call('schedules.occurrences'))['items'] as List;
      expect(periods.map((i) => i['draft']['paid']['amount']), [
        '10',
        '10',
        '12',
      ]);
      expect((await write('schedules.syncDue', {}))['postedCount'], 1);
      expect((await db.call('wallets.list'))['balance'], m('990.00'));
      await write('schedules.end', ref(changed));
      expect((await db.call('dashboard.get'))['upcoming'], isEmpty);
    },
  );
  test(
    'A10 workdays, alternate weeks and leap years honor inclusive end',
    () async {
      for (final (freq, start, interval, end, expected) in [
        (
          'weekdays',
          '2026-12-17',
          1,
          '2026-12-21',
          ['2026-12-17', '2026-12-18', '2026-12-21'],
        ),
        (
          'interval_weeks',
          '2026-12-01',
          2,
          '2026-12-15',
          ['2026-12-01', '2026-12-15'],
        ),
        (
          'yearly',
          '2024-02-29',
          1,
          '2026-02-28',
          ['2024-02-29', '2025-02-28', '2026-02-28'],
        ),
      ]) {
        final s = await write('schedules.save', {
          ...schedule(freq),
          'startDate': start,
          'interval': interval,
          'endDate': end,
        });
        final dates =
            (await db.call('schedules.occurrences', {
                  'scheduleId': s['id'],
                }))['items']
                as List;
        expect(dates.map((i) => i['scheduledDate']), expected);
      }
    },
  );
  test(
    'A10 Tue/Wed and 3-day anchor, offline catch-up, retry and date override',
    () async {
      final weekly = await write('schedules.save', {
        ...schedule('weekly', mode: 'pending_confirmation'),
        'weekdays': [2, 3],
      });
      final every = await write('schedules.save', {
        ...schedule('interval_days'),
        'interval': 3,
      });
      final args = writeArgs({'asOfDate': '2026-12-09'});
      final sync = await db.call('schedules.syncDue', args);
      expect(await db.call('schedules.syncDue', args), sync);
      expect(sync['postedCount'], 3);
      expect((sync['pending'] as List).map((e) => e['scheduledDate']), [
        '2026-12-01',
        '2026-12-02',
        '2026-12-08',
        '2026-12-09',
      ]);
      expect((await db.call('wallets.list'))['balance'], m('970.00'));
      final one = sync['pending'][0] as Json;
      final posted = await write('schedules.execute', {
        ...occ(one),
        'paid': m('3'),
        'date': '2026-12-05',
      });
      expect(
        (await db.call('transactions.detail', {
          'id': posted['transactionId'],
        }))['businessDate'],
        '2026-12-05',
      );
      await expectLater(
        write('schedules.execute', occ(one)),
        error('OCCURRENCE_ALREADY_POSTED'),
      );
      expect(
        (await write('schedules.syncDue', {
          'asOfDate': '2026-12-09',
        }))['postedCount'],
        0,
      );
      final next = await db.call('schedules.occurrences', {
        'scheduleId': every['id'],
        'startDate': '2026-12-10',
        'endDateExclusive': '2026-12-17',
      });
      expect((next['items'] as List).map((i) => i['scheduledDate']), [
        '2026-12-10',
        '2026-12-13',
        '2026-12-16',
      ]);
      expect((await db.call('dashboard.get'))['upcoming'], isNotEmpty);
      await write('schedules.skip', occ(sync['pending'][1] as Json));
      final overdue = await db.call('schedules.occurrences', {
        'scheduleId': weekly['id'],
        'overdueOnly': true,
        'status': 'pending',
      });
      expect(overdue['totalCount'], 2);
    },
  );
  test(
    'A10 month ends, leap year, pause, version check, no-rate fallback and reminder isolation',
    () async {
      for (final strategy in ['last_day', 'skip']) {
        final rule = await write('schedules.save', {
          ...schedule('monthly', mode: 'remind_only'),
          'startDate': '2026-01-31',
          'shortMonth': strategy,
          'count': 3,
        });
        final items =
            (await db.call('schedules.occurrences', {
                  'scheduleId': rule['id'],
                }))['items']
                as List;
        expect(
          items[1]['scheduledDate'],
          strategy == 'skip' ? '2026-03-31' : '2026-02-28',
        );
        final paused = await write('schedules.pause', ref(rule));
        await expectLater(
          write('schedules.resume', ref(rule)),
          error('VERSION_CONFLICT'),
        );
        await write('schedules.resume', ref(paused));
      }
      final foreign = await write('schedules.save', {
        ...schedule('yearly'),
        'draft': {
          ...(draft()..remove('paid')),
          'originalMoney': {'currency': 'USD', 'amount': '1'},
        },
      });
      final sync = await write('schedules.syncDue', {});
      expect(sync['posted'], isEmpty);
      expect(
        (sync['pending'] as List).singleWhere(
          (e) => e['scheduleId'] == foreign['id'],
        )['reason'],
        'RATE_REQUIRED',
      );
      expect(
        (await db.call('dashboard.get'))['allTime']['transactionCount'],
        0,
      );
      expect((await db.call('wallets.list'))['available'], m('1000.00'));
      final single =
          (sync['pending'] as List).singleWhere(
                (e) => e['scheduleId'] == foreign['id'],
              )
              as Json;
      await write('schedules.execute', {...occ(single), 'paid': m('7')});
      expect((await db.call('wallets.list'))['balance'], m('993.00'));
    },
  );
  test(
    'A11 one shared source, estimate and manual matching advance to next date',
    () async {
      final s = await write('subscriptions.save', sub());
      final updated = await write('subscriptions.save', {
        ...ref(s),
        'name': '订阅',
        'effectiveFrom': '2026-12-19',
      });
      expect(updated['scheduleId'], s['scheduleId']);
      expect((await db.call('schedules.list'))['totalCount'], 1);
      expect((await db.call('subscriptions.summary'))['unconvertedCount'], 12);
      await write('rates.save', {
        'code': 'USD',
        'date': '2026-01-01',
        'rate': '7.12',
      });
      final costs = await db.call('subscriptions.summary');
      expect(costs['annualExpected'], m('854.40'));
      expect(costs['monthlyExpected'], m('71.20'));
      final tx = await submit(db, {
        ...draft('67'),
        'occurredAt': '2026-12-01T10:00:00+08:00',
      });
      final occurrence =
          (await db.call('schedules.occurrences', {
                'startDate': '2026-12-01',
              }))['items'][0]
              as Json;
      final args = {
        ...ref(updated),
        'occurrenceId': occurrence['occurrenceId'],
        'transactionId': tx['id'],
      };
      await write('subscriptions.matchTransaction', args);
      await expectLater(
        write('subscriptions.matchTransaction', args),
        error('OCCURRENCE_ALREADY_POSTED'),
      );
      expect((await write('schedules.syncDue', {}))['postedCount'], 0);
      expect(
        (await db.call('subscriptions.summary'))['historicalPaid'],
        m('67.00'),
      );
      expect((await db.call('transactions.search'))['totalCount'], 1);
      await write('subscriptions.cancel', ref(updated));
      expect((await db.call('subscriptions.summary'))['activeCount'], 0);
      expect(
        (await db.call('subscriptions.summary'))['historicalPaid'],
        m('67.00'),
      );
    },
  );
  test('A11 trial dates, new anchor and linked rule ownership', () async {
    final trial = await write('subscriptions.save', {
      ...sub(),
      'trialEndDate': '2026-12-25',
      'price': m('10'),
    });
    expect(trial['status'], 'trial');
    expect(trial['remindOn'], '2026-12-22');
    final updated = await write('subscriptions.save', {
      ...ref(trial),
      'nextChargeDate': '2026-12-30',
    });
    expect(updated['nextChargeDate'], '2026-12-30');
    expect((await write('schedules.syncDue', {}))['postedCount'], 0);
    final schedule = await db.call('schedules.detail', {
      'id': updated['scheduleId'],
    });
    await expectLater(
      write('schedules.pause', ref(schedule)),
      error('SUBSCRIPTION_MANAGED'),
    );
    await write('subscriptions.cancel', ref(updated));
    expect((await db.call('dashboard.get'))['upcoming'], isEmpty);
  });
  test('A11 current monthly match, next charge and cancellation', () async {
    final s = await write('subscriptions.save', {
      ...sub(),
      'startDate': '2026-12-01',
    });
    final tx = await submit(db, draft());
    final match = await write('subscriptions.matchTransaction', {
      ...ref(s),
      'occurrenceId': "${s['scheduleId']}@2026-12-01",
      'transactionId': tx['id'],
    });
    expect(match['nextChargeDate'], '2027-01-01');
    expect((await write('schedules.syncDue', {}))['postedCount'], 0);
    expect(
      (await db.call('subscriptions.detail', {'id': s['id']}))['history'],
      hasLength(1),
    );
    final paused = await write('subscriptions.pause', ref(s));
    expect(paused['nextChargeDate'], isNull);
    final resumed = await write('subscriptions.resume', ref(paused));
    expect(resumed['nextChargeDate'], '2027-01-01');
  });

  test(
    'A13 full migration preserves both views, refunds, orders, ledgers, schedules and duplicate keys',
    () async {
      final trip = await write('ledgers.save', {'name': '旅行'});
      await write('rates.save', {
        'code': 'USD',
        'rate': '7.12',
        'date': '2026-12-01',
      });
      final merchant = await write('wallets.save', {
        'name': '预付账户',
        'type': 'merchant',
        'openingDate': '2025-01-01',
      });
      await submit(db, {
        'type': 'merchant_topup',
        'fromAccountId': bank['accountId'],
        'toAccountId': merchant['accountId'],
        'paid': m('20'),
        'fee': {'mode': 'included', 'money': m('1'), 'categoryId': 'cat_fee'},
      });
      await submit(db, {...draft('9'), 'fromAccountId': merchant['accountId']});
      final deleted = await submit(db, draft('3'));
      await write('transactions.delete', ref(deleted));
      final tx = await submit(db, {
        ...draft('45'),
        'ledgerId': trip['id'],
        'note': '早餐,"a"\n换行',
      });
      await submit(db, {
        'type': 'refund',
        'ledgerId': trip['id'],
        'originalId': tx['id'],
        'principal': m('5'),
      });
      await write('pending.create', {
        'categoryId': 'cat_food',
        'orderedAt': '2026-12-19T00:00:00Z',
        'estimatedPaid': m('22'),
        'fromAccountId': bank['accountId'],
      });
      await write('subscriptions.save', {...sub(), 'startDate': '2026-12-01'});
      await write('schedules.syncDue', {});
      final zip = file('all.zip');
      final exportArgs = writeArgs({'path': zip});
      final exported = await db.call('export.fullZip', exportArgs);
      expect(await db.call('export.fullZip', exportArgs), exported);
      await expectLater(
        db.call('export.fullZip', {...exportArgs, 'path': file('other.zip')}),
        error('IDEMPOTENCY_CONFLICT'),
      );
      await db.call('export.transactionsCsv', {'path': file('list.csv')});
      expect(File(file('list.csv')).readAsBytesSync().take(3), [239, 187, 191]);
      final target = await EasyLedger.mock(seeded: false, today: '2026-12-19');
      addTearDown(target.close);
      for (var n = 0; n < 2; n++) {
        final pv = await target.call('import.previewZip', {'path': zip});
        expect(pv['errors'], isEmpty);
        expect(pv['added'], n == 0 ? greaterThan(0) : equals(0));
        if (n > 0) expect(pv['skipped'], greaterThan(0));
        await target.call(
          'import.commitZip',
          writeArgs({'previewId': pv['previewId']}),
        );
        for (final method in [
          'wallets.list',
          'subscriptions.summary',
          'ledgers.list',
          'pending.list',
          'trash.list',
          'dashboard.get',
          'schedules.occurrences',
        ]) {
          expect(
            await target.call(method),
            await db.call(method),
            reason: method,
          );
        }
        for (final v in ['cash', 'consumption']) {
          for (final period in ['day', 'week', 'month', 'year']) {
            final args = {'period': period, 'view': v};
            expect(
              await target.call('reports.summary', args),
              await db.call('reports.summary', args),
            );
          }
          expect(
            await target.call('reports.categories', {'view': v}),
            await db.call('reports.categories', {'view': v}),
          );
        }
        expect(
          await target.call('rates.get', {'code': 'USD'}),
          await db.call('rates.get', {'code': 'USD'}),
        );
        expect(
          (await target.call('transactions.detail', {
            'id': tx['id'],
          }))['relatedRefunds'],
          hasLength(1),
        );
      }
      final source = await target.call('wallets.detail', {'id': bank['id']});
      await target.call(
        'wallets.save',
        writeArgs({...ref(source), 'name': '不同的账户名'}),
      );
      final conflict = await target.call('import.previewZip', {'path': zip});
      expect(conflict['canCommit'], false);
      expect(conflict['errors'][0]['code'], 'IMPORT_CONFLICT');
    },
  );
  test(
    'A13 valid file checksums cannot disguise inconsistent report items',
    () async {
      final path = file('wrong.sqlite');
      final original = await EasyLedger.open(path: path);
      final account = await original.call(
        'wallets.save',
        writeArgs({'name': 'bank', 'openingDate': '2025-01-01'}),
      );
      await submit(original, {
        ...draft(),
        'fromAccountId': account['accountId'],
        'occurredAt': '2025-02-01T00:00:00Z',
      });
      await original.close();
      final raw = sqlite3.open(path);
      raw.execute('UPDATE report_items SET amount=amount+1');
      raw.close();
      final broken = await EasyLedger.open(path: path);
      final zip = {'path': file('wrong.zip')};
      await broken.call('export.fullZip', zip);
      await broken.close();
      final preview = await db.call('import.previewZip', zip);
      expect(preview['canCommit'], false);
      expect(preview['errors'][0]['code'], 'IMPORT_BALANCE');
      expect((await db.call('transactions.search'))['totalCount'], 0);
    },
  );
  test(
    'A13 mapped CSV rejects bad row, repeat skips, rollback restores state',
    () async {
      const csv = '日期,类型,金额,账户,分类,说明\n2026-12-01,支出,8.05,银行卡,餐饮,"包子,豆浆"';
      final args = {
        'csv': csv,
        'mapping': {
          'date': '日期',
          'type': '类型',
          'amount': '金额',
          'accountId': '账户',
          'categoryId': '分类',
          'note': '说明',
        },
      };
      final bad = await db.call('import.previewCsv', {
        ...args,
        'csv': '$csv\n2026-12-01,支出,abc,银行卡,餐饮,error',
        'errorPath': file('errors.csv'),
      });
      expect(bad['canCommit'], false);
      expect(bad['errors'][0]['row'], 3);
      expect(File(file('errors.csv')).existsSync(), true);
      expect((await db.call('transactions.search'))['totalCount'], 0);
      final pv = await db.call('import.previewCsv', args);
      expect(pv['errors'], isEmpty);
      final result = await write('import.commitCsv', {
        'previewId': pv['previewId'],
      });
      expect((await db.call('wallets.list'))['balance'], m('991.95'));
      expect((await db.call('import.previewCsv', args))['skipped'], 1);
      await write('import.rollback', {
        'importOperationId': result['importOperationId'],
      });
      expect((await db.call('wallets.list'))['balance'], m('1000.00'));
      final stale = await db.call('import.previewCsv', args);
      await submit(db, draft());
      await expectLater(
        write('import.commitCsv', {'previewId': stale['previewId']}),
        error('PREVIEW_EXPIRED'),
      );
    },
  );

  test(
    'A13 backup preview is bound to the ledger and does not leak WebDAV settings',
    () async {
      await write('backup.webdavConfigSave', {
        'url': 'https://example.org',
        'username': 'user',
        'password': 'demo-test-credential',
      });
      final args = {'path': file('check.elb')};
      await write('backup.createLocal', args);
      expect(
        (await db.call('backup.listLocal', {'directory': dir.path}))['items'],
        hasLength(1),
      );
      final preview = await db.call('backup.inspect', args);
      await submit(db, draft());
      await expectLater(
        write('backup.restoreLocal', {
          ...args,
          'overwrite': true,
          'previewId': preview['previewId'],
          'directory': dir.path,
        }),
        error('PREVIEW_EXPIRED'),
      );
      await expectLater(
        write('schedules.save', {
          ...schedule('daily'),
          'draft': {...draft(), 'api_key': 'demo'},
        }),
        error('INVALID_ARGUMENT'),
      );
      expect((await db.call('wallets.list'))['balance'], m('990.00'));
    },
  );
  test(
    'A13 encrypted backup rejects wrong password and damage, restores copy and live database',
    () async {
      const secret = 'phase3-test-only!';
      final args = {'path': file('local.elb'), 'passphrase': secret};
      await submit(db, draft());
      await write('backup.createLocal', args);
      final bytes = File(file('local.elb')).readAsBytesSync();
      expect(latin1.decode(bytes), isNot(contains(secret)));
      await expectLater(
        db.call('backup.inspect', {...args, 'passphrase': 'wrong'}),
        error('WRONG_PASSPHRASE'),
      );
      bytes[bytes.length - 2] ^= 1;
      File(file('bad.elb')).writeAsBytesSync(bytes);
      await expectLater(
        db.call('backup.inspect', {...args, 'path': file('bad.elb')}),
        error('BACKUP_CORRUPTED'),
      );
      await submit(db, draft());
      final pv = await db.call('backup.inspect', args);
      expect(pv['current']['counts']['transactions'], 2);
      expect(pv['backup']['counts']['transactions'], 1);
      final restore = {...args, 'previewId': pv['previewId']};
      await write('backup.restoreLocal', {
        ...restore,
        'copyPath': file('copy.sqlite'),
      });
      final copy = await EasyLedger.open(path: file('copy.sqlite'));
      expect((await copy.call('wallets.list'))['balance'], m('990.00'));
      await copy.close();
      expect((await db.call('wallets.list'))['balance'], m('980.00'));
      final ok = await write('backup.restoreLocal', {
        ...restore,
        'overwrite': true,
        'directory': dir.path,
      });
      expect(File(ok['emergencyPath'] as String).existsSync(), true);
      expect((await db.call('wallets.list'))['balance'], m('990.00'));
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test(
    'A13 persistent WebDAV password survives restart only with device key',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      const password = 'device-test-only';
      const key = 'example-wrapping-key';
      server.listen((request) async {
        final response = request.response;
        if (request.headers.value('Authorization') ==
            'Basic ${base64Encode(utf8.encode("demo:$password"))}') {
          response.statusCode = 207;
          response.write('<D:multistatus xmlns:D="DAV:"/>');
        } else {
          response.statusCode = 401;
        }
        await response.close();
      });
      final path = file('dav.sqlite');
      final first = await EasyLedger.open(path: path);
      final config = await first.call(
        'backup.webdavConfigSave',
        writeArgs({
          'url': 'http://127.0.0.1:${server.port}',
          'username': 'demo',
          'password': password,
          'credentialKey': key,
        }),
      );
      expect(config['persistentPassword'], true);
      await first.close();
      for (final f in [path, '$path.device.sqlite']) {
        final contents = latin1.decode(File(f).readAsBytesSync());
        expect(contents, isNot(contains(password)));
        expect(contents, isNot(contains(key)));
      }
      final second = await EasyLedger.open(path: path);
      addTearDown(second.close);
      expect(await second.call('backup.webdavConfigGet'), config);
      await expectLater(
        second.call('backup.webdavTest'),
        error('WRONG_PASSPHRASE'),
      );
      expect(
        (await second.call('backup.webdavTest', {'credentialKey': key}))['ok'],
        true,
      );
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
  test(
    'A13 WebDAV PROPFIND, PUT, retention, GET and restore; no credentials in exported data',
    () async {
      final files = <String, List<int>>{
        'not-mine.elb': [0, 1],
      };
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((req) async {
        final res = req.response;
        if (req.headers.value('Authorization') !=
            'Basic ${base64Encode(utf8.encode("demo:testPassOnly"))}') {
          res.statusCode = 401;
        } else {
          final name = req.uri.pathSegments.last;
          switch (req.method) {
            case 'PROPFIND':
              res.statusCode = 207;
              res.write(
                '<D:multistatus xmlns:D="DAV:">${files.keys.map((f) => "<D:response><D:href>/backups/$f</D:href></D:response>").join()}</D:multistatus>',
              );
            case 'PUT':
              files[name] = await req.fold<List<int>>(
                [],
                (a, b) => a..addAll(b),
              );
              res.statusCode = 201;
            case 'GET':
              res.add(files[name]!);
            case 'DELETE':
              files.remove(name);
              res.statusCode = 204;
            default:
              res.statusCode = 405;
          }
        }
        await res.close();
      });
      await write('backup.webdavConfigSave', {
        'url': 'http://127.0.0.1:${server.port}',
        'username': 'demo',
        'password': 'testPassOnly',
        'retention': 1,
        'directory': 'backups',
        'encrypted': false,
      });
      final config = await db.call('backup.webdavConfigGet');
      expect(config['hasPassword'], true);
      expect(config.containsKey('password'), false);
      expect((await db.call('backup.webdavTest'))['ok'], true);
      await write('backup.webdavUpload', {});
      await submit(db, draft());
      final uploaded = await write('backup.webdavUpload', {});
      expect(uploaded['deleted'], hasLength(1));
      expect(files, contains('not-mine.elb'));
      expect((await db.call('backup.webdavList'))['items'], hasLength(1));
      await submit(db, draft());
      final pv = await db.call('backup.webdavInspect', {
        'name': uploaded['name'],
      });
      await write('backup.webdavRestore', {
        'name': uploaded['name'],
        'previewId': pv['previewId'],
        'directory': dir.path,
        'overwrite': true,
      });
      expect((await db.call('wallets.list'))['balance'], m('990.00'));
      expect((await db.call('backup.webdavConfigGet'))['hasPassword'], true);
      final copy = file('remote.sqlite');
      final check = await db.call('backup.webdavInspect', {
        'name': uploaded['name'],
      });
      await write('backup.webdavRestore', {
        'name': uploaded['name'],
        'previewId': check['previewId'],
        'copyPath': copy,
      });
      expect(
        latin1.decode(File(copy).readAsBytesSync()),
        isNot(contains('testPassOnly')),
      );
    },
  );
}
