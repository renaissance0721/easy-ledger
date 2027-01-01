import 'package:easy_ledger/easy_ledger.dart';

/// Immutable Money value mirroring SDK `{"amount": "67.00", "currency": "CNY"}`.
/// Never performs floating-point arithmetic on business amounts.
class MoneyValue {
  final String amount;
  final String currency;

  const MoneyValue({required this.amount, this.currency = 'CNY'});

  factory MoneyValue.fromJson(Map<String, dynamic> json) => MoneyValue(
        amount: (json['amount'] ?? '0.00').toString(),
        currency: (json['currency'] ?? 'CNY').toString(),
      );

  static MoneyValue? maybeFromJson(dynamic raw) {
    if (raw is Map) {
      return MoneyValue.fromJson(Map<String, dynamic>.from(raw));
    }
    return null;
  }

  Map<String, dynamic> toJson() => {'amount': amount, 'currency': currency};

  bool get isNegative => amount.startsWith('-');
  bool get isZero =>
      amount == '0' ||
      amount == '0.0' ||
      amount == '0.00' ||
      amount == '-0.00' ||
      RegExp(r'^-?0+(?:\.0+)?$').hasMatch(amount);
  bool get isPositive => !isNegative && !isZero;

  /// Only for chart pixel scaling — never used for accounting math.
  double toChartDouble() => double.tryParse(amount) ?? 0.0;
}

class WalletTypeDef {
  final String type;
  final String name;

  /// `false` = ordinary cash, `true` = non-withdrawable prepaid, `null` = custom (user selects).
  final bool? prepaid;

  const WalletTypeDef({
    required this.type,
    required this.name,
    required this.prepaid,
  });

  factory WalletTypeDef.fromJson(Json j) => WalletTypeDef(
        type: j['type'] as String,
        name: j['name'] as String,
        prepaid: j['prepaid'] as bool?,
      );

  bool get isCustom => prepaid == null;
}

class LedgerItem {
  final String id;
  final String name;
  final String? description;
  final String? icon;
  final String? color;
  final bool archived;
  final bool isDefault;
  final int version;
  final int transactionCount;

  const LedgerItem({
    required this.id,
    required this.name,
    this.description,
    this.icon,
    this.color,
    required this.archived,
    required this.isDefault,
    required this.version,
    this.transactionCount = 0,
  });

  factory LedgerItem.fromJson(Json j) => LedgerItem(
        id: j['id'] as String,
        name: j['name'] as String,
        description: j['description'] as String?,
        icon: j['icon'] as String?,
        color: j['color'] as String?,
        archived: j['archived'] == true,
        isDefault: j['isDefault'] == true || j['id'] == 'ledger_daily',
        version: (j['version'] ?? 1) as int,
        transactionCount: (j['transactionCount'] ?? 0) as int,
      );
}

class CurrencyInfo {
  final String code;
  final String name;
  final String symbol;
  final int digits;
  final int sortOrder;

  const CurrencyInfo({
    required this.code,
    required this.name,
    required this.symbol,
    required this.digits,
    this.sortOrder = 0,
  });

  factory CurrencyInfo.fromJson(Json j) => CurrencyInfo(
        code: (j['code'] ?? 'CNY') as String,
        name: (j['name'] ?? j['code'] ?? 'CNY') as String,
        symbol: (j['symbol'] ?? j['code'] ?? '¥') as String,
        digits: (j['digits'] ?? 2) as int,
        sortOrder: (j['sort_order'] ?? j['sortOrder'] ?? 0) as int,
      );
}

class WalletPocket {
  final String currency;
  final String currencyName;
  final String symbol;
  final int digits;
  final MoneyValue opening;
  final String openingDate;
  final MoneyValue balance;
  final MoneyValue? cnyEquivalent;
  final String? rate;
  final String? rateDate;
  final bool priced;
  final bool canRemove;

  const WalletPocket({
    required this.currency,
    required this.currencyName,
    required this.symbol,
    required this.digits,
    required this.opening,
    required this.openingDate,
    required this.balance,
    this.cnyEquivalent,
    this.rate,
    this.rateDate,
    required this.priced,
    required this.canRemove,
  });

  factory WalletPocket.fromJson(Json j) => WalletPocket(
        currency: (j['currency'] ?? 'CNY') as String,
        currencyName: (j['currencyName'] ?? j['currency'] ?? '人民币') as String,
        symbol: (j['symbol'] ?? '¥') as String,
        digits: (j['digits'] ?? 2) as int,
        opening: MoneyValue.fromJson(
          Map<String, dynamic>.from(j['opening'] as Map),
        ),
        openingDate: (j['openingDate'] ?? '') as String,
        balance: MoneyValue.fromJson(
          Map<String, dynamic>.from(j['balance'] as Map),
        ),
        cnyEquivalent: MoneyValue.maybeFromJson(j['cnyEquivalent']),
        rate: j['rate']?.toString(),
        rateDate: j['rateDate'] as String?,
        priced: j['priced'] != false,
        canRemove: j['canRemove'] == true,
      );
}

class PocketChange {
  final String walletId;
  final String currency;
  final MoneyValue delta;

  const PocketChange({
    required this.walletId,
    required this.currency,
    required this.delta,
  });

  factory PocketChange.fromJson(Json j) => PocketChange(
        walletId: j['walletId'] as String,
        currency: (j['currency'] ?? 'CNY') as String,
        delta: MoneyValue.fromJson(
          Map<String, dynamic>.from(j['delta'] as Map),
        ),
      );
}

class PaymentChannelItem {
  final String id;
  final String name;
  final String icon;
  final String color;
  final bool archived;
  final int version;
  final int sortOrder;
  final List<String> walletIds;
  final int usageCount;

  const PaymentChannelItem({
    required this.id,
    required this.name,
    required this.icon,
    required this.color,
    required this.archived,
    required this.version,
    this.sortOrder = 0,
    this.walletIds = const [],
    this.usageCount = 0,
  });

  factory PaymentChannelItem.fromJson(Json j) => PaymentChannelItem(
        id: j['id'] as String,
        name: j['name'] as String,
        icon: (j['icon'] ?? 'payment') as String,
        color: (j['color'] ?? '#0F766E') as String,
        archived: j['archived'] == true,
        version: (j['version'] ?? 1) as int,
        sortOrder: (j['sortOrder'] ?? 0) as int,
        walletIds: (j['walletIds'] as List? ?? const [])
            .map((e) => e.toString())
            .toList(),
        usageCount: (j['usageCount'] ?? 0) as int,
      );
}

class RateQuote {
  final String code;
  final String date;
  final String rate;
  final String source; // manual | frankfurter | actual
  final String? fetchedAt;

  const RateQuote({
    required this.code,
    required this.date,
    required this.rate,
    required this.source,
    this.fetchedAt,
  });

  factory RateQuote.fromJson(Json j) => RateQuote(
        code: (j['code'] ?? '') as String,
        date: (j['date'] ?? '') as String,
        rate: (j['rate'] ?? '').toString(),
        source: (j['source'] ?? 'manual') as String,
        fetchedAt: j['fetchedAt'] as String?,
      );

  static RateQuote? maybeFromJson(dynamic raw) {
    if (raw is Map) {
      return RateQuote.fromJson(Map<String, dynamic>.from(raw));
    }
    return null;
  }
}

class WalletRunway {
  final bool hasActiveSubscriptions;
  final String? nextChargeDate;
  final int supportedCharges;
  final String? firstShortfallDate;
  final MoneyValue? shortfall;
  final String? shortfallCurrency;
  final int unpricedCount;
  final String? balanceExpires;
  final bool expiresExpired;
  final bool expiresSoon;
  final int? daysToExpiry;

  const WalletRunway({
    required this.hasActiveSubscriptions,
    this.nextChargeDate,
    required this.supportedCharges,
    this.firstShortfallDate,
    this.shortfall,
    this.shortfallCurrency,
    this.unpricedCount = 0,
    this.balanceExpires,
    this.expiresExpired = false,
    this.expiresSoon = false,
    this.daysToExpiry,
  });

  factory WalletRunway.fromJson(Json j) => WalletRunway(
        hasActiveSubscriptions: j['hasActiveSubscriptions'] == true,
        nextChargeDate: j['nextChargeDate'] as String?,
        supportedCharges: (j['supportedCharges'] as num? ?? 0).toInt(),
        firstShortfallDate: j['firstShortfallDate'] as String?,
        shortfall: MoneyValue.maybeFromJson(j['shortfall']),
        shortfallCurrency: j['shortfallCurrency'] as String?,
        unpricedCount: (j['unpricedCount'] as num? ?? 0).toInt(),
        balanceExpires: j['balanceExpires'] as String?,
        expiresExpired: j['expiresExpired'] == true,
        expiresSoon: j['expiresSoon'] == true,
        daysToExpiry: (j['daysToExpiry'] as num?)?.toInt(),
      );
}

class WalletItem {
  final String id;
  final String accountId;
  final String name;
  final String type;
  final int version;
  final bool archived;
  final bool prepaid;
  final bool withdrawable;
  final bool includeInAssets;
  final String currency;
  final MoneyValue opening;
  final String openingDate;
  final MoneyValue balance;
  final MoneyValue cnyBalance;
  final MoneyValue pendingAmount;
  final MoneyValue availableBalance;
  final int pendingCount;
  final int unpricedPendingCount;
  final int unpricedPocketCount;
  final bool availableComplete;
  final bool multiCurrency;
  final List<WalletPocket> pockets;
  final bool typeConflict;
  final bool canReconfigure;
  final bool canPurge;
  final int linkedRecordCount;
  final bool deleted;
  final String? deletedAt;
  final String? institution;
  final String? alias;
  final String? last4;
  final String? country;
  final String? phone;
  final String? accountDetail;
  final String? accountDetail2;
  final bool hideCny;
  final int? sortOrder;
  final String? icon;
  final String? color;
  final String? note;
  final String? url;
  final String? balanceExpires;
  final List<String> boundCategoryIds;
  final WalletRunway? runway;

  const WalletItem({
    required this.id,
    required this.accountId,
    required this.name,
    required this.type,
    required this.version,
    required this.archived,
    required this.prepaid,
    required this.withdrawable,
    required this.includeInAssets,
    required this.currency,
    required this.opening,
    required this.openingDate,
    required this.balance,
    MoneyValue? cnyBalance,
    required this.pendingAmount,
    required this.availableBalance,
    required this.pendingCount,
    required this.unpricedPendingCount,
    this.unpricedPocketCount = 0,
    required this.availableComplete,
    this.multiCurrency = false,
    this.pockets = const [],
    required this.typeConflict,
    required this.canReconfigure,
    this.canPurge = false,
    this.linkedRecordCount = 0,
    this.deleted = false,
    this.deletedAt,
    this.institution,
    this.alias,
    this.last4,
    this.country,
    this.phone,
    this.accountDetail,
    this.accountDetail2,
    this.hideCny = false,
    this.sortOrder,
    this.icon,
    this.color,
    this.note,
    this.url,
    this.balanceExpires,
    this.boundCategoryIds = const [],
    this.runway,
  }) : cnyBalance = cnyBalance ?? balance;

  factory WalletItem.fromJson(Json j) {
    final bal =
        MoneyValue.fromJson(Map<String, dynamic>.from(j['balance'] as Map));
    final rawPockets = (j['pockets'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => WalletPocket.fromJson(Map<String, dynamic>.from(e)))
        .toList();
    return WalletItem(
      id: j['id'] as String,
      accountId: j['accountId'] as String,
      name: j['name'] as String,
      type: (j['type'] ?? 'custom') as String,
      version: (j['version'] ?? 1) as int,
      archived: j['archived'] == true,
      prepaid: j['prepaid'] == true,
      withdrawable: j['withdrawable'] != false,
      includeInAssets: j['includeInAssets'] != false,
      currency: (j['currency'] ?? 'CNY') as String,
      opening:
          MoneyValue.fromJson(Map<String, dynamic>.from(j['opening'] as Map)),
      openingDate: (j['openingDate'] ?? '') as String,
      balance: bal,
      cnyBalance: MoneyValue.maybeFromJson(j['cnyBalance']) ?? bal,
      pendingAmount: MoneyValue.maybeFromJson(j['pendingAmount']) ??
          const MoneyValue(amount: '0.00'),
      availableBalance: MoneyValue.maybeFromJson(j['availableBalance']) ?? bal,
      pendingCount: (j['pendingCount'] ?? 0) as int,
      unpricedPendingCount: (j['unpricedPendingCount'] ?? 0) as int,
      unpricedPocketCount: (j['unpricedPocketCount'] ?? 0) as int,
      availableComplete: j['availableComplete'] != false,
      multiCurrency: j['multiCurrency'] == true || rawPockets.length > 1,
      pockets: rawPockets,
      typeConflict: j['typeConflict'] == true,
      canReconfigure: j['canReconfigure'] == true,
      canPurge: j['canPurge'] == true,
      linkedRecordCount: (j['linkedRecordCount'] ?? 0) as int,
      deleted: j['deleted'] == true,
      deletedAt: j['deletedAt'] as String?,
      institution: j['institution'] as String?,
      alias: j['alias'] as String?,
      last4: j['last4'] as String?,
      country: j['country'] as String?,
      phone: j['phone'] as String?,
      accountDetail: j['accountDetail'] as String?,
      accountDetail2: j['accountDetail2'] as String?,
      hideCny: j['hideCny'] == true,
      sortOrder: j['sortOrder'] is int ? j['sortOrder'] as int : null,
      icon: j['icon'] as String?,
      color: j['color'] as String?,
      note: j['note'] as String?,
      url: j['url'] as String?,
      balanceExpires: j['balanceExpires'] as String?,
      boundCategoryIds: (j['boundCategoryIds'] as List? ?? const [])
          .map((e) => e.toString())
          .where((e) => e.isNotEmpty)
          .toList(),
      runway: j['runway'] is Map
          ? WalletRunway.fromJson(
              Map<String, dynamic>.from(j['runway'] as Map),
            )
          : null,
    );
  }

  bool get isMultiCurrency => pockets.length > 1;
  bool get hasBoundCategories => boundCategoryIds.isNotEmpty;

  bool matchesExpenseCategory(List<String> ancestorChain) {
    if (boundCategoryIds.isEmpty) return true;
    if (ancestorChain.isEmpty) return false;
    return boundCategoryIds.any(ancestorChain.contains);
  }

  WalletPocket? get singleForeignPocket =>
      pockets.length == 1 && pockets.first.currency != 'CNY'
          ? pockets.first
          : null;

  String get displaySubtitle {
    final parts = <String>[
      if (institution != null && institution!.isNotEmpty) institution!,
      if (alias != null && alias!.isNotEmpty) alias!,
      if (type == 'bank' && last4 != null && last4!.isNotEmpty) '尾号 $last4',
      if ((type == 'wechat' || type == 'alipay') &&
          phone != null &&
          phone!.isNotEmpty)
        phone!,
      if (type == 'bank_account' &&
          accountDetail != null &&
          accountDetail!.isNotEmpty)
        accountDetail!,
    ];
    return parts.join(' · ');
  }
}

class WalletListData {
  final List<WalletItem> items;
  final MoneyValue balance;
  final MoneyValue available;
  final MoneyValue prepaid;
  final MoneyValue pendingAmount;
  final int pendingCount;
  final int unpricedPendingCount;
  final bool availableComplete;

  const WalletListData({
    required this.items,
    required this.balance,
    required this.available,
    required this.prepaid,
    required this.pendingAmount,
    required this.pendingCount,
    required this.unpricedPendingCount,
    required this.availableComplete,
  });

  factory WalletListData.fromJson(Json j) {
    final avail = MoneyValue.fromJson(
      Map<String, dynamic>.from(j['available'] as Map),
    );
    return WalletListData(
      items: (j['items'] as List? ?? [])
          .map((e) => WalletItem.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList(),
      balance: MoneyValue.maybeFromJson(j['balance']) ?? avail,
      available: avail,
      prepaid: MoneyValue.fromJson(
        Map<String, dynamic>.from(j['prepaid'] as Map),
      ),
      pendingAmount: MoneyValue.maybeFromJson(j['pendingAmount']) ??
          const MoneyValue(amount: '0.00'),
      pendingCount: (j['pendingCount'] ?? 0) as int,
      unpricedPendingCount: (j['unpricedPendingCount'] ?? 0) as int,
      availableComplete: j['availableComplete'] != false,
    );
  }
}

class PendingSummary {
  final int pendingCount;
  final MoneyValue pendingAmount;
  final int unpricedPendingCount;
  final bool availableComplete;
  final List<Json> unpriced;

  const PendingSummary({
    required this.pendingCount,
    required this.pendingAmount,
    required this.unpricedPendingCount,
    required this.availableComplete,
    this.unpriced = const [],
  });

  static const empty = PendingSummary(
    pendingCount: 0,
    pendingAmount: MoneyValue(amount: '0.00'),
    unpricedPendingCount: 0,
    availableComplete: true,
  );

  factory PendingSummary.fromJson(Json j) => PendingSummary(
        pendingCount: (j['pendingCount'] ?? 0) as int,
        pendingAmount: MoneyValue.maybeFromJson(j['pendingAmount']) ??
            const MoneyValue(amount: '0.00'),
        unpricedPendingCount: (j['unpricedPendingCount'] ?? 0) as int,
        availableComplete: j['availableComplete'] != false,
        unpriced: (j['unpriced'] as List? ?? [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList(),
      );
}

class PendingOrder {
  final String id;
  final int version;
  final String status; // pending | settled | cancelled
  final String ledgerId;
  final String orderedAt;
  final String fromAccountId;
  final String categoryId;
  final String? note;
  final String displayTitle;
  final MoneyValue? originalMoney;
  final MoneyValue? estimatedPaid;
  final RateQuote? quote;
  final String modifiedAt;
  final List<String> allowedActions;
  // Populated when settled:
  final String? transactionId;
  final int? transactionVersion;
  final String? transactionStatus; // posted | deleted
  final MoneyValue? paid;
  final String? settledAt;
  final MoneyValue? difference;
  final String? undoOperationId;

  const PendingOrder({
    required this.id,
    required this.version,
    required this.status,
    this.ledgerId = 'ledger_daily',
    required this.orderedAt,
    required this.fromAccountId,
    required this.categoryId,
    required this.displayTitle,
    required this.modifiedAt,
    required this.allowedActions,
    this.note,
    this.originalMoney,
    this.estimatedPaid,
    this.quote,
    this.transactionId,
    this.transactionVersion,
    this.transactionStatus,
    this.paid,
    this.settledAt,
    this.difference,
    this.undoOperationId,
  });

  factory PendingOrder.fromJson(Json j) => PendingOrder(
        id: j['id'] as String,
        version: (j['version'] ?? 1) as int,
        status: (j['status'] ?? 'pending') as String,
        ledgerId: (j['ledgerId'] ?? 'ledger_daily') as String,
        orderedAt: (j['orderedAt'] ?? '') as String,
        fromAccountId: (j['fromAccountId'] ?? '') as String,
        categoryId: (j['categoryId'] ?? '') as String,
        note: j['note'] as String?,
        displayTitle: (j['displayTitle'] ?? j['note'] ?? '待扣支出') as String,
        originalMoney: MoneyValue.maybeFromJson(j['originalMoney']),
        estimatedPaid: MoneyValue.maybeFromJson(j['estimatedPaid']),
        quote: RateQuote.maybeFromJson(j['quote']),
        modifiedAt: (j['modifiedAt'] ?? '') as String,
        allowedActions: (j['allowedActions'] as List? ?? [])
            .map((e) => e.toString())
            .toList(),
        transactionId: j['transactionId'] as String?,
        transactionVersion: (j['transactionVersion'] as num?)?.toInt(),
        transactionStatus: j['transactionStatus'] as String?,
        paid: MoneyValue.maybeFromJson(j['paid']),
        settledAt: j['settledAt'] as String?,
        difference: MoneyValue.maybeFromJson(j['difference']),
        undoOperationId: j['undoOperationId'] as String?,
      );

  bool can(String action) => allowedActions.contains(action);
  bool get isPending => status == 'pending';
  bool get isSettled => status == 'settled';
  bool get isCancelled => status == 'cancelled';
  bool get isUnpriced => estimatedPaid == null;
  bool get isForeign =>
      originalMoney != null && originalMoney!.currency != 'CNY';
}

class SettlementPreview {
  final TransactionPreview preview;
  final String pendingId;
  final MoneyValue? estimatedPaid;
  final MoneyValue? difference;

  const SettlementPreview({
    required this.preview,
    required this.pendingId,
    this.estimatedPaid,
    this.difference,
  });

  factory SettlementPreview.fromJson(Json j) => SettlementPreview(
        preview: TransactionPreview.fromJson(j),
        pendingId: (j['pendingId'] ?? '') as String,
        estimatedPaid: MoneyValue.maybeFromJson(j['estimatedPaid']),
        difference: MoneyValue.maybeFromJson(j['difference']),
      );
}

class SettlementSnapshot {
  final String orderedAt;
  final String? fromAccountId;
  final String? categoryId;
  final String? note;
  final MoneyValue? originalMoney;
  final RateQuote? quote;
  final MoneyValue? estimatedPaid;
  final MoneyValue? difference;

  const SettlementSnapshot({
    required this.orderedAt,
    this.fromAccountId,
    this.categoryId,
    this.note,
    this.originalMoney,
    this.quote,
    this.estimatedPaid,
    this.difference,
  });

  factory SettlementSnapshot.fromJson(Json j) => SettlementSnapshot(
        orderedAt: (j['orderedAt'] ?? '') as String,
        fromAccountId: j['fromAccountId'] as String?,
        categoryId: j['categoryId'] as String?,
        note: j['note'] as String?,
        originalMoney: MoneyValue.maybeFromJson(j['originalMoney']),
        quote: RateQuote.maybeFromJson(j['quote']),
        estimatedPaid: MoneyValue.maybeFromJson(j['estimatedPaid']),
        difference: MoneyValue.maybeFromJson(j['difference']),
      );

  static SettlementSnapshot? maybeFromJson(dynamic raw) {
    if (raw is Map) {
      return SettlementSnapshot.fromJson(Map<String, dynamic>.from(raw));
    }
    return null;
  }
}

class RefundSummaryItem {
  final String id;
  final String businessDate;
  final String occurredAt;
  final String toAccountId;
  final MoneyValue principal;
  final MoneyValue refundFee;
  final MoneyValue received;
  final MoneyValue? originalMoney;

  const RefundSummaryItem({
    required this.id,
    required this.businessDate,
    required this.occurredAt,
    required this.toAccountId,
    required this.principal,
    required this.refundFee,
    required this.received,
    this.originalMoney,
  });

  factory RefundSummaryItem.fromJson(Json j) => RefundSummaryItem(
        id: j['id'] as String,
        businessDate: (j['businessDate'] ?? '') as String,
        occurredAt: (j['occurredAt'] ?? '') as String,
        toAccountId: (j['toAccountId'] ?? '') as String,
        principal: MoneyValue.fromJson(
          Map<String, dynamic>.from(j['principal'] as Map),
        ),
        refundFee: MoneyValue.maybeFromJson(j['refundFee']) ??
            const MoneyValue(amount: '0.00'),
        received: MoneyValue.maybeFromJson(j['received']) ??
            MoneyValue.fromJson(
              Map<String, dynamic>.from(j['principal'] as Map),
            ),
        originalMoney: MoneyValue.maybeFromJson(j['originalMoney']),
      );
}

class CategoryNode {
  final String id;
  final String name;
  final String kind; // income | expense
  final String? parentId;
  final bool archived;
  final int version;
  final int sortOrder;
  final String? icon;
  final String? color;
  final List<CategoryNode> children;

  const CategoryNode({
    required this.id,
    required this.name,
    required this.kind,
    required this.parentId,
    required this.archived,
    required this.version,
    this.sortOrder = 0,
    this.icon,
    this.color,
    this.children = const [],
  });

  factory CategoryNode.fromJson(Json j) => CategoryNode(
        id: j['id'] as String,
        name: j['name'] as String,
        kind: j['kind'] as String,
        parentId: j['parentId'] as String?,
        archived: j['archived'] == true,
        version: (j['version'] ?? 1) as int,
        sortOrder: (j['sortOrder'] ?? 0) as int,
        icon: j['icon'] as String?,
        color: j['color'] as String?,
        children: (j['children'] as List? ?? [])
            .map(
              (e) => CategoryNode.fromJson(Map<String, dynamic>.from(e as Map)),
            )
            .toList(),
      );
}

class CategoryTreeData {
  final List<CategoryNode> items;
  final List<CategoryNode> tree;

  const CategoryTreeData({required this.items, required this.tree});

  factory CategoryTreeData.fromJson(Json j) => CategoryTreeData(
        items: (j['items'] as List? ?? [])
            .map(
              (e) => CategoryNode.fromJson(Map<String, dynamic>.from(e as Map)),
            )
            .toList(),
        tree: (j['tree'] as List? ?? [])
            .map(
              (e) => CategoryNode.fromJson(Map<String, dynamic>.from(e as Map)),
            )
            .toList(),
      );
}

class AccountChange {
  final String accountId;
  final MoneyValue delta;

  const AccountChange({required this.accountId, required this.delta});

  factory AccountChange.fromJson(Json j) => AccountChange(
        accountId: j['accountId'] as String,
        delta: MoneyValue.fromJson(
          Map<String, dynamic>.from(j['delta'] as Map),
        ),
      );
}

class ViewImpact {
  final MoneyValue expenseDelta;
  final MoneyValue incomeDelta;

  const ViewImpact({required this.expenseDelta, required this.incomeDelta});

  factory ViewImpact.fromJson(Json j) => ViewImpact(
        expenseDelta: MoneyValue.fromJson(
          Map<String, dynamic>.from(j['expenseDelta'] as Map),
        ),
        incomeDelta: MoneyValue.fromJson(
          Map<String, dynamic>.from(j['incomeDelta'] as Map),
        ),
      );
}

class ReportImpact {
  final ViewImpact cash;
  final ViewImpact consumption;

  const ReportImpact({required this.cash, required this.consumption});

  factory ReportImpact.fromJson(Json j) => ReportImpact(
        cash: ViewImpact.fromJson(Map<String, dynamic>.from(j['cash'] as Map)),
        consumption: ViewImpact.fromJson(
          Map<String, dynamic>.from(j['consumption'] as Map),
        ),
      );

  ViewImpact forView(String view) => view == 'consumption' ? consumption : cash;
}

class TransactionPreview {
  final String previewId;
  final bool canCommit;
  final List<String> warnings;
  final Json draft;
  final MoneyValue principal;
  final MoneyValue feeAmount;
  final MoneyValue? paid;
  final MoneyValue? received;
  final List<AccountChange> accountChanges;
  final List<PocketChange> pocketChanges;
  final ReportImpact reportImpact;
  final List<String> linkedLedgerIds;

  const TransactionPreview({
    required this.previewId,
    required this.canCommit,
    required this.warnings,
    required this.draft,
    required this.principal,
    required this.feeAmount,
    required this.paid,
    required this.received,
    required this.accountChanges,
    this.pocketChanges = const [],
    required this.reportImpact,
    this.linkedLedgerIds = const [],
  });

  factory TransactionPreview.fromJson(Json j) => TransactionPreview(
        previewId: j['previewId'] as String,
        canCommit: j['canCommit'] == true,
        warnings:
            (j['warnings'] as List? ?? []).map((e) => e.toString()).toList(),
        draft: Map<String, dynamic>.from(j['draft'] as Map),
        principal: MoneyValue.fromJson(
          Map<String, dynamic>.from(j['principal'] as Map),
        ),
        feeAmount: MoneyValue.fromJson(
          Map<String, dynamic>.from(j['feeAmount'] as Map),
        ),
        paid: MoneyValue.maybeFromJson(j['paid']),
        received: MoneyValue.maybeFromJson(j['received']),
        accountChanges: (j['accountChanges'] as List? ?? [])
            .map(
              (e) =>
                  AccountChange.fromJson(Map<String, dynamic>.from(e as Map)),
            )
            .toList(),
        pocketChanges: (j['pocketChanges'] as List? ?? const [])
            .whereType<Map>()
            .map((e) => PocketChange.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        reportImpact: ReportImpact.fromJson(
          Map<String, dynamic>.from(j['reportImpact'] as Map),
        ),
        linkedLedgerIds: (j['linkedLedgerIds'] as List? ?? [])
            .map((e) => e.toString())
            .toList(),
      );

  MoneyValue? get originalMoney =>
      MoneyValue.maybeFromJson(draft['originalMoney']);
  MoneyValue? get fromMoney => MoneyValue.maybeFromJson(draft['fromMoney']);
  MoneyValue? get toMoney => MoneyValue.maybeFromJson(draft['toMoney']);
  MoneyValue? get feeOriginalMoney => draft['fee'] is Map
      ? MoneyValue.maybeFromJson((draft['fee'] as Map)['money'])
      : null;
  RateQuote? get fx => RateQuote.maybeFromJson(draft['fx']);
  bool get isSameWalletExchange =>
      draft['type'] == 'transfer' &&
      draft['fromAccountId'] != null &&
      draft['fromAccountId'] == draft['toAccountId'] &&
      fromMoney != null &&
      toMoney != null &&
      fromMoney!.currency != toMoney!.currency;
}

class TransactionRecord {
  final String id;
  final int version;
  final String type;
  final String displayTitle;
  final Json draft;
  final String status;
  final String syncState;
  final String businessDate;
  final String modifiedAt;
  final String? deletedAt;
  final MoneyValue principal;
  final MoneyValue feeAmount;
  final List<AccountChange> accountChanges;
  final List<PocketChange> pocketChanges;
  final List<String> affectedAccountIds;
  final List<String> linkedLedgerIds;
  final List<String> affectedLedgerIds;
  final ReportImpact reportImpact;
  final List<String> allowedActions;
  final String? undoOperationId;
  final String? matchedExpense;
  final String? matchedIncome;
  final SettlementSnapshot? settlement;
  final List<RefundSummaryItem> relatedRefunds;
  final RefundContextData? refundContext;
  final String? scheduleId;
  final String? occurrenceId;
  final String? subscriptionId;

  const TransactionRecord({
    required this.id,
    required this.version,
    required this.type,
    required this.displayTitle,
    required this.draft,
    required this.status,
    required this.syncState,
    required this.businessDate,
    required this.modifiedAt,
    required this.principal,
    required this.feeAmount,
    required this.accountChanges,
    this.pocketChanges = const [],
    required this.affectedAccountIds,
    this.linkedLedgerIds = const [],
    required this.affectedLedgerIds,
    required this.reportImpact,
    required this.allowedActions,
    this.deletedAt,
    this.undoOperationId,
    this.matchedExpense,
    this.matchedIncome,
    this.settlement,
    this.relatedRefunds = const [],
    this.refundContext,
    this.scheduleId,
    this.occurrenceId,
    this.subscriptionId,
  });

  factory TransactionRecord.fromJson(Json j) {
    final draftMap = Map<String, dynamic>.from(j['draft'] as Map);
    final note = (draftMap['note'] as String?)?.trim();
    final fallbackTitle = (note != null && note.isNotEmpty)
        ? note
        : (draftMap['title'] as String?) ?? (j['type'] as String);
    return TransactionRecord(
      id: j['id'] as String,
      version: (j['version'] ?? 1) as int,
      type: j['type'] as String,
      displayTitle: (j['displayTitle'] as String?) ?? fallbackTitle,
      draft: draftMap,
      status: (j['status'] ?? 'posted') as String,
      syncState: (j['syncState'] ?? 'local_only') as String,
      businessDate: (j['businessDate'] ?? '') as String,
      modifiedAt: (j['modifiedAt'] ?? '') as String,
      deletedAt: j['deletedAt'] as String?,
      principal: MoneyValue.fromJson(
        Map<String, dynamic>.from(j['principal'] as Map),
      ),
      feeAmount: MoneyValue.fromJson(
        Map<String, dynamic>.from(j['feeAmount'] as Map),
      ),
      accountChanges: (j['accountChanges'] as List? ?? [])
          .map(
            (e) => AccountChange.fromJson(Map<String, dynamic>.from(e as Map)),
          )
          .toList(),
      pocketChanges: (j['pocketChanges'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => PocketChange.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      affectedAccountIds: (j['affectedAccountIds'] as List? ?? [])
          .map((e) => e.toString())
          .toList(),
      linkedLedgerIds: (j['linkedLedgerIds'] as List? ?? [])
          .map((e) => e.toString())
          .toList(),
      affectedLedgerIds: (j['affectedLedgerIds'] as List? ?? [])
          .map((e) => e.toString())
          .toList(),
      reportImpact: ReportImpact.fromJson(
        Map<String, dynamic>.from(j['reportImpact'] as Map),
      ),
      allowedActions: (j['allowedActions'] as List? ?? [])
          .map((e) => e.toString())
          .toList(),
      undoOperationId: j['undoOperationId'] as String?,
      matchedExpense: j['matchedExpense'] as String?,
      matchedIncome: j['matchedIncome'] as String?,
      settlement: SettlementSnapshot.maybeFromJson(j['settlement']),
      relatedRefunds: (j['relatedRefunds'] as List? ?? [])
          .map(
            (e) =>
                RefundSummaryItem.fromJson(Map<String, dynamic>.from(e as Map)),
          )
          .toList(),
      refundContext: j['refundContext'] is Map
          ? RefundContextData.fromJson(
              Map<String, dynamic>.from(j['refundContext'] as Map),
            )
          : null,
      scheduleId: j['scheduleId'] as String?,
      occurrenceId: j['occurrenceId'] as String?,
      subscriptionId: j['subscriptionId'] as String?,
    );
  }

  String? get note => draft['note'] as String?;
  String get ledgerId =>
      (draft['ledgerId'] as String?) ??
      (affectedLedgerIds.isNotEmpty ? affectedLedgerIds.first : 'ledger_daily');
  String? get categoryId => draft['categoryId'] as String?;
  String? get fromAccountId => draft['fromAccountId'] as String?;
  String? get toAccountId => draft['toAccountId'] as String?;
  String? get paymentChannelId => draft['paymentChannelId'] as String?;
  String? get settleCurrency => draft['settleCurrency'] as String?;
  String? get toSettleCurrency => draft['toSettleCurrency'] as String?;
  String? get fromCurrency => draft['fromCurrency'] as String?;
  String? get toCurrency => draft['toCurrency'] as String?;
  String? get accountId => draft['accountId'] as String?;
  String? get originalId => draft['originalId'] as String?;
  String get occurredAt => (draft['occurredAt'] ?? '') as String;
  MoneyValue? get originalMoney =>
      MoneyValue.maybeFromJson(draft['originalMoney']);
  MoneyValue? get fromMoney => MoneyValue.maybeFromJson(draft['fromMoney']);
  MoneyValue? get toMoney => MoneyValue.maybeFromJson(draft['toMoney']);
  MoneyValue? get feeOriginalMoney => draft['fee'] is Map
      ? MoneyValue.maybeFromJson((draft['fee'] as Map)['money'])
      : null;
  String get feeMode => draft['fee'] is Map
      ? ((draft['fee'] as Map)['mode'] ?? 'none').toString()
      : 'none';
  String? get feeCategoryId =>
      draft['fee'] is Map ? (draft['fee'] as Map)['categoryId'] as String? : null;
  RateQuote? get fx => RateQuote.maybeFromJson(draft['fx']);
  bool get isSameWalletExchange =>
      type == 'transfer' &&
      fromAccountId != null &&
      fromAccountId == toAccountId &&
      fromMoney != null &&
      toMoney != null &&
      fromMoney!.currency != toMoney!.currency;
  bool get isFxTransfer =>
      type == 'transfer' &&
      fromMoney != null &&
      toMoney != null &&
      (fromMoney!.currency != 'CNY' || toMoney!.currency != 'CNY');
  bool get isForeignDirectSettle =>
      originalMoney != null &&
      originalMoney!.currency != 'CNY' &&
      pocketChanges.any((p) => p.currency == originalMoney!.currency);

  bool can(String action) => allowedActions.contains(action);
  bool get isDeleted => status == 'deleted';
  bool get isSettledFromPending => settlement != null;
}

class RefundContextData {
  final String originalId;
  final String defaultAccountId;
  final MoneyValue refundedPrincipal;
  final MoneyValue refundedFee;
  final MoneyValue remainingPrincipal;
  final MoneyValue remainingFee;
  final String? originalCurrency;
  final int originalDigits;
  final String settleCurrency;
  final String toSettleCurrency;
  final MoneyValue? refundedOriginalPrincipal;
  final MoneyValue? remainingOriginalPrincipal;

  const RefundContextData({
    required this.originalId,
    required this.defaultAccountId,
    required this.refundedPrincipal,
    required this.refundedFee,
    required this.remainingPrincipal,
    required this.remainingFee,
    this.originalCurrency,
    this.originalDigits = 2,
    this.settleCurrency = 'CNY',
    this.toSettleCurrency = 'CNY',
    this.refundedOriginalPrincipal,
    this.remainingOriginalPrincipal,
  });

  bool get isForeignPocket =>
      originalCurrency != null &&
      originalCurrency != 'CNY' &&
      (settleCurrency == originalCurrency ||
          toSettleCurrency == originalCurrency);

  factory RefundContextData.fromJson(Json j) => RefundContextData(
        originalId: j['originalId'] as String,
        defaultAccountId: (j['defaultAccountId'] ?? '') as String,
        refundedPrincipal: MoneyValue.fromJson(
          Map<String, dynamic>.from(j['refundedPrincipal'] as Map),
        ),
        refundedFee: MoneyValue.fromJson(
          Map<String, dynamic>.from(j['refundedFee'] as Map),
        ),
        remainingPrincipal: MoneyValue.fromJson(
          Map<String, dynamic>.from(j['remainingPrincipal'] as Map),
        ),
        remainingFee: MoneyValue.fromJson(
          Map<String, dynamic>.from(j['remainingFee'] as Map),
        ),
        originalCurrency: j['originalCurrency'] as String?,
        originalDigits: (j['originalDigits'] as num? ?? 2).toInt(),
        settleCurrency: (j['settleCurrency'] ?? 'CNY') as String,
        toSettleCurrency: (j['toSettleCurrency'] ?? 'CNY') as String,
        refundedOriginalPrincipal:
            MoneyValue.maybeFromJson(j['refundedOriginalPrincipal']),
        remainingOriginalPrincipal:
            MoneyValue.maybeFromJson(j['remainingOriginalPrincipal']),
      );
}

class CurrencySummaryItem {
  final String currency;
  final int digits;
  final String expense;
  final String income;
  final String net;

  const CurrencySummaryItem({
    required this.currency,
    required this.digits,
    required this.expense,
    required this.income,
    required this.net,
  });

  bool get hasExpense =>
      !MoneyValue(amount: expense, currency: currency).isZero;
  bool get hasIncome =>
      !MoneyValue(amount: income, currency: currency).isZero;

  factory CurrencySummaryItem.fromJson(Json j) => CurrencySummaryItem(
        currency: (j['currency'] ?? 'CNY') as String,
        digits: (j['digits'] as num? ?? 2).toInt(),
        expense: (j['expense'] ?? '0.00').toString(),
        income: (j['income'] ?? '0.00').toString(),
        net: (j['net'] ?? '0.00').toString(),
      );
}

class SummaryMetrics {
  final String currency;
  final String expense;
  final String income;
  final String net;
  final int transactionCount;
  final int recordedDays;
  final String? view;
  final String? startDate;
  final String? endDateExclusive;
  final String? asOfDate;
  final int? elapsedDays;
  final String? dailyAvgExpense;
  final String? dailyAvgIncome;
  final int unconvertedCount;
  final List<CurrencySummaryItem> byCurrency;

  const SummaryMetrics({
    required this.currency,
    required this.expense,
    required this.income,
    required this.net,
    required this.transactionCount,
    required this.recordedDays,
    this.view,
    this.startDate,
    this.endDateExclusive,
    this.asOfDate,
    this.elapsedDays,
    this.dailyAvgExpense,
    this.dailyAvgIncome,
    this.unconvertedCount = 0,
    this.byCurrency = const [],
  });

  bool get hasForeignCurrency => byCurrency.any((c) => c.currency != 'CNY');

  factory SummaryMetrics.fromJson(Json j) => SummaryMetrics(
        currency: (j['currency'] ?? 'CNY') as String,
        expense: (j['expense'] ?? '0.00').toString(),
        income: (j['income'] ?? '0.00').toString(),
        net: (j['net'] ?? '0.00').toString(),
        transactionCount: (j['transactionCount'] ?? 0) as int,
        recordedDays: (j['recordedDays'] ?? 0) as int,
        view: j['view'] as String?,
        startDate: j['startDate'] as String?,
        endDateExclusive: j['endDateExclusive'] as String?,
        asOfDate: j['asOfDate'] as String?,
        elapsedDays: j['elapsedDays'] as int?,
        dailyAvgExpense: j['dailyAvgExpense']?.toString(),
        dailyAvgIncome: j['dailyAvgIncome']?.toString(),
        unconvertedCount: (j['unconvertedCount'] ?? 0) as int,
        byCurrency: (j['byCurrency'] as List? ?? const [])
            .whereType<Map>()
            .map(
              (e) => CurrencySummaryItem.fromJson(
                Map<String, dynamic>.from(e),
              ),
            )
            .toList(),
      );
}

class TrendPoint {
  final String date;
  final String currency;
  final String expense;
  final String income;
  final String net;
  final int transactionCount;
  final int recordedDays;

  const TrendPoint({
    required this.date,
    required this.currency,
    required this.expense,
    required this.income,
    required this.net,
    required this.transactionCount,
    required this.recordedDays,
  });

  factory TrendPoint.fromJson(Json j) => TrendPoint(
        date: j['date'] as String,
        currency: (j['currency'] ?? 'CNY') as String,
        expense: (j['expense'] ?? '0.00').toString(),
        income: (j['income'] ?? '0.00').toString(),
        net: (j['net'] ?? '0.00').toString(),
        transactionCount: (j['transactionCount'] ?? 0) as int,
        recordedDays: (j['recordedDays'] ?? 0) as int,
      );

  double get expenseDouble => double.tryParse(expense) ?? 0.0;
  double get incomeDouble => double.tryParse(income) ?? 0.0;
}

class TrendReportData {
  final SummaryMetrics summary;
  final String granularity; // hour | day | month
  final List<TrendPoint> points;

  const TrendReportData({
    required this.summary,
    required this.granularity,
    required this.points,
  });

  factory TrendReportData.fromJson(Json j) => TrendReportData(
        summary: SummaryMetrics.fromJson(j),
        granularity: (j['granularity'] ?? 'day') as String,
        points: (j['points'] as List? ?? [])
            .map(
              (e) => TrendPoint.fromJson(Map<String, dynamic>.from(e as Map)),
            )
            .toList(),
      );
}

class CategoryStatItem {
  final String categoryId;
  final String name;
  final String kind;
  final String? icon;
  final String? color;
  final bool archived;
  final String amount;
  final int? shareBps;
  final int transactionCount;

  const CategoryStatItem({
    required this.categoryId,
    required this.name,
    required this.kind,
    required this.amount,
    required this.shareBps,
    required this.transactionCount,
    this.icon,
    this.color,
    this.archived = false,
  });

  factory CategoryStatItem.fromJson(Json j) => CategoryStatItem(
        categoryId: j['categoryId'] as String,
        name: j['name'] as String,
        kind: j['kind'] as String,
        icon: j['icon'] as String?,
        color: j['color'] as String?,
        archived: j['archived'] == true,
        amount: (j['amount'] ?? '0.00').toString(),
        shareBps: j['shareBps'] as int?,
        transactionCount: (j['transactionCount'] ?? 0) as int,
      );

  bool get isNegative => amount.startsWith('-');
  double get chartValue => double.tryParse(amount) ?? 0.0;
}

class CategoryReportData {
  final SummaryMetrics summary;
  final List<CategoryStatItem> items;

  const CategoryReportData({required this.summary, required this.items});

  factory CategoryReportData.fromJson(Json j) => CategoryReportData(
        summary: SummaryMetrics.fromJson(j),
        items: (j['items'] as List? ?? [])
            .map(
              (e) =>
                  CategoryStatItem.fromJson(Map<String, dynamic>.from(e as Map)),
            )
            .toList(),
      );
}

class CompareCategoryItem {
  final String categoryId;
  final String name;
  final String kind;
  final String? icon;
  final String? color;
  final bool archived;
  final String currentAmount;
  final String previousAmount;
  final String deltaAmount;
  final int? changeBps;
  final int transactionCount;

  const CompareCategoryItem({
    required this.categoryId,
    required this.name,
    required this.kind,
    required this.currentAmount,
    required this.previousAmount,
    required this.deltaAmount,
    required this.changeBps,
    required this.transactionCount,
    this.icon,
    this.color,
    this.archived = false,
  });

  factory CompareCategoryItem.fromJson(Json j) => CompareCategoryItem(
        categoryId: j['categoryId'] as String,
        name: j['name'] as String,
        kind: j['kind'] as String,
        icon: j['icon'] as String?,
        color: j['color'] as String?,
        archived: j['archived'] == true,
        currentAmount: (j['amount'] ?? j['currentAmount'] ?? '0.00').toString(),
        previousAmount: (j['previousAmount'] ?? '0.00').toString(),
        deltaAmount: (j['deltaAmount'] ?? '0.00').toString(),
        changeBps: j['changeBps'] as int?,
        transactionCount: (j['transactionCount'] ?? 0) as int,
      );
}

class CompareReportData {
  final SummaryMetrics current;
  final SummaryMetrics previous;
  final String expenseDelta;
  final int? expenseChangeBps;
  final String incomeDelta;
  final int? incomeChangeBps;
  final String netDelta;
  final List<CompareCategoryItem> categories;

  const CompareReportData({
    required this.current,
    required this.previous,
    required this.expenseDelta,
    required this.expenseChangeBps,
    required this.incomeDelta,
    required this.incomeChangeBps,
    required this.netDelta,
    required this.categories,
  });

  factory CompareReportData.fromJson(Json j) {
    return CompareReportData(
      current:
          SummaryMetrics.fromJson(Map<String, dynamic>.from(j['current'] as Map)),
      previous: SummaryMetrics.fromJson(
        Map<String, dynamic>.from(j['previous'] as Map),
      ),
      expenseDelta: (j['expenseDelta'] ?? '0.00').toString(),
      expenseChangeBps: j['expenseChangeBps'] as int?,
      incomeDelta: (j['incomeDelta'] ?? '0.00').toString(),
      incomeChangeBps: j['incomeChangeBps'] as int?,
      netDelta: (j['netDelta'] ?? '0.00').toString(),
      categories: (j['categories'] as List? ?? [])
          .map(
            (e) => CompareCategoryItem.fromJson(
              Map<String, dynamic>.from(e as Map),
            ),
          )
          .toList(),
    );
  }
}

class TransactionPageData {
  final List<TransactionRecord> items;
  final int totalCount;
  final String? nextCursor;
  final SummaryMetrics? summary;

  const TransactionPageData({
    required this.items,
    required this.totalCount,
    required this.nextCursor,
    this.summary,
  });

  factory TransactionPageData.fromJson(Json j) => TransactionPageData(
        items: (j['items'] as List? ?? [])
            .map(
              (e) => TransactionRecord.fromJson(
                Map<String, dynamic>.from(e as Map),
              ),
            )
            .toList(),
        totalCount: (j['totalCount'] ?? 0) as int,
        nextCursor: j['nextCursor'] as String?,
        summary: j['summary'] is Map
            ? SummaryMetrics.fromJson(
                Map<String, dynamic>.from(j['summary'] as Map),
              )
            : null,
      );
}

class DashboardData {
  final SummaryMetrics day;
  final SummaryMetrics week;
  final SummaryMetrics month;
  final SummaryMetrics year;
  final SummaryMetrics allTime;
  final WalletListData wallets;
  final PendingSummary pending;
  final List<TransactionRecord> recent;
  final List<OccurrenceItem> upcoming;

  const DashboardData({
    required this.day,
    required this.week,
    required this.month,
    required this.year,
    required this.allTime,
    required this.wallets,
    required this.pending,
    required this.recent,
    required this.upcoming,
  });

  factory DashboardData.fromJson(Json j) => DashboardData(
        day: SummaryMetrics.fromJson(Map<String, dynamic>.from(j['day'] as Map)),
        week:
            SummaryMetrics.fromJson(Map<String, dynamic>.from(j['week'] as Map)),
        month: SummaryMetrics.fromJson(
          Map<String, dynamic>.from(j['month'] as Map),
        ),
        year:
            SummaryMetrics.fromJson(Map<String, dynamic>.from(j['year'] as Map)),
        allTime: SummaryMetrics.fromJson(
          Map<String, dynamic>.from(j['allTime'] as Map),
        ),
        wallets: WalletListData.fromJson(
          Map<String, dynamic>.from(j['wallets'] as Map),
        ),
        pending: j['pending'] is Map
            ? PendingSummary.fromJson(
                Map<String, dynamic>.from(j['pending'] as Map),
              )
            : PendingSummary.empty,
        recent: (j['recent'] as List? ?? [])
            .map(
              (e) => TransactionRecord.fromJson(
                Map<String, dynamic>.from(e as Map),
              ),
            )
            .toList(),
        upcoming: (j['upcoming'] as List? ?? const [])
            .whereType<Map>()
            .map((e) => OccurrenceItem.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
}

class TemplateItem {
  final String id;
  final String name;
  final Json draft;
  final int version;
  final bool archived;

  const TemplateItem({
    required this.id,
    required this.name,
    required this.draft,
    required this.version,
    required this.archived,
  });

  factory TemplateItem.fromJson(Json j) => TemplateItem(
        id: j['id'] as String,
        name: j['name'] as String,
        draft: Map<String, dynamic>.from(j['draft'] as Map),
        version: (j['version'] ?? 1) as int,
        archived: j['archived'] == true,
      );
}

// ==================== PHASE 3 MODELS (DB v5) ====================

class ScheduleRule {
  final String frequency; // daily|weekdays|weekly|interval_days|interval_weeks|monthly|yearly
  final int interval;
  final List<int> weekdays; // 1=Mon .. 7=Sun
  final Object? dayOfMonth; // int (1..31) or 'last_day'
  final int? month; // 1..12
  final String shortMonth; // skip | last_day
  final String? endDate;
  final int? count;
  final String time;
  final String offset;
  final String rateStrategy; // cached | fixed

  const ScheduleRule({
    required this.frequency,
    this.interval = 1,
    this.weekdays = const [],
    this.dayOfMonth,
    this.month,
    this.shortMonth = 'last_day',
    this.endDate,
    this.count,
    this.time = '09:00',
    this.offset = '+08:00',
    this.rateStrategy = 'cached',
  });

  factory ScheduleRule.fromJson(Json j) => ScheduleRule(
        frequency: (j['frequency'] ?? 'monthly') as String,
        interval: (j['interval'] ?? 1) as int,
        weekdays: (j['weekdays'] as List? ?? [])
            .map((e) => (e as num).toInt())
            .toList(),
        dayOfMonth: j['dayOfMonth'],
        month: (j['month'] as num?)?.toInt(),
        shortMonth: (j['shortMonth'] ?? 'last_day') as String,
        endDate: j['endDate'] as String?,
        count: (j['count'] as num?)?.toInt(),
        time: (j['time'] ?? '09:00') as String,
        offset: (j['offset'] ?? '+08:00') as String,
        rateStrategy: (j['rateStrategy'] ?? 'cached') as String,
      );

  Json toJson() => {
        'frequency': frequency,
        'interval': interval,
        if (weekdays.isNotEmpty) 'weekdays': weekdays,
        if (dayOfMonth != null) 'dayOfMonth': dayOfMonth,
        if (month != null) 'month': month,
        'shortMonth': shortMonth,
        if (endDate != null && endDate!.isNotEmpty) 'endDate': endDate,
        if (count != null) 'count': count,
        'time': time,
        'offset': offset,
        'rateStrategy': rateStrategy,
      };
}

class ScheduleItem {
  final String id;
  final int version;
  final String name;
  final String startDate;
  final String effectiveFrom;
  final String ledgerId;
  final String mode; // auto_post | pending_confirmation | remind_only
  final String status; // active | paused | ended | archived
  final Json draft;
  final ScheduleRule rule;
  final String? pausedAt;
  final String? subscriptionId;

  const ScheduleItem({
    required this.id,
    required this.version,
    required this.name,
    required this.startDate,
    required this.effectiveFrom,
    required this.ledgerId,
    required this.mode,
    required this.status,
    required this.draft,
    required this.rule,
    this.pausedAt,
    this.subscriptionId,
  });

  factory ScheduleItem.fromJson(Json j) => ScheduleItem(
        id: j['id'] as String,
        version: (j['version'] ?? 1) as int,
        name: (j['name'] ?? '') as String,
        startDate: (j['startDate'] ?? '') as String,
        effectiveFrom: (j['effectiveFrom'] ?? j['startDate'] ?? '') as String,
        ledgerId: (j['ledgerId'] ?? 'ledger_daily') as String,
        mode: (j['mode'] ?? 'pending_confirmation') as String,
        status: (j['status'] ?? 'active') as String,
        draft: j['draft'] is Map
            ? Map<String, dynamic>.from(j['draft'] as Map)
            : const {},
        rule: j['rule'] is Map
            ? ScheduleRule.fromJson(Map<String, dynamic>.from(j['rule'] as Map))
            : const ScheduleRule(frequency: 'monthly'),
        pausedAt: j['pausedAt'] as String?,
        subscriptionId: j['subscriptionId'] as String?,
      );

  bool get isSubscriptionManaged => subscriptionId != null;
  String get draftType => (draft['type'] ?? 'expense') as String;
  MoneyValue? get displayMoney =>
      MoneyValue.maybeFromJson(draft['originalMoney']) ??
      MoneyValue.maybeFromJson(draft['paid']) ??
      MoneyValue.maybeFromJson(draft['received']) ??
      MoneyValue.maybeFromJson(draft['principal']);
}

class OccurrenceItem {
  final String occurrenceId;
  final String scheduleId;
  final String name;
  final int version;
  final String scheduledDate;
  final String time;
  final String offset;
  final String mode;
  final Json draft;
  final bool virtual;
  final String status; // upcoming|due|pending|reminder|posted|matched|skipped
  final bool isOverdue;
  final String? subscriptionId;
  final String? transactionId;
  final String? reason;
  final String? undoOperationId;

  const OccurrenceItem({
    required this.occurrenceId,
    required this.scheduleId,
    required this.name,
    required this.version,
    required this.scheduledDate,
    required this.time,
    required this.offset,
    required this.mode,
    required this.draft,
    required this.virtual,
    required this.status,
    required this.isOverdue,
    this.subscriptionId,
    this.transactionId,
    this.reason,
    this.undoOperationId,
  });

  factory OccurrenceItem.fromJson(Json j) => OccurrenceItem(
        occurrenceId: (j['occurrenceId'] ?? '') as String,
        scheduleId: (j['scheduleId'] ?? '') as String,
        name: (j['name'] ?? '') as String,
        version: (j['version'] ?? 1) as int,
        scheduledDate: (j['scheduledDate'] ?? '') as String,
        time: (j['time'] ?? '09:00') as String,
        offset: (j['offset'] ?? '+08:00') as String,
        mode: (j['mode'] ?? 'pending_confirmation') as String,
        draft: j['draft'] is Map
            ? Map<String, dynamic>.from(j['draft'] as Map)
            : const {},
        virtual: j['virtual'] == true,
        status: (j['status'] ?? 'upcoming') as String,
        isOverdue: j['isOverdue'] == true,
        subscriptionId: j['subscriptionId'] as String?,
        transactionId: j['transactionId'] as String?,
        reason: j['reason'] as String?,
        undoOperationId: j['undoOperationId'] as String?,
      );

  bool get isOpen =>
      status == 'upcoming' ||
      status == 'due' ||
      status == 'pending' ||
      status == 'reminder';
  bool get isDone => status == 'posted' || status == 'matched';
  String get draftType => (draft['type'] ?? 'expense') as String;
  MoneyValue? get displayMoney =>
      MoneyValue.maybeFromJson(draft['originalMoney']) ??
      MoneyValue.maybeFromJson(draft['paid']) ??
      MoneyValue.maybeFromJson(draft['received']) ??
      MoneyValue.maybeFromJson(draft['principal']);
}

class SyncDueResult {
  final int postedCount;
  final List<OccurrenceItem> posted;
  final List<OccurrenceItem> pending;
  final List<OccurrenceItem> overdue;

  const SyncDueResult({
    required this.postedCount,
    required this.posted,
    required this.pending,
    required this.overdue,
  });

  factory SyncDueResult.fromJson(Json j) => SyncDueResult(
        postedCount: (j['postedCount'] ?? 0) as int,
        posted: (j['posted'] as List? ?? [])
            .whereType<Map>()
            .map((e) => OccurrenceItem.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        pending: (j['pending'] as List? ?? [])
            .whereType<Map>()
            .map((e) => OccurrenceItem.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        overdue: (j['overdue'] as List? ?? [])
            .whereType<Map>()
            .map((e) => OccurrenceItem.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
}

class SubscriptionItem {
  final String id;
  final int version;
  final String scheduleId;
  final String name;
  final MoneyValue price;
  final String fromAccountId;
  final String categoryId;
  final String ledgerId;
  final String startDate;
  final String? trialEndDate;
  final String? nextChargeDate;
  final int reminderDays;
  final String status; // active | trial | paused | cancelled | expired
  final String mode;
  final ScheduleRule rule;
  final String? merchant;
  final String? note;
  final String? rate;
  final String? remindOn;
  final String? undoOperationId;
  final String? endDate;
  final String? url;
  final List<String> tags;
  final bool lifetime;

  const SubscriptionItem({
    required this.id,
    required this.version,
    required this.scheduleId,
    required this.name,
    required this.price,
    required this.fromAccountId,
    required this.categoryId,
    required this.ledgerId,
    required this.startDate,
    this.trialEndDate,
    this.nextChargeDate,
    required this.reminderDays,
    required this.status,
    required this.mode,
    required this.rule,
    this.merchant,
    this.note,
    this.rate,
    this.remindOn,
    this.undoOperationId,
    this.endDate,
    this.url,
    this.tags = const [],
    this.lifetime = false,
  });

  factory SubscriptionItem.fromJson(Json j) => SubscriptionItem(
        id: j['id'] as String,
        version: (j['version'] ?? 1) as int,
        scheduleId: (j['scheduleId'] ?? '') as String,
        name: (j['name'] ?? '') as String,
        price: MoneyValue.maybeFromJson(j['price']) ??
            const MoneyValue(amount: '0.00'),
        fromAccountId: (j['fromAccountId'] ?? '') as String,
        categoryId: (j['categoryId'] ?? '') as String,
        ledgerId: (j['ledgerId'] ?? 'ledger_daily') as String,
        startDate: (j['startDate'] ?? '') as String,
        trialEndDate: j['trialEndDate'] as String?,
        nextChargeDate: j['nextChargeDate'] as String?,
        reminderDays: (j['reminderDays'] ?? 3) as int,
        status: (j['status'] ?? 'active') as String,
        mode: (j['mode'] ?? 'pending_confirmation') as String,
        rule: j['rule'] is Map
            ? ScheduleRule.fromJson(Map<String, dynamic>.from(j['rule'] as Map))
            : const ScheduleRule(frequency: 'monthly'),
        merchant: j['merchant'] as String?,
        note: j['note'] as String?,
        rate: j['rate']?.toString(),
        remindOn: j['remindOn'] as String?,
        undoOperationId: j['undoOperationId'] as String?,
        endDate: j['endDate'] as String?,
        url: j['url'] as String?,
        tags: (j['tags'] as List? ?? const [])
            .map((e) => e.toString())
            .toList(),
        lifetime: j['lifetime'] == true || j['billingCycle'] == 'lifetime',
      );

  bool get isForeign => price.currency != 'CNY';
  bool get isActiveOrTrial => status == 'active' || status == 'trial';
  bool get isFree {
    final t = price.amount.trim();
    return RegExp(r'^0+(?:\.0+)?$').hasMatch(t);
  }
}

class SubscriptionEstimate {
  final String subscriptionId;
  final MoneyValue price;
  final int monthlyCount;
  final int annualCount;
  final RateQuote? quote;
  final MoneyValue? unitCny;

  const SubscriptionEstimate({
    required this.subscriptionId,
    required this.price,
    required this.monthlyCount,
    required this.annualCount,
    this.quote,
    this.unitCny,
  });

  factory SubscriptionEstimate.fromJson(Json j) => SubscriptionEstimate(
        subscriptionId: (j['subscriptionId'] ?? '') as String,
        price: MoneyValue.maybeFromJson(j['price']) ??
            const MoneyValue(amount: '0.00'),
        monthlyCount: (j['monthlyCount'] ?? 0) as int,
        annualCount: (j['annualCount'] ?? 0) as int,
        quote: RateQuote.maybeFromJson(j['quote']),
        unitCny: MoneyValue.maybeFromJson(j['unitCny']),
      );
}

class SubscriptionSummary {
  final int activeCount;
  final MoneyValue monthlyExpected;
  final MoneyValue annualExpected;
  final MoneyValue historicalPaid;
  final int unconvertedCount;
  final int monthlyUnconvertedCount;
  final List<SubscriptionEstimate> estimates;

  const SubscriptionSummary({
    required this.activeCount,
    required this.monthlyExpected,
    required this.annualExpected,
    required this.historicalPaid,
    required this.unconvertedCount,
    required this.monthlyUnconvertedCount,
    this.estimates = const [],
  });

  static const empty = SubscriptionSummary(
    activeCount: 0,
    monthlyExpected: MoneyValue(amount: '0.00'),
    annualExpected: MoneyValue(amount: '0.00'),
    historicalPaid: MoneyValue(amount: '0.00'),
    unconvertedCount: 0,
    monthlyUnconvertedCount: 0,
  );

  factory SubscriptionSummary.fromJson(Json j) => SubscriptionSummary(
        activeCount: (j['activeCount'] ?? 0) as int,
        monthlyExpected: MoneyValue.maybeFromJson(j['monthlyExpected']) ??
            const MoneyValue(amount: '0.00'),
        annualExpected: MoneyValue.maybeFromJson(j['annualExpected']) ??
            const MoneyValue(amount: '0.00'),
        historicalPaid: MoneyValue.maybeFromJson(j['historicalPaid']) ??
            const MoneyValue(amount: '0.00'),
        unconvertedCount: (j['unconvertedCount'] ?? 0) as int,
        monthlyUnconvertedCount: (j['monthlyUnconvertedCount'] ?? 0) as int,
        estimates: (j['estimates'] as List? ?? [])
            .whereType<Map>()
            .map(
              (e) => SubscriptionEstimate.fromJson(Map<String, dynamic>.from(e)),
            )
            .toList(),
      );

  SubscriptionEstimate? estimateFor(String subId) {
    for (final e in estimates) {
      if (e.subscriptionId == subId) return e;
    }
    return null;
  }
}

class SubscriptionDetailData {
  final SubscriptionItem subscription;
  final ScheduleItem? schedule;
  final List<TransactionRecord> history;
  final List<OccurrenceItem> upcoming;
  final MoneyValue paidTotal;
  final MoneyValue monthlyAverage;
  final MoneyValue yearlyAverage;

  const SubscriptionDetailData({
    required this.subscription,
    this.schedule,
    required this.history,
    required this.upcoming,
    this.paidTotal = const MoneyValue(amount: '0.00'),
    this.monthlyAverage = const MoneyValue(amount: '0.00'),
    this.yearlyAverage = const MoneyValue(amount: '0.00'),
  });

  factory SubscriptionDetailData.fromJson(Json j) => SubscriptionDetailData(
        subscription: SubscriptionItem.fromJson(j),
        schedule: j['schedule'] is Map
            ? ScheduleItem.fromJson(
                Map<String, dynamic>.from(j['schedule'] as Map),
              )
            : null,
        history: (j['history'] as List? ?? [])
            .whereType<Map>()
            .map(
              (e) => TransactionRecord.fromJson(Map<String, dynamic>.from(e)),
            )
            .toList(),
        upcoming: (j['upcoming'] as List? ?? [])
            .whereType<Map>()
            .map((e) => OccurrenceItem.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        paidTotal: MoneyValue.maybeFromJson(j['paidTotal']) ??
            const MoneyValue(amount: '0.00'),
        monthlyAverage: MoneyValue.maybeFromJson(j['monthlyAverage']) ??
            const MoneyValue(amount: '0.00'),
        yearlyAverage: MoneyValue.maybeFromJson(j['yearlyAverage']) ??
            const MoneyValue(amount: '0.00'),
      );
}

class ImportErrorItem {
  final String code;
  final String? table;
  final int? row;
  final String? key;
  final String? field;
  final String? message;

  const ImportErrorItem({
    required this.code,
    this.table,
    this.row,
    this.key,
    this.field,
    this.message,
  });

  factory ImportErrorItem.fromJson(Json j) => ImportErrorItem(
        code: (j['code'] ?? 'ERROR') as String,
        table: j['table'] as String?,
        row: (j['row'] as num?)?.toInt(),
        key: j['key']?.toString(),
        field: j['field'] as String?,
        message: j['message'] as String?,
      );
}

class ImportPreviewData {
  final bool canCommit;
  final int added;
  final int skipped;
  final List<ImportErrorItem> errors;
  final String? previewId;

  const ImportPreviewData({
    required this.canCommit,
    required this.added,
    required this.skipped,
    required this.errors,
    this.previewId,
  });

  factory ImportPreviewData.fromJson(Json j) => ImportPreviewData(
        canCommit: j['canCommit'] == true,
        added: (j['added'] ?? 0) as int,
        skipped: (j['skipped'] ?? 0) as int,
        errors: (j['errors'] as List? ?? [])
            .whereType<Map>()
            .map((e) => ImportErrorItem.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        previewId: j['previewId'] as String?,
      );
}

class BackupManifest {
  final String format;
  final int version;
  final int dbVersion;
  final String? appVersion;
  final String exportedAt;
  final bool encrypted;
  final String? sha256;
  final Map<String, int> counts;
  final Map<String, String> balances;

  const BackupManifest({
    required this.format,
    required this.version,
    required this.dbVersion,
    this.appVersion,
    required this.exportedAt,
    required this.encrypted,
    this.sha256,
    required this.counts,
    required this.balances,
  });

  factory BackupManifest.fromJson(Json j) {
    final rawCounts = j['counts'] is Map ? (j['counts'] as Map) : const {};
    final rawBalances =
        j['balances'] is Map ? (j['balances'] as Map) : const {};
    return BackupManifest(
      format: (j['format'] ?? '') as String,
      version: (j['version'] ?? 1) as int,
      dbVersion: (j['dbVersion'] ?? 5) as int,
      appVersion: j['appVersion'] as String?,
      exportedAt: (j['exportedAt'] ?? '') as String,
      encrypted: j['encrypted'] == true,
      sha256: j['sha256'] is String ? j['sha256'] as String : null,
      counts: {
        for (final e in rawCounts.entries)
          e.key.toString(): (e.value as num).toInt(),
      },
      balances: {
        for (final e in rawBalances.entries)
          e.key.toString(): e.value.toString(),
      },
    );
  }
}

class BackupSideSnapshot {
  final Map<String, int> counts;
  final Map<String, String> balances;

  const BackupSideSnapshot({required this.counts, required this.balances});

  int countOf(String key) => counts[key] ?? 0;

  factory BackupSideSnapshot.fromJson(Json j) {
    final rawCounts = j['counts'] is Map ? (j['counts'] as Map) : const {};
    final rawBalances =
        j['balances'] is Map ? (j['balances'] as Map) : const {};
    return BackupSideSnapshot(
      counts: {
        for (final e in rawCounts.entries)
          e.key.toString(): (e.value as num).toInt(),
      },
      balances: {
        for (final e in rawBalances.entries)
          e.key.toString(): e.value.toString(),
      },
    );
  }
}

class BackupInspectionData {
  final String previewId;
  final BackupManifest manifest;
  final String sha256;
  final BackupSideSnapshot current;
  final BackupSideSnapshot backup;

  const BackupInspectionData({
    required this.previewId,
    required this.manifest,
    required this.sha256,
    required this.current,
    required this.backup,
  });

  factory BackupInspectionData.fromJson(Json j) => BackupInspectionData(
        previewId: (j['previewId'] ?? '') as String,
        manifest: BackupManifest.fromJson(
          Map<String, dynamic>.from(j['manifest'] as Map),
        ),
        sha256: (j['sha256'] ?? '') as String,
        current: BackupSideSnapshot.fromJson(
          Map<String, dynamic>.from(j['current'] as Map),
        ),
        backup: BackupSideSnapshot.fromJson(
          Map<String, dynamic>.from(j['backup'] as Map),
        ),
      );
}

class LocalBackupFile {
  final String path;
  final int size;
  final String modifiedAt;

  const LocalBackupFile({
    required this.path,
    required this.size,
    required this.modifiedAt,
  });

  factory LocalBackupFile.fromJson(Json j) => LocalBackupFile(
        path: (j['path'] ?? '') as String,
        size: (j['size'] as num? ?? 0).toInt(),
        modifiedAt: (j['modifiedAt'] ?? '') as String,
      );
}

class WebDavConfigData {
  final String? url;
  final String? directory;
  final String? username;
  final int retention;
  final bool encrypted;
  final int version;
  final bool hasPassword;
  final bool persistentPassword;

  const WebDavConfigData({
    this.url,
    this.directory,
    this.username,
    this.retention = 5,
    this.encrypted = true,
    this.version = 0,
    this.hasPassword = false,
    this.persistentPassword = false,
  });

  factory WebDavConfigData.fromJson(Json j) => WebDavConfigData(
        url: j['url'] as String?,
        directory: j['directory'] as String?,
        username: j['username'] as String?,
        retention: (j['retention'] as num? ?? 5).toInt(),
        encrypted: j['encrypted'] != false,
        version: (j['version'] as num? ?? 0).toInt(),
        hasPassword: j['hasPassword'] == true,
        persistentPassword: j['persistentPassword'] == true,
      );

  bool get isConfigured =>
      version > 0 && url != null && url!.isNotEmpty && username != null;
}

class WebDavBackupFile {
  final String name;
  final bool owned;
  final int? size;
  final String? modifiedAt;

  const WebDavBackupFile({
    required this.name,
    required this.owned,
    this.size,
    this.modifiedAt,
  });

  factory WebDavBackupFile.fromJson(Json j) => WebDavBackupFile(
        name: (j['name'] ?? '') as String,
        owned: j['owned'] == true,
        size: (j['size'] as num?)?.toInt(),
        modifiedAt: j['modifiedAt'] as String?,
      );
}

// ==================== PHASE 3.1: CROSS-LEDGER LINKS & BATCH OPS ====================

class LinkAllResult {
  final String sourceLedgerId;
  final String targetLedgerId;
  final bool linked;
  final int affectedCount;
  final List<String> affectedIds;
  final String? undoOperationId;

  const LinkAllResult({
    required this.sourceLedgerId,
    required this.targetLedgerId,
    required this.linked,
    required this.affectedCount,
    required this.affectedIds,
    this.undoOperationId,
  });

  factory LinkAllResult.fromJson(Json j) => LinkAllResult(
        sourceLedgerId: (j['sourceLedgerId'] ?? '') as String,
        targetLedgerId: (j['targetLedgerId'] ?? '') as String,
        linked: j['linked'] == true,
        affectedCount: (j['affectedCount'] as num? ?? 0).toInt(),
        affectedIds: (j['affectedIds'] as List? ?? [])
            .map((e) => e.toString())
            .toList(),
        undoOperationId: j['undoOperationId'] as String?,
      );
}

class BatchSkippedItem {
  final String id;
  final String displayTitle;
  final String code;
  final String message;

  const BatchSkippedItem({
    required this.id,
    required this.displayTitle,
    required this.code,
    required this.message,
  });

  factory BatchSkippedItem.fromJson(Json j) => BatchSkippedItem(
        id: (j['id'] ?? '') as String,
        displayTitle: (j['displayTitle'] ?? '') as String,
        code: (j['code'] ?? '') as String,
        message: (j['message'] ?? '') as String,
      );
}

class BatchWalletDelta {
  final String accountId;
  final String walletId;
  final String walletName;
  final MoneyValue delta;
  final MoneyValue beforeBalance;
  final MoneyValue afterBalance;

  const BatchWalletDelta({
    required this.accountId,
    required this.walletId,
    required this.walletName,
    required this.delta,
    required this.beforeBalance,
    required this.afterBalance,
  });

  factory BatchWalletDelta.fromJson(Json j) => BatchWalletDelta(
        accountId: (j['accountId'] ?? '') as String,
        walletId: (j['walletId'] ?? '') as String,
        walletName: (j['walletName'] ?? '') as String,
        delta: MoneyValue.fromJson(Map<String, dynamic>.from(j['delta'] as Map)),
        beforeBalance: MoneyValue.fromJson(
          Map<String, dynamic>.from(j['beforeBalance'] as Map),
        ),
        afterBalance: MoneyValue.fromJson(
          Map<String, dynamic>.from(j['afterBalance'] as Map),
        ),
      );
}

class BatchPreviewData {
  final String? previewId;
  final String action;
  final int totalMatched;
  final int affectedCount;
  final int skippedCount;
  final List<String> affectedIds;
  final List<BatchSkippedItem> skippedItems;
  final List<BatchWalletDelta> walletDeltas;
  final bool canCommit;

  const BatchPreviewData({
    required this.previewId,
    required this.action,
    required this.totalMatched,
    required this.affectedCount,
    required this.skippedCount,
    required this.affectedIds,
    required this.skippedItems,
    required this.walletDeltas,
    required this.canCommit,
  });

  factory BatchPreviewData.fromJson(Json j) => BatchPreviewData(
        previewId: j['previewId'] as String?,
        action: (j['action'] ?? '') as String,
        totalMatched: (j['totalMatched'] as num? ?? 0).toInt(),
        affectedCount: (j['affectedCount'] as num? ?? 0).toInt(),
        skippedCount: (j['skippedCount'] as num? ?? 0).toInt(),
        affectedIds: (j['affectedIds'] as List? ?? [])
            .map((e) => e.toString())
            .toList(),
        skippedItems: (j['skippedItems'] as List? ?? [])
            .whereType<Map>()
            .map((e) => BatchSkippedItem.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        walletDeltas: (j['walletDeltas'] as List? ?? [])
            .whereType<Map>()
            .map((e) => BatchWalletDelta.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        canCommit: j['canCommit'] == true,
      );
}

class BatchCommitResult {
  final String batchOperationId;
  final String? undoOperationId;
  final String action;
  final int affectedCount;
  final int skippedCount;
  final List<String> affectedIds;
  final List<BatchWalletDelta> walletBalances;

  const BatchCommitResult({
    required this.batchOperationId,
    required this.undoOperationId,
    required this.action,
    required this.affectedCount,
    required this.skippedCount,
    required this.affectedIds,
    required this.walletBalances,
  });

  factory BatchCommitResult.fromJson(Json j) => BatchCommitResult(
        batchOperationId: (j['batchOperationId'] ?? '') as String,
        undoOperationId: j['undoOperationId'] as String?,
        action: (j['action'] ?? '') as String,
        affectedCount: (j['affectedCount'] as num? ?? 0).toInt(),
        skippedCount: (j['skippedCount'] as num? ?? 0).toInt(),
        affectedIds: (j['affectedIds'] as List? ?? [])
            .map((e) => e.toString())
            .toList(),
        walletBalances: (j['walletBalances'] as List? ?? [])
            .whereType<Map>()
            .map((e) => BatchWalletDelta.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
}

// ==================== PHASE 4: MULTI-DEVICE VPS SYNC ====================

class SyncStatusData {
  final bool enabled;
  final String state; // local_only | pending | syncing | synced | conflict | offline | needs_rebind
  final String serverUrl;
  final String deviceId;
  final String deviceName;
  final String baselineEpoch;
  final int lastSeq;
  final int pendingCount;
  final int conflictCount;
  final String? lastSyncedAt;
  final bool pausedAfterRestore;
  final bool cloudSchedulerEnabled;
  final String? cloudTakeoverDate;
  final bool hasPersistentToken;
  final bool hasSessionToken;
  final String? lastError;

  const SyncStatusData({
    this.enabled = false,
    this.state = 'local_only',
    this.serverUrl = '',
    this.deviceId = '',
    this.deviceName = '',
    this.baselineEpoch = '',
    this.lastSeq = 0,
    this.pendingCount = 0,
    this.conflictCount = 0,
    this.lastSyncedAt,
    this.pausedAfterRestore = false,
    this.cloudSchedulerEnabled = false,
    this.cloudTakeoverDate,
    this.hasPersistentToken = false,
    this.hasSessionToken = false,
    this.lastError,
  });

  factory SyncStatusData.fromJson(Json j) => SyncStatusData(
        enabled: j['enabled'] == true,
        state: (j['state'] ?? 'local_only') as String,
        serverUrl: (j['serverUrl'] ?? '') as String,
        deviceId: (j['deviceId'] ?? '') as String,
        deviceName: (j['deviceName'] ?? '') as String,
        baselineEpoch: (j['baselineEpoch'] ?? '') as String,
        lastSeq: (j['lastSeq'] as num? ?? 0).toInt(),
        pendingCount: (j['pendingCount'] as num? ?? 0).toInt(),
        conflictCount: (j['conflictCount'] as num? ?? 0).toInt(),
        lastSyncedAt: j['lastSyncedAt'] as String?,
        pausedAfterRestore: j['pausedAfterRestore'] == true,
        cloudSchedulerEnabled: j['cloudSchedulerEnabled'] == true,
        cloudTakeoverDate: j['cloudTakeoverDate'] as String?,
        hasPersistentToken: j['hasPersistentToken'] == true,
        hasSessionToken: j['hasSessionToken'] == true,
        lastError: j['lastError'] as String?,
      );
}

class SyncBindPreviewData {
  final String serverUrl;
  final String deviceId;
  final String deviceName;
  final String deviceToken;
  final String baselineEpoch;
  final int latestSeq;
  final bool cloudSchedulerEnabled;
  final String? cloudTakeoverDate;
  final BackupSideSnapshot localSummary;
  final BackupSideSnapshot serverSummary;

  const SyncBindPreviewData({
    required this.serverUrl,
    required this.deviceId,
    required this.deviceName,
    required this.deviceToken,
    required this.baselineEpoch,
    required this.latestSeq,
    required this.cloudSchedulerEnabled,
    this.cloudTakeoverDate,
    required this.localSummary,
    required this.serverSummary,
  });

  factory SyncBindPreviewData.fromJson(Json j) => SyncBindPreviewData(
        serverUrl: (j['serverUrl'] ?? '') as String,
        deviceId: (j['deviceId'] ?? '') as String,
        deviceName: (j['deviceName'] ?? '') as String,
        deviceToken: (j['deviceToken'] ?? '') as String,
        baselineEpoch: (j['baselineEpoch'] ?? '') as String,
        latestSeq: (j['latestSeq'] as num? ?? 0).toInt(),
        cloudSchedulerEnabled: j['cloudSchedulerEnabled'] == true,
        cloudTakeoverDate: j['cloudTakeoverDate'] as String?,
        localSummary: BackupSideSnapshot.fromJson(
          Map<String, dynamic>.from(j['localSummary'] as Map),
        ),
        serverSummary: BackupSideSnapshot.fromJson(
          Map<String, dynamic>.from(j['serverSummary'] as Map),
        ),
      );
}

class SyncConflictItem {
  final String id;
  final String opId;
  final String code;
  final String message;
  final String entityType;
  final String entityId;
  final String method;
  final Json? localSnapshot;
  final Json? remoteSnapshot;
  final String status;
  final String? resolution;
  final String createdAt;

  const SyncConflictItem({
    required this.id,
    required this.opId,
    required this.code,
    required this.message,
    required this.entityType,
    required this.entityId,
    required this.method,
    this.localSnapshot,
    this.remoteSnapshot,
    required this.status,
    this.resolution,
    required this.createdAt,
  });

  factory SyncConflictItem.fromJson(Json j) => SyncConflictItem(
        id: (j['id'] ?? '') as String,
        opId: (j['opId'] ?? '') as String,
        code: (j['code'] ?? '') as String,
        message: (j['message'] ?? '') as String,
        entityType: (j['entityType'] ?? '') as String,
        entityId: (j['entityId'] ?? '') as String,
        method: (j['method'] ?? '') as String,
        localSnapshot: j['localSnapshot'] is Map
            ? Map<String, dynamic>.from(j['localSnapshot'] as Map)
            : null,
        remoteSnapshot: j['remoteSnapshot'] is Map
            ? Map<String, dynamic>.from(j['remoteSnapshot'] as Map)
            : null,
        status: (j['status'] ?? 'open') as String,
        resolution: j['resolution'] as String?,
        createdAt: (j['createdAt'] ?? '') as String,
      );
}

class SyncDeviceItem {
  final String deviceId;
  final String name;
  final String platform;
  final String createdAt;
  final String lastSeenAt;
  final bool revoked;
  final bool current;

  const SyncDeviceItem({
    required this.deviceId,
    required this.name,
    required this.platform,
    required this.createdAt,
    required this.lastSeenAt,
    required this.revoked,
    required this.current,
  });

  factory SyncDeviceItem.fromJson(Json j) => SyncDeviceItem(
        deviceId: (j['deviceId'] ?? '') as String,
        name: (j['name'] ?? '') as String,
        platform: (j['platform'] ?? '') as String,
        createdAt: (j['createdAt'] ?? '') as String,
        lastSeenAt: (j['lastSeenAt'] ?? '') as String,
        revoked: j['revoked'] == true,
        current: j['current'] == true,
      );
}

class CloudRunItem {
  final int id;
  final String ranAt;
  final String asOfDate;
  final int postedCount;
  final int pendingCount;

  const CloudRunItem({
    required this.id,
    required this.ranAt,
    required this.asOfDate,
    required this.postedCount,
    required this.pendingCount,
  });

  factory CloudRunItem.fromJson(Json j) => CloudRunItem(
        id: (j['id'] as num? ?? 0).toInt(),
        ranAt: (j['ranAt'] ?? '') as String,
        asOfDate: (j['asOfDate'] ?? '') as String,
        postedCount: (j['postedCount'] as num? ?? 0).toInt(),
        pendingCount: (j['pendingCount'] as num? ?? 0).toInt(),
      );
}

class NetworkProxyConfig {
  final String mode; // system | direct | http
  final String host;
  final int port;

  const NetworkProxyConfig({
    this.mode = 'system',
    this.host = '127.0.0.1',
    this.port = 7897,
  });

  factory NetworkProxyConfig.fromJson(Json j) => NetworkProxyConfig(
        mode: (j['mode'] ?? 'system') as String,
        host: (j['host'] ?? '127.0.0.1') as String,
        port: (j['port'] as num? ?? 7897).toInt(),
      );

  String get displayLabel => switch (mode) {
        'direct' => '直连（不使用代理）',
        'http' => '自定义代理 · $host:$port',
        _ => '跟随系统代理',
      };
}
