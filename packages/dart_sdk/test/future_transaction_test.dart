import 'package:easy_ledger/easy_ledger.dart';
import 'package:test/test.dart';

void main() {
  var seq = 0;
  Json writeArgs(Json data) => {'operationId': 'op_future_${++seq}', ...data};

  Future<Json> commitTx(EasyLedger db, Json draft) async {
    final preview = await db.call('transactions.preview', draft);
    return db.call(
      'transactions.commit',
      writeArgs({'previewId': preview['previewId']}),
    );
  }

  Future<Json> createBankWallet(EasyLedger db, {String opening = '1000.00'}) {
    return db.call(
      'wallets.save',
      writeArgs({
        'name': '银行卡',
        'type': 'bank',
        'opening': {'amount': opening, 'currency': 'CNY'},
        'openingDate': '2026-01-01',
      }),
    );
  }

  group('Future-dated transactions (Plan A)', () {
    test(
      'allows recording future transactions in current & future periods and reflects them across dashboard, reports, and wallets',
      () async {
        final db = await EasyLedger.mock(seeded: false, today: '2026-12-19');
        addTearDown(db.close);

        final bank = await createBankWallet(db, opening: '1000.00');
        final bankAccountId = bank['accountId'] as String;

        // 1. Future tx within the current month (today is 2026-12-19, tx on 2026-12-25)
        final txDec = await commitTx(db, {
          'type': 'expense',
          'occurredAt': '2026-12-25T10:00:00+08:00',
          'fromAccountId': bankAccountId,
          'categoryId': 'cat_food',
          'paid': {'amount': '250.00', 'currency': 'CNY'},
          'note': '圣诞大餐预订',
        });
        expect(txDec['businessDate'], '2026-12-25');

        // Current month summary & trend include the future tx and extend points to Dec 25
        final decTrend = await db.call('reports.trend', {
          'period': 'month',
          'anchorDate': '2026-12-19',
        });
        expect(decTrend['expense'], '250.00');
        expect(decTrend['elapsedDays'], 25);
        expect(decTrend['dailyAvgExpense'], '10.00');
        expect(decTrend['points'], hasLength(25));
        expect((decTrend['points'] as List).last['date'], '2026-12-25');
        expect((decTrend['points'] as List).last['expense'], '250.00');

        final decCats = await db.call('reports.categories', {
          'period': 'month',
          'anchorDate': '2026-12-19',
        });
        expect(decCats['expense'], '250.00');
        expect((decCats['items'] as List).single['categoryId'], 'cat_food');
        expect((decCats['items'] as List).single['amount'], '250.00');

        final decBreakdown = await db.call('reports.breakdown', {
          'period': 'month',
          'anchorDate': '2026-12-19',
        });
        expect(decBreakdown['totalCount'], 1);
        expect(decBreakdown['summary']['expense'], '250.00');

        // 2. Future tx in a completely future month (2027-01-10)
        final txJan = await commitTx(db, {
          'type': 'expense',
          'occurredAt': '2027-01-10T14:30:00+08:00',
          'fromAccountId': bankAccountId,
          'categoryId': 'cat_travel',
          'paid': {'amount': '300.00', 'currency': 'CNY'},
          'note': '元月高铁票',
        });
        expect(txJan['businessDate'], '2027-01-10');

        final janTrend = await db.call('reports.trend', {
          'period': 'month',
          'anchorDate': '2027-01-01',
        });
        expect(janTrend['expense'], '300.00');
        expect(janTrend['elapsedDays'], 10);
        expect(janTrend['dailyAvgExpense'], '30.00');
        expect(janTrend['points'], hasLength(10));
        expect((janTrend['points'] as List).last['date'], '2027-01-10');
        expect((janTrend['points'] as List).last['expense'], '300.00');

        // Future day granularity also renders 24 hourly points when a tx exists
        final janDayTrend = await db.call('reports.trend', {
          'period': 'day',
          'anchorDate': '2027-01-10',
        });
        expect(janDayTrend['expense'], '300.00');
        expect(janDayTrend['points'], hasLength(24));

        // Empty future month stays empty (0 points, 0 elapsedDays)
        final febTrend = await db.call('reports.trend', {
          'period': 'month',
          'anchorDate': '2027-02-01',
        });
        expect(febTrend['expense'], '0.00');
        expect(febTrend['elapsedDays'], 0);
        expect(febTrend['points'], isEmpty);

        // 3. Dashboard includes future transactions in month/allTime/recent consistently with wallet balance
        final dash = await db.call('dashboard.get');
        expect(dash['month']['expense'], '250.00');
        expect(dash['allTime']['expense'], '550.00');
        expect(dash['allTime']['transactionCount'], 2);
        final recent = dash['recent'] as List;
        expect(recent.first['id'], txJan['id']);
        expect(recent[1]['id'], txDec['id']);

        final updatedBank = (dash['wallets']['items'] as List).firstWhere(
          (w) => w['id'] == bank['id'],
        );
        expect(updatedBank['balance']['amount'], '450.00');
      },
    );

    test(
      'foreign currency future transaction falls back to latest cached rate up to today',
      () async {
        final db = await EasyLedger.mock(seeded: false, today: '2026-12-19');
        addTearDown(db.close);

        final bank = await createBankWallet(db, opening: '1000.00');
        final bankAccountId = bank['accountId'] as String;

        await db.call(
          'rates.save',
          writeArgs({'code': 'USD', 'date': '2026-12-19', 'rate': '7.20'}),
        );

        // Querying rates.get for a future date should succeed and return latest quote
        final quoteRes = await db.call('rates.get', {
          'code': 'USD',
          'date': '2027-01-15',
        });
        expect(quoteRes['quote'], isNotNull);
        expect(quoteRes['quote']['rate'], '7.20');
        expect(quoteRes['quote']['date'], '2026-12-19');

        final tx = await commitTx(db, {
          'type': 'expense',
          'occurredAt': '2027-01-15T09:00:00+08:00',
          'fromAccountId': bankAccountId,
          'categoryId': 'cat_food',
          'originalMoney': {'amount': '10.00', 'currency': 'USD'},
        });
        expect(tx['businessDate'], '2027-01-15');
        expect(tx['draft']['paid']['amount'], '72.00');
      },
    );

    test(
      'executing a future scheduled occurrence on its scheduled date succeeds and counts toward subscription paidTotal',
      () async {
        final db = await EasyLedger.mock(seeded: false, today: '2026-12-19');
        addTearDown(db.close);

        final bank = await createBankWallet(db, opening: '1000.00');
        final bankAccountId = bank['accountId'] as String;

        final sub = await db.call(
          'subscriptions.save',
          writeArgs({
            'name': 'Cloud Pro',
            'price': {'amount': '68.00', 'currency': 'CNY'},
            'fromAccountId': bankAccountId,
            'categoryId': 'cat_food',
            'startDate': '2026-12-25',
            'frequency': 'monthly',
            'mode': 'pending_confirmation',
          }),
        );
        final detailBefore = await db.call('subscriptions.detail', {
          'id': sub['id'],
        });
        final upcoming = detailBefore['upcoming'] as List;
        expect(upcoming, isNotEmpty);
        final occ = upcoming.first as Map;
        expect(occ['scheduledDate'], '2026-12-25');

        final executed = await db.call(
          'schedules.execute',
          writeArgs({
            'occurrenceId': occ['occurrenceId'],
            'expectedVersion': occ['version'],
            'date': '2026-12-25',
          }),
        );
        expect(executed['status'], 'posted');
        expect(executed['transactionId'], isNotNull);

        final detailAfter = await db.call('subscriptions.detail', {
          'id': sub['id'],
        });
        expect(detailAfter['paidTotal']['amount'], '68.00');
        expect((detailAfter['history'] as List), hasLength(1));

        final summaryAfter = await db.call('subscriptions.summary');
        expect(summaryAfter['historicalPaid']['amount'], '68.00');
      },
    );
  });
}
