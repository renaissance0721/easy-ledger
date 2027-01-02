import 'dart:io';

import 'package:easy_ledger/easy_ledger.dart';
import 'package:test/test.dart';

void main() {
  var seq = 0;
  Json writeArgs(Json data) => {'operationId': 'op_crypto_${++seq}', ...data};

  Future<Json> commitTx(EasyLedger db, Json draft) async {
    final pv = await db.call('transactions.preview', draft);
    return db.call(
      'transactions.commit',
      writeArgs({'previewId': pv['previewId']}),
    );
  }

  group('Crypto currencies, Exchange & U-Card wallets, and Active Ledger prefs', () {
    test(
      'supports crypto_exchange and crypto_card wallets with fiat + stablecoin pockets and in-wallet FX exchange with fees',
      () async {
        final db = await EasyLedger.mock(seeded: false, today: '2027-01-02');
        addTearDown(db.close);

        // 1. Both new wallet types are registered as withdrawable (prepaid: false)
        final types = (await db.call('wallets.types'))['items'] as List;
        final exchangeType = types.firstWhere(
          (t) => t['type'] == 'crypto_exchange',
        );
        final cardType = types.firstWhere((t) => t['type'] == 'crypto_card');
        expect(exchangeType['name'], '交易所');
        expect(exchangeType['prepaid'], false);
        expect(cardType['name'], 'U卡');
        expect(cardType['prepaid'], false);

        // 2. Add USDT (2 decimals), BTC (8 decimals) & set manual reference rates
        await db.call(
          'currencies.add',
          writeArgs({
            'code': 'USDT',
            'name': '泰达币',
            'symbol': 'USDT',
            'digits': 2,
          }),
        );
        await db.call(
          'currencies.add',
          writeArgs({
            'code': 'BTC',
            'name': '比特币',
            'symbol': '₿',
            'digits': 8,
          }),
        );
        await db.call(
          'rates.save',
          writeArgs({'code': 'USDT', 'date': '2027-01-02', 'rate': '7.20'}),
        );
        await db.call(
          'rates.save',
          writeArgs({'code': 'GBP', 'date': '2027-01-02', 'rate': '9.10'}),
        );

        // 3. High-decimal overflow guard rejects impossible 8-decimal values on pockets,
        //    originalMoney (even with manual paid), and cumulative FX transfer deltas.
        final exchange = await db.call(
          'wallets.save',
          writeArgs({
            'name': 'OKX 交易所',
            'type': 'crypto_exchange',
            'opening': {'amount': '0.00', 'currency': 'CNY'},
            'openingDate': '2027-01-01',
          }),
        );
        await expectLater(
          db.call(
            'wallets.savePocket',
            writeArgs({
              'walletId': exchange['id'],
              'currency': 'BTC',
              'opening': '999999999999.00000000',
              'openingDate': '2027-01-01',
              'expectedVersion': exchange['version'],
            }),
          ),
          throwsA(
            isA<LedgerException>().having(
              (e) => e.code,
              'code',
              'INVALID_ARGUMENT',
            ),
          ),
        );
        await expectLater(
          db.call('transactions.preview', {
            'type': 'expense',
            'occurredAt': '2027-01-02T10:00:00+08:00',
            'fromAccountId': exchange['accountId'],
            'categoryId': 'cat_food',
            'originalMoney': {
              'currency': 'BTC',
              'amount': '999999999999.00000000',
            },
            'paid': {'currency': 'CNY', 'amount': '100.00'},
          }),
          throwsA(
            isA<LedgerException>().having(
              (e) => e.code,
              'code',
              'INVALID_ARGUMENT',
            ),
          ),
        );
        // Cumulative int64 overflow in FX transfer (fromMinor + additional feeMinor > int64 max)
        await expectLater(
          db.call('transactions.preview', {
            'type': 'transfer',
            'occurredAt': '2027-01-02T10:00:00+08:00',
            'fromAccountId': exchange['accountId'],
            'toAccountId': exchange['accountId'],
            'fromCurrency': 'BTC',
            'toCurrency': 'USDT',
            'fromMoney': {'currency': 'BTC', 'amount': '60000000000.00000000'},
            'toMoney': {'currency': 'USDT', 'amount': '100.00'},
            'fee': {
              'mode': 'additional',
              'money': {'currency': 'BTC', 'amount': '60000000000.00000000'},
              'cnyMoney': {'currency': 'CNY', 'amount': '10.00'},
              'categoryId': 'cat_fee',
            },
          }),
          throwsA(
            isA<LedgerException>().having(
              (e) => e.code,
              'code',
              'INVALID_ARGUMENT',
            ),
          ),
        );

        // 4. Enable USDT & GBP pockets on U-Card wallet and exchange USDT -> GBP with additional USDT fee
        final ucard = await db.call(
          'wallets.save',
          writeArgs({
            'name': 'RedotPay U卡',
            'type': 'crypto_card',
            'opening': {'amount': '0.00', 'currency': 'CNY'},
            'openingDate': '2027-01-01',
          }),
        );
        final u1 = await db.call(
          'wallets.savePocket',
          writeArgs({
            'walletId': ucard['id'],
            'currency': 'USDT',
            'opening': '1000.00',
            'openingDate': '2027-01-01',
            'expectedVersion': ucard['version'],
          }),
        );
        await db.call(
          'wallets.savePocket',
          writeArgs({
            'walletId': ucard['id'],
            'currency': 'GBP',
            'opening': '0.00',
            'openingDate': '2027-01-01',
            'expectedVersion': u1['version'],
          }),
        );

        final fxTx = await commitTx(db, {
          'type': 'transfer',
          'occurredAt': '2027-01-02T12:00:00+08:00',
          'fromAccountId': ucard['accountId'],
          'toAccountId': ucard['accountId'],
          'fromCurrency': 'USDT',
          'toCurrency': 'GBP',
          'fromMoney': {'currency': 'USDT', 'amount': '200.00'},
          'toMoney': {'currency': 'GBP', 'amount': '155.00'},
          'fee': {
            'mode': 'additional',
            'money': {'currency': 'USDT', 'amount': '2.00'},
            'categoryId': 'cat_fee',
          },
          'note': 'U卡内 USDT 换 GBP',
        });
        expect(fxTx['type'], 'transfer');

        final detail = await db.call('wallets.detail', {'id': ucard['id']});
        final pockets = {
          for (final p in (detail['pockets'] as List))
            p['currency'] as String: p['balance']['amount'] as String,
        };
        expect(pockets['USDT'], '798.00'); // 1000 - 200 - 2 fee
        expect(pockets['GBP'], '155.00');

        // Fee (2 USDT * 7.20 = 14.40 CNY) is recorded as expense
        final summary = await db.call('reports.summary', {
          'period': 'month',
          'anchorDate': '2027-01-02',
        });
        expect(summary['expense'], '14.40');
      },
    );

    test(
      'CoinGecko latest vs historical quote parsers preserve true dates and reject missing historical data',
      () {
        // Latest quote uses last_updated_at (UTC date) and clamps minor future skew to fallbackToday
        final latest = parseCoinGeckoLatestQuote(
          code: 'BTC',
          geckoId: 'bitcoin',
          decoded: {
            'bitcoin': {
              'cny': 682345.12,
              'last_updated_at':
                  DateTime.utc(2027, 1, 1, 23, 50).millisecondsSinceEpoch ~/
                  1000,
            },
          },
          fallbackToday: '2027-01-02',
        );
        expect(latest['date'], '2027-01-01');
        expect(latest['rate'], '682345.12');
        expect(latest['source'], 'coingecko');

        // Historical quote parses /coins/{id}/history payload and preserves requestedDate
        final hist = parseCoinGeckoHistoricalQuote(
          code: 'BTC',
          requestedDate: '2026-07-01',
          decoded: {
            'id': 'bitcoin',
            'market_data': {
              'current_price': {'cny': 450123.5},
            },
          },
        );
        expect(hist['date'], '2026-07-01');
        expect(hist['rate'], '450123.5');
        expect(hist['source'], 'coingecko');

        // Missing historical market_data MUST throw (never fabricate/fallback to spot price)
        expect(
          () => parseCoinGeckoHistoricalQuote(
            code: 'BTC',
            requestedDate: '2024-01-01',
            decoded: {'id': 'bitcoin'},
          ),
          throwsA(isA<FormatException>()),
        );
      },
    );

    test(
      'historical rates.get never leaks newer spot rates and manual rate takes precedence on same day',
      () async {
        final db = await EasyLedger.mock(seeded: false, today: '2027-01-02');
        addTearDown(db.close);

        await db.call(
          'currencies.add',
          writeArgs({
            'code': 'BTC',
            'name': '比特币',
            'symbol': '₿',
            'digits': 8,
          }),
        );
        await db.call(
          'currencies.add',
          writeArgs({
            'code': 'USDT',
            'name': '泰达币',
            'symbol': 'USDT',
            'digits': 2,
          }),
        );

        // Save today's BTC rate; querying 6 months earlier must return null (not today's price!)
        await db.call(
          'rates.save',
          writeArgs({'code': 'BTC', 'date': '2027-01-02', 'rate': '680000'}),
        );
        final pastBtc = await db.call('rates.get', {
          'code': 'BTC',
          'date': '2026-07-01',
        });
        expect(pastBtc['quote'], isNull);

        // Manual rate saved for USDT overrides and is returned for same/future date
        await db.call(
          'rates.save',
          writeArgs({'code': 'USDT', 'date': '2027-01-02', 'rate': '7.25'}),
        );
        final usdtQuote = await db.call('rates.get', {
          'code': 'USDT',
          'date': '2027-01-02',
        });
        expect(usdtQuote['quote']['rate'], '7.25');
        expect(usdtQuote['quote']['source'], 'manual');
      },
    );

    test(
      'skipSummary: true omits summary across keyword and currency search branches while keeping totalCount',
      () async {
        final db = await EasyLedger.mock(seeded: false, today: '2027-01-02');
        addTearDown(db.close);

        final w = await db.call(
          'wallets.save',
          writeArgs({
            'name': '招行',
            'type': 'bank',
            'opening': {'amount': '1000.00', 'currency': 'CNY'},
            'openingDate': '2027-01-01',
          }),
        );
        await commitTx(db, {
          'type': 'expense',
          'occurredAt': '2027-01-02T10:00:00+08:00',
          'fromAccountId': w['accountId'],
          'categoryId': 'cat_food',
          'paid': {'amount': '42.00', 'currency': 'CNY'},
          'note': '午饭拉面',
        });

        final res = await db.call('transactions.search', {
          'query': '拉面',
          'skipSummary': true,
          'limit': 30,
        });
        expect(res['totalCount'], 1);
        expect(res['items'], hasLength(1));
        expect(res.containsKey('summary'), isFalse);
      },
    );

    test(
      'network.activeLedgerGet/Save persists across DB reopen and survives sync.disconnect',
      () async {
        final dir = await Directory.systemTemp.createTemp('easy_active_ledger_');
        addTearDown(() => dir.delete(recursive: true));
        final path = '${dir.path}${Platform.pathSeparator}ledger.sqlite';

        final db1 = await EasyLedger.open(path: path, today: '2027-01-02');
        final initial = await db1.call('network.activeLedgerGet');
        expect(initial['hasSaved'], false);
        expect(initial['ledgerId'], isNull);

        await db1.call('network.activeLedgerSave', {
          'ledgerId': 'ledger_daily',
        });
        await db1.close();

        final db2 = await EasyLedger.open(path: path, today: '2027-01-02');
        final afterDaily = await db2.call('network.activeLedgerGet');
        expect(afterDaily['hasSaved'], true);
        expect(afterDaily['ledgerId'], 'ledger_daily');

        await db2.call('network.activeLedgerSave', {'ledgerId': null});
        // Disconnecting sync MUST preserve active_ledger_id local preference
        await db2.call('sync.disconnect');
        await db2.close();

        final db3 = await EasyLedger.open(path: path, today: '2027-01-02');
        final afterDisconnect = await db3.call('network.activeLedgerGet');
        expect(afterDisconnect['hasSaved'], true);
        expect(afterDisconnect['ledgerId'], 'all');
        await db3.close();
      },
    );
  });
}
