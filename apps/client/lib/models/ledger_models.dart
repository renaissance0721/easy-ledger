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
      amount == '0' || amount == '0.0' || amount == '0.00' || amount == '-0.00';
  bool get isPositive => !isNegative && !isZero;

  /// Only for chart pixel scaling — never used for accounting math.
  double toChartDouble() => double.tryParse(amount) ?? 0.0;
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
  final String? institution;
  final String? alias;
  final String? last4;
  final String? icon;
  final String? color;
  final String? note;
  final String? url;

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
    this.institution,
    this.alias,
    this.last4,
    this.icon,
    this.color,
    this.note,
    this.url,
  });

  factory WalletItem.fromJson(Json j) => WalletItem(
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
        opening: MoneyValue.fromJson(Map<String, dynamic>.from(j['opening'] as Map)),
        openingDate: (j['openingDate'] ?? '') as String,
        balance: MoneyValue.fromJson(Map<String, dynamic>.from(j['balance'] as Map)),
        institution: j['institution'] as String?,
        alias: j['alias'] as String?,
        last4: j['last4'] as String?,
        icon: j['icon'] as String?,
        color: j['color'] as String?,
        note: j['note'] as String?,
        url: j['url'] as String?,
      );

  String get displaySubtitle {
    final parts = <String>[
      if (institution != null && institution!.isNotEmpty) institution!,
      if (alias != null && alias!.isNotEmpty) alias!,
      if (last4 != null && last4!.isNotEmpty) '尾号 $last4',
    ];
    return parts.join(' · ');
  }
}

class WalletListData {
  final List<WalletItem> items;
  final MoneyValue available;
  final MoneyValue prepaid;

  const WalletListData({
    required this.items,
    required this.available,
    required this.prepaid,
  });

  factory WalletListData.fromJson(Json j) => WalletListData(
        items: (j['items'] as List? ?? [])
            .map((e) => WalletItem.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
        available: MoneyValue.fromJson(
          Map<String, dynamic>.from(j['available'] as Map),
        ),
        prepaid: MoneyValue.fromJson(
          Map<String, dynamic>.from(j['prepaid'] as Map),
        ),
      );
}

class CategoryNode {
  final String id;
  final String name;
  final String kind; // income | expense
  final String? parentId;
  final bool archived;
  final int version;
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
        icon: j['icon'] as String?,
        color: j['color'] as String?,
        children: (j['children'] as List? ?? [])
            .map((e) => CategoryNode.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
      );
}

class CategoryTreeData {
  final List<CategoryNode> items;
  final List<CategoryNode> tree;

  const CategoryTreeData({required this.items, required this.tree});

  factory CategoryTreeData.fromJson(Json j) => CategoryTreeData(
        items: (j['items'] as List? ?? [])
            .map((e) => CategoryNode.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
        tree: (j['tree'] as List? ?? [])
            .map((e) => CategoryNode.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
      );
}

class AccountChange {
  final String accountId;
  final MoneyValue delta;

  const AccountChange({required this.accountId, required this.delta});

  factory AccountChange.fromJson(Json j) => AccountChange(
        accountId: j['accountId'] as String,
        delta: MoneyValue.fromJson(Map<String, dynamic>.from(j['delta'] as Map)),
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
  final ReportImpact reportImpact;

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
    required this.reportImpact,
  });

  factory TransactionPreview.fromJson(Json j) => TransactionPreview(
        previewId: j['previewId'] as String,
        canCommit: j['canCommit'] == true,
        warnings: (j['warnings'] as List? ?? []).map((e) => e.toString()).toList(),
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
            .map((e) => AccountChange.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
        reportImpact: ReportImpact.fromJson(
          Map<String, dynamic>.from(j['reportImpact'] as Map),
        ),
      );
}

class RefundSummary {
  final String id;
  final String occurredAt;
  final String toAccountId;
  final MoneyValue received;
  final MoneyValue refundFee;

  RefundSummary.fromJson(Json j)
      : id = j['id'] as String,
        occurredAt = j['occurredAt'] as String,
        toAccountId = j['toAccountId'] as String,
        received = MoneyValue.fromJson(j['received'] as Json),
        refundFee = MoneyValue.fromJson(j['refundFee'] as Json);
}

class TransactionRecord {
  final String id;
  final int version;
  final String type;
  final Json draft;
  final String status;
  final String syncState;
  final String businessDate;
  final String modifiedAt;
  final String? deletedAt;
  final List<RefundSummary> relatedRefunds;
  final MoneyValue principal;
  final MoneyValue feeAmount;
  final List<AccountChange> accountChanges;
  final List<String> affectedAccountIds;
  final List<String> affectedLedgerIds;
  final ReportImpact reportImpact;
  final List<String> allowedActions;
  final String? undoOperationId;
  final String? matchedExpense;
  final String? matchedIncome;

  const TransactionRecord({
    required this.id,
    required this.version,
    required this.type,
    required this.draft,
    required this.status,
    required this.syncState,
    required this.businessDate,
    required this.modifiedAt,
    this.deletedAt,
    this.relatedRefunds = const [],
    required this.principal,
    required this.feeAmount,
    required this.accountChanges,
    required this.affectedAccountIds,
    required this.affectedLedgerIds,
    required this.reportImpact,
    required this.allowedActions,
    this.undoOperationId,
    this.matchedExpense,
    this.matchedIncome,
  });

  factory TransactionRecord.fromJson(Json j) => TransactionRecord(
        id: j['id'] as String,
        version: (j['version'] ?? 1) as int,
        type: j['type'] as String,
        draft: Map<String, dynamic>.from(j['draft'] as Map),
        status: (j['status'] ?? 'posted') as String,
        syncState: (j['syncState'] ?? 'local_only') as String,
        businessDate: (j['businessDate'] ?? '') as String,
        modifiedAt: (j['modifiedAt'] ?? '') as String,
        deletedAt: j['deletedAt'] as String?,
        relatedRefunds: (j['relatedRefunds'] as List? ?? [])
            .map((r) => RefundSummary.fromJson(r as Json))
            .toList(),
        principal: MoneyValue.fromJson(
          Map<String, dynamic>.from(j['principal'] as Map),
        ),
        feeAmount: MoneyValue.fromJson(
          Map<String, dynamic>.from(j['feeAmount'] as Map),
        ),
        accountChanges: (j['accountChanges'] as List? ?? [])
            .map((e) => AccountChange.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
        affectedAccountIds:
            (j['affectedAccountIds'] as List? ?? []).map((e) => e.toString()).toList(),
        affectedLedgerIds:
            (j['affectedLedgerIds'] as List? ?? []).map((e) => e.toString()).toList(),
        reportImpact: ReportImpact.fromJson(
          Map<String, dynamic>.from(j['reportImpact'] as Map),
        ),
        allowedActions:
            (j['allowedActions'] as List? ?? []).map((e) => e.toString()).toList(),
        undoOperationId: j['undoOperationId'] as String?,
        matchedExpense: j['matchedExpense'] as String?,
        matchedIncome: j['matchedIncome'] as String?,
      );

  String? get title => draft['title'] as String?;
  String? get note => draft['note'] as String?;
  String? get merchant => draft['merchant'] as String?;
  String? get categoryId => draft['categoryId'] as String?;
  String? get fromAccountId => draft['fromAccountId'] as String?;
  String? get toAccountId => draft['toAccountId'] as String?;
  String? get accountId => draft['accountId'] as String?;
  String? get originalId => draft['originalId'] as String?;
  String get occurredAt => (draft['occurredAt'] ?? '') as String;
  List<String> get tags =>
      (draft['tags'] as List? ?? []).map((e) => e.toString()).toList();

  bool can(String action) => allowedActions.contains(action);
  bool get isDeleted => status == 'deleted';
}

class RefundContextData {
  final String originalId;
  final String defaultAccountId;
  final MoneyValue refundedPrincipal;
  final MoneyValue refundedFee;
  final MoneyValue remainingPrincipal;
  final MoneyValue remainingFee;

  const RefundContextData({
    required this.originalId,
    required this.defaultAccountId,
    required this.refundedPrincipal,
    required this.refundedFee,
    required this.remainingPrincipal,
    required this.remainingFee,
  });

  factory RefundContextData.fromJson(Json j) => RefundContextData(
        originalId: j['originalId'] as String,
        defaultAccountId: j['defaultAccountId'] as String,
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
  });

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
            .map((e) => TrendPoint.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
      );
}

class CategoryStatItem {
  final String? icon;
  final String? color;
  final bool archived;
  final String categoryId;
  final String name;
  final String kind;
  final String amount;
  final int? shareBps;
  final int transactionCount;

  const CategoryStatItem({
    this.icon,
    this.color,
    this.archived = false,
    required this.categoryId,
    required this.name,
    required this.kind,
    required this.amount,
    required this.shareBps,
    required this.transactionCount,
  });

  factory CategoryStatItem.fromJson(Json j) => CategoryStatItem(
        icon: j['icon'] as String?,
        color: j['color'] as String?,
        archived: j['archived'] == true,
        categoryId: j['categoryId'] as String,
        name: j['name'] as String,
        kind: j['kind'] as String,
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
            .map((e) => CategoryStatItem.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
      );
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
              (e) => TransactionRecord.fromJson(Map<String, dynamic>.from(e as Map)),
            )
            .toList(),
        totalCount: (j['totalCount'] ?? 0) as int,
        nextCursor: j['nextCursor'] as String?,
        summary: j['summary'] is Map
            ? SummaryMetrics.fromJson(Map<String, dynamic>.from(j['summary'] as Map))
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
  final List<TransactionRecord> recent;
  final List<dynamic> upcoming;

  const DashboardData({
    required this.day,
    required this.week,
    required this.month,
    required this.year,
    required this.allTime,
    required this.wallets,
    required this.recent,
    required this.upcoming,
  });

  factory DashboardData.fromJson(Json j) => DashboardData(
        day: SummaryMetrics.fromJson(Map<String, dynamic>.from(j['day'] as Map)),
        week: SummaryMetrics.fromJson(Map<String, dynamic>.from(j['week'] as Map)),
        month: SummaryMetrics.fromJson(Map<String, dynamic>.from(j['month'] as Map)),
        year: SummaryMetrics.fromJson(Map<String, dynamic>.from(j['year'] as Map)),
        allTime: SummaryMetrics.fromJson(Map<String, dynamic>.from(j['allTime'] as Map)),
        wallets: WalletListData.fromJson(Map<String, dynamic>.from(j['wallets'] as Map)),
        recent: (j['recent'] as List? ?? [])
            .map(
              (e) => TransactionRecord.fromJson(Map<String, dynamic>.from(e as Map)),
            )
            .toList(),
        upcoming: j['upcoming'] as List? ?? const [],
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
