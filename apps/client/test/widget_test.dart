import 'dart:io';

import 'package:easy_ledger/easy_ledger.dart';
import 'package:easy_ledger_client/app.dart';
import 'package:easy_ledger_client/config/app_info.dart';
import 'package:easy_ledger_client/models/ledger_models.dart';
import 'package:easy_ledger_client/pages/adaptive_shell.dart';
import 'package:easy_ledger_client/pages/transaction_form_page.dart';
import 'package:easy_ledger_client/state/ledger_controller.dart';
import 'package:easy_ledger_client/theme/app_theme.dart';
import 'package:easy_ledger_client/utils/formatters.dart';
import 'package:easy_ledger_client/utils/pinyin_search.dart';
import 'package:easy_ledger_client/widgets/amount_text_field.dart';
import 'package:easy_ledger_client/widgets/brand_icon.dart';
import 'package:easy_ledger_client/widgets/category_icon_grid.dart';
import 'package:easy_ledger_client/widgets/confirm_button.dart';
import 'package:easy_ledger_client/widgets/numeric_keypad.dart';
import 'package:easy_ledger_client/widgets/transaction_detail_pane.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

Future<void> _settleIsolate(WidgetTester tester) async {
  for (int i = 0; i < 20; i++) {
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 40)),
    );
    await tester.pump(const Duration(milliseconds: 50));
    if (find.byType(CircularProgressIndicator).evaluate().isEmpty) {
      break;
    }
  }
  await tester.pumpAndSettle();
}

Future<LedgerController> _seededController() async {
  final ctrl = LedgerController();
  final sdk = await EasyLedger.mock(seeded: true, today: '2026-12-19');
  await ctrl.attachLedger(
    sdk,
    mode: StorageMode.demoSeeded,
    fixedToday: '2026-12-19',
  );
  return ctrl;
}

Future<LedgerController> _emptyController() async {
  final ctrl = LedgerController();
  final sdk = await EasyLedger.mock(seeded: false, today: '2026-12-19');
  await ctrl.attachLedger(
    sdk,
    mode: StorageMode.demoEmpty,
    fixedToday: '2026-12-19',
  );
  return ctrl;
}

void main() {
  testWidgets('Mobile FX expense keeps USD price and debits actual CNY',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final ctrl = (await tester.runAsync(_seededController))!;
    addTearDown(() => tester.runAsync(() => ctrl.ledger.close()));
    final bank = ctrl.wallets!.items.firstWhere((w) => !w.prepaid);
    await tester.runAsync(() => ctrl.saveManualRate(
          code: 'USD',
          date: '2026-12-19',
          rate: '7.12',
        ));
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(LedgerScope(
      controller: ctrl,
      child: MaterialApp(navigatorKey: nav, home: const Scaffold()),
    ));
    final result = nav.currentState!.push<TransactionRecord>(
      MaterialPageRoute(
        builder: (_) => TransactionFormPage(initialDraft: {
          'type': 'expense',
          'categoryId': 'cat_food',
          'fromAccountId': bank.accountId,
          'originalMoney': {'currency': 'USD', 'amount': '10.00'},
        }),
      ),
    );
    await _settleIsolate(tester);
    final actual = find.byKey(const Key('mobile_cny_amount'));
    await tester.enterText(actual, '73.58');
    await tester.pumpAndSettle();
    expect(find.byType(BottomNumericKeypad), findsNothing);
    await tester.tap(find.text('数字键盘'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('完成'));
    for (var i = 0; i < 25 && nav.currentState!.canPop(); i++) {
      await _settleIsolate(tester);
    }
    expect(nav.currentState!.canPop(), isFalse);
    final saved = (await result)!;
    expect(saved.originalMoney?.currency, 'USD');
    expect(saved.originalMoney?.amount, '10.00');
    expect(saved.draft['paid']['amount'], '73.58');
    expect(saved.fx?.source, 'actual');
    expect(ctrl.wallets!.balance.amount, '906.42');
  });

  testWidgets('Mobile top-up picker expands parent before selecting child',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final ctrl = (await tester.runAsync(_seededController))!;
    addTearDown(() => tester.runAsync(() => ctrl.ledger.close()));
    await tester.runAsync(() async {
      await ctrl.ledger.call('categories.save', {
        'operationId': EasyLedger.operationId(),
        'name': '餐卡',
        'kind': 'expense',
        'parentId': 'cat_food',
      });
      await ctrl.refreshAll();
    });
    await tester.pumpWidget(LedgerScope(
      controller: ctrl,
      child: const MaterialApp(
        home: TransactionFormPage(initialType: 'merchant_topup'),
      ),
    ));
    await _settleIsolate(tester);
    final toggle = find.byKey(const Key('mobile_topup_category_toggle'));
    final panel = find.byKey(const Key('mobile_topup_category_panel'));
    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: panel, matching: find.text('餐饮')));
    await tester.pumpAndSettle();
    expect(panel, findsOneWidget);
    final child = find.widgetWithText(ChoiceChip, '餐卡');
    await tester.ensureVisible(child);
    await tester.pumpAndSettle();
    await tester.tap(child);
    await tester.pumpAndSettle();
    expect(panel, findsNothing);
    expect(find.text('餐饮 / 餐卡'), findsOneWidget);
  });

  test('KeypadCalculator performs exact integer minor-unit arithmetic', () {
    final calc = KeypadCalculator(digits: 2);
    calc.inputDigit('2');
    calc.inputOperator('+');
    calc.inputDigit('8');
    calc.inputDot();
    calc.inputDigit('5');
    expect(calc.evaluate(), '10.5');

    calc.inputOperator('-');
    calc.inputDigit('0');
    calc.inputDot();
    calc.inputDigit('3');
    calc.inputDigit('5');
    expect(calc.evaluate(), '10.15');

    // JPY (0 decimal digits) ignores dot
    final jpy = KeypadCalculator(digits: 0);
    jpy.inputDigit('5');
    jpy.inputDigit('0');
    jpy.inputDot();
    jpy.inputDigit('0');
    expect(jpy.expression, '500');

    // Pre-filled amount with replaceOnNextDigit replaces on digit, preserves on +/-
    final editReplace = KeypadCalculator(
      digits: 2,
      initial: '20.00',
      replaceOnNextDigit: true,
    );
    editReplace.inputDigit('3');
    editReplace.inputDigit('5');
    expect(editReplace.expression, '35');

    final editAdd = KeypadCalculator(
      digits: 2,
      initial: '20.00',
      replaceOnNextDigit: true,
    );
    editAdd.inputOperator('+');
    editAdd.inputDigit('5');
    expect(editAdd.evaluate(), '25');
  });

  testWidgets('Empty ledger renders onboarding state cleanly', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final ctrl = await tester.runAsync(_emptyController);
    addTearDown(() async => tester.runAsync(() => ctrl!.ledger.close()));

    await tester.pumpWidget(
      EasyLedgerApp(
        controller: ctrl!,
        onSwitchToLocalFile: () async {},
      ),
    );
    await _settleIsolate(tester);

    expect(find.text('欢迎使用 Easy Ledger'), findsOneWidget);
    expect(find.text('创建第一个钱包'), findsOneWidget);
    expect(find.text('体验演示数据'), findsOneWidget);
  });

  testWidgets(
      'Task 1 & 3: Pending CNY (22 -> cancel -> 23.50), USD (10*7.12 -> 67), unpriced & wallet available balance',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final ctrl = await tester.runAsync(() async {
      final c = await _emptyController();
      // Create ordinary bank wallet with opening ¥1,000
      final w = await c.ledger.call('wallets.save', {
        'operationId': EasyLedger.operationId(),
        'name': '招商银行卡',
        'type': 'bank',
        'opening': {'amount': '1000.00', 'currency': 'CNY'},
        'openingDate': '2026-12-01',
      });
      final acct = w['accountId'] as String;

      // 1) Hold ¥22 -> balance 1000, available 978, then cancel -> 1000
      final h1 = await c.createPending({
        'operationId': EasyLedger.operationId(),
        'fromAccountId': acct,
        'categoryId': 'cat_food',
        'orderedAt': '2026-12-19T08:00:00+08:00',
        'note': '待扣测试单',
        'estimatedPaid': {'currency': 'CNY', 'amount': '22.00'},
      });
      expect(c.wallets!.balance.amount, '1000.00');
      expect(c.wallets!.available.amount, '978.00');
      await c.cancelPending(id: h1.id, expectedVersion: h1.version);
      expect(c.wallets!.available.amount, '1000.00');

      // 2) Hold ¥22 -> settle at ¥23.50 -> balance & available both 976.50, 1 posted tx
      final h2 = await c.createPending({
        'operationId': EasyLedger.operationId(),
        'fromAccountId': acct,
        'categoryId': 'cat_food',
        'orderedAt': '2026-12-19T08:30:00+08:00',
        'note': '外卖预付',
        'estimatedPaid': {'currency': 'CNY', 'amount': '22.00'},
      });
      final pv2 = await c.previewSettlement(
        id: h2.id,
        expectedVersion: h2.version,
        settledAt: '2026-12-19T09:00:00+08:00',
        paid: const MoneyValue(amount: '23.50'),
      );
      expect(pv2.difference?.amount, '1.50');
      await c.settlePending(
        id: h2.id,
        expectedVersion: h2.version,
        previewId: pv2.preview.previewId,
        operationId: EasyLedger.operationId(),
      );
      expect(c.wallets!.balance.amount, '976.50');
      expect(c.wallets!.available.amount, '976.50');
      expect(c.dashboard!.allTime.transactionCount, 1);

      // 3) Separate ordinary account with ¥1,000 for USD 10 * 7.12 -> settle 67 & unpriced USD 10
      final w2 = await c.ledger.call('wallets.save', {
        'operationId': EasyLedger.operationId(),
        'name': '外币消费卡',
        'type': 'bank_account',
        'opening': {'amount': '1000.00', 'currency': 'CNY'},
        'openingDate': '2026-12-01',
      });
      final acct2 = w2['accountId'] as String;
      final hUsd = await c.createPending({
        'operationId': EasyLedger.operationId(),
        'fromAccountId': acct2,
        'categoryId': 'cat_service',
        'orderedAt': '2026-12-19T09:00:00+08:00',
        'note': 'Steam 游戏',
        'originalMoney': {'currency': 'USD', 'amount': '10.00'},
        'rate': '7.12',
      });
      expect(hUsd.estimatedPaid?.amount, '71.20');
      expect(c.walletByAccountId(acct2)!.availableBalance.amount, '928.80');

      final pvUsd = await c.previewSettlement(
        id: hUsd.id,
        expectedVersion: hUsd.version,
        settledAt: '2026-12-19T14:00:00+08:00',
        paid: const MoneyValue(amount: '67.00'),
      );
      expect(pvUsd.difference?.amount, '-4.20');
      final settledUsd = await c.settlePending(
        id: hUsd.id,
        expectedVersion: hUsd.version,
        previewId: pvUsd.preview.previewId,
        operationId: EasyLedger.operationId(),
      );
      expect(settledUsd.undoOperationId, isNotNull);
      expect(c.walletByAccountId(acct2)!.availableBalance.amount, '933.00');

      // 4) Unpriced foreign pending order
      await c.createPending({
        'operationId': EasyLedger.operationId(),
        'fromAccountId': acct2,
        'categoryId': 'cat_service',
        'orderedAt': '2026-12-19T15:00:00+08:00',
        'note': '未估价云订阅',
        'originalMoney': {'currency': 'USD', 'amount': '10.00'},
        'unpriced': true,
      });
      expect(c.walletByAccountId(acct2)!.availableComplete, isFalse);
      expect(c.walletByAccountId(acct2)!.unpricedPendingCount, 1);
      return c;
    });
    addTearDown(() async => tester.runAsync(() => ctrl!.ledger.close()));

    await tester.pumpWidget(
      EasyLedgerApp(
        controller: ctrl!,
        onSwitchToLocalFile: () async {},
        initialRoute: AppRoute.wallets,
      ),
    );
    await _settleIsolate(tester);

    // Wallets UI displays balance, pending, available & unpriced warning; no raw account IDs!
    expect(find.textContaining('另有 1 笔待扣款未折算'), findsOneWidget);
    expect(find.textContaining('acct_'), findsNothing);

    // Navigate to PendingPage & verify unpriced order shown
    await tester.tap(find.text('待扣款').first);
    await _settleIsolate(tester);
    expect(find.text('未估价云订阅'), findsOneWidget);
    expect(find.text('未折算'), findsOneWidget);
  });

  testWidgets(
      'Task 2 & 4: Collapsible categories, parent rollup (2+8=10), displayTitle & no tech IDs',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final ctrl = await tester.runAsync(() async {
      final c = await _emptyController();
      final w = await c.ledger.call('wallets.save', {
        'operationId': EasyLedger.operationId(),
        'name': '日常钱包',
        'type': 'wechat',
        'opening': {'amount': '500.00', 'currency': 'CNY'},
        'openingDate': '2026-12-01',
      });
      final acct = w['accountId'] as String;
      // Add sub-categories under 餐饮 (cat_food)
      final breakfast = await c.ledger.call('categories.save', {
        'operationId': EasyLedger.operationId(),
        'name': '早餐',
        'kind': 'expense',
        'parentId': 'cat_food',
      });
      await c.ledger.call('categories.save', {
        'operationId': EasyLedger.operationId(),
        'name': '晚餐',
        'kind': 'expense',
        'parentId': 'cat_food',
      });

      // Post ¥2 directly on 餐饮 (note: 包子) and ¥8 on 早餐 (empty note -> displayTitle = 早餐)
      final pv1 = await c.ledger.call('transactions.preview', {
        'type': 'expense',
        'occurredAt': '2026-12-19T08:00:00+08:00',
        'fromAccountId': acct,
        'categoryId': 'cat_food',
        'note': '包子',
        'paid': {'amount': '2.00', 'currency': 'CNY'},
      });
      await c.ledger.call('transactions.commit', {
        'previewId': pv1['previewId'],
        'operationId': EasyLedger.operationId(),
      });
      final pv2 = await c.ledger.call('transactions.preview', {
        'type': 'expense',
        'occurredAt': '2026-12-19T08:15:00+08:00',
        'fromAccountId': acct,
        'categoryId': breakfast['id'],
        'paid': {'amount': '8.00', 'currency': 'CNY'},
      });
      await c.ledger.call('transactions.commit', {
        'previewId': pv2['previewId'],
        'operationId': EasyLedger.operationId(),
      });
      await c.refreshAll();
      return c;
    });
    addTearDown(() async => tester.runAsync(() => ctrl!.ledger.close()));

    await tester.pumpWidget(
      EasyLedgerApp(
        controller: ctrl!,
        onSwitchToLocalFile: () async {},
        initialRoute: AppRoute.categories,
      ),
    );
    await _settleIsolate(tester);

    // Default collapsed: 早餐 is hidden until 餐饮 is expanded, and zero cat_xxx IDs shown!
    expect(find.text('餐饮'), findsOneWidget);
    expect(find.text('2 个子类'), findsOneWidget);
    expect(find.text('早餐'), findsNothing);
    expect(find.textContaining('cat_'), findsNothing);

    // Tap 餐饮 to expand -> 早餐 & 晚餐 appear
    await tester.tap(find.text('餐饮'));
    await _settleIsolate(tester);
    expect(find.text('早餐'), findsOneWidget);
    expect(find.text('晚餐'), findsOneWidget);

    // Check Transactions page displays unified displayTitle ("包子" & "早餐")
    await tester.tap(find.text('交易明细').first);
    await _settleIsolate(tester);
    expect(find.text('包子'), findsWidgets);
    expect(find.text('早餐'), findsWidgets);
    expect(find.textContaining('tx_'), findsNothing);

    // Check Reports parent rollup: 餐饮合计 ¥10.00 (2 笔)
    await tester.tap(find.text('图表统计').first);
    await _settleIsolate(tester);
    expect(find.text('¥10.00', findRichText: true), findsWidgets);
    expect(find.textContaining('2 笔'), findsWidgets);

    // Open TransactionFormPage on Windows & tap 餐饮 -> 早餐 appears inline!
    await tester.tap(find.text('记一笔').first);
    await _settleIsolate(tester);
    await tester.tap(find.text('餐饮').last);
    await _settleIsolate(tester);
    expect(find.text('早餐'), findsOneWidget);
    expect(find.byType(TransactionFormPage), findsOneWidget);
  });

  testWidgets(
      'Regression A01 seeded dashboard, wallets, dual-view reports & over-refund error',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final ctrl = await tester.runAsync(_seededController);
    addTearDown(() async => tester.runAsync(() => ctrl!.ledger.close()));

    await tester.pumpWidget(
      EasyLedgerApp(
        controller: ctrl!,
        onSwitchToLocalFile: () async {},
      ),
    );
    await _settleIsolate(tester);

    // 1. Dashboard cash view assertions (¥980 available, ¥14 prepaid, ¥20 expense, 1 day, 3 tx)
    expect(find.text('累计记账'), findsOneWidget);
    expect(find.text('1 天'), findsOneWidget);
    expect(find.text('有效交易'), findsOneWidget);
    expect(find.text('3 笔'), findsOneWidget);
    expect(find.byKey(const Key('dashboard_pending_bar')), findsOneWidget);
    expect(find.text('¥980.00', findRichText: true), findsWidgets);
    expect(find.text('¥14.00', findRichText: true), findsWidgets);
    expect(find.text('¥20.00', findRichText: true), findsWidgets);

    // 2. Navigate to Reports & verify Cash vs Consumption dual-view numbers
    // ViewModeSwitcher is unified exclusively in Settings (not duplicated in Dashboard/Reports AppBar or sidebar).
    expect(find.text('实际消费'), findsNothing);
    await tester.tap(find.text('图表统计').first);
    await _settleIsolate(tester);
    expect(find.text('实际消费'), findsNothing);
    expect(find.text('商家充值'), findsWidgets);
    expect(find.text('手续费'), findsWidgets);
    expect(find.text('¥19.00', findRichText: true), findsWidgets);
    expect(find.text('¥1.00', findRichText: true), findsWidgets);

    // Switch statistical view from Settings -> back to Reports
    await tester.tap(find.text('设置与偏好'));
    await _settleIsolate(tester);
    await tester.tap(find.text('实际消费').first);
    await _settleIsolate(tester);
    await tester.tap(find.text('图表统计').first);
    await _settleIsolate(tester);
    expect(find.text('数字服务'), findsWidgets);
    expect(find.text('¥6.00', findRichText: true), findsWidgets);
    expect(find.text('¥5.00', findRichText: true), findsWidgets);

    // 3. Navigate to Transactions, select the ¥8 prepaid_purchase, test over-refund REFUND_LIMIT_EXCEEDED
    await tester.tap(find.text('交易明细').first);
    await _settleIsolate(tester);
    await tester.tap(find.text('-¥8.00', findRichText: true).first);
    await _settleIsolate(tester);

    expect(find.text('剩余可退本金'), findsOneWidget);
    expect(find.text('¥5.00', findRichText: true), findsWidgets);

    await tester.tap(find.text('退款 / 部分退款'));
    await _settleIsolate(tester);

    await tester.enterText(
      find.widgetWithText(TextField, '退还本金'),
      '6.00',
    );
    await tester.pump();
    await tester.tap(find.text('预览退款影响'));
    await _settleIsolate(tester);

    expect(find.textContaining('超出可退限额'), findsOneWidget);
    expect(find.textContaining('¥5.00'), findsWidgets);
  });

  testWidgets(
      'Offline SQLite file persistence survives close & reopen + Android quick form keypad',
      (tester) async {
    final tmpDir = await tester.runAsync(
      () => Directory.systemTemp.createTemp('easy_ledger_ui_v2_test_'),
    );
    final dbFile = p.join(tmpDir!.path, 'ledger.sqlite');
    addTearDown(() async {
      await tester.runAsync(() async {
        if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
      });
    });

    final session1 = await tester.runAsync(() async {
      final l = await EasyLedger.open(path: dbFile);
      final bank = await l.call('wallets.save', {
        'operationId': EasyLedger.operationId(),
        'name': '持久银行卡',
        'type': 'bank',
        'opening': {'amount': '1000.00', 'currency': 'CNY'},
        'openingDate': '2026-12-01',
      });
      final shop = await l.call('wallets.save', {
        'operationId': EasyLedger.operationId(),
        'name': '持久商家',
        'type': 'merchant',
        'openingDate': '2026-12-01',
      });
      final pvTop = await l.call('transactions.preview', {
        'type': 'merchant_topup',
        'note': '商家充值',
        'occurredAt': '2026-12-19T09:00:00+08:00',
        'fromAccountId': bank['accountId'],
        'toAccountId': shop['accountId'],
        'paid': {'amount': '20.00', 'currency': 'CNY'},
        'fee': {
          'mode': 'included',
          'money': {'amount': '1.00', 'currency': 'CNY'},
        },
      });
      await l.call('transactions.commit', {
        'previewId': pvTop['previewId'],
        'operationId': EasyLedger.operationId(),
      });
      await l.close();
      return true;
    });
    expect(session1, isTrue);

    final ctrl2 = await tester.runAsync(() async {
      final c = LedgerController();
      final l = await EasyLedger.open(path: dbFile);
      await c.attachLedger(l, mode: StorageMode.localFile, dbPath: dbFile);
      return c;
    });
    addTearDown(() async => tester.runAsync(() => ctrl2!.ledger.close()));

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      EasyLedgerApp(
        controller: ctrl2!,
        onSwitchToLocalFile: () async {},
        initialRoute: AppRoute.wallets,
      ),
    );
    await _settleIsolate(tester);

    expect(find.text('持久银行卡'), findsOneWidget);
    expect(find.text('持久商家'), findsOneWidget);
    expect(find.text('¥980.00', findRichText: true), findsWidgets);
    expect(find.text('¥19.00', findRichText: true), findsWidgets);

    // Tap fixed bottom bar "+" button on Android (Option B) to verify 4-column category grid + bottom numeric keypad!
    expect(find.byType(FloatingActionButton), findsNothing);
    await tester.tap(find.byKey(const Key('mobile_quick_add_btn')));
    await _settleIsolate(tester);
    expect(find.byType(BottomNumericKeypad), findsOneWidget);
    await tester.tap(find.text('5').last);
    await tester.tap(find.text('0').last);
    await tester.pump();
    expect(find.textContaining('50'), findsWidgets);
  });

  testWidgets(
      'Narrow mobile (360x800): Wallet editor, Settings & Currency dialog render cleanly with v0.1.1 and no verbose copy',
      (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final ctrl = await tester.runAsync(_seededController);
    addTearDown(() async => tester.runAsync(() => ctrl!.ledger.close()));

    await tester.pumpWidget(
      EasyLedgerApp(
        controller: ctrl!,
        onSwitchToLocalFile: () async {},
        initialRoute: AppRoute.wallets,
      ),
    );
    await _settleIsolate(tester);

    // Tap "新建" on narrow Wallets AppBar -> full-screen form modal opens without overflow
    await tester.tap(find.text('新建'));
    await _settleIsolate(tester);
    expect(find.text('新建钱包'), findsOneWidget);
    expect(find.text('资金性质：可提现余额账户'), findsOneWidget);
    expect(find.textContaining('支持已扣款与待扣款预付支出'), findsNothing);
    // Opening balance starts empty with hintText '0.00' (typing '231' never yields '0.00231')
    final openingField = find.widgetWithText(AmountTextField, '期初余额');
    expect(openingField, findsOneWidget);
    await tester.tap(openingField);
    await tester.pump();
    await tester.enterText(openingField, '231');
    await tester.pump();
    final openingTf = tester.widget<AmountTextField>(openingField);
    expect(openingTf.controller.text, '231');
    expect(tester.takeException(), isNull);

    // Close modal & navigate to Settings via bottom "更多" -> "设置" on narrow mobile
    await tester.tap(find.byIcon(Icons.close_rounded));
    await _settleIsolate(tester);

    await tester.tap(find.text('更多'));
    await _settleIsolate(tester);
    await tester.ensureVisible(find.text('设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('设置'));
    await _settleIsolate(tester);

    expect(find.textContaining('v0.1.0'), findsNothing);
    expect(find.textContaining('第五阶段'), findsNothing);
    expect(tester.takeException(), isNull);

    // Scroll down to "更多选项" to verify dynamic version display (v0.3.0) and clean ExpansionTile
    await tester.scrollUntilVisible(
      find.text('更多选项'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.textContaining(AppInfo.displayVersion), findsOneWidget);
    expect(AppInfo.displayVersion, 'v0.4.19');
    expect(AppInfo.fullVersion, 'v0.4.19+29');
    await tester.tap(find.text('更多选项'));
    await _settleIsolate(tester);
    await tester.ensureVisible(find.text('显示 AI 入口占位'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // Enable AI placeholder preview & return to full More page via native Back button
    await tester.tap(find.text('显示 AI 入口占位'));
    await _settleIsolate(tester);
    await tester.tap(find.byTooltip('返回'));
    await _settleIsolate(tester);
    // Full-page More shows Wallets, Pending, Ledgers, Categories, Templates, Trash, AI Assistant, Settings without clipping!
    expect(find.text('多账本管理'), findsOneWidget);
    await tester.ensureVisible(find.text('AI 助手'));
    await tester.pumpAndSettle();
    expect(find.text('AI 助手'), findsOneWidget);

    // Push into Settings again & open Currency & Rates modal on narrow 360px screen (searchable add, no manual rate form)
    await tester.ensureVisible(find.text('设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('设置'));
    await _settleIsolate(tester);
    await tester.tap(find.text('外币与汇率'));
    await _settleIsolate(tester);
    expect(find.text('外币与汇率'), findsWidgets);
    expect(find.text('保存手动汇率'), findsNothing);
    await tester.tap(find.text('添加外币'));
    await _settleIsolate(tester);
    await tester.enterText(find.byType(TextField).first, '加元');
    await tester.pump();
    expect(find.textContaining('CAD · 加元'), findsOneWidget);
    // Close Currency modal -> back to More -> switch to Reports & Dashboard at 360px with AI enabled (zero overflow!)
    await tester.tap(find.text('完成'));
    await _settleIsolate(tester);
    await tester.tap(find.byTooltip('返回'));
    await _settleIsolate(tester);
    await tester.tap(find.text('统计'));
    await _settleIsolate(tester);
    await tester.scrollUntilVisible(
      find.text('分类构成'),
      250,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('分类构成'), findsOneWidget);
    await tester.tap(find.text('首页'));
    await _settleIsolate(tester);
    expect(find.text('首页'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('AmountTextField selects all pre-filled value on focus', (tester) async {
    final ctrl = TextEditingController(text: '22.00');
    addTearDown(ctrl.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: AmountTextField(
              controller: ctrl,
              labelText: '实际扣款金额',
              hintText: '0.00',
              prefixText: '¥ ',
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byType(AmountTextField));
    await tester.pumpAndSettle();
    expect(ctrl.selection.baseOffset, 0);
    expect(ctrl.selection.extentOffset, 5);
  });

  testWidgets(
      'v0.1.3: Icon library (60+), direct save without preview, centered transfer & AppToast 3s countdown + swipe',
      (tester) async {
    expect(LedgerIcons.categoryIcons.length, greaterThanOrEqualTo(60));

    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final ctrl = await tester.runAsync(_seededController);
    addTearDown(() async => tester.runAsync(() => ctrl!.ledger.close()));

    await tester.pumpWidget(
      EasyLedgerApp(
        controller: ctrl!,
        onSwitchToLocalFile: () async {},
      ),
    );
    await _settleIsolate(tester);

    // Verify renamed sidebar labels: "图表统计" & "钱包"
    expect(find.text('图表统计'), findsOneWidget);
    expect(find.text('钱包'), findsOneWidget);

    // Open TransactionFormPage on Windows: verify direct save without clicking Preview
    await tester.tap(find.text('记一笔').first);
    await _settleIsolate(tester);
    await tester.enterText(
      find.widgetWithText(AmountTextField, '实付金额'),
      '15.50',
    );
    await tester.pump();
    // Click "保存" directly (no need to click "预览" first!)
    await tester.tap(find.text('保存'));
    // Wait for isolate commit + route pop without letting pumpAndSettle fast-forward 3s countdown.
    for (int i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      if (find.text('已保存到本机').evaluate().isNotEmpty) break;
    }
    await tester.pump(const Duration(milliseconds: 100));

    // Top AppToast appears with countdown and "撤销" action button, and can be swiped away cleanly
    expect(find.text('已保存到本机'), findsOneWidget);
    expect(find.text('撤销'), findsOneWidget);
    await tester.drag(find.text('已保存到本机'), const Offset(140, 0));
    await tester.pumpAndSettle();
    expect(find.text('已保存到本机'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'Phase 2 (v0.2.0): Multi-ledger scoping, category sorting, advanced filters, topup template & period comparison',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final ctrl = await tester.runAsync(() async {
      final c = await _seededController();
      // Create a second independent ledger: 旅行账本
      final trip = await c.saveLedger(
        name: '旅行账本',
        description: '日本自由行专项',
        icon: 'flight',
        color: '#2563EB',
      );
      // Create a wallet with earlier openingDate so both Nov & Dec transactions can be recorded
      final tripWallet = await c.ledger.call('wallets.save', {
        'operationId': EasyLedger.operationId(),
        'name': '旅行专用卡',
        'type': 'bank',
        'opening': {'amount': '500.00', 'currency': 'CNY'},
        'openingDate': '2026-10-01',
      });
      final tripAcct = tripWallet['accountId'] as String;
      // Post ¥100 in 旅行账本 in current month (2026-12) and ¥50 in previous month (2026-11)
      final pv1 = await c.ledger.call('transactions.preview', {
        'type': 'expense',
        'ledgerId': trip.id,
        'occurredAt': '2026-12-18T10:00:00+08:00',
        'fromAccountId': tripAcct,
        'categoryId': 'cat_food',
        'note': '京都拉面',
        'paid': {'amount': '100.00', 'currency': 'CNY'},
      });
      await c.ledger.call('transactions.commit', {
        'previewId': pv1['previewId'],
        'operationId': EasyLedger.operationId(),
      });
      final pvPrev = await c.ledger.call('transactions.preview', {
        'type': 'expense',
        'ledgerId': trip.id,
        'occurredAt': '2026-11-18T10:00:00+08:00',
        'fromAccountId': tripAcct,
        'categoryId': 'cat_food',
        'note': '行前准备',
        'paid': {'amount': '50.00', 'currency': 'CNY'},
      });
      await c.ledger.call('transactions.commit', {
        'previewId': pvPrev['previewId'],
        'operationId': EasyLedger.operationId(),
      });
      await c.refreshAll();
      return c;
    });
    addTearDown(() async => tester.runAsync(() => ctrl!.ledger.close()));

    await tester.pumpWidget(
      EasyLedgerApp(
        controller: ctrl!,
        onSwitchToLocalFile: () async {},
      ),
    );
    await _settleIsolate(tester);

    // 1. Default global switcher opens on 日常账本 (20 in Dec); switching to 全部账本 shows 120, then 旅行账本 shows 100
    expect(ctrl.activeLedgerId, 'ledger_daily');
    expect(find.text('¥20.00', findRichText: true), findsWidgets);
    await tester.runAsync(() => ctrl.setActiveLedger(null));
    await _settleIsolate(tester);
    expect(find.text('全部账本'), findsWidgets);
    expect(find.text('¥120.00', findRichText: true), findsWidgets);

    // Switch to 旅行账本 via sidebar ledger switcher -> Dashboard filters to ¥100.00
    await tester.tap(find.text('全部账本').first);
    await _settleIsolate(tester);
    await tester.tap(find.text('旅行账本').last);
    await _settleIsolate(tester);
    await _settleIsolate(tester);
    expect(find.text('¥100.00', findRichText: true), findsWidgets);

    // 2. Reports page shows period-over-period comparison ("较上期" & "支出环比上期")
    await tester.tap(find.text('图表统计').first);
    await _settleIsolate(tester);
    expect(find.textContaining('较上期'), findsWidgets);
    await tester.scrollUntilVisible(
      find.text('支出环比上期'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('支出环比上期'), findsOneWidget);

    // 3. Transactions page shows unified filter panel (common + min/max amount, currency, sort, refund toggle)
    await tester.tap(find.text('交易明细').first);
    await _settleIsolate(tester);
    expect(find.text('京都拉面'), findsWidgets);
    await tester.tap(find.byKey(const Key('tx_filter_toggle_chip')));
    await _settleIsolate(tester);
    expect(find.text('最小金额 (CNY)'), findsOneWidget);
    expect(find.text('仅看退款相关'), findsOneWidget);

    // 4. Categories page supports persisted custom drag-to-reorder sorting
    await tester.tap(find.text('分类管理').first);
    await _settleIsolate(tester);
    await tester.tap(find.text('调整排序'));
    await _settleIsolate(tester);
    expect(find.text('完成排序'), findsOneWidget);
    expect(find.byIcon(Icons.drag_handle_rounded), findsWidgets);

    // 5. Templates page supports merchant_topup (余额充值) template type
    await tester.tap(find.text('记账模板').first);
    await _settleIsolate(tester);
    await tester.tap(find.text('新建模板').first);
    await _settleIsolate(tester);
    expect(find.text('余额充值'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'Phase 3 (v0.3.0): Schedules calendar & overdue dialog, CSV import preview & Encrypted backup UI',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final ctrl = await tester.runAsync(() async {
      final c = await _seededController();
      final bank = c.wallets!.items.firstWhere((w) => !w.prepaid);
      // Create an interval_days=3 schedule starting 2026-12-16 -> overdue on 2026-12-19!
      await c.saveSchedule({
        'name': '每三天买菜',
        'startDate': '2026-12-16',
        'mode': 'pending_confirmation',
        'rule': {'frequency': 'interval_days', 'interval': 3},
        'draft': {
          'type': 'expense',
          'fromAccountId': bank.accountId,
          'categoryId': 'cat_food',
          'paid': {'currency': 'CNY', 'amount': '22.00'},
          'ledgerId': 'ledger_daily',
        },
      });
      // Create a USD subscription with explicit manual rate 7.12
      await c.saveSubscription({
        'name': '云服务会员',
        'merchant': 'CloudHost',
        'price': {'currency': 'USD', 'amount': '10.00'},
        'rate': '7.12',
        'fromAccountId': bank.accountId,
        'categoryId': 'cat_service',
        'ledgerId': 'ledger_daily',
        'startDate': '2026-12-20',
        'mode': 'auto_post',
        'rule': {'frequency': 'monthly', 'interval': 1, 'dayOfMonth': 20},
      });
      return c;
    });
    addTearDown(() async => tester.runAsync(() => ctrl!.ledger.close()));

    await tester.pumpWidget(
      EasyLedgerApp(
        controller: ctrl!,
        onSwitchToLocalFile: () async {},
      ),
    );
    for (int i = 0; i < 20; i++) {
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 50));
      if (find.text('到期与漏期计划处理').evaluate().isNotEmpty) break;
    }
    await _settleIsolate(tester);

    // 1. Startup syncDue automatically opens the overdue catch-up dialog!
    expect(find.text('到期与漏期计划处理'), findsOneWidget);
    expect(find.text('每三天买菜'), findsWidgets);
    await tester.tap(find.text('稍后处理'));
    await _settleIsolate(tester);

    // 2. Dashboard shows upcoming card with overdue count
    expect(find.text('即将到期计划'), findsOneWidget);

    // 3. Navigate to Schedules page -> verify calendar & rules tabs
    await tester.tap(find.text('周期计划').first);
    await _settleIsolate(tester);
    expect(find.text('计划日历'), findsOneWidget);
    expect(find.text('每三天买菜'), findsWidgets);
    await tester.tap(find.text('周期规则'));
    await _settleIsolate(tester);
    expect(find.text('订阅托管'), findsOneWidget);

    // 4. Navigate to Settings -> CSV & ZIP Import/Export page -> paste CSV & preview
    await tester.tap(find.text('设置与偏好'));
    await _settleIsolate(tester);
    await tester.ensureVisible(find.text('CSV 与 ZIP 导入导出'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('CSV 与 ZIP 导入导出'));
    await _settleIsolate(tester);
    await tester.ensureVisible(find.text('通用明细 CSV'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('通用明细 CSV'));
    await _settleIsolate(tester);
    await tester.tap(find.text('粘贴 CSV 文本'));
    await _settleIsolate(tester);
    final bankId = ctrl.wallets!.items.firstWhere((w) => !w.prepaid).accountId;
    await tester.enterText(
      find.byType(TextField).last,
      'date,type,accountId,categoryId,amount,note\n2026-12-19,expense,$bankId,cat_food,12.00,导入早餐',
    );
    await tester.pump();
    await tester.ensureVisible(find.text('预览校验'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('预览校验'));
    for (int i = 0; i < 20; i++) {
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 50));
      if (find.text('校验中...').evaluate().isEmpty &&
          find.textContaining('拟新增').evaluate().isNotEmpty) {
        break;
      }
    }
    await tester.scrollUntilVisible(
      find.text('校验通过，可确认导入'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    expect(find.text('校验通过，可确认导入'), findsOneWidget);

    // 6. Go back to Settings -> open Encrypted Backup & WebDAV page
    await tester.tap(find.byTooltip('返回'));
    await _settleIsolate(tester);
    await tester.ensureVisible(find.text('加密备份与 WebDAV'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('加密备份与 WebDAV'));
    await _settleIsolate(tester);
    expect(find.text('创建完整快照备份 (.elb)'), findsOneWidget);
    await tester.tap(find.text('WebDAV 远程备份'));
    await _settleIsolate(tester);
    expect(find.text('WebDAV 服务器配置'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'Phase 3.1 (v0.3.1): Expanded 130+ icon library & smart match, cross-ledger linking & batch ops UI',
      (tester) async {
    // 1. Verify expanded icon library (>130 icons), search & smart name fallback
    expect(LedgerIcons.categoryIcons.length, greaterThanOrEqualTo(130));
    expect(LedgerIcons.suggestCategoryIconKey('coin', 'expense'), 'coin');
    expect(LedgerIcons.suggestCategoryIconKey('订阅', 'expense'), 'subscription');
    expect(LedgerIcons.suggestCategoryIconKey('报销', 'income'), 'reimburse');
    expect(LedgerIcons.suggestCategoryIconKey('拼车', 'income'), 'carpool');
    expect(LedgerIcons.suggestCategoryIconKey('aa', 'income'), 'aa');
    expect(LedgerIcons.suggestCategoryIconKey('出售', 'income'), 'sell');
    expect(LedgerIcons.suggestCategoryIconKey('礼金', 'income'), 'gift_money');
    expect(LedgerIcons.suggestCategoryIconKey('退款', 'income'), 'refund_in');
    expect(LedgerIcons.searchCategoryIcons('coin'), isNotEmpty);
    expect(LedgerIcons.searchCategoryIcons('报销'), isNotEmpty);

    // 2. End-to-end UI: cross-ledger linking + batch preview/commit/undo
    tester.view.physicalSize = const Size(1280, 840);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final ctrl = await tester.runAsync(() async {
      final c = await _emptyController();
      final bank = await c.ledger.call('wallets.save', {
        'operationId': EasyLedger.operationId(),
        'name': '招商银行卡',
        'type': 'bank',
        'opening': {'currency': 'CNY', 'amount': '10000.00'},
        'openingDate': '2026-12-01',
      });
      final trip = await c.saveLedger(name: '旅行账本');
      Future<void> addExp(String amount, String note, List<String> links) async {
        final pv = await c.ledger.call('transactions.preview', {
          'type': 'expense',
          'fromAccountId': bank['accountId'],
          'categoryId': 'cat_food',
          'paid': {'currency': 'CNY', 'amount': amount},
          'occurredAt': '2026-12-19T10:00:00+08:00',
          'ledgerId': trip.id,
          'note': note,
          if (links.isNotEmpty) 'linkedLedgerIds': links,
        });
        await c.ledger.call('transactions.commit', {
          'operationId': EasyLedger.operationId(),
          'previewId': pv['previewId'],
        });
      }

      await addExp('3500.00', '旅行机票', ['ledger_daily']);
      await addExp('1800.00', '旅行酒店', const []);
      await c.setActiveLedger(null);
      await c.refreshAll();
      return c;
    });
    addTearDown(() async => tester.runAsync(() => ctrl!.ledger.close()));

    await tester.pumpWidget(
      EasyLedgerApp(
        controller: ctrl!,
        onSwitchToLocalFile: () async {},
      ),
    );
    await _settleIsolate(tester);

    // Navigate to Transactions -> verify cross-ledger badge & batch multi-select
    await tester.tap(find.text('交易明细').first);
    await _settleIsolate(tester);
    expect(find.text('旅行机票'), findsWidgets);
    expect(find.text('计入·日常账本'), findsOneWidget);

    // Enter batch selection mode -> select all -> open batch change_category preview -> commit
    await tester.tap(find.text('批量管理'));
    await _settleIsolate(tester);
    await tester.tap(find.textContaining('全选本页'));
    await _settleIsolate(tester);
    await tester.tap(find.text('改分类'));
    await _settleIsolate(tester);
    expect(find.text('批量修改分类'), findsOneWidget);
    // Switch target category to something else or verify preview rendered
    expect(find.textContaining('作用范围：已勾选的 2 笔交易'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await _settleIsolate(tester);

    // Open batch cross-ledger link modal -> verify preview
    await tester.tap(find.text('跨账本关联').first);
    await _settleIsolate(tester);
    expect(find.text('批量跨账本关联'), findsOneWidget);
    expect(find.textContaining('拟生效 1 笔，跳过 1 笔'), findsOneWidget);
    await tester.tap(find.textContaining('确认执行（1 笔）'));
    for (int i = 0; i < 20; i++) {
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 50));
      if (find.text('计入·日常账本').evaluate().length == 2) break;
    }
    await _settleIsolate(tester);

    // Both transactions are now linked to daily ledger (2 badges)!
    expect(find.text('计入·日常账本'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'Phase 4 (v0.4.0): Category delete & drag-sort, trash.empty undo toast, and SyncPage offline/tabs UI',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 840);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final ctrl = await tester.runAsync(() async {
      final c = await _seededController();
      // Soft-delete one transaction so TrashPage has an item ready to empty & undo
      final list = await c.ledger.call('transactions.search');
      final firstTx = (list['items'] as List).first as Map;
      await c.ledger.call('transactions.delete', {
        'id': firstTx['id'],
        'expectedVersion': firstTx['version'],
        'operationId': EasyLedger.operationId(),
      });
      await c.refreshAll();
      return c;
    });
    addTearDown(() async => tester.runAsync(() => ctrl!.ledger.close()));

    await tester.pumpWidget(
      EasyLedgerApp(
        controller: ctrl!,
        onSwitchToLocalFile: () async {},
      ),
    );
    await _settleIsolate(tester);

    // 1. Offline mode: Dashboard has zero sync conflict/pause badges
    expect(ctrl.syncStatus.enabled, isFalse);
    expect(find.text('已同步'), findsNothing);
    expect(find.text('同步暂停'), findsNothing);

    // 2. Navigate to Categories: verify Delete button & drag handle in sort mode
    await tester.tap(find.text('分类管理').first);
    await _settleIsolate(tester);
    expect(find.byIcon(Icons.delete_outline_rounded), findsWidgets);
    await tester.tap(find.text('调整排序'));
    await _settleIsolate(tester);
    expect(find.byIcon(Icons.drag_handle_rounded), findsWidgets);
    await tester.tap(find.text('完成排序'));
    await _settleIsolate(tester);

    // 3. Navigate to TrashPage -> Empty trash -> verify Undo toast & restore!
    await tester.tap(find.text('回收站').first);
    await _settleIsolate(tester);
    expect(find.text('清空'), findsOneWidget);
    await tester.tap(find.text('清空'));
    await _settleIsolate(tester);
    await tester.tap(find.text('确认清空'));
    for (int i = 0; i < 15; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      if (find.text('回收站已清空').evaluate().isNotEmpty) break;
    }
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.text('回收站已清空'), findsOneWidget);
    expect(find.text('撤销'), findsOneWidget);
    await tester.tap(find.text('撤销'));
    for (int i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      if (find.text('清空').evaluate().isNotEmpty) break;
    }
    await _settleIsolate(tester);
    // After undo, the deleted transaction is back in trash!
    expect(find.text('清空'), findsOneWidget);

    // 4. Navigate to Settings -> 多端同步与云端协作 -> verify 3 tabs render cleanly
    await tester.tap(find.text('设置与偏好'));
    await _settleIsolate(tester);
    await tester.ensureVisible(find.text('多端同步与云端协作'));
    await tester.pumpAndSettle();
    expect(find.textContaining('纯本地离线'), findsOneWidget);
    await tester.tap(find.text('多端同步与云端协作'));
    await _settleIsolate(tester);
    expect(find.text('纯本地离线模式'), findsOneWidget);
    await tester.tap(find.text('冲突处理'));
    await _settleIsolate(tester);
    expect(find.text('当前无未处理同步冲突'), findsOneWidget);
    await tester.tap(find.text('云端调度与设备'));
    await _settleIsolate(tester);
    expect(find.text('绑定 VPS 后可管理云端调度与多设备'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'v0.4.1: Mobile categories overflow menu & aligned arrows, local proxy settings & unlinked-account expense',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final ctrl = await tester.runAsync(_seededController);
    addTearDown(() async => tester.runAsync(() => ctrl!.ledger.close()));

    await tester.pumpWidget(
      EasyLedgerApp(
        controller: ctrl!,
        onSwitchToLocalFile: () async {},
        initialRoute: AppRoute.categories,
      ),
    );
    await _settleIsolate(tester);

    // 1. Mobile categories: compact overflow menu + aligned arrows on every top-level category (even leaves!)
    expect(find.byIcon(Icons.more_vert_rounded), findsWidgets);
    expect(find.byIcon(Icons.keyboard_arrow_right_rounded), findsWidgets);
    // Tap a leaf category ("交通") -> animates downward without crashing or overflow
    await tester.tap(find.text('交通'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // 2. Open Settings -> 网络代理 -> pick 本地代理 & save
    await tester.tap(find.text('更多'));
    await _settleIsolate(tester);
    await tester.ensureVisible(find.text('设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('设置'));
    await _settleIsolate(tester);
    await tester.ensureVisible(find.text('网络代理'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('网络代理'));
    await _settleIsolate(tester);
    await tester.tap(find.text('本地代理'));
    await _settleIsolate(tester);
    await tester.tap(find.text('Clash · 7897'));
    await tester.pump();
    await tester.tap(find.text('保存'));
    await _settleIsolate(tester);
    expect(find.text('自定义代理 · 127.0.0.1:7897'), findsOneWidget);

    // 3. Record an unlinked-account expense on mobile form
    await tester.tap(find.byTooltip('返回'));
    await _settleIsolate(tester);
    await tester.tap(find.byKey(const Key('mobile_quick_add_btn')));
    await _settleIsolate(tester);
    // Tap wallet pill -> pick 不关联账户
    await tester.tap(find.text('示例银行卡').first);
    await _settleIsolate(tester);
    await tester.tap(find.text('不关联账户'));
    await _settleIsolate(tester);
    expect(find.text('不关联账户'), findsOneWidget);
    // Enter ¥25 and submit via keypad
    await tester.tap(find.text('2').last);
    await tester.tap(find.text('5').last);
    await tester.pump();
    await tester.tap(find.text('完成'));
    for (int i = 0; i < 15; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      if (find.byType(TransactionFormPage).evaluate().isEmpty) break;
    }
    await _settleIsolate(tester);
    // Bank balance stays untouched at ¥980.00!
    expect(ctrl.wallets!.balance.amount, '980.00');
    expect(tester.takeException(), isNull);
  });

  test('v0.4.2: LedgerFormat converts UTC Z timestamps to local time while preserving explicit offsets', () {
    // Explicit offset preserved verbatim
    expect(
      LedgerFormat.shortDateTime('2026-12-20T01:19:00+08:00'),
      '2026-12-20 01:19',
    );
    expect(LedgerFormat.shortTime('2026-12-20T01:19:00+08:00'), '01:19');

    // UTC Z converted to local DateTime
    final utcSample = '2026-12-19T17:19:00Z';
    final expectedLocal = DateTime.parse(utcSample).toLocal();
    final hh = expectedLocal.hour.toString().padLeft(2, '0');
    final mm = expectedLocal.minute.toString().padLeft(2, '0');
    expect(
      LedgerFormat.shortDateTime(utcSample),
      '${LedgerFormat.dateYmd(expectedLocal)} $hh:$mm',
    );
    expect(LedgerFormat.shortTime(utcSample), '$hh:$mm');

    // Explicit selectable timezone overrides display immediately
    LedgerFormat.displayTimezone = '+09:00';
    expect(LedgerFormat.shortDateTime(utcSample), '2026-12-20 02:19');
    expect(LedgerFormat.shortTime(utcSample), '02:19');
    LedgerFormat.displayTimezone = '-05:00';
    expect(LedgerFormat.shortDateTime(utcSample), '2026-12-19 12:19');
    LedgerFormat.displayTimezone = 'system';
  });

  testWidgets(
      'v0.4.3: Dashboard 3-wallet cap + customizer, Templates mobile card & inline icon category picker, no parent dropdown, clean 加载更多',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final ctrl = await tester.runAsync(() async {
      final c = await _seededController();
      // Add 2 more wallets (total 4 active wallets) to trigger >3 cap
      await c.ledger.call('wallets.save', {
        'operationId': EasyLedger.operationId(),
        'name': '微信零钱',
        'type': 'wechat',
        'currency': 'CNY',
        'openingBalance': '120.00',
      });
      await c.ledger.call('wallets.save', {
        'operationId': EasyLedger.operationId(),
        'name': '支付宝余额',
        'type': 'alipay',
        'currency': 'CNY',
        'openingBalance': '300.00',
      });
      // Save a template to verify compact mobile card layout
      final firstBank = c.wallets!.items.firstWhere((w) => !w.prepaid);
      final firstPrepaid = c.wallets!.items.firstWhere((w) => w.prepaid);
      await c.ledger.call('templates.save', {
        'operationId': EasyLedger.operationId(),
        'name': '交通卡充值',
        'draft': {
          'type': 'merchant_topup',
          'fromAccountId': firstBank.accountId,
          'toAccountId': firstPrepaid.accountId,
          'categoryId': 'cat_topup',
          'paid': {'amount': '20.00', 'currency': 'CNY'},
        },
      });
      // Seed 32 transactions so pagination shows the "加载更多" button
      for (var i = 0; i < 32; i++) {
        final pv = await c.ledger.call('transactions.preview', {
          'type': 'expense',
          'occurredAt':
              '2026-12-19T08:${(i % 60).toString().padLeft(2, '0')}:00+08:00',
          'fromAccountId': firstBank.accountId,
          'categoryId': 'cat_food',
          'paid': {'amount': '1.00', 'currency': 'CNY'},
          'note': '测试明细 #$i',
        });
        await c.ledger.call('transactions.commit', {
          'previewId': pv['previewId'],
          'operationId': EasyLedger.operationId(),
        });
      }
      await c.refreshAll();
      return c;
    });
    addTearDown(() => ctrl!.dispose());

    await tester.pumpWidget(
      EasyLedgerApp(
        controller: ctrl!,
        onSwitchToLocalFile: () async {},
      ),
    );
    await _settleIsolate(tester);

    // 1. Dashboard shows unified labels & 3-wallet cap with "+1 个更多" + "自定义展示"
    expect(find.text('可提现余额'), findsOneWidget);
    expect(find.text('不可提现余额'), findsOneWidget);
    expect(find.text('+1 个更多'), findsOneWidget);
    expect(find.byKey(const Key('dashboard_customize_wallets_btn')), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 2. Open Transactions tab -> verify plain "加载更多" without "(已显示 ...)"
    await tester.tap(find.text('明细'));
    await _settleIsolate(tester);
    await tester.scrollUntilVisible(
      find.text('加载更多'),
      400,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    expect(find.text('加载更多'), findsOneWidget);
    expect(find.textContaining('已显示'), findsNothing);
    expect(tester.takeException(), isNull);

    // 3. Navigate via 更多 -> 分类管理 -> 新建 has NO 父分类 dropdown
    await tester.tap(find.text('更多'));
    await _settleIsolate(tester);
    await tester.ensureVisible(find.text('分类管理'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('分类管理'));
    await _settleIsolate(tester);
    await tester.tap(find.text('新建'));
    await _settleIsolate(tester);
    expect(find.text('父分类'), findsNothing);
    await tester.tap(find.byIcon(Icons.close_rounded));
    await _settleIsolate(tester);
    await tester.tap(find.byTooltip('返回'));
    await _settleIsolate(tester);

    // 4. Open 记账模板 on mobile -> card has zero overflow & inline icon category picker works
    await tester.ensureVisible(find.text('记账模板'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('记账模板'));
    await _settleIsolate(tester);
    expect(find.text('交通卡充值'), findsOneWidget);
    expect(find.text('套用记账'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('新建'));
    await _settleIsolate(tester);
    expect(find.text('余额充值'), findsOneWidget);
    expect(find.byKey(const Key('template_category_inline_panel')), findsNothing);
    await tester.ensureVisible(
      find.byKey(const Key('template_category_picker_toggle')),
    );
    await tester.tap(find.byKey(const Key('template_category_picker_toggle')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('template_category_inline_panel')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'v0.4.4: Multi-currency wallets, Payment channels tab & form picker, Schedules 1-row buttons, Currency sort without subtitle, Reports drilldown sort',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final ctrl = await tester.runAsync(() async {
      final c = await _seededController();
      final bank = c.wallets!.items.firstWhere((w) => !w.prepaid);
      // Enable USD pocket on bank wallet
      await c.saveWalletPocket(
        walletId: bank.id,
        currency: 'USD',
        opening: '50.00',
        expectedVersion: bank.version,
      );
      // Create a payment channel bound to bank wallet
      await c.savePaymentChannel(
        name: '微信支付',
        icon: 'wechat',
        color: '#16A34A',
        walletIds: [bank.id],
      );
      // Create a schedule rule to verify single-row 4 buttons
      await c.saveSchedule({
        'name': '宽基定投',
        'startDate': '2026-12-21',
        'mode': 'auto_post',
        'rule': {'frequency': 'weekdays', 'interval': 1},
        'draft': {
          'type': 'expense',
          'fromAccountId': bank.accountId,
          'categoryId': 'cat_food',
          'paid': {'currency': 'CNY', 'amount': '10.00'},
          'ledgerId': 'ledger_daily',
        },
      });
      await c.refreshAll();
      return c;
    });
    addTearDown(() => ctrl!.dispose());

    await tester.pumpWidget(
      EasyLedgerApp(
        controller: ctrl!,
        onSwitchToLocalFile: () async {},
        initialRoute: AppRoute.wallets,
      ),
    );
    await _settleIsolate(tester);

    // 1. Wallets page shows USD pocket chip with real symbol ($50.00), 多币种 button (because CNY+USD = 2 currencies) & Payment Channels tab
    expect(find.text('\$50.00'), findsOneWidget);
    expect(find.text('多币种'), findsOneWidget);
    expect(find.byKey(const Key('wallets_section_tabs')), findsOneWidget);
    await tester.tap(find.textContaining('支付渠道'));
    await _settleIsolate(tester);
    expect(find.text('微信支付'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 2. Schedules rules tab shows single-row 4 buttons: 修改 / 暂停 / 结束 / 归档
    await tester.pumpWidget(
      EasyLedgerApp(
        key: const ValueKey('v05_schedules'),
        controller: ctrl,
        onSwitchToLocalFile: () async {},
        initialRoute: AppRoute.schedules,
      ),
    );
    await _settleIsolate(tester);
    await tester.tap(find.text('周期规则'));
    await _settleIsolate(tester);
    expect(find.text('修改'), findsOneWidget);
    expect(find.text('暂停'), findsOneWidget);
    expect(find.text('结束'), findsOneWidget);
    expect(find.text('归档'), findsOneWidget);
    expect(find.text('修改未来'), findsNothing);
    expect(tester.takeException(), isNull);

    // 3. Currency dialog hides "已启用外币" subtitle & exposes "调整排序"
    await tester.pumpWidget(
      EasyLedgerApp(
        key: const ValueKey('v05_settings'),
        controller: ctrl,
        onSwitchToLocalFile: () async {},
        initialRoute: AppRoute.settings,
      ),
    );
    await _settleIsolate(tester);
    await tester.tap(find.textContaining('外币与汇率'));
    await _settleIsolate(tester);
    expect(find.textContaining('已启用外币'), findsNothing);
    expect(find.byKey(const Key('currency_sort_toggle_btn')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'v0.4.5: Comprehensive symbols, brand icons, redesigned wallet editor, drag sort, schedules period & 10-item pagination',
      (tester) async {
    // 1. Full world currency symbols + BrandIcon catalog & name auto-suggestion
    expect(LedgerFormat.currencySymbol('TRY').trim(), '₺');
    expect(LedgerFormat.currencySymbol('KRW').trim(), '₩');
    expect(LedgerFormat.currencySymbol('THB').trim(), '฿');
    expect(LedgerFormat.currencySymbol('INR').trim(), '₹');
    expect(LedgerFormat.money('532.15', currency: 'TRY'), '₺532.15');
    expect(BrandIconCatalog.suggestIconForName('招商银行借记卡'), 'cmb');
    expect(BrandIconCatalog.suggestIconForName('土区 App Store'), 'app_store');
    expect(BrandIconCatalog.suggestIconForName('Steam 余额'), 'steam');
    expect(BrandIconCatalog.suggestIconForName('Wise 美元'), 'wise');
    // v0.4.8: 4 generic industry icons (通讯 / VPS / 域名 / AI)
    for (final id in ['telecom', 'vps', 'domain', 'ai_service']) {
      expect(BrandIconCatalog.byId(id), isNotNull);
    }
    expect(BrandIconCatalog.suggestIconForName('中国移动话费'), 'telecom');
    expect(BrandIconCatalog.suggestIconForName('搬瓦工 VPS'), 'vps');
    expect(BrandIconCatalog.suggestIconForName('Cloudflare 域名'), 'domain');
    expect(BrandIconCatalog.suggestIconForName('OpenAI API'), 'ai_service');
    // Verify SVG assets are wired for standard brands, Link, Chinese banks & HK/Macau banks
    for (final id in [
      'wechat',
      'alipay',
      'wise',
      'link',
      'cmb',
      'icbc',
      'ccb',
      'bochk',
      'hangseng',
      'sc',
      'bea',
      'citibank',
      'dbs',
      'bcm',
      'welab',
      'app_store',
      'steam',
      'nintendo',
    ]) {
      final spec = BrandIconCatalog.byId(id);
      expect(spec?.svgAsset, isNotNull);
    }
    expect(BrandIconCatalog.groups, contains('港澳银行'));

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final ctrl = await tester.runAsync(() async {
      final c = await _seededController();
      final bank = c.wallets!.items.firstWhere((w) => !w.prepaid);
      // Add TRY currency & daily schedule generating >10 occurrences in a month
      await c.ledger.call('currencies.add', {
        'operationId': EasyLedger.operationId(),
        'code': 'TRY',
        'name': '土耳其里拉',
        'symbol': '₺',
        'digits': 2,
      });
      await c.saveManualRate(
        code: 'TRY',
        date: '2026-12-19',
        rate: '0.13048',
      );
      // Create a single-currency foreign prepaid wallet (TRY only, hideCny: true)
      final tryWalletRaw = await c.ledger.call('wallets.save', {
        'operationId': EasyLedger.operationId(),
        'name': '土区 App Store',
        'type': 'custom',
        'prepaid': true,
        'icon': 'app_store',
        'hideCny': true,
        'opening': {'currency': 'CNY', 'amount': '0.00'},
        'openingDate': '2026-12-19',
      });
      await c.ledger.call('wallets.savePocket', {
        'operationId': EasyLedger.operationId(),
        'walletId': tryWalletRaw['id'],
        'expectedVersion': tryWalletRaw['version'],
        'currency': 'TRY',
        'opening': '532.15',
        'openingDate': '2026-12-19',
      });
      await c.saveSchedule({
        'name': '每日打卡定投',
        'startDate': '2026-12-19',
        'mode': 'auto_post',
        'rule': {'frequency': 'daily', 'interval': 1},
        'draft': {
          'type': 'expense',
          'fromAccountId': bank.accountId,
          'categoryId': 'cat_food',
          'paid': {'currency': 'CNY', 'amount': '5.00'},
          'ledgerId': 'ledger_daily',
        },
      });
      await c.refreshAll();
      return c;
    });
    addTearDown(() => ctrl!.dispose());

    // 2. WalletsPage: single-currency wallets (CNY or TRY-only) show NO 多币种 button;
    //    TRY-only wallet displays ₺532.15 directly in its balance area!
    await tester.pumpWidget(
      EasyLedgerApp(
        controller: ctrl!,
        onSwitchToLocalFile: () async {},
        initialRoute: AppRoute.wallets,
      ),
    );
    await _settleIsolate(tester);

    expect(find.byKey(const Key('wallets_sort_toggle_btn')), findsOneWidget);
    expect(find.text('多币种'), findsNothing);
    expect(find.textContaining('₺532'), findsOneWidget);

    // 3. New Wallet Editor: 单币种/多币种 mode toggle, downward type picker hides merchant types, type-aware fields work
    await tester.tap(find.text('新建'));
    await _settleIsolate(tester);
    expect(find.byKey(const Key('wallet_currency_mode_selector')), findsOneWidget);
    expect(find.byKey(const Key('wallet_add_extra_currency_btn')), findsNothing);
    // Switching to 多币种 reveals extra currency row & 添加更多币种 button
    await tester.ensureVisible(find.text('多币种'));
    await tester.tap(find.text('多币种'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('wallet_add_extra_currency_btn')), findsOneWidget);
    // Switch back to 单币种
    await tester.tap(find.text('单币种'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('wallet_add_extra_currency_btn')), findsNothing);
    final dialogScrollable = find
        .descendant(
          of: find.byType(ListView).last,
          matching: find.byType(Scrollable),
        )
        .first;
    // Default type = bank => shows 尾号 & 国家/地区
    await tester.scrollUntilVisible(
      find.byKey(const Key('wallet_last4_field')),
      200,
      scrollable: dialogScrollable,
    );
    expect(find.byKey(const Key('wallet_last4_field')), findsOneWidget);
    expect(find.byKey(const Key('wallet_country_picker_toggle')), findsOneWidget);

    // Scroll back up & open downward type picker: merchant & merchant_withdrawable are hidden!
    await tester.scrollUntilVisible(
      find.byKey(const Key('wallet_type_picker_toggle')),
      -200,
      scrollable: dialogScrollable,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('wallet_type_picker_toggle')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('wallet_type_picker_panel')), findsOneWidget);
    expect(find.byKey(const Key('wallet_type_opt_merchant')), findsNothing);
    expect(
      find.byKey(const Key('wallet_type_opt_merchant_withdrawable')),
      findsNothing,
    );

    // Switch to wechat => 尾号 gone, 手机号 visible
    await tester.tap(find.byKey(const Key('wallet_type_opt_wechat')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('wallet_last4_field')), findsNothing);
    await tester.scrollUntilVisible(
      find.byKey(const Key('wallet_phone_field')),
      200,
      scrollable: dialogScrollable,
    );
    expect(find.byKey(const Key('wallet_phone_field')), findsOneWidget);

    // Switch to bank_account + EU => IBAN field visible, 尾号 gone
    await tester.scrollUntilVisible(
      find.byKey(const Key('wallet_type_picker_toggle')),
      -200,
      scrollable: dialogScrollable,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('wallet_type_picker_toggle')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('wallet_type_opt_bank_account')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('wallet_last4_field')), findsNothing);
    await tester.scrollUntilVisible(
      find.byKey(const Key('wallet_country_picker_toggle')),
      200,
      scrollable: dialogScrollable,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('wallet_country_picker_toggle')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('wallet_country_opt_EU')));
    await tester.tap(find.byKey(const Key('wallet_country_opt_EU')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('IBAN（可选）'),
      200,
      scrollable: dialogScrollable,
    );
    expect(find.text('IBAN（可选）'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.close_rounded));
    await _settleIsolate(tester);

    // 4. SchedulesPage: period selector (周/月/季度/年) & 10-item cap with 加载更多
    await tester.pumpWidget(
      EasyLedgerApp(
        key: const ValueKey('v045_schedules'),
        controller: ctrl,
        onSwitchToLocalFile: () async {},
        initialRoute: AppRoute.schedules,
      ),
    );
    await _settleIsolate(tester);

    expect(find.byKey(const Key('schedules_period_selector')), findsOneWidget);
    expect(find.text('周'), findsOneWidget);
    expect(find.text('月'), findsOneWidget);
    expect(find.text('季度'), findsOneWidget);
    expect(find.text('年'), findsOneWidget);

    // Switch to 季度 period cleanly without exceptions
    await tester.tap(find.text('季度'));
    await _settleIsolate(tester);
    expect(find.textContaining('本季计划清单'), findsOneWidget);

    // Scroll to 加载更多 (13 daily occurrences in Q4 capped at 10 initially)
    await tester.scrollUntilVisible(
      find.byKey(const Key('schedules_load_more_btn')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    // 5. CategoriesPage on mobile: sort toggle lives in AppBar (left of archive icon)
    await tester.pumpWidget(
      EasyLedgerApp(
        key: const ValueKey('v047_categories'),
        controller: ctrl,
        onSwitchToLocalFile: () async {},
        initialRoute: AppRoute.categories,
      ),
    );
    await _settleIsolate(tester);
    expect(find.byKey(const Key('categories_sort_toggle_btn')), findsOneWidget);

    // 6. Mobile 余额充值 (TRY target): auto-selects TRY, clear labels, collapsed custom rate, downward category picker, clean wallet names
    await tester.pumpWidget(
      LedgerScope(
        controller: ctrl,
        child: MaterialApp(
          home: const TransactionFormPage(initialType: 'merchant_topup'),
        ),
      ),
    );
    await _settleIsolate(tester);
    expect(find.byKey(const Key('mobile_topup_category_toggle')), findsOneWidget);
    // Clean account dropdown has no [预付] tag
    expect(find.textContaining('[预付]'), findsNothing);
    // Tap downward category picker -> opens floating popover WITHOUT pushing content below & without covering anchor!
    await tester.ensureVisible(find.byKey(const Key('mobile_topup_category_toggle')));
    final feePosBefore = tester.getTopLeft(find.text('手续费规则'));
    final toggleRect = tester.getRect(find.byKey(const Key('mobile_topup_category_toggle')));
    await tester.tap(find.byKey(const Key('mobile_topup_category_toggle')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('mobile_topup_category_panel')), findsOneWidget);
    final panelRect = tester.getRect(find.byKey(const Key('mobile_topup_category_panel')));
    final feePosAfter = tester.getTopLeft(find.text('手续费规则'));
    // Floating overlay does not push content beneath it downward
    expect(feePosAfter.dy, feePosBefore.dy);
    // Floating overlay does not cover the anchor input box
    expect(
      panelRect.top >= toggleRect.bottom - 1 || panelRect.bottom <= toggleRect.top + 1,
      isTrue,
    );
    expect(tester.takeException(), isNull);

    // 7. v0.4.8: TransactionDetailPage exposes AppBar refresh button & RefreshIndicator
    final txList = await tester.runAsync(
      () => ctrl.ledger.call('transactions.search', {'limit': 1}),
    );
    final firstTxId = ((txList!['items'] as List).first as Map)['id'] as String;
    await tester.pumpWidget(
      LedgerScope(
        controller: ctrl,
        child: MaterialApp(
          home: TransactionDetailPage(transactionId: firstTxId),
        ),
      ),
    );
    await _settleIsolate(tester);
    expect(find.byKey(const Key('tx_detail_refresh_btn')), findsOneWidget);
    expect(find.byType(RefreshIndicator), findsOneWidget);
    await tester.tap(find.byKey(const Key('tx_detail_refresh_btn')));
    await _settleIsolate(tester);
    expect(tester.takeException(), isNull);

    // 8. v0.4.9: TransactionsPage floating filter chip lets user pick a category AND reset back to 全部分类
    await tester.pumpWidget(
      EasyLedgerApp(
        key: const ValueKey('v049_transactions'),
        controller: ctrl,
        onSwitchToLocalFile: () async {},
        initialRoute: AppRoute.transactions,
      ),
    );
    await _settleIsolate(tester);
    await tester.tap(find.byKey(const Key('tx_filter_toggle_chip')));
    await tester.pumpAndSettle();
    final catChipFinder = find.byKey(const Key('tx_category_filter_chip'));
    await tester.ensureVisible(catChipFinder);
    await tester.tap(catChipFinder);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tx_category_filter_panel')), findsOneWidget);
    await tester.tap(find.byKey(const Key('tx_category_filter_opt_cat_food')));
    await _settleIsolate(tester);
    // Selected category is shown on the chip (not 全部分类)
    expect(
      find.descendant(of: catChipFinder, matching: find.text('全部分类')),
      findsNothing,
    );
    // Open again and pick 全部分类 -> must reset back to null / 全部分类!
    await tester.tap(catChipFinder);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tx_category_filter_opt_all')));
    await _settleIsolate(tester);
    expect(
      find.descendant(of: catChipFinder, matching: find.text('全部分类')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  test('v0.4.10: zero-decimal currency formatting and pinyin search', () {
    expect(LedgerFormat.money('740', currency: 'JPY'), '¥740');
    expect(LedgerFormat.money('740.00', currency: 'JPY'), '¥740');
    expect(LedgerFormat.money('740.50', currency: 'JPY'), '¥740.5');
    expect(LedgerFormat.money('12000', currency: 'KRW'), '₩12,000');
    expect(LedgerFormat.money('1200', currency: 'TWD'), 'NT\$1,200');
    expect(LedgerFormat.money('12.30', currency: 'CNY'), '¥12.30');
    expect(LedgerFormat.defaultDigits('JPY'), 0);
    expect(LedgerFormat.defaultDigits('TWD'), 0);
    expect(LedgerFormat.defaultDigits('KRW'), 0);

    expect(PinyinSearch.matches('招商银行', 'zs'), true);
    expect(PinyinSearch.matches('招商银行', 'zhaoshang'), true);
    expect(PinyinSearch.matches('服务器', 'fwq'), true);
    expect(PinyinSearch.matches('餐饮', 'cy'), true);
    expect(PinyinSearch.matches('餐饮', 'zzz'), false);
  });

  test('v0.4.10: no native DropdownButton / PopupMenuButton remains', () {
    final dir = Directory('lib');
    for (final entity in dir.listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final text = entity.readAsStringSync();
      expect(
        text.contains('DropdownButton'),
        isFalse,
        reason: '${entity.path} contains DropdownButton',
      );
      expect(
        text.contains('PopupMenuButton'),
        isFalse,
        reason: '${entity.path} contains PopupMenuButton',
      );
    }
  });

  testWidgets('v0.4.10: ConfirmButton requires two taps and resets after 4s', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: Center(
            child: ConfirmButton(
              label: '取消预留',
              confirmLabel: '再次点击确认取消',
              onPressed: () async {
                taps++;
              },
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('取消预留'), findsOneWidget);
    await tester.tap(find.text('取消预留'));
    await tester.pump();
    expect(taps, 0);
    expect(find.text('再次点击确认取消'), findsOneWidget);
    // Timeout resets after 4 seconds without a second tap.
    await tester.pump(const Duration(seconds: 4));
    await tester.pump();
    expect(find.text('取消预留'), findsOneWidget);
    expect(taps, 0);
    // Two taps trigger the callback once.
    await tester.tap(find.text('取消预留'));
    await tester.pump();
    await tester.tap(find.text('再次点击确认取消'));
    await tester.pump();
    await tester.pump();
    expect(taps, 1);
  });

  testWidgets(
    'v0.4.10: schedule anchored category picker overlays without covering anchor or pushing content & 390x844 layout',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final ctrl = await tester.runAsync(_seededController);
      addTearDown(() => ctrl!.dispose());

      await tester.pumpWidget(
        EasyLedgerApp(
          key: const ValueKey('v0410_schedules'),
          controller: ctrl!,
          onSwitchToLocalFile: () async {},
          initialRoute: AppRoute.schedules,
        ),
      );
      await _settleIsolate(tester);
      if (find.text('稍后处理').evaluate().isNotEmpty) {
        await tester.tap(find.text('稍后处理'));
        await _settleIsolate(tester);
      }
      await tester.tap(find.text('新建').first);
      await _settleIsolate(tester);

      final toggle = find.byKey(const Key('schedule_category_picker_toggle'));
      await tester.ensureVisible(toggle);
      await tester.pumpAndSettle();
      expect(toggle, findsOneWidget);
      final triggerRect = tester.getRect(toggle);
      final belowLabel = find.text('重复周期');
      expect(belowLabel, findsOneWidget);
      final belowBefore = tester.getTopLeft(belowLabel);

      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('schedule_category_picker_panel')),
        findsOneWidget,
      );
      expect(find.byType(CategoryIconGrid), findsWidgets);
      final panelRect = tester.getRect(
        find.byKey(const Key('schedule_category_picker_panel')),
      );
      // Floating panel opens below the anchor without covering it.
      expect(panelRect.top, greaterThanOrEqualTo(triggerRect.bottom));
      // Anchor and following content keep their positions (overlay does not push).
      expect(tester.getRect(toggle), triggerRect);
      expect(tester.getTopLeft(belowLabel), belowBefore);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('完成').last);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'v0.4.10: wallet balanceExpires badge/editor retained while subscription runway UI is hidden',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final ctrl = await tester.runAsync(() async {
        final c = await _seededController();
        final wallet = await c.ledger.call('wallets.save', {
          'operationId': EasyLedger.operationId(),
          'name': '流量卡',
          'type': 'custom',
          'prepaid': true,
          'opening': {'currency': 'CNY', 'amount': '100.00'},
          'openingDate': '2026-12-01',
          'balanceExpires': '2026-12-25',
        });
        await c.ledger.call('wallets.save', {
          'operationId': EasyLedger.operationId(),
          'name': '过期卡',
          'type': 'custom',
          'prepaid': true,
          'opening': {'currency': 'CNY', 'amount': '50.00'},
          'openingDate': '2026-12-01',
          'balanceExpires': '2026-12-01',
        });
        // Historical subscription data still exists in SDK/storage, but its
        // runway UI must not appear in the wallet pages.
        await c.saveSubscription({
          'name': '历史订阅数据',
          'price': {'currency': 'CNY', 'amount': '60.00'},
          'startDate': '2026-12-02',
          'fromAccountId': wallet['accountId'],
          'categoryId': 'cat_service',
          'mode': 'pending_confirmation',
          'rule': {
            'frequency': 'monthly',
            'interval': 1,
            'dayOfMonth': 1,
            'time': '09:00',
            'offset': '+08:00',
          },
        });
        await c.refreshAll();
        return c;
      });
      addTearDown(() => ctrl!.dispose());
      await tester.pumpWidget(
        EasyLedgerApp(
          controller: ctrl!,
          onSwitchToLocalFile: () async {},
          initialRoute: AppRoute.wallets,
        ),
      );
      await _settleIsolate(tester);
      if (find.text('稍后处理').evaluate().isNotEmpty) {
        await tester.tap(find.text('稍后处理'));
        await _settleIsolate(tester);
      }
      expect(find.text('流量卡'), findsWidgets);
      expect(find.textContaining('余额 6 天后到期'), findsOneWidget);
      expect(find.textContaining('还可扣'), findsNothing);
      expect(find.textContaining('续航预测'), findsNothing);
      await tester.scrollUntilVisible(
        find.text('过期卡'),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pumpAndSettle();
      expect(find.text('余额已过期'), findsWidgets);
      expect(tester.takeException(), isNull);

      await tester.ensureVisible(find.text('流量卡').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('流量卡').first);
      await _settleIsolate(tester);
      expect(find.text('余额有效期：2026-12-25'), findsOneWidget);
      expect(find.text('续航预测'), findsNothing);
      expect(find.textContaining('还可支撑'), findsNothing);
      expect(tester.takeException(), isNull);

      // Fresh wallets page to open the editor and verify balanceExpires keeps working.
      await tester.pumpWidget(
        EasyLedgerApp(
          key: const ValueKey('v0410_wallet_editor_expiry'),
          controller: ctrl,
          onSwitchToLocalFile: () async {},
          initialRoute: AppRoute.wallets,
        ),
      );
      await _settleIsolate(tester);
      await tester.tap(find.text('新建').first);
      await _settleIsolate(tester);
      final expiryField = find.byKey(const Key('wallet_balance_expires_field'));
      await tester.scrollUntilVisible(
        expiryField,
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pumpAndSettle();
      expect(expiryField, findsOneWidget);
      expect(find.text('余额有效期（可选）'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'v0.4.12: subscription management entry removed from desktop nav, mobile more & import/export pages',
    (tester) async {
      // Source-level guard: no subscription page/route/CSV entry remains.
      final files = Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'));
      for (final f in files) {
        final text = f.readAsStringSync();
        expect(
          text.contains('AppRoute.subscriptions'),
          isFalse,
          reason: '${f.path} still references AppRoute.subscriptions',
        );
        expect(
          text.contains('SubscriptionsPage'),
          isFalse,
          reason: '${f.path} still references SubscriptionsPage',
        );
        expect(
          text.contains('subscriptions_page.dart'),
          isFalse,
          reason: '${f.path} still imports subscriptions_page.dart',
        );
        expect(
          text.contains('onOpenSubscriptions'),
          isFalse,
          reason: '${f.path} still references onOpenSubscriptions',
        );
        expect(
          text.contains('订阅管理'),
          isFalse,
          reason: '${f.path} still contains 订阅管理',
        );
        expect(
          text.contains('导入订阅 CSV'),
          isFalse,
          reason: '${f.path} still contains 导入订阅 CSV',
        );
        expect(
          text.contains('导出订阅 CSV'),
          isFalse,
          reason: '${f.path} still contains 导出订阅 CSV',
        );
      }
      expect(File('lib/pages/subscriptions_page.dart').existsSync(), isFalse);

      // Desktop sidebar must not expose 订阅管理 but keeps 周期计划.
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      final ctrl = await tester.runAsync(_seededController);
      addTearDown(() => ctrl!.dispose());
      await tester.pumpWidget(
        EasyLedgerApp(
          key: const ValueKey('v0412_desktop'),
          controller: ctrl!,
          onSwitchToLocalFile: () async {},
        ),
      );
      await _settleIsolate(tester);
      if (find.text('稍后处理').evaluate().isNotEmpty) {
        await tester.tap(find.text('稍后处理'));
        await _settleIsolate(tester);
      }
      expect(find.text('订阅管理'), findsNothing);
      expect(find.text('周期计划'), findsWidgets);

      // Mobile 更多 page must not expose 订阅管理 but keeps 周期计划.
      tester.view.physicalSize = const Size(390, 844);
      await tester.pumpWidget(
        EasyLedgerApp(
          key: const ValueKey('v0412_mobile_more'),
          controller: ctrl,
          onSwitchToLocalFile: () async {},
          initialRoute: AppRoute.more,
        ),
      );
      await _settleIsolate(tester);
      if (find.text('稍后处理').evaluate().isNotEmpty) {
        await tester.tap(find.text('稍后处理'));
        await _settleIsolate(tester);
      }
      expect(find.text('订阅管理'), findsNothing);
      expect(find.text('周期计划'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Import/export page keeps transaction CSV & ZIP, without subscription CSV.
      await tester.ensureVisible(find.text('设置'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('设置'));
      await _settleIsolate(tester);
      await tester.scrollUntilVisible(
        find.text('CSV 与 ZIP 导入导出'),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('CSV 与 ZIP 导入导出'));
      await _settleIsolate(tester);
      expect(find.text('导入订阅 CSV'), findsNothing);
      expect(find.text('导出订阅 CSV'), findsNothing);
      expect(find.text('导出明细 CSV (UTF-8)'), findsOneWidget);
      expect(find.text('导出全量迁移包 (ZIP)'), findsOneWidget);
      expect(tester.takeException(), isNull);
      tester.view.reset();
    },
  );
}
