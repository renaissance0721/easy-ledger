import 'package:easy_ledger/easy_ledger.dart';
import 'package:test/test.dart';

void main() {
  late EasyLedger db;
  late Json bank;

  Future<Json> write(String method, Json args) =>
      db.call(method, {'operationId': EasyLedger.operationId(), ...args});

  Future<Json> commitTx(Json draft) async {
    final pv = await db.call('transactions.preview', draft);
    return write('transactions.commit', {'previewId': pv['previewId']});
  }

  setUp(() async {
    db = await EasyLedger.mock(seeded: false, today: '2026-12-19');
    bank = await write('wallets.save', {
      'name': '招商银行卡',
      'type': 'bank',
      'opening': {'amount': '5000.00', 'currency': 'CNY'},
      'openingDate': '2026-11-01',
    });
  });

  tearDown(() => db.close());

  test(
    'Phase 2: independent multi-ledgers & cross-ledger deduplication',
    () async {
      final initial = await db.call('ledgers.list');
      expect((initial['items'] as List).single['id'], 'ledger_daily');

      // Default daily ledger cannot be archived
      await expectLater(
        write('ledgers.archive', {'id': 'ledger_daily', 'expectedVersion': 1}),
        throwsA(
          isA<LedgerException>().having((e) => e.code, 'code', 'NOT_EDITABLE'),
        ),
      );

      final trip = await write('ledgers.save', {
        'name': '日本旅行账本',
        'description': '2026 冬季旅行',
        'icon': 'flight',
        'color': '#2563EB',
      });
      final tripId = trip['id'] as String;

      // Post ¥100 in daily ledger and ¥300 in trip ledger
      await commitTx({
        'type': 'expense',
        'occurredAt': '2026-12-10T10:00:00+08:00',
        'ledgerId': 'ledger_daily',
        'fromAccountId': bank['accountId'],
        'categoryId': 'cat_food',
        'paid': {'amount': '100.00', 'currency': 'CNY'},
        'note': '日常聚餐',
      });
      await commitTx({
        'type': 'expense',
        'occurredAt': '2026-12-12T10:00:00+08:00',
        'ledgerId': tripId,
        'fromAccountId': bank['accountId'],
        'categoryId': 'cat_travel',
        'paid': {'amount': '300.00', 'currency': 'CNY'},
        'note': '新干线车票',
      });

      // Scoped summaries vs cross-ledger deduplicated total (100 + 300 = 400)
      final dailySum = await db.call('reports.summary', {
        'period': 'month',
        'ledgerId': 'ledger_daily',
      });
      final tripSum = await db.call('reports.summary', {
        'period': 'month',
        'ledgerId': tripId,
      });
      final allSum = await db.call('reports.summary', {'period': 'month'});

      expect(dailySum['expense'], '100.00');
      expect(tripSum['expense'], '300.00');
      expect(allSum['expense'], '400.00');
      expect(allSum['transactionCount'], 2);

      // Wallet balance reflects global real balance (5000 - 400 = 4600)
      final wallets = await db.call('wallets.list');
      expect(wallets['balance']['amount'], '4600.00');

      // Archive trip ledger -> blocks new entries in archived ledger
      final archived = await write('ledgers.archive', {
        'id': tripId,
        'expectedVersion': trip['version'],
      });
      expect(archived['archived'], true);
      await expectLater(
        db.call('transactions.preview', {
          'type': 'expense',
          'occurredAt': '2026-12-15T10:00:00+08:00',
          'ledgerId': tripId,
          'fromAccountId': bank['accountId'],
          'categoryId': 'cat_travel',
          'paid': {'amount': '50.00', 'currency': 'CNY'},
        }),
        throwsA(
          isA<LedgerException>().having((e) => e.code, 'code', 'NOT_EDITABLE'),
        ),
      );
    },
  );

  test(
    'Phase 2: category custom sorting persists for roots and children',
    () async {
      final c1 = await write('categories.save', {
        'name': '早餐',
        'kind': 'expense',
        'parentId': 'cat_food',
      });
      final c2 = await write('categories.save', {
        'name': '晚餐',
        'kind': 'expense',
        'parentId': 'cat_food',
      });

      // Reorder roots: put cat_travel before cat_food
      await write('categories.reorder', {
        'kind': 'expense',
        'parentId': null,
        'orderedIds': ['cat_travel', 'cat_food'],
      });
      // Reorder children under cat_food: put 晚餐 before 早餐
      await write('categories.reorder', {
        'kind': 'expense',
        'parentId': 'cat_food',
        'orderedIds': [c2['id'], c1['id']],
      });

      final tree = await db.call('categories.tree', {'kind': 'expense'});
      final roots = tree['tree'] as List;
      final idxTravel = roots.indexWhere((r) => r['id'] == 'cat_travel');
      final idxFood = roots.indexWhere((r) => r['id'] == 'cat_food');
      expect(idxTravel, lessThan(idxFood));

      final foodChildren = (roots[idxFood]['children'] as List);
      expect(foodChildren[0]['id'], c2['id']);
      expect(foodChildren[1]['id'], c1['id']);
    },
  );

  test(
    'Phase 2: advanced search filters (amount range, currency, sort, refund, category query)',
    () async {
      await write('rates.save', {
        'code': 'USD',
        'rate': '7.00',
        'date': '2026-12-08',
      });
      final txSmall = await commitTx({
        'type': 'expense',
        'occurredAt': '2026-12-05T10:00:00+08:00',
        'fromAccountId': bank['accountId'],
        'categoryId': 'cat_food',
        'paid': {'amount': '20.00', 'currency': 'CNY'},
        'note': '午饭',
      });
      await commitTx({
        'type': 'expense',
        'occurredAt': '2026-12-08T10:00:00+08:00',
        'fromAccountId': bank['accountId'],
        'categoryId': 'cat_service',
        'originalMoney': {'amount': '10.00', 'currency': 'USD'},
        'note': '云主机',
      });
      // Partial refund on txSmall
      final rfPv = await db.call('refunds.preview', {
        'originalId': txSmall['id'],
        'occurredAt': '2026-12-06T10:00:00+08:00',
        'principal': {'amount': '5.00', 'currency': 'CNY'},
      });
      await write('refunds.commit', {'previewId': rfPv['previewId']});

      // Amount range 50..100 matches only the $10 (¥70) foreign tx
      final byRange = await db.call('transactions.search', {
        'minAmount': '50.00',
        'maxAmount': '100.00',
      });
      expect(byRange['totalCount'], 1);
      expect(byRange['items'][0]['displayTitle'], '云主机');

      // Currency filter: FOREIGN & USD
      final foreignOnly = await db.call('transactions.search', {
        'currency': 'FOREIGN',
      });
      expect(foreignOnly['totalCount'], 1);

      // hasRefund filter returns original txSmall + refund tx
      final refunds = await db.call('transactions.search', {'hasRefund': true});
      expect(refunds['totalCount'], 2);

      // Sort by amount_desc: ¥70 -> ¥20 -> ¥5
      final sorted = await db.call('transactions.search', {
        'sort': 'amount_desc',
      });
      expect(sorted['items'][0]['principal']['amount'], '70.00');
      expect(sorted['items'][1]['principal']['amount'], '20.00');
      expect(sorted['items'][2]['principal']['amount'], '5.00');

      // Category name search ("餐饮") matches txSmall even though note is "午饭"
      final byCatName = await db.call('transactions.search', {'query': '餐饮'});
      expect(byCatName['totalCount'], 2); // original + refund
    },
  );

  test(
    'Phase 2: reports.compare calculates period-over-period delta & percentage',
    () async {
      // Previous month (2026-11): ¥200 on cat_food
      await commitTx({
        'type': 'expense',
        'occurredAt': '2026-11-15T10:00:00+08:00',
        'fromAccountId': bank['accountId'],
        'categoryId': 'cat_food',
        'paid': {'amount': '200.00', 'currency': 'CNY'},
        'note': '上月聚餐',
      });
      // Current month (2026-12): ¥250 on cat_food (+¥50, +25%)
      await commitTx({
        'type': 'expense',
        'occurredAt': '2026-12-10T10:00:00+08:00',
        'fromAccountId': bank['accountId'],
        'categoryId': 'cat_food',
        'paid': {'amount': '250.00', 'currency': 'CNY'},
        'note': '本月聚餐',
      });

      final cmp = await db.call('reports.compare', {
        'period': 'month',
        'anchorDate': '2026-12-19',
        'groupBy': 'parent',
      });
      expect(cmp['current']['expense'], '250.00');
      expect(cmp['previous']['expense'], '200.00');
      expect(cmp['expenseDelta'], '50.00');
      expect(cmp['expenseChangeBps'], 2500);
      final catRow = (cmp['categories'] as List).single;
      expect(catRow['previousAmount'], '200.00');
      expect(catRow['deltaAmount'], '50.00');
      expect(catRow['changeBps'], 2500);
    },
  );

  test('v0.2.1: ledger archive/restore fix & universal undo helpers', () async {
    final l = await EasyLedger.mock(seeded: false, today: '2026-12-19');
    addTearDown(l.close);

    // 1. Ledger archive -> restore (previously stayed archived=true!)
    final trip = await l.call('ledgers.save', {
      'operationId': EasyLedger.operationId(),
      'name': '短期旅行',
    });
    final archived = await l.call('ledgers.archive', {
      'operationId': EasyLedger.operationId(),
      'id': trip['id'],
      'expectedVersion': trip['version'],
      'archived': true,
    });
    expect(archived['archived'], isTrue);
    final restored = await l.call('ledgers.archive', {
      'operationId': EasyLedger.operationId(),
      'id': archived['id'],
      'expectedVersion': archived['version'],
      'archived': false,
    });
    expect(restored['archived'], isFalse);

    // Remove unused ledger
    await l.call('ledgers.remove', {
      'operationId': EasyLedger.operationId(),
      'id': restored['id'],
      'expectedVersion': restored['version'],
    });
    final list = await l.call('ledgers.list', {'includeArchived': true});
    expect((list['items'] as List).any((e) => e['id'] == trip['id']), isFalse);

    // 2. Pending cancel -> reopen
    final bank = await l.call('wallets.save', {
      'operationId': EasyLedger.operationId(),
      'name': '银行卡',
      'type': 'bank',
      'opening': {'amount': '1000.00', 'currency': 'CNY'},
      'openingDate': '2026-12-01',
    });
    final p = await l.call('pending.create', {
      'operationId': EasyLedger.operationId(),
      'fromAccountId': bank['accountId'],
      'categoryId': 'cat_food',
      'orderedAt': '2026-12-19T09:00:00+08:00',
      'estimatedPaid': {'amount': '30.00', 'currency': 'CNY'},
    });
    final cancelled = await l.call('pending.cancel', {
      'operationId': EasyLedger.operationId(),
      'id': p['id'],
      'expectedVersion': p['version'],
    });
    expect(cancelled['status'], 'cancelled');
    final reopened = await l.call('pending.reopen', {
      'operationId': EasyLedger.operationId(),
      'id': cancelled['id'],
      'expectedVersion': cancelled['version'],
    });
    expect(reopened['status'], 'pending');

    // 3. Template archive -> unarchive -> remove
    final tpl = await l.call('templates.save', {
      'operationId': EasyLedger.operationId(),
      'name': '午饭模板',
      'draft': {
        'type': 'expense',
        'fromAccountId': bank['accountId'],
        'categoryId': 'cat_food',
      },
    });
    final tplArch = await l.call('templates.archive', {
      'operationId': EasyLedger.operationId(),
      'id': tpl['id'],
      'expectedVersion': tpl['version'],
      'archived': true,
    });
    expect(tplArch['archived'], isTrue);
    final tplRestored = await l.call('templates.archive', {
      'operationId': EasyLedger.operationId(),
      'id': tplArch['id'],
      'expectedVersion': tplArch['version'],
      'archived': false,
    });
    expect(tplRestored['archived'], isFalse);
    await l.call('templates.remove', {
      'operationId': EasyLedger.operationId(),
      'id': tplRestored['id'],
      'expectedVersion': tplRestored['version'],
    });

    // 4. Currency add -> remove & unused category remove
    await l.call('currencies.add', {
      'operationId': EasyLedger.operationId(),
      'code': 'CAD',
      'name': '加元',
      'symbol': 'C\$',
      'digits': 2,
    });
    await l.call('currencies.remove', {
      'operationId': EasyLedger.operationId(),
      'code': 'CAD',
    });
    final curList = await l.call('currencies.list');
    expect((curList['items'] as List).any((e) => e['code'] == 'CAD'), isFalse);

    final cat = await l.call('categories.save', {
      'operationId': EasyLedger.operationId(),
      'name': '临时分类',
      'kind': 'expense',
    });
    await l.call('categories.remove', {
      'operationId': EasyLedger.operationId(),
      'id': cat['id'],
      'expectedVersion': cat['version'],
    });
  });
}
