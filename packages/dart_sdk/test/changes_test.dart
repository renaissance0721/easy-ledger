import 'dart:io';
import 'dart:convert';
import 'package:easy_ledger/easy_ledger.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';
import 'ledger_test.dart' show today, at, m, writeArgs, error, submit;

const ordered = '2026-11-30T23:00:00+08:00';
const usd = {'currency': 'USD', 'amount': '10.00'};
Json ref(Json item) => {'id': item['id'], 'expectedVersion': item['version']};

void main() {
  late EasyLedger db;
  late Json bank;
  Future<Json> write(String method, Json args) =>
      db.call(method, writeArgs(args));
  Future<Json> info() => db.call('wallets.detail', {'id': bank['id']});
  Future<Json> create([Json? price]) => write('pending.create', {
    'fromAccountId': bank['accountId'],
    'categoryId': 'cat_service',
    'orderedAt': ordered,
    'note': 'Steam',
    ...price ?? {'estimatedPaid': m('22')},
  });
  Future<Json> preview(Json h, [String? amount]) => db.call(
    'pending.previewSettlement',
    {...ref(h), 'settledAt': at, if (amount != null) 'paid': m(amount)},
  );
  Future<Json> settle(Json h, [String? amount]) async => write(
    'pending.settle',
    {...ref(h), 'previewId': (await preview(h, amount))['previewId']},
  );
  Json expense(Json data) => {
    'type': 'expense',
    'categoryId': 'cat_food',
    'fromAccountId': bank['accountId'],
    ...data,
  };
  setUp(() async {
    db = await EasyLedger.mock(today: today, seeded: false);
    bank = await write('wallets.save', {
      'type': 'bank',
      'name': 'Bank',
      'openingDate': '2026-01-01',
      'opening': m('1000'),
    });
  });
  tearDown(() async => db.close());

  test(
    'v1 backup, legacy mismatch, reboot and durable settlement retry',
    () async {
      final dir = await Directory.systemTemp.createTemp('ledger-v1-');
      addTearDown(() async {
        await db.close();
        await dir.delete(recursive: true);
      });
      final file = '${dir.path}/账本.sqlite';
      await db.close();
      db = await EasyLedger.open(path: file);
      bank = await write('wallets.save', {
        'name': '旧账户',
        'type': 'merchant_withdrawable',
        'openingDate': '2020-01-01',
        'opening': m('1000'),
      });
      const past = '2020-01-02T12:00:00Z';
      await submit(db, expense({'paid': m('10'), 'occurredAt': past}));
      await db.close();
      final v1 = sqlite3.open(file);
      try {
        v1.execute(
          'DROP TABLE pending; DROP TABLE rates; DROP TABLE currencies; PRAGMA user_version=1;',
        );
        v1.execute('UPDATE wallets SET meta=?', [
          jsonEncode({
            'type': 'merchant',
            'withdrawable': true,
            'currency': 'CNY',
          }),
        ]);
      } finally {
        v1.close();
      }
      db = await EasyLedger.open(path: file);
      final backup = dir
          .listSync()
          .where((f) => f.path.contains('before-v2'))
          .single;
      final snapshot = sqlite3.open(backup.path, mode: OpenMode.readOnly);
      try {
        expect(snapshot.userVersion, 1);
        expect(snapshot.select('SELECT * FROM transactions'), hasLength(1));
      } finally {
        snapshot.close();
      }
      final legacy = await info();
      expect(legacy['typeConflict'], true);
      expect(legacy['prepaid'], false);
      expect(legacy['balance'], m('990.00'));
      final fixed = await write('wallets.save', {
        ...ref(legacy),
        'type': 'bank',
      });
      expect(fixed['typeConflict'], false);
      final h = await write('pending.create', {
        'fromAccountId': bank['accountId'],
        'categoryId': 'cat_service',
        'orderedAt': past,
        'estimatedPaid': m('22'),
      });
      await db.close();
      db = await EasyLedger.open(path: file);
      expect((await info())['availableBalance'], m('968.00'));
      final pv = await db.call('pending.previewSettlement', {
        ...ref(h),
        'settledAt': past,
      });
      final args = writeArgs({...ref(h), 'previewId': pv['previewId']});
      final tx = await db.call('pending.settle', args);
      await db.close();
      db = await EasyLedger.open(path: file);
      expect(await db.call('pending.settle', args), tx);
      expect((await info())['balance'], m('968.00'));
      expect((await db.call('transactions.search'))['totalCount'], 2);
      expect(
        dir.listSync().where((f) => f.path.contains('before-v2')),
        hasLength(1),
      );
    },
  );

  test(
    'wallet definitions are enforceable and only unused accounts can switch nature',
    () async {
      for (final type in (await db.call('wallets.types'))['items'] as List) {
        if (type['prepaid'] == null) continue;
        await expectLater(
          write('wallets.save', {
            'name': 'x',
            'type': type['type'],
            'withdrawable': type['prepaid'],
          }),
          error('WALLET_TYPE_CONFLICT'),
        );
      }
      await expectLater(
        write('wallets.save', {'name': 'x', 'type': 'bank', 'prepaid': true}),
        error('WALLET_TYPE_CONFLICT'),
      );
      final merchant = await write('wallets.save', {
        ...ref(bank),
        'type': 'merchant',
        'reconfigure': true,
        'opening': m('2'),
      });
      expect(merchant['prepaid'], true);
      expect(merchant['includeInAssets'], false);
      final regular = await write('wallets.save', {
        ...ref(merchant),
        'type': 'merchant_withdrawable',
        'reconfigure': true,
      });
      expect(regular['includeInAssets'], true);
      expect(regular['balance'], m('2.00'));
      await submit(db, expense({'paid': m('1')}));
      expect((await info())['canReconfigure'], false);
      await expectLater(
        write('wallets.save', {
          ...ref(regular),
          'type': 'merchant',
          'reconfigure': true,
        }),
        error('DEPENDENT_RECORDS'),
      );
      final card = await write('wallets.save', {
        ...ref(regular),
        'type': 'bank_account',
      });
      expect(card['balance'], m('1.00'));
    },
  );

  test(
    'hold 22 then settle 23.50 once on debit day and refund normally',
    () async {
      final h = await create();
      final d = await db.call('dashboard.get');
      expect(d['wallets']['balance'], m('1000.00'));
      expect(d['wallets']['available'], m('978.00'));
      expect(d['pending']['pendingCount'], 1);
      expect(d['allTime']['transactionCount'], 0);
      expect(d['allTime']['recordedDays'], 0);
      expect((await info())['pendingAmount'], m('22.00'));
      expect((await info())['availableBalance'], m('978.00'));
      await expectLater(
        db.call('refunds.context', {'originalId': h['id']}),
        error('NOT_FOUND'),
      );
      final pv = await preview(h, '23.50');
      final otherPreview = await preview(h, '25.00');
      expect(pv['difference'], m('1.50'));
      expect((await info())['balance'], m('1000.00'));
      final args = writeArgs({...ref(h), 'previewId': pv['previewId']});
      await expectLater(
        db.call('transactions.commit', args),
        error('INVALID_ARGUMENT'),
      );
      final results = await Future.wait([
        db.call('pending.settle', args),
        db.call('pending.settle', args),
      ]);
      expect(results.first, results.last);
      await expectLater(
        write('pending.settle', {
          ...ref(h),
          'previewId': otherPreview['previewId'],
        }),
        error('VERSION_CONFLICT'),
      );
      final tx = results.first;
      expect(tx['id'], h['id']);
      expect(tx['pending']['status'], 'settled');
      expect(tx['displayTitle'], 'Steam');
      final wallet = await info();
      expect(wallet['pendingCount'], 0);
      expect(wallet['balance'], m('976.50'));
      expect(wallet['availableBalance'], m('976.50'));
      expect(
        (await db.call('reports.summary', {
          'anchorDate': '2026-11-30',
        }))['expense'],
        '0.00',
      );
      for (final view in ['cash', 'consumption']) {
        final sum = await db.call('reports.summary', {'view': view});
        expect(sum['expense'], '23.50');
        expect(sum['transactionCount'], 1);
        expect(sum['recordedDays'], 1);
      }
      await expectLater(
        preview(tx['pending'] as Json),
        error('PENDING_CLOSED'),
      );
      await expectLater(
        submit(db, {...tx['draft'] as Json, ...ref(tx), 'paid': m('20')}),
        error('NOT_EDITABLE'),
      );
      await submit(db, {
        'type': 'refund',
        'originalId': tx['id'],
        'principal': m('3.5'),
      });
      expect((await info())['balance'], m('980.00'));
    },
  );

  test(
    'switch account and cancel releases exactly one hold; stale preview is blocked',
    () async {
      final a = await create();
      final b = await create();
      final pv = await preview(a);
      final other = await write('wallets.save', {
        'name': 'B',
        'openingDate': '2026-01-01',
        'includeInAssets': false,
      });
      final changed = await write('pending.update', {
        ...ref(a),
        'fromAccountId': other['accountId'],
        'estimatedPaid': m('33'),
      });
      expect((await info())['availableBalance'], m('978.00'));
      expect((await db.call('wallets.list'))['available'], m('978.00'));
      expect((await db.call('pending.summary'))['pendingAmount'], m('55.00'));
      await expectLater(
        write('pending.settle', {...ref(a), 'previewId': pv['previewId']}),
        error('VERSION_CONFLICT'),
      );
      await expectLater(
        write('pending.settle', {...ref(b), 'previewId': pv['previewId']}),
        error('INVALID_ARGUMENT'),
      );
      await expectLater(
        write('wallets.archive', ref(other)),
        error('DEPENDENT_RECORDS'),
      );
      await expectLater(
        write('categories.archive', {
          'id': 'cat_service',
          'expectedVersion': 1,
        }),
        error('DEPENDENT_RECORDS'),
      );
      await write('pending.cancel', ref(changed));
      expect(
        (await db.call('pending.list', {'status': 'cancelled'}))['totalCount'],
        1,
      );
      await write('wallets.archive', ref(other));
      final tx = await settle(b);
      expect(tx['principal'], m('22.00'));
      final trash = await write('transactions.delete', ref(tx));
      expect((await info())['availableBalance'], m('1000.00'));
      expect((await db.call('pending.list'))['totalCount'], 0);
      expect(
        (await db.call('pending.detail', {'id': b['id']}))['transactionStatus'],
        'deleted',
      );
      await write('trash.restore', ref(trash));
      expect((await info())['balance'], m('978.00'));
    },
  );

  test(
    'no pending on merchant, invalid dates, wrong kind or zero debit',
    () async {
      final shop = await write('wallets.save', {
        'type': 'merchant',
        'name': 'shop',
        'openingDate': '2026-01-01',
      });
      for (final bad in [
        {'fromAccountId': shop['accountId']},
        {'categoryId': 'cat_salary'},
        {'orderedAt': '2027-01-01T00:00:00Z'},
        {'estimatedPaid': m('0')},
      ]) {
        await expectLater(
          create({'estimatedPaid': m('1'), ...bad}),
          error('INVALID_ARGUMENT'),
        );
      }
      final h = await create();
      await expectLater(
        db.call('pending.previewSettlement', {
          ...ref(h),
          'settledAt': '2026-10-01T00:00:00Z',
        }),
        error('INVALID_ARGUMENT'),
      );
      await expectLater(preview(h, '0'), error('INVALID_ARGUMENT'));
      expect((await db.call('pending.list'))['totalCount'], 1);
    },
  );

  test(
    'unpriced foreign purchase, explicit repricing, immutable history and actual rate',
    () async {
      final h = await create({'originalMoney': usd});
      expect(h['estimatedPaid'], isNull);
      expect((await info())['availableComplete'], false);
      final unknown = await db.call('pending.summary');
      expect(unknown['unpricedPendingCount'], 1);
      expect(unknown['unpriced'][0]['originalMoney'], usd);
      await expectLater(preview(h), error('INVALID_ARGUMENT'));
      await expectLater(
        write('pending.refreshRate', ref(h)),
        error('RATE_REQUIRED'),
      );
      await write('rates.save', {'code': 'USD', 'rate': '7.12'});
      final updated = await write('pending.refreshRate', ref(h));
      expect(updated['estimatedPaid'], m('71.20'));
      expect((await info())['availableBalance'], m('928.80'));
      await write('rates.save', {'code': 'USD', 'rate': '8'});
      final edited = await write('pending.update', {
        ...ref(updated),
        'note': 'Steam 2',
      });
      expect(edited['quote']['rate'], '7.12');
      final tx = await settle(edited, '67');
      expect(tx['draft']['fx']['rate'], '6.7');
      expect(tx['draft']['originalMoney'], usd);
      expect(tx['settlement']['quote']['rate'], '7.12');
      expect(tx['settlement']['difference'], m('-4.20'));
      expect((await info())['balance'], m('933.00'));
      expect((await db.call('reports.summary'))['income'], '0.00');
    },
  );

  test(
    'unpriced order can settle directly with known CNY and no rate',
    () async {
      final h = await create({'originalMoney': usd});
      final tx = await settle(h, '67');
      expect(tx['settlement']['difference'], isNull);
      expect((await info())['availableComplete'], true);
      expect(tx['draft']['fx']['source'], 'actual');
    },
  );

  test(
    'historical quote cutoff, exact rounding, preview invalidation and template',
    () async {
      await write('rates.save', {'code': 'USD', 'rate': '7.12'});
      expect(
        (await db.call('rates.get', {
          'code': 'USD',
          'date': '2026-11-30',
        }))['quote'],
        isNull,
      );
      await expectLater(
        submit(db, expense({'occurredAt': ordered, 'originalMoney': usd})),
        error('RATE_REQUIRED'),
      );
      final draft = expense({'originalMoney': usd, 'occurredAt': at});
      final pv = await db.call('transactions.preview', draft);
      expect(pv['paid'], m('71.20'));
      await write('rates.save', {'code': 'USD', 'rate': '7.1205'});
      await expectLater(
        write('transactions.commit', {'previewId': pv['previewId']}),
        error('PREVIEW_EXPIRED'),
      );
      final tx = await submit(db, draft);
      expect(tx['principal'], m('71.21'));
      final tpl = await write('templates.save', {
        'name': 'Steam',
        'transactionId': tx['id'],
      });
      expect(tpl['draft']['paid'], isNull);
      await write('rates.save', {'code': 'USD', 'rate': '9'});
      final updated = await submit(db, {
        ...tx['draft'] as Json,
        ...ref(tx),
        'note': 'only note',
      });
      expect(updated['draft']['fx']['rate'], '7.1205');
      final actual = await submit(db, {...draft, 'paid': m('67')});
      expect(actual['principal'], m('67.00'));
    },
  );

  test('custom precision, manual quote and income', () async {
    await write('currencies.add', {'code': 'PTS', 'name': '积分', 'digits': 4});
    final tx = await submit(db, {
      'type': 'income',
      'toAccountId': bank['accountId'],
      'categoryId': 'cat_salary',
      'originalMoney': {'amount': '0.5001', 'currency': 'PTS'},
      'rate': '50',
    });
    expect(tx['principal'], m('25.01'));
    await expectLater(
      create({
        'originalMoney': {'amount': '1.1', 'currency': 'JPY'},
      }),
      error('INVALID_ARGUMENT'),
    );
    await expectLater(
      create({'originalMoney': usd, 'rate': '0'}),
      error('INVALID_ARGUMENT'),
    );
  });

  test(
    'display titles, category tree and parent rollup count each transaction once',
    () async {
      final child = await write('categories.save', {
        'parentId': 'cat_food',
        'name': '早餐',
        'kind': 'expense',
      });
      final tree = await db.call('categories.tree', {'kind': 'expense'});
      expect(tree['tree'][0]['children'][0]['id'], child['id']);
      final t = await submit(
        db,
        expense({
          'categoryId': child['id'],
          'paid': m('8'),
          'note': '  包子  ',
          'title': 'old',
          'merchant': 'old name',
          'tags': ['test'],
        }),
      );
      expect(t['displayTitle'], '包子');
      final edited = await submit(db, {
        ...expense({'categoryId': child['id'], 'paid': m('8'), 'note': ' '}),
        ...ref(t),
      });
      expect(edited['displayTitle'], '早餐');
      expect(edited['draft']['title'], 'old');
      expect(edited['draft']['merchant'], 'old name');
      await submit(db, expense({'paid': m('2')}));
      final rolled = await db.call('reports.categories', {'groupBy': 'parent'});
      expect(rolled['items'], hasLength(1));
      expect(rolled['items'][0]['amount'], '10.00');
      expect(rolled['items'][0]['transactionCount'], 2);
      expect(
        (await db.call('reports.breakdown', {
          'categoryId': 'cat_food',
        }))['summary']['expense'],
        '10.00',
      );
    },
  );

  test(
    'wallet trash, restore, Option A purge and trash.empty work safely',
    () async {
      // 1. Unused wallet can be trashed, restored, trashed again, and purged
      final unused = await write('wallets.save', {
        'name': '建错的测试卡',
        'type': 'cash',
        'opening': m('50'),
        'openingDate': '2026-12-01',
      });
      final trashed = await write('wallets.delete', ref(unused));
      expect(trashed['deleted'], true);
      expect(trashed['canPurge'], true);
      expect(
        ((await db.call('wallets.list', {'includeArchived': true}))['items']
                as List)
            .any((w) => w['id'] == unused['id']),
        false,
      );
      expect((await db.call('wallets.trash'))['items'], hasLength(1));

      final restored = await write('wallets.restore', ref(trashed));
      expect(restored['deleted'], false);
      expect((await db.call('wallets.trash'))['items'], isEmpty);

      final trashed2 = await write('wallets.delete', ref(restored));
      final purged = await write('wallets.purge', ref(trashed2));
      expect(purged['purged'], true);
      expect((await db.call('wallets.trash'))['items'], isEmpty);

      // 2. Wallet with linked transaction cannot be purged until tx is purged
      final tx = await submit(db, expense({'paid': m('12')}));
      final trashedBank = await write('wallets.delete', ref(bank));
      expect(trashedBank['canPurge'], false);
      await expectLater(
        write('wallets.purge', ref(trashedBank)),
        error('DEPENDENT_RECORDS'),
      );

      // Delete tx -> trash.empty purges both tx and now-unlinked trashedBank!
      final delTx = await write('transactions.delete', ref(tx));
      expect(delTx['status'], 'deleted');
      final emptied = await write('trash.empty', {});
      expect(emptied['purgedTransactions'], 1);
      expect(emptied['purgedWallets'], 1);
      expect(emptied['skippedWallets'], 0);
      expect((await db.call('trash.list'))['items'], isEmpty);
      expect((await db.call('wallets.trash'))['items'], isEmpty);
    },
  );
}
