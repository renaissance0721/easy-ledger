import 'package:easy_ledger/easy_ledger.dart';
import 'package:test/test.dart';

void main() {
  test('ordinary paid expense can convert to pending and undo cleanly', () async {
    final db = await EasyLedger.mock(seeded: false, today: '2027-01-01');
    addTearDown(db.close);

    final w = await db.call('wallets.save', {
      'operationId': EasyLedger.operationId(),
      'name': '招行借记卡',
      'type': 'bank',
      'opening': {'currency': 'CNY', 'amount': '1000.00'},
      'openingDate': '2026-01-01',
    });

    final pv = await db.call('transactions.preview', {
      'type': 'expense',
      'fromAccountId': w['accountId'],
      'categoryId': 'cat_food',
      'paid': {'currency': 'CNY', 'amount': '88.50'},
      'occurredAt': '2027-01-01T11:30:00+08:00',
      'note': '午饭聚餐',
    });
    final tx = await db.call('transactions.commit', {
      'operationId': EasyLedger.operationId(),
      'previewId': pv['previewId'],
    });
    expect(tx['allowedActions'], contains('convertToPending'));

    // Before convert: balance = 911.50, available = 911.50, pending = 0.00
    var wDetail = await db.call('wallets.detail', {'id': w['id']});
    expect(wDetail['balance']['amount'], '911.50');
    expect(wDetail['availableBalance']['amount'], '911.50');
    expect(wDetail['pendingAmount']['amount'], '0.00');

    // Convert to pending
    final converted = await db.call('transactions.convertToPending', {
      'operationId': EasyLedger.operationId(),
      'id': tx['id'],
      'expectedVersion': tx['version'],
    });
    expect(converted['id'], tx['id']);
    expect(converted['status'], 'pending');
    expect(converted['estimatedPaid']['amount'], '88.50');
    expect(converted['note'], '午饭聚餐');
    expect(converted['undoOperationId'], isNotNull);

    // Balance restored to 1000.00, pending = 88.50, available remains 911.50!
    wDetail = await db.call('wallets.detail', {'id': w['id']});
    expect(wDetail['balance']['amount'], '1000.00');
    expect(wDetail['pendingAmount']['amount'], '88.50');
    expect(wDetail['availableBalance']['amount'], '911.50');
    expect(
      (await db.call('transactions.search', {'view': 'cash'}))['totalCount'],
      0,
    );
    expect(
      (await db.call('pending.list', {'status': 'pending'}))['totalCount'],
      1,
    );

    // Undo restores the posted transaction and removes the pending row
    final undone = await db.call('operations.undo', {
      'operationId': EasyLedger.operationId(),
      'undoOperationId': converted['undoOperationId'],
    });
    expect(undone['undone'], true);
    expect(undone['id'], tx['id']);
    wDetail = await db.call('wallets.detail', {'id': w['id']});
    expect(wDetail['balance']['amount'], '911.50');
    expect(wDetail['pendingAmount']['amount'], '0.00');
    expect(
      (await db.call('pending.list', {'status': 'all'}))['totalCount'],
      0,
    );
  });

  test('settled pending order can unsettle back to pending preserving metadata and edits', () async {
    final db = await EasyLedger.mock(seeded: false, today: '2027-01-01');
    addTearDown(db.close);

    final w = await db.call('wallets.save', {
      'operationId': EasyLedger.operationId(),
      'name': '信用卡',
      'type': 'bank',
      'opening': {'currency': 'CNY', 'amount': '500.00'},
      'openingDate': '2026-01-01',
    });

    final created = await db.call('pending.create', {
      'operationId': EasyLedger.operationId(),
      'fromAccountId': w['accountId'],
      'categoryId': 'cat_food',
      'orderedAt': '2026-12-28T09:00:00+08:00',
      'estimatedPaid': {'currency': 'CNY', 'amount': '100.00'},
      'note': '预授权酒店',
    });

    final spv = await db.call('pending.previewSettlement', {
      'id': created['id'],
      'expectedVersion': created['version'],
      'settledAt': '2027-01-01T10:00:00+08:00',
      'paid': {'currency': 'CNY', 'amount': '112.00'},
    });
    final settled = await db.call('pending.settle', {
      'id': created['id'],
      'expectedVersion': created['version'],
      'previewId': spv['previewId'],
      'operationId': EasyLedger.operationId(),
    });
    expect(settled['allowedActions'], contains('convertToPending'));

    // Edit note & category after settlement
    final editPv = await db.call('transactions.preview', {
      ...Map<String, dynamic>.from(settled['draft'] as Map),
      'id': settled['id'],
      'expectedVersion': settled['version'],
      'categoryId': 'cat_travel',
      'note': '已修改备注',
    });
    final edited = await db.call('transactions.commit', {
      'previewId': editPv['previewId'],
      'expectedVersion': settled['version'],
      'operationId': EasyLedger.operationId(),
    });

    // Pending list (settled) should expose unsettle action & transactionVersion
    final settledList = await db.call('pending.list', {'status': 'settled'});
    final settledOrder = (settledList['items'] as List).single as Map;
    expect(settledOrder['allowedActions'], contains('unsettle'));
    expect(settledOrder['transactionVersion'], edited['version']);

    // Revert back to pending
    final reverted = await db.call('transactions.convertToPending', {
      'operationId': EasyLedger.operationId(),
      'id': edited['id'],
      'expectedVersion': edited['version'],
    });
    expect(reverted['status'], 'pending');
    expect(reverted['orderedAt'], '2026-12-28T09:00:00+08:00');
    expect(reverted['estimatedPaid']['amount'], '100.00');
    expect(reverted['categoryId'], 'cat_travel');
    expect(reverted['note'], '已修改备注');

    // Undo restores the settled transaction and settled pending status
    await db.call('operations.undo', {
      'operationId': EasyLedger.operationId(),
      'undoOperationId': reverted['undoOperationId'],
    });
    final afterUndoOrder = await db.call('pending.detail', {'id': created['id']});
    expect(afterUndoOrder['status'], 'settled');
    expect(afterUndoOrder['paid']['amount'], '112.00');
  });

  test('edit-mode convertToPending applies form overrides and enforces guardrails', () async {
    final db = await EasyLedger.mock(seeded: false, today: '2027-01-01');
    addTearDown(db.close);

    final bank = await db.call('wallets.save', {
      'operationId': EasyLedger.operationId(),
      'name': '储蓄卡',
      'type': 'bank',
      'opening': {'currency': 'CNY', 'amount': '500.00'},
      'openingDate': '2026-01-01',
    });
    final prepaid = await db.call('wallets.save', {
      'operationId': EasyLedger.operationId(),
      'name': '饭卡',
      'type': 'merchant',
      'opening': {'currency': 'CNY', 'amount': '200.00'},
      'openingDate': '2026-01-01',
    });

    // Prepaid purchase cannot convert to pending
    final ppv = await db.call('transactions.preview', {
      'type': 'expense',
      'fromAccountId': prepaid['accountId'],
      'categoryId': 'cat_food',
      'paid': {'currency': 'CNY', 'amount': '15.00'},
      'occurredAt': '2027-01-01T08:00:00+08:00',
    });
    final ptx = await db.call('transactions.commit', {
      'operationId': EasyLedger.operationId(),
      'previewId': ppv['previewId'],
    });
    expect(ptx['allowedActions'], isNot(contains('convertToPending')));
    await expectLater(
      db.call('transactions.convertToPending', {
        'operationId': EasyLedger.operationId(),
        'id': ptx['id'],
        'expectedVersion': ptx['version'],
      }),
      throwsA(isA<LedgerException>().having((e) => e.code, 'code', 'NOT_EDITABLE')),
    );

    // Ordinary expense converted with overridden amount & note
    final epv = await db.call('transactions.preview', {
      'type': 'expense',
      'fromAccountId': bank['accountId'],
      'categoryId': 'cat_food',
      'paid': {'currency': 'CNY', 'amount': '30.00'},
      'occurredAt': '2027-01-01T09:00:00+08:00',
      'note': '旧备注',
    });
    final etx = await db.call('transactions.commit', {
      'operationId': EasyLedger.operationId(),
      'previewId': epv['previewId'],
    });
    final converted = await db.call('transactions.convertToPending', {
      'operationId': EasyLedger.operationId(),
      'id': etx['id'],
      'expectedVersion': etx['version'],
      'fromAccountId': bank['accountId'],
      'categoryId': 'cat_travel',
      'orderedAt': '2026-12-30T15:20:00+08:00',
      'estimatedPaid': {'currency': 'CNY', 'amount': '42.00'},
      'note': '改成了待扣款',
    });
    expect(converted['status'], 'pending');
    expect(converted['categoryId'], 'cat_travel');
    expect(converted['orderedAt'], '2026-12-30T15:20:00+08:00');
    expect(converted['estimatedPaid']['amount'], '42.00');
    expect(converted['note'], '改成了待扣款');

    // Foreign pocket adjustment accepts custom occurredAt
    await db.call('wallets.savePocket', {
      'operationId': EasyLedger.operationId(),
      'walletId': bank['id'],
      'currency': 'USD',
      'opening': {'currency': 'USD', 'amount': '10.00'},
      'openingDate': '2026-01-01',
    });
    final adj = await db.call('accounts.adjust', {
      'operationId': EasyLedger.operationId(),
      'accountId': bank['accountId'],
      'currency': 'USD',
      'delta': {'currency': 'USD', 'amount': '5.00'},
      'occurredAt': '2026-11-15T18:45:00+08:00',
      'note': '补记外币校正',
    });
    expect(adj['businessDate'], '2026-11-15');
    expect(adj['draft']['occurredAt'], '2026-11-15T18:45:00+08:00');
  });
}
