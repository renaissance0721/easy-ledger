import 'dart:io';

import 'package:easy_ledger/easy_ledger.dart';
import 'package:easy_ledger_client/app.dart';
import 'package:easy_ledger_client/pages/adaptive_shell.dart';
import 'package:easy_ledger_client/state/ledger_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

/// Waits for isolate-backed SDK calls and widget animations to settle cleanly.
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
    expect(find.text('载入验收样例'), findsOneWidget);
  });

  testWidgets('A01 seeded dashboard, wallets, dual-view reports & over-refund error',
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
    expect(find.textContaining('累计记账 1 天 · 共 3 笔有效交易'), findsOneWidget);
    expect(find.text('¥980.00', findRichText: true), findsWidgets);
    expect(find.text('¥14.00', findRichText: true), findsWidgets);
    expect(find.text('¥20.00', findRichText: true), findsWidgets);

    // 2. Navigate to Reports & verify Cash vs Consumption dual-view numbers
    await tester.tap(find.text('双视图统计').first);
    await _settleIsolate(tester);

    expect(find.text('商家充值'), findsWidgets);
    expect(find.text('手续费'), findsWidgets);
    expect(find.text('¥19.00', findRichText: true), findsWidgets);
    expect(find.text('¥1.00', findRichText: true), findsWidgets);

    // Switch to Consumption view
    await tester.tap(find.text('实际消费').first);
    await _settleIsolate(tester);

    expect(find.text('数字服务'), findsWidgets);
    expect(find.text('¥6.00', findRichText: true), findsWidgets);
    expect(find.text('¥5.00', findRichText: true), findsWidgets);

    // 3. Navigate to Wallets & verify bank ¥980 / shop ¥14
    await tester.tap(find.text('钱包账户').first);
    await _settleIsolate(tester);

    expect(find.text('示例银行卡'), findsWidgets);
    expect(find.text('示例商家'), findsWidgets);

    // 4. Navigate to Transactions, select 数字服务, test over-refund REFUND_LIMIT_EXCEEDED
    await tester.tap(find.text('交易明细').first);
    await _settleIsolate(tester);

    await tester.tap(find.text('数字服务').first);
    await _settleIsolate(tester);

    expect(find.text('剩余可退本金'), findsOneWidget);
    expect(find.text('退款记录（1）'), findsOneWidget);
    expect(find.text('到账 ¥3.00'), findsOneWidget);
    expect(find.text('¥5.00', findRichText: true), findsWidgets);

    await tester.tap(find.text('退款 / 部分退款'));
    await _settleIsolate(tester);

    // Enter over-limit amount 6.00 (remaining is 5.00)
    await tester.enterText(
      find.widgetWithText(TextField, '退还本金（CNY）'),
      '6.00',
    );
    await tester.pump();
    await tester.tap(find.text('预览退款影响'));
    await _settleIsolate(tester);

    expect(find.textContaining('超出可退限额'), findsOneWidget);
    expect(find.textContaining('¥5.00'), findsWidgets);
  });

  testWidgets('Offline SQLite file persistence survives close & reopen + delete/restore',
      (tester) async {
    final tmpDir = await tester.runAsync(
      () => Directory.systemTemp.createTemp('easy_ledger_ui_test_'),
    );
    final dbFile = p.join(tmpDir!.path, 'ledger.sqlite');
    addTearDown(() async {
      await tester.runAsync(() async {
        if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
      });
    });

    // Session 1: open file, create wallets + A01 3-step flow, then close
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
        'title': '商家充值',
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
      final pvBuy = await l.call('transactions.preview', {
        'type': 'expense',
        'title': '持久服务',
        'occurredAt': '2026-12-19T10:00:00+08:00',
        'fromAccountId': shop['accountId'],
        'categoryId': 'cat_service',
        'paid': {'amount': '8.00', 'currency': 'CNY'},
      });
      final buy = await l.call('transactions.commit', {
        'previewId': pvBuy['previewId'],
        'operationId': EasyLedger.operationId(),
      });
      final pvRef = await l.call('refunds.preview', {
        'originalId': buy['id'],
        'occurredAt': '2026-12-19T11:00:00+08:00',
        'principal': {'amount': '3.00', 'currency': 'CNY'},
      });
      final ref = await l.call('refunds.commit', {
        'previewId': pvRef['previewId'],
        'operationId': EasyLedger.operationId(),
      });
      // Delete refund -> moves to trash, then restore -> balances back to 980 / 14
      final del = await l.call('transactions.delete', {
        'id': ref['id'],
        'expectedVersion': ref['version'],
        'operationId': EasyLedger.operationId(),
      });
      await l.call('trash.restore', {
        'id': del['id'],
        'expectedVersion': del['version'],
        'operationId': EasyLedger.operationId(),
      });
      await l.close();
      return true;
    });
    expect(session1, isTrue);

    // Session 2: reopen exact same SQLite file into Flutter UI (Android portrait)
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
    expect(find.text('¥14.00', findRichText: true), findsWidgets);
  });

  testWidgets('AI reserved slots hidden by default and revealed via Settings toggle',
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

    // Hidden by default in V0.1.0
    expect(find.text('AI 助手'), findsNothing);
    expect(find.text('问 AI'), findsNothing);

    // Go to Settings and enable preview toggle
    await tester.tap(find.text('设置与偏好'));
    await _settleIsolate(tester);
    await tester.scrollUntilVisible(
      find.text('显示预留 AI 入口布局预览'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.text('显示预留 AI 入口布局预览'));
    await _settleIsolate(tester);

    expect(find.text('AI 助手'), findsOneWidget);
  });
}
