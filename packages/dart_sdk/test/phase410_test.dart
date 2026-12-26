import 'package:easy_ledger/easy_ledger.dart';
import 'package:test/test.dart';
import 'ledger_test.dart' show m, writeArgs, error;

void main() {
  late EasyLedger db;
  late Json bank;
  late Json subBase;
  Future<Json> write(String method, Json args) =>
      db.call(method, writeArgs(args));
  setUp(() async {
    db = await EasyLedger.mock(today: '2026-12-19', seeded: false);
    bank = await write('wallets.save', {
      'name': '银行卡',
      'type': 'bank',
      'opening': m('1000'),
      'openingDate': '2025-01-01',
    });
    subBase = {
      'name': '服务',
      'price': {'currency': 'CNY', 'amount': '10'},
      'startDate': '2026-12-19',
      'fromAccountId': bank['accountId'],
      'categoryId': 'cat_service',
    };
  });

  tearDown(() async {
    await db.close();
  });

  test('v0.4.10: zero-price, lifetime, prepaid account and unlinked subscriptions', () async {
    // Zero-price CNY subscription defaults to remind_only and zero expected spend.
    final free = await write('subscriptions.save', {
      ...subBase,
      'name': '免费套餐',
      'price': {'currency': 'CNY', 'amount': '0'},
    });
    expect(free['price']['amount'], '0');
    expect(free['mode'], 'remind_only');

    // Foreign zero-price subscription does not report missing FX rate.
    final freeUsd = await write('subscriptions.save', {
      ...subBase,
      'name': '免费美元套餐',
      'price': {'currency': 'USD', 'amount': '0'},
      'startDate': '2026-12-20',
    });
    expect(freeUsd['price']['currency'], 'USD');
    final summary = await db.call('subscriptions.summary');
    expect(summary['monthlyExpected'], m('0.00'));
    expect(summary['annualExpected'], m('0.00'));
    expect(summary['unconvertedCount'], 0);
    expect(summary['monthlyUnconvertedCount'], 0);

    // Lifetime / one-time subscription uses single occurrence and is excluded from recurring estimates.
    final lifetime = await write('subscriptions.save', {
      ...subBase,
      'name': '买断软件',
      'price': {'currency': 'CNY', 'amount': '300'},
      'lifetime': true,
      'billingCycle': 'lifetime',
    });
    expect(lifetime['lifetime'], true);
    expect(lifetime['billingCycle'], 'lifetime');
    expect((lifetime['rule'] as Map)['count'], 1);
    final lifetimeSchedule = await db.call('schedules.detail', {
      'id': lifetime['scheduleId'],
    });
    expect((lifetimeSchedule['rule'] as Map)['count'], 1);
    final summaryAfterLifetime = await db.call('subscriptions.summary');
    expect(summaryAfterLifetime['annualExpected'], m('0.00'));

    // Prepaid account is allowed and automatically generates prepaid_purchase drafts.
    final prepaid = await write('wallets.save', {
      'name': '预付余额账户',
      'type': 'custom',
      'prepaid': true,
      'opening': m('0'),
      'openingDate': '2025-01-01',
    });
    final prepaidSub = await write('subscriptions.save', {
      ...subBase,
      'name': '预付扣款',
      'price': {'currency': 'CNY', 'amount': '12'},
      'fromAccountId': prepaid['accountId'],
    });
    expect(prepaidSub['fromAccountId'], prepaid['accountId']);
    final prepaidSchedule = await db.call('schedules.detail', {
      'id': prepaidSub['scheduleId'],
    });
    expect((prepaidSchedule['draft'] as Map)['type'], 'prepaid_purchase');
    final prepaidOcc = (prepaidSub['nextChargeDate'] != null)
        ? (await db.call('subscriptions.detail', {'id': prepaidSub['id']}))['upcoming'] as List
        : const [];
    if (prepaidOcc.isNotEmpty) {
      expect(((prepaidOcc.first as Map)['draft'] as Map)['type'], 'prepaid_purchase');
    }

    // Subscription without linked account is allowed.
    final unlinked = await write('subscriptions.save', {
      ...subBase,
      'name': '无账户订阅',
      'price': {'currency': 'CNY', 'amount': '5'},
      'fromAccountId': null,
    });
    expect(unlinked['fromAccountId'], isNull);
    final unlinkedSchedule = await db.call('schedules.detail', {
      'id': unlinked['scheduleId'],
    });
    expect((unlinkedSchedule['draft'] as Map).containsKey('fromAccountId'), false);
  });

  test('v0.4.10: Calends subscription CSV preview/commit/export round-trip', () async {
    for (final code in ['USD', 'EUR', 'JPY', 'GBP', 'HKD']) {
      await write('currencies.remove', {'code': code});
    }
    final csv = '\uFEFFName,Currency,Price,Category,Cycle,Starts,Ends,Tags,Payment Account,URL,Notes\r\n'
        'Free Plan,USD,0,数字服务,Monthly,2026-01-15,,free,银行卡,https://free.example,\r\n'
        'Quarterly VPN,EUR,9.99,不存在的分类,Every 3 months,2026-02-01,,工作; VPN,Unknown Wallet,https://vpn.example,季度订阅\r\n'
        'Triennial Plan,TRY,1200,数字服务,Every 3 years,2025-03-01,,"a, b",,,,\r\n'
        'Lifetime App,CAD,49.99,数字服务,Lifetime,2025-05-01,,,银行卡,,\r\n'
        'Old Sub,GBP,5.00,数字服务,Monthly,2024-01-01,2025-01-01,,银行卡,,\r\n'
        'JPY Service,HKD,88,数字服务,Monthly,2026-12-01,,,银行卡,,\r\n'
        'PHP Service,JPY,500,数字服务,Quarterly,2026-11-01,,,银行卡,,\r\n'
        'PHP Daily,PHP,10,数字服务,Every 2 weeks,2026-12-01,,,银行卡,,\r\n'
        'Dup,CNY,8,数字服务,Monthly,2026-12-19,,,银行卡,,\r\n'
        'Dup,CNY,8,数字服务,Monthly,2026-12-19,,,银行卡,,\r\n'
        'Bad Cycle,CNY,8,数字服务,Fortnightly,2026-12-19,,,银行卡,,\r\n';

    final preview = await db.call('subscriptions.importCsvPreview', {'csv': csv});
    expect(preview['canCommit'], true);
    expect(preview['totalCount'], 10);
    expect(preview['expiredCount'], 1);
    expect(preview['freeCount'], 1);
    expect(preview['activeCount'], 9);
    expect(preview['duplicateNames'], contains('Dup'));
    expect(preview['errors'], hasLength(1));
    expect(preview['errors'][0]['row'], 12);
    expect(
      (preview['missingCurrencies'] as List).cast<String>(),
      containsAll(['USD', 'EUR', 'TRY', 'CAD', 'GBP', 'HKD', 'JPY', 'PHP']),
    );
    expect(preview['missingWallets'], contains('Unknown Wallet'));
    expect(preview['missingCategories'], contains('不存在的分类'));
    final rows = (preview['rows'] as List).cast<Map>();
    final quarterly = rows.firstWhere((r) => r['name'] == 'Quarterly VPN');
    expect(quarterly['frequency'], 'monthly');
    expect(quarterly['interval'], 3);
    expect((quarterly['nextChargeDate'] as String).compareTo('2026-12-19') >= 0, true);
    expect(quarterly['status'], 'active');
    final triennial = rows.firstWhere((r) => r['name'] == 'Triennial Plan');
    expect(triennial['frequency'], 'yearly');
    expect(triennial['interval'], 3);
    final lifetimeRow = rows.firstWhere((r) => r['name'] == 'Lifetime App');
    expect(lifetimeRow['lifetime'], true);
    final expiredRow = rows.firstWhere((r) => r['name'] == 'Old Sub');
    expect(expiredRow['status'], 'expired');
    final pastActive = rows.firstWhere((r) => r['name'] == 'Free Plan');
    expect((pastActive['nextChargeDate'] as String).compareTo('2026-12-19') >= 0, true);

    final commit = await write('subscriptions.importCsvCommit', {
      'previewId': preview['previewId'],
      'enableMissingCurrencies': true,
      'createMissingCategories': true,
      'walletMapping': {'Unknown Wallet': bank['accountId']},
      'includeExpired': true,
    });
    expect(commit['importedCount'], 10);
    expect(
      (commit['currenciesAdded'] as List).cast<String>(),
      containsAll(['USD', 'EUR', 'TRY', 'CAD', 'GBP', 'HKD', 'JPY', 'PHP']),
    );
    expect(commit['categoriesCreated'], contains('不存在的分类'));
    expect(commit['unlinkedCount'], 1);

    final listed = (await db.call('subscriptions.list'))['items'] as List;
    expect(listed, hasLength(10));
    final old = listed.firstWhere((e) => e['name'] == 'Old Sub');
    expect(old['status'], 'expired');
    expect(old['nextChargeDate'], isNull);
    final lifetime = listed.firstWhere((e) => e['name'] == 'Lifetime App');
    expect(lifetime['lifetime'], true);
    expect(lifetime['nextChargeDate'], isNull); // already purchased historical lifetime
    final free = listed.firstWhere((e) => e['name'] == 'Free Plan');
    expect(free['mode'], 'remind_only');
    expect(free['fromAccountId'], bank['accountId']);
    expect(free['url'], 'https://free.example');
    final quarterlySub = listed.firstWhere((e) => e['name'] == 'Quarterly VPN');
    final qDetail = await db.call('subscriptions.detail', {
      'id': quarterlySub['id'],
    });
    expect((qDetail['tags'] as List).cast<String>(), containsAll(['工作', 'VPN']));
    expect(qDetail['fromAccountId'], bank['accountId']);

    // Export includes standard Calends columns and all imported plans.
    final exported = await db.call('subscriptions.exportCsv', {});
    final exportCsv = exported['csv'] as String;
    expect(exported['count'], 10);
    expect(exportCsv.startsWith('\uFEFF'), true);
    expect(exportCsv, contains('Name,Currency,Price,Category,Cycle,Starts,Ends,Tags,Payment Account,URL,Notes'));
    expect(exportCsv, contains('Quarterly'));
    expect(exportCsv, contains('Lifetime'));
    expect(exportCsv, contains('Quarterly VPN'));

    // Round-trip into a fresh ledger preserves counts, prices, cycles and metadata.
    final target = await EasyLedger.mock(today: '2026-12-19', seeded: false);
    addTearDown(target.close);
    final tBank = await target.call('wallets.save', writeArgs({
      'name': '银行卡',
      'type': 'bank',
      'opening': m('0'),
      'openingDate': '2025-01-01',
    }));
    expect(tBank['name'], '银行卡');
    final pv2 = await target.call('subscriptions.importCsvPreview', {'csv': exportCsv});
    expect(pv2['errors'], isEmpty);
    expect(pv2['totalCount'], 10);
    await target.call('subscriptions.importCsvCommit', writeArgs({
      'previewId': pv2['previewId'],
      'createMissingCategories': true,
      'includeExpired': true,
    }));
    final tListed = (await target.call('subscriptions.list'))['items'] as List;
    expect(tListed, hasLength(10));
    final tQuarterly = tListed.firstWhere((e) => e['name'] == 'Quarterly VPN');
    expect(tQuarterly['price']['amount'], '9.99');
    expect(tQuarterly['price']['currency'], 'EUR');
    expect((tQuarterly['rule'] as Map)['interval'], 3);
    expect(tQuarterly['tags'], containsAll(['工作', 'VPN']));
    final tLifetime = tListed.firstWhere((e) => e['name'] == 'Lifetime App');
    expect(tLifetime['lifetime'], true);
    final tExpired = tListed.firstWhere((e) => e['name'] == 'Old Sub');
    expect(tExpired['status'], 'expired');
  });

  test('v0.4.10: prepaid wallet runway predicts shortfall and balance expiry', () async {
    await write('currencies.add', {
      'code': 'TRY',
      'name': '土耳其里拉',
      'symbol': '₺',
      'digits': 2,
    });
    await write('rates.save', {
      'code': 'TRY',
      'date': '2026-12-01',
      'rate': '0.25',
    });
    final tryWallet = await write('wallets.save', {
      'name': '土区余额',
      'type': 'custom',
      'prepaid': true,
      'hideCny': true,
      'opening': m('0'),
      'openingDate': '2026-12-19',
    });
    final savedPocket = await write('wallets.savePocket', {
      'walletId': tryWallet['id'],
      'currency': 'TRY',
      'opening': '1000',
      'openingDate': '2026-12-19',
    });
    expect(savedPocket['balance']['currency'], 'CNY');
    final sub = await write('subscriptions.save', {
      'name': 'TRY 订阅',
      'price': {'currency': 'TRY', 'amount': '400'},
      'startDate': '2026-12-19',
      'fromAccountId': tryWallet['accountId'],
      'categoryId': 'cat_service',
      'mode': 'pending_confirmation',
    });
    expect(sub['fromAccountId'], tryWallet['accountId']);
    final detail = await db.call('wallets.detail', {'id': tryWallet['id']});
    final runway = detail['runway'] as Map;
    expect(runway['hasActiveSubscriptions'], true);
    expect(runway['supportedCharges'], 2);
    expect(runway['firstShortfallDate'], '2027-02-19');
    expect((runway['shortfall'] as Map)['currency'], 'TRY');
    expect((runway['shortfall'] as Map)['amount'], '200.00');

    // CNY fallback conversion for foreign subscription without native pocket.
    await write('rates.save', {
      'code': 'USD',
      'date': '2026-12-01',
      'rate': '7',
    });
    final cnyPrepaid = await write('wallets.save', {
      'name': '预付 CNY',
      'type': 'custom',
      'prepaid': true,
      'opening': m('100'),
      'openingDate': '2026-12-19',
    });
    await write('subscriptions.save', {
      'name': 'USD 订阅',
      'price': {'currency': 'USD', 'amount': '10'},
      'startDate': '2026-12-19',
      'fromAccountId': cnyPrepaid['accountId'],
      'categoryId': 'cat_service',
      'mode': 'pending_confirmation',
    });
    final cnyDetail = await db.call('wallets.detail', {'id': cnyPrepaid['id']});
    final cnyRunway = cnyDetail['runway'] as Map;
    expect(cnyRunway['supportedCharges'], 1);
    expect(cnyRunway['firstShortfallDate'], '2027-01-19');
    expect((cnyRunway['shortfall'] as Map)['currency'], 'CNY');
    expect((cnyRunway['shortfall'] as Map)['amount'], '40.00');

    // Balance expiry zeroes out funds for charges after the expiry date.
    final expWalletRaw = await write('wallets.save', {
      'name': '到期余额',
      'type': 'custom',
      'prepaid': true,
      'opening': m('100'),
      'openingDate': '2026-12-19',
      'balanceExpires': '2027-01-28',
    });
    expect(expWalletRaw['balanceExpires'], '2027-01-28');
    await write('subscriptions.save', {
      'name': '到期测试',
      'price': {'currency': 'CNY', 'amount': '10'},
      'startDate': '2026-12-19',
      'fromAccountId': expWalletRaw['accountId'],
      'categoryId': 'cat_service',
      'mode': 'pending_confirmation',
    });
    final expDetail = await db.call('wallets.detail', {'id': expWalletRaw['id']});
    final expRunway = expDetail['runway'] as Map;
    expect(expRunway['balanceExpires'], '2027-01-28');
    expect(expRunway['expiresSoon'], false);
    expect(expRunway['supportedCharges'], 2);
    expect(expRunway['firstShortfallDate'], '2027-02-19');
    expect((expRunway['shortfall'] as Map)['amount'], '10.00');

    // Already expired balance shows expired flag and immediate shortfall.
    final expiredWallet = await write('wallets.save', {
      'name': '已过期余额',
      'type': 'custom',
      'prepaid': true,
      'opening': m('100'),
      'openingDate': '2026-12-19',
      'balanceExpires': '2026-12-01',
    });
    await write('subscriptions.save', {
      'name': '过期测试',
      'price': {'currency': 'CNY', 'amount': '10'},
      'startDate': '2026-12-19',
      'fromAccountId': expiredWallet['accountId'],
      'categoryId': 'cat_service',
      'mode': 'pending_confirmation',
    });
    final expiredDetail = await db.call('wallets.detail', {'id': expiredWallet['id']});
    final expiredRunway = expiredDetail['runway'] as Map;
    expect(expiredRunway['expiresExpired'], true);
    expect(expiredRunway['supportedCharges'], 0);
    expect(expiredRunway['firstShortfallDate'], '2026-12-19');
    expect((expiredRunway['shortfall'] as Map)['amount'], '10.00');

    // Invalid balance expiry is rejected.
    await expectLater(
      write('wallets.save', {
        'name': '坏有效期',
        'type': 'bank',
        'balanceExpires': '2026-13-40',
      }),
      error('INVALID_ARGUMENT'),
    );
  });

  test(
    'v0.4.10 fix: final-period non-renewing subscriptions stay active with no overdue items; existing names flagged as duplicates',
    () async {
      final d = await EasyLedger.mock(today: '2026-12-20', seeded: false);
      addTearDown(d.close);
      final csv =
          'Name,Currency,Price,Category,Cycle,Starts,Ends,Tags,Payment Account,URL,Notes\r\n'
          'Monthly Ending,CNY,10,数字服务,Monthly,2026-12-10,2027-01-09,,,,\r\n'
          'Yearly Ending,CNY,120,数字服务,Yearly,2026-02-15,2027-02-14,,,,\r\n';
      final preview = await d.call('subscriptions.importCsvPreview', {
        'csv': csv,
      });
      expect(preview['errors'], isEmpty);
      expect(preview['totalCount'], 2);
      expect(preview['activeCount'], 2);
      expect(preview['expiredCount'], 0);
      final rows = (preview['rows'] as List).cast<Map>();
      for (final row in rows) {
        expect(row['status'], 'active');
        expect(row['nextChargeDate'], isNull);
      }
      final commit = await d.call(
        'subscriptions.importCsvCommit',
        writeArgs({'previewId': preview['previewId']}),
      );
      expect(commit['importedCount'], 2);
      final listed = (await d.call('subscriptions.list'))['items'] as List;
      expect(listed, hasLength(2));
      for (final item in listed) {
        expect(item['status'], 'active');
        expect(item['nextChargeDate'], isNull);
        expect(item['endDate'], isNotNull);
      }
      final schedules = (await d.call('schedules.list'))['items'] as List;
      for (final s in schedules) {
        expect(s['status'], 'ended');
      }
      final due = await d.call(
        'schedules.syncDue',
        writeArgs({'asOfDate': '2026-12-20'}),
      );
      expect(due['postedCount'], 0);
      expect(due['posted'], isEmpty);
      expect(due['pending'], isEmpty);
      expect(due['overdue'], isEmpty);
      final occ = await d.call('schedules.occurrences', {
        'startDate': '2026-01-01',
        'endDateExclusive': '2027-12-31',
      });
      expect(occ['items'], isEmpty);

      // Previewing the same CSV again must flag both names as duplicates of
      // existing subscriptions (case/whitespace-insensitive matching).
      final previewAgain = await d.call('subscriptions.importCsvPreview', {
        'csv':
            'Name,Currency,Price,Category,Cycle,Starts,Ends,Tags,Payment Account,URL,Notes\r\n'
            '  monthly ending ,CNY,10,数字服务,Monthly,2026-12-10,2027-01-09,,,,\r\n'
            'YEARLY ENDING,CNY,120,数字服务,Yearly,2026-02-15,2027-02-14,,,,\r\n',
      });
      expect(
        previewAgain['duplicateNames'],
        containsAll(['monthly ending', 'YEARLY ENDING']),
      );
    },
  );
}
