import 'package:easy_ledger/easy_ledger.dart';
import 'package:material_ui/material_ui.dart';

/// Pure visual formatting helpers for decimal string amounts.
/// NEVER performs accounting arithmetic.
class LedgerFormat {
  static String currencySymbol(String currency) => switch (currency) {
        'CNY' => '¥',
        'USD' => '\$',
        'EUR' => '€',
        'GBP' => '£',
        'JPY' => '¥',
        'HKD' => 'HK\$',
        _ => '$currency ',
      };

  /// Formats a decimal string like "-1234.50" into "-¥1,234.50" or "+¥1,234.50".
  static String money(
    String amount, {
    String currency = 'CNY',
    bool showPlus = false,
    bool showSymbol = true,
  }) {
    final trimmed = amount.trim();
    if (trimmed.isEmpty) return showSymbol ? '${currencySymbol(currency)}0.00' : '0.00';
    final isNeg = trimmed.startsWith('-');
    final unsigned = isNeg
        ? trimmed.substring(1)
        : (trimmed.startsWith('+') ? trimmed.substring(1) : trimmed);
    final parts = unsigned.split('.');
    final intPart = parts[0];
    final decPart = parts.length > 1 ? parts[1].padRight(2, '0').substring(0, 2) : '00';

    final buf = StringBuffer();
    for (int i = 0; i < intPart.length; i++) {
      if (i > 0 && (intPart.length - i) % 3 == 0) {
        buf.write(',');
      }
      buf.write(intPart[i]);
    }

    final sign = isNeg
        ? '-'
        : (showPlus && unsigned != '0' && unsigned != '0.00' ? '+' : '');
    final sym = showSymbol ? currencySymbol(currency) : '';
    return '$sign$sym${buf.toString()}.$decPart';
  }

  /// Formats shareBps (10000 = 100%) to percentage string e.g. "83.3%".
  static String sharePercent(int? shareBps) {
    if (shareBps == null) return '—';
    final roundedTenths = (shareBps.abs() + 5) ~/ 10;
    final sign = shareBps < 0 ? '-' : '';
    final whole = roundedTenths ~/ 10;
    final frac = roundedTenths % 10;
    return '$sign$whole.$frac%';
  }

  static String dateYmd(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  static DateTime parseYmd(String s) {
    final p = s.split('-');
    if (p.length != 3) return DateTime.now();
    return DateTime(int.parse(p[0]), int.parse(p[1]), int.parse(p[2]));
  }

  static String shortTime(String occurredAt) {
    if (occurredAt.length >= 16 && occurredAt.contains('T')) {
      return occurredAt.substring(11, 16);
    }
    return occurredAt;
  }

  static String txTypeLabel(String type) => switch (type) {
        'expense' => '普通支出',
        'income' => '普通收入',
        'transfer' => '账户转账',
        'merchant_topup' => '商家充值',
        'prepaid_purchase' => '预付消费',
        'refund' => '退款',
        'adjustment' => '余额校正',
        _ => type,
      };

  static String walletTypeLabel(String type) => switch (type) {
        'bank' => '银行卡',
        'cash' => '现金',
        'wechat' => '微信',
        'alipay' => '支付宝',
        'merchant' => '商家预付',
        'wise' => 'Wise',
        'paypal' => 'PayPal',
        'custom' => '自定义钱包',
        _ => type,
      };

  static String viewLabel(String view) =>
      view == 'consumption' ? '实际消费' : '资金收支';

  static String syncStateLabel(String syncState) => switch (syncState) {
        'local_only' => '已保存到本机',
        'pending_upload' => '已保存，等待同步',
        'synced' => '已同步',
        _ => syncState,
      };

  static String fieldLabel(String field) => switch (field) {
        'fromAccountId' => '付款账户',
        'toAccountId' => '收款/充值账户',
        'accountId' => '目标账户',
        'categoryId' => '分类',
        'paid' => '实扣金额',
        'received' => '实收金额',
        'principal' => '本金金额',
        'delta' => '校正差额',
        'occurredAt' => '交易时间',
        'opening' => '期初余额',
        'openingDate' => '期初日期',
        'name' => '名称',
        'fee.money' => '手续费金额',
        _ => field,
      };

  static String friendlyError(Object error) {
    if (error is! LedgerException) return error.toString();
    final d = error.details;
    switch (error.code) {
      case 'REFUND_LIMIT_EXCEEDED':
        final rp = (d['remainingPrincipal'] as Map?)?['amount'];
        final rf = (d['remainingFee'] as Map?)?['amount'];
        return '${error.message}（剩余可退本金 ¥${rp ?? '0.00'}，可退手续费 ¥${rf ?? '0.00'}）';
      case 'INSUFFICIENT_PREPAID':
        final sf = (d['shortfall'] as Map?)?['amount'];
        return '${error.message}${sf != null ? '（差额 ¥$sf）' : ''}';
      case 'DEPENDENT_RECORDS':
        final ids = d['ids'];
        if (ids is List && ids.isNotEmpty) {
          return '${error.message}（关联 ${ids.length} 笔退款记录）';
        }
        return error.message;
      case 'VERSION_CONFLICT':
        return '${error.message}，请刷新后核对最新版本再提交';
      case 'PREVIEW_EXPIRED':
        return '预览已过期或数据已变动，请重新预览确认金额';
      case 'CURSOR_STALE':
        return '列表数据有更新，正在重新加载第一页';
      case 'ACCOUNT_ARCHIVED':
        return '所选账户已归档，请更换为有效账户';
      case 'CATEGORY_ARCHIVED':
        return '所选分类已归档，请重新选择有效分类';
      default:
        return error.message;
    }
  }
}

/// Curated icon & color palettes for wallets and categories.
class LedgerIcons {
  static const Map<String, IconData> walletIcons = {
    'bank': Icons.account_balance_rounded,
    'card': Icons.credit_card_rounded,
    'cash': Icons.payments_rounded,
    'wechat': Icons.chat_bubble_rounded,
    'alipay': Icons.account_balance_wallet_rounded,
    'merchant': Icons.storefront_rounded,
    'savings': Icons.savings_rounded,
    'custom': Icons.wallet_rounded,
  };

  static const Map<String, IconData> categoryIcons = {
    'cat_food': Icons.restaurant_rounded,
    'cat_travel': Icons.directions_transit_rounded,
    'cat_service': Icons.cloud_done_rounded,
    'cat_topup': Icons.add_card_rounded,
    'cat_fee': Icons.receipt_long_rounded,
    'cat_other': Icons.category_rounded,
    'cat_salary': Icons.work_rounded,
    'cat_income': Icons.trending_up_rounded,
    'shopping': Icons.shopping_bag_rounded,
    'coffee': Icons.coffee_rounded,
    'home': Icons.home_rounded,
    'health': Icons.medical_services_rounded,
    'game': Icons.sports_esports_rounded,
    'book': Icons.menu_book_rounded,
    'gift': Icons.card_giftcard_rounded,
    'flight': Icons.flight_rounded,
  };

  static const List<Color> palette = [
    Color(0xFF0F766E),
    Color(0xFF2563EB),
    Color(0xFF4F46E5),
    Color(0xFF059669),
    Color(0xFFD97706),
    Color(0xFFDC2626),
    Color(0xFFDB2777),
    Color(0xFF0284C7),
    Color(0xFF7C3AED),
    Color(0xFF475569),
  ];

  static IconData forWallet(String? icon, String type) {
    if (icon != null && walletIcons.containsKey(icon)) {
      return walletIcons[icon]!;
    }
    return walletIcons[type] ?? Icons.account_balance_wallet_rounded;
  }

  static IconData forCategory(String? icon, String id, String kind) {
    if (icon != null && categoryIcons.containsKey(icon)) {
      return categoryIcons[icon]!;
    }
    if (categoryIcons.containsKey(id)) {
      return categoryIcons[id]!;
    }
    return kind == 'income'
        ? Icons.arrow_downward_rounded
        : Icons.label_outline_rounded;
  }

  static Color parseColor(String? hex, {Color fallback = const Color(0xFF0F766E)}) {
    if (hex == null || hex.isEmpty) return fallback;
    final clean = hex.replaceFirst('#', '');
    final value = int.tryParse(clean.length == 6 ? 'FF$clean' : clean, radix: 16);
    return value != null ? Color(value) : fallback;
  }

  static String toHex(Color c) =>
      '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

  static Color defaultCategoryColor(String id, String kind) {
    return switch (id) {
      'cat_food' => const Color(0xFFEA580C),
      'cat_travel' => const Color(0xFF2563EB),
      'cat_service' => const Color(0xFF4F46E5),
      'cat_topup' => const Color(0xFF0F766E),
      'cat_fee' => const Color(0xFFD97706),
      'cat_salary' => const Color(0xFF059669),
      'cat_income' => const Color(0xFF0D9488),
      _ => kind == 'income' ? const Color(0xFF059669) : const Color(0xFF475569),
    };
  }
}
