part of '../easy_ledger.dart';

extension _Demo on _Store {
  void demo() {
    Json save(String method, Json input) =>
        run(method, {...input, 'operationId': EasyLedger.operationId()});
    final bank = save('wallets.save', {
      'name': '示例银行卡',
      'type': 'bank',
      'opening': _money(100000),
    });
    final shop = save('wallets.save', {'name': '示例商家', 'type': 'merchant'});
    Json post(int h, Json d) {
      final name = d['type'] == 'refund' ? 'refunds' : 'transactions';
      final preview = run('$name.preview', {
        ...d,
        'occurredAt': '${today}T${h.toString().padLeft(2, '0')}:00:00+08:00',
        'timeZone': 'Asia/Shanghai',
      });
      return save('$name.commit', {'previewId': preview['previewId']});
    }

    post(9, {
      'type': 'merchant_topup',
      'title': '商家充值',
      'fromAccountId': bank['accountId'],
      'toAccountId': shop['accountId'],
      'paid': _money(2000),
      'fee': {'mode': 'included', 'money': _money(100)},
    });
    final purchase = post(10, {
      'type': 'prepaid_purchase',
      'title': '数字服务',
      'fromAccountId': shop['accountId'],
      'paid': _money(800),
      'categoryId': 'cat_service',
    });
    post(11, {
      'type': 'refund',
      'title': '服务部分退款',
      'originalId': purchase['id'],
      'principal': _money(300),
    });
  }
}
