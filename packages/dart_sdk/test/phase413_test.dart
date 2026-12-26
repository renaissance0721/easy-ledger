import 'dart:io';

import 'package:easy_ledger/easy_ledger.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';
import 'ledger_test.dart' show m, writeArgs, error;

void main() {
  late EasyLedger db;
  late Json bank;

  Future<Json> write(String method, Json args) =>
      db.call(method, writeArgs(args));

  Json scheduleDraft(String amount, {String? note}) => {
    'type': 'expense',
    'categoryId': 'cat_service',
    'fromAccountId': bank['accountId'],
    'paid': m(amount),
    'note': ?note,
  };

  Future<Json> saveSchedule(
    String name, {
    String mode = 'auto_post',
    String? note,
    String amount = '10.00',
  }) => write('schedules.save', {
    'name': name,
    'startDate': '2026-12-19',
    'mode': mode,
    'rule': {'frequency': 'monthly', 'interval': 1, 'dayOfMonth': 19},
    'draft': scheduleDraft(amount, note: note),
  });

  setUp(() async {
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
  });

  test(
    'schedule execution fills empty note with plan name and keeps custom notes',
    () async {
      await saveSchedule('摩根标普');
      await saveSchedule('自定义计划', note: '用户备注');
      await saveSchedule('广发纳斯达克', mode: 'pending_confirmation');

      final due = await write('schedules.syncDue', {'asOfDate': '2026-12-19'});
      expect(due['postedCount'], 2);
      final posted = due['posted'] as List;
      final morgan =
          posted.firstWhere((e) => (e as Map)['name'] == '摩根标普') as Map;
      final custom =
          posted.firstWhere((e) => (e as Map)['name'] == '自定义计划') as Map;

      final morganDetail = await db.call('transactions.detail', {
        'id': morgan['transactionId'],
      });
      expect((morganDetail['draft'] as Map)['note'], '摩根标普');
      expect(morganDetail['displayTitle'], '摩根标普');
      expect(morganDetail['scheduleName'], '摩根标普');

      final customDetail = await db.call('transactions.detail', {
        'id': custom['transactionId'],
      });
      expect((customDetail['draft'] as Map)['note'], '用户备注');
      expect(customDetail['displayTitle'], '用户备注');

      final pending = due['pending'] as List;
      final guangfa =
          pending.firstWhere((e) => (e as Map)['name'] == '广发纳斯达克') as Map;
      final executed = await write('schedules.execute', {
        'occurrenceId': guangfa['occurrenceId'],
        'expectedVersion': guangfa['version'],
      });
      final guangfaDetail = await db.call('transactions.detail', {
        'id': executed['transactionId'],
      });
      expect((guangfaDetail['draft'] as Map)['note'], '广发纳斯达克');
      expect(guangfaDetail['displayTitle'], '广发纳斯达克');

      // An explicit per-execution override note wins over the plan name.
      await saveSchedule(
        '覆盖备注计划',
        mode: 'pending_confirmation',
        amount: '12.00',
      );
      final occ =
          (await write('schedules.syncDue', {
                'asOfDate': '2026-12-19',
              }))['pending']
              as List;
      final overrideOcc =
          occ.firstWhere((e) => (e as Map)['name'] == '覆盖备注计划') as Map;
      final overridden = await write('schedules.execute', {
        'occurrenceId': overrideOcc['occurrenceId'],
        'expectedVersion': overrideOcc['version'],
        'note': '本次手工备注',
      });
      final overriddenDetail = await db.call('transactions.detail', {
        'id': overridden['transactionId'],
      });
      expect((overriddenDetail['draft'] as Map)['note'], '本次手工备注');
      expect(overriddenDetail['displayTitle'], '本次手工备注');
    },
  );

  test(
    'historical schedule transaction with empty note falls back to plan name in detail/search',
    () async {
      await saveSchedule('历史计划', amount: '25.00');
      final due = await write('schedules.syncDue', {'asOfDate': '2026-12-19'});
      final txId =
          ((due['posted'] as List).single as Map)['transactionId'] as String;
      final detail = await db.call('transactions.detail', {'id': txId});
      final pv = await db.call('transactions.preview', {
        'id': txId,
        'expectedVersion': detail['version'],
        'type': 'expense',
        'fromAccountId': bank['accountId'],
        'categoryId': 'cat_service',
        'paid': m('25.00'),
        'occurredAt': '2026-12-19T09:00:00+08:00',
        'ledgerId': 'ledger_daily',
      });
      await db.call('transactions.commit', {
        'operationId': EasyLedger.operationId(),
        'previewId': pv['previewId'],
        'expectedVersion': detail['version'],
      });
      final after = await db.call('transactions.detail', {'id': txId});
      expect((after['draft'] as Map)['note'], isNull);
      expect(after['displayTitle'], '历史计划');
      expect(after['scheduleName'], '历史计划');

      final page = await db.call('transactions.search', {});
      final found = (page['items'] as List).cast<Map>().firstWhere(
        (e) => e['id'] == txId,
      );
      expect(found['displayTitle'], '历史计划');
      expect(found['scheduleName'], '历史计划');
    },
  );

  test('schedules.syncDue without changes does not enqueue sync outbox', () async {
    final dir = Directory.systemTemp.createTempSync('el-schedule-sync-');
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    final dbPath = p.join(dir.path, 'ledger.sqlite');
    var fileDb = await EasyLedger.open(path: dbPath, today: '2026-12-19');
    final w = await fileDb.call(
      'wallets.save',
      writeArgs({
        'name': '同步银行卡',
        'type': 'bank',
        'opening': m('500'),
        'openingDate': '2025-01-01',
      }),
    );
    await fileDb.call(
      'schedules.save',
      writeArgs({
        'name': '每日定投',
        'startDate': '2026-12-19',
        'mode': 'auto_post',
        'rule': {'frequency': 'monthly', 'interval': 1, 'dayOfMonth': 19},
        'draft': {
          'type': 'expense',
          'categoryId': 'cat_service',
          'fromAccountId': w['accountId'],
          'paid': m('10.00'),
        },
      }),
    );
    await fileDb.close();

    final raw = sqlite3.open(dbPath);
    raw.execute(
      "INSERT OR REPLACE INTO sync_state(key,value) VALUES('enabled','true'),('paused_after_restore','false')",
    );
    raw.execute('DELETE FROM sync_outbox');
    raw.close();

    fileDb = await EasyLedger.open(path: dbPath, today: '2026-12-19');
    addTearDown(fileDb.close);
    expect((await fileDb.call('sync.status'))['pendingCount'], 0);
    // asOf 2026-12-18 is before the schedule start: nothing due and nothing written.
    final none = await fileDb.call(
      'schedules.syncDue',
      writeArgs({'asOfDate': '2026-12-18'}),
    );
    expect(none['postedCount'], 0);
    expect((await fileDb.call('sync.status'))['pendingCount'], 0);

    // A real due posting still writes the authoritative snapshot to outbox.
    final posted = await fileDb.call(
      'schedules.syncDue',
      writeArgs({'asOfDate': '2026-12-19'}),
    );
    expect(posted['postedCount'], 1);
    expect((await fileDb.call('sync.status'))['pendingCount'], 1);
  });

  test(
    'deleting, batch deleting or purging schedule transactions never re-posts occurrences',
    () async {
      await saveSchedule('计划一', amount: '10.00');
      final first = await write('schedules.syncDue', {
        'asOfDate': '2026-12-19',
      });
      expect(first['postedCount'], 1);
      final tx1 =
          ((first['posted'] as List).single as Map)['transactionId'] as String;

      final deleted = await write('transactions.delete', {
        'id': tx1,
        'expectedVersion': 1,
      });
      expect(
        (await write('schedules.syncDue', {
          'asOfDate': '2026-12-19',
        }))['postedCount'],
        0,
      );
      expect((await db.call('transactions.search', {}))['totalCount'], 0);
      expect((await db.call('trash.list', {}))['totalCount'], 1);
      final openAfterDelete = await db.call('schedules.occurrences', {
        'openOnly': true,
        'startDate': '2026-12-19',
        'endDateExclusive': '2026-12-20',
      });
      expect(openAfterDelete['items'], isEmpty);

      // Purging the deleted schedule transaction keeps the occurrence closed.
      await write('transactions.purge', {
        'id': tx1,
        'expectedVersion': deleted['version'],
      });
      expect(
        (await write('schedules.syncDue', {
          'asOfDate': '2026-12-19',
        }))['postedCount'],
        0,
      );
      expect((await db.call('trash.list', {}))['totalCount'], 0);
      final allOcc = await db.call('schedules.occurrences', {
        'startDate': '2026-12-19',
        'endDateExclusive': '2026-12-20',
      });
      expect((allOcc['items'] as List).single['status'], 'posted');

      // Batch delete of a schedule transaction also leaves the occurrence closed.
      await saveSchedule('计划二', amount: '20.00');
      final second = await write('schedules.syncDue', {
        'asOfDate': '2026-12-19',
      });
      expect(second['postedCount'], 1);
      final tx2 =
          ((second['posted'] as List).single as Map)['transactionId'] as String;
      final pv = await db.call('transactions.batchPreview', {
        'action': 'delete',
        'transactionIds': [tx2],
      });
      await db.call(
        'transactions.batchCommit',
        writeArgs({'previewId': pv['previewId']}),
      );
      expect(
        (await write('schedules.syncDue', {
          'asOfDate': '2026-12-19',
        }))['postedCount'],
        0,
      );
      expect((await db.call('transactions.search', {}))['totalCount'], 0);
      expect((await db.call('trash.list', {}))['totalCount'], 1);
      await expectLater(
        db.call('transactions.detail', {'id': tx1}),
        error('NOT_FOUND'),
      );
    },
  );
}
