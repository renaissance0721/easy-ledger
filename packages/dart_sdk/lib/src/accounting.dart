part of '../easy_ledger.dart';

const _fields = {
  'type',
  'occurredAt',
  'timeZone',
  'ledgerId',
  'fromAccountId',
  'toAccountId',
  'paymentChannelId',
  'settleCurrency',
  'toSettleCurrency',
  'currency',
  'fromCurrency',
  'toCurrency',
  'fromMoney',
  'toMoney',
  'categoryId',
  'title',
  'note',
  'merchant',
  'tags',
  'paid',
  'originalMoney',
  'rate',
  'received',
  'principal',
  'principalCny',
  'fee',
  'templateId',
  'originalId',
  'refundFee',
  'delta',
  'accountId',
  'linkedLedgerIds',
};

class _Plan {
  final Json draft;
  final deltas = <String, int>{};
  final pocketDeltas = <String, int>{};
  final pocketMeta = <String, ({String wallet, String currency, int digits})>{};
  final items = <({String view, String category, String kind, int amount})>[];
  int principal = 0, fee = 0;
  List<String> linkedLedgerIds = const [];
  _Plan(this.draft);
  void addPocket(String walletId, String currency, int digits, int delta) {
    final key = '$walletId:$currency';
    pocketDeltas[key] = (pocketDeltas[key] ?? 0) + delta;
    pocketMeta[key] = (wallet: walletId, currency: currency, digits: digits);
  }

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
    'linkedLedgerIds': linkedLedgerIds,
    if (draft['toAccountId'] != null && deltas.containsKey(draft['toAccountId']))
      'received': _money(deltas[draft['toAccountId']]!)
    else if (draft['toAccountId'] != null ||
        draft['type'] == 'income' ||
        draft['type'] == 'refund')
      'received': _money(
        draft['type'] == 'refund' ? principal + fee : principal,
      ),
    if (draft['fromAccountId'] != null &&
        deltas.containsKey(draft['fromAccountId']))
      'paid': _money(-deltas[draft['fromAccountId']]!)
    else if (draft['fromAccountId'] != null ||
        draft['type'] == 'expense' ||
        draft['type'] == 'merchant_topup')
      'paid': _money(principal + fee),
    'accountChanges': [
      for (final d in deltas.entries)
        {'accountId': d.key, 'delta': _money(d.value)},
    ],
    if (pocketDeltas.isNotEmpty)
      'pocketChanges': [
        for (final e in pocketDeltas.entries)
          {
            'walletId': pocketMeta[e.key]!.wallet,
            'currency': pocketMeta[e.key]!.currency,
            'delta': _moneyCurrency(
              e.value,
              pocketMeta[e.key]!.currency,
              pocketMeta[e.key]!.digits,
            ),
          },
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
      'SELECT a.*,w.prepaid,w.archived,w.deleted FROM accounts a JOIN wallets w ON a.wallet=w.id WHERE a.id=?',
      [id],
    );
    if (!historical && a['deleted'] == 1) {
      _fail('ACCOUNT_ARCHIVED', '钱包已在回收站，请先恢复', {'accountId': id});
    }
    if (!historical && a['archived'] == 1) {
      _fail('ACCOUNT_ARCHIVED', '账户已归档', {'accountId': id});
    }
    if (date.compareTo(a['since_day'] as String) < 0) {
      _invalid('occurredAt', '交易日期早于账户期初');
    }
    return a;
  }

  void _ledgerCheck(String id, {bool historical = false}) {
    final l = rows('SELECT * FROM ledgers WHERE id=?', [id]);
    if (l.isEmpty) _invalid('ledgerId', '账本不存在');
    if (!historical && l.single['archived'] == 1) {
      _fail('NOT_EDITABLE', '该账本已归档，请先恢复或切换其他账本');
    }
  }

  void _categoryCheck(String id, String kind, {bool historical = false}) {
    final c = one('SELECT * FROM categories WHERE id=?', [id]);
    if (c['kind'] != kind) _invalid('categoryId', '收支分类不匹配');
    if (!historical && c['archived'] == 1) _fail('CATEGORY_ARCHIVED', '分类已归档');
  }

  _Plan plan(
    Json input, {
    bool historical = false,
    Json? old,
    String? validatingId,
  }) {
    final d = <String, dynamic>{
      for (final k in _fields)
        if (input[k] != null) k: input[k],
    };
    // Links live in transaction_ledgers; treat them as a top-level preview
    // input and never duplicate them inside the persisted draft JSON.
    final rawLinks = d.remove('linkedLedgerIds');
    final linksProvided = rawLinks != null;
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
      'paymentChannelId',
      'categoryId',
    ]) {
      if (d[key] != null) d[key] = _req(d, key);
    }
    if (d['paymentChannelId'] != null) {
      final ch = rows('SELECT archived FROM payment_channels WHERE id=?', [
        d['paymentChannelId'],
      ]);
      if (ch.isEmpty) _invalid('paymentChannelId', '支付渠道不存在');
      if (!historical && ch.single['archived'] == 1) {
        _fail('NOT_EDITABLE', '支付渠道已归档');
      }
    }
    if (d['settleCurrency'] != null) {
      d['settleCurrency'] = _req(d, 'settleCurrency').toUpperCase();
    }
    if (d['toSettleCurrency'] != null) {
      d['toSettleCurrency'] = _req(d, 'toSettleCurrency').toUpperCase();
    }
    if (d['currency'] != null) {
      d['currency'] = _req(d, 'currency').toUpperCase();
    }
    if (d['fromCurrency'] != null) {
      d['fromCurrency'] = _req(d, 'fromCurrency').toUpperCase();
    }
    if (d['toCurrency'] != null) {
      d['toCurrency'] = _req(d, 'toCurrency').toUpperCase();
    }
    if (!historical) {
      const keys = {'id', 'expectedVersion', 'operationId', 'fx'};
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
    if (validatingId == null && !_applyingRemoteSync && day.compareTo(today) > 0) {
      _invalid('occurredAt', '未来交易请使用计划');
    }
    if (type == 'refund') {
      // A refund always inherits its original transaction's primary ledger.
      final original = _req(d, 'originalId');
      final source = tx(original);
      d['ledgerId'] = (source['ledger'] as String?) ?? 'ledger_daily';
      _ledgerCheck(d['ledgerId'] as String, historical: true);
    } else {
      d['ledgerId'] ??= 'ledger_daily';
      _ledgerCheck(_req(d, 'ledgerId'), historical: historical);
    }
    for (final k in ['title', 'merchant', 'note', 'timeZone', 'templateId']) {
      if (d[k] != null && d[k] is! String) _invalid(k);
    }
    if (d['tags'] != null) d['tags'] = List<String>.from(d['tags'] as List);
    final before = old == null ? null : _decode(old['draft']);
    if (before != null) {
      for (final key in ['title', 'merchant', 'tags']) {
        if (!input.containsKey(key) && before[key] != null) {
          d[key] = before[key];
        }
      }
      if (rows("SELECT 1 FROM pending WHERE posted=?", [
        old!['id'],
      ]).isNotEmpty) {
        for (final k in [
          'type',
          'fromAccountId',
          'originalMoney',
          'paid',
          'occurredAt',
        ]) {
          if (jsonEncode(_sorted(d[k])) != jsonEncode(_sorted(before[k]))) {
            _fail('NOT_EDITABLE', '已确认扣款只允许更改分类和备注');
          }
        }
      }
    }
    if (historical) {
      if (input['fx'] != null) d['fx'] = input['fx'];
    } else if (type == 'refund') {
      // Refund handles originalMoney & FX validation in the refund branch below.
    } else if (before?['fx'] != null &&
        d['rate'] == null &&
        ['type', 'paid', 'received', 'originalMoney'].every(
          (k) => jsonEncode(_sorted(before![k])) == jsonEncode(_sorted(d[k])),
        )) {
      d['fx'] = before!['fx'];
    } else {
      _applyCurrency(d, day);
    }
    final r = _Plan(d);
    if (type != 'refund') {
      final primary = d['ledgerId'] as String;
      r.linkedLedgerIds = linksProvided
          ? _normalizeLinkedLedgers(
              rawLinks,
              primary,
              requireActive: !historical,
            )
          : (before != null && old != null
                ? _linkedLedgerIds(old['id'] as String, excludePrimary: primary)
                : const <String>[]);
    }
    if (type == 'refund') {
      final original = _req(d, 'originalId');
      final parent = tx(original);
      final primary = d['ledgerId'] as String;
      // By default a refund inherits every linked ledger of its original
      // transaction so each ledger nets the refund consistently.
      r.linkedLedgerIds = linksProvided
          ? _normalizeLinkedLedgers(
              rawLinks,
              primary,
              requireActive: !historical,
            )
          : _linkedLedgerIds(original, excludePrimary: primary);
      if (time.microsecondsSinceEpoch < (parent['utc_us'] as int)) {
        _invalid('occurredAt', '退款时间不能早于原交易');
      }
      final context = refundContext(original, excluding: validatingId);
      final origin = _decode(parent['draft']);
      final origMoneyMap = origin['originalMoney'] is Map
          ? Map<String, dynamic>.from(origin['originalMoney'] as Map)
          : null;
      final origCur = (origMoneyMap?['currency'] as String?)?.toUpperCase();
      final origFromSettle =
          (origin['settleCurrency'] as String?)?.toUpperCase() ?? 'CNY';
      final origToSettle =
          (origin['toSettleCurrency'] as String?)?.toUpperCase() ??
          (parent['kind'] == 'merchant_topup' ? origFromSettle : 'CNY');
      final isForeignPocketRefund =
          origCur != null &&
          origCur != 'CNY' &&
          (origFromSettle == origCur || origToSettle == origCur);
      final fee = d['refundFee'] == null
          ? 0
          : _minor(d['refundFee'], zero: true);
      final remCnyPrincipal = _minor(context['remainingPrincipal'], zero: true);
      final remCnyFee = _minor(context['remainingFee'], zero: true);

      int principal = 0;
      int? refundOrigMinor;
      int origDigits = 2;
      if (isForeignPocketRefund) {
        origDigits = (_currencyRow(origCur)['digits'] as num).toInt();
        final remOrigMinor = _minorForCurrency(
          context['remainingOriginalPrincipal'],
          origDigits,
          zero: true,
        );
        final origTotalMinor = _minorForCurrency(origMoneyMap, origDigits);
        if (d['originalMoney'] != null) {
          final om = _obj(d['originalMoney']);
          if (_req(om, 'currency').toUpperCase() != origCur) {
            _invalid('originalMoney', '退款原币须与原交易币种 $origCur 一致');
          }
          refundOrigMinor = _minorForCurrency(om, origDigits, zero: true);
          if (refundOrigMinor > remOrigMinor) {
            _fail('REFUND_LIMIT_EXCEEDED', '超出剩余可退外币额度', context);
          }
          d['originalMoney'] = _moneyCurrency(
            refundOrigMinor,
            origCur,
            origDigits,
          );
          if (d['principal'] != null) {
            principal = _minor(d['principal'], zero: true);
          } else if (refundOrigMinor == 0) {
            principal = 0;
          } else if (refundOrigMinor == remOrigMinor) {
            principal = remCnyPrincipal;
          } else {
            final parentPrincipal = (parent['principal'] as int);
            principal = _rounded(
              BigInt.from(refundOrigMinor) * BigInt.from(parentPrincipal),
              BigInt.from(origTotalMinor),
            ).toInt();
            if (principal > remCnyPrincipal) principal = remCnyPrincipal;
            if (principal <= 0 && remCnyPrincipal > 0) principal = 1;
          }
          d['principal'] = _money(principal);
        } else {
          principal = d['principal'] == null
              ? 0
              : _minor(d['principal'], zero: true);
          if (principal > 0) {
            if (principal == remCnyPrincipal) {
              refundOrigMinor = remOrigMinor;
            } else {
              final parentPrincipal = (parent['principal'] as int);
              refundOrigMinor = parentPrincipal > 0
                  ? _rounded(
                      BigInt.from(principal) * BigInt.from(origTotalMinor),
                      BigInt.from(parentPrincipal),
                    ).toInt()
                  : 0;
              if (refundOrigMinor > remOrigMinor) {
                refundOrigMinor = remOrigMinor;
              }
            }
            if (refundOrigMinor > 0) {
              d['originalMoney'] = _moneyCurrency(
                refundOrigMinor,
                origCur,
                origDigits,
              );
            }
          }
        }
      } else {
        principal = d['principal'] == null
            ? 0
            : _minor(d['principal'], zero: true);
      }

      if (principal + fee == 0 && (refundOrigMinor ?? 0) == 0) {
        _invalid('principal');
      }
      if (principal > remCnyPrincipal || fee > remCnyFee) {
        _fail('REFUND_LIMIT_EXCEEDED', '超出剩余可退额度', context);
      }
      final to = (d['toAccountId'] ?? context['defaultAccountId']) as String?;
      final prepaid = parent['kind'] == 'prepaid_purchase';
      Json? targetAcct;
      if (to == null) {
        if (parent['kind'] != 'expense' || origin['fromAccountId'] != null) {
          _req(d, 'toAccountId');
        }
      } else {
        targetAcct = _account(to, day, historical: historical);
        if (prepaid
            ? to != origin['fromAccountId']
            : targetAcct['prepaid'] == 1) {
          _invalid('toAccountId', '退款账户与原交易记账方式不一致');
        }
      }
      r.principal = principal;
      r.fee = fee;
      d.remove('fromAccountId');
      for (final k in ['fee', 'paid', 'accountId', 'delta']) {
        d.remove(k);
      }
      if (to != null) {
        d['toAccountId'] = to;
      } else {
        d.remove('toAccountId');
      }
      if (d['received'] != null && _minor(d['received']) != principal + fee) {
        _invalid('received', '退款到账金额与退还本金和费用不符');
      }
      d['received'] = _money(principal + fee);
      d['categoryId'] = origin['categoryId'];
      final refundToCur = isForeignPocketRefund
          ? ((d['settleCurrency'] as String?) ?? origFromSettle)
          : 'CNY';
      if (isForeignPocketRefund && refundToCur != 'CNY') {
        d['settleCurrency'] = refundToCur;
      } else {
        d.remove('settleCurrency');
      }
      if (to != null && targetAcct != null) {
        if (isForeignPocketRefund &&
            refundToCur == origCur &&
            (refundOrigMinor ?? 0) > 0) {
          r.addPocket(
            targetAcct['wallet'] as String,
            origCur,
            origDigits,
            refundOrigMinor!,
          );
          if (fee > 0) r.deltas[to] = fee;
        } else {
          r.deltas[to] = principal + fee;
        }
      }
      if (parent['kind'] == 'merchant_topup') {
        final source = origin['toAccountId'] as String;
        final sourceAcct = _account(source, day, historical: historical);
        d['fromAccountId'] = source;
        if (isForeignPocketRefund &&
            origToSettle == origCur &&
            (refundOrigMinor ?? 0) > 0) {
          d['toSettleCurrency'] = origToSettle;
          r.addPocket(
            sourceAcct['wallet'] as String,
            origCur,
            origDigits,
            -refundOrigMinor!,
          );
        } else {
          r.deltas[source] = -principal;
        }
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
      final acct = _account(a, day, historical: historical);
      final cur = (d['currency'] as String?) ?? 'CNY';
      if (cur == 'CNY') {
        r.deltas[a] = _minor(d['delta'], signed: true);
        r.principal = r.deltas[a]!.abs();
      } else {
        final curRow = _currencyRow(cur);
        final digits = (curRow['digits'] as num).toInt();
        final deltaMinor = _minorForCurrency(d['delta'], digits, signed: true);
        r.addPocket(acct['wallet'] as String, cur, digits, deltaMinor);
        if (historical && d['principalCny'] != null) {
          r.principal = _minor(d['principalCny'], zero: true);
          d['principalCny'] = _money(r.principal);
        } else {
          final priced = _price({
            'amount': _fmtDigits(deltaMinor.abs(), digits),
            'currency': cur,
          }, day);
          r.principal = priced.cents ?? 0;
          if (!historical || d['principalCny'] != null) {
            d['principalCny'] = _money(r.principal);
            if (priced.quote != null) d['fx'] = priced.quote;
          }
        }
        d['currency'] = cur;
      }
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
    final settleCur = (d['settleCurrency'] as String?) ?? 'CNY';
    final toSettleCur = (d['toSettleCurrency'] as String?) ?? settleCur;
    void applyAccountLeg(
      String accountId,
      Json acctRow,
      int cnyAmount, {
      required bool credit,
      String? legCurrency,
    }) {
      final useCur = legCurrency ?? settleCur;
      if (useCur == 'CNY') {
        r.deltas[accountId] = credit ? cnyAmount : -cnyAmount;
      } else {
        final orig = d['originalMoney'];
        if (orig is! Map || orig['currency'] != useCur) {
          _invalid('settleCurrency', '原币直扣币种须与原币金额一致');
        }
        final curRow = _currencyRow(useCur);
        final digits = (curRow['digits'] as num).toInt();
        final minor = _minorForCurrency(orig, digits);
        r.addPocket(
          acctRow['wallet'] as String,
          useCur,
          digits,
          credit ? minor : -minor,
        );
      }
    }
    final moving = type == 'transfer' || type == 'merchant_topup';
    if (!moving && d['fee'] != null) _invalid('fee', '手续费适用于转账和充值');
    if (type == 'income') {
      final to = d['toAccountId'] as String?;
      Json? toAcct;
      if (to != null) {
        toAcct = _account(to, day, historical: historical);
        if (toAcct['prepaid'] == 1) {
          _invalid('toAccountId', '预付账户应通过充值入账');
        }
      }
      if (d['fromAccountId'] != null || d['paid'] != null) _invalid('paid');
      final cat = _req(d, 'categoryId');
      _categoryCheck(cat, 'income', historical: historical);
      r.principal = _minor(d['received']);
      if (to != null && toAcct != null) {
        applyAccountLeg(to, toAcct, r.principal, credit: true);
      }
      r.add(cat, r.principal, kind: 'income');
      return r;
    }
    if (type == 'expense' && d['fromAccountId'] == null) {
      if (d['toAccountId'] != null || d['received'] != null) {
        _invalid('toAccountId');
      }
      final cat = _req(d, 'categoryId');
      _categoryCheck(cat, 'expense', historical: historical);
      r.principal = _minor(d['paid']);
      r.add(cat, r.principal);
      return r;
    }
    if (type == 'merchant_topup' && d['fromAccountId'] == null) {
      final to = _req(d, 'toAccountId');
      final toAcct = _account(to, day, historical: historical);
      if (toAcct['prepaid'] != 1) {
        _invalid('toAccountId', '余额充值目标须为不可提现余额账户');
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
      if (r.principal <= 0) _invalid('paid', '充值金额必须大于手续费');
      for (final key in ['received', 'principal']) {
        if (d[key] != null && _minor(d[key]) != r.principal) {
          _invalid(key, '到账本金和手续费之和必须等于实际支付金额');
        }
      }
      _minor(_money(paid));
      applyAccountLeg(
        to,
        toAcct,
        r.principal,
        credit: true,
        legCurrency: toSettleCur,
      );
      d['categoryId'] ??= 'cat_topup';
      final cat = _req(d, 'categoryId');
      _categoryCheck(cat, 'expense', historical: historical);
      r.add(cat, r.principal, view: 'cash');
      return r;
    }
    final from = _req(d, 'fromAccountId');
    final fromAcct = _account(from, day, historical: historical);
    final prepaid = fromAcct['prepaid'] == 1;
    if (!moving) {
      if (d['toAccountId'] != null || d['received'] != null) {
        _invalid('toAccountId');
      }
      if (!prepaid && type == 'prepaid_purchase') _invalid('fromAccountId');
      if (prepaid) d['type'] = 'prepaid_purchase';
      final cat = _req(d, 'categoryId');
      _categoryCheck(cat, 'expense', historical: historical);
      r.principal = _minor(d['paid']);
      applyAccountLeg(from, fromAcct, r.principal, credit: false);
      r.add(cat, r.principal, view: prepaid ? 'consumption' : null);
      return r;
    }
    final to = _req(d, 'toAccountId');
    final toAcct = _account(to, day, historical: historical);
    final topup = type == 'merchant_topup';
    final fromCur = (d['fromCurrency'] as String?) ?? 'CNY';
    final toCur = (d['toCurrency'] as String?) ?? fromCur;
    final isFxTransfer = !topup && (fromCur != 'CNY' || toCur != 'CNY');
    if (isFxTransfer) {
      if (prepaid || toAcct['prepaid'] == 1) {
        _invalid('toAccountId', '外币转账/购汇仅支持可提现余额账户');
      }
      if (from == to && fromCur == toCur) {
        _invalid('toAccountId', '同一账户内兑换须选择不同币种');
      }
      final fromCurRow = _currencyRow(fromCur);
      final toCurRow = _currencyRow(toCur);
      final fromDigits = (fromCurRow['digits'] as num).toInt();
      final toDigits = (toCurRow['digits'] as num).toInt();
      final fromMoney = d['fromMoney'] ?? d['paid'];
      final toMoney = d['toMoney'] ?? d['received'] ?? fromMoney;
      final fromMinor = _minorForCurrency(fromMoney, fromDigits);
      final toMinor = _minorForCurrency(toMoney, toDigits);
      d['fromCurrency'] = fromCur;
      d['toCurrency'] = toCur;
      d['fromMoney'] = _moneyCurrency(fromMinor, fromCur, fromDigits);
      d['toMoney'] = _moneyCurrency(toMinor, toCur, toDigits);
      final fee = d['fee'] == null
          ? <String, dynamic>{'mode': 'none'}
          : _obj(d['fee']);
      final mode = _req(fee, 'mode');
      if (!['none', 'included', 'additional'].contains(mode)) {
        _invalid('fee.mode');
      }
      int feeMinor = 0;
      String feeCur = fromCur;
      int feeDigits = fromDigits;
      if (mode == 'none') {
        r.fee = 0;
        if (fee['money'] != null) {
          final rawFeeCur =
              ((fee['money'] is Map ? fee['money']['currency'] : null)
                      as String?)
                  ?.toUpperCase() ??
              fromCur;
          final dgt = (_currencyRow(rawFeeCur)['digits'] as num).toInt();
          if (_minorForCurrency(fee['money'], dgt, zero: true) != 0) {
            _invalid('fee.money');
          }
        }
      } else {
        final feeMoneyObj = _obj(fee['money']);
        feeCur = (feeMoneyObj['currency'] as String?)?.toUpperCase() ?? fromCur;
        feeDigits = (_currencyRow(feeCur)['digits'] as num).toInt();
        feeMinor = _minorForCurrency(feeMoneyObj, feeDigits);
        fee['money'] = _moneyCurrency(feeMinor, feeCur, feeDigits);
        if (mode == 'included' && feeCur == fromCur && feeMinor >= fromMinor) {
          _invalid('fee.money', '内扣手续费须小于卖出金额');
        }
        if (feeCur == 'CNY') {
          r.fee = feeMinor;
          fee.remove('cnyMoney');
          fee.remove('fx');
          fee.remove('rate');
        } else if (fee['cnyMoney'] != null) {
          r.fee = _minor(fee['cnyMoney'], zero: true);
          fee['cnyMoney'] = _money(r.fee);
          if (fee['fx'] == null && r.fee > 0) {
            fee['fx'] = {
              'source': 'actual',
              'rate': _effective(r.fee, _fmtDigits(feeMinor, feeDigits)),
            };
          }
          fee.remove('rate');
        } else {
          final feeRate = fee.remove('rate') as String?;
          final pricedFee = _price(
            {'amount': _fmtDigits(feeMinor, feeDigits), 'currency': feeCur},
            day,
            rate: feeRate,
          );
          if (pricedFee.cents == null) {
            if (historical) {
              r.fee = 0;
            } else {
              _fail(
                'RATE_REQUIRED',
                '手续费币种 $feeCur 暂无汇率，请先刷新汇率或填写折算人民币',
              );
            }
          } else {
            r.fee = pricedFee.cents!;
            fee['cnyMoney'] = _money(r.fee);
            if (pricedFee.quote != null) fee['fx'] = pricedFee.quote;
          }
        }
        if (r.fee > 0) {
          fee['categoryId'] ??= 'cat_fee';
          final cat = _req(fee, 'categoryId');
          _categoryCheck(cat, 'expense', historical: historical);
          r.add(cat, r.fee);
        }
      }
      d['fee'] = fee;
      if (fromCur == 'CNY') {
        r.deltas[from] = (r.deltas[from] ?? 0) - fromMinor;
      } else {
        r.addPocket(
          fromAcct['wallet'] as String,
          fromCur,
          fromDigits,
          -fromMinor,
        );
      }
      if (mode == 'additional' && feeMinor > 0) {
        if (feeCur == 'CNY') {
          r.deltas[from] = (r.deltas[from] ?? 0) - feeMinor;
        } else {
          r.addPocket(
            fromAcct['wallet'] as String,
            feeCur,
            feeDigits,
            -feeMinor,
          );
        }
      }
      if (toCur == 'CNY') {
        r.deltas[to] = (r.deltas[to] ?? 0) + toMinor;
      } else {
        r.addPocket(toAcct['wallet'] as String, toCur, toDigits, toMinor);
      }
      if (fromCur == 'CNY') {
        r.principal = fromMinor;
        d.remove('principalCny');
      } else if (toCur == 'CNY') {
        r.principal = toMinor;
        d.remove('principalCny');
      } else if (d['principalCny'] != null &&
          (historical ||
              (before != null &&
                  jsonEncode(_sorted(before['fromMoney'])) ==
                      jsonEncode(_sorted(d['fromMoney'])) &&
                  before['occurredAt'] == d['occurredAt']))) {
        r.principal = _minor(d['principalCny'], zero: true);
        d['principalCny'] = _money(r.principal);
      } else {
        final priced = _price({
          'amount': _fmtDigits(fromMinor, fromDigits),
          'currency': fromCur,
        }, day);
        r.principal = priced.cents ?? 0;
        if (!historical || d['principalCny'] != null) {
          d['principalCny'] = _money(r.principal);
          if (priced.quote != null) d['fx'] = priced.quote;
        }
      }
      return r;
    }
    if (from == to || prepaid || (toAcct['prepaid'] == 1) != topup) {
      _invalid('toAccountId', '不可提现余额账户须使用余额充值或消费，普通转账须为不同可提现账户');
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
    if (topup && (settleCur != 'CNY' || toSettleCur != 'CNY')) {
      applyAccountLeg(from, fromAcct, paid, credit: false, legCurrency: settleCur);
      applyAccountLeg(to, toAcct, r.principal, credit: true, legCurrency: toSettleCur);
    } else {
      r.deltas[from] = -paid;
      r.deltas[to] = r.principal;
    }
    if (topup) {
      d['categoryId'] ??= 'cat_topup';
      final cat = _req(d, 'categoryId');
      _categoryCheck(cat, 'expense', historical: historical);
      r.add(cat, r.principal, view: 'cash');
    }
    return r;
  }

  Json refundContext(String id, {String? excluding}) {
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
      'SELECT COALESCE(SUM(principal),0) AS p,COALESCE(SUM(fee),0) AS f FROM transactions WHERE parent=? AND deleted=0 AND id IS NOT ?',
      [id, excluding],
    );
    final d = _decode(row['draft']);
    final base = <String, dynamic>{
      'originalId': id,
      'defaultAccountId': d['fromAccountId'],
      'refundedPrincipal': _money(used['p'] as int),
      'refundedFee': _money(used['f'] as int),
      'remainingPrincipal': _money(
        (row['principal'] as int) - (used['p'] as int),
      ),
      'remainingFee': _money((row['fee'] as int) - (used['f'] as int)),
    };
    final origMoney = d['originalMoney'] is Map
        ? Map<String, dynamic>.from(d['originalMoney'] as Map)
        : null;
    final origCur = (origMoney?['currency'] as String?)?.toUpperCase();
    final fromSettle = (d['settleCurrency'] as String?)?.toUpperCase() ?? 'CNY';
    final toSettle =
        (d['toSettleCurrency'] as String?)?.toUpperCase() ??
        (row['kind'] == 'merchant_topup' ? fromSettle : 'CNY');
    if (origCur != null &&
        origCur != 'CNY' &&
        (fromSettle == origCur || toSettle == origCur)) {
      final origDigits = (_currencyRow(origCur)['digits'] as num).toInt();
      final origTotalMinor = _minorForCurrency(origMoney, origDigits);
      final parentPrincipal = (row['principal'] as int);
      var usedOrigMinor = 0;
      for (final child in rows(
        'SELECT draft,principal FROM transactions WHERE parent=? AND deleted=0 AND id IS NOT ?',
        [id, excluding],
      )) {
        final cd = _decode(child['draft']);
        final com = cd['originalMoney'];
        if (com is Map &&
            (com['currency'] as String?)?.toUpperCase() == origCur) {
          usedOrigMinor += _minorForCurrency(com, origDigits, zero: true);
        } else if (parentPrincipal > 0) {
          usedOrigMinor += _rounded(
            BigInt.from(child['principal'] as int) *
                BigInt.from(origTotalMinor),
            BigInt.from(parentPrincipal),
          ).toInt();
        }
      }
      if (usedOrigMinor > origTotalMinor) usedOrigMinor = origTotalMinor;
      base['originalCurrency'] = origCur;
      base['originalDigits'] = origDigits;
      base['settleCurrency'] = fromSettle;
      base['toSettleCurrency'] = toSettle;
      base['refundedOriginalPrincipal'] = _moneyCurrency(
        usedOrigMinor,
        origCur,
        origDigits,
      );
      base['remainingOriginalPrincipal'] = _moneyCurrency(
        origTotalMinor - usedOrigMinor,
        origCur,
        origDigits,
      );
    }
    return base;
  }
}
