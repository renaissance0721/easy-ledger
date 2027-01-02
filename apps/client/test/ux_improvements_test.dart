import 'package:easy_ledger/easy_ledger.dart';
import 'package:easy_ledger_client/app.dart';
import 'package:easy_ledger_client/models/ledger_models.dart';
import 'package:easy_ledger_client/pages/transaction_form_page.dart';
import 'package:easy_ledger_client/state/ledger_controller.dart';
import 'package:easy_ledger_client/widgets/transaction_detail_pane.dart';
import 'package:easy_ledger_client/widgets/wallet_v05_modals.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _settle(WidgetTester tester) async {
  for (int i = 0; i < 6; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
  }
  await tester.pump(const Duration(milliseconds: 120));
}

void main() {
  testWidgets(
      'Mobile topup/transfer/adjustment forms and foreign pocket adjust expose time pickers',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    LedgerController? ctrl;
    await tester.runAsync(() async {
      final db = await EasyLedger.mock(seeded: false, today: '2027-01-01');
      await db.call('wallets.save', {
        'operationId': EasyLedger.operationId(),
        'name': '招行卡',
        'type': 'bank',
        'opening': {'currency': 'CNY', 'amount': '1000.00'},
        'openingDate': '2026-01-01',
      });
      await db.call('wallets.save', {
        'operationId': EasyLedger.operationId(),
        'name': '食堂饭卡',
        'type': 'merchant',
        'opening': {'currency': 'CNY', 'amount': '100.00'},
        'openingDate': '2026-01-01',
      });
      final bank = ((await db.call('wallets.list'))['items'] as List)
          .firstWhere((e) => (e as Map)['name'] == '招行卡') as Map;
      await db.call('wallets.savePocket', {
        'operationId': EasyLedger.operationId(),
        'walletId': bank['id'],
        'currency': 'USD',
        'opening': {'currency': 'USD', 'amount': '50.00'},
        'openingDate': '2026-01-01',
      });
      ctrl = LedgerController();
      await ctrl!.attachLedger(
        db,
        mode: StorageMode.demoSeeded,
        fixedToday: '2027-01-01',
      );
    });
    addTearDown(() async => await tester.runAsync(() async {
          ctrl!.dispose();
        }));

    for (final type in ['merchant_topup', 'transfer', 'adjustment']) {
      await tester.pumpWidget(
        LedgerScope(
          controller: ctrl!,
          child: MaterialApp(
            home: TransactionFormPage(initialType: type),
          ),
        ),
      );
      await _settle(tester);
      expect(
        find.byKey(const Key('mobile_other_datetime_tile')),
        findsOneWidget,
        reason: 'Expected time picker tile on mobile $type form',
      );
      expect(find.text('交易时间'), findsOneWidget);
    }

    // Foreign pocket adjustment exposes time picker in WalletPocketsModal
    final bankWallet =
        ctrl!.wallets!.items.firstWhere((w) => w.name == '招行卡');
    await tester.pumpWidget(
      LedgerScope(
        controller: ctrl!,
        child: MaterialApp(
          home: Scaffold(
            body: WalletPocketsModal(walletId: bankWallet.id),
          ),
        ),
      ),
    );
    await _settle(tester);
    await tester.tap(find.byTooltip('余额校正').first);
    await _settle(tester);
    expect(
      find.byKey(const Key('pocket_adjust_datetime_USD')),
      findsOneWidget,
    );
    expect(find.text('校正时间'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'Mobile batch management uses contextual AppBar, keeps filters, hides bottom nav, and shows all actions cleanly',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    LedgerController? ctrl;
    await tester.runAsync(() async {
      final db = await EasyLedger.mock(seeded: false, today: '2027-01-01');
      final w = await db.call('wallets.save', {
        'operationId': EasyLedger.operationId(),
        'name': '支付宝',
        'type': 'alipay',
        'opening': {'currency': 'CNY', 'amount': '500.00'},
        'openingDate': '2026-01-01',
      });
      await db.call('ledgers.save', {
        'operationId': EasyLedger.operationId(),
        'name': '旅行账本',
      });
      final pv = await db.call('transactions.preview', {
        'type': 'expense',
        'fromAccountId': w['accountId'],
        'categoryId': 'cat_food',
        'paid': {'currency': 'CNY', 'amount': '58.00'},
        'occurredAt': '2027-01-01T12:00:00+08:00',
        'note': '小米云服务',
      });
      await db.call('transactions.commit', {
        'operationId': EasyLedger.operationId(),
        'previewId': pv['previewId'],
      });
      ctrl = LedgerController();
      await ctrl!.attachLedger(
        db,
        mode: StorageMode.demoSeeded,
        fixedToday: '2027-01-01',
      );
    });
    addTearDown(() async => await tester.runAsync(() async {
          ctrl!.dispose();
        }));

    await tester.pumpWidget(
      EasyLedgerApp(
        controller: ctrl!,
        onSwitchToLocalFile: () async {},
      ),
    );
    await _settle(tester);

    // Go to 明细 tab
    await tester.tap(find.text('明细'));
    await _settle(tester);
    expect(find.byKey(const Key('mobile_quick_add_btn')), findsOneWidget);
    expect(find.textContaining('共匹配 1 笔'), findsNothing);
    expect(find.byKey(const Key('tx_filter_toggle_chip')), findsOneWidget);

    // Enter batch mode
    await tester.tap(find.byKey(const Key('tx_batch_enter_btn')));
    await _settle(tester);

    // Contextual AppBar shows count & select-page; bottom main nav is hidden;
    // unified filter toggle stays visible.
    expect(find.text('已选 0 笔'), findsOneWidget);
    expect(find.text('全选本页'), findsOneWidget);
    expect(find.byKey(const Key('mobile_quick_add_btn')), findsNothing);
    expect(find.textContaining('共匹配 1 笔'), findsNothing);
    expect(find.byKey(const Key('tx_filter_toggle_chip')), findsOneWidget);

    // All 5 batch actions including 删除 are rendered without clipping
    expect(find.byKey(const Key('tx_batch_action_bar')), findsOneWidget);
    expect(find.text('改分类'), findsOneWidget);
    expect(find.text('改钱包'), findsOneWidget);
    expect(find.text('改账本'), findsOneWidget);
    expect(find.text('关联'), findsOneWidget);
    expect(find.text('删除'), findsOneWidget);

    // Exit batch mode restores bottom nav bar
    await tester.tap(find.byKey(const Key('tx_batch_exit_btn')));
    await _settle(tester);
    expect(find.byKey(const Key('mobile_quick_add_btn')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'Paid expense exposes convert-to-pending in both DetailPane and Edit form',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 840);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    LedgerController? ctrl;
    late TransactionRecord tx;
    await tester.runAsync(() async {
      final db = await EasyLedger.mock(seeded: false, today: '2027-01-01');
      final w = await db.call('wallets.save', {
        'operationId': EasyLedger.operationId(),
        'name': '招行卡',
        'type': 'bank',
        'opening': {'currency': 'CNY', 'amount': '500.00'},
        'openingDate': '2026-01-01',
      });
      final pv = await db.call('transactions.preview', {
        'type': 'expense',
        'fromAccountId': w['accountId'],
        'categoryId': 'cat_food',
        'paid': {'currency': 'CNY', 'amount': '66.00'},
        'occurredAt': '2027-01-01T10:00:00+08:00',
        'note': '测试餐费',
      });
      final raw = await db.call('transactions.commit', {
        'operationId': EasyLedger.operationId(),
        'previewId': pv['previewId'],
      });
      tx = TransactionRecord.fromJson(raw);
      ctrl = LedgerController();
      await ctrl!.attachLedger(
        db,
        mode: StorageMode.demoSeeded,
        fixedToday: '2027-01-01',
      );
    });
    addTearDown(() async => await tester.runAsync(() async {
          ctrl!.dispose();
        }));

    // 1. Edit form shows payment status toggle for existing paid expense
    await tester.pumpWidget(
      LedgerScope(
        controller: ctrl!,
        child: MaterialApp(
          home: TransactionFormPage(editingTransaction: tx),
        ),
      ),
    );
    await _settle(tester);
    expect(find.byKey(const Key('tx_payment_status_segmented')), findsOneWidget);
    expect(find.text('预付（待扣款）'), findsOneWidget);

    // 2. Detail pane shows 转为待扣款 button and executes conversion
    await tester.pumpWidget(
      LedgerScope(
        controller: ctrl!,
        child: MaterialApp(
          home: Scaffold(
            body: TransactionDetailPane(transactionId: tx.id),
          ),
        ),
      ),
    );
    await _settle(tester);
    expect(find.byKey(const Key('tx_detail_convert_to_pending_btn')), findsOneWidget);
    await tester.tap(find.byKey(const Key('tx_detail_convert_to_pending_btn')));
    await _settle(tester);
    expect(find.text('转为待扣款？'), findsOneWidget);
    await tester.tap(find.text('确认转换'));
    await _settle(tester);

    expect(find.text('该笔交易已转为待扣款'), findsOneWidget);
    expect(ctrl!.pendingSummary.pendingCount, 1);
    expect(ctrl!.pendingSummary.pendingAmount.amount, '66.00');
    expect(tester.takeException(), isNull);
  });
}
