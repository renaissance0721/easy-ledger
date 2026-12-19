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
      json = json.replaceAll('"${id.key}"', '"${id.value}"');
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
  } finally {
    await ledger.close();
  }
}
