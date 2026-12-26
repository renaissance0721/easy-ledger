import 'dart:convert';
import 'dart:io';
import 'package:easy_ledger/easy_ledger.dart';

/// Generate reproducible frontend fixtures by running the public SDK.
Future<void> main(List<String> args) async {
  final ledger = await EasyLedger.mock(seeded: false, today: '2026-12-19');
  final dir = Directory('../../contracts/fixtures');
  final check = args.contains('--check');
  if (!check) dir.createSync(recursive: true);
  final ids = <String, String>{};
  const at = '2026-12-19T09:00:00+08:00';
  Json money(String amount) => {'currency': 'CNY', 'amount': amount};
  void save(String name, Json obj) {
    var json = const JsonEncoder.withIndent('  ').convert(obj);
    for (final id in ids.entries) {
      json = json.replaceAll(jsonEncode(id.key), jsonEncode(id.value));
    }
    json = json.replaceAll(
      RegExp(r'"modifiedAt": "[^"]+"'),
      '"modifiedAt": "2026-12-19T04:00:00.000Z"',
    );
    final file = File('${dir.path}/$name.json');
    if (check) {
      if (file.readAsStringSync().replaceAll('\r\n', '\n').trimRight() !=
          json) {
        throw StateError('Stale fixture: $name');
      }
    } else {
      file.writeAsStringSync('$json\n');
    }
  }

  Future<Json> post(String label, Json draft) async {
    final group = draft['type'] == 'refund' ? 'refunds' : 'transactions';
    final request = {'occurredAt': at, ...draft};
    final pv = await ledger.call('$group.preview', request);
    ids[pv['previewId'] as String] = 'pv_$label';
    final commit = {'previewId': pv['previewId'], 'operationId': 'op_$label'};
    final response = await ledger.call('$group.commit', commit);
    ids[response['id'] as String] = 'tx_$label';
    save(label, {
      'preview': {'method': '$group.preview', 'args': request, 'result': pv},
      'commit': {'method': '$group.commit', 'args': commit, 'result': response},
    });
    return response;
  }

  try {
    save('empty', await ledger.call('dashboard.get'));
    for (final (key, name, type) in [
      ('bank', '示例银行卡', 'bank'),
      ('shop', '示例商家', 'merchant'),
    ]) {
      final wallet = await ledger.call('wallets.save', {
        'name': name,
        'type': type,
        'operationId': 'create_$key',
        'opening': money(key == 'bank' ? '1000' : '0'),
      });
      ids[wallet['id'] as String] = 'w_$key';
      ids[wallet['accountId'] as String] = 'acct_$key';
    }
    final bank = ids.keys.firstWhere((k) => ids[k] == 'acct_bank');
    final shop = ids.keys.firstWhere((k) => ids[k] == 'acct_shop');
    save('wallets', await ledger.call('wallets.list'));
    await post('topup', {
      'type': 'merchant_topup',
      'fromAccountId': bank,
      'toAccountId': shop,
      'paid': money('20.00'),
      'fee': {'mode': 'included', 'money': money('1.00')},
    });
    final purchase = await post('purchase', {
      'type': 'expense',
      'title': '数字服务',
      'occurredAt': '2026-12-19T10:00:00+08:00',
      'fromAccountId': shop,
      'paid': money('8.00'),
      'categoryId': 'cat_service',
    });
    final refund = {
      'type': 'refund',
      'occurredAt': '2026-12-19T11:00:00+08:00',
      'originalId': purchase['id'],
      'principal': money('3.00'),
    };
    await post('refund', refund);
    save('dashboard', await ledger.call('dashboard.get'));
    save('categories', await ledger.call('categories.tree'));
    for (final v in ['cash', 'consumption']) {
      final p = {'view': v};
      save(v, {
        'trend': await ledger.call('reports.trend', p),
        'categories': await ledger.call('reports.categories', p),
      });
    }
    final errors = <String, dynamic>{};
    for (final (method, p) in <(String, Json)>[
      ('refunds.preview', {...refund, 'principal': money('6')}),
      (
        'transactions.preview',
        {
          'type': 'expense',
          'occurredAt': refund['occurredAt'],
          'fromAccountId': shop,
          'paid': money('15'),
          'categoryId': 'cat_service',
        },
      ),
      (
        'transactions.delete',
        {'id': purchase['id'], 'expectedVersion': 99, 'operationId': 'fail_1'},
      ),
      (
        'transactions.commit',
        {'previewId': 'pv_missing', 'operationId': 'fail_2'},
      ),
    ]) {
      try {
        await ledger.call(method, p);
        throw StateError('Expected $method to fail');
      } on LedgerException catch (e) {
        errors[e.code] = e.toJson();
      }
    }
    save('errors', errors);
    save('wallet_types', await ledger.call('wallets.types'));
    final request = {
      'operationId': 'op_hold',
      'fromAccountId': bank,
      'categoryId': 'cat_service',
      'orderedAt': at,
      'note': 'Steam 游戏',
      'originalMoney': {'currency': 'USD', 'amount': '10.00'},
      'rate': '7.12',
    };
    final hold = await ledger.call('pending.create', request);
    ids[hold['id'] as String] = 'tx_steam';
    final before = await ledger.call('wallets.list');
    final ref = {'id': hold['id'], 'expectedVersion': hold['version']};
    final previewArgs = {
      ...ref,
      'paid': money('67.00'),
      'settledAt': '2026-12-19T14:00:00+08:00',
    };
    final pv = await ledger.call('pending.previewSettlement', previewArgs);
    ids[pv['previewId'] as String] = 'pv_settle';
    final commit = {
      ...ref,
      'previewId': pv['previewId'],
      'operationId': 'op_settle',
    };
    final saved = await ledger.call('pending.settle', commit);
    save('pending', {
      'create': {'method': 'pending.create', 'args': request, 'result': hold},
      'beforeSettlement': before,
      'preview': {
        'method': 'pending.previewSettlement',
        'args': previewArgs,
        'result': pv,
      },
      'settle': {'method': 'pending.settle', 'args': commit, 'result': saved},
      'afterSettlement': await ledger.call('wallets.list'),
    });
    await phase3(save, ids);
    await phase31(save, ids);
  } finally {
    await ledger.close();
  }
}

Future<void> phase31(
  void Function(String, Json) save,
  Map<String, String> ids,
) async {
  Json cny(String amount) => {'currency': 'CNY', 'amount': amount};

  // Cross-ledger links: travel 3500 + 1800, only 3500 linked into daily.
  final db = await EasyLedger.mock(seeded: false, today: '2026-12-19');
  try {
    final bank = await db.call('wallets.save', {
      'operationId': 'op_link_bank',
      'name': '示例银行卡',
      'type': 'bank',
      'opening': cny('10000'),
      'openingDate': '2025-01-01',
    });
    ids[bank['id'] as String] = 'w_link_bank';
    ids[bank['accountId'] as String] = 'acct_link_bank';
    final trip = await db.call('ledgers.save', {
      'operationId': 'op_link_ledger_trip',
      'name': '旅行账本',
      'description': '旅行期间支出',
      'icon': 'flight',
      'color': '#0284C7',
    });
    ids[trip['id'] as String] = 'ledger_link_trip';
    final extra = await db.call('ledgers.save', {
      'operationId': 'op_link_ledger_extra',
      'name': '临时账本',
    });
    ids[extra['id'] as String] = 'ledger_link_extra';

    Future<Json> post(String label, Json draft) async {
      final refund = draft['type'] == 'refund';
      final group = refund ? 'refunds' : 'transactions';
      final request = {
        'occurredAt': refund
            ? '2026-12-19T12:00:00+08:00'
            : '2026-12-19T09:00:00+08:00',
        ...draft,
      };
      final pv = await db.call('$group.preview', request);
      ids[pv['previewId'] as String] = 'pv_link_$label';
      final saved = await db.call('$group.commit', {
        'operationId': 'op_link_$label',
        'previewId': pv['previewId'],
      });
      ids[saved['id'] as String] = 'tx_link_$label';
      return saved;
    }

    final flight = await post('flight', {
      'type': 'expense',
      'ledgerId': trip['id'],
      'fromAccountId': bank['accountId'],
      'categoryId': 'cat_travel',
      'paid': cny('3500'),
      'note': '机票',
    });
    await post('hotel', {
      'type': 'expense',
      'ledgerId': trip['id'],
      'fromAccountId': bank['accountId'],
      'categoryId': 'cat_travel',
      'paid': cny('1800'),
      'occurredAt': '2026-12-19T09:30:00+08:00',
      'note': '酒店',
    });
    Future<Json> summaries() async => {
      'trip': await db.call('reports.summary', {
        'period': 'month',
        'asOfDate': '2026-12-19',
        'ledgerId': trip['id'],
      }),
      'daily': await db.call('reports.summary', {
        'period': 'month',
        'asOfDate': '2026-12-19',
        'ledgerId': 'ledger_daily',
      }),
      'all': await db.call('reports.summary', {
        'period': 'month',
        'asOfDate': '2026-12-19',
      }),
    };

    final beforeLink = {
      'summaries': await summaries(),
      'wallets': await db.call('wallets.list'),
    };
    final linkArgs = {
      'operationId': 'op_link_set_flight',
      'id': flight['id'],
      'expectedVersion': flight['version'],
      'linkedLedgerIds': ['ledger_daily'],
    };
    final linked = await db.call('transactions.setLinkedLedgers', linkArgs);
    final afterLink = {
      'summaries': await summaries(),
      'wallets': await db.call('wallets.list'),
    };

    final refundPreviewArgs = {
      'originalId': flight['id'],
      'occurredAt': '2026-12-19T12:00:00+08:00',
      'principal': cny('500'),
    };
    final refundPv = await db.call('refunds.preview', refundPreviewArgs);
    ids[refundPv['previewId'] as String] = 'pv_link_refund';
    final refundCommitArgs = {
      'operationId': 'op_link_refund',
      'previewId': refundPv['previewId'],
    };
    final refund = await db.call('refunds.commit', refundCommitArgs);
    ids[refund['id'] as String] = 'tx_link_refund';

    final linkAllArgs = {
      'operationId': 'op_link_extra',
      'sourceLedgerId': trip['id'],
      'targetLedgerId': extra['id'],
      'linked': true,
    };
    final linkAll = await db.call('ledgers.setLinkAll', linkAllArgs);
    final afterLinkAll = await summaries();
    final linkAllUndoArgs = {
      'operationId': 'op_link_extra_undo',
      'undoOperationId': 'op_link_extra',
    };
    final linkAllUndo = await db.call('operations.undo', linkAllUndoArgs);

    save('links', {
      'beforeLink': beforeLink,
      'setLinkedLedgers': {'args': linkArgs, 'result': linked},
      'afterLink': afterLink,
      'refund': {
        'previewArgs': refundPreviewArgs,
        'preview': refundPv,
        'commitArgs': refundCommitArgs,
        'commit': refund,
        'after': await summaries(),
      },
      'setLinkAll': {
        'args': linkAllArgs,
        'result': linkAll,
        'after': afterLinkAll,
        'undoArgs': linkAllUndoArgs,
        'undo': linkAllUndo,
      },
    });
  } finally {
    await db.close();
  }

  // Batch preview/commit/undo: category change with skipped items, then account move.
  final bdb = await EasyLedger.mock(seeded: false, today: '2026-12-19');
  try {
    final bank = await bdb.call('wallets.save', {
      'operationId': 'op_batch_bank',
      'name': '示例银行卡',
      'type': 'bank',
      'opening': cny('10000'),
      'openingDate': '2025-01-01',
    });
    ids[bank['id'] as String] = 'w_batch_bank';
    ids[bank['accountId'] as String] = 'acct_batch_bank';
    final bank2 = await bdb.call('wallets.save', {
      'operationId': 'op_batch_bank2',
      'name': '备选银行卡',
      'type': 'bank',
      'opening': cny('200'),
      'openingDate': '2025-01-01',
    });
    ids[bank2['id'] as String] = 'w_batch_bank2';
    ids[bank2['accountId'] as String] = 'acct_batch_bank2';
    final cash = await bdb.call('wallets.save', {
      'operationId': 'op_batch_cash',
      'name': '现金',
      'type': 'cash',
      'opening': cny('100'),
      'openingDate': '2025-01-01',
    });
    ids[cash['id'] as String] = 'w_batch_cash';
    ids[cash['accountId'] as String] = 'acct_batch_cash';

    Future<Json> post(String label, Json draft, String occurredAt) async {
      final request = {'occurredAt': occurredAt, ...draft};
      final pv = await bdb.call('transactions.preview', request);
      ids[pv['previewId'] as String] = 'pv_batch_$label';
      final saved = await bdb.call('transactions.commit', {
        'operationId': 'op_batch_tx_$label',
        'previewId': pv['previewId'],
      });
      ids[saved['id'] as String] = 'tx_batch_$label';
      return saved;
    }

    final expenseA = await post('expense_a', {
      'type': 'expense',
      'fromAccountId': bank['accountId'],
      'categoryId': 'cat_food',
      'paid': cny('30'),
      'note': '午餐',
    }, '2026-12-19T09:00:00+08:00');
    final expenseB = await post('expense_b', {
      'type': 'expense',
      'fromAccountId': bank['accountId'],
      'categoryId': 'cat_food',
      'paid': cny('20'),
      'note': '早餐',
    }, '2026-12-19T09:10:00+08:00');
    final income = await post('income', {
      'type': 'income',
      'toAccountId': bank['accountId'],
      'categoryId': 'cat_salary',
      'received': cny('100'),
      'note': '兼职收入',
    }, '2026-12-19T09:20:00+08:00');
    final transfer = await post('transfer', {
      'type': 'transfer',
      'fromAccountId': bank['accountId'],
      'toAccountId': cash['accountId'],
      'paid': cny('40'),
      'note': '取现',
    }, '2026-12-19T09:30:00+08:00');

    final categoryArgs = {
      'action': 'change_category',
      'categoryId': 'cat_service',
      'transactionIds': [
        expenseA['id'],
        expenseB['id'],
        income['id'],
        transfer['id'],
      ],
      'skipInapplicable': true,
    };
    final categoryPv = await bdb.call(
      'transactions.batchPreview',
      categoryArgs,
    );
    ids[categoryPv['previewId'] as String] = 'pv_batch_category';
    final categoryCommitArgs = {
      'operationId': 'op_batch_category',
      'previewId': categoryPv['previewId'],
    };
    final categoryCommit = await bdb.call(
      'transactions.batchCommit',
      categoryCommitArgs,
    );
    final categoryUndoArgs = {
      'operationId': 'op_batch_category_undo',
      'undoOperationId': 'op_batch_category',
    };
    final categoryUndo = await bdb.call('operations.undo', categoryUndoArgs);
    final strictPreview = await bdb.call('transactions.batchPreview', {
      ...categoryArgs,
      'skipInapplicable': false,
    });

    final accountArgs = {
      'action': 'change_account',
      'accountId': bank2['accountId'],
      'transactionIds': [expenseA['id'], expenseB['id'], income['id']],
    };
    final accountPv = await bdb.call('transactions.batchPreview', accountArgs);
    ids[accountPv['previewId'] as String] = 'pv_batch_account';
    final accountCommitArgs = {
      'operationId': 'op_batch_account',
      'previewId': accountPv['previewId'],
    };
    final accountCommit = await bdb.call(
      'transactions.batchCommit',
      accountCommitArgs,
    );
    final walletsAfterCommit = await bdb.call('wallets.list');
    final accountUndoArgs = {
      'operationId': 'op_batch_account_undo',
      'undoOperationId': 'op_batch_account',
    };
    final accountUndo = await bdb.call('operations.undo', accountUndoArgs);
    final walletsAfterUndo = await bdb.call('wallets.list');

    // Account IDs are opaque random values, while walletDeltas/walletBalances
    // are sorted by accountId on the wire. Canonicalize those two lists by
    // placeholder name so the fixture is stable across runs.
    void canonicalize(dynamic value) {
      if (value is List) {
        for (final item in value) {
          canonicalize(item);
        }
        if (value.isNotEmpty &&
            value.every(
              (item) =>
                  item is Map &&
                  item.containsKey('walletId') &&
                  item.containsKey('delta'),
            )) {
          value.sort((a, b) {
            String label(Map item) =>
                ids[item['accountId'] as String] ??
                item['accountId'].toString();
            return label(a as Map).compareTo(label(b as Map));
          });
        }
      } else if (value is Map) {
        for (final item in value.values) {
          canonicalize(item);
        }
      }
    }

    final fixture = <String, dynamic>{
      'setup': {
        'wallets': await bdb.call('wallets.list'),
        'transactions': [expenseA, expenseB, income, transfer],
      },
      'changeCategory': {
        'previewArgs': categoryArgs,
        'preview': categoryPv,
        'strictPreview': strictPreview,
        'commitArgs': categoryCommitArgs,
        'commit': categoryCommit,
        'undoArgs': categoryUndoArgs,
        'undo': categoryUndo,
      },
      'changeAccount': {
        'previewArgs': accountArgs,
        'preview': accountPv,
        'commitArgs': accountCommitArgs,
        'commit': accountCommit,
        'walletsAfterCommit': walletsAfterCommit,
        'undoArgs': accountUndoArgs,
        'undo': accountUndo,
        'walletsAfterUndo': walletsAfterUndo,
      },
    };
    canonicalize(fixture);
    save('batch', fixture);
  } finally {
    await bdb.close();
  }
}

Future<void> phase3(
  void Function(String, Json) save,
  Map<String, String> ids,
) async {
  final db = await EasyLedger.mock(seeded: false, today: '2026-12-19');
  final dir = await Directory.systemTemp.createTemp('ledger-fixture-');
  try {
    final bank = await db.call('wallets.save', {
      'name': '示例银行卡',
      'type': 'bank',
      'operationId': 'op_bank',
      'openingDate': '2026-01-01',
      'opening': {'amount': '1000.00', 'currency': 'CNY'},
    });
    final account = bank['accountId'] as String;
    ids[account] = 'acct_bank';
    final params = {
      'name': '每三天买菜',
      'startDate': '2026-12-16',
      'frequency': 'interval_days',
      'interval': 3,
      'mode': 'pending_confirmation',
      'operationId': 'op_plan',
      'draft': {
        'type': 'expense',
        'categoryId': 'cat_food',
        'fromAccountId': account,
        'paid': {'currency': 'CNY', 'amount': '22.00'},
      },
    };
    final plan = await db.call('schedules.save', params);
    final sid = plan['id'] as String;
    ids[sid] = 'sch_example';
    for (final date in ['2026-12-16', '2026-12-19']) {
      ids['$sid@$date'] = 'sch_example@$date';
    }
    final sync = await db.call('schedules.syncDue', {
      'operationId': 'op_sync',
      'asOfDate': '2026-12-19',
    });
    save('schedules', {
      'save': {'args': params, 'result': plan},
      'syncDue': sync,
    });
    final subArgs = {
      'operationId': 'op_sub',
      'name': '示例云服务',
      'price': {'currency': 'USD', 'amount': '10.00'},
      'fromAccountId': account,
      'categoryId': 'cat_service',
      'startDate': '2026-12-20',
      'mode': 'auto_post',
      'rate': '7.12',
    };
    final sub = await db.call('subscriptions.save', subArgs);
    ids[sub['id'] as String] = 'sub_example';
    ids[sub['scheduleId'] as String] = 'sch_subscription';
    save('subscriptions', {
      'save': {'args': subArgs, 'result': sub},
      'summary': await db.call('subscriptions.summary'),
    });
    final csv = {
      'csv':
          'date,type,accountId,categoryId,amount,note\n2026-12-19,expense,示例银行卡,餐饮,8.00,早餐',
    };
    final preview = await db.call('import.previewCsv', csv);
    ids[preview['previewId'] as String] = 'import_example';
    save('import_preview', {
      'args': csv,
      'result': preview,
      'invalid': await db.call('import.previewCsv', {
        'csv': "${csv['csv']}\ninvalid,expense,示例银行卡,餐饮,8.00,错误",
      }),
    });
    final path = '${dir.path}/example.elb';
    final created = await db.call('backup.createLocal', {
      'operationId': 'op_backup',
      'path': path,
    });
    final inspection = await db.call('backup.inspect', {'path': path});
    ids[path] = 'example.elb';
    ids[inspection['previewId'] as String] = 'inspect_example';
    ids[created['sha256'] as String] = '<file-sha256>';
    ids[created['manifest']['sha256'] as String] = '<snapshot-sha256>';
    ids[created['manifest']['exportedAt'] as String] =
        '2026-12-19T04:00:00.000Z';
    save('backup', {'createLocal': created, 'inspect': inspection});
  } finally {
    await db.close();
    await dir.delete(recursive: true);
  }
}
