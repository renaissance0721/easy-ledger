import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart' show sha256;
import 'package:easy_ledger/easy_ledger.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';
import 'ledger_test.dart' show m, submit, error, writeArgs;

int _cents(String s) => int.parse(s.replaceAll('.', ''));
Json _ref(Json r, [Json extra = const {}]) => {
  'id': r['id'],
  'expectedVersion': r['version'],
  ...extra,
};
Json _byId(List list) {
  final out = <String, Json>{};
  for (final e in list) {
    final row = Map<String, dynamic>.from(e as Map);
    out[row['id'] as String] = row;
  }
  return out;
}

Json _byCategory(List list) {
  final out = <String, Json>{};
  for (final e in list) {
    final row = Map<String, dynamic>.from(e as Map);
    out[row['categoryId'] as String] = row;
  }
  return out;
}

List<String> _sortedIds(Iterable ids) =>
    [for (final id in ids) id as String]..sort();

void main() {
  late Directory dir;
  late EasyLedger db;
  late Json bank;
  String file(String name) => '${dir.path}/$name';
  Future<Json> write(String method, Json args) =>
      db.call(method, writeArgs(args));
  Future<Json> undo(String undoOperationId) =>
      write('operations.undo', {'undoOperationId': undoOperationId});
  Future<Json> summary({String? ledgerId, String view = 'cash'}) =>
      db.call('reports.summary', {
        'period': 'month',
        'asOfDate': '2026-12-19',
        'view': view,
        'ledgerId': ?ledgerId,
      });
  Future<Json> walletItems() async {
    final list = await db.call('wallets.list');
    return {
      for (final w in list['items'] as List)
        (w as Map)['id'] as String: Map<String, dynamic>.from(w),
    };
  }

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('easy_phase31_');
    db = await EasyLedger.mock(today: '2026-12-19', seeded: false);
    bank = await write('wallets.save', {
      'name': '银行卡',
      'type': 'bank',
      'opening': m('10000'),
      'openingDate': '2025-01-01',
    });
  });
  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  test(
    'DB v5 upgrades once with pre-v6 backup and backfills transaction_ledgers',
    () async {
      final path = file('legacy-v5.sqlite');
      final first = await EasyLedger.open(path: path, today: '2026-12-19');
      final w = await first.call(
        'wallets.save',
        writeArgs({
          'name': '银行',
          'opening': m('1000'),
          'openingDate': '2025-01-01',
        }),
      );
      final trip = await first.call('ledgers.save', writeArgs({'name': '旅行'}));
      final a = await submit(first, {
        'type': 'expense',
        'fromAccountId': w['accountId'],
        'categoryId': 'cat_food',
        'paid': m('12'),
      });
      final b = await submit(first, {
        'type': 'expense',
        'fromAccountId': w['accountId'],
        'categoryId': 'cat_travel',
        'paid': m('34'),
        'ledgerId': trip['id'],
      });
      expect(a['linkedLedgerIds'], isEmpty);
      await first.close();
      final raw = sqlite3.open(path);
      raw.execute('DROP TABLE transaction_ledgers; PRAGMA user_version=5;');
      raw.close();

      final upgraded = await EasyLedger.open(path: path, today: '2026-12-19');
      expect((await upgraded.call('reports.summary'))['expense'], '46.00');
      expect(
        (await upgraded.call('transactions.detail', {
          'id': a['id'],
        }))['linkedLedgerIds'],
        isEmpty,
      );
      await upgraded.close();
      final snaps = dir
          .listSync()
          .where((f) => f.path.contains('before-v8-'))
          .toList();
      expect(snaps, hasLength(1));
      final before = sqlite3.open(snaps.single.path, mode: OpenMode.readOnly);
      expect(before.userVersion, 5);
      expect(
        before.select(
          "SELECT name FROM sqlite_master WHERE name='transaction_ledgers'",
        ),
        isEmpty,
      );
      before.close();
      final after = sqlite3.open(path);
      expect(after.userVersion, 8);
      final rows = after.select(
        'SELECT tx,ledger,is_primary FROM transaction_ledgers ORDER BY tx',
      );
      expect(rows, hasLength(2));
      final mapped = {
        for (final r in rows) r['tx'] as String: (r['ledger'], r['is_primary']),
      };
      expect(mapped[a['id']], ('ledger_daily', 1));
      expect(mapped[b['id']], (trip['id'] as String, 1));
      expect(
        after
            .select(
              'SELECT COUNT(*) AS n FROM transactions t WHERE NOT EXISTS (SELECT 1 FROM transaction_ledgers tl WHERE tl.tx=t.id AND tl.is_primary=1)',
            )
            .single['n'],
        0,
      );
      after.close();

      final again = await EasyLedger.open(path: path);
      await again.close();
      expect(
        dir.listSync().where((f) => f.path.contains('before-v8-')),
        hasLength(1),
      );
    },
  );

  test(
    'A05 linked ledger contributes 3500 to daily while all stays 5300; wallet debited once; refund inherits links',
    () async {
      final trip = await write('ledgers.save', {'name': '旅行'});
      final linkedExpense = await submit(db, {
        'type': 'expense',
        'ledgerId': trip['id'],
        'fromAccountId': bank['accountId'],
        'categoryId': 'cat_travel',
        'paid': m('3500'),
        'note': '机票',
      });
      final otherExpense = await submit(db, {
        'type': 'expense',
        'ledgerId': trip['id'],
        'fromAccountId': bank['accountId'],
        'categoryId': 'cat_travel',
        'paid': m('1800'),
        'note': '酒店',
      });
      expect(linkedExpense['ledgerId'], trip['id']);
      expect(linkedExpense['linkedLedgerIds'], isEmpty);
      expect(linkedExpense['affectedLedgerIds'], [trip['id']]);
      expect(otherExpense['ledgerId'], trip['id']);
      final walletsBefore = await db.call('wallets.list');

      final linked = await write('transactions.setLinkedLedgers', {
        'id': linkedExpense['id'],
        'expectedVersion': linkedExpense['version'],
        'linkedLedgerIds': ['ledger_daily', trip['id'], 'ledger_daily'],
      });
      expect(linked['linkedLedgerIds'], ['ledger_daily']);
      expect(linked['version'], (linkedExpense['version'] as int) + 1);
      expect(linked['affectedLedgerIds'], [trip['id'], 'ledger_daily']);
      expect(await db.call('wallets.list'), walletsBefore);

      expect(
        (await summary(ledgerId: trip['id'] as String))['expense'],
        '5300.00',
      );
      expect((await summary(ledgerId: 'ledger_daily'))['expense'], '3500.00');
      final all = await summary(ledgerId: 'all');
      expect(all['expense'], '5300.00');
      expect(all['transactionCount'], 2);
      expect(
        (await summary(ledgerId: trip['id'] as String))['expense'],
        '5300.00',
      );

      final dailySearch = await db.call('transactions.search', {
        'ledgerId': 'ledger_daily',
      });
      expect(dailySearch['totalCount'], 1);
      expect(dailySearch['items'][0]['id'], linkedExpense['id']);
      expect(dailySearch['items'][0]['linkedLedgerIds'], ['ledger_daily']);
      expect(
        (await db.call('transactions.search', {
          'ledgerId': 'all',
        }))['totalCount'],
        2,
      );

      final catDaily = await db.call('reports.categories', {
        'ledgerId': 'ledger_daily',
      });
      expect(catDaily['expense'], '3500.00');
      expect(catDaily['items'][0]['categoryId'], 'cat_travel');
      expect(catDaily['items'][0]['amount'], '3500.00');
      final catTrip = await db.call('reports.categories', {
        'ledgerId': trip['id'],
      });
      expect(catTrip['expense'], '5300.00');
      final catAll = await db.call('reports.categories', {});
      expect(catAll['expense'], '5300.00');
      expect(
        (catAll['items'] as List).fold<int>(
          0,
          (n, e) => n + _cents(e['amount'] as String),
        ),
        530000,
      );

      final trend = await db.call('reports.trend', {
        'period': 'month',
        'ledgerId': 'ledger_daily',
      });
      expect(
        (trend['points'] as List).fold<int>(
          0,
          (n, e) => n + _cents(e['expense'] as String),
        ),
        350000,
      );
      final breakdown = await db.call('reports.breakdown', {
        'period': 'month',
        'ledgerId': 'ledger_daily',
      });
      expect(breakdown['totalCount'], 1);
      expect(breakdown['summary']['expense'], '3500.00');
      final compare = await db.call('reports.compare', {
        'period': 'month',
        'ledgerId': 'ledger_daily',
      });
      expect(compare['current']['expense'], '3500.00');
      expect(
        (await db.call('reports.compare', {
          'period': 'month',
        }))['current']['expense'],
        '5300.00',
      );

      final dashDaily = await db.call('dashboard.get', {
        'asOfDate': '2026-12-19',
        'ledgerId': 'ledger_daily',
      });
      expect(dashDaily['allTime']['expense'], '3500.00');
      expect(dashDaily['month']['expense'], '3500.00');
      final dashAll = await db.call('dashboard.get', {
        'asOfDate': '2026-12-19',
      });
      expect(dashAll['allTime']['expense'], '5300.00');
      final ledgers = _byId((await db.call('ledgers.list'))['items'] as List);
      expect(ledgers['ledger_daily']!['transactionCount'], 1);
      expect(ledgers[trip['id'] as String]!['transactionCount'], 2);

      final walletAfterLink = await walletItems();
      expect(walletAfterLink[bank['id']]!['balance'], m('4700.00'));

      final refundPv = await db.call('refunds.preview', {
        'originalId': linkedExpense['id'],
        'ledgerId': 'ledger_daily',
        'occurredAt': '2026-12-19T12:00:00+08:00',
        'principal': m('500'),
      });
      final refund = await db.call(
        'refunds.commit',
        writeArgs({'previewId': refundPv['previewId']}),
      );
      expect(refund['ledgerId'], trip['id']);
      expect(refund['linkedLedgerIds'], ['ledger_daily']);
      expect(refund['affectedLedgerIds'], [trip['id'], 'ledger_daily']);
      expect(
        (await summary(ledgerId: trip['id'] as String))['expense'],
        '4800.00',
      );
      expect((await summary(ledgerId: 'ledger_daily'))['expense'], '3000.00');
      expect((await summary(ledgerId: 'all'))['expense'], '4800.00');
      expect((await summary(ledgerId: 'all'))['transactionCount'], 3);
      expect((await walletItems())[bank['id']]!['balance'], m('5200.00'));
    },
  );

  test(
    'setLinkedLedgers full/incremental edits, validation, undo and trash filter',
    () async {
      final trip = await write('ledgers.save', {'name': '旅行'});
      final extra = await write('ledgers.save', {'name': '装修'});
      final archived = await write('ledgers.save', {'name': '旧账本'});
      final archivedNow = await write('ledgers.archive', {
        'id': archived['id'],
        'expectedVersion': archived['version'],
        'archived': true,
      });
      final expense = await submit(db, {
        'type': 'expense',
        'ledgerId': trip['id'],
        'fromAccountId': bank['accountId'],
        'categoryId': 'cat_travel',
        'paid': m('300'),
      });
      final walletsBefore = await db.call('wallets.list');

      var v = await write('transactions.setLinkedLedgers', {
        'id': expense['id'],
        'expectedVersion': expense['version'],
        'linkedLedgerIds': ['ledger_daily', trip['id'], 'ledger_daily'],
      });
      expect(v['linkedLedgerIds'], ['ledger_daily']);
      await expectLater(
        write('transactions.setLinkedLedgers', {
          'id': expense['id'],
          'expectedVersion': v['version'],
          'linkedLedgerIds': [archived['id']],
        }),
        error('NOT_EDITABLE'),
      );
      await expectLater(
        write('transactions.setLinkedLedgers', {
          'id': expense['id'],
          'expectedVersion': v['version'],
          'linkedLedgerIds': ['ledger_missing'],
        }),
        error('INVALID_ARGUMENT'),
      );
      expect(archivedNow['archived'], true);

      // Incremental add ignores the primary ledger and duplicates.
      final added = await write('transactions.setLinkedLedgers', {
        'id': expense['id'],
        'expectedVersion': v['version'],
        'addLedgerIds': [extra['id'], trip['id'], extra['id'], 'ledger_daily'],
      });
      expect(
        added['linkedLedgerIds'],
        _sortedIds(['ledger_daily', extra['id']]),
      );
      expect(added['version'], (v['version'] as int) + 1);

      // Removing the primary ledger id is ignored; other removals apply.
      final removed = await write('transactions.setLinkedLedgers', {
        'id': expense['id'],
        'expectedVersion': added['version'],
        'removeLedgerIds': [trip['id'], 'ledger_daily'],
      });
      expect(removed['linkedLedgerIds'], [extra['id']]);

      final fullOp = EasyLedger.operationId();
      final full = await db.call('transactions.setLinkedLedgers', {
        'operationId': fullOp,
        'id': expense['id'],
        'expectedVersion': removed['version'],
        'linkedLedgerIds': ['ledger_daily', extra['id']],
      });
      expect(
        full['linkedLedgerIds'],
        _sortedIds(['ledger_daily', extra['id']]),
      );
      expect(full['undoOperationId'], fullOp);
      expect((await db.call('wallets.list')), walletsBefore);

      final undone = await undo(fullOp);
      expect(undone['linkedLedgerIds'], [extra['id']]);
      expect(undone['version'], (full['version'] as int) + 1);
      expect(undone['ledgerId'], trip['id']);
      await expectLater(undo(fullOp), error('VERSION_CONFLICT'));
      expect((await db.call('wallets.list')), walletsBefore);

      // Trash queries use the same relation table; links survive delete/restore.
      final deleted = await write('transactions.delete', {
        'id': expense['id'],
        'expectedVersion': undone['version'],
      });
      expect(deleted['linkedLedgerIds'], [extra['id']]);
      expect(
        (await db.call('transactions.search', {
          'ledgerId': extra['id'],
        }))['totalCount'],
        0,
      );
      expect(
        (await db.call('trash.list', {'ledgerId': extra['id']}))['totalCount'],
        1,
      );
      expect(
        (await db.call('trash.list', {
          'ledgerId': 'ledger_daily',
        }))['totalCount'],
        0,
      );
      final restored = await write('trash.restore', {
        'id': expense['id'],
        'expectedVersion': deleted['version'],
      });
      expect(restored['linkedLedgerIds'], [extra['id']]);
      expect(
        (await db.call('transactions.search', {
          'ledgerId': extra['id'],
        }))['totalCount'],
        1,
      );
      expect((await db.call('wallets.list')), walletsBefore);
    },
  );

  test(
    'setLinkAll links and unlinks active source transactions atomically, idempotently and undoably',
    () async {
      final trip = await write('ledgers.save', {'name': '旅行'});
      final dailyTx = await submit(db, {
        'type': 'expense',
        'fromAccountId': bank['accountId'],
        'categoryId': 'cat_food',
        'paid': m('20'),
      });
      final a = await submit(db, {
        'type': 'expense',
        'ledgerId': trip['id'],
        'fromAccountId': bank['accountId'],
        'categoryId': 'cat_travel',
        'paid': m('100'),
      });
      final b = await submit(db, {
        'type': 'expense',
        'ledgerId': trip['id'],
        'fromAccountId': bank['accountId'],
        'categoryId': 'cat_travel',
        'paid': m('200'),
      });
      final deleted = await submit(db, {
        'type': 'expense',
        'ledgerId': trip['id'],
        'fromAccountId': bank['accountId'],
        'categoryId': 'cat_travel',
        'paid': m('50'),
      });
      await write('transactions.delete', _ref(deleted));
      final walletsBefore = await db.call('wallets.list');

      final op1 = EasyLedger.operationId();
      final linked = await db.call('ledgers.setLinkAll', {
        'operationId': op1,
        'sourceLedgerId': trip['id'],
        'targetLedgerId': 'ledger_daily',
        'linked': true,
      });
      expect(linked['affectedCount'], 2);
      expect((linked['affectedIds'] as List).toSet(), {a['id'], b['id']});
      expect(linked['undoOperationId'], op1);
      expect(await db.call('wallets.list'), walletsBefore);
      expect(
        (await summary(ledgerId: trip['id'] as String))['expense'],
        '300.00',
      );
      expect((await summary(ledgerId: 'ledger_daily'))['expense'], '320.00');
      expect((await summary(ledgerId: 'all'))['expense'], '320.00');
      final aAfter = await db.call('transactions.detail', {'id': a['id']});
      expect(aAfter['linkedLedgerIds'], ['ledger_daily']);
      final bAfter = await db.call('transactions.detail', {'id': b['id']});
      expect(bAfter['version'], (b['version'] as int) + 1);

      // Same operationId is an idempotent retry.
      expect(
        await db.call('ledgers.setLinkAll', {
          'operationId': op1,
          'sourceLedgerId': trip['id'],
          'targetLedgerId': 'ledger_daily',
          'linked': true,
        }),
        linked,
      );
      final aStill = await db.call('transactions.detail', {'id': a['id']});
      expect(aStill['version'], aAfter['version']);
      final noOp = await write('ledgers.setLinkAll', {
        'sourceLedgerId': trip['id'],
        'targetLedgerId': 'ledger_daily',
        'linked': true,
      });
      expect(noOp['affectedCount'], 0);
      // The already-deleted source transaction is never touched.
      expect(
        (await db.call('transactions.detail', {
          'id': deleted['id'],
        }))['linkedLedgerIds'],
        isEmpty,
      );
      expect(
        (await db.call('transactions.detail', {
          'id': dailyTx['id'],
        }))['linkedLedgerIds'],
        isEmpty,
      );

      final undoLinked = await undo(op1);
      expect(undoLinked['undone'], true);
      expect(undoLinked['affectedCount'], 2);
      expect((await summary(ledgerId: 'ledger_daily'))['expense'], '20.00');
      expect(
        (await summary(ledgerId: trip['id'] as String))['expense'],
        '300.00',
      );
      expect(
        (await db.call('transactions.detail', {'id': a['id']}))['version'],
        (aAfter['version'] as int) + 1,
      );
      expect(
        (await db.call('transactions.detail', {
          'id': a['id'],
        }))['linkedLedgerIds'],
        isEmpty,
      );

      final link2 = await write('ledgers.setLinkAll', {
        'sourceLedgerId': trip['id'],
        'targetLedgerId': 'ledger_daily',
        'linked': true,
      });
      expect(link2['affectedCount'], 2);
      final op3 = EasyLedger.operationId();
      final unlinked = await db.call('ledgers.setLinkAll', {
        'operationId': op3,
        'sourceLedgerId': trip['id'],
        'targetLedgerId': 'ledger_daily',
        'linked': false,
      });
      expect(unlinked['affectedCount'], 2);
      expect((await summary(ledgerId: 'ledger_daily'))['expense'], '20.00');
      expect(
        (await db.call('transactions.detail', {
          'id': a['id'],
        }))['linkedLedgerIds'],
        isEmpty,
      );
      expect(await db.call('wallets.list'), walletsBefore);
      final undoUnlinked = await undo(op3);
      expect(undoUnlinked['undone'], true);
      expect((await summary(ledgerId: 'ledger_daily'))['expense'], '320.00');
      expect(
        (await db.call('transactions.detail', {
          'id': a['id'],
        }))['linkedLedgerIds'],
        ['ledger_daily'],
      );

      // Linking to an archived ledger is rejected; unlink from an archived target is allowed.
      final arch = await write('ledgers.save', {'name': '旧账本'});
      final linkedArch = await write('transactions.setLinkedLedgers', {
        'id': a['id'],
        'expectedVersion': (await db.call('transactions.detail', {
          'id': a['id'],
        }))['version'],
        'addLedgerIds': [arch['id']],
      });
      expect(
        linkedArch['linkedLedgerIds'],
        _sortedIds(['ledger_daily', arch['id']]),
      );
      await write('ledgers.archive', {
        'id': arch['id'],
        'expectedVersion': arch['version'],
        'archived': true,
      });
      await expectLater(
        write('ledgers.setLinkAll', {
          'sourceLedgerId': trip['id'],
          'targetLedgerId': arch['id'],
          'linked': true,
        }),
        error('NOT_EDITABLE'),
      );
      // Only a is associated to the archived ledger now; removal is allowed.
      final removedFromArch = await write('ledgers.setLinkAll', {
        'sourceLedgerId': trip['id'],
        'targetLedgerId': arch['id'],
        'linked': false,
      });
      expect(removedFromArch['affectedCount'], 1);
      final aLast = await db.call('transactions.detail', {'id': a['id']});
      expect(aLast['linkedLedgerIds'], ['ledger_daily']);
      // Source == target is invalid.
      await expectLater(
        write('ledgers.setLinkAll', {
          'sourceLedgerId': trip['id'],
          'targetLedgerId': trip['id'],
          'linked': true,
        }),
        error('INVALID_ARGUMENT'),
      );
    },
  );

  test(
    'ledgers.remove rejects ledgers used only as non-primary links until unlinked',
    () async {
      final trip = await write('ledgers.save', {'name': '旅行'});
      final extra = await write('ledgers.save', {'name': '临时'});
      final expense = await submit(db, {
        'type': 'expense',
        'fromAccountId': bank['accountId'],
        'categoryId': 'cat_travel',
        'paid': m('66'),
        'ledgerId': trip['id'],
      });
      final linked = await write(
        'transactions.setLinkedLedgers',
        _ref(expense, {
          'addLedgerIds': [extra['id']],
        }),
      );
      expect(linked['linkedLedgerIds'], [extra['id']]);
      await expectLater(
        write('ledgers.remove', {
          'id': extra['id'],
          'expectedVersion': extra['version'],
        }),
        error('DEPENDENT_RECORDS'),
      );
      await expectLater(
        write('ledgers.remove', _ref(trip)),
        error('DEPENDENT_RECORDS'),
      );
      await write('transactions.setLinkedLedgers', {
        'id': expense['id'],
        'expectedVersion': linked['version'],
        'removeLedgerIds': [extra['id']],
      });
      final removed = await write('ledgers.remove', {
        'id': extra['id'],
        'expectedVersion': extra['version'],
      });
      expect(removed['removed'], true);
    },
  );

  test(
    'batch change_category applies to expense/income, skips others, respects skipInapplicable and undo',
    () async {
      final cash = await write('wallets.save', {
        'name': '现金',
        'type': 'cash',
        'opening': m('0'),
        'openingDate': '2025-01-01',
      });
      final bonus = await write('categories.save', {
        'name': '奖金',
        'kind': 'income',
      });
      final exp1 = await submit(db, {
        'type': 'expense',
        'fromAccountId': bank['accountId'],
        'categoryId': 'cat_food',
        'paid': m('30'),
      });
      final exp2 = await submit(db, {
        'type': 'expense',
        'fromAccountId': bank['accountId'],
        'categoryId': 'cat_food',
        'paid': m('20'),
        'occurredAt': '2026-12-18T10:00:00+08:00',
      });
      final income = await submit(db, {
        'type': 'income',
        'toAccountId': bank['accountId'],
        'categoryId': 'cat_salary',
        'received': m('100'),
      });
      final transfer = await submit(db, {
        'type': 'transfer',
        'fromAccountId': bank['accountId'],
        'toAccountId': cash['accountId'],
        'paid': m('40'),
      });
      final refundSource = await submit(db, {
        'type': 'expense',
        'fromAccountId': bank['accountId'],
        'categoryId': 'cat_food',
        'paid': m('9'),
      });
      final refundTx = await submit(db, {
        'type': 'refund',
        'originalId': refundSource['id'],
        'principal': m('5'),
        'occurredAt': '2026-12-19T11:00:00+08:00',
      });
      final adjust = await write('accounts.adjust', {
        'accountId': bank['accountId'],
        'delta': m('-7.00'),
        'occurredAt': '2026-12-19T09:00:00+08:00',
      });
      final ids = [
        for (final t in [exp1, exp2, income, transfer, refundTx, adjust])
          t['id'],
      ];

      final pv = await db.call('transactions.batchPreview', {
        'action': 'change_category',
        'categoryId': 'cat_service',
        'transactionIds': ids,
      });
      expect(pv['totalMatched'], 6);
      expect(pv['affectedCount'], 2);
      expect(pv['skippedCount'], 4);
      expect(pv['canCommit'], true);
      expect(pv.containsKey('previewId'), true);
      expect((pv['affectedIds'] as List).toSet(), {exp1['id'], exp2['id']});
      expect(pv['walletDeltas'], isEmpty);
      final skipped = {
        for (final s in pv['skippedItems'] as List) s['id'] as String: s,
      };
      expect(skipped[income['id']]!['code'], 'CATEGORY_KIND_MISMATCH');
      expect(skipped[transfer['id']]!['code'], 'NOT_APPLICABLE');
      expect(skipped[refundTx['id']]!['code'], 'NOT_APPLICABLE');
      expect(skipped[adjust['id']]!['code'], 'NOT_APPLICABLE');
      expect(skipped[transfer['id']]!['message'], contains('转账'));
      // Preview did not persist any change.
      expect(
        (await db.call('transactions.detail', {
          'id': exp1['id'],
        }))['draft']['categoryId'],
        'cat_food',
      );

      final op = EasyLedger.operationId();
      final committed = await db.call('transactions.batchCommit', {
        'operationId': op,
        'previewId': pv['previewId'],
      });
      expect(committed['batchOperationId'], op);
      expect(committed['undoOperationId'], op);
      expect(committed['action'], 'change_category');
      expect(committed['affectedCount'], 2);
      expect(committed['skippedCount'], 4);
      expect(committed['affectedIds'], [exp1['id'], exp2['id']]);
      expect(committed['walletBalances'], isEmpty);
      final exp1After = await db.call('transactions.detail', {
        'id': exp1['id'],
      });
      expect(exp1After['draft']['categoryId'], 'cat_service');
      expect(exp1After['version'], (exp1['version'] as int) + 1);
      expect(
        (await db.call('transactions.detail', {'id': income['id']}))['version'],
        income['version'],
      );
      final cats = _byCategory(
        (await db.call('reports.categories', {'view': 'cash'}))['items']
            as List,
      );
      expect(cats['cat_service']!['amount'], '50.00');
      expect(cats['cat_food']!['amount'], '4.00'); // 9 - refund 5

      // Same operationId + same request returns the stored receipt only.
      expect(
        await db.call('transactions.batchCommit', {
          'operationId': op,
          'previewId': pv['previewId'],
        }),
        committed,
      );
      expect(
        (await db.call('transactions.detail', {'id': exp1['id']}))['version'],
        exp1After['version'],
      );
      expect(
        await db.call('operations.status', {'operationId': op}),
        committed,
      );
      await expectLater(
        db.call(
          'transactions.batchCommit',
          writeArgs({'previewId': pv['previewId']}),
        ),
        error('PREVIEW_EXPIRED'),
      );

      final undone = await undo(op);
      expect(undone['undone'], true);
      expect(undone['action'], 'change_category');
      expect(undone['affectedCount'], 2);
      final exp1Restored = await db.call('transactions.detail', {
        'id': exp1['id'],
      });
      expect(exp1Restored['draft']['categoryId'], 'cat_food');
      expect(exp1Restored['version'], (exp1After['version'] as int) + 1);
      final catsAfterUndo = _byCategory(
        (await db.call('reports.categories', {'view': 'cash'}))['items']
            as List,
      );
      expect(catsAfterUndo['cat_food']!['amount'], '54.00'); // 30 + 20 + 9 - 5
      expect(catsAfterUndo.containsKey('cat_service'), false);

      // skipInapplicable:false refuses the whole preview when any item skips.
      final strict = await db.call('transactions.batchPreview', {
        'action': 'change_category',
        'categoryId': 'cat_service',
        'transactionIds': ids,
        'skipInapplicable': false,
      });
      expect(strict['canCommit'], false);
      expect(strict.containsKey('previewId'), false);
      expect(strict['affectedCount'], 2);
      expect(strict['skippedCount'], 4);
      final okStrict = await db.call('transactions.batchPreview', {
        'action': 'change_category',
        'categoryId': 'cat_service',
        'transactionIds': [exp1['id'], exp2['id']],
        'skipInapplicable': false,
      });
      expect(okStrict['canCommit'], true);
      expect(okStrict.containsKey('previewId'), true);

      // Filter selection matches transactions.search and can target income only.
      final searchIncome = await db.call('transactions.search', {
        'type': 'income',
      });
      expect(searchIncome['totalCount'], 1);
      expect(searchIncome['items'][0]['id'], income['id']);
      final bonusPv = await db.call('transactions.batchPreview', {
        'action': 'change_category',
        'categoryId': bonus['id'],
        'filter': {'type': 'income'},
      });
      expect(bonusPv['totalMatched'], 1);
      expect(bonusPv['affectedCount'], 1);
      expect(bonusPv['affectedIds'], [income['id']]);
      final bonusOp = EasyLedger.operationId();
      await db.call('transactions.batchCommit', {
        'operationId': bonusOp,
        'previewId': bonusPv['previewId'],
      });
      expect(
        (await db.call('transactions.detail', {
          'id': income['id'],
        }))['draft']['categoryId'],
        bonus['id'],
      );
      await undo(bonusOp);
      expect(
        (await db.call('transactions.detail', {
          'id': income['id'],
        }))['draft']['categoryId'],
        'cat_salary',
      );
    },
  );

  test(
    'batch change_account moves ordinary expense/income, reports walletDeltas and restores on undo',
    () async {
      final bank2 = await write('wallets.save', {
        'name': '银行卡二',
        'type': 'bank',
        'opening': m('200'),
        'openingDate': '2025-01-01',
      });
      final cash = await write('wallets.save', {
        'name': '现金',
        'type': 'cash',
        'opening': m('100'),
        'openingDate': '2025-01-01',
      });
      final merchant = await write('wallets.save', {
        'name': '商家余额',
        'type': 'merchant',
        'openingDate': '2025-01-01',
      });
      final exp1 = await submit(db, {
        'type': 'expense',
        'fromAccountId': bank['accountId'],
        'categoryId': 'cat_food',
        'paid': m('300'),
      });
      final income = await submit(db, {
        'type': 'income',
        'toAccountId': bank['accountId'],
        'categoryId': 'cat_salary',
        'received': m('500'),
      });
      final transfer = await submit(db, {
        'type': 'transfer',
        'fromAccountId': bank['accountId'],
        'toAccountId': cash['accountId'],
        'paid': m('100'),
      });
      final topup = await submit(db, {
        'type': 'merchant_topup',
        'fromAccountId': bank['accountId'],
        'toAccountId': merchant['accountId'],
        'paid': m('20'),
        'fee': {'mode': 'included', 'money': m('1'), 'categoryId': 'cat_fee'},
      });
      final purchase = await submit(db, {
        'type': 'prepaid_purchase',
        'fromAccountId': merchant['accountId'],
        'categoryId': 'cat_service',
        'paid': m('8'),
      });
      final before = await walletItems();
      expect(before[bank['id']]!['balance'], m('10080.00'));
      expect(before[bank2['id']]!['balance'], m('200.00'));
      final summaryBefore = await summary();

      final pv = await db.call('transactions.batchPreview', {
        'action': 'change_account',
        'accountId': bank2['accountId'],
        'transactionIds': [
          exp1['id'],
          income['id'],
          transfer['id'],
          topup['id'],
          purchase['id'],
        ],
      });
      expect(pv['totalMatched'], 5);
      expect(pv['affectedCount'], 2);
      expect(pv['skippedCount'], 3);
      expect(pv['canCommit'], true);
      final skipped = {
        for (final s in pv['skippedItems'] as List) s['id'] as String: s,
      };
      expect(skipped[transfer['id']]!['code'], 'NOT_APPLICABLE');
      expect(skipped[topup['id']]!['code'], 'NOT_APPLICABLE');
      expect(skipped[purchase['id']]!['code'], 'NOT_APPLICABLE');
      final deltas = {
        for (final d in pv['walletDeltas'] as List) d['accountId'] as String: d,
      };
      expect(deltas.keys.toSet(), {bank['accountId'], bank2['accountId']});
      expect(deltas[bank['accountId']]!['walletId'], bank['id']);
      expect(deltas[bank['accountId']]!['walletName'], '银行卡');
      expect(deltas[bank['accountId']]!['delta'], m('-200.00'));
      expect(deltas[bank['accountId']]!['beforeBalance'], m('10080.00'));
      expect(deltas[bank['accountId']]!['afterBalance'], m('9880.00'));
      expect(deltas[bank2['accountId']]!['delta'], m('200.00'));
      expect(deltas[bank2['accountId']]!['beforeBalance'], m('200.00'));
      expect(deltas[bank2['accountId']]!['afterBalance'], m('400.00'));
      expect(await walletItems(), before);

      final op = EasyLedger.operationId();
      final committed = await db.call('transactions.batchCommit', {
        'operationId': op,
        'previewId': pv['previewId'],
      });
      expect(committed['affectedCount'], 2);
      expect(committed['skippedCount'], 3);
      expect(committed['walletBalances'], pv['walletDeltas']);
      final after = await walletItems();
      expect(after[bank['id']]!['balance'], m('9880.00'));
      expect(after[bank2['id']]!['balance'], m('400.00'));
      expect(after[cash['id']]!['balance'], before[cash['id']]!['balance']);
      expect(
        after[merchant['id']]!['balance'],
        before[merchant['id']]!['balance'],
      );
      final expAfter = await db.call('transactions.detail', {'id': exp1['id']});
      expect(expAfter['draft']['fromAccountId'], bank2['accountId']);
      expect(expAfter['accountChanges'], [
        {'accountId': bank2['accountId'], 'delta': m('-300.00')},
      ]);
      final incomeAfter = await db.call('transactions.detail', {
        'id': income['id'],
      });
      expect(incomeAfter['draft']['toAccountId'], bank2['accountId']);
      expect(incomeAfter['accountChanges'], [
        {'accountId': bank2['accountId'], 'delta': m('500.00')},
      ]);
      expect(await summary(), summaryBefore);
      expect(
        (await db.call('transactions.detail', {
          'id': transfer['id'],
        }))['version'],
        transfer['version'],
      );

      final undone = await undo(op);
      expect(undone['undone'], true);
      expect(undone['affectedCount'], 2);
      final restored = await walletItems();
      expect(restored[bank['id']]!['balance'], m('10080.00'));
      expect(restored[bank2['id']]!['balance'], m('200.00'));
      expect(
        (await db.call('transactions.detail', {
          'id': exp1['id'],
        }))['draft']['fromAccountId'],
        bank['accountId'],
      );
      expect(
        (await db.call('transactions.detail', {
          'id': income['id'],
        }))['draft']['toAccountId'],
        bank['accountId'],
      );
      expect(await summary(), summaryBefore);

      // A prepaid target account is never mixed with ordinary cash accounts.
      final prepaidTarget = await db.call('transactions.batchPreview', {
        'action': 'change_account',
        'accountId': merchant['accountId'],
        'transactionIds': [exp1['id']],
      });
      expect(prepaidTarget['affectedCount'], 0);
      expect(prepaidTarget['skippedCount'], 1);
      expect(prepaidTarget['canCommit'], false);
      expect(prepaidTarget.containsKey('previewId'), false);
      expect(prepaidTarget['skippedItems'][0]['code'], 'PREPAID_ACCOUNT');

      // A transaction dated before the target account opening is skipped.
      final late = await write('wallets.save', {
        'name': '新卡',
        'type': 'bank',
        'openingDate': '2026-12-19',
      });
      final oldExpense = await submit(db, {
        'type': 'expense',
        'fromAccountId': bank['accountId'],
        'categoryId': 'cat_food',
        'paid': m('6'),
        'occurredAt': '2026-12-18T10:00:00+08:00',
      });
      final dateSkipped = await db.call('transactions.batchPreview', {
        'action': 'change_account',
        'accountId': late['accountId'],
        'transactionIds': [oldExpense['id']],
      });
      expect(dateSkipped['affectedCount'], 0);
      expect(dateSkipped['skippedItems'][0]['code'], 'INVALID_ARGUMENT');
    },
  );

  test(
    'batch change_ledger promotes an existing target link, removes old primary and undo restores',
    () async {
      final trip = await write('ledgers.save', {'name': '旅行'});
      final decor = await write('ledgers.save', {'name': '装修'});
      expect(decor['archived'], false);
      final a = await submit(db, {
        'type': 'expense',
        'ledgerId': trip['id'],
        'fromAccountId': bank['accountId'],
        'categoryId': 'cat_travel',
        'paid': m('100'),
        'linkedLedgerIds': [decor['id'], 'ledger_daily'],
      });
      expect(a['ledgerId'], trip['id']);
      expect(a['linkedLedgerIds'], _sortedIds([decor['id'], 'ledger_daily']));
      final b = await submit(db, {
        'type': 'expense',
        'fromAccountId': bank['accountId'],
        'categoryId': 'cat_food',
        'paid': m('50'),
      });
      Future<Map<String, String>> expenses() async => {
        for (final (key, extra) in [
          ('trip', {'ledgerId': trip['id']}),
          ('decor', {'ledgerId': decor['id']}),
          ('daily', {'ledgerId': 'ledger_daily'}),
          ('all', {}),
        ])
          key:
              (await summary(ledgerId: extra['ledgerId'] as String?))['expense']
                  as String,
      };
      expect(await expenses(), {
        'trip': '100.00',
        'decor': '100.00',
        'daily': '150.00',
        'all': '150.00',
      });
      final before = await walletItems();

      final pv = await db.call('transactions.batchPreview', {
        'action': 'change_ledger',
        'ledgerId': decor['id'],
        'transactionIds': [a['id'], b['id']],
      });
      expect(pv['affectedCount'], 2);
      expect(pv['skippedCount'], 0);
      expect(pv['walletDeltas'], isEmpty);
      // Preview alone does not move anything.
      expect(await expenses(), {
        'trip': '100.00',
        'decor': '100.00',
        'daily': '150.00',
        'all': '150.00',
      });

      final op = EasyLedger.operationId();
      final committed = await db.call('transactions.batchCommit', {
        'operationId': op,
        'previewId': pv['previewId'],
      });
      expect(committed['affectedCount'], 2);
      expect(committed['walletBalances'], isEmpty);
      final aAfter = await db.call('transactions.detail', {'id': a['id']});
      expect(aAfter['ledgerId'], decor['id']);
      expect(aAfter['linkedLedgerIds'], ['ledger_daily']);
      expect(aAfter['affectedLedgerIds'], [decor['id'], 'ledger_daily']);
      final bAfter = await db.call('transactions.detail', {'id': b['id']});
      expect(bAfter['ledgerId'], decor['id']);
      expect(bAfter['linkedLedgerIds'], isEmpty);
      expect(await expenses(), {
        'trip': '0.00',
        'decor': '150.00',
        'daily': '100.00',
        'all': '150.00',
      });
      expect(await walletItems(), before);

      final undone = await undo(op);
      expect(undone['undone'], true);
      expect(undone['affectedCount'], 2);
      final aRestored = await db.call('transactions.detail', {'id': a['id']});
      expect(aRestored['ledgerId'], trip['id']);
      expect(
        aRestored['linkedLedgerIds'],
        _sortedIds([decor['id'], 'ledger_daily']),
      );
      expect(aRestored['version'], (aAfter['version'] as int) + 1);
      final bRestored = await db.call('transactions.detail', {'id': b['id']});
      expect(bRestored['ledgerId'], 'ledger_daily');
      expect(bRestored['linkedLedgerIds'], isEmpty);
      expect(await expenses(), {
        'trip': '100.00',
        'decor': '100.00',
        'daily': '150.00',
        'all': '150.00',
      });
      expect(await walletItems(), before);

      await expectLater(
        db.call('transactions.batchPreview', {
          'action': 'change_ledger',
          'ledgerId': 'ledger_missing',
          'transactionIds': [a['id']],
        }),
        error('INVALID_ARGUMENT'),
      );
    },
  );

  test(
    'batch link_ledgers and unlink_ledgers skip primary locks, keep wallets untouched and undo',
    () async {
      final trip = await write('ledgers.save', {'name': '旅行'});
      final extra = await write('ledgers.save', {'name': '临时'});
      final a = await submit(db, {
        'type': 'expense',
        'ledgerId': trip['id'],
        'fromAccountId': bank['accountId'],
        'categoryId': 'cat_travel',
        'paid': m('100'),
      });
      final b = await submit(db, {
        'type': 'expense',
        'fromAccountId': bank['accountId'],
        'categoryId': 'cat_food',
        'paid': m('60'),
      });
      final walletsBefore = await db.call('wallets.list');
      final pv = await db.call('transactions.batchPreview', {
        'action': 'link_ledgers',
        'ledgerIds': [trip['id'], extra['id']],
        'transactionIds': [a['id'], b['id']],
      });
      expect(pv['affectedCount'], 2);
      expect(pv['skippedCount'], 0);
      expect(pv['walletDeltas'], isEmpty);
      final op = EasyLedger.operationId();
      await db.call('transactions.batchCommit', {
        'operationId': op,
        'previewId': pv['previewId'],
      });
      final aLinked = await db.call('transactions.detail', {'id': a['id']});
      expect(aLinked['linkedLedgerIds'], [extra['id']]);
      final bLinked = await db.call('transactions.detail', {'id': b['id']});
      expect(bLinked['linkedLedgerIds'], _sortedIds([trip['id'], extra['id']]));
      expect(
        (await summary(ledgerId: trip['id'] as String))['expense'],
        '160.00',
      );
      expect(
        (await summary(ledgerId: extra['id'] as String))['expense'],
        '160.00',
      );
      expect((await summary(ledgerId: 'ledger_daily'))['expense'], '60.00');
      expect((await summary(ledgerId: 'all'))['expense'], '160.00');
      expect(await db.call('wallets.list'), walletsBefore);
      await undo(op);
      expect(
        (await db.call('transactions.detail', {
          'id': a['id'],
        }))['linkedLedgerIds'],
        isEmpty,
      );
      expect(
        (await db.call('transactions.detail', {
          'id': b['id'],
        }))['linkedLedgerIds'],
        isEmpty,
      );

      final linkOp = EasyLedger.operationId();
      final linkPv = await db.call('transactions.batchPreview', {
        'action': 'link_ledgers',
        'ledgerIds': [trip['id'], extra['id']],
        'transactionIds': [a['id'], b['id']],
      });
      await db.call('transactions.batchCommit', {
        'operationId': linkOp,
        'previewId': linkPv['previewId'],
      });
      final unlinkPv = await db.call('transactions.batchPreview', {
        'action': 'unlink_ledgers',
        'ledgerIds': [trip['id']],
        'transactionIds': [a['id'], b['id']],
      });
      expect(unlinkPv['totalMatched'], 2);
      expect(unlinkPv['affectedCount'], 1);
      expect(unlinkPv['skippedCount'], 1);
      expect(unlinkPv['affectedIds'], [b['id']]);
      expect(unlinkPv['skippedItems'][0]['id'], a['id']);
      expect(unlinkPv['skippedItems'][0]['code'], 'PRIMARY_LEDGER_LOCKED');
      expect(unlinkPv['skippedItems'][0]['message'], contains('主账本'));
      final unlinkOp = EasyLedger.operationId();
      await db.call('transactions.batchCommit', {
        'operationId': unlinkOp,
        'previewId': unlinkPv['previewId'],
      });
      final aAfterUnlink = await db.call('transactions.detail', {
        'id': a['id'],
      });
      expect(aAfterUnlink['linkedLedgerIds'], [extra['id']]);
      final bAfterUnlink = await db.call('transactions.detail', {
        'id': b['id'],
      });
      expect(bAfterUnlink['linkedLedgerIds'], [extra['id']]);
      expect(
        (await summary(ledgerId: trip['id'] as String))['expense'],
        '100.00',
      );
      expect(await db.call('wallets.list'), walletsBefore);
      await undo(unlinkOp);
      expect(
        (await db.call('transactions.detail', {
          'id': b['id'],
        }))['linkedLedgerIds'],
        _sortedIds([trip['id'], extra['id']]),
      );

      final onlyPrimary = await db.call('transactions.batchPreview', {
        'action': 'link_ledgers',
        'ledgerIds': [trip['id']],
        'transactionIds': [a['id']],
      });
      expect(onlyPrimary['affectedCount'], 0);
      expect(onlyPrimary['skippedCount'], 1);
      expect(onlyPrimary['skippedItems'][0]['code'], 'PRIMARY_LEDGER_LOCKED');
      expect(onlyPrimary['canCommit'], false);
    },
  );

  test(
    'batch delete skips originals with active refunds, rejects prepaid overdraft and undo restores',
    () async {
      final source = await submit(db, {
        'type': 'expense',
        'fromAccountId': bank['accountId'],
        'categoryId': 'cat_food',
        'paid': m('100'),
      });
      final refund = await submit(db, {
        'type': 'refund',
        'originalId': source['id'],
        'principal': m('20'),
        'occurredAt': '2026-12-19T11:00:00+08:00',
      });
      final b = await submit(db, {
        'type': 'expense',
        'fromAccountId': bank['accountId'],
        'categoryId': 'cat_food',
        'paid': m('50'),
      });
      final before = await walletItems();
      expect(before[bank['id']]!['balance'], m('9870.00'));
      final summaryBefore = await summary();
      expect(summaryBefore['expense'], '130.00');
      expect(summaryBefore['transactionCount'], 3);

      final pv = await db.call('transactions.batchPreview', {
        'action': 'delete',
        'transactionIds': [source['id'], refund['id'], b['id']],
      });
      expect(pv['totalMatched'], 3);
      expect(pv['affectedCount'], 2);
      expect(pv['skippedCount'], 1);
      expect(pv['affectedIds'], [refund['id'], b['id']]);
      expect(pv['skippedItems'][0]['id'], source['id']);
      expect(pv['skippedItems'][0]['code'], 'DEPENDENT_RECORDS');
      expect(pv['skippedItems'][0]['message'], contains('退款'));
      final delta = pv['walletDeltas'][0];
      expect(delta['walletId'], bank['id']);
      expect(delta['delta'], m('30.00'));
      expect(delta['beforeBalance'], m('9870.00'));
      expect(delta['afterBalance'], m('9900.00'));
      // Preview did not delete anything.
      expect((await db.call('transactions.search'))['totalCount'], 3);
      expect((await walletItems())[bank['id']]!['balance'], m('9870.00'));

      final op = EasyLedger.operationId();
      final committed = await db.call('transactions.batchCommit', {
        'operationId': op,
        'previewId': pv['previewId'],
      });
      expect(committed['affectedIds'], [refund['id'], b['id']]);
      expect(committed['walletBalances'], pv['walletDeltas']);
      expect(
        (await db.call('transactions.detail', {'id': source['id']}))['status'],
        'posted',
      );
      expect(
        (await db.call('transactions.detail', {'id': refund['id']}))['status'],
        'deleted',
      );
      expect(
        (await db.call('transactions.detail', {'id': b['id']}))['status'],
        'deleted',
      );
      expect((await db.call('transactions.search'))['totalCount'], 1);
      expect((await db.call('trash.list'))['totalCount'], 2);
      expect((await walletItems())[bank['id']]!['balance'], m('9900.00'));
      final summaryAfter = await summary();
      expect(summaryAfter['expense'], '100.00');
      expect(summaryAfter['transactionCount'], 1);

      final undone = await undo(op);
      expect(undone['undone'], true);
      expect(undone['affectedCount'], 2);
      expect((await db.call('transactions.search'))['totalCount'], 3);
      expect((await db.call('trash.list'))['totalCount'], 0);
      expect((await walletItems())[bank['id']]!['balance'], m('9870.00'));
      expect(await summary(), summaryBefore);
      final bRestored = await db.call('transactions.detail', {'id': b['id']});
      expect(bRestored['status'], 'posted');
      expect(bRestored['version'], (b['version'] as int) + 2);

      // Deleting a topup that would make later prepaid spending negative is skipped.
      final merchant = await write('wallets.save', {
        'name': '商家余额',
        'type': 'merchant',
        'openingDate': '2025-01-01',
      });
      final topup = await submit(db, {
        'type': 'merchant_topup',
        'fromAccountId': bank['accountId'],
        'toAccountId': merchant['accountId'],
        'paid': m('20'),
        'fee': {'mode': 'included', 'money': m('1'), 'categoryId': 'cat_fee'},
      });
      final purchase = await submit(db, {
        'type': 'prepaid_purchase',
        'fromAccountId': merchant['accountId'],
        'categoryId': 'cat_service',
        'paid': m('8'),
      });
      final blocked = await db.call('transactions.batchPreview', {
        'action': 'delete',
        'transactionIds': [topup['id']],
      });
      expect(blocked['affectedCount'], 0);
      expect(blocked['skippedCount'], 1);
      expect(blocked['skippedItems'][0]['code'], 'INSUFFICIENT_PREPAID');
      expect(blocked['canCommit'], false);
      expect(blocked.containsKey('previewId'), false);
      expect(
        (await db.call('transactions.detail', {'id': topup['id']}))['status'],
        'posted',
      );
      expect(
        (await db.call('transactions.detail', {
          'id': purchase['id'],
        }))['status'],
        'posted',
      );
      expect((await walletItems())[merchant['id']]!['balance'], m('11.00'));
    },
  );

  test(
    'batch filter locks the matched set; later target edits conflict and unrelated writes expire',
    () async {
      final trip = await write('ledgers.save', {'name': '旅行'});
      final lunch = await submit(db, {
        'type': 'expense',
        'ledgerId': trip['id'],
        'fromAccountId': bank['accountId'],
        'categoryId': 'cat_food',
        'paid': m('12'),
        'note': '午餐',
      });
      final taxi = await submit(db, {
        'type': 'expense',
        'ledgerId': trip['id'],
        'fromAccountId': bank['accountId'],
        'categoryId': 'cat_travel',
        'paid': m('18'),
        'note': '打车',
      });
      final dailyFood = await submit(db, {
        'type': 'expense',
        'fromAccountId': bank['accountId'],
        'categoryId': 'cat_food',
        'paid': m('8'),
        'note': '午餐日常',
      });
      expect(taxi['id'], isNot(lunch['id']));
      expect(dailyFood['id'], isNot(lunch['id']));
      final filter = {
        'ledgerId': trip['id'],
        'query': '午餐',
        'minAmount': '10.00',
        'sort': 'amount_desc',
      };
      final matching = await db.call('transactions.search', filter);
      expect(matching['totalCount'], 1);
      expect(matching['items'][0]['id'], lunch['id']);
      final pv = await db.call('transactions.batchPreview', {
        'action': 'change_category',
        'categoryId': 'cat_service',
        'filter': filter,
      });
      expect(pv['totalMatched'], 1);
      expect(pv['affectedCount'], 1);
      expect(pv['affectedIds'], [lunch['id']]);
      expect(pv['canCommit'], true);

      // Another unrelated transaction changes the business revision.
      await submit(db, {
        'type': 'expense',
        'fromAccountId': bank['accountId'],
        'categoryId': 'cat_food',
        'paid': m('5'),
      });
      await expectLater(
        db.call(
          'transactions.batchCommit',
          writeArgs({'previewId': pv['previewId']}),
        ),
        error('PREVIEW_EXPIRED'),
      );
      expect(
        (await db.call('transactions.detail', {
          'id': lunch['id'],
        }))['draft']['categoryId'],
        'cat_food',
      );
      expect(
        (await db.call('transactions.detail', {
          'id': taxi['id'],
        }))['draft']['categoryId'],
        'cat_travel',
      );
      expect(
        (await db.call('transactions.detail', {
          'id': dailyFood['id'],
        }))['draft']['categoryId'],
        'cat_food',
      );

      final pv2 = await db.call('transactions.batchPreview', {
        'action': 'change_category',
        'categoryId': 'cat_service',
        'transactionIds': [lunch['id']],
      });
      final current = await db.call('transactions.detail', {'id': lunch['id']});
      await write(
        'transactions.setLinkedLedgers',
        _ref(current, {
          'addLedgerIds': ['ledger_daily'],
        }),
      );
      await expectLater(
        db.call(
          'transactions.batchCommit',
          writeArgs({'previewId': pv2['previewId']}),
        ),
        error('VERSION_CONFLICT'),
      );
      final lunchAfter = await db.call('transactions.detail', {
        'id': lunch['id'],
      });
      expect(lunchAfter['draft']['categoryId'], 'cat_food');
      expect(lunchAfter['linkedLedgerIds'], ['ledger_daily']);

      final none = await db.call('transactions.batchPreview', {
        'action': 'delete',
        'filter': {'query': '不存在的关键词'},
      });
      expect(none['totalMatched'], 0);
      expect(none['affectedCount'], 0);
      expect(none['skippedCount'], 0);
      expect(none['canCommit'], false);
      expect(none.containsKey('previewId'), false);

      final missing = await db.call('transactions.batchPreview', {
        'action': 'delete',
        'transactionIds': ['tx_missing'],
      });
      expect(missing['totalMatched'], 1);
      expect(missing['affectedCount'], 0);
      expect(missing['skippedItems'][0]['code'], 'NOT_FOUND');
      expect(missing['canCommit'], false);

      await expectLater(
        db.call('transactions.batchPreview', {
          'action': 'change_category',
          'categoryId': 'cat_service',
          'transactionIds': [lunch['id']],
          'filter': {'type': 'expense'},
        }),
        error('INVALID_ARGUMENT'),
      );
      await expectLater(
        db.call('transactions.batchPreview', {
          'action': 'batch_unknown',
          'transactionIds': [lunch['id']],
        }),
        error('INVALID_ARGUMENT'),
      );
    },
  );

  test(
    'transactions.commit accepts matching linkedLedgerIds and rejects mismatch with preview',
    () async {
      final trip = await write('ledgers.save', {'name': '旅行'});
      final pv = await db.call('transactions.preview', {
        'type': 'expense',
        'occurredAt': '2026-12-19T10:00:00+08:00',
        'fromAccountId': bank['accountId'],
        'categoryId': 'cat_food',
        'paid': m('23'),
        'linkedLedgerIds': ['ledger_daily', trip['id'], trip['id']],
      });
      // The primary ledger (ledger_daily) is filtered from linkedLedgerIds.
      expect(pv['linkedLedgerIds'], [trip['id']]);
      expect(pv['draft'].containsKey('linkedLedgerIds'), false);
      final op = EasyLedger.operationId();
      await expectLater(
        db.call('transactions.commit', {
          'operationId': op,
          'previewId': pv['previewId'],
          'linkedLedgerIds': <String>[],
        }),
        error('INVALID_ARGUMENT'),
      );
      final saved = await db.call('transactions.commit', {
        'operationId': op,
        'previewId': pv['previewId'],
        'linkedLedgerIds': [trip['id']],
      });
      expect(saved['ledgerId'], 'ledger_daily');
      expect(saved['linkedLedgerIds'], [trip['id']]);
      expect(saved['affectedLedgerIds'], ['ledger_daily', trip['id']]);
      expect(
        (await summary(ledgerId: trip['id'] as String))['expense'],
        '23.00',
      );
      expect((await summary(ledgerId: 'ledger_daily'))['expense'], '23.00');
    },
  );

  test(
    'batch undo refuses partial rollback when any affected transaction changed afterwards',
    () async {
      final trip = await write('ledgers.save', {'name': '旅行'});
      final a = await submit(db, {
        'type': 'expense',
        'fromAccountId': bank['accountId'],
        'categoryId': 'cat_food',
        'paid': m('30'),
      });
      final b = await submit(db, {
        'type': 'expense',
        'fromAccountId': bank['accountId'],
        'categoryId': 'cat_food',
        'paid': m('40'),
      });
      final pv = await db.call('transactions.batchPreview', {
        'action': 'change_category',
        'categoryId': 'cat_service',
        'transactionIds': [a['id'], b['id']],
      });
      final op = EasyLedger.operationId();
      await db.call('transactions.batchCommit', {
        'operationId': op,
        'previewId': pv['previewId'],
      });
      final aAfter = await db.call('transactions.detail', {'id': a['id']});
      final bAfter = await db.call('transactions.detail', {'id': b['id']});
      expect(aAfter['draft']['categoryId'], 'cat_service');
      expect(bAfter['draft']['categoryId'], 'cat_service');
      // Modify only b after the batch commit.
      final bChanged = await write(
        'transactions.setLinkedLedgers',
        _ref(bAfter, {
          'addLedgerIds': [trip['id']],
        }),
      );
      expect(bChanged['version'], (bAfter['version'] as int) + 1);
      await expectLater(undo(op), error('VERSION_CONFLICT'));
      // No partial rollback: both affected transactions stay as committed.
      final aNow = await db.call('transactions.detail', {'id': a['id']});
      final bNow = await db.call('transactions.detail', {'id': b['id']});
      expect(aNow['version'], aAfter['version']);
      expect(aNow['draft']['categoryId'], 'cat_service');
      expect(aNow['linkedLedgerIds'], isEmpty);
      expect(bNow['version'], bChanged['version']);
      expect(bNow['draft']['categoryId'], 'cat_service');
      expect(bNow['linkedLedgerIds'], [trip['id']]);
      final cats = _byCategory(
        (await db.call('reports.categories', {'view': 'cash'}))['items']
            as List,
      );
      expect(cats['cat_service']!['amount'], '70.00');
    },
  );

  test(
    'v6 full ZIP round-trip keeps links; legacy v5 15-table ZIP imports with primary backfill',
    () async {
      final trip = await write('ledgers.save', {'name': '旅行'});
      final linkedTx = await submit(db, {
        'type': 'expense',
        'ledgerId': trip['id'],
        'fromAccountId': bank['accountId'],
        'categoryId': 'cat_travel',
        'paid': m('123.45'),
        'linkedLedgerIds': ['ledger_daily'],
      });
      final dailyTx = await submit(db, {
        'type': 'expense',
        'fromAccountId': bank['accountId'],
        'categoryId': 'cat_food',
        'paid': m('10'),
      });
      final zipPath = file('v6.zip');
      final exported = await db.call(
        'export.fullZip',
        writeArgs({'path': zipPath}),
      );
      final manifest = exported['manifest'] as Map;
      expect(manifest['dbVersion'], 8);
      expect((manifest['counts'] as Map)['transaction_ledgers'], 3);
      expect(
        (manifest['sha256'] as Map).containsKey('transaction_ledgers.csv'),
        true,
      );
      final decoded = ZipDecoder().decodeBytes(File(zipPath).readAsBytesSync());
      final files = <String, List<int>>{
        for (final f in decoded) f.name: f.content,
      };
      expect(files.containsKey('transaction_ledgers.csv'), true);

      final target = await EasyLedger.mock(seeded: false, today: '2026-12-19');
      addTearDown(target.close);
      final pv = await target.call('import.previewZip', {'path': zipPath});
      expect(pv['canCommit'], true);
      expect(pv['errors'], isEmpty);
      await target.call(
        'import.commitZip',
        writeArgs({'previewId': pv['previewId']}),
      );
      final copied = await target.call('transactions.detail', {
        'id': linkedTx['id'],
      });
      expect(copied['ledgerId'], trip['id']);
      expect(copied['linkedLedgerIds'], ['ledger_daily']);
      expect(copied['affectedLedgerIds'], [trip['id'], 'ledger_daily']);
      final copiedDaily = await target.call('reports.summary', {
        'period': 'month',
        'asOfDate': '2026-12-19',
        'ledgerId': 'ledger_daily',
      });
      expect(copiedDaily['expense'], '133.45');
      final copiedTrip = await target.call('reports.summary', {
        'period': 'month',
        'asOfDate': '2026-12-19',
        'ledgerId': trip['id'],
      });
      expect(copiedTrip['expense'], '123.45');
      expect(
        (await target.call('transactions.detail', {
          'id': dailyTx['id'],
        }))['linkedLedgerIds'],
        isEmpty,
      );

      // Downgrade the exported archive into a genuine v5 15-table layout.
      final manifest5 =
          jsonDecode(utf8.decode(files['manifest.json']!))
              as Map<String, dynamic>;
      manifest5['dbVersion'] = 5;
      (manifest5['counts'] as Map<String, dynamic>).remove(
        'transaction_ledgers',
      );
      (manifest5['sha256'] as Map<String, dynamic>).remove(
        'transaction_ledgers.csv',
      );
      final legacyArchive = Archive();
      for (final e in files.entries) {
        if (e.key == 'manifest.json' || e.key == 'transaction_ledgers.csv') {
          continue;
        }
        legacyArchive.addFile(ArchiveFile.bytes(e.key, e.value));
      }
      legacyArchive.addFile(
        ArchiveFile.bytes('manifest.json', utf8.encode(jsonEncode(manifest5))),
      );
      final legacyPath = file('legacy-v5.zip');
      File(
        legacyPath,
      ).writeAsBytesSync(ZipEncoder().encodeBytes(legacyArchive));

      final legacyTarget = await EasyLedger.mock(
        seeded: false,
        today: '2026-12-19',
      );
      addTearDown(legacyTarget.close);
      final lp = await legacyTarget.call('import.previewZip', {
        'path': legacyPath,
      });
      expect(lp['errors'], isEmpty);
      expect(lp['canCommit'], true);
      await legacyTarget.call(
        'import.commitZip',
        writeArgs({'previewId': lp['previewId']}),
      );
      final backfilled = await legacyTarget.call('transactions.detail', {
        'id': linkedTx['id'],
      });
      expect(backfilled['ledgerId'], trip['id']);
      expect(backfilled['linkedLedgerIds'], isEmpty);
      expect(
        (await legacyTarget.call('transactions.detail', {
          'id': dailyTx['id'],
        }))['ledgerId'],
        'ledger_daily',
      );
      final legacyDaily = await legacyTarget.call('reports.summary', {
        'period': 'month',
        'asOfDate': '2026-12-19',
        'ledgerId': 'ledger_daily',
      });
      expect(legacyDaily['expense'], '10.00');
      final legacyAll = await legacyTarget.call('reports.summary', {
        'period': 'month',
        'asOfDate': '2026-12-19',
      });
      expect(legacyAll['expense'], '133.45');
      expect(legacyAll['transactionCount'], 2);
    },
  );

  test(
    'v6 ELB backup inspection, copy restore and overwrite restore preserve links',
    () async {
      final trip = await write('ledgers.save', {'name': '旅行'});
      final linkedTx = await submit(db, {
        'type': 'expense',
        'ledgerId': trip['id'],
        'fromAccountId': bank['accountId'],
        'categoryId': 'cat_travel',
        'paid': m('123.45'),
        'linkedLedgerIds': ['ledger_daily'],
      });
      final backupPath = file('v6.elb');
      final created = await write('backup.createLocal', {'path': backupPath});
      expect(created['manifest']['dbVersion'], 8);
      expect(created['manifest']['appVersion'], '0.4.0-dev.1');
      expect(created['manifest']['counts']['transaction_ledgers'], 2);
      final pv = await db.call('backup.inspect', {'path': backupPath});
      expect(pv['backup']['counts']['transaction_ledgers'], 2);
      final copyPath = file('v6-copy.sqlite');
      final copied = await write('backup.restoreLocal', {
        'path': backupPath,
        'previewId': pv['previewId'],
        'copyPath': copyPath,
      });
      expect(copied['restored'], true);
      final copy = await EasyLedger.open(path: copyPath);
      final detail = await copy.call('transactions.detail', {
        'id': linkedTx['id'],
      });
      expect(detail['ledgerId'], trip['id']);
      expect(detail['linkedLedgerIds'], ['ledger_daily']);
      final dailyCopy = await copy.call('reports.summary', {
        'period': 'month',
        'asOfDate': '2026-12-19',
        'ledgerId': 'ledger_daily',
      });
      expect(dailyCopy['expense'], '123.45');
      await copy.close();

      // Change the live ledger, then restore the old backup over it.
      await submit(db, {
        'type': 'expense',
        'fromAccountId': bank['accountId'],
        'categoryId': 'cat_food',
        'paid': m('10'),
      });
      final pv2 = await db.call('backup.inspect', {'path': backupPath});
      expect(pv2['current']['counts']['transactions'], 2);
      expect(pv2['backup']['counts']['transactions'], 1);
      final restored = await write('backup.restoreLocal', {
        'path': backupPath,
        'previewId': pv2['previewId'],
        'overwrite': true,
        'directory': dir.path,
      });
      expect(restored['restored'], true);
      expect(File(restored['emergencyPath'] as String).existsSync(), true);
      expect((await db.call('transactions.search'))['totalCount'], 1);
      final live = await db.call('transactions.detail', {'id': linkedTx['id']});
      expect(live['ledgerId'], trip['id']);
      expect(live['linkedLedgerIds'], ['ledger_daily']);
      final dailyLive = await db.call('reports.summary', {
        'period': 'month',
        'asOfDate': '2026-12-19',
        'ledgerId': 'ledger_daily',
      });
      expect(dailyLive['expense'], '123.45');
    },
  );

  test(
    'legacy v5 ELB 15-table backup inspects, restores copy and overwrites with primary links backfilled',
    () async {
      final sourcePath = file('legacy-src.sqlite');
      final source = await EasyLedger.open(path: sourcePath);
      final w = await source.call(
        'wallets.save',
        writeArgs({
          'name': '旧银行卡',
          'type': 'bank',
          'opening': m('1000'),
          'openingDate': '2025-01-01',
        }),
      );
      final trip = await source.call(
        'ledgers.save',
        writeArgs({'name': '旧旅行'}),
      );
      final txA = await submit(source, {
        'type': 'expense',
        'ledgerId': trip['id'],
        'fromAccountId': w['accountId'],
        'categoryId': 'cat_travel',
        'paid': m('100'),
        'occurredAt': '2025-02-01T10:00:00+08:00',
      });
      final txB = await submit(source, {
        'type': 'expense',
        'fromAccountId': w['accountId'],
        'categoryId': 'cat_food',
        'paid': m('50'),
        'occurredAt': '2025-02-01T11:00:00+08:00',
      });
      await source.close();
      final raw = sqlite3.open(sourcePath);
      raw.execute('DROP TABLE transaction_ledgers; PRAGMA user_version=5;');
      final snapPath = file('legacy-snapshot-v5.sqlite');
      raw.execute('VACUUM INTO ?', [snapPath]);
      raw.close();
      final snap = sqlite3.open(snapPath, mode: OpenMode.readOnly);
      expect(snap.userVersion, 5);
      expect(
        snap.select(
          "SELECT name FROM sqlite_master WHERE name='transaction_ledgers'",
        ),
        isEmpty,
      );
      const oldTables = [
        'currencies',
        'rates',
        'ledgers',
        'wallets',
        'accounts',
        'categories',
        'templates',
        'transactions',
        'wallet_entries',
        'report_items',
        'pending',
        'schedules',
        'subscriptions',
        'schedule_occurrences',
        'csv_imports',
      ];
      final counts = <String, int>{
        for (final t in oldTables)
          t: snap.select('SELECT COUNT(*) AS n FROM $t').single['n'] as int,
        'operations':
            snap.select('SELECT COUNT(*) AS n FROM operations').single['n']
                as int,
      };
      String fmt(int n) =>
          '${n < 0 ? '-' : ''}${n.abs() ~/ 100}.${(n.abs() % 100).toString().padLeft(2, '0')}';
      final balances = <String, String>{
        for (final r in snap.select(
          '''SELECT a.id AS account, a.opening + COALESCE((SELECT SUM(e.delta) FROM wallet_entries e
          JOIN transactions t ON t.id=e.tx WHERE e.account=a.id AND t.deleted=0),0) AS balance
          FROM accounts a JOIN wallets w ON w.id=a.wallet''',
        ))
          r['account'] as String: fmt(r['balance'] as int),
      };
      snap.close();
      final sqlBytes = File(snapPath).readAsBytesSync();
      final manifest = {
        'format': 'easy-ledger-snapshot',
        'version': 1,
        'dbVersion': 5,
        'appVersion': '0.3.0-dev.1',
        'exportedAt': '2026-12-19T04:00:00.000Z',
        'encrypted': false,
        'sha256': sha256.convert(sqlBytes).toString(),
        'counts': counts,
        'balances': balances,
      };
      final inner = Archive()
        ..addFile(
          ArchiveFile.bytes('manifest.json', utf8.encode(jsonEncode(manifest))),
        )
        ..addFile(ArchiveFile.bytes('ledger.sqlite', sqlBytes));
      final zipBytes = ZipEncoder().encodeBytes(inner);
      final payloadBuilder = BytesBuilder()
        ..addByte(0)
        ..add(zipBytes);
      final payload = payloadBuilder.takeBytes();
      final envelope = BytesBuilder()
        ..add(ascii.encode('ELB1'))
        ..add(sha256.convert(payload).bytes)
        ..add(payload);
      final elbPath = file('legacy-v5.elb');
      File(elbPath).writeAsBytesSync(envelope.takeBytes());

      final inspected = await db.call('backup.inspect', {'path': elbPath});
      expect(inspected['manifest']['dbVersion'], 5);
      expect(inspected['manifest']['version'], 1);
      expect(inspected['backup']['counts']['transaction_ledgers'], 2);
      expect(
        (inspected['current']['counts'] as Map).containsKey(
          'transaction_ledgers',
        ),
        true,
      );
      final copyPath = file('legacy-restored-copy.sqlite');
      final copyResult = await write('backup.restoreLocal', {
        'path': elbPath,
        'previewId': inspected['previewId'],
        'copyPath': copyPath,
      });
      expect(copyResult['restored'], true);
      expect(copyResult['counts']['transaction_ledgers'], 2);
      final copy = await EasyLedger.open(path: copyPath);
      final aCopy = await copy.call('transactions.detail', {'id': txA['id']});
      expect(aCopy['ledgerId'], trip['id']);
      expect(aCopy['linkedLedgerIds'], isEmpty);
      final bCopy = await copy.call('transactions.detail', {'id': txB['id']});
      expect(bCopy['ledgerId'], 'ledger_daily');
      final allCopy = await copy.call('reports.summary', {
        'period': 'custom',
        'startDate': '2025-02-01',
        'endDateExclusive': '2025-02-02',
      });
      expect(allCopy['expense'], '150.00');
      final tripCopy = await copy.call('reports.summary', {
        'period': 'custom',
        'startDate': '2025-02-01',
        'endDateExclusive': '2025-02-02',
        'ledgerId': trip['id'],
      });
      expect(tripCopy['expense'], '100.00');
      await copy.close();
      final rawCopy = sqlite3.open(copyPath, mode: OpenMode.readOnly);
      expect(rawCopy.userVersion, 8);
      final links = rawCopy.select(
        'SELECT tx,ledger,is_primary FROM transaction_ledgers ORDER BY tx',
      );
      expect(links, hasLength(2));
      expect(links.every((r) => r['is_primary'] == 1), true);
      rawCopy.close();

      final overwritten = await write('backup.restoreLocal', {
        'path': elbPath,
        'previewId': inspected['previewId'],
        'overwrite': true,
        'directory': dir.path,
      });
      expect(overwritten['restored'], true);
      expect(File(overwritten['emergencyPath'] as String).existsSync(), true);
      expect((await db.call('transactions.search'))['totalCount'], 2);
      final aLive = await db.call('transactions.detail', {'id': txA['id']});
      expect(aLive['ledgerId'], trip['id']);
      expect(aLive['linkedLedgerIds'], isEmpty);
      expect(
        (await db.call('transactions.detail', {'id': txB['id']}))['ledgerId'],
        'ledger_daily',
      );
    },
  );

  test(
    'batch change_category/change_account/change_ledger guard active refunds and refund rows',
    () async {
      final bank2 = await write('wallets.save', {
        'name': '招行副卡',
        'type': 'bank',
        'opening': m('500'),
        'openingDate': '2025-01-01',
      });
      final trip = await write('ledgers.save', {'name': '旅行账本'});
      final plainExp = await submit(db, {
        'type': 'expense',
        'fromAccountId': bank['accountId'],
        'categoryId': 'cat_food',
        'paid': m('40'),
        'occurredAt': '2025-02-01T10:00:00+08:00',
        'note': '普通午餐',
      });
      final refundedExp = await submit(db, {
        'type': 'expense',
        'fromAccountId': bank['accountId'],
        'categoryId': 'cat_food',
        'paid': m('100'),
        'occurredAt': '2025-02-01T11:00:00+08:00',
        'note': '已退部分原单',
      });
      final refundPv = await db.call('refunds.preview', {
        'originalId': refundedExp['id'],
        'occurredAt': '2025-02-01T12:00:00+08:00',
        'principal': m('30'),
      });
      final refundTx = await write('refunds.commit', {
        'previewId': refundPv['previewId'],
      });

      final ids = [plainExp['id'], refundedExp['id'], refundTx['id']];

      final catPv = await db.call('transactions.batchPreview', {
        'action': 'change_category',
        'categoryId': 'cat_service',
        'transactionIds': ids,
      });
      expect(catPv['affectedIds'], [plainExp['id']]);
      final catSkip = {
        for (final s in catPv['skippedItems'] as List) s['id']: s['code'],
      };
      expect(catSkip[refundedExp['id']], 'DEPENDENT_RECORDS');
      expect(catSkip[refundTx['id']], 'NOT_APPLICABLE');

      final acctPv = await db.call('transactions.batchPreview', {
        'action': 'change_account',
        'accountId': bank2['accountId'],
        'transactionIds': ids,
      });
      expect(acctPv['affectedIds'], [plainExp['id']]);
      final acctSkip = {
        for (final s in acctPv['skippedItems'] as List) s['id']: s['code'],
      };
      expect(acctSkip[refundedExp['id']], 'DEPENDENT_RECORDS');
      expect(acctSkip[refundTx['id']], 'NOT_APPLICABLE');

      final ledgerPv = await db.call('transactions.batchPreview', {
        'action': 'change_ledger',
        'ledgerId': trip['id'],
        'transactionIds': ids,
      });
      expect(ledgerPv['affectedIds'], [plainExp['id']]);
      final ledgerSkip = {
        for (final s in ledgerPv['skippedItems'] as List) s['id']: s['code'],
      };
      expect(ledgerSkip[refundedExp['id']], 'DEPENDENT_RECORDS');
      expect(ledgerSkip[refundTx['id']], 'NOT_APPLICABLE');
    },
  );
}
