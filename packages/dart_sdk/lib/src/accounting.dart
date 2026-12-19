part of '../easy_ledger.dart';

const _fields = {
  'type',
  'occurredAt',
  'timeZone',
  'ledgerId',
  'fromAccountId',
  'toAccountId',
  'categoryId',
  'title',
  'note',
  'merchant',
  'tags',
  'paid',
  'received',
  'principal',
  'fee',
  'templateId',
  'originalId',
  'refundFee',
  'delta',
  'accountId',
};

class _Plan {
  final Json draft;
  final deltas = <String, int>{};
  final items = <({String view, String category, String kind, int amount})>[];
  int principal = 0, fee = 0;
  _Plan(this.draft);
  void add(
    String category,
    int amount, {
    String? view,
    String kind = 'expense',
  }) {
    if (amount == 0) return;
    for (final v in ['cash', 'consumption']) {
      if (view == null || v == view) {
        items.add((view: v, category: category, kind: kind, amount: amount));
      }
    }
  }

  int sum(String view, String kind) => items
      .where((i) => i.view == view && i.kind == kind)
      .fold(0, (a, i) => a + i.amount);
  Json result() => {
    'canCommit': true,
    'warnings': <String>[],
    'draft': draft,
    'principal': _money(principal),
    'feeAmount': _money(fee),
    if (draft['toAccountId'] != null)
      'received': _money(deltas[draft['toAccountId']]!),
    if (draft['fromAccountId'] != null)
      'paid': _money(-deltas[draft['fromAccountId']]!),
    'accountChanges': [
      for (final d in deltas.entries)
        {'accountId': d.key, 'delta': _money(d.value)},
    ],
    'reportImpact': {
      for (final v in ['cash', 'consumption'])
        v: {
          'expenseDelta': _money(sum(v, 'expense')),
          'incomeDelta': _money(sum(v, 'income')),
        },
    },
  };
}

extension _Accounting on _Store {
  Json _account(String id, String date, {bool historical = false}) {
    final a = one(
      'SELECT a.*,w.prepaid,w.archived FROM accounts a JOIN wallets w ON a.wallet=w.id WHERE a.id=?',
      [id],
    );
    if (!historical && a['archived'] == 1) {
      _fail('ACCOUNT_ARCHIVED', '账户已归档', {'accountId': id});
    }
    if (date.compareTo(a['since_day'] as String) < 0) {
      _invalid('occurredAt', '交易日期早于账户期初');
    }
    return a;
  }

  void _categoryCheck(String id, String kind, {bool historical = false}) {
    final c = one('SELECT * FROM categories WHERE id=?', [id]);
    if (c['kind'] != kind) _invalid('categoryId', '收支分类不匹配');
    if (!historical && c['archived'] == 1) _fail('CATEGORY_ARCHIVED', '分类已归档');
  }

  _Plan plan(Json input, {bool historical = false}) {
    final d = <String, dynamic>{
      for (final k in _fields)
        if (input[k] != null) k: input[k],
    };
    final type = _req(d, 'type');
    final stamp = _req(d, 'occurredAt');
    // The exact normalized identifiers used for validation must also be persisted.
    d['type'] = type;
    d['occurredAt'] = stamp;
    for (final key in [
      'accountId',
      'originalId',
      'fromAccountId',
      'toAccountId',
      'categoryId',
    ]) {
      if (d[key] != null) d[key] = _req(d, key);
    }
    if (!historical) {
      const keys = {'id', 'expectedVersion', 'operationId'};
      for (final key in input.keys) {
        if (!keys.contains(key) &&
            !_fields.contains(key) &&
            input[key] != null) {
          _invalid(key, '本版不支持该交易字段');
        }
      }
    }
    final time = _timestamp(stamp);
    final day = stamp.substring(0, 10);
    if (day.compareTo(today) > 0) _invalid('occurredAt', '未来交易请使用计划');
    d['ledgerId'] ??= 'ledger_daily';
    if (d['ledgerId'] != 'ledger_daily') _invalid('ledgerId');
    for (final k in ['title', 'merchant', 'note', 'timeZone', 'templateId']) {
      if (d[k] != null && d[k] is! String) _invalid(k);
    }
    if (d['tags'] != null) d['tags'] = List<String>.from(d['tags'] as List);
    final r = _Plan(d);
    if (type == 'refund') {
      final original = _req(d, 'originalId');
      final parent = tx(original);
      if (time.microsecondsSinceEpoch < (parent['utc_us'] as int)) {
        _invalid('occurredAt', '退款时间不能早于原交易');
      }
      final context = refundContext(original);
      final origin = _decode(parent['draft']);
      final principal = d['principal'] == null
          ? 0
          : _minor(d['principal'], zero: true);
      final fee = d['refundFee'] == null
          ? 0
          : _minor(d['refundFee'], zero: true);
      if (principal + fee == 0) _invalid('principal');
      if (principal > _minor(context['remainingPrincipal'], zero: true) ||
          fee > _minor(context['remainingFee'], zero: true)) {
        _fail('REFUND_LIMIT_EXCEEDED', '超出剩余可退额度', context);
      }
      final to = (d['toAccountId'] ?? context['defaultAccountId']) as String;
      final target = _account(to, day, historical: historical);
      final prepaid = parent['kind'] == 'prepaid_purchase';
      if (prepaid ? to != origin['fromAccountId'] : target['prepaid'] == 1) {
        _invalid('toAccountId', '退款账户与原交易记账方式不一致');
      }
      r.principal = principal;
      r.fee = fee;
      d.remove('fromAccountId');
      for (final k in ['fee', 'paid', 'accountId', 'delta']) {
        d.remove(k);
      }
      d['toAccountId'] = to;
      if (d['received'] != null && _minor(d['received']) != principal + fee) {
        _invalid('received', '退款到账金额与退还本金和费用不符');
      }
      d['received'] = _money(principal + fee);
      d['categoryId'] = origin['categoryId'];
      r.deltas[to] = principal + fee;
      if (parent['kind'] == 'merchant_topup') {
        final source = origin['toAccountId'] as String;
        _account(source, day, historical: historical);
        d['fromAccountId'] = source;
        r.deltas[source] = -principal;
        r.add(_req(origin, 'categoryId'), -principal, view: 'cash');
        if (fee != 0) r.add(_req(_obj(origin['fee']), 'categoryId'), -fee);
      } else {
        r.add(
          _req(origin, 'categoryId'),
          -principal,
          view: prepaid ? 'consumption' : null,
        );
      }
      return r;
    }
    if (d['originalId'] != null || d['refundFee'] != null) {
      _invalid('originalId');
    }
    if (type == 'adjustment') {
      final a = _req(d, 'accountId');
      _account(a, day, historical: historical);
      r.deltas[a] = _minor(d['delta'], signed: true);
      r.principal = r.deltas[a]!.abs();
      for (final k in [
        'fromAccountId',
        'toAccountId',
        'fee',
        'paid',
        'received',
        'principal',
        'categoryId',
      ]) {
        d.remove(k);
      }
      return r;
    }
    if (![
      'expense',
      'income',
      'prepaid_purchase',
      'merchant_topup',
      'transfer',
    ].contains(type)) {
      _invalid('type');
    }
    final moving = type == 'transfer' || type == 'merchant_topup';
    if (!moving && d['fee'] != null) _invalid('fee', '手续费适用于转账和充值');
    if (type == 'income') {
      final to = _req(d, 'toAccountId');
      if (_account(to, day, historical: historical)['prepaid'] == 1) {
        _invalid('toAccountId', '预付账户应通过充值入账');
      }
      if (d['fromAccountId'] != null || d['paid'] != null) _invalid('paid');
      final cat = _req(d, 'categoryId');
      _categoryCheck(cat, 'income', historical: historical);
      r.principal = _minor(d['received']);
      r.deltas[to] = r.principal;
      r.add(cat, r.principal, kind: 'income');
      return r;
    }
    final from = _req(d, 'fromAccountId');
    final prepaid = _account(from, day, historical: historical)['prepaid'] == 1;
    if (!moving) {
      if (d['toAccountId'] != null || d['received'] != null) {
        _invalid('toAccountId');
      }
      if (!prepaid && type == 'prepaid_purchase') _invalid('fromAccountId');
      if (prepaid) d['type'] = 'prepaid_purchase';
      final cat = _req(d, 'categoryId');
      _categoryCheck(cat, 'expense', historical: historical);
      r.principal = _minor(d['paid']);
      r.deltas[from] = -r.principal;
      r.add(cat, r.principal, view: prepaid ? 'consumption' : null);
      return r;
    }
    final to = _req(d, 'toAccountId');
    final topup = type == 'merchant_topup';
    if (from == to ||
        prepaid ||
        (_account(to, day, historical: historical)['prepaid'] == 1) != topup) {
      _invalid('toAccountId', '不可提现的商家余额须使用充值或消费，普通转账须为不同可提现账户');
    }
    final fee = d['fee'] == null
        ? <String, dynamic>{'mode': 'none'}
        : _obj(d['fee']);
    final mode = _req(fee, 'mode');
    if (!['none', 'included', 'additional'].contains(mode)) {
      _invalid('fee.mode');
    }
    r.fee = mode == 'none' ? 0 : _minor(fee['money']);
    if (mode == 'none' &&
        fee['money'] != null &&
        _minor(fee['money'], zero: true) != 0) {
      _invalid('fee.money');
    }
    if (r.fee > 0) {
      fee['categoryId'] ??= 'cat_fee';
      final cat = _req(fee, 'categoryId');
      _categoryCheck(cat, 'expense', historical: historical);
      r.add(cat, r.fee);
    }
    d['fee'] = fee;
    if (d['paid'] == null && d['principal'] == null) _invalid('paid');
    final paid = d['paid'] == null
        ? _minor(d['principal']) + r.fee
        : _minor(d['paid']);
    r.principal = paid - r.fee;
    if (r.principal <= 0) _invalid('paid', '扣款必须大于手续费');
    for (final key in ['received', 'principal']) {
      if (d[key] != null && _minor(d[key]) != r.principal) {
        _invalid(key, '到账本金和手续费之和必须等于实际扣款');
      }
    }
    _minor(_money(paid));
    r.deltas[from] = -paid;
    r.deltas[to] = r.principal;
    if (topup) {
      d['categoryId'] ??= 'cat_topup';
      final cat = _req(d, 'categoryId');
      _categoryCheck(cat, 'expense', historical: historical);
      r.add(cat, r.principal, view: 'cash');
    }
    return r;
  }

  Json refundContext(String id) {
    final row = tx(id);
    if (row['deleted'] == 1 ||
        ![
          'expense',
          'prepaid_purchase',
          'merchant_topup',
        ].contains(row['kind'])) {
      _fail('NOT_REFUNDABLE', '该交易不能退款');
    }
    final used = one(
      'SELECT COALESCE(SUM(principal),0) AS p,COALESCE(SUM(fee),0) AS f FROM transactions WHERE parent=? AND deleted=0',
      [id],
    );
    final d = _decode(row['draft']);
    return {
      'originalId': id,
      'defaultAccountId': d['fromAccountId'],
      'refundedPrincipal': _money(used['p'] as int),
      'refundedFee': _money(used['f'] as int),
      'remainingPrincipal': _money(
        (row['principal'] as int) - (used['p'] as int),
      ),
      'remainingFee': _money((row['fee'] as int) - (used['f'] as int)),
    };
  }
}
