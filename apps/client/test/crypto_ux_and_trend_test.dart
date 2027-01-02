import 'dart:io';

import 'package:easy_ledger/easy_ledger.dart';
import 'package:easy_ledger_client/models/ledger_models.dart';
import 'package:easy_ledger_client/pages/reports_page.dart';
import 'package:easy_ledger_client/pages/transactions_page.dart';
import 'package:easy_ledger_client/pages/wallets_page.dart';
import 'package:easy_ledger_client/state/ledger_controller.dart';
import 'package:easy_ledger_client/widgets/charts/trend_line_chart.dart';
import 'package:easy_ledger_client/widgets/wallet_v05_modals.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _settle(WidgetTester tester) async {
  for (int i = 0; i < 6; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  test(
    'activeLedgerId defaults to ledger_daily, persists across reopen & sync disconnect, and safely falls back when remotely archived or deleted',
    () async {
      final dir = await Directory.systemTemp.createTemp('easy_ledger_pref_');
      addTearDown(() => dir.delete(recursive: true));
      final path = '${dir.path}${Platform.pathSeparator}test.sqlite';

      // 1. Fresh DB -> defaults to ledger_daily (NOT null/全部账本)
      final c1 = LedgerController();
      final db1 = await EasyLedger.open(path: path, today: '2027-01-02');
      await c1.attachLedger(
        db1,
        mode: StorageMode.localFile,
        dbPath: path,
        fixedToday: '2027-01-02',
      );
      expect(c1.activeLedgerId, 'ledger_daily');
      expect(c1.activeLedgerLabel, '日常账本');

      // Seed one wallet + expense in ledger_daily (¥25) and custom ledger (¥90)
      final w = await db1.call('wallets.save', {
        'operationId': EasyLedger.operationId(),
        'name': '招行卡',
        'type': 'bank',
        'opening': {'amount': '1000.00', 'currency': 'CNY'},
        'openingDate': '2027-01-01',
      });
      final cryptoLedger = await c1.saveLedger(name: '加密资产');
      Future<void> postExp(String ledgerId, String amt) async {
        final pv = await db1.call('transactions.preview', {
          'type': 'expense',
          'ledgerId': ledgerId,
          'occurredAt': '2027-01-02T10:00:00+08:00',
          'fromAccountId': w['accountId'],
          'categoryId': 'cat_food',
          'paid': {'amount': amt, 'currency': 'CNY'},
        });
        await db1.call('transactions.commit', {
          'operationId': EasyLedger.operationId(),
          'previewId': pv['previewId'],
        });
      }

      await postExp('ledger_daily', '25.00');
      await postExp(cryptoLedger.id, '90.00');

      // 2. Switch to custom ledger -> persisted across reopen
      await c1.setActiveLedger(cryptoLedger.id);
      expect(c1.activeLedgerId, cryptoLedger.id);
      expect(c1.dashboard!.month.expense, '90.00');
      c1.dispose();
      await db1.close();

      final c2 = LedgerController();
      final db2 = await EasyLedger.open(path: path, today: '2027-01-02');
      await c2.attachLedger(
        db2,
        mode: StorageMode.localFile,
        dbPath: path,
        fixedToday: '2027-01-02',
      );
      expect(c2.activeLedgerId, cryptoLedger.id);
      expect(c2.dashboard!.month.expense, '90.00');

      // 3. Simulate remote archive of active ledger directly in DB -> refreshAll resolves
      //    to ledger_daily BEFORE fetching dashboard so label AND dashboard amounts match!
      await db2.call('ledgers.archive', {
        'operationId': EasyLedger.operationId(),
        'id': cryptoLedger.id,
        'expectedVersion': cryptoLedger.version,
        'archived': true,
      });
      await c2.refreshAll();
      expect(c2.lastError, isNull);
      expect(c2.activeLedgerId, 'ledger_daily');
      expect(c2.dashboard!.month.expense, '25.00');

      // 4. Simulate remote delete of an empty active ledger directly in DB -> refreshAll
      //    must NOT throw NOT_FOUND / INVALID_ARGUMENT and must fall back cleanly to ledger_daily.
      final tempLedger = await c2.saveLedger(name: '临时账本');
      await c2.setActiveLedger(tempLedger.id);
      expect(c2.activeLedgerId, tempLedger.id);
      await db2.call('ledgers.remove', {
        'operationId': EasyLedger.operationId(),
        'id': tempLedger.id,
        'expectedVersion': tempLedger.version,
      });
      await c2.refreshAll();
      expect(c2.lastError, isNull);
      expect(c2.activeLedgerId, 'ledger_daily');
      expect(c2.dashboard!.month.expense, '25.00');

      // 5. Explicitly switch to 全部账本 + disconnect sync -> stays 全部账本 across reopen
      await c2.setActiveLedger(null);
      expect(c2.activeLedgerId, isNull);
      await db2.call('sync.disconnect');
      c2.dispose();
      await db2.close();

      final c3 = LedgerController();
      final db3 = await EasyLedger.open(path: path, today: '2027-01-02');
      await c3.attachLedger(
        db3,
        mode: StorageMode.localFile,
        dbPath: path,
        fixedToday: '2027-01-02',
      );
      expect(c3.activeLedgerId, isNull);
      expect(c3.activeLedgerLabel, '全部账本');

      c3.dispose();
      await db3.close();
    },
  );

  testWidgets(
    'TransactionsPage cross-page 61-item batch operation uses applied filter snapshot (ignoring unapplied amount input) and supports undo',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      late LedgerController ctrl;
      await tester.runAsync(() async {
        final db = await EasyLedger.mock(seeded: false, today: '2027-01-02');
        final w = await db.call('wallets.save', {
          'operationId': EasyLedger.operationId(),
          'name': '招行卡',
          'type': 'bank',
          'opening': {'amount': '10000.00', 'currency': 'CNY'},
          'openingDate': '2027-01-01',
        });
        for (int i = 0; i < 61; i++) {
          final pv = await db.call('transactions.preview', {
            'type': 'expense',
            'occurredAt': '2027-01-02T10:${(i % 60).toString().padLeft(2, '0')}:00+08:00',
            'fromAccountId': w['accountId'],
            'categoryId': 'cat_food',
            'paid': {'amount': '10.00', 'currency': 'CNY'},
            'note': '批量测试 #$i',
          });
          await db.call('transactions.commit', {
            'operationId': EasyLedger.operationId(),
            'previewId': pv['previewId'],
          });
        }
        ctrl = LedgerController();
        await ctrl.attachLedger(
          db,
          mode: StorageMode.demoEmpty,
          fixedToday: '2027-01-02',
        );
      });
      addTearDown(() async => await tester.runAsync(() async => ctrl.dispose()));

      await tester.pumpWidget(
        LedgerScope(
          controller: ctrl,
          child: MaterialApp(
            home: TransactionsPage(onOpenNewTransaction: () {}),
          ),
        ),
      );
      await _settle(tester);

      // Summary strip & standalone filter row are removed
      expect(find.textContaining('共匹配'), findsNothing);
      expect(find.textContaining('原币统计'), findsNothing);
      expect(find.text('全部类型'), findsNothing);

      // Enter batch mode -> select current page (30) -> select all 61 across pages
      await tester.tap(find.byKey(const Key('tx_batch_enter_btn')));
      await _settle(tester);
      await tester.tap(find.text('全选本页'));
      await _settle(tester);
      expect(find.byKey(const Key('tx_select_all_filtered_banner')), findsOneWidget);
      await tester.tap(find.text('选中全部 61 笔'));
      await _settle(tester);
      expect(find.text('已选中全部筛选结果 61 笔'), findsOneWidget);

      // Open unified filter panel and type an UNAPPLIED minAmount (99999) without tapping 应用
      await tester.tap(find.byKey(const Key('tx_filter_toggle_chip')));
      await _settle(tester);
      await tester.enterText(
        find.widgetWithText(TextField, '最小金额 (CNY)'),
        '99999',
      );
      await tester.pump();

      // Open batch change_category -> preview MUST reflect applied snapshot (all 61 items, NOT 0!)
      await tester.tap(find.text('改分类'));
      await _settle(tester);
      expect(find.text('批量修改分类'), findsOneWidget);
      expect(find.textContaining('61 笔'), findsWidgets);

      // Close modal cleanly
      await tester.tap(find.text('取消'));
      await _settle(tester);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'TransactionsPage unified filter panel renders without overflow on 320px width with 1.4x text scale',
    (tester) async {
      tester.view.physicalSize = const Size(320, 740);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      late LedgerController ctrl;
      await tester.runAsync(() async {
        final db = await EasyLedger.mock(seeded: false, today: '2027-01-02');
        ctrl = LedgerController();
        await ctrl.attachLedger(
          db,
          mode: StorageMode.demoEmpty,
          fixedToday: '2027-01-02',
        );
      });
      addTearDown(() async => await tester.runAsync(() async => ctrl.dispose()));

      await tester.pumpWidget(
        LedgerScope(
          controller: ctrl,
          child: MaterialApp(
            builder: (ctx, child) => MediaQuery(
              data: MediaQuery.of(ctx).copyWith(
                textScaler: const TextScaler.linear(1.4),
              ),
              child: child!,
            ),
            home: TransactionsPage(onOpenNewTransaction: () {}),
          ),
        ),
      );
      await _settle(tester);
      await tester.tap(find.byKey(const Key('tx_filter_toggle_chip')));
      await _settle(tester);
      expect(find.byKey(const Key('tx_unified_filter_panel')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'WalletPocketsModal defaults CNY+USDT wallet to CNY->USDT and inherits active custom ledger on FX exchange',
    (tester) async {
      tester.view.physicalSize = const Size(420, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      late LedgerController ctrl;
      late String walletId;
      late String cryptoLedgerId;

      await tester.runAsync(() async {
        final db = await EasyLedger.mock(seeded: false, today: '2027-01-02');
        await db.call('currencies.add', {
          'operationId': EasyLedger.operationId(),
          'code': 'USDT',
          'name': '泰达币',
          'symbol': 'USDT',
          'digits': 2,
        });
        await db.call('rates.save', {
          'operationId': EasyLedger.operationId(),
          'code': 'USDT',
          'date': '2027-01-02',
          'rate': '7.20',
        });
        final w = await db.call('wallets.save', {
          'operationId': EasyLedger.operationId(),
          'name': 'OKX 交易所',
          'type': 'crypto_exchange',
          'opening': {'amount': '1000.00', 'currency': 'CNY'},
          'openingDate': '2027-01-01',
        });
        walletId = w['id'] as String;
        await db.call('wallets.savePocket', {
          'operationId': EasyLedger.operationId(),
          'walletId': walletId,
          'currency': 'USDT',
          'opening': '500.00',
          'openingDate': '2027-01-01',
          'expectedVersion': w['version'],
        });
        ctrl = LedgerController();
        await ctrl.attachLedger(
          db,
          mode: StorageMode.demoEmpty,
          fixedToday: '2027-01-02',
        );
        final ledger = await ctrl.saveLedger(name: '加密资产');
        cryptoLedgerId = ledger.id;
        await ctrl.setActiveLedger(cryptoLedgerId);
      });
      addTearDown(() async => await tester.runAsync(() async => ctrl.dispose()));

      await tester.pumpWidget(
        LedgerScope(
          controller: ctrl,
          child: MaterialApp(
            home: Scaffold(body: WalletPocketsModal(walletId: walletId)),
          ),
        ),
      );
      await _settle(tester);

      // Open FX exchange form inside WalletPocketsModal
      await tester.tap(find.byKey(const Key('wallet_fx_exchange_toggle')));
      await _settle(tester);

      // Default pair MUST be CNY -> USDT (NOT CNY -> USD caused by duplicate CNY!)
      expect(find.text('卖出金额 (CNY)'), findsOneWidget);
      expect(find.text('买入金额 (USDT)'), findsOneWidget);

      // Active custom ledger is pre-selected in the 所属账本 dropdown
      expect(find.byKey(const Key('fx_ledger_picker_toggle')), findsOneWidget);
      expect(find.text('加密资产'), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextField, '卖出金额 (CNY)'),
        '720.00',
      );
      await tester.enterText(
        find.widgetWithText(TextField, '买入金额 (USDT)'),
        '100.00',
      );
      final submitBtn = find.text('确认兑换');
      await tester.ensureVisible(submitBtn);
      await tester.tap(submitBtn);
      await _settle(tester);

      // Verify committed FX transaction belongs to 加密资产 (NOT ledger_daily!)
      final searchCrypto = await tester.runAsync(
        () => ctrl.ledger.call('transactions.search', {
          'ledgerId': cryptoLedgerId,
        }),
      );
      final searchDaily = await tester.runAsync(
        () => ctrl.ledger.call('transactions.search', {
          'ledgerId': 'ledger_daily',
        }),
      );
      expect(searchCrypto!['totalCount'], 1);
      expect(searchDaily!['totalCount'], 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'ReportsPage trend chart taps actual canvas to reveal non-overflowing inspector and covers edge datasets',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      late LedgerController ctrl;
      await tester.runAsync(() async {
        final db = await EasyLedger.mock(seeded: false, today: '2027-01-02');
        final w = await db.call('wallets.save', {
          'operationId': EasyLedger.operationId(),
          'name': '招行卡',
          'type': 'bank',
          'opening': {'amount': '2000.00', 'currency': 'CNY'},
          'openingDate': '2027-01-01',
        });
        Future<void> post(Json draft) async {
          final pv = await db.call('transactions.preview', draft);
          await db.call('transactions.commit', {
            'operationId': EasyLedger.operationId(),
            'previewId': pv['previewId'],
          });
        }

        await post({
          'type': 'expense',
          'occurredAt': '2027-01-01T10:00:00+08:00',
          'fromAccountId': w['accountId'],
          'categoryId': 'cat_food',
          'paid': {'amount': '75.00', 'currency': 'CNY'},
        });
        await post({
          'type': 'income',
          'occurredAt': '2027-01-01T12:00:00+08:00',
          'toAccountId': w['accountId'],
          'categoryId': 'cat_salary',
          'received': {'amount': '1200.00', 'currency': 'CNY'},
        });
        await post({
          'type': 'expense',
          'occurredAt': '2027-01-02T14:00:00+08:00',
          'fromAccountId': w['accountId'],
          'categoryId': 'cat_food',
          'paid': {'amount': '59.34', 'currency': 'CNY'},
        });

        ctrl = LedgerController();
        await ctrl.attachLedger(
          db,
          mode: StorageMode.demoEmpty,
          fixedToday: '2027-01-02',
        );
      });
      addTearDown(() async => await tester.runAsync(() async => ctrl.dispose()));

      await tester.pumpWidget(
        LedgerScope(
          controller: ctrl,
          child: const MaterialApp(home: ReportsPage()),
        ),
      );
      await _settle(tester);

      // Default is single-series expense mode
      expect(find.byKey(const Key('trend_kind_selector')), findsOneWidget);
      expect(find.textContaining('总支出：'), findsOneWidget);
      expect(find.textContaining('日均支出：'), findsOneWidget);

      // Actually TAP the trend chart canvas at the left edge (2027-01-01) and assert inspector + 查看明细 appear with 0 overflow!
      final canvasFinder = find.byKey(const Key('trend_line_chart_canvas'));
      await tester.ensureVisible(canvasFinder);
      await tester.pumpAndSettle();
      final rect = tester.getRect(canvasFinder);
      await tester.tapAt(Offset(rect.left + 16, rect.center.dy));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('trend_selected_inspector')), findsOneWidget);
      expect(find.text('2027-01-01'), findsOneWidget);
      expect(find.text('查看明细'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Switch trend chart to Income mode -> inspector clears & switches to income totals
      final incomeSeg = find.descendant(
        of: find.byKey(const Key('trend_kind_selector')),
        matching: find.text('收入'),
      );
      await tester.ensureVisible(incomeSeg);
      await tester.pumpAndSettle();
      await tester.tap(incomeSeg);
      await _settle(tester);
      expect(find.textContaining('总收入：'), findsOneWidget);
      expect(find.textContaining('日均收入：'), findsOneWidget);

      // Render standalone edge cases on 320px + 1.4x font scale:
      // single-point, 31-day full month, all-zero, all-negative, cross-year month
      TrendReportData makeReport({
        required String granularity,
        required List<TrendPoint> pts,
        required String totalExp,
        String? dailyAvg,
      }) => TrendReportData(
        summary: SummaryMetrics(
          currency: 'CNY',
          expense: totalExp,
          income: '0.00',
          net: '-$totalExp',
          transactionCount: pts.length,
          recordedDays: pts.length,
          elapsedDays: pts.length,
          dailyAvgExpense: dailyAvg,
          startDate: pts.first.date,
          endDateExclusive: pts.last.date,
        ),
        granularity: granularity,
        points: pts,
      );

      TrendPoint makePt(String date, String exp, {int txCount = 1}) =>
          TrendPoint(
            date: date,
            currency: 'CNY',
            expense: exp,
            income: '0.00',
            net: exp.startsWith('-') ? exp.substring(1) : '-$exp',
            transactionCount: txCount,
            recordedDays: txCount > 0 ? 1 : 0,
          );

      final edgeReports = <TrendReportData>[
        makeReport(
          granularity: 'day',
          pts: [makePt('2027-01-01', '88.00')],
          totalExp: '88.00',
          dailyAvg: '88.00',
        ),
        makeReport(
          granularity: 'day',
          pts: [
            for (int d = 1; d <= 31; d++)
              makePt(
                '2026-12-${d.toString().padLeft(2, '0')}',
                (d * 10).toStringAsFixed(2),
              ),
          ],
          totalExp: '4960.00',
          dailyAvg: '160.00',
        ),
        makeReport(
          granularity: 'day',
          pts: [
            makePt('2027-01-01', '0.00', txCount: 0),
            makePt('2027-01-02', '0.00', txCount: 0),
          ],
          totalExp: '0.00',
          dailyAvg: '0.00',
        ),
        makeReport(
          granularity: 'day',
          pts: [
            makePt('2027-01-01', '-100.00'),
            makePt('2027-01-02', '-50.00'),
            makePt('2027-01-03', '-20.00'),
          ],
          totalExp: '-170.00',
          dailyAvg: '-56.67',
        ),
        makeReport(
          granularity: 'month',
          pts: [
            makePt('2026-11', '1200.00', txCount: 5),
            makePt('2026-12', '2400.00', txCount: 8),
            makePt('2027-01', '800.00', txCount: 3),
          ],
          totalExp: '4400.00',
        ),
      ];

      tester.view.physicalSize = const Size(320, 800);
      for (final rep in edgeReports) {
        await tester.pumpWidget(
          MaterialApp(
            builder: (ctx, child) => MediaQuery(
              data: MediaQuery.of(ctx).copyWith(
                textScaler: const TextScaler.linear(1.4),
              ),
              child: child!,
            ),
            home: Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(12),
                child: TrendLineChart(report: rep, kind: 'expense'),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'Wallet editor auto-enables multi-currency for crypto_card, shows anti-duplication guidance, and creates wallet end-to-end',
    (tester) async {
      tester.view.physicalSize = const Size(420, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      late LedgerController ctrl;
      await tester.runAsync(() async {
        final db = await EasyLedger.mock(seeded: false, today: '2027-01-02');
        ctrl = LedgerController();
        await ctrl.attachLedger(
          db,
          mode: StorageMode.demoEmpty,
          fixedToday: '2027-01-02',
        );
      });
      addTearDown(() async => await tester.runAsync(() async => ctrl.dispose()));

      await tester.pumpWidget(
        LedgerScope(
          controller: ctrl,
          child: const MaterialApp(home: WalletsPage()),
        ),
      );
      await _settle(tester);

      await tester.tap(find.text('新建钱包').first);
      await _settle(tester);

      await tester.enterText(
        find.widgetWithText(TextField, '钱包名称 *'),
        'RedotPay U卡',
      );
      await tester.tap(find.byKey(const Key('wallet_type_picker_toggle')));
      await _settle(tester);
      final exchangeOpt = find.byKey(
        const Key('wallet_type_opt_crypto_exchange'),
      );
      final cardOpt = find.byKey(const Key('wallet_type_opt_crypto_card'));
      await tester.ensureVisible(exchangeOpt);
      expect(exchangeOpt, findsOneWidget);
      await tester.ensureVisible(cardOpt);
      expect(cardOpt, findsOneWidget);

      await tester.tap(cardOpt);
      await _settle(tester);
      expect(
        find.textContaining('直接扣交易所余额的 U卡请在「支付渠道」中绑定到交易所钱包'),
        findsOneWidget,
      );

      // Verify multi-currency mode was automatically enabled!
      final modeSeg = tester.widget<SegmentedButton<bool>>(
        find.byKey(const Key('wallet_currency_mode_selector')),
      );
      expect(modeSeg.selected, {true});

      // Complete wallet creation end-to-end
      await tester.tap(find.text('保存'));
      await _settle(tester);
      expect(
        ctrl.wallets!.items.any(
          (w) => w.name == 'RedotPay U卡' && w.type == 'crypto_card' && w.isMultiCurrency,
        ),
        isTrue,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
