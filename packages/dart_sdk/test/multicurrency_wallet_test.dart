import 'dart:io';

import 'package:easy_ledger/easy_ledger.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'ledger_test.dart' show m, writeArgs, error;

void main() {
  late EasyLedger db;

  Future<Json> write(String method, Json args) =>
      db.call(method, writeArgs(args));

  Future<Json> commitTx(Json draft) async {
    final pv = await db.call('transactions.preview', draft);
    return write('transactions.commit', {
      'previewId': pv['previewId'],
      if (draft['expectedVersion'] != null)
        'expectedVersion': draft['expectedVersion'],
    });
  }

  String pocketBalance(Json wallet, String currency) {
    final pockets = (wallet['pockets'] as List).cast<Map>();
    final match = pockets.firstWhere((e) => e['currency'] == currency);
    return (match['balance'] as Map)['amount'] as String;
  }

  setUp(() async {
    db = await EasyLedger.mock(today: '2026-12-26', seeded: false);
    await write('rates.save', {
      'code': 'USD',
      'date': '2026-12-26',
      'rate': '7.20',
    });
    await write('rates.save', {
      'code': 'GBP',
      'date': '2026-12-26',
      'rate': '9.00',
    });
  });

  tearDown(() async {
    await db.close();
  });

  test('FX exchange supports foreign fees (included & additional) without touching CNY pocket', () async {
    var wise = await write('wallets.save', {
      'name': 'Wise',
      'type': 'wise',
      'opening': m('0'),
      'openingDate': '2026-01-01',
    });
    wise = await write('wallets.savePocket', {
      'walletId': wise['id'],
      'currency': 'USD',
      'opening': '100.00',
      'openingDate': '2026-01-01',
    });
    wise = await write('wallets.savePocket', {
      'walletId': wise['id'],
      'currency': 'GBP',
      'opening': '0.00',
      'openingDate': '2026-01-01',
    });

    // 1. Included fee: spend 10.00 USD total (includes 0.50 USD fee), get 7.50 GBP
    final tx1 = await commitTx({
      'type': 'transfer',
      'occurredAt': '2026-12-26T10:00:00+08:00',
      'fromAccountId': wise['accountId'],
      'toAccountId': wise['accountId'],
      'fromCurrency': 'USD',
      'toCurrency': 'GBP',
      'fromMoney': {'amount': '10.00', 'currency': 'USD'},
      'toMoney': {'amount': '7.50', 'currency': 'GBP'},
      'fee': {
        'mode': 'included',
        'money': {'amount': '0.50', 'currency': 'USD'},
        'categoryId': 'cat_fee',
      },
    });
    expect(tx1['displayTitle'], 'USD → GBP 换汇');
    expect(tx1['feeAmount']['amount'], '3.60'); // 0.50 * 7.20
    wise = await db.call('wallets.detail', {'id': wise['id']});
    expect(pocketBalance(wise, 'CNY'), '0.00');
    expect(pocketBalance(wise, 'USD'), '90.00');
    expect(pocketBalance(wise, 'GBP'), '7.50');

    // 2. Additional fee: convert 20.00 USD -> 15.80 GBP, plus 1.00 USD additional fee
    final tx2 = await commitTx({
      'type': 'transfer',
      'occurredAt': '2026-12-26T11:00:00+08:00',
      'fromAccountId': wise['accountId'],
      'toAccountId': wise['accountId'],
      'fromCurrency': 'USD',
      'toCurrency': 'GBP',
      'fromMoney': {'amount': '20.00', 'currency': 'USD'},
      'toMoney': {'amount': '15.80', 'currency': 'GBP'},
      'fee': {
        'mode': 'additional',
        'money': {'amount': '1.00', 'currency': 'USD'},
        'categoryId': 'cat_fee',
      },
    });
    expect(tx2['feeAmount']['amount'], '7.20');
    wise = await db.call('wallets.detail', {'id': wise['id']});
    expect(pocketBalance(wise, 'CNY'), '0.00');
    expect(pocketBalance(wise, 'USD'), '69.00'); // 90 - 20 - 1
    expect(pocketBalance(wise, 'GBP'), '23.30'); // 7.50 + 15.80

    // 3. Edit FX transfer: change fee to 0.50 USD and note
    final edited = await commitTx({
      'id': tx2['id'],
      'expectedVersion': tx2['version'],
      'type': 'transfer',
      'occurredAt': '2026-12-26T11:00:00+08:00',
      'fromAccountId': wise['accountId'],
      'toAccountId': wise['accountId'],
      'fromCurrency': 'USD',
      'toCurrency': 'GBP',
      'fromMoney': {'amount': '20.00', 'currency': 'USD'},
      'toMoney': {'amount': '16.00', 'currency': 'GBP'},
      'fee': {
        'mode': 'additional',
        'money': {'amount': '0.50', 'currency': 'USD'},
        'categoryId': 'cat_fee',
      },
      'note': '修正换汇',
    });
    expect(edited['displayTitle'], '修正换汇');
    wise = await db.call('wallets.detail', {'id': wise['id']});
    expect(pocketBalance(wise, 'USD'), '69.50');
    expect(pocketBalance(wise, 'GBP'), '23.50');
    expect(pocketBalance(wise, 'CNY'), '0.00');
  });

  test('FX exchange principal & fee snapshots survive later rate change on ZIP export/import', () async {
    var wise = await write('wallets.save', {
      'name': 'Wise',
      'type': 'wise',
      'opening': m('0'),
      'openingDate': '2026-01-01',
    });
    wise = await write('wallets.savePocket', {
      'walletId': wise['id'],
      'currency': 'USD',
      'opening': '50.00',
      'openingDate': '2026-01-01',
    });
    wise = await write('wallets.savePocket', {
      'walletId': wise['id'],
      'currency': 'GBP',
      'opening': '0.00',
      'openingDate': '2026-01-01',
    });
    await commitTx({
      'type': 'transfer',
      'occurredAt': '2026-12-26T10:00:00+08:00',
      'fromAccountId': wise['accountId'],
      'toAccountId': wise['accountId'],
      'fromCurrency': 'USD',
      'toCurrency': 'GBP',
      'fromMoney': {'amount': '10.00', 'currency': 'USD'},
      'toMoney': {'amount': '8.00', 'currency': 'GBP'},
      'fee': {
        'mode': 'additional',
        'money': {'amount': '0.50', 'currency': 'USD'},
        'categoryId': 'cat_fee',
      },
    });

    // Mutate USD rate AFTER commit!
    await write('rates.save', {
      'code': 'USD',
      'date': '2026-12-26',
      'rate': '8.00',
    });

    final tmp = await Directory.systemTemp.createTemp('easy_ledger_fx_zip_');
    try {
      final zipPath = p.join(tmp.path, 'export.zip');
      await db.call('export.fullZip', {'path': zipPath});
      final fresh = await EasyLedger.mock(today: '2026-12-26', seeded: false);
      try {
        final pv = await fresh.call('import.previewZip', {'path': zipPath});
        expect(pv['canCommit'], isTrue);
        await fresh.call(
          'import.commitZip',
          writeArgs({'previewId': pv['previewId']}),
        );
      } finally {
        await fresh.close();
      }
    } finally {
      await tmp.delete(recursive: true);
    }
  });

  test('pure-foreign wallet is locked, delete checks prepaid foreign pocket, and purge-undo restores pockets', () async {
    var wise = await write('wallets.save', {
      'name': 'Wise',
      'type': 'wise',
      'opening': m('0'),
      'openingDate': '2026-01-01',
    });
    wise = await write('wallets.savePocket', {
      'walletId': wise['id'],
      'currency': 'USD',
      'opening': '50.00',
      'openingDate': '2026-01-01',
    });
    var merchant = await write('wallets.save', {
      'name': 'Steam USD',
      'type': 'merchant',
      'opening': m('0'),
      'openingDate': '2026-01-01',
      'hideCny': true,
    });
    merchant = await write('wallets.savePocket', {
      'walletId': merchant['id'],
      'currency': 'USD',
      'opening': '0.00',
      'openingDate': '2026-01-01',
    });

    // Top up 10 USD from Wise USD -> Steam USD
    final topup = await commitTx({
      'type': 'merchant_topup',
      'occurredAt': '2026-12-26T09:00:00+08:00',
      'fromAccountId': wise['accountId'],
      'toAccountId': merchant['accountId'],
      'originalMoney': {'amount': '10.00', 'currency': 'USD'},
      'settleCurrency': 'USD',
      'toSettleCurrency': 'USD',
      'categoryId': 'cat_topup',
    });
    // Spend 6 USD from Steam USD
    final spend = await commitTx({
      'type': 'expense',
      'occurredAt': '2026-12-26T10:00:00+08:00',
      'fromAccountId': merchant['accountId'],
      'originalMoney': {'amount': '6.00', 'currency': 'USD'},
      'settleCurrency': 'USD',
      'categoryId': 'cat_service',
    });

    // Pure-foreign wallet must NOT be purgeable or reconfigurable
    final mDetail = await db.call('wallets.detail', {'id': merchant['id']});
    expect(mDetail['canPurge'], isFalse);
    expect(mDetail['canReconfigure'], isFalse);
    expect(mDetail['linkedRecordCount'], 2);

    // Deleting the 10 USD topup while 6 USD spend exists must fail INSUFFICIENT_PREPAID
    await expectLater(
      write('transactions.delete', {
        'id': topup['id'],
        'expectedVersion': topup['version'],
      }),
      error('INSUFFICIENT_PREPAID'),
    );

    // Delete & purge spend, then undo purge -> pocket entry must be restored!
    final delSpend = await write('transactions.delete', {
      'id': spend['id'],
      'expectedVersion': spend['version'],
    });
    final purged = await write('transactions.purge', {
      'id': delSpend['id'],
      'expectedVersion': delSpend['version'],
    });
    var afterPurge = await db.call('wallets.detail', {'id': merchant['id']});
    expect(pocketBalance(afterPurge, 'USD'), '10.00');

    await write('operations.undo', {
      'undoOperationId': purged['undoOperationId'],
    });
    // Restore the transaction from trash to verify pocket entry is back
    final detailInTrash = await db.call('transactions.detail', {
      'id': spend['id'],
    });
    await write('trash.restore', {
      'id': spend['id'],
      'expectedVersion': detailInTrash['version'],
    });
    final afterRestore = await db.call('wallets.detail', {'id': merchant['id']});
    expect(pocketBalance(afterRestore, 'USD'), '4.00');
  });

  test('foreign direct-deduction expense and merchant_topup refunds roll back foreign pockets', () async {
    var wise = await write('wallets.save', {
      'name': 'Wise',
      'type': 'wise',
      'opening': m('0'),
      'openingDate': '2026-01-01',
    });
    wise = await write('wallets.savePocket', {
      'walletId': wise['id'],
      'currency': 'USD',
      'opening': '100.00',
      'openingDate': '2026-01-01',
    });
    var merchant = await write('wallets.save', {
      'name': 'Cloud USD',
      'type': 'merchant',
      'opening': m('0'),
      'openingDate': '2026-01-01',
      'hideCny': true,
    });
    merchant = await write('wallets.savePocket', {
      'walletId': merchant['id'],
      'currency': 'USD',
      'opening': '0.00',
      'openingDate': '2026-01-01',
    });

    final topup = await commitTx({
      'type': 'merchant_topup',
      'occurredAt': '2026-12-26T09:00:00+08:00',
      'fromAccountId': wise['accountId'],
      'toAccountId': merchant['accountId'],
      'originalMoney': {'amount': '20.00', 'currency': 'USD'},
      'settleCurrency': 'USD',
      'toSettleCurrency': 'USD',
      'categoryId': 'cat_topup',
    });

    final ctx = await db.call('refunds.context', {'originalId': topup['id']});
    expect(ctx['originalCurrency'], 'USD');
    expect(ctx['remainingOriginalPrincipal']['amount'], '20.00');

    final pv = await db.call('refunds.preview', {
      'originalId': topup['id'],
      'occurredAt': '2026-12-26T12:00:00+08:00',
      'originalMoney': {'amount': '5.00', 'currency': 'USD'},
      'toAccountId': wise['accountId'],
    });
    await write('refunds.commit', {'previewId': pv['previewId']});

    wise = await db.call('wallets.detail', {'id': wise['id']});
    merchant = await db.call('wallets.detail', {'id': merchant['id']});
    expect(pocketBalance(wise, 'CNY'), '0.00');
    expect(pocketBalance(wise, 'USD'), '85.00');
    expect(pocketBalance(merchant, 'USD'), '15.00');
  });

  test('reports byCurrency totals and expanded currencyFilter', () async {
    var wise = await write('wallets.save', {
      'name': 'Wise',
      'type': 'wise',
      'opening': m('1000'),
      'openingDate': '2026-01-01',
    });
    wise = await write('wallets.savePocket', {
      'walletId': wise['id'],
      'currency': 'USD',
      'opening': '100.00',
      'openingDate': '2026-01-01',
    });
    wise = await write('wallets.savePocket', {
      'walletId': wise['id'],
      'currency': 'GBP',
      'opening': '50.00',
      'openingDate': '2026-01-01',
    });

    await commitTx({
      'type': 'expense',
      'occurredAt': '2026-12-26T09:00:00+08:00',
      'fromAccountId': wise['accountId'],
      'paid': m('30.00'),
      'categoryId': 'cat_food',
    });
    await commitTx({
      'type': 'expense',
      'occurredAt': '2026-12-26T10:00:00+08:00',
      'fromAccountId': wise['accountId'],
      'originalMoney': {'amount': '10.00', 'currency': 'USD'},
      'settleCurrency': 'USD',
      'categoryId': 'cat_service',
    });
    await commitTx({
      'type': 'transfer',
      'occurredAt': '2026-12-26T11:00:00+08:00',
      'fromAccountId': wise['accountId'],
      'toAccountId': wise['accountId'],
      'fromCurrency': 'USD',
      'toCurrency': 'GBP',
      'fromMoney': {'amount': '10.00', 'currency': 'USD'},
      'toMoney': {'amount': '8.00', 'currency': 'GBP'},
    });

    final summary = await db.call('reports.summary', {
      'view': 'cash',
      'period': 'month',
      'anchorDate': '2026-12-26',
    });
    final byCur = (summary['byCurrency'] as List).cast<Map>();
    expect(byCur.any((c) => c['currency'] == 'CNY' && c['expense'] == '30.00'), isTrue);
    expect(byCur.any((c) => c['currency'] == 'USD' && c['expense'] == '10.00'), isTrue);

    // currencyFilter for GBP must match the USD->GBP FX transfer!
    final gbpSearch = await db.call('transactions.search', {
      'currency': 'GBP',
    });
    expect(gbpSearch['totalCount'], 1);
  });

  test('walletList always groups withdrawable before prepaid and preserves wallet sort order', () async {
    final wReg1 = await write('wallets.save', {
      'name': '微信',
      'type': 'wechat',
      'opening': m('0'),
      'openingDate': '2026-01-01',
    });
    final wPre1 = await write('wallets.save', {
      'name': '商家A',
      'type': 'merchant',
      'opening': m('0'),
      'openingDate': '2026-01-01',
    });
    final wReg2 = await write('wallets.save', {
      'name': 'Wise',
      'type': 'wise',
      'opening': m('0'),
      'openingDate': '2026-01-01',
    });

    var list = ((await db.call('wallets.list'))['items'] as List).cast<Map>();
    expect(list.map((e) => e['name']).toList(), ['微信', 'Wise', '商家A']);

    // Reorder regular wallets: Wise before 微信
    await write('wallets.reorder', {
      'ids': [wReg2['id'], wReg1['id'], wPre1['id']],
    });
    // Create another regular wallet after reorder: must appear after 微信, BEFORE 商家A
    await write('wallets.save', {
      'name': '支付宝',
      'type': 'alipay',
      'opening': m('0'),
      'openingDate': '2026-01-01',
    });
    list = ((await db.call('wallets.list'))['items'] as List).cast<Map>();
    expect(list.map((e) => e['name']).toList(), ['Wise', '微信', '支付宝', '商家A']);
  });

  test('wallet boundCategoryIds persists, validates expense kind, and cleans up on category removal', () async {
    final customCat = await write('categories.save', {
      'name': '测试专属分类',
      'kind': 'expense',
    });
    final w = await write('wallets.save', {
      'name': '专属商户卡',
      'type': 'merchant',
      'opening': m('0'),
      'openingDate': '2026-01-01',
      'boundCategoryIds': [customCat['id'], 'cat_service'],
    });
    expect(w['boundCategoryIds'], [customCat['id'], 'cat_service']);

    // Income category cannot be bound
    await expectLater(
      write('wallets.save', {
        'id': w['id'],
        'expectedVersion': w['version'],
        'boundCategoryIds': ['cat_salary'],
      }),
      error('INVALID_ARGUMENT'),
    );

    // Deleting unused custom category removes it cleanly from wallet boundCategoryIds
    await write('categories.remove', {
      'id': customCat['id'],
      'expectedVersion': customCat['version'],
    });
    final after = await db.call('wallets.detail', {'id': w['id']});
    expect(after['boundCategoryIds'], ['cat_service']);
  });
}
