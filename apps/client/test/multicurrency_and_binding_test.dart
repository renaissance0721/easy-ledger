import 'package:easy_ledger/easy_ledger.dart';
import 'package:easy_ledger_client/models/ledger_models.dart';
import 'package:easy_ledger_client/pages/transaction_form_page.dart';
import 'package:easy_ledger_client/state/ledger_controller.dart';
import 'package:easy_ledger_client/theme/app_theme.dart';
import 'package:easy_ledger_client/widgets/transaction_tile.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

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

void main() {
  testWidgets(
      'TransactionTile shows original currency primary on foreign direct settle and exchange badge on FX transfer',
      (tester) async {
    final ctrl = LedgerController();
    final sdk = await tester.runAsync(
      () => EasyLedger.mock(seeded: false, today: '2026-12-26'),
    );
    await tester.runAsync(
      () => ctrl.attachLedger(
        sdk!,
        mode: StorageMode.demoEmpty,
        fixedToday: '2026-12-26',
      ),
    );
    addTearDown(() => tester.runAsync(() => ctrl.ledger.close()));

    late TransactionRecord directUsdTx;
    late TransactionRecord exchangeTx;
    await tester.runAsync(() async {
      await ctrl.ledger.call('rates.save', {
        'operationId': EasyLedger.operationId(),
        'code': 'USD',
        'date': '2026-12-26',
        'rate': '7.20',
      });
      await ctrl.ledger.call('rates.save', {
        'operationId': EasyLedger.operationId(),
        'code': 'GBP',
        'date': '2026-12-26',
        'rate': '9.00',
      });
      final wise = await ctrl.ledger.call('wallets.save', {
        'operationId': EasyLedger.operationId(),
        'name': 'Wise',
        'type': 'wise',
        'opening': {'amount': '0.00', 'currency': 'CNY'},
        'openingDate': '2026-01-01',
      });
      await ctrl.ledger.call('wallets.savePocket', {
        'operationId': EasyLedger.operationId(),
        'walletId': wise['id'],
        'currency': 'USD',
        'opening': '100.00',
        'openingDate': '2026-01-01',
      });
      await ctrl.ledger.call('wallets.savePocket', {
        'operationId': EasyLedger.operationId(),
        'walletId': wise['id'],
        'currency': 'GBP',
        'opening': '0.00',
        'openingDate': '2026-01-01',
      });
      final pv1 = await ctrl.ledger.call('transactions.preview', {
        'type': 'expense',
        'occurredAt': '2026-12-26T10:00:00+08:00',
        'fromAccountId': wise['accountId'],
        'categoryId': 'cat_service',
        'originalMoney': {'amount': '10.00', 'currency': 'USD'},
        'settleCurrency': 'USD',
        'note': 'VPS 续费',
      });
      directUsdTx = TransactionRecord.fromJson(
        await ctrl.ledger.call('transactions.commit', {
          'operationId': EasyLedger.operationId(),
          'previewId': pv1['previewId'],
        }),
      );
      final pv2 = await ctrl.ledger.call('transactions.preview', {
        'type': 'transfer',
        'occurredAt': '2026-12-26T11:00:00+08:00',
        'fromAccountId': wise['accountId'],
        'toAccountId': wise['accountId'],
        'fromCurrency': 'USD',
        'toCurrency': 'GBP',
        'fromMoney': {'amount': '10.00', 'currency': 'USD'},
        'toMoney': {'amount': '7.50', 'currency': 'GBP'},
      });
      exchangeTx = TransactionRecord.fromJson(
        await ctrl.ledger.call('transactions.commit', {
          'operationId': EasyLedger.operationId(),
          'previewId': pv2['previewId'],
        }),
      );
      await ctrl.refreshAll();
    });

    await tester.pumpWidget(
      LedgerScope(
        controller: ctrl,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: Column(
              children: [
                TransactionTile(
                  tx: directUsdTx,
                  view: 'cash',
                  dateOnlySubtitle: true,
                  onTap: () {},
                ),
                TransactionTile(
                  tx: exchangeTx,
                  view: 'cash',
                  onTap: () {},
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Direct USD settle displays -$10.00 primary and ≈ ¥72.00 secondary even in compact dateOnlySubtitle mode
    expect(find.textContaining('-\$10.00'), findsWidgets);
    expect(find.text('≈ ¥72.00'), findsOneWidget);
    // Same-wallet FX exchange displays 换汇 badge and → +£7.50
    expect(find.text('换汇'), findsOneWidget);
    expect(find.text('→ +£7.50'), findsOneWidget);
  });

  testWidgets(
      'TransactionFormPage filters expense accounts by bound category, keeps default unchanged, and toggles show all',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final ctrl = LedgerController();
    final sdk = await tester.runAsync(
      () => EasyLedger.mock(seeded: false, today: '2026-12-26'),
    );
    await tester.runAsync(
      () => ctrl.attachLedger(
        sdk!,
        mode: StorageMode.demoEmpty,
        fixedToday: '2026-12-26',
      ),
    );
    addTearDown(() => tester.runAsync(() => ctrl.ledger.close()));

    await tester.runAsync(() async {
      await ctrl.ledger.call('wallets.save', {
        'operationId': EasyLedger.operationId(),
        'name': '日常微信',
        'type': 'wechat',
        'opening': {'amount': '500.00', 'currency': 'CNY'},
        'openingDate': '2026-01-01',
      });
      await ctrl.ledger.call('wallets.save', {
        'operationId': EasyLedger.operationId(),
        'name': '云服务器余额',
        'type': 'merchant',
        'opening': {'amount': '200.00', 'currency': 'CNY'},
        'openingDate': '2026-01-01',
        'boundCategoryIds': ['cat_service'],
      });
      await ctrl.refreshAll();
    });

    await tester.pumpWidget(
      LedgerScope(
        controller: ctrl,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const TransactionFormPage(initialType: 'expense'),
        ),
      ),
    );
    await _settleIsolate(tester);

    // Default category is 餐饮 (cat_food), so 云服务器余额 is hidden and toggle shows 1 hidden
    expect(find.text('日常微信'), findsOneWidget);
    expect(find.text('云服务器余额'), findsNothing);
    expect(find.byKey(const Key('tx_show_all_accounts_toggle')), findsOneWidget);

    // Toggle "显示全部账户" reveals 云服务器余额 inside the dropdown
    await tester.tap(find.byKey(const Key('tx_show_all_accounts_toggle')));
    await tester.pumpAndSettle();
    expect(find.text('恢复按分类筛选账户'), findsOneWidget);

    // Toggle back to category-filtered mode, then select 数字服务 (cat_service)
    await tester.tap(find.byKey(const Key('tx_show_all_accounts_toggle')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('数字服务'));
    await tester.pumpAndSettle();

    // Default account stays 日常微信 (user preference #1), and hidden toggle disappears since 云服务器余额 now matches
    expect(find.text('日常微信'), findsOneWidget);
    expect(find.byKey(const Key('tx_show_all_accounts_toggle')), findsNothing);
  });
}
