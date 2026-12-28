import 'dart:io';

import 'package:easy_ledger/easy_ledger.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

void main() {
  test('trash.empty, transactions.purge & wallets.purge support full undo back to trash', () async {
    final db = await EasyLedger.mock(seeded: false, today: '2026-12-19');
    addTearDown(db.close);

    final w1 = await db.call('wallets.save', {
      'operationId': EasyLedger.operationId(),
      'name': '常用卡',
      'type': 'bank',
      'opening': {'currency': 'CNY', 'amount': '500.00'},
      'openingDate': '2026-12-01',
    });
    final w2 = await db.call('wallets.save', {
      'operationId': EasyLedger.operationId(),
      'name': '待清理空钱包',
      'type': 'cash',
      'opening': {'currency': 'CNY', 'amount': '0.00'},
      'openingDate': '2026-12-01',
    });
    final pv = await db.call('transactions.preview', {
      'type': 'expense',
      'fromAccountId': w1['accountId'],
      'categoryId': 'cat_food',
      'paid': {'currency': 'CNY', 'amount': '25.00'},
      'occurredAt': '2026-12-19T10:00:00+08:00',
      'note': '待删测试餐',
    });
    final tx = await db.call('transactions.commit', {
      'operationId': EasyLedger.operationId(),
      'previewId': pv['previewId'],
    });
    final delTx = await db.call('transactions.delete', {
      'operationId': EasyLedger.operationId(),
      'id': tx['id'],
      'expectedVersion': tx['version'],
    });
    await db.call('wallets.delete', {
      'operationId': EasyLedger.operationId(),
      'id': w2['id'],
      'expectedVersion': w2['version'],
    });

    // 1. Empty trash -> undo restores both transaction and wallet to trash!
    final emptied = await db.call('trash.empty', {
      'operationId': EasyLedger.operationId(),
    });
    expect(emptied['purgedTransactions'], 1);
    expect(emptied['purgedWallets'], 1);
    expect(emptied['undoOperationId'], isNotNull);
    expect((await db.call('trash.list'))['totalCount'], 0);
    expect((await db.call('wallets.trash'))['items'], isEmpty);

    final undone = await db.call('operations.undo', {
      'operationId': EasyLedger.operationId(),
      'undoOperationId': emptied['undoOperationId'],
    });
    expect(undone['undone'], true);
    expect((await db.call('trash.list'))['totalCount'], 1);
    expect((await db.call('wallets.trash'))['items'], hasLength(1));

    // 2. Single purgeTransaction -> undo restores it!
    final purgedTx = await db.call('transactions.purge', {
      'operationId': EasyLedger.operationId(),
      'id': delTx['id'],
      'expectedVersion': (delTx['version'] as int) + 1,
    });
    expect(purgedTx['undoOperationId'], isNotNull);
    expect((await db.call('trash.list'))['totalCount'], 0);
    await db.call('operations.undo', {
      'operationId': EasyLedger.operationId(),
      'undoOperationId': purgedTx['undoOperationId'],
    });
    expect((await db.call('trash.list'))['totalCount'], 1);

    // 3. Single purgeWallet -> undo restores it!
    final trashedWallets = (await db.call('wallets.trash'))['items'] as List;
    final wTrash = trashedWallets.single as Map;
    final purgedW = await db.call('wallets.purge', {
      'operationId': EasyLedger.operationId(),
      'id': wTrash['id'],
      'expectedVersion': wTrash['version'],
    });
    expect(purgedW['undoOperationId'], isNotNull);
    expect((await db.call('wallets.trash'))['items'], isEmpty);
    await db.call('operations.undo', {
      'operationId': EasyLedger.operationId(),
      'undoOperationId': purgedW['undoOperationId'],
    });
    expect((await db.call('wallets.trash'))['items'], hasLength(1));
  });

  test('pending.settle & schedules.execute/skip/match support operations.undo', () async {
    final db = await EasyLedger.mock(seeded: false, today: '2026-12-19');
    addTearDown(db.close);

    final bank = await db.call('wallets.save', {
      'operationId': EasyLedger.operationId(),
      'name': '招行卡',
      'type': 'bank',
      'opening': {'currency': 'CNY', 'amount': '1000.00'},
      'openingDate': '2026-12-01',
    });

    // 1. pending.settle -> undo reverts to pending & restores balance
    final order = await db.call('pending.create', {
      'operationId': EasyLedger.operationId(),
      'fromAccountId': bank['accountId'],
      'categoryId': 'cat_food',
      'orderedAt': '2026-12-19T09:00:00+08:00',
      'originalMoney': {'currency': 'CNY', 'amount': '50.00'},
      'note': '外卖预付',
    });
    final settlePv = await db.call('pending.previewSettlement', {
      'id': order['id'],
      'expectedVersion': order['version'],
      'settledAt': '2026-12-19T12:00:00+08:00',
      'paid': {'currency': 'CNY', 'amount': '48.00'},
    });
    final settled = await db.call('pending.settle', {
      'operationId': EasyLedger.operationId(),
      'id': order['id'],
      'expectedVersion': order['version'],
      'previewId': settlePv['previewId'],
    });
    expect(settled['undoOperationId'], isNotNull);
    expect((await db.call('wallets.list'))['balance']['amount'], '952.00');

    await db.call('operations.undo', {
      'operationId': EasyLedger.operationId(),
      'undoOperationId': settled['undoOperationId'],
    });
    expect((await db.call('wallets.list'))['balance']['amount'], '1000.00');
    expect((await db.call('pending.detail', {'id': order['id']}))['status'], 'pending');

    // 2. schedules.execute & skip -> undo restores open occurrence & removes created tx
    final sch = await db.call('schedules.save', {
      'operationId': EasyLedger.operationId(),
      'name': '每日咖啡',
      'startDate': '2026-12-19',
      'mode': 'pending_confirmation',
      'rule': {'frequency': 'daily', 'interval': 1},
      'draft': {
        'type': 'expense',
        'fromAccountId': bank['accountId'],
        'categoryId': 'cat_food',
        'paid': {'currency': 'CNY', 'amount': '20.00'},
        'ledgerId': 'ledger_daily',
      },
    });
    final occs = ((await db.call('schedules.occurrences', {
      'scheduleId': sch['id'],
      'startDate': '2026-12-19',
      'endDateExclusive': '2026-12-20',
    }))['items'] as List);
    final occ = occs.single as Map<String, dynamic>;

    final executed = await db.call('schedules.execute', {
      'operationId': EasyLedger.operationId(),
      'occurrenceId': occ['occurrenceId'],
      'expectedVersion': occ['version'],
    });
    expect(executed['undoOperationId'], isNotNull);
    expect((await db.call('wallets.list'))['balance']['amount'], '980.00');

    await db.call('operations.undo', {
      'operationId': EasyLedger.operationId(),
      'undoOperationId': executed['undoOperationId'],
    });
    expect((await db.call('wallets.list'))['balance']['amount'], '1000.00');

    // Now skip it and undo skip
    final occAfterUndo = ((await db.call('schedules.occurrences', {
      'scheduleId': sch['id'],
      'startDate': '2026-12-19',
      'endDateExclusive': '2026-12-20',
    }))['items'] as List).single as Map<String, dynamic>;
    final skipped = await db.call('schedules.skip', {
      'operationId': EasyLedger.operationId(),
      'occurrenceId': occAfterUndo['occurrenceId'],
      'expectedVersion': occAfterUndo['version'],
    });
    expect(skipped['status'], 'skipped');
    expect(skipped['undoOperationId'], isNotNull);

    await db.call('operations.undo', {
      'operationId': EasyLedger.operationId(),
      'undoOperationId': skipped['undoOperationId'],
    });
    final occRestored = ((await db.call('schedules.occurrences', {
      'scheduleId': sch['id'],
      'startDate': '2026-12-19',
      'endDateExclusive': '2026-12-20',
    }))['items'] as List).single as Map<String, dynamic>;
    expect(occRestored['status'], isNot('skipped'));
  });

  test('DB v6 file upgrades cleanly to DB v7 with before-v7 backup', () async {
    final dir = Directory.systemTemp.createTempSync('el-v7-upgrade-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final dbPath = p.join(dir.path, 'test.sqlite');

    // Open fresh v7, downgrade schema marker to v6 without sync tables to simulate real v6 file
    final initDb = await EasyLedger.open(path: dbPath, today: '2026-12-19');
    await initDb.close();
    final raw = sqlite3.open(dbPath);
    raw.execute('DROP TABLE sync_state');
    raw.execute('DROP TABLE sync_outbox');
    raw.execute('DROP TABLE sync_conflicts');
    raw.execute('PRAGMA user_version=6');
    raw.close();

    final upgraded = await EasyLedger.open(path: dbPath, today: '2026-12-19');
    final status = await upgraded.call('sync.status');
    expect(status['enabled'], false);
    expect(status['state'], 'local_only');
    await upgraded.close();

    final backups = dir
        .listSync()
        .whereType<File>()
        .where((f) => p.basename(f.path).contains('before-v8'))
        .toList();
    expect(backups, hasLength(1));
  });

  test('Unlinked-account expense, income & refund affect reports only, never wallets', () async {
    final db = await EasyLedger.mock(seeded: false, today: '2026-12-19');
    addTearDown(db.close);

    final bank = await db.call('wallets.save', {
      'operationId': EasyLedger.operationId(),
      'name': '招商银行卡',
      'type': 'bank',
      'opening': {'currency': 'CNY', 'amount': '500.00'},
      'openingDate': '2026-12-01',
    });

    // 1. Unlinked expense ¥60.00
    final pvExp = await db.call('transactions.preview', {
      'type': 'expense',
      'occurredAt': '2026-12-19T09:00:00+08:00',
      'categoryId': 'cat_food',
      'paid': {'currency': 'CNY', 'amount': '60.00'},
      'note': '现金聚餐不入账钱包',
    });
    expect(pvExp['accountChanges'], isEmpty);
    expect(pvExp['paid']['amount'], '60.00');
    final exp = await db.call('transactions.commit', {
      'operationId': EasyLedger.operationId(),
      'previewId': pvExp['previewId'],
    });
    expect(exp['accountChanges'], isEmpty);
    expect((await db.call('wallets.list'))['balance']['amount'], '500.00');

    // 2. Unlinked income ¥100.00
    final pvInc = await db.call('transactions.preview', {
      'type': 'income',
      'occurredAt': '2026-12-19T10:00:00+08:00',
      'categoryId': 'cat_salary',
      'received': {'currency': 'CNY', 'amount': '100.00'},
      'note': '现金红包',
    });
    expect(pvInc['accountChanges'], isEmpty);
    expect(pvInc['received']['amount'], '100.00');
    await db.call('transactions.commit', {
      'operationId': EasyLedger.operationId(),
      'previewId': pvInc['previewId'],
    });
    expect((await db.call('wallets.list'))['balance']['amount'], '500.00');

    // 3. Partial refund ¥20.00 on unlinked expense (no wallet credited!)
    final pvRef = await db.call('refunds.preview', {
      'originalId': exp['id'],
      'occurredAt': '2026-12-19T11:00:00+08:00',
      'principal': {'currency': 'CNY', 'amount': '20.00'},
    });
    expect(pvRef['accountChanges'], isEmpty);
    await db.call('refunds.commit', {
      'operationId': EasyLedger.operationId(),
      'previewId': pvRef['previewId'],
    });
    expect((await db.call('wallets.list'))['balance']['amount'], '500.00');

    // Reports show net expense 60 - 20 = 40.00 and income 100.00 in both views
    final cash = await db.call('reports.summary', {'view': 'cash', 'period': 'month'});
    expect(cash['expense'], '40.00');
    expect(cash['income'], '100.00');

    // 4. Editing linked expense -> unlinked clears wallet entry and restores balance
    final pvLinked = await db.call('transactions.preview', {
      'type': 'expense',
      'occurredAt': '2026-12-19T12:00:00+08:00',
      'fromAccountId': bank['accountId'],
      'categoryId': 'cat_food',
      'paid': {'currency': 'CNY', 'amount': '30.00'},
    });
    final linked = await db.call('transactions.commit', {
      'operationId': EasyLedger.operationId(),
      'previewId': pvLinked['previewId'],
    });
    expect((await db.call('wallets.list'))['balance']['amount'], '470.00');

    final pvUnlink = await db.call('transactions.preview', {
      'id': linked['id'],
      'expectedVersion': linked['version'],
      'type': 'expense',
      'occurredAt': '2026-12-19T12:00:00+08:00',
      'categoryId': 'cat_food',
      'paid': {'currency': 'CNY', 'amount': '30.00'},
    });
    await db.call('transactions.commit', {
      'operationId': EasyLedger.operationId(),
      'previewId': pvUnlink['previewId'],
      'expectedVersion': linked['version'],
    });
    expect((await db.call('wallets.list'))['balance']['amount'], '500.00');
  });

  test('network.proxyGet and network.proxySave persist locally and survive sync.disconnect', () async {
    final db = await EasyLedger.mock(seeded: false, today: '2026-12-19');
    addTearDown(db.close);

    final def = await db.call('network.proxyGet');
    expect(def['mode'], 'system');

    final saved = await db.call('network.proxySave', {
      'mode': 'http',
      'host': 'http://127.0.0.1/',
      'port': 7897,
    });
    expect(saved['mode'], 'http');
    expect(saved['host'], '127.0.0.1');
    expect(saved['port'], 7897);

    await db.call('sync.disconnect');
    final afterDisconnect = await db.call('network.proxyGet');
    expect(afterDisconnect['mode'], 'http');
    expect(afterDisconnect['host'], '127.0.0.1');
    expect(afterDisconnect['port'], 7897);
  });

  test('v0.5.0 (DB v8): multi-currency wallet pockets, payment channels N:M, unlinked topup, template archive list & currency reorder', () async {
    final db = await EasyLedger.mock(seeded: false, today: '2026-12-20');
    addTearDown(db.close);

    // 1. Currency reorder
    final reordered = await db.call('currencies.reorder', {
      'operationId': EasyLedger.operationId(),
      'codes': ['CNY', 'JPY', 'USD', 'EUR'],
    });
    final codes = (reordered['items'] as List).map((e) => e['code']).toList();
    expect(codes.sublist(0, 4), ['CNY', 'JPY', 'USD', 'EUR']);

    // Save FX rate: 1 USD = 7.00 CNY
    await db.call('rates.save', {
      'operationId': EasyLedger.operationId(),
      'code': 'USD',
      'date': '2026-12-20',
      'rate': '7.00',
    });

    // 2. Multi-currency wallet pockets (CNY 1000 + USD 100 => CNY valuation 1700.00)
    final bank = await db.call('wallets.save', {
      'operationId': EasyLedger.operationId(),
      'name': '招行多币种卡',
      'type': 'bank',
      'opening': {'currency': 'CNY', 'amount': '1000.00'},
      'openingDate': '2026-12-01',
    });
    final withUsd = await db.call('wallets.savePocket', {
      'operationId': EasyLedger.operationId(),
      'walletId': bank['id'],
      'currency': 'USD',
      'opening': '100.00',
      'openingDate': '2026-12-01',
    });
    expect(withUsd['cnyBalance']['amount'], '1000.00');
    expect(withUsd['balance']['amount'], '1700.00');
    expect((withUsd['pockets'] as List).length, 2);

    // Direct USD pocket expense ($10 -> USD becomes 90.00, CNY stays 1000.00, total 1630.00, report expense ¥70.00)
    final pvUsdExp = await db.call('transactions.preview', {
      'type': 'expense',
      'occurredAt': '2026-12-20T10:00:00+08:00',
      'fromAccountId': bank['accountId'],
      'categoryId': 'cat_food',
      'originalMoney': {'currency': 'USD', 'amount': '10.00'},
      'settleCurrency': 'USD',
    });
    await db.call('transactions.commit', {
      'operationId': EasyLedger.operationId(),
      'previewId': pvUsdExp['previewId'],
    });
    final afterUsdExp = await db.call('wallets.detail', {'id': bank['id']});
    expect(afterUsdExp['cnyBalance']['amount'], '1000.00');
    expect(afterUsdExp['balance']['amount'], '1630.00');
    final usdPocket = (afterUsdExp['pockets'] as List)
        .firstWhere((e) => e['currency'] == 'USD');
    expect(usdPocket['balance']['amount'], '90.00');

    // Same-wallet FX conversion (购汇: CNY 70.00 -> USD 10.00)
    final pvFx = await db.call('transactions.preview', {
      'type': 'transfer',
      'occurredAt': '2026-12-20T11:00:00+08:00',
      'fromAccountId': bank['accountId'],
      'toAccountId': bank['accountId'],
      'fromCurrency': 'CNY',
      'toCurrency': 'USD',
      'fromMoney': {'currency': 'CNY', 'amount': '70.00'},
      'toMoney': {'currency': 'USD', 'amount': '10.00'},
    });
    await db.call('transactions.commit', {
      'operationId': EasyLedger.operationId(),
      'previewId': pvFx['previewId'],
    });
    final afterFx = await db.call('wallets.detail', {'id': bank['id']});
    expect(afterFx['cnyBalance']['amount'], '930.00');
    expect(
      (afterFx['pockets'] as List)
          .firstWhere((e) => e['currency'] == 'USD')['balance']['amount'],
      '100.00',
    );
    expect(afterFx['balance']['amount'], '1630.00');

    // 3. Payment channels (N:M) + search filter
    final ch = await db.call('paymentChannels.save', {
      'operationId': EasyLedger.operationId(),
      'name': '微信支付',
      'icon': 'wechat',
      'color': '#16A34A',
      'walletIds': [bank['id']],
    });
    expect(ch['walletIds'], [bank['id']]);
    final pvCh = await db.call('transactions.preview', {
      'type': 'expense',
      'occurredAt': '2026-12-20T12:00:00+08:00',
      'fromAccountId': bank['accountId'],
      'paymentChannelId': ch['id'],
      'categoryId': 'cat_food',
      'paid': {'currency': 'CNY', 'amount': '25.00'},
    });
    final committedCh = await db.call('transactions.commit', {
      'operationId': EasyLedger.operationId(),
      'previewId': pvCh['previewId'],
    });
    expect(committedCh['paymentChannelId'], ch['id']);
    final foundByChannel = await db.call('transactions.search', {
      'paymentChannelId': ch['id'],
    });
    expect(foundByChannel['totalCount'], 1);

    // 4. Unlinked-account merchant_topup (fromAccountId == null)
    final transit = await db.call('wallets.save', {
      'operationId': EasyLedger.operationId(),
      'name': '上海交通卡',
      'type': 'merchant',
      'opening': {'currency': 'CNY', 'amount': '10.00'},
      'openingDate': '2026-12-01',
    });
    final pvTopup = await db.call('transactions.preview', {
      'type': 'merchant_topup',
      'occurredAt': '2026-12-20T12:15:00+08:00',
      'toAccountId': transit['accountId'],
      'paid': {'currency': 'CNY', 'amount': '50.00'},
    });
    await db.call('transactions.commit', {
      'operationId': EasyLedger.operationId(),
      'previewId': pvTopup['previewId'],
    });
    final afterTopup = await db.call('wallets.detail', {'id': transit['id']});
    expect(afterTopup['balance']['amount'], '60.00');

    // 5. Templates list with includeArchived
    final tpl = await db.call('templates.save', {
      'operationId': EasyLedger.operationId(),
      'name': '地铁充值',
      'draft': {
        'type': 'merchant_topup',
        'toAccountId': transit['accountId'],
        'paid': {'currency': 'CNY', 'amount': '20.00'},
      },
    });
    await db.call('templates.archive', {
      'operationId': EasyLedger.operationId(),
      'id': tpl['id'],
      'expectedVersion': tpl['version'],
      'archived': true,
    });
    expect((await db.call('templates.list'))['items'], isEmpty);
    final withArch = await db.call('templates.list', {'includeArchived': true});
    expect((withArch['items'] as List).length, 1);
    expect((withArch['items'] as List).first['archived'], true);
  });

  test('startup self-heals pending row stuck in pending state when settlement transaction already exists', () async {
    final dir = Directory.systemTemp.createTempSync('el-pending-heal-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final dbPath = p.join(dir.path, 'heal.sqlite');

    final db1 = await EasyLedger.open(path: dbPath, today: '2026-12-19');
    final bank = await db1.call('wallets.save', {
      'operationId': EasyLedger.operationId(),
      'name': '招行卡',
      'type': 'bank',
      'opening': {'currency': 'CNY', 'amount': '500.00'},
      'openingDate': '2026-12-01',
    });
    final pending = await db1.call('pending.create', {
      'operationId': EasyLedger.operationId(),
      'fromAccountId': bank['accountId'],
      'categoryId': 'cat_food',
      'orderedAt': '2026-12-19T09:00:00+08:00',
      'estimatedPaid': {'currency': 'CNY', 'amount': '80.00'},
      'note': '异常未同步状态的待扣款',
    });
    final pv = await db1.call('pending.previewSettlement', {
      'id': pending['id'],
      'expectedVersion': 1,
      'settledAt': '2026-12-19T12:00:00+08:00',
      'paid': {'currency': 'CNY', 'amount': '80.00'},
    });
    await db1.call('pending.settle', {
      'id': pending['id'],
      'expectedVersion': 1,
      'previewId': pv['previewId'],
      'operationId': EasyLedger.operationId(),
    });
    await db1.close();

    // Simulate legacy _syncMergeSnapshot corruption: transaction exists, pending row reverted to pending.
    final raw = sqlite3.open(dbPath);
    raw.execute(
      "UPDATE pending SET state='pending', posted=NULL WHERE id=?",
      [pending['id']],
    );
    raw.close();

    // Reopen: startup repair must heal pending row back to settled!
    final db2 = await EasyLedger.open(path: dbPath, today: '2026-12-19');
    addTearDown(db2.close);
    expect((await db2.call('pending.list', {'status': 'pending'}))['totalCount'], 0);
    expect((await db2.call('pending.list', {'status': 'settled'}))['totalCount'], 1);
    final detail = await db2.call('pending.detail', {'id': pending['id']});
    expect(detail['status'], 'settled');
    expect(detail['transactionId'], pending['id']);
    expect((await db2.call('wallets.list'))['pendingCount'], 0);
    expect((await db2.call('wallets.list'))['balance']['amount'], '420.00');
  });
}
