import 'dart:convert';
import 'dart:io';

import 'package:easy_ledger/easy_ledger.dart';
import 'package:easy_ledger_server/sync_server.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory tempDir;
  late EasyLedgerSyncServer server;
  late EasyLedger devA;
  late EasyLedger devB;
  const masterSecret = 'super-strong-sync-secret-2026';
  const deviceKeyA = 'win-dpapi-key-device-a';
  const deviceKeyB = 'android-keystore-key-device-b';

  Future<Json> addTx(
    EasyLedger db,
    String accountId,
    String amount,
    String note, {
    String type = 'expense',
    String categoryId = 'cat_food',
  }) async {
    final pv = await db.call('transactions.preview', {
      'type': type,
      if (type == 'expense') 'fromAccountId': accountId,
      if (type == 'income') 'toAccountId': accountId,
      'categoryId': categoryId,
      if (type == 'expense') 'paid': {'currency': 'CNY', 'amount': amount},
      if (type == 'income') 'received': {'currency': 'CNY', 'amount': amount},
      'occurredAt': '2026-12-19T10:00:00+08:00',
      'ledgerId': 'ledger_daily',
      'note': note,
    });
    return db.call('transactions.commit', {
      'operationId': EasyLedger.operationId(),
      'previewId': pv['previewId'],
    });
  }

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('el-sync-e2e-');
    server = EasyLedgerSyncServer(
      dataDir: p.join(tempDir.path, 'vps'),
      masterSecret: masterSecret,
      fixedToday: '2026-12-19',
    );
    await server.start(host: '127.0.0.1', port: 0);
    devA = await EasyLedger.open(
      path: p.join(tempDir.path, 'device_a.sqlite'),
      today: '2026-12-19',
    );
    devB = await EasyLedger.open(
      path: p.join(tempDir.path, 'device_b.sqlite'),
      today: '2026-12-19',
    );
  });

  tearDown(() async {
    await devA.close();
    await devB.close();
    await server.close();
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  test('Multi-device bind, bidirectional offline sync, conflict resolution, over-refund guard, cloud scheduler & revoke', () async {
    // 1. Seed Device A locally and bind to VPS (upload_local)
    final bank = await devA.call('wallets.save', {
      'operationId': EasyLedger.operationId(),
      'name': '招行主卡',
      'type': 'bank',
      'opening': {'currency': 'CNY', 'amount': '1000.00'},
      'openingDate': '2026-12-01',
    });
    final sharedTx = await addTx(devA, bank['accountId'] as String, '100.00', '共享午餐');

    final previewA = await devA.call('sync.bindPreview', {
      'serverUrl': server.baseUrl,
      'secret': masterSecret,
      'deviceName': 'Windows 桌面端',
      'platform': 'windows',
    });
    expect(previewA['deviceToken'], isNotEmpty);
    await devA.call('sync.bindConfirm', {
      'serverUrl': server.baseUrl,
      'deviceId': previewA['deviceId'],
      'deviceName': 'Windows 桌面端',
      'deviceToken': previewA['deviceToken'],
      'mode': 'upload_local',
      'credentialKey': deviceKeyA,
    });

    // 2. Bind Device B (use_remote) -> pulls identical state!
    final previewB = await devB.call('sync.bindPreview', {
      'serverUrl': server.baseUrl,
      'secret': masterSecret,
      'deviceName': 'Android 手机端',
      'platform': 'android',
    });
    await devB.call('sync.bindConfirm', {
      'serverUrl': server.baseUrl,
      'deviceId': previewB['deviceId'],
      'deviceName': 'Android 手机端',
      'deviceToken': previewB['deviceToken'],
      'mode': 'use_remote',
      'credentialKey': deviceKeyB,
    });
    expect((await devB.call('wallets.list'))['balance']['amount'], '900.00');

    // 3. Offline independent writes on BOTH devices -> sync -> exact match, zero duplicates!
    await addTx(devA, bank['accountId'] as String, '30.00', '电脑记的晚饭');
    await addTx(devB, bank['accountId'] as String, '20.00', '手机记的打车');

    final syncA1 = await devA.call('sync.run', {'credentialKey': deviceKeyA});
    expect(syncA1['pushedCount'], 1);
    final syncB1 = await devB.call('sync.run', {'credentialKey': deviceKeyB});
    expect(syncB1['pushedCount'], 1);
    expect(syncB1['pulledCount'], greaterThanOrEqualTo(1));
    await devA.call('sync.run', {'credentialKey': deviceKeyA});

    // Both devices must have exact balance 1000 - 100 - 30 - 20 = 850.00 and 3 transactions!
    expect((await devA.call('wallets.list'))['balance']['amount'], '850.00');
    expect((await devB.call('wallets.list'))['balance']['amount'], '850.00');
    expect((await devA.call('transactions.search'))['totalCount'], 3);
    expect((await devB.call('transactions.search'))['totalCount'], 3);

    // 4. Concurrent edit conflict on the SAME transaction -> detected & resolved cleanly!
    final editPvA = await devA.call('transactions.preview', {
      'id': sharedTx['id'],
      'expectedVersion': 1,
      'type': 'expense',
      'fromAccountId': bank['accountId'],
      'categoryId': 'cat_food',
      'paid': {'currency': 'CNY', 'amount': '80.00'},
      'occurredAt': '2026-12-19T10:00:00+08:00',
      'ledgerId': 'ledger_daily',
      'note': '电脑改价80',
    });
    await devA.call('transactions.commit', {
      'operationId': EasyLedger.operationId(),
      'previewId': editPvA['previewId'],
      'expectedVersion': 1,
    });

    final editPvB = await devB.call('transactions.preview', {
      'id': sharedTx['id'],
      'expectedVersion': 1,
      'type': 'expense',
      'fromAccountId': bank['accountId'],
      'categoryId': 'cat_food',
      'paid': {'currency': 'CNY', 'amount': '90.00'},
      'occurredAt': '2026-12-19T10:00:00+08:00',
      'ledgerId': 'ledger_daily',
      'note': '手机改价90',
    });
    await devB.call('transactions.commit', {
      'operationId': EasyLedger.operationId(),
      'previewId': editPvB['previewId'],
      'expectedVersion': 1,
    });

    await devA.call('sync.run', {'credentialKey': deviceKeyA});
    final syncBConflict = await devB.call('sync.run', {'credentialKey': deviceKeyB});
    expect(syncBConflict['conflictCount'], 1);

    final conflicts = await devB.call('sync.conflicts.list');
    expect(conflicts['openCount'], 1);
    final conflict = (conflicts['items'] as List).single as Map;
    expect(conflict['code'], 'VERSION_CONFLICT');
    expect(conflict['localSnapshot']['principal']['amount'], '90.00');
    expect(conflict['remoteSnapshot']['principal']['amount'], '80.00');

    // Resolve choosing keep_local (90.00 wins), then sync both devices
    await devB.call('sync.conflicts.resolve', {
      'conflictId': conflict['id'],
      'resolution': 'keep_local',
    });
    await devB.call('sync.run', {'credentialKey': deviceKeyB});
    await devA.call('sync.run', {'credentialKey': deviceKeyA});
    expect((await devA.call('transactions.detail', {'id': sharedTx['id']}))['principal']['amount'], '90.00');
    expect((await devB.call('transactions.detail', {'id': sharedTx['id']}))['principal']['amount'], '90.00');
    expect((await devA.call('wallets.list'))['balance']['amount'], '860.00');
    expect((await devB.call('wallets.list'))['balance']['amount'], '860.00');

    // 5. Cross-device over-refund guard (90.00 expense; A refunds 60, B refunds 50 offline)
    final rfPvA = await devA.call('refunds.preview', {
      'originalId': sharedTx['id'],
      'occurredAt': '2026-12-19T14:00:00+08:00',
      'principal': {'currency': 'CNY', 'amount': '60.00'},
    });
    await devA.call('refunds.commit', {
      'operationId': EasyLedger.operationId(),
      'previewId': rfPvA['previewId'],
    });
    final rfPvB = await devB.call('refunds.preview', {
      'originalId': sharedTx['id'],
      'occurredAt': '2026-12-19T15:00:00+08:00',
      'principal': {'currency': 'CNY', 'amount': '50.00'},
    });
    await devB.call('refunds.commit', {
      'operationId': EasyLedger.operationId(),
      'previewId': rfPvB['previewId'],
    });
    await devA.call('sync.run', {'credentialKey': deviceKeyA});
    final rfConflictSync = await devB.call('sync.run', {'credentialKey': deviceKeyB});
    expect(rfConflictSync['conflictCount'], 1);
    final rfConflicts = (await devB.call('sync.conflicts.list'))['items'] as List;
    expect(rfConflicts.single['code'], 'REFUND_LIMIT_EXCEEDED');
    await devB.call('sync.conflicts.resolve', {
      'conflictId': rfConflicts.single['id'],
      'resolution': 'keep_remote',
    });
    expect((await devB.call('wallets.list'))['balance']['amount'], '920.00');

    // 6. Cloud scheduler runs on VPS -> Device A & B pull it & local syncDue NEVER double-posts!
    await devA.call('schedules.save', {
      'operationId': EasyLedger.operationId(),
      'name': '云端定投',
      'startDate': '2026-12-19',
      'mode': 'auto_post',
      'rule': {'frequency': 'monthly', 'interval': 1, 'dayOfMonth': 19},
      'draft': {
        'type': 'expense',
        'fromAccountId': bank['accountId'],
        'categoryId': 'cat_service',
        'paid': {'currency': 'CNY', 'amount': '15.00'},
        'ledgerId': 'ledger_daily',
      },
    });
    await devA.call('sync.run', {'credentialKey': deviceKeyA});
    final schedRes = await devA.call('sync.scheduler.configure', {
      'credentialKey': deviceKeyA,
      'enabled': true,
      'takeoverDate': '2026-12-19',
      'runNow': true,
      'asOfDate': '2026-12-19',
    });
    expect(schedRes['lastRun']['postedCount'], 1);
    await devA.call('sync.run', {'credentialKey': deviceKeyA});
    await devB.call('sync.run', {'credentialKey': deviceKeyB});
    // Local syncDue must post 0 because VPS already posted that occurrenceId!
    final localDueA = await devA.call('schedules.syncDue', {
      'operationId': EasyLedger.operationId(),
      'asOfDate': '2026-12-19',
    });
    expect(localDueA['postedCount'], 0);
    expect((await devA.call('wallets.list'))['balance']['amount'], '905.00');
    expect((await devB.call('wallets.list'))['balance']['amount'], '905.00');

    // 7. Creating a template on Device A & syncing to Device B produces EXACTLY 1 template (no duplicate IDs!)
    final tplA = await devA.call('templates.save', {
      'operationId': EasyLedger.operationId(),
      'name': '同步单模板测试',
      'draft': {
        'type': 'expense',
        'fromAccountId': bank['accountId'],
        'categoryId': 'cat_food',
        'paid': {'currency': 'CNY', 'amount': '18.00'},
      },
    });
    await devA.call('sync.run', {'credentialKey': deviceKeyA});
    await devB.call('sync.run', {'credentialKey': deviceKeyB});
    final listA = (await devA.call('templates.list'))['items'] as List;
    final listB = (await devB.call('templates.list'))['items'] as List;
    expect(listA.length, 1);
    expect(listB.length, 1);
    expect(listA.single['id'], tplA['id']);
    expect(listB.single['id'], tplA['id']);

    // 7b. v0.4.11: Importing CSV with 0-price, prepaid-account, unlinked, lifetime & active-ending
    //     subscriptions on Device A MUST sync to VPS and Device B with ZERO conflicts!
    await devA.call('wallets.save', {
      'operationId': EasyLedger.operationId(),
      'name': '土区 App Store',
      'type': 'custom',
      'prepaid': true,
      'opening': {'currency': 'CNY', 'amount': '0.00'},
      'openingDate': '2026-12-19',
    });
    await devA.call('sync.run', {'credentialKey': deviceKeyA});
    await devB.call('sync.run', {'credentialKey': deviceKeyB});

    const subCsv = '''Name,Currency,Price,Category,Cycle,Starts,Ends,Tags,Payment Account,URL,Notes
ChatGPT Plus,TRY,499.99,AI,Monthly,2026-05-09,,,土区 App Store,https://chatgpt.com/,prepaid TRY
Apple iCloud,CNY,0,存储,Monthly,2026-10-25,,,招商银行,,free CNY
AWS SG Lightsail,USD,0,服务器,Monthly,2026-08-20,,,,,free USD unlinked
Zouter SG,CNY,0,服务器,Lifetime,2026-08-12,,,,,lifetime free
HaloCloud TW,CNY,12.5,服务器,Monthly,2026-12-10,2027-01-09,,招商银行,,ending active
''';
    final subPrev = await devA.call('subscriptions.importCsvPreview', {
      'csv': subCsv,
    });
    expect(subPrev['totalCount'], 5);
    expect(subPrev['activeCount'], 5);
    expect(subPrev['expiredCount'], 0);
    final subCommit = await devA.call('subscriptions.importCsvCommit', {
      'operationId': EasyLedger.operationId(),
      'previewId': subPrev['previewId'],
      'includeExpired': true,
      'enableMissingCurrencies': true,
      'createMissingCategories': true,
    });
    expect(subCommit['importedCount'], 5);
    final syncSubA = await devA.call('sync.run', {'credentialKey': deviceKeyA});
    expect(syncSubA['conflictCount'], 0);
    final syncSubB = await devB.call('sync.run', {'credentialKey': deviceKeyB});
    expect(syncSubB['conflictCount'], 0);
    final subsA = (await devA.call('subscriptions.list'))['items'] as List;
    final subsB = (await devB.call('subscriptions.list'))['items'] as List;
    expect(subsA.length, 5);
    expect(subsB.length, 5);
    expect(subsB.every((s) => s['status'] == 'active'), isTrue);

    // 8. Previewing re-bind and cancelling must NEVER invalidate an active device's existing token!
    await devA.call('sync.bindPreview', {
      'serverUrl': 'http://127.0.0.1:${server.port}',
      'secret': masterSecret,
      'deviceName': 'Windows Preview Cancelled',
      'platform': 'windows',
    });
    // Without calling bindConfirm, devA's original token MUST still sync cleanly!
    final afterCancelledPreview = await devA.call('sync.run', {'credentialKey': deviceKeyA});
    expect(afterCancelledPreview['conflictCount'], 0);

    // 8. Device list & revocation
    final devs = await devA.call('sync.devices.list', {'credentialKey': deviceKeyA});
    expect((devs['items'] as List).length, 2);
    await devA.call('sync.devices.revoke', {
      'credentialKey': deviceKeyA,
      'deviceId': previewB['deviceId'],
    });
    await expectLater(
      devB.call('sync.run', {'credentialKey': deviceKeyB}),
      throwsA(isA<LedgerException>().having((e) => e.code, 'code', 'SYNC_UNAUTHORIZED')),
    );
    // Deleting revoked device succeeds; deleting current active device is rejected.
    await expectLater(
      devA.call('sync.devices.delete', {
        'credentialKey': deviceKeyA,
        'deviceId': previewA['deviceId'],
      }),
      throwsA(isA<LedgerException>()),
    );
    final delRes = await devA.call('sync.devices.delete', {
      'credentialKey': deviceKeyA,
      'deviceId': previewB['deviceId'],
    });
    expect(delRes['deleted'], true);
    final devsAfterDelete = await devA.call('sync.devices.list', {'credentialKey': deviceKeyA});
    expect((devsAfterDelete['items'] as List).length, 1);
  });

  test('sync.run HTTP latency never blocks concurrent local transactions.search', () async {
    final slowServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => slowServer.close(force: true));
    slowServer.listen((req) async {
      req.response.headers.contentType = ContentType.json;
      if (req.uri.path == '/api/v1/devices/bind') {
        req.response.write(jsonEncode({
          'deviceToken': 'tok_slow_test',
          'baselineEpoch': 'ep_slow',
          'latestSeq': 0,
          'cloudSchedulerEnabled': false,
          'serverSummary': {},
        }));
      } else if (req.uri.path == '/api/v1/sync/bootstrap') {
        req.response.write(jsonEncode({
          'baselineEpoch': 'ep_slow',
          'latestSeq': 0,
          'cloudSchedulerEnabled': false,
        }));
      } else if (req.uri.path == '/api/v1/sync/pull') {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        req.response.write(jsonEncode({
          'baselineEpoch': 'ep_slow',
          'latestSeq': 0,
          'changes': [],
          'cloudSchedulerEnabled': false,
        }));
      }
      await req.response.close();
    });

    final client = await EasyLedger.mock(seeded: true, today: '2026-12-19');
    addTearDown(() => client.close());
    final preview = await client.call('sync.bindPreview', {
      'serverUrl': 'http://127.0.0.1:${slowServer.port}',
      'secret': 'any',
      'deviceName': 'SlowTest',
      'platform': 'windows',
    });
    await client.call('sync.bindConfirm', {
      'serverUrl': 'http://127.0.0.1:${slowServer.port}',
      'deviceId': preview['deviceId'],
      'deviceName': 'SlowTest',
      'deviceToken': preview['deviceToken'],
      'mode': 'upload_local',
      'credentialKey': 'key_slow',
    });

    // Launch slow 500ms sync.run in background and immediately query transactions.search!
    final syncFuture = client.call('sync.run', {'credentialKey': 'key_slow'});
    await Future<void>.delayed(const Duration(milliseconds: 30));
    final sw = Stopwatch()..start();
    final page = await client.call('transactions.search', {'limit': 30});
    sw.stop();

    expect((page['items'] as List).isNotEmpty, isTrue);
    // Must complete far faster than the 500ms HTTP delay!
    expect(sw.elapsedMilliseconds, lessThan(250));
    await syncFuture;
  });

  test('stripSubscriptionsOnMerge blocks stale subscription snapshots while keeping real schedules and txs', () async {
    final tmp = await Directory.systemTemp.createTemp('easy_ledger_strip_subs_');
    addTearDown(() async {
      try {
        await tmp.delete(recursive: true);
      } catch (_) {}
    });

    final server = EasyLedgerSyncServer(
      dataDir: '${tmp.path}/server',
      masterSecret: 'strip-secret-1234',
      fixedToday: '2026-12-20',
      stripSubscriptionsOnMerge: true,
    );
    await server.start(port: 0);
    addTearDown(server.close);

    final devA = await EasyLedger.open(
      path: '${tmp.path}/devA.sqlite',
      today: '2026-12-20',
    );
    addTearDown(devA.close);

    // Create a bank wallet, a real schedule, and an imported subscription (with its own schedule)
    final bank = await devA.call('wallets.save', {
      'operationId': EasyLedger.operationId(),
      'name': '招行卡',
      'type': 'bank',
      'opening': {'currency': 'CNY', 'amount': '500.00'},
      'openingDate': '2026-12-01',
    });
    await devA.call('schedules.save', {
      'operationId': EasyLedger.operationId(),
      'name': '摩根标普',
      'startDate': '2026-12-25',
      'mode': 'auto_post',
      'rule': {'frequency': 'monthly', 'interval': 1, 'dayOfMonth': 25},
      'draft': {
        'type': 'expense',
        'fromAccountId': bank['accountId'],
        'categoryId': 'cat_service',
        'paid': {'currency': 'CNY', 'amount': '100.00'},
        'ledgerId': 'ledger_daily',
      },
    });
    const legacyCsv = '''Name,Currency,Price,Category,Cycle,Starts,Ends,Tags,Payment Account,URL,Notes
Legacy Sub,CNY,15.00,服务,Monthly,2026-12-20,,,招行卡,,legacy
''';
    final subPrev = await devA.call('subscriptions.importCsvPreview', {
      'csv': legacyCsv,
    });
    final subCommit = await devA.call('subscriptions.importCsvCommit', {
      'operationId': EasyLedger.operationId(),
      'previewId': subPrev['previewId'],
      'includeExpired': true,
    });
    expect(subCommit['importedCount'], 1);

    // Bind & upload_local: server strips subscriptions and their linked schedules
    final keyA = 'key_strip_A';
    final pvA = await devA.call('sync.bindPreview', {
      'serverUrl': server.baseUrl,
      'secret': 'strip-secret-1234',
      'deviceName': 'DevA',
      'platform': 'windows',
    });
    await devA.call('sync.bindConfirm', {
      'serverUrl': server.baseUrl,
      'deviceId': pvA['deviceId'],
      'deviceName': 'DevA',
      'deviceToken': pvA['deviceToken'],
      'mode': 'upload_local',
      'credentialKey': keyA,
    });

    // Trigger schedules.syncDue locally (enqueues _syncMergeSnapshot containing the local subscription)
    await devA.call('schedules.syncDue', {
      'operationId': EasyLedger.operationId(),
      'asOfDate': '2026-12-20',
    });
    // Also record a real expense transaction
    final txPv = await devA.call('transactions.preview', {
      'type': 'expense',
      'fromAccountId': bank['accountId'],
      'categoryId': 'cat_food',
      'paid': {'currency': 'CNY', 'amount': '20.00'},
      'occurredAt': '2026-12-20T12:00:00+08:00',
      'ledgerId': 'ledger_daily',
      'note': '午饭',
    });
    final txCommit = await devA.call('transactions.commit', {
      'operationId': EasyLedger.operationId(),
      'previewId': txPv['previewId'],
    });

    // Sync: push sends _syncMergeSnapshot (with 1 sub + 2 scheds) + real tx; pull brings clean snapshot back
    final syncRes = await devA.call('sync.run', {'credentialKey': keyA});
    expect(syncRes['conflictCount'], 0);

    final subsAfter = await devA.call('subscriptions.list');
    expect((subsAfter['items'] as List), isEmpty);
    final schedsAfter = await devA.call('schedules.list');
    expect((schedsAfter['items'] as List).length, 1);
    expect((schedsAfter['items'] as List).first['name'], '摩根标普');
    final lunchTx = await devA.call('transactions.detail', {'id': txCommit['id']});
    expect(lunchTx['principal']['amount'], '20.00');
    expect((lunchTx['draft'] as Map)['note'], '午饭');
    expect((await devA.call('wallets.list'))['balance']['amount'], '480.00');
  });

  test('batch delete/category, purge, trash.empty and wallet purge sync atomically without resurrection', () async {
    final bank = await devA.call('wallets.save', {
      'operationId': EasyLedger.operationId(),
      'name': '招行主卡',
      'type': 'bank',
      'opening': {'currency': 'CNY', 'amount': '1000.00'},
      'openingDate': '2026-12-01',
    });
    final account = bank['accountId'] as String;
    final tx1 = await addTx(devA, account, '30.00', '批量删一');
    final tx2 = await addTx(devA, account, '20.00', '批量删二');
    final tx3 = await addTx(devA, account, '10.00', '保留一');
    final tx4 = await addTx(devA, account, '15.00', '保留二');

    const keyA = 'batch-key-device-a';
    const keyB = 'batch-key-device-b';
    final pvA = await devA.call('sync.bindPreview', {
      'serverUrl': server.baseUrl,
      'secret': masterSecret,
      'deviceName': 'Batch Dev A',
      'platform': 'windows',
    });
    await devA.call('sync.bindConfirm', {
      'serverUrl': server.baseUrl,
      'deviceId': pvA['deviceId'],
      'deviceName': 'Batch Dev A',
      'deviceToken': pvA['deviceToken'],
      'mode': 'upload_local',
      'credentialKey': keyA,
    });
    final pvB = await devB.call('sync.bindPreview', {
      'serverUrl': server.baseUrl,
      'secret': masterSecret,
      'deviceName': 'Batch Dev B',
      'platform': 'android',
    });
    await devB.call('sync.bindConfirm', {
      'serverUrl': server.baseUrl,
      'deviceId': pvB['deviceId'],
      'deviceName': 'Batch Dev B',
      'deviceToken': pvB['deviceToken'],
      'mode': 'use_remote',
      'credentialKey': keyB,
    });
    expect((await devB.call('transactions.search'))['totalCount'], 4);
    expect((await devB.call('wallets.list'))['balance']['amount'], '925.00');

    // 1) Batch change category syncs to cloud + Device B.
    final catPv = await devA.call('transactions.batchPreview', {
      'action': 'change_category',
      'transactionIds': [tx1['id'], tx2['id']],
      'categoryId': 'cat_service',
      'skipInapplicable': true,
    });
    final catCommit = await devA.call('transactions.batchCommit', {
      'operationId': EasyLedger.operationId(),
      'previewId': catPv['previewId'],
    });
    expect(catCommit['affectedCount'], 2);
    expect((await devA.call('sync.run', {'credentialKey': keyA}))['conflictCount'], 0);
    expect((await devB.call('sync.run', {'credentialKey': keyB}))['conflictCount'], 0);
    for (final tx in [tx1, tx2]) {
      final detailB = await devB.call('transactions.detail', {'id': tx['id']});
      expect((detailB['draft'] as Map)['categoryId'], 'cat_service');
    }

    // 2) Batch delete syncs as real soft-delete, never resurrected by pull.
    final delPv = await devA.call('transactions.batchPreview', {
      'action': 'delete',
      'transactionIds': [tx1['id'], tx2['id']],
      'skipInapplicable': true,
    });
    final delCommit = await devA.call('transactions.batchCommit', {
      'operationId': EasyLedger.operationId(),
      'previewId': delPv['previewId'],
    });
    expect(delCommit['affectedCount'], 2);
    expect((await devA.call('sync.run', {'credentialKey': keyA}))['conflictCount'], 0);
    expect((await devB.call('sync.run', {'credentialKey': keyB}))['conflictCount'], 0);
    for (final tx in [tx1, tx2]) {
      expect(
        (await devB.call('transactions.detail', {'id': tx['id']}))['status'],
        'deleted',
      );
    }
    expect((await devB.call('transactions.search'))['totalCount'], 2);
    expect((await devB.call('trash.list'))['totalCount'], 2);
    expect((await devB.call('wallets.list'))['balance']['amount'], '975.00');
    expect((await devA.call('wallets.list'))['balance']['amount'], '975.00');

    // 3) transactions.purge removes the row permanently on cloud + peer.
    final tx1Detail = await devA.call('transactions.detail', {'id': tx1['id']});
    final purged = await devA.call('transactions.purge', {
      'operationId': EasyLedger.operationId(),
      'id': tx1['id'],
      'expectedVersion': tx1Detail['version'],
    });
    expect(purged['purged'], true);
    expect((await devA.call('sync.run', {'credentialKey': keyA}))['conflictCount'], 0);
    expect((await devB.call('sync.run', {'credentialKey': keyB}))['conflictCount'], 0);
    await expectLater(
      devB.call('transactions.detail', {'id': tx1['id']}),
      throwsA(isA<LedgerException>().having((e) => e.code, 'code', 'NOT_FOUND')),
    );
    final trashB = await devB.call('trash.list');
    expect(trashB['totalCount'], 1);
    expect(((trashB['items'] as List).single as Map)['id'], tx2['id']);

    // 4) trash.empty permanently removes the remaining trashed transaction.
    final emptied = await devA.call('trash.empty', {
      'operationId': EasyLedger.operationId(),
    });
    expect(emptied['purgedTransactions'], 1);
    expect((await devA.call('sync.run', {'credentialKey': keyA}))['conflictCount'], 0);
    expect((await devB.call('sync.run', {'credentialKey': keyB}))['conflictCount'], 0);
    expect((await devB.call('trash.list'))['totalCount'], 0);
    await expectLater(
      devB.call('transactions.detail', {'id': tx2['id']}),
      throwsA(isA<LedgerException>().having((e) => e.code, 'code', 'NOT_FOUND')),
    );
    expect((await devB.call('transactions.search'))['totalCount'], 2);
    expect((await devB.call('wallets.list'))['balance']['amount'], '975.00');
    expect((await devB.call('transactions.detail', {'id': tx3['id']}))['status'], 'posted');
    expect((await devB.call('transactions.detail', {'id': tx4['id']}))['status'], 'posted');

    // 5) wallets.purge syncs permanently too.
    final spare = await devA.call('wallets.save', {
      'operationId': EasyLedger.operationId(),
      'name': '待彻底清理钱包',
      'type': 'cash',
      'opening': {'currency': 'CNY', 'amount': '0.00'},
      'openingDate': '2026-12-01',
    });
    expect((await devA.call('sync.run', {'credentialKey': keyA}))['conflictCount'], 0);
    expect((await devB.call('sync.run', {'credentialKey': keyB}))['conflictCount'], 0);
    expect((await devB.call('wallets.detail', {'id': spare['id']}))['name'], '待彻底清理钱包');
    final deletedWallet = await devA.call('wallets.delete', {
      'operationId': EasyLedger.operationId(),
      'id': spare['id'],
      'expectedVersion': spare['version'],
    });
    expect((await devA.call('sync.run', {'credentialKey': keyA}))['conflictCount'], 0);
    expect((await devB.call('sync.run', {'credentialKey': keyB}))['conflictCount'], 0);
    expect(
      ((await devB.call('wallets.trash'))['items'] as List).any(
        (e) => (e as Map)['id'] == spare['id'],
      ),
      isTrue,
    );
    final purgeWallet = await devA.call('wallets.purge', {
      'operationId': EasyLedger.operationId(),
      'id': spare['id'],
      'expectedVersion': deletedWallet['version'],
    });
    expect(purgeWallet['purged'], true);
    expect((await devA.call('sync.run', {'credentialKey': keyA}))['conflictCount'], 0);
    expect((await devB.call('sync.run', {'credentialKey': keyB}))['conflictCount'], 0);
    expect(
      ((await devB.call('wallets.trash'))['items'] as List).any(
        (e) => (e as Map)['id'] == spare['id'],
      ),
      isFalse,
    );
    await expectLater(
      devB.call('wallets.detail', {'id': spare['id']}),
      throwsA(isA<LedgerException>().having((e) => e.code, 'code', 'NOT_FOUND')),
    );
  });

  test('operations.undo syncs single and batch transaction rollback to cloud and peer', () async {
    final bank = await devA.call('wallets.save', {
      'operationId': EasyLedger.operationId(),
      'name': '撤销同步卡',
      'type': 'bank',
      'opening': {'currency': 'CNY', 'amount': '500.00'},
      'openingDate': '2026-12-01',
    });
    final account = bank['accountId'] as String;
    final tx1 = await addTx(devA, account, '10.00', '撤销一');
    final tx2 = await addTx(devA, account, '20.00', '撤销二');

    const keyA = 'undo-key-device-a';
    const keyB = 'undo-key-device-b';
    final pvA = await devA.call('sync.bindPreview', {
      'serverUrl': server.baseUrl,
      'secret': masterSecret,
      'deviceName': 'Undo Dev A',
      'platform': 'windows',
    });
    await devA.call('sync.bindConfirm', {
      'serverUrl': server.baseUrl,
      'deviceId': pvA['deviceId'],
      'deviceName': 'Undo Dev A',
      'deviceToken': pvA['deviceToken'],
      'mode': 'upload_local',
      'credentialKey': keyA,
    });
    final pvB = await devB.call('sync.bindPreview', {
      'serverUrl': server.baseUrl,
      'secret': masterSecret,
      'deviceName': 'Undo Dev B',
      'platform': 'android',
    });
    await devB.call('sync.bindConfirm', {
      'serverUrl': server.baseUrl,
      'deviceId': pvB['deviceId'],
      'deviceName': 'Undo Dev B',
      'deviceToken': pvB['deviceToken'],
      'mode': 'use_remote',
      'credentialKey': keyB,
    });
    expect((await devB.call('wallets.list'))['balance']['amount'], '470.00');

    // Batch delete then undo: both devices recover exactly to posted state.
    final delPv = await devA.call('transactions.batchPreview', {
      'action': 'delete',
      'transactionIds': [tx1['id'], tx2['id']],
      'skipInapplicable': true,
    });
    final delCommit = await devA.call('transactions.batchCommit', {
      'operationId': EasyLedger.operationId(),
      'previewId': delPv['previewId'],
    });
    expect((await devA.call('sync.run', {'credentialKey': keyA}))['conflictCount'], 0);
    expect((await devB.call('sync.run', {'credentialKey': keyB}))['conflictCount'], 0);
    expect((await devB.call('transactions.search'))['totalCount'], 0);

    final undoBatch = await devA.call('operations.undo', {
      'operationId': EasyLedger.operationId(),
      'undoOperationId': delCommit['undoOperationId'],
    });
    expect(undoBatch['undone'], true);
    expect((await devA.call('sync.run', {'credentialKey': keyA}))['conflictCount'], 0);
    expect((await devB.call('sync.run', {'credentialKey': keyB}))['conflictCount'], 0);
    expect((await devB.call('transactions.search'))['totalCount'], 2);
    expect((await devB.call('wallets.list'))['balance']['amount'], '470.00');
    expect((await devB.call('transactions.detail', {'id': tx1['id']}))['status'], 'posted');

    // Single transaction delete then undo restore.
    final cur1 = await devA.call('transactions.detail', {'id': tx1['id']});
    final softDel = await devA.call('transactions.delete', {
      'operationId': EasyLedger.operationId(),
      'id': tx1['id'],
      'expectedVersion': cur1['version'],
    });
    expect((await devA.call('sync.run', {'credentialKey': keyA}))['conflictCount'], 0);
    expect((await devB.call('sync.run', {'credentialKey': keyB}))['conflictCount'], 0);
    expect((await devB.call('transactions.detail', {'id': tx1['id']}))['status'], 'deleted');

    final undoSingle = await devA.call('operations.undo', {
      'operationId': EasyLedger.operationId(),
      'undoOperationId': softDel['undoOperationId'],
    });
    expect(undoSingle['status'], 'posted');
    expect((await devA.call('sync.run', {'credentialKey': keyA}))['conflictCount'], 0);
    expect((await devB.call('sync.run', {'credentialKey': keyB}))['conflictCount'], 0);
    expect((await devB.call('transactions.detail', {'id': tx1['id']}))['status'], 'posted');
    expect((await devB.call('wallets.list'))['balance']['amount'], '470.00');

    // Purge then undo restores the transaction into trash on cloud + peer.
    final cur2 = await devA.call('transactions.detail', {'id': tx2['id']});
    await devA.call('transactions.delete', {
      'operationId': EasyLedger.operationId(),
      'id': tx2['id'],
      'expectedVersion': cur2['version'],
    });
    expect((await devA.call('sync.run', {'credentialKey': keyA}))['conflictCount'], 0);
    expect((await devB.call('sync.run', {'credentialKey': keyB}))['conflictCount'], 0);
    final deleted2 = await devA.call('transactions.detail', {'id': tx2['id']});
    final purge2 = await devA.call('transactions.purge', {
      'operationId': EasyLedger.operationId(),
      'id': tx2['id'],
      'expectedVersion': deleted2['version'],
    });
    expect((await devA.call('sync.run', {'credentialKey': keyA}))['conflictCount'], 0);
    expect((await devB.call('sync.run', {'credentialKey': keyB}))['conflictCount'], 0);
    await expectLater(
      devB.call('transactions.detail', {'id': tx2['id']}),
      throwsA(isA<LedgerException>().having((e) => e.code, 'code', 'NOT_FOUND')),
    );
    final undoPurge = await devA.call('operations.undo', {
      'operationId': EasyLedger.operationId(),
      'undoOperationId': purge2['undoOperationId'],
    });
    expect(undoPurge['undone'], true);
    expect((await devA.call('sync.run', {'credentialKey': keyA}))['conflictCount'], 0);
    expect((await devB.call('sync.run', {'credentialKey': keyB}))['conflictCount'], 0);
    expect((await devB.call('transactions.detail', {'id': tx2['id']}))['status'], 'deleted');
    expect(
      ((await devB.call('trash.list'))['items'] as List).any(
        (e) => (e as Map)['id'] == tx2['id'],
      ),
      isTrue,
    );
    expect((await devB.call('wallets.list'))['balance']['amount'], '490.00');
  });

  test('cloud scheduler posting and offline local syncDue dedupe to one transaction', () async {
    final tmp = Directory.systemTemp.createTempSync('el-sync-dedupe-');
    final srv = EasyLedgerSyncServer(
      dataDir: p.join(tmp.path, 'vps'),
      masterSecret: 'dedupe-secret-1234',
      fixedToday: '2026-12-21',
    );
    await srv.start(host: '127.0.0.1', port: 0);
    final deviceA = await EasyLedger.open(
      path: p.join(tmp.path, 'device_a.sqlite'),
      today: '2026-12-21',
    );
    final deviceB = await EasyLedger.open(
      path: p.join(tmp.path, 'device_b.sqlite'),
      today: '2026-12-21',
    );
    addTearDown(() async {
      await deviceA.close();
      await deviceB.close();
      await srv.close();
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    final bank = await deviceA.call('wallets.save', {
      'operationId': EasyLedger.operationId(),
      'name': '定投卡',
      'type': 'bank',
      'opening': {'currency': 'CNY', 'amount': '1000.00'},
      'openingDate': '2026-12-01',
    });
    await deviceA.call('schedules.save', {
      'operationId': EasyLedger.operationId(),
      'name': '云端定投',
      'startDate': '2026-12-21',
      'mode': 'auto_post',
      'rule': {'frequency': 'monthly', 'interval': 1, 'dayOfMonth': 21},
      'draft': {
        'type': 'expense',
        'fromAccountId': bank['accountId'],
        'categoryId': 'cat_service',
        'paid': {'currency': 'CNY', 'amount': '15.00'},
        'ledgerId': 'ledger_daily',
      },
    });

    const keyA = 'dedupe-key-device-a';
    const keyB = 'dedupe-key-device-b';
    final pvA = await deviceA.call('sync.bindPreview', {
      'serverUrl': srv.baseUrl,
      'secret': 'dedupe-secret-1234',
      'deviceName': 'Dedupe Dev A',
      'platform': 'windows',
    });
    await deviceA.call('sync.bindConfirm', {
      'serverUrl': srv.baseUrl,
      'deviceId': pvA['deviceId'],
      'deviceName': 'Dedupe Dev A',
      'deviceToken': pvA['deviceToken'],
      'mode': 'upload_local',
      'credentialKey': keyA,
    });
    final pvB = await deviceB.call('sync.bindPreview', {
      'serverUrl': srv.baseUrl,
      'secret': 'dedupe-secret-1234',
      'deviceName': 'Dedupe Dev B',
      'platform': 'android',
    });
    await deviceB.call('sync.bindConfirm', {
      'serverUrl': srv.baseUrl,
      'deviceId': pvB['deviceId'],
      'deviceName': 'Dedupe Dev B',
      'deviceToken': pvB['deviceToken'],
      'mode': 'use_remote',
      'credentialKey': keyB,
    });

    // 1) Cloud scheduler posts the 2026-12-21 occurrence first.
    final schedulerRes = await deviceA.call('sync.scheduler.configure', {
      'credentialKey': keyA,
      'enabled': true,
      'takeoverDate': '2026-12-21',
      'runNow': true,
      'asOfDate': '2026-12-21',
    });
    expect(schedulerRes['lastRun']['postedCount'], 1);

    // Device B pulls the cloud result and records the authoritative tx id.
    expect((await deviceB.call('sync.run', {'credentialKey': keyB}))['conflictCount'], 0);
    final cloudPage = await deviceB.call('transactions.search');
    expect(cloudPage['totalCount'], 1);
    final txCloudId = ((cloudPage['items'] as List).single as Map)['id'] as String;

    // 2) Device A is still offline/unpulled and locally posts the same occurrence.
    final localDue = await deviceA.call('schedules.syncDue', {
      'operationId': EasyLedger.operationId(),
      'asOfDate': '2026-12-21',
    });
    expect(localDue['postedCount'], 1);
    final localTxId = ((localDue['posted'] as List).single as Map)['transactionId'] as String;
    expect(localTxId, isNot(txCloudId));

    // 3) Device A pushes its conflicting duplicate snapshot; cloud must drop the duplicate tx.
    final syncA = await deviceA.call('sync.run', {'credentialKey': keyA});
    expect(syncA['conflictCount'], 0);
    final syncB = await deviceB.call('sync.run', {'credentialKey': keyB});
    expect(syncB['conflictCount'], 0);

    // 4) Cloud, A and B all keep exactly one transaction: the cloud tx.
    for (final device in [deviceA, deviceB]) {
      final page = await device.call('transactions.search');
      expect(page['totalCount'], 1);
      expect(((page['items'] as List).single as Map)['id'], txCloudId);
      expect((await device.call('wallets.list'))['balance']['amount'], '985.00');
      final detail = await device.call('transactions.detail', {'id': txCloudId});
      expect((detail['draft'] as Map)['note'], '云端定投');
      expect(detail['displayTitle'], '云端定投');
      await expectLater(
        device.call('transactions.detail', {'id': localTxId}),
        throwsA(isA<LedgerException>().having((e) => e.code, 'code', 'NOT_FOUND')),
      );
    }
  });

  test('pending create, update, cancel/reopen, settle and undo sync cleanly without resurrecting settled items', () async {
    final bank = await devA.call('wallets.save', {
      'operationId': EasyLedger.operationId(),
      'name': '招行主卡',
      'type': 'bank',
      'opening': {'currency': 'CNY', 'amount': '1000.00'},
      'openingDate': '2026-12-01',
    });
    final account = bank['accountId'] as String;

    // 1) Pending order created BEFORE sync bind (same ID on both devices after bootstrap)
    final preBindPending = await devA.call('pending.create', {
      'operationId': EasyLedger.operationId(),
      'fromAccountId': account,
      'categoryId': 'cat_food',
      'orderedAt': '2026-12-18T12:00:00+08:00',
      'estimatedPaid': {'currency': 'CNY', 'amount': '60.00'},
      'note': '绑定前待扣款',
    });
    final preId = preBindPending['id'] as String;

    const keyA = 'pending-key-device-a';
    const keyB = 'pending-key-device-b';
    final pvA = await devA.call('sync.bindPreview', {
      'serverUrl': server.baseUrl,
      'secret': masterSecret,
      'deviceName': 'Pending Dev A',
      'platform': 'windows',
    });
    await devA.call('sync.bindConfirm', {
      'serverUrl': server.baseUrl,
      'deviceId': pvA['deviceId'],
      'deviceName': 'Pending Dev A',
      'deviceToken': pvA['deviceToken'],
      'mode': 'upload_local',
      'credentialKey': keyA,
    });
    final pvB = await devB.call('sync.bindPreview', {
      'serverUrl': server.baseUrl,
      'secret': masterSecret,
      'deviceName': 'Pending Dev B',
      'platform': 'android',
    });
    await devB.call('sync.bindConfirm', {
      'serverUrl': server.baseUrl,
      'deviceId': pvB['deviceId'],
      'deviceName': 'Pending Dev B',
      'deviceToken': pvB['deviceToken'],
      'mode': 'use_remote',
      'credentialKey': keyB,
    });

    // Settle pre-bind pending on Device A -> sync -> MUST disappear from pending list on BOTH devices!
    final prePv = await devA.call('pending.previewSettlement', {
      'id': preId,
      'expectedVersion': 1,
      'settledAt': '2026-12-19T10:00:00+08:00',
      'paid': {'currency': 'CNY', 'amount': '62.00'},
    });
    final preSettled = await devA.call('pending.settle', {
      'id': preId,
      'expectedVersion': 1,
      'previewId': prePv['previewId'],
      'operationId': EasyLedger.operationId(),
    });
    expect(preSettled['pending']['status'], 'settled');
    expect((await devA.call('sync.run', {'credentialKey': keyA}))['conflictCount'], 0);
    expect((await devB.call('sync.run', {'credentialKey': keyB}))['conflictCount'], 0);

    for (final d in [devA, devB]) {
      expect((await d.call('pending.list', {'status': 'pending'}))['totalCount'], 0);
      expect((await d.call('pending.list', {'status': 'settled'}))['totalCount'], 1);
      expect((await d.call('pending.summary'))['pendingCount'], 0);
      expect((await d.call('wallets.list'))['balance']['amount'], '938.00');
      expect((await d.call('wallets.list'))['pendingCount'], 0);
    }

    // 2) Pending order created AFTER sync bind (foreign currency USD using local manual rate)
    await devA.call('rates.save', {
      'operationId': EasyLedger.operationId(),
      'code': 'USD',
      'date': '2026-12-19',
      'rate': '7.20',
    });
    final postBindPending = await devA.call('pending.create', {
      'operationId': EasyLedger.operationId(),
      'fromAccountId': account,
      'categoryId': 'cat_food',
      'orderedAt': '2026-12-19T11:00:00+08:00',
      'originalMoney': {'currency': 'USD', 'amount': '10.00'},
      'note': '外币待扣款',
    });
    final postId = postBindPending['id'] as String;
    expect(postBindPending['estimatedPaid']['amount'], '72.00');

    expect((await devA.call('sync.run', {'credentialKey': keyA}))['conflictCount'], 0);
    expect((await devB.call('sync.run', {'credentialKey': keyB}))['conflictCount'], 0);

    // Device B must receive the EXACT same ID and estimate without duplicates!
    final listB1 = await devB.call('pending.list', {'status': 'pending'});
    expect(listB1['totalCount'], 1);
    final itemB1 = (listB1['items'] as List).single as Map;
    expect(itemB1['id'], postId);
    expect(itemB1['estimatedPaid']['amount'], '72.00');

    // Update, cancel, reopen on Device A -> sync cleanly to Device B
    final updated = await devA.call('pending.update', {
      'operationId': EasyLedger.operationId(),
      'id': postId,
      'expectedVersion': 1,
      'note': '外币待扣款-已改备注',
    });
    final cancelled = await devA.call('pending.cancel', {
      'operationId': EasyLedger.operationId(),
      'id': postId,
      'expectedVersion': updated['version'],
    });
    final reopened = await devA.call('pending.reopen', {
      'operationId': EasyLedger.operationId(),
      'id': postId,
      'expectedVersion': cancelled['version'],
    });
    expect((await devA.call('sync.run', {'credentialKey': keyA}))['conflictCount'], 0);
    expect((await devB.call('sync.run', {'credentialKey': keyB}))['conflictCount'], 0);

    final detailB = await devB.call('pending.detail', {'id': postId});
    expect(detailB['status'], 'pending');
    expect(detailB['note'], '外币待扣款-已改备注');

    // 3) Settle post-bind pending on Device A -> sync -> MUST disappear from pending list on BOTH devices!
    final postPv = await devA.call('pending.previewSettlement', {
      'id': postId,
      'expectedVersion': reopened['version'],
      'settledAt': '2026-12-19T14:00:00+08:00',
      'paid': {'currency': 'CNY', 'amount': '73.50'},
    });
    final postSettled = await devA.call('pending.settle', {
      'id': postId,
      'expectedVersion': reopened['version'],
      'previewId': postPv['previewId'],
      'operationId': EasyLedger.operationId(),
    });
    expect((await devA.call('sync.run', {'credentialKey': keyA}))['conflictCount'], 0);
    expect((await devB.call('sync.run', {'credentialKey': keyB}))['conflictCount'], 0);

    for (final d in [devA, devB]) {
      expect((await d.call('pending.list', {'status': 'pending'}))['totalCount'], 0);
      expect((await d.call('pending.list', {'status': 'settled'}))['totalCount'], 2);
      expect((await d.call('pending.summary'))['pendingCount'], 0);
      expect((await d.call('wallets.list'))['balance']['amount'], '864.50');
    }

    // 4) Undo settlement on Device A -> sync -> returns to pending on BOTH devices -> settle again -> settled on BOTH!
    await devA.call('operations.undo', {
      'operationId': EasyLedger.operationId(),
      'undoOperationId': postSettled['undoOperationId'],
    });
    expect((await devA.call('sync.run', {'credentialKey': keyA}))['conflictCount'], 0);
    expect((await devB.call('sync.run', {'credentialKey': keyB}))['conflictCount'], 0);

    for (final d in [devA, devB]) {
      expect((await d.call('pending.list', {'status': 'pending'}))['totalCount'], 1);
      expect((await d.call('wallets.list'))['balance']['amount'], '938.00');
    }

    final restoredA = await devA.call('pending.detail', {'id': postId});
    final rePv = await devA.call('pending.previewSettlement', {
      'id': postId,
      'expectedVersion': restoredA['version'],
      'settledAt': '2026-12-19T15:00:00+08:00',
      'paid': {'currency': 'CNY', 'amount': '71.00'},
    });
    await devA.call('pending.settle', {
      'id': postId,
      'expectedVersion': restoredA['version'],
      'previewId': rePv['previewId'],
      'operationId': EasyLedger.operationId(),
    });
    expect((await devA.call('sync.run', {'credentialKey': keyA}))['conflictCount'], 0);
    expect((await devB.call('sync.run', {'credentialKey': keyB}))['conflictCount'], 0);

    for (final d in [devA, devB]) {
      expect((await d.call('pending.list', {'status': 'pending'}))['totalCount'], 0);
      expect((await d.call('pending.list', {'status': 'settled'}))['totalCount'], 2);
      expect((await d.call('wallets.list'))['balance']['amount'], '867.00');
    }
  });

  test('import.rollback, occurrence execute/skip/match, undo purge pockets/pending, setLinkAll, non-tx conflict & timezone replay sync cleanly', () async {
    final bank = await devA.call('wallets.save', {
      'operationId': EasyLedger.operationId(),
      'name': '招行主卡',
      'type': 'bank',
      'opening': {'currency': 'CNY', 'amount': '1000.00'},
      'openingDate': '2026-12-01',
    });
    final account = bank['accountId'] as String;
    final baseTx = await addTx(devA, account, '50.00', '原有消费');

    const keyA = 'audit-key-a';
    const keyB = 'audit-key-b';
    final pvA = await devA.call('sync.bindPreview', {
      'serverUrl': server.baseUrl,
      'secret': masterSecret,
      'deviceName': 'Audit Dev A',
      'platform': 'windows',
    });
    await devA.call('sync.bindConfirm', {
      'serverUrl': server.baseUrl,
      'deviceId': pvA['deviceId'],
      'deviceName': 'Audit Dev A',
      'deviceToken': pvA['deviceToken'],
      'mode': 'upload_local',
      'credentialKey': keyA,
    });
    final pvB = await devB.call('sync.bindPreview', {
      'serverUrl': server.baseUrl,
      'secret': masterSecret,
      'deviceName': 'Audit Dev B',
      'platform': 'android',
    });
    await devB.call('sync.bindConfirm', {
      'serverUrl': server.baseUrl,
      'deviceId': pvB['deviceId'],
      'deviceName': 'Audit Dev B',
      'deviceToken': pvB['deviceToken'],
      'mode': 'use_remote',
      'credentialKey': keyB,
    });

    // 1) import.commitCsv -> sync -> import.rollback -> sync -> MUST NOT resurrect!
    const csv = '''date,type,amount,accountId,categoryId,note
2026-12-18,expense,25.00,招行主卡,cat_food,导入餐费1
2026-12-18,expense,15.00,招行主卡,cat_food,导入餐费2
''';
    final impPv = await devA.call('import.previewCsv', {'csv': csv});
    expect(impPv['canCommit'], true);
    final impCommit = await devA.call('import.commitCsv', {
      'operationId': EasyLedger.operationId(),
      'previewId': impPv['previewId'],
    });
    expect((await devA.call('sync.run', {'credentialKey': keyA}))['conflictCount'], 0);
    expect((await devB.call('sync.run', {'credentialKey': keyB}))['conflictCount'], 0);
    expect((await devB.call('transactions.search'))['totalCount'], 3);
    expect((await devB.call('wallets.list'))['balance']['amount'], '910.00');

    await devA.call('import.rollback', {
      'operationId': EasyLedger.operationId(),
      'importOperationId': impCommit['importOperationId'],
    });
    expect((await devA.call('sync.run', {'credentialKey': keyA}))['conflictCount'], 0);
    expect((await devB.call('sync.run', {'credentialKey': keyB}))['conflictCount'], 0);
    for (final d in [devA, devB]) {
      expect((await d.call('transactions.search'))['totalCount'], 1);
      expect((await d.call('wallets.list'))['balance']['amount'], '950.00');
    }

    // 2) schedules.execute / schedules.skip / schedules.pause / schedules.resume sync cleanly
    final sch = await devA.call('schedules.save', {
      'operationId': EasyLedger.operationId(),
      'name': '每日咖啡',
      'startDate': '2026-12-18',
      'mode': 'pending_confirmation',
      'rule': {'frequency': 'daily', 'interval': 1},
      'draft': {
        'type': 'expense',
        'fromAccountId': account,
        'categoryId': 'cat_food',
        'paid': {'currency': 'CNY', 'amount': '20.00'},
        'ledgerId': 'ledger_daily',
      },
    });
    await devA.call('schedules.syncDue', {
      'operationId': EasyLedger.operationId(),
      'asOfDate': '2026-12-19',
    });
    expect((await devA.call('sync.run', {'credentialKey': keyA}))['conflictCount'], 0);
    expect((await devB.call('sync.run', {'credentialKey': keyB}))['conflictCount'], 0);

    final occsA = ((await devA.call('schedules.occurrences', {
      'scheduleId': sch['id'],
      'startDate': '2026-12-18',
      'endDateExclusive': '2026-12-20',
    }))['items'] as List).cast<Map>();
    expect(occsA.length, 2);
    final occ18 = occsA.firstWhere((o) => o['scheduledDate'] == '2026-12-18');
    final occ19 = occsA.firstWhere((o) => o['scheduledDate'] == '2026-12-19');

    await devA.call('schedules.execute', {
      'operationId': EasyLedger.operationId(),
      'occurrenceId': occ18['occurrenceId'],
      'expectedVersion': occ18['version'],
    });
    await devA.call('schedules.skip', {
      'operationId': EasyLedger.operationId(),
      'occurrenceId': occ19['occurrenceId'],
      'expectedVersion': occ19['version'],
    });
    expect((await devA.call('sync.run', {'credentialKey': keyA}))['conflictCount'], 0);
    expect((await devB.call('sync.run', {'credentialKey': keyB}))['conflictCount'], 0);

    for (final d in [devA, devB]) {
      final list = ((await d.call('schedules.occurrences', {
        'scheduleId': sch['id'],
        'startDate': '2026-12-18',
        'endDateExclusive': '2026-12-20',
      }))['items'] as List).cast<Map>();
      expect(list.firstWhere((o) => o['scheduledDate'] == '2026-12-18')['status'], 'posted');
      expect(list.firstWhere((o) => o['scheduledDate'] == '2026-12-19')['status'], 'skipped');
      expect((await d.call('wallets.list'))['balance']['amount'], '930.00');
    }

    // 3) Undo wallets.purge restores foreign wallet_pockets across devices
    final fxWallet = await devA.call('wallets.save', {
      'operationId': EasyLedger.operationId(),
      'name': '多币卡',
      'type': 'bank',
      'opening': {'currency': 'CNY', 'amount': '0.00'},
      'openingDate': '2026-12-01',
    });
    final fxWithUsd = await devA.call('wallets.savePocket', {
      'operationId': EasyLedger.operationId(),
      'walletId': fxWallet['id'],
      'expectedVersion': fxWallet['version'],
      'currency': 'USD',
      'opening': '100.00',
      'openingDate': '2026-12-01',
    });
    expect((await devA.call('sync.run', {'credentialKey': keyA}))['conflictCount'], 0);
    expect((await devB.call('sync.run', {'credentialKey': keyB}))['conflictCount'], 0);

    final delW = await devA.call('wallets.delete', {
      'operationId': EasyLedger.operationId(),
      'id': fxWallet['id'],
      'expectedVersion': fxWithUsd['version'],
    });
    final purgeW = await devA.call('wallets.purge', {
      'operationId': EasyLedger.operationId(),
      'id': fxWallet['id'],
      'expectedVersion': delW['version'],
    });
    await devA.call('operations.undo', {
      'operationId': EasyLedger.operationId(),
      'undoOperationId': purgeW['undoOperationId'],
    });
    expect((await devA.call('sync.run', {'credentialKey': keyA}))['conflictCount'], 0);
    expect((await devB.call('sync.run', {'credentialKey': keyB}))['conflictCount'], 0);
    final restoredWalletB = await devB.call('wallets.detail', {'id': fxWallet['id']});
    final pocketsB = (restoredWalletB['pockets'] as List).cast<Map>();
    expect(pocketsB.any((pk) => pk['currency'] == 'USD' && pk['balance']['amount'] == '100.00'), true);

    // 4) Undo transactions.purge on a settled-pending tx restores the pending row across devices
    final pend = await devA.call('pending.create', {
      'operationId': EasyLedger.operationId(),
      'fromAccountId': account,
      'categoryId': 'cat_food',
      'orderedAt': '2026-12-19T08:00:00+08:00',
      'estimatedPaid': {'currency': 'CNY', 'amount': '30.00'},
      'note': '实扣后清理再撤销',
    });
    final pPv = await devA.call('pending.previewSettlement', {
      'id': pend['id'],
      'expectedVersion': 1,
      'settledAt': '2026-12-19T09:00:00+08:00',
      'paid': {'currency': 'CNY', 'amount': '30.00'},
    });
    final settledTx = await devA.call('pending.settle', {
      'id': pend['id'],
      'expectedVersion': 1,
      'previewId': pPv['previewId'],
      'operationId': EasyLedger.operationId(),
    });
    final delTx = await devA.call('transactions.delete', {
      'operationId': EasyLedger.operationId(),
      'id': settledTx['id'],
      'expectedVersion': settledTx['version'],
    });
    final purgeTx = await devA.call('transactions.purge', {
      'operationId': EasyLedger.operationId(),
      'id': settledTx['id'],
      'expectedVersion': delTx['version'],
    });
    await devA.call('operations.undo', {
      'operationId': EasyLedger.operationId(),
      'undoOperationId': purgeTx['undoOperationId'],
    });
    expect((await devA.call('sync.run', {'credentialKey': keyA}))['conflictCount'], 0);
    expect((await devB.call('sync.run', {'credentialKey': keyB}))['conflictCount'], 0);
    final settledPendingB = await devB.call('pending.detail', {'id': pend['id']});
    expect(settledPendingB['status'], 'settled');
    expect(settledPendingB['transactionId'], pend['id']);

    // 5) ledgers.setLinkAll syncs exact affected IDs cleanly with concurrent writes
    final ledger2 = await devA.call('ledgers.save', {
      'operationId': EasyLedger.operationId(),
      'name': '旅行账本',
    });
    expect((await devA.call('sync.run', {'credentialKey': keyA}))['conflictCount'], 0);
    expect((await devB.call('sync.run', {'credentialKey': keyB}))['conflictCount'], 0);

    await devA.call('ledgers.setLinkAll', {
      'operationId': EasyLedger.operationId(),
      'sourceLedgerId': 'ledger_daily',
      'targetLedgerId': ledger2['id'],
      'linked': true,
    });
    final concTxB = await addTx(devB, account, '10.00', '并发新增不关联');
    expect((await devA.call('sync.run', {'credentialKey': keyA}))['conflictCount'], 0);
    expect((await devB.call('sync.run', {'credentialKey': keyB}))['conflictCount'], 0);
    expect((await devA.call('sync.run', {'credentialKey': keyA}))['conflictCount'], 0);

    final baseDetailB = await devB.call('transactions.detail', {'id': baseTx['id']});
    expect((baseDetailB['linkedLedgerIds'] as List), contains(ledger2['id']));
    final concDetailA = await devA.call('transactions.detail', {'id': concTxB['id']});
    expect((concDetailA['linkedLedgerIds'] as List), isEmpty);

    // 6) Non-transaction conflict resolution (wallet keep_local pushes override to server & other device)
    final wA0 = await devA.call('wallets.detail', {'id': bank['id']});
    final wB0 = await devB.call('wallets.detail', {'id': bank['id']});
    await devA.call('wallets.save', {
      'operationId': EasyLedger.operationId(),
      'id': bank['id'],
      'expectedVersion': wA0['version'],
      'name': '招行A改名',
    });
    await devB.call('wallets.save', {
      'operationId': EasyLedger.operationId(),
      'id': bank['id'],
      'expectedVersion': wB0['version'],
      'name': '招行B改名',
    });
    expect((await devA.call('sync.run', {'credentialKey': keyA}))['conflictCount'], 0);
    final conflictSyncB = await devB.call('sync.run', {'credentialKey': keyB});
    expect(conflictSyncB['conflictCount'], 1);
    final conflictsB = ((await devB.call('sync.conflicts.list'))['items'] as List).cast<Map>();
    expect(conflictsB.length, 1);
    await expectLater(
      devB.call('sync.conflicts.resolve', {
        'conflictId': conflictsB.single['id'],
        'resolution': 'keep_both',
      }),
      throwsA(isA<LedgerException>().having((e) => e.code, 'code', 'NOT_EDITABLE')),
    );
    await devB.call('sync.conflicts.resolve', {
      'conflictId': conflictsB.single['id'],
      'resolution': 'keep_local',
    });
    expect((await devB.call('sync.run', {'credentialKey': keyB}))['conflictCount'], 0);
    expect((await devA.call('sync.run', {'credentialKey': keyA}))['conflictCount'], 0);
    expect((await devA.call('wallets.detail', {'id': bank['id']}))['name'], '招行B改名');
    expect((await devB.call('wallets.detail', {'id': bank['id']}))['name'], '招行B改名');

    // 7) Archived category + client date ahead of server today replay cleanly
    final tempCat = await devA.call('categories.save', {
      'operationId': EasyLedger.operationId(),
      'name': '临时分类',
      'kind': 'expense',
    });
    expect((await devA.call('sync.run', {'credentialKey': keyA}))['conflictCount'], 0);
    expect((await devB.call('sync.run', {'credentialKey': keyB}))['conflictCount'], 0);

    // Device B archives category while Device A (ahead by 1 day) records an expense in it
    await devB.call('categories.archive', {
      'operationId': EasyLedger.operationId(),
      'id': tempCat['id'],
      'expectedVersion': tempCat['version'],
      'archived': true,
    });
    expect((await devB.call('sync.run', {'credentialKey': keyB}))['conflictCount'], 0);

    final devAhead = await EasyLedger.open(
      path: p.join(tempDir.path, 'device_ahead.sqlite'),
      today: '2026-12-20',
    );
    addTearDown(devAhead.close);
    final pvAhead = await devAhead.call('sync.bindPreview', {
      'serverUrl': server.baseUrl,
      'secret': masterSecret,
      'deviceName': 'Ahead TZ Dev',
      'platform': 'android',
    });
    await devAhead.call('sync.bindConfirm', {
      'serverUrl': server.baseUrl,
      'deviceId': pvAhead['deviceId'],
      'deviceName': 'Ahead TZ Dev',
      'deviceToken': pvAhead['deviceToken'],
      'mode': 'use_remote',
      'credentialKey': 'ahead-key',
    });
    // Offline expense on devA using archived cat, and expense on devAhead dated 2026-12-20 (server today is 2026-12-19)
    await addTx(devA, account, '12.00', '离线归档分类消费', categoryId: tempCat['id'] as String);
    final pvTomorrow = await devAhead.call('transactions.preview', {
      'type': 'expense',
      'fromAccountId': account,
      'categoryId': 'cat_food',
      'paid': {'currency': 'CNY', 'amount': '8.00'},
      'occurredAt': '2026-12-20T01:00:00+09:00',
      'ledgerId': 'ledger_daily',
      'note': '快时区凌晨消费',
    });
    await devAhead.call('transactions.commit', {
      'operationId': EasyLedger.operationId(),
      'previewId': pvTomorrow['previewId'],
    });
    expect((await devA.call('sync.run', {'credentialKey': keyA}))['conflictCount'], 0);
    expect((await devAhead.call('sync.run', {'credentialKey': 'ahead-key'}))['conflictCount'], 0);
    expect((await devB.call('sync.run', {'credentialKey': keyB}))['conflictCount'], 0);
    expect((await devB.call('wallets.list'))['balance']['amount'], '900.00');
  });
}
