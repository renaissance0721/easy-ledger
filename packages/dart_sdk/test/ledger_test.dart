import 'dart:io';
import 'package:easy_ledger/easy_ledger.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

const today = '2026-12-19';
const at = '2026-12-19T10:00:00+08:00';
Json m(String n) => {'amount': n, 'currency': 'CNY'};
Matcher error(String code) =>
    throwsA(isA<LedgerException>().having((e) => e.code, 'code', code));
Json writeArgs(Json args) => {'operationId': EasyLedger.operationId(), ...args};

Future<Json> submit(EasyLedger db, Json draft) async {
  final name = draft['type'] == 'refund' ? 'refunds' : 'transactions';
  final preview = await db.call('$name.preview', {'occurredAt': at, ...draft});
  return db.call(
    '$name.commit',
    writeArgs({
      'previewId': preview['previewId'],
      if (draft.containsKey('expectedVersion'))
        'expectedVersion': draft['expectedVersion'],
    }),
  );
}

void main() {
  test('refuse to initialize on top of another SQLite app', () async {
    final temp = await Directory.systemTemp.createTemp('ledger_other_');
    addTearDown(() => temp.delete(recursive: true));
    final file = '${temp.path}/other.sqlite';
    final other = sqlite3.open(file);
    other.execute('CREATE TABLE unrelated(id INTEGER)');
    other.close();
    await expectLater(
      EasyLedger.open(path: file),
      error('INCOMPATIBLE_DATABASE'),
    );
    final check = sqlite3.open(file);
    expect(
      check.select('SELECT name FROM sqlite_master').single['name'],
      'unrelated',
    );
    check.close();
  });
  test('SDK can serialize a local timestamp without losing the offset', () {
    final time = DateTime(2026, 7, 12, 22, 35, 27);
    final serialized = EasyLedger.timestamp(time);
    expect(serialized.startsWith('2026-07-12T22:35:27'), isTrue);
    expect(DateTime.parse(serialized).isAtSameMomentAs(time), isTrue);
  });

  test(
    'A01 seeded example independently shows both views and real wallet balances',
    () async {
      final s = await EasyLedger.mock(today: today);
      addTearDown(s.close);
      final dashboard = await s.call('dashboard.get');
      expect(dashboard['wallets']['available'], m('980.00'));
      expect(dashboard['wallets']['prepaid'], m('14.00'));
      expect(dashboard['allTime']['expense'], '20.00');
      expect(dashboard['allTime']['transactionCount'], 3);
      expect(dashboard['allTime']['recordedDays'], 1);
      final usage = await s.call('reports.categories', {'view': 'consumption'});
      expect(usage['expense'], '6.00');
      expect((usage['items'] as List).map((e) => e['amount']), [
        '5.00',
        '1.00',
      ]);
      final fee = await s.call('reports.breakdown', {'categoryId': 'cat_fee'});
      expect(fee['summary']['expense'], '1.00');
      expect(fee['totalCount'], 1);
    },
  );

  test('A02 committed file survives reopen and identical retries', () async {
    final temp = await Directory.systemTemp.createTemp('ledger_test_');
    final path = '${temp.path}/离线.sqlite';
    addTearDown(() => temp.delete(recursive: true));
    final s = await EasyLedger.open(path: path);
    final w = await s.call(
      'wallets.save',
      writeArgs({'name': '银行', 'openingDate': '2020-01-01'}),
    );
    final pv = await s.call('transactions.preview', {
      'occurredAt': '2020-01-01T10:00:00Z',
      'type': 'expense',
      'fromAccountId': w['accountId'],
      'categoryId': 'cat_food',
      'paid': m('10.02'),
    });
    final request = writeArgs({'previewId': pv['previewId']});
    final results = await Future.wait(
      List.generate(5, (_) => s.call('transactions.commit', request)),
    );
    expect(results.map((r) => r['id']).toSet().length, 1);
    await s.close();
    await expectLater(s.call('wallets.list'), error('ENGINE_STOPPED'));
    final db = await EasyLedger.open(path: path);
    addTearDown(db.close);
    expect(await db.call('transactions.commit', request), results.first);
    expect((await db.call('transactions.search'))['totalCount'], 1);
    expect((await db.call('wallets.list'))['available'], m('-10.02'));
    expect(
      await db.call('operations.status', {
        'operationId': request['operationId'],
      }),
      results.first,
    );
    await expectLater(
      db.call('transactions.commit', {...request, 'previewId': 'wrong'}),
      error('IDEMPOTENCY_CONFLICT'),
    );
    await db.close();
    final check = sqlite3.open(path);
    expect(check.select('PRAGMA integrity_check').first.values.first, 'ok');
    expect(check.select('PRAGMA foreign_key_check'), isEmpty);
    check.close();
  });

  group('offline API', () {
    late EasyLedger s;
    late Json bank, shop;
    late String a, b;
    Future<Json> write(String name, Json data) => s.call(name, writeArgs(data));
    Future<Json> list() => s.call('wallets.list');
    Future<Json> post(Json data) => submit(s, data);
    Json expense(String amount) => {
      'type': 'expense',
      'categoryId': 'cat_food',
      'paid': m(amount),
      'fromAccountId': a,
    };
    Json topup() => {
      'type': 'merchant_topup',
      'fromAccountId': a,
      'toAccountId': b,
      'paid': m('20'),
      'fee': {'mode': 'included', 'money': m('1')},
    };
    Json refund(Json source, String amount) => {
      'type': 'refund',
      'originalId': source['id'],
      'principal': m(amount),
    };
    Json ref(Json r) => {'id': r['id'], 'expectedVersion': r['version']};
    setUp(() async {
      s = await EasyLedger.mock(seeded: false, today: today);
      bank = await write('wallets.save', {
        'name': '银行',
        'opening': m('1000'),
        'openingDate': '2025-01-01',
      });
      shop = await write('wallets.save', {
        'name': '商家',
        'type': 'merchant',
        'openingDate': '2025-01-01',
      });
      a = bank['accountId'] as String;
      b = shop['accountId'] as String;
    });
    tearDown(() async => s.close());

    test('six step acceptance with merchant purchase auto detection', () async {
      await post(expense('100'));
      await post(topup());
      final buy = await post({...expense('8'), 'fromAccountId': b});
      expect(buy['type'], 'prepaid_purchase');
      await post(refund(buy, '3'));
      await post({
        'type': 'income',
        'toAccountId': a,
        'received': m('500'),
        'categoryId': 'cat_salary',
      });
      final db = await s.call('dashboard.get');
      expect(db['wallets']['available'], m('1380.00'));
      expect(db['wallets']['prepaid'], m('14.00'));
      expect(db['allTime']['net'], '380.00');
      expect(db['allTime']['transactionCount'], 5);
      expect(
        (await s.call('reports.summary', {'view': 'consumption'}))['expense'],
        '106.00',
      );
    });

    test(
      'additional fee and merchant principal refund independently',
      () async {
        final t = await post({
          ...topup()..remove('paid'),
          'principal': m('20'),
          'fee': {'mode': 'additional', 'money': m('1')},
        });
        expect((await list())['available'], m('979.00'));
        expect((await list())['prepaid'], m('20.00'));
        await post({...refund(t, '4.10'), 'refundFee': m('0.60')});
        expect((await list())['prepaid'], m('15.90'));
        expect((await list())['available'], m('983.70'));
        await expectLater(
          post({...refund(t, '0'), 'refundFee': m('0.41')}),
          error('REFUND_LIMIT_EXCEEDED'),
        );
        expect((await s.call('reports.summary'))['expense'], '16.30');
        expect(
          (await s.call('reports.summary', {'view': 'consumption'}))['expense'],
          '0.40',
        );
      },
    );

    test(
      'cannot take prepaid money out by transfer or overdraw historically',
      () async {
        final t = await post(topup());
        await post({...expense('15'), 'fromAccountId': b});
        await expectLater(
          post({
            'type': 'transfer',
            'fromAccountId': b,
            'toAccountId': a,
            'paid': m('2'),
          }),
          error('INVALID_ARGUMENT'),
        );
        await expectLater(post(refund(t, '5')), error('INSUFFICIENT_PREPAID'));
        await expectLater(
          post({
            ...expense('1'),
            'fromAccountId': b,
            'occurredAt': '2026-12-18T09:00:00Z',
          }),
          error('INSUFFICIENT_PREPAID'),
        );
        await expectLater(
          write('transactions.delete', ref(t)),
          error('INSUFFICIENT_PREPAID'),
        );
        expect((await list())['prepaid'], m('4.00'));
        expect((await s.call('trash.list'))['totalCount'], 0);
      },
    );

    test('wallet transfer and balance correction only charge fee', () async {
      final other = await write('accounts.open', {'name': '微信'});
      final transfer = {
        'type': 'transfer',
        'fromAccountId': a,
        'toAccountId': other['accountId'],
        'paid': m('50'),
      };
      await post(transfer);
      expect((await list())['available'], m('1000.00'));
      await post({
        ...transfer,
        'fee': {'mode': 'included', 'money': m('0.15')},
      });
      await write('accounts.adjust', {
        'occurredAt': at,
        'accountId': a,
        'delta': m('-3'),
      });
      final d = await s.call('dashboard.get');
      expect(d['wallets']['available'], m('996.85'));
      expect(d['allTime']['expense'], '0.15');
      expect(d['allTime']['transactionCount'], 2);
    });

    test('A06 calendar day denominator and zero-filled graphs', () async {
      await post(expense('3800'));
      final r = await s.call('reports.trend');
      expect(r['dailyAvgExpense'], '200.00');
      expect(r['elapsedDays'], 19);
      expect(r['recordedDays'], 1);
      expect(r['points'], hasLength(19));
      expect(r['points'][0]['expense'], '0.00');
      for (final (period, count) in [('day', 24), ('week', 6), ('year', 12)]) {
        final result = await s.call('reports.trend', {'period': period});
        expect(result['points'], hasLength(count));
        expect(result['expense'], '3800.00');
      }
      final old = await s.call('reports.summary', {'anchorDate': '2026-11-16'});
      expect(old['elapsedDays'], 30);
      expect(old['expense'], '0.00');
    });

    test(
      'A07 concurrent partial refunds, remaining amount checked on commit',
      () async {
        final t = await post(expense('100'));
        final one = await s.call('refunds.preview', {
          ...refund(t, '50'),
          'occurredAt': at,
        });
        await post(refund(t, '60'));
        await expectLater(
          write('refunds.commit', {'previewId': one['previewId']}),
          error('REFUND_LIMIT_EXCEEDED'),
        );
        expect(
          (await s.call('refunds.context', {
            'originalId': t['id'],
          }))['remainingPrincipal'],
          m('40.00'),
        );
        await expectLater(
          write('transactions.delete', ref(t)),
          error('DEPENDENT_RECORDS'),
        );
        await post(refund(t, '40'));
        expect((await list())['available'], m('1000.00'));
        expect(
          (await s.call('transactions.detail', {
            'id': t['id'],
          }))['allowedActions'],
          isEmpty,
        );
      },
    );

    test('A08 delete, recover, undo and stale undo', () async {
      final t = await post(expense('11'));
      final removed = await write('transactions.delete', ref(t));
      expect((await s.call('trash.list'))['totalCount'], 1);
      expect((await list())['available'], m('1000.00'));
      final restored = await write('trash.restore', ref(removed));
      expect(restored['id'], t['id']);
      expect((await list())['available'], m('989.00'));
      await expectLater(
        write('operations.undo', {'undoOperationId': t['undoOperationId']}),
        error('VERSION_CONFLICT'),
      );
      await write('operations.undo', {
        'undoOperationId': restored['undoOperationId'],
      });
      expect((await list())['available'], m('1000.00'));
    });

    test(
      'edit replaces effects, undo restores old version, stale edits rejected',
      () async {
        final t = await post(expense('20'));
        final edited = await post({...expense('30'), ...ref(t)});
        expect((await list())['available'], m('970.00'));
        await expectLater(
          post({...expense('40'), ...ref(t)}),
          error('VERSION_CONFLICT'),
        );
        final undone = await write('operations.undo', {
          'undoOperationId': edited['undoOperationId'],
        });
        expect(undone['version'], 3);
        expect((await list())['available'], m('980.00'));
        expect((await s.call('reports.summary'))['transactionCount'], 1);
      },
    );

    test(
      'A09 template omits old time, respects archive and summary spans pages',
      () async {
        final tx = await post({
          ...expense('0.10'),
          'title': '拿铁',
          'tags': ['coffee'],
        });
        final template = await write('templates.save', {
          'name': '咖啡',
          'transactionId': tx['id'],
        });
        final draft = await s.call('templates.instantiate', {
          'id': template['id'],
        });
        expect(draft['draft']['occurredAt'], isNull);
        await post(draft['draft'] as Json);
        final found = await s.call('transactions.search', {
          'query': 'Coffee',
          'limit': 1,
        });
        expect(found['totalCount'], 2);
        expect(found['summary']['expense'], '0.20');
        expect(found['nextCursor'], isA<String>());
        final next = await s.call('transactions.search', {
          'query': 'Coffee',
          'limit': 1,
          'cursor': found['nextCursor'],
        });
        expect(next['items'][0]['id'], isNot(found['items'][0]['id']));
        await write('wallets.archive', ref(bank));
        final retry = await s.call('templates.instantiate', {
          'id': template['id'],
        });
        expect(retry['needsInput'], ['fromAccountId']);
        await expectLater(post(expense('1')), error('ACCOUNT_ARCHIVED'));
      },
    );

    test(
      'category descendants, archive, graph cycles and conflicting versions',
      () async {
        final parent = await write('categories.save', {
          'name': '父',
          'kind': 'expense',
        });
        final sub = await write('categories.save', {
          'name': '子',
          'kind': 'expense',
          'parentId': parent['id'],
        });
        await expectLater(
          write('categories.save', {...ref(parent), 'parentId': sub['id']}),
          error('INVALID_ARGUMENT'),
        );
        await post({...expense('4.20'), 'categoryId': sub['id']});
        final r = await s.call('reports.categories', {
          'categoryId': parent['id'],
        });
        expect(r['items'][0]['amount'], '4.20');
        await expectLater(
          write('categories.archive', ref(parent)),
          error('DEPENDENT_RECORDS'),
        );
        await write('categories.archive', ref(sub));
        await expectLater(
          post({...expense('3'), 'categoryId': sub['id']}),
          error('CATEGORY_ARCHIVED'),
        );
        expect((await s.call('reports.summary'))['expense'], '4.20');
      },
    );

    test(
      'reject malformed amounts, dates, wrong currency and mismatched fees',
      () async {
        for (final x in ['1e3', '10.001', '0.00', '-2', 'NaN']) {
          await expectLater(post(expense(x)), error('INVALID_ARGUMENT'));
        }
        await expectLater(
          post({...expense('1'), 'occurredAt': '2026-02-30T00:00:00Z'}),
          error('INVALID_ARGUMENT'),
        );
        await expectLater(
          post({
            ...expense('1'),
            'paid': {'amount': '1', 'currency': 'USD'},
          }),
          error('UNSUPPORTED_CURRENCY'),
        );
        await expectLater(
          post({...topup(), 'principal': m('20')}),
          error('INVALID_ARGUMENT'),
        );
        expect((await list())['available'], m('1000.00'));
      },
    );

    test(
      'refund is a negative expense on its own day. Chart and detail agree',
      () async {
        final tx = await post({
          ...expense('80'),
          'occurredAt': '2026-11-30T23:00:00+08:00',
        });
        await post(refund(tx, '25'));
        final report = await s.call('reports.categories');
        expect(report['expense'], '-25.00');
        expect(report['income'], '0.00');
        expect(report['items'][0]['shareBps'], isNull);
        expect((await s.call('reports.breakdown'))['totalCount'], 1);
        expect(
          (await s.call('reports.breakdown', {
            'anchorDate': '2026-11-30',
          }))['summary']['expense'],
          '80.00',
        );
        expect((await s.call('dashboard.get'))['allTime']['recordedDays'], 2);
      },
    );

    test('cannot restore a refund against a changed original', () async {
      final t = await post(expense('15'));
      final r = await post(refund(t, '10'));
      final deleted = await write('transactions.delete', ref(r));
      await post({...ref(t), ...expense('12')});
      await expectLater(
        write('trash.restore', ref(deleted)),
        error('DEPENDENT_RECORDS'),
      );
      expect((await list())['available'], m('988.00'));
    });

    test(
      'detail and search share active refund chain across delete/restore',
      () async {
        final original = await post(topup());
        final first = await post({
          ...refund(original, '2'),
          'refundFee': m('0.50'),
        });
        final second = await post(refund(original, '1'));
        final unrelated = await post(expense('9'));
        await post(refund(unrelated, '1'));
        final query = {'originalId': original['id']};
        Future<Json> detail() =>
            s.call('transactions.detail', {'id': original['id']});
        final before = await detail();
        final chain = before['relatedRefunds'] as List;
        expect(chain.map((e) => e['id']), [second['id'], first['id']]);
        expect(chain.last['received'], m('2.50'));
        expect(chain.last['refundFee'], m('0.50'));
        expect(before['refundContext']['remainingPrincipal'], m('16.00'));
        expect((await s.call('transactions.search', query))['totalCount'], 2);
        final gone = await write('transactions.delete', ref(first));
        expect((await detail())['relatedRefunds'], hasLength(1));
        expect((await s.call('transactions.search', query))['totalCount'], 1);
        final trash = await s.call('trash.list', query);
        expect(
          DateTime.parse(trash['items'][0]['deletedAt'] as String).isUtc,
          isTrue,
        );
        final restored = await write('trash.restore', ref(gone));
        expect(restored['deletedAt'], isNull);
        expect((await detail())['relatedRefunds'], hasLength(2));
      },
    );

    test(
      'archived categories keep their presentation metadata in reports',
      () async {
        final category = await write('categories.save', {
          'name': '数字服务',
          'kind': 'expense',
          'icon': 'cloud',
          'color': '#3399EE',
        });
        await post({...expense('4.20'), 'categoryId': category['id']});
        await write('categories.archive', ref(category));
        final row = (await s.call('reports.categories'))['items'][0];
        expect(row['archived'], true);
        expect(row['icon'], 'cloud');
        expect(row['color'], '#3399EE');
        expect(row['amount'], '4.20');
      },
    );

    test('prepaid refund cannot become ordinary cash income', () async {
      await post(topup());
      final buy = await post({...expense('5'), 'fromAccountId': b});
      await expectLater(
        post({...refund(buy, '2'), 'toAccountId': a}),
        error('INVALID_ARGUMENT'),
      );
      expect((await list())['prepaid'], m('14.00'));
    });

    test(
      'changing data invalidates pagination instead of silently duplicating rows',
      () async {
        await post(expense('1'));
        await post(expense('2'));
        final page = await s.call('transactions.search', {'limit': 1});
        await post(expense('3'));
        await expectLater(
          s.call('transactions.search', {'cursor': page['nextCursor']}),
          error('CURSOR_STALE'),
        );
      },
    );

    test(
      'wallet metadata changes retain opening amount and prepaid rules',
      () async {
        final edited = await write('wallets.save', {
          ...ref(bank),
          'name': '工行',
          'last4': '0123',
          'institution': '工商银行',
        });
        expect(edited['balance'], m('1000.00'));
        expect(edited['last4'], '0123');
        await expectLater(
          write('wallets.save', {...ref(edited), 'opening': m('5')}),
          error('INVALID_ARGUMENT'),
        );
        await expectLater(
          write('wallets.save', {...ref(shop), 'prepaid': false}),
          error('WALLET_TYPE_CONFLICT'),
        );
        final custom = await write('wallets.save', {
          'name': '预付',
          'withdrawable': false,
        });
        expect(custom['prepaid'], true);
        expect(custom['includeInAssets'], false);
      },
    );

    test(
      'fee and principal are separate category shares; exact cents',
      () async {
        await post(topup());
        final r = await s.call('reports.categories');
        expect((r['items'] as List).map((i) => i['shareBps']), [9500, 500]);
        for (int n = 0; n < 20; n++) {
          await post(expense('0.01'));
        }
        expect((await list())['available'], m('979.80'));
        expect((await s.call('reports.summary'))['expense'], '20.20');
      },
    );

    test(
      'preview makes no persistent changes and cannot be committed twice',
      () async {
        final pv = await s.call('transactions.preview', {
          ...topup(),
          'occurredAt': at,
        });
        expect(pv['received'], m('19.00'));
        expect((await list())['prepaid'], m('0.00'));
        final receipt = await write('transactions.commit', {
          'previewId': pv['previewId'],
        });
        expect(receipt['accountChanges'], pv['accountChanges']);
        expect(receipt['affectedAccountIds'], [a, b]);
        await expectLater(
          write('transactions.commit', {'previewId': pv['previewId']}),
          error('PREVIEW_EXPIRED'),
        );
      },
    );
  });
}
