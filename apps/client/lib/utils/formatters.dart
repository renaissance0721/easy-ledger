import 'package:easy_ledger/easy_ledger.dart';
import 'package:material_ui/material_ui.dart';
import '../data/currency_catalog.dart';
import '../models/ledger_models.dart';

/// Pure visual formatting helpers for decimal string amounts.
/// NEVER performs accounting arithmetic.
class LedgerFormat {
  static final Map<String, PresetCurrency> _catalogByCode = {
    for (final c in kWorldCurrencyCatalog) c.code: c,
  };

  static const Set<String> zeroDecimalCurrencies = {
    'JPY',
    'KRW',
    'VND',
    'IDR',
    'CLP',
    'HUF',
    'TWD',
    'PYG',
    'MGA',
    'BIF',
  };

  static int defaultDigits(String currency) {
    final code = currency.toUpperCase();
    if (code == 'CNY') return 2;
    if (zeroDecimalCurrencies.contains(code)) return 0;
    return _catalogByCode[code]?.digits ?? 2;
  }

  static String currencySymbol(String currency) {
    final code = currency.toUpperCase();
    return switch (code) {
      'CNY' => '¥',
      'USD' => '\$',
      'EUR' => '€',
      'GBP' => '£',
      'JPY' => '¥',
      'HKD' => 'HK\$',
      'KRW' => '₩',
      'SGD' => 'S\$',
      'TWD' => 'NT\$',
      'CAD' => 'C\$',
      'AUD' => 'A\$',
      'NZD' => 'NZ\$',
      'TRY' => '₺',
      'THB' => '฿',
      'INR' => '₹',
      'RUB' => '₽',
      'PHP' => '₱',
      'VND' => '₫',
      'UAH' => '₴',
      'ILS' => '₪',
      'PLN' => 'zł',
      'CZK' => 'Kč',
      'HUF' => 'Ft',
      'MYR' => 'RM',
      'IDR' => 'Rp',
      'BRL' => 'R\$',
      'MXN' => 'MX\$',
      'ARS' => 'AR\$',
      'CLP' => 'CL\$',
      'COP' => 'CO\$',
      'PEN' => 'S/',
      'CHF' => 'Fr',
      'SEK' || 'NOK' || 'DKK' || 'ISK' => 'kr',
      'ZAR' => 'R',
      'AED' => 'د.إ',
      'SAR' => '﷼',
      'NGN' => '₦',
      'GHS' => '₵',
      'CRC' => '₡',
      'PYG' => '₲',
      'GEL' => '₾',
      'AZN' => '₼',
      'AMD' => '֏',
      'KZT' => '₸',
      'BDT' => '৳',
      'PKR' => '₨',
      'KHR' => '៛',
      'LAK' => '₭',
      'MNT' => '₮',
      'USDT' => 'USDT ',
      'USDC' => 'USDC ',
      'EURC' => 'EURC ',
      'FDUSD' => 'FDUSD ',
      'DAI' => 'DAI ',
      'BTC' => '₿',
      'ETH' => 'Ξ',
      'SOL' => 'SOL ',
      'BNB' => 'BNB ',
      'TRX' => 'TRX ',
      'TON' => 'TON ',
      'XRP' => 'XRP ',
      'DOGE' => 'DOGE ',
      _ => _catalogByCode[code]?.symbol ?? '$code ',
    };
  }

  /// Formats a decimal string like "-1234.50" into "-¥1,234.50" or "+¥1,234.50".
  /// Respects custom [digits] (0..8) for foreign currencies.
  static String money(
    String amount, {
    String currency = 'CNY',
    int? digits,
    String? customSymbol,
    bool showPlus = false,
    bool showSymbol = true,
  }) {
    final resolvedDigits = digits ?? defaultDigits(currency);
    final trimmed = amount.trim();
    final sym = showSymbol ? (customSymbol ?? currencySymbol(currency)) : '';
    if (trimmed.isEmpty) {
      return resolvedDigits == 0
          ? '${sym}0'
          : '${sym}0.${'0' * resolvedDigits}';
    }
    final isNeg = trimmed.startsWith('-');
    final unsigned = isNeg
        ? trimmed.substring(1)
        : (trimmed.startsWith('+') ? trimmed.substring(1) : trimmed);
    final parts = unsigned.split('.');
    final intPart = parts[0].isEmpty ? '0' : parts[0];

    final buf = StringBuffer();
    for (int i = 0; i < intPart.length; i++) {
      if (i > 0 && (intPart.length - i) % 3 == 0) {
        buf.write(',');
      }
      buf.write(intPart[i]);
    }

    final isZeroVal = RegExp(r'^0+(?:\.0+)?$').hasMatch(unsigned);
    final sign = isNeg ? '-' : (showPlus && !isZeroVal ? '+' : '');
    final rawDec = parts.length > 1 ? parts[1] : '';
    if (resolvedDigits == 0) {
      // Native zero-decimal currencies default to integers, but never truncate
      // genuinely non-zero historical fractional digits.
      final significant = rawDec.replaceFirst(RegExp(r'0+$'), '');
      if (significant.isNotEmpty) {
        return '$sign$sym${buf.toString()}.$significant';
      }
      return '$sign$sym${buf.toString()}';
    }
    final decPart = rawDec.length >= resolvedDigits
        ? rawDec.substring(0, resolvedDigits)
        : rawDec.padRight(resolvedDigits, '0');
    return '$sign$sym${buf.toString()}.$decPart';
  }

  /// Formats an original foreign MoneyValue with currency code prefix e.g. "USD 10.00".
  static String originalMoney(MoneyValue m, {CurrencyInfo? info}) {
    final digits = info?.digits ?? defaultDigits(m.currency);
    final formattedNum = money(
      m.amount,
      currency: m.currency,
      digits: digits,
      showSymbol: false,
    );
    return '${m.currency} $formattedNum';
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

  /// Currently selected display timezone (`'system'` or `'+08:00'` style offset).
  static String displayTimezone = 'system';

  static const List<({String id, String label})> timezoneOptions = [
    (id: 'system', label: '跟随设备时区'),
    (id: '+08:00', label: 'UTC+8 · 北京 / 上海 / 香港 / 台北 / 新加坡'),
    (id: '+09:00', label: 'UTC+9 · 东京 / 首尔'),
    (id: '+07:00', label: 'UTC+7 · 曼谷 / 雅加达 / 河内'),
    (id: '+05:30', label: 'UTC+5:30 · 新德里 / 孟买'),
    (id: '+04:00', label: 'UTC+4 · 迪拜'),
    (id: '+03:00', label: 'UTC+3 · 莫斯科 / 伊斯坦布尔'),
    (id: '+01:00', label: 'UTC+1 · 巴黎 / 柏林 / 罗马'),
    (id: '+00:00', label: 'UTC+0 · 伦敦 / 协调世界时 (UTC)'),
    (id: '-04:00', label: 'UTC-4 · 美东夏令时 / 圣地亚哥'),
    (id: '-05:00', label: 'UTC-5 · 纽约 / 多伦多（美东）'),
    (id: '-06:00', label: 'UTC-6 · 芝加哥 / 墨西哥城（美中）'),
    (id: '-07:00', label: 'UTC-7 · 丹佛 / 美西夏令时'),
    (id: '-08:00', label: 'UTC-8 · 洛杉矶 / 温哥华（美西）'),
    (id: '+10:00', label: 'UTC+10 · 悉尼 / 墨尔本'),
    (id: '+12:00', label: 'UTC+12 · 奥克兰'),
  ];

  static String timezoneLabel(String tz) {
    for (final opt in timezoneOptions) {
      if (opt.id == tz) return opt.label;
    }
    return tz == 'system' ? '跟随设备时区' : 'UTC$tz';
  }

  static int? parseUtcOffsetMinutes(String tz) {
    if (tz == 'system') return null;
    final m = RegExp(r'^([+-])(\d{2}):(\d{2})$').firstMatch(tz);
    if (m == null) return null;
    final sign = m.group(1) == '-' ? -1 : 1;
    return sign * (int.parse(m.group(2)!) * 60 + int.parse(m.group(3)!));
  }

  static DateTime nowInDisplayTimezone() {
    final offsetMins = parseUtcOffsetMinutes(displayTimezone);
    if (offsetMins == null) return DateTime.now();
    return DateTime.now().toUtc().add(Duration(minutes: offsetMins));
  }

  static String shortTime(String occurredAt) {
    final trimmed = occurredAt.trim();
    final offsetMins = parseUtcOffsetMinutes(displayTimezone);
    if (offsetMins != null) {
      final parsed = DateTime.tryParse(trimmed);
      if (parsed != null) {
        final shifted = parsed.toUtc().add(Duration(minutes: offsetMins));
        return '${shifted.hour.toString().padLeft(2, '0')}:${shifted.minute.toString().padLeft(2, '0')}';
      }
    } else if (trimmed.endsWith('Z') || trimmed.endsWith('z')) {
      final parsed = DateTime.tryParse(trimmed)?.toLocal();
      if (parsed != null) {
        return '${parsed.hour.toString().padLeft(2, '0')}:${parsed.minute.toString().padLeft(2, '0')}';
      }
    }
    if (trimmed.length >= 16 && trimmed.contains('T')) {
      return trimmed.substring(11, 16);
    }
    return trimmed;
  }

  static String shortDateTime(String iso) {
    final trimmed = iso.trim();
    final offsetMins = parseUtcOffsetMinutes(displayTimezone);
    if (offsetMins != null) {
      final parsed = DateTime.tryParse(trimmed);
      if (parsed != null) {
        final shifted = parsed.toUtc().add(Duration(minutes: offsetMins));
        return '${dateYmd(shifted)} ${shifted.hour.toString().padLeft(2, '0')}:${shifted.minute.toString().padLeft(2, '0')}';
      }
    } else if (trimmed.endsWith('Z') || trimmed.endsWith('z')) {
      final parsed = DateTime.tryParse(trimmed)?.toLocal();
      if (parsed != null) {
        return '${dateYmd(parsed)} ${parsed.hour.toString().padLeft(2, '0')}:${parsed.minute.toString().padLeft(2, '0')}';
      }
    }
    if (trimmed.length >= 16 && trimmed.contains('T')) {
      return '${trimmed.substring(0, 10)} ${trimmed.substring(11, 16)}';
    }
    return trimmed;
  }

  static String txTypeLabel(String type) => switch (type) {
        'expense' => '普通支出',
        'income' => '普通收入',
        'transfer' => '账户转账',
        'merchant_topup' => '余额充值',
        'prepaid_purchase' => '预付消费',
        'refund' => '退款',
        'adjustment' => '余额校正',
        _ => type,
      };

  static String walletTypeLabel(String type) => switch (type) {
        'bank' => '银行卡',
        'bank_account' => '银行账户',
        'cash' => '现金',
        'wechat' => '微信',
        'alipay' => '支付宝',
        'wise' => 'Wise',
        'paypal' => 'PayPal',
        'crypto_exchange' => '交易所',
        'crypto_card' => 'U卡',
        'merchant_withdrawable' => '可提现余额账户',
        'merchant' => '不可提现余额账户',
        'custom' => '自定义钱包',
        _ => type,
      };

  static String quoteSourceLabel(String source) => switch (source) {
        'frankfurter' => '在线参考汇率',
        'fiat_peg' => '稳定币锚定汇率',
        'coingecko' => '加密行情汇率',
        'manual' => '手动汇率',
        'actual' => '实扣反算',
        _ => source,
      };

  static String pendingStatusLabel(String status) => switch (status) {
        'pending' => '待扣款',
        'settled' => '已扣款',
        'cancelled' => '已取消',
        _ => status,
      };

  static String scheduleFreqLabel(String freq, {int interval = 1}) =>
      switch (freq) {
        'daily' => '每天',
        'weekdays' => '工作日（周一至周五）',
        'weekly' => '每周指定日',
        'interval_days' => '每 $interval 天',
        'interval_weeks' => '每 $interval 周',
        'monthly' => interval > 1 ? '每 $interval 个月' : '每月',
        'yearly' => interval > 1 ? '每 $interval 年' : '每年',
        _ => freq,
      };

  static String scheduleModeLabel(String mode) => switch (mode) {
        'auto_post' => '自动入账',
        'pending_confirmation' => '生成待确认',
        'remind_only' => '仅提醒',
        _ => mode,
      };

  static String scheduleStatusLabel(String status) => switch (status) {
        'active' => '生效中',
        'paused' => '已暂停',
        'ended' => '已结束',
        'archived' => '已归档',
        _ => status,
      };

  static String occurrenceStatusLabel(String status) => switch (status) {
        'upcoming' => '即将到期',
        'due' => '今日到期',
        'pending' => '待确认',
        'reminder' => '待提醒',
        'posted' => '已入账',
        'matched' => '已匹配',
        'skipped' => '已跳过',
        _ => status,
      };

  static String subscriptionStatusLabel(String status) => switch (status) {
        'active' => '进行中',
        'trial' => '试用中',
        'paused' => '已暂停',
        'cancelled' => '已取消',
        'expired' => '已过期',
        _ => status,
      };

  /// Returns local UTC offset formatted as `+08:00` / `-05:00`.
  static String localOffset([DateTime? dt]) {
    final off = (dt ?? DateTime.now()).timeZoneOffset;
    final sign = off.isNegative ? '-' : '+';
    final abs = off.abs();
    final h = abs.inHours.toString().padLeft(2, '0');
    final m = (abs.inMinutes % 60).toString().padLeft(2, '0');
    return '$sign$h:$m';
  }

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
        'orderedAt' => '下单时间',
        'settledAt' => '实扣时间',
        'opening' => '期初余额',
        'openingDate' => '期初日期',
        'name' => '名称',
        'fee.money' => '手续费金额',
        'originalMoney' => '原币标价',
        'rate' => '汇率',
        _ => field,
      };

  static String friendlyError(Object error) {
    if (error is! LedgerException) return error.toString();
    final d = error.details;
    switch (error.code) {
      case 'WALLET_TYPE_CONFLICT':
        return '所选钱包类型与资金性质矛盾，请核对类型设置';
      case 'RATE_REQUIRED':
        return '暂无可用汇率，请输入实付人民币、手动汇率，或先保存为待扣款';
      case 'RATE_UNAVAILABLE':
        return '在线汇率暂不可用，可使用本地缓存、手动输入汇率或暂不折算';
      case 'PENDING_CLOSED':
        return '该笔待扣款已处理，列表已更新最新状态';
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
        return '${error.message}，已刷新最新版本请核对后再提交';
      case 'PREVIEW_EXPIRED':
        return '预览已过期或数据已变动，请重新预览确认金额';
      case 'CURSOR_STALE':
        return '列表数据有更新，正在重新加载第一页';
      case 'ACCOUNT_ARCHIVED':
        return '所选账户已归档，请更换为有效账户';
      case 'CATEGORY_ARCHIVED':
        return '所选分类已归档，请重新选择有效分类';
      case 'OCCURRENCE_ALREADY_POSTED':
        return '本期已经入账或匹配过交易，不能重复记账';
      case 'SUBSCRIPTION_MANAGED':
        return '该周期规则已由历史订阅数据托管，暂不支持在此修改';
      case 'TRANSACTION_MISMATCH':
        return '所选交易与本期计划不匹配（请核对类型、账本、账户或是否已绑定）';
      case 'IMPORT_FORMAT':
      case 'IMPORT_CHECKSUM':
        return '导入文件格式或校验和异常，请重新导出完整迁移包';
      case 'IMPORT_DEPENDENCY':
      case 'IMPORT_BALANCE':
        return '导入数据关联或余额核对不一致，已阻止提交';
      case 'IMPORT_CONFLICT':
        return '导入数据与本机已有记录存在主键冲突，请检查冲突明细';
      case 'FILE_EXISTS':
        return '目标文件已存在，请更换新文件名';
      case 'FILE_TOO_LARGE':
        return '文件或压缩包解压后超过 128 MiB 上限';
      case 'WRONG_PASSPHRASE':
        return '备份口令错误或设备密钥不匹配，请重新输入';
      case 'BACKUP_CORRUPTED':
        return '备份文件已损坏或版本不兼容，已保留当前账本';
      case 'WEBDAV_CONFIG':
        return '请先完整填写并保存 WebDAV 配置';
      case 'WEBDAV_ERROR':
        final st = d['status'];
        return st != null ? '${error.message}（HTTP $st）' : error.message;
      case 'STORAGE_ERROR':
        return '本机文件读写失败，请检查路径权限与剩余磁盘空间';
      case 'CATEGORY_KIND_MISMATCH':
        return '收支分类方向不匹配，请选择同方向分类';
      case 'PREPAID_ACCOUNT':
        return '涉及不可提现余额账户，不能与可提现余额账户混改';
      case 'PRIMARY_LEDGER_LOCKED':
        return '主账本不能解除关联或重复关联';
      case 'NOT_APPLICABLE':
      case 'NO_CHANGE':
        return error.message;
      case 'SYNC_UNAUTHORIZED':
        return '同步凭据无效或当前设备已被吊销，请重新绑定设备';
      case 'SYNC_OFFLINE':
        return '暂无法连接同步服务器，已保持本地离线记账，联网后可随时重试';
      case 'SYNC_REBUILD_REQUIRED':
        return '云端同步基线已更新，请在多端同步页重新对齐基线';
      case 'SYNC_CONFIG':
        return '尚未配置多端同步服务器';
      case 'SYNC_ERROR':
        return error.message;
      default:
        return error.message;
    }
  }
}

/// Curated icon & color palettes for wallets and categories.
class LedgerIcons {
  static const Map<String, IconData> walletIcons = {
    'bank': Icons.credit_card_rounded,
    'bank_account': Icons.account_balance_rounded,
    'card': Icons.credit_card_rounded,
    'cash': Icons.payments_rounded,
    'wechat': Icons.chat_bubble_rounded,
    'alipay': Icons.account_balance_wallet_rounded,
    'wise': Icons.public_rounded,
    'paypal': Icons.payment_rounded,
    'crypto_exchange': Icons.currency_exchange_rounded,
    'crypto_card': Icons.credit_score_rounded,
    'merchant_withdrawable': Icons.store_rounded,
    'merchant': Icons.storefront_rounded,
    'savings': Icons.savings_rounded,
    'custom': Icons.wallet_rounded,
  };

  /// Grouped icon library covering everyday personal finance categories (140 icons across 12 groups).
  static const List<({String group, List<({String key, String label, IconData icon})> items})>
      categoryIconGroups = [
    (
      group: '餐饮食品',
      items: [
        (key: 'cat_food', label: '餐饮', icon: Icons.restaurant_rounded),
        (key: 'breakfast', label: '早餐烘焙', icon: Icons.bakery_dining_rounded),
        (key: 'lunch', label: '正餐便当', icon: Icons.lunch_dining_rounded),
        (key: 'ramen', label: '面食简餐', icon: Icons.ramen_dining_rounded),
        (key: 'fastfood', label: '快餐小吃', icon: Icons.fastfood_rounded),
        (key: 'rice', label: '食品粮油', icon: Icons.rice_bowl_rounded),
        (key: 'snack', label: '零食点心', icon: Icons.cookie_rounded),
        (key: 'coffee', label: '咖啡饮品', icon: Icons.coffee_rounded),
        (key: 'tea', label: '奶茶果茶', icon: Icons.local_cafe_rounded),
        (key: 'icecream', label: '冷饮甜品', icon: Icons.icecream_rounded),
        (key: 'cake', label: '甜点蛋糕', icon: Icons.cake_rounded),
        (key: 'drink', label: '酒水聚餐', icon: Icons.local_bar_rounded),
        (key: 'grocery', label: '生鲜买菜', icon: Icons.local_grocery_store_rounded),
        (key: 'takeout', label: '外卖配送', icon: Icons.delivery_dining_rounded),
      ],
    ),
    (
      group: '交通出行',
      items: [
        (key: 'cat_travel', label: '公共交通', icon: Icons.directions_transit_rounded),
        (key: 'subway', label: '地铁', icon: Icons.subway_rounded),
        (key: 'bus', label: '公交大巴', icon: Icons.directions_bus_rounded),
        (key: 'taxi', label: '打车网约', icon: Icons.local_taxi_rounded),
        (key: 'car', label: '私家车', icon: Icons.directions_car_rounded),
        (key: 'carpool', label: '拼车顺风', icon: Icons.commute_rounded),
        (key: 'gas', label: '加油充电', icon: Icons.local_gas_station_rounded),
        (key: 'ev', label: '电车充电', icon: Icons.ev_station_rounded),
        (key: 'parking', label: '停车过路', icon: Icons.local_parking_rounded),
        (key: 'car_wash', label: '洗车保养', icon: Icons.local_car_wash_rounded),
        (key: 'bike', label: '骑行单车', icon: Icons.pedal_bike_rounded),
        (key: 'train', label: '高铁火车', icon: Icons.train_rounded),
        (key: 'flight', label: '机票航空', icon: Icons.flight_rounded),
      ],
    ),
    (
      group: '购物快递',
      items: [
        (key: 'shopping', label: '综合购物', icon: Icons.shopping_bag_rounded),
        (key: 'cart', label: '网购超市', icon: Icons.shopping_cart_rounded),
        (key: 'clothes', label: '服饰鞋包', icon: Icons.checkroom_rounded),
        (key: 'beauty', label: '美妆护肤', icon: Icons.face_retouching_natural_rounded),
        (key: 'watch', label: '配饰珠宝', icon: Icons.watch_rounded),
        (key: 'glasses', label: '眼镜箱包', icon: Icons.work_outline_rounded),
        (key: 'store', label: '便利百货', icon: Icons.storefront_rounded),
        (key: 'parcel', label: '物流运费', icon: Icons.local_shipping_rounded),
        (key: 'package', label: '快递包裹', icon: Icons.inventory_2_rounded),
      ],
    ),
    (
      group: '居家物业',
      items: [
        (key: 'home', label: '房租房贷', icon: Icons.home_rounded),
        (key: 'property', label: '物业管理', icon: Icons.apartment_rounded),
        (key: 'electric', label: '电费', icon: Icons.bolt_rounded),
        (key: 'water', label: '水费', icon: Icons.water_drop_rounded),
        (key: 'gas_bill', label: '燃气费', icon: Icons.local_fire_department_rounded),
        (key: 'heating', label: '暖气空调', icon: Icons.thermostat_rounded),
        (key: 'furniture', label: '家具家电', icon: Icons.chair_rounded),
        (key: 'kitchen', label: '厨卫日用', icon: Icons.kitchen_rounded),
        (key: 'cleaning', label: '日用家政', icon: Icons.cleaning_services_rounded),
        (key: 'laundry', label: '洗衣洗护', icon: Icons.local_laundry_service_rounded),
        (key: 'repair', label: '维修五金', icon: Icons.build_rounded),
        (key: 'plant', label: '绿植花草', icon: Icons.local_florist_rounded),
        (key: 'pet', label: '宠物', icon: Icons.pets_rounded),
      ],
    ),
    (
      group: '数码通讯',
      items: [
        (key: 'devices', label: '综合数码', icon: Icons.devices_rounded),
        (key: 'phone', label: '手机设备', icon: Icons.smartphone_rounded),
        (key: 'laptop', label: '电脑办公', icon: Icons.laptop_mac_rounded),
        (key: 'hardware', label: '硬件芯片', icon: Icons.memory_rounded),
        (key: 'keyboard', label: '外设键鼠', icon: Icons.keyboard_rounded),
        (key: 'cable', label: '配件线材', icon: Icons.usb_rounded),
        (key: 'camera', label: '摄影器材', icon: Icons.camera_alt_rounded),
        (key: 'wifi', label: '宽带网络', icon: Icons.wifi_rounded),
        (key: 'sim', label: '通讯流量', icon: Icons.sim_card_rounded),
        (key: 'call', label: '话费通话', icon: Icons.phone_in_talk_rounded),
      ],
    ),
    (
      group: '订阅云服务',
      items: [
        (key: 'subscription', label: '订阅会员', icon: Icons.subscriptions_rounded),
        (key: 'autorenew', label: '周期续费', icon: Icons.autorenew_rounded),
        (key: 'cat_service', label: '数字服务', icon: Icons.cloud_done_rounded),
        (key: 'ai', label: 'AI 模型', icon: Icons.auto_awesome_rounded),
        (key: 'bot', label: '智能助手', icon: Icons.smart_toy_rounded),
        (key: 'server', label: '服务器VPS', icon: Icons.dns_rounded),
        (key: 'domain', label: '域名网站', icon: Icons.language_rounded),
        (key: 'vpn', label: '网络代理', icon: Icons.vpn_key_rounded),
        (key: 'storage', label: '云盘存储', icon: Icons.cloud_upload_rounded),
        (key: 'tv', label: '视频会员', icon: Icons.live_tv_rounded),
        (key: 'music', label: '音乐播客', icon: Icons.headphones_rounded),
      ],
    ),
    (
      group: '娱乐兴趣',
      items: [
        (key: 'entertainment', label: '休闲娱乐', icon: Icons.celebration_rounded),
        (key: 'game', label: '游戏充值', icon: Icons.sports_esports_rounded),
        (key: 'movie', label: '电影院线', icon: Icons.movie_rounded),
        (key: 'theater', label: '演出脱口秀', icon: Icons.theater_comedy_rounded),
        (key: 'ktv', label: 'KTV演唱', icon: Icons.mic_rounded),
        (key: 'park', label: '游乐场馆', icon: Icons.attractions_rounded),
        (key: 'boardgame', label: '桌游棋牌', icon: Icons.casino_rounded),
        (key: 'toys', label: '手办潮玩', icon: Icons.toys_rounded),
        (key: 'art', label: '绘画手工', icon: Icons.palette_rounded),
        (key: 'piano', label: '乐器音乐', icon: Icons.piano_rounded),
        (key: 'camping', label: '户外露营', icon: Icons.forest_rounded),
      ],
    ),
    (
      group: '学习办公',
      items: [
        (key: 'school', label: '学习教育', icon: Icons.school_rounded),
        (key: 'book', label: '书籍阅读', icon: Icons.menu_book_rounded),
        (key: 'stationery', label: '文具资料', icon: Icons.edit_note_rounded),
        (key: 'exam', label: '考证报名', icon: Icons.workspace_premium_rounded),
        (key: 'print', label: '打印耗材', icon: Icons.print_rounded),
        (key: 'science', label: '软件工具', icon: Icons.terminal_rounded),
        (key: 'office', label: '办公协作', icon: Icons.business_center_rounded),
      ],
    ),
    (
      group: '医疗运动',
      items: [
        (key: 'health', label: '医疗看病', icon: Icons.medical_services_rounded),
        (key: 'pharmacy', label: '买药保健', icon: Icons.medication_rounded),
        (key: 'checkup', label: '体检心率', icon: Icons.monitor_heart_rounded),
        (key: 'vaccine', label: '疫苗注射', icon: Icons.vaccines_rounded),
        (key: 'eye', label: '眼科配镜', icon: Icons.visibility_rounded),
        (key: 'fitness', label: '健身运动', icon: Icons.fitness_center_rounded),
        (key: 'running', label: '跑步田径', icon: Icons.directions_run_rounded),
        (key: 'ball', label: '球类运动', icon: Icons.sports_basketball_rounded),
        (key: 'swim', label: '游泳水上', icon: Icons.pool_rounded),
        (key: 'hiking', label: '徒步登山', icon: Icons.hiking_rounded),
        (key: 'spa', label: '按摩理疗', icon: Icons.spa_rounded),
        (key: 'haircut', label: '理发造型', icon: Icons.content_cut_rounded),
      ],
    ),
    (
      group: '旅行人情',
      items: [
        (key: 'luggage', label: '旅行度假', icon: Icons.luggage_rounded),
        (key: 'hotel', label: '酒店民宿', icon: Icons.hotel_rounded),
        (key: 'ticket', label: '门票景区', icon: Icons.confirmation_number_rounded),
        (key: 'beach', label: '海岛游玩', icon: Icons.beach_access_rounded),
        (key: 'gift', label: '礼物送礼', icon: Icons.card_giftcard_rounded),
        (key: 'family', label: '孝敬家人', icon: Icons.family_restroom_rounded),
        (key: 'heart', label: '恋爱约会', icon: Icons.favorite_rounded),
        (key: 'baby', label: '母婴育儿', icon: Icons.child_care_rounded),
        (key: 'charity', label: '公益捐赠', icon: Icons.volunteer_activism_rounded),
      ],
    ),
    (
      group: '收入回血',
      items: [
        (key: 'cat_salary', label: '工资薪水', icon: Icons.work_rounded),
        (key: 'bonus', label: '奖金分红', icon: Icons.emoji_events_rounded),
        (key: 'parttime', label: '兼职副业', icon: Icons.handshake_rounded),
        (key: 'cat_income', label: '理财收益', icon: Icons.trending_up_rounded),
        (key: 'savings', label: '利息返现', icon: Icons.savings_rounded),
        (key: 'aa', label: 'AA分摊', icon: Icons.groups_rounded),
        (key: 'split', label: '平摊收款', icon: Icons.call_split_rounded),
        (key: 'sell', label: '二手出售', icon: Icons.sell_rounded),
        (key: 'recycle', label: '回收变现', icon: Icons.recycling_rounded),
        (key: 'reimburse', label: '报销回款', icon: Icons.request_quote_rounded),
        (key: 'expense_claim', label: '差旅核销', icon: Icons.fact_check_rounded),
        (key: 'rideshare_in', label: '拼车收款', icon: Icons.hail_rounded),
        (key: 'gift_money', label: '礼金红包', icon: Icons.redeem_rounded),
        (key: 'cash_in', label: '现金收款', icon: Icons.payments_rounded),
        (key: 'refund_in', label: '退款赔付', icon: Icons.assignment_return_rounded),
        (key: 'replay', label: '原路退回', icon: Icons.replay_rounded),
        (key: 'rent_in', label: '租金收入', icon: Icons.real_estate_agent_rounded),
        (key: 'subsidy', label: '补助津贴', icon: Icons.account_balance_wallet_rounded),
      ],
    ),
    (
      group: '金融其他',
      items: [
        (key: 'finance', label: '金融银行', icon: Icons.account_balance_rounded),
        (key: 'coin', label: '加密Coin', icon: Icons.currency_bitcoin_rounded),
        (key: 'token', label: '代币点数', icon: Icons.monetization_on_rounded),
        (key: 'stock', label: '股票基金', icon: Icons.candlestick_chart_rounded),
        (key: 'fx', label: '外币换汇', icon: Icons.currency_exchange_rounded),
        (key: 'credit', label: '信用卡分期', icon: Icons.credit_card_rounded),
        (key: 'insurance', label: '保险保障', icon: Icons.verified_user_rounded),
        (key: 'cat_topup', label: '余额充值', icon: Icons.add_card_rounded),
        (key: 'cat_fee', label: '手续费税费', icon: Icons.receipt_long_rounded),
        (key: 'fine', label: '政务罚款', icon: Icons.gavel_rounded),
        (key: 'cat_other', label: '其他分类', icon: Icons.category_rounded),
        (key: 'more', label: '综合杂项', icon: Icons.more_horiz_rounded),
      ],
    ),
  ];

  static final Map<String, IconData> categoryIcons = {
    for (final g in categoryIconGroups)
      for (final item in g.items) item.key: item.icon,
  };

  static const List<({String key, List<String> keywords})> _iconMatchRules = [
    // Income & recovery
    (key: 'aa', keywords: ['aa', 'a.a', '分摊', '平摊', '聚餐收']),
    (key: 'reimburse', keywords: ['报销', '核销', '差旅报']),
    (key: 'sell', keywords: ['出售', '闲鱼', '二手', '转卖', '回血', '卖出']),
    (key: 'carpool', keywords: ['拼车', '顺风车', '搭车']),
    (key: 'gift_money', keywords: ['礼金', '红包', '压岁', '份子', '人情收']),
    (key: 'refund_in', keywords: ['退款', '退货', '赔付', '返款', '退回']),
    (key: 'cat_salary', keywords: ['工资', '薪水', '发薪', '薪资', '月薪']),
    (key: 'bonus', keywords: ['奖金', '年终', '分红', '绩效', '提成']),
    (key: 'parttime', keywords: ['兼职', '副业', '外快', '私活', '稿费']),
    (key: 'cat_income', keywords: ['理财', '收益', '基金', '股息', '投资']),
    (key: 'savings', keywords: ['利息', '返现', '返利', '储蓄']),
    (key: 'rent_in', keywords: ['房租收', '租金收']),
    (key: 'subsidy', keywords: ['补助', '津贴', '补贴', '奖学金']),
    // Crypto, Finance, Subscription, Tech
    (key: 'coin', keywords: ['coin', '币', '加密', 'btc', 'eth', 'usdt', 'crypto', '虚拟币', '硬币', '代币']),
    (key: 'subscription', keywords: ['订阅', '会员', '包月', '续费', 'vip', 'pro', 'plus']),
    (key: 'ai', keywords: ['ai', 'gpt', 'claude', 'gemini', 'deepseek', '模型', 'api']),
    (key: 'server', keywords: ['vps', '服务器', '云主机', 'nas']),
    (key: 'vpn', keywords: ['代理', 'vpn', '机场', '梯子', '节点']),
    (key: 'finance', keywords: ['金融', '银行', '证券', '借贷', '贷款']),
    (key: 'stock', keywords: ['股票', '期货', 'k线']),
    (key: 'fx', keywords: ['换汇', '外汇', '汇率']),
    (key: 'insurance', keywords: ['保险', '医保', '社保', '车险']),
    (key: 'cat_fee', keywords: ['手续费', '税', '服务费', '滞纳金']),
    (key: 'cat_topup', keywords: ['充值', '储值']),
    // Comms, Digital, Entertainment
    (key: 'sim', keywords: ['通讯', '话费', '流量', '电话', '手机卡', '通信', '电信', '联通', '移动']),
    (key: 'wifi', keywords: ['宽带', '网费', 'wifi']),
    (key: 'devices', keywords: ['数码', '电子', '3c', '硬件', '外设']),
    (key: 'phone', keywords: ['手机', 'iphone']),
    (key: 'laptop', keywords: ['电脑', 'pc', 'mac', '笔记本', '平板']),
    (key: 'camera', keywords: ['摄影', '相机', '镜头']),
    (key: 'game', keywords: ['游戏', 'steam', '氪金', '点卡', 'switch', 'ps5']),
    (key: 'entertainment', keywords: ['娱乐', '休闲', '玩乐', '聚会', '夜生活']),
    (key: 'movie', keywords: ['电影', '影院', '观影']),
    (key: 'music', keywords: ['音乐', '歌', '耳机', '播客']),
    (key: 'tv', keywords: ['视频', '影视', '爱奇艺', 'b站', 'netflix', 'youtube']),
    (key: 'toys', keywords: ['手办', '潮玩', '盲盒', '周边', '二次元']),
    // Food & groceries
    (key: 'breakfast', keywords: ['早餐', '早饭', '早点', '烘焙', '面包']),
    (key: 'coffee', keywords: ['咖啡', '瑞幸', '星巴克']),
    (key: 'tea', keywords: ['奶茶', '果茶', '饮品', '饮料', '茶']),
    (key: 'snack', keywords: ['零食', '点心', '水果', '甜品', '小吃']),
    (key: 'rice', keywords: ['食品', '粮油', '食材', '干货']),
    (key: 'grocery', keywords: ['买菜', '生鲜', '超市', '菜场']),
    (key: 'takeout', keywords: ['外卖', '美团', '饿了么']),
    (key: 'drink', keywords: ['酒', '聚餐', '夜宵', '烧烤', '火锅']),
    (key: 'cat_food', keywords: ['餐饮', '吃饭', '午餐', '晚餐', '食堂', '美食', '饭']),
    // Transport & travel
    (key: 'car', keywords: ['汽车', '私家车', '爱车', '养车', '车']),
    (key: 'gas', keywords: ['加油', '油费', '充电']),
    (key: 'parking', keywords: ['停车', '高速', '过路']),
    (key: 'taxi', keywords: ['打车', '滴滴', '出租']),
    (key: 'subway', keywords: ['地铁', '轻轨']),
    (key: 'train', keywords: ['高铁', '火车', '动车', '铁路']),
    (key: 'flight', keywords: ['机票', '飞机', '航空']),
    (key: 'bike', keywords: ['骑行', '单车', '自行车', '电动']),
    (key: 'cat_travel', keywords: ['交通', '出行', '公交', '通勤']),
    (key: 'luggage', keywords: ['旅行', '旅游', '度假', '出游']),
    (key: 'hotel', keywords: ['酒店', '住宿', '民宿', '宾馆']),
    (key: 'ticket', keywords: ['门票', '景区', '景点']),
    // Shopping, Delivery, Home
    (key: 'package', keywords: ['快递', '邮寄', '寄件', '顺丰', '包裹', '运费']),
    (key: 'clothes', keywords: ['服饰', '衣服', '鞋', '包', '穿搭', '服装']),
    (key: 'beauty', keywords: ['美妆', '护肤', '化妆', '个护']),
    (key: 'shopping', keywords: ['购物', '网购', '淘宝', '京东', '拼多多', '百货']),
    (key: 'cleaning', keywords: ['日用', '家居', '生活用品', '家政', '清洁']),
    (key: 'home', keywords: ['房租', '房贷', '住房', '租房']),
    (key: 'property', keywords: ['物业', '小区']),
    (key: 'electric', keywords: ['电费', '电力']),
    (key: 'water', keywords: ['水费', '水电']),
    (key: 'gas_bill', keywords: ['燃气', '煤气', '天然气']),
    (key: 'repair', keywords: ['维修', '修理', '五金', '售后', '安装']),
    (key: 'furniture', keywords: ['家具', '家电', '装修']),
    (key: 'pet', keywords: ['宠物', '猫', '狗']),
    // Study, Health, Sports, Social
    (key: 'book', keywords: ['书籍', '书', '图书', '阅读', '电子书']),
    (key: 'school', keywords: ['学习', '教育', '课程', '培训', '学费', '网课']),
    (key: 'stationery', keywords: ['文具', '资料', '办公']),
    (key: 'health', keywords: ['医疗', '看病', '医院', '挂号', '诊所', '健康']),
    (key: 'pharmacy', keywords: ['买药', '药', '保健']),
    (key: 'fitness', keywords: ['运动', '健身', '体育', '锻炼', '瑜伽']),
    (key: 'haircut', keywords: ['理发', '美发', '剪头']),
    (key: 'gift', keywords: ['礼物', '送礼', '人情', '社交']),
    (key: 'family', keywords: ['家人', '父母', '孝敬', '家庭']),
    (key: 'heart', keywords: ['恋爱', '约会', '情侣']),
    (key: 'baby', keywords: ['母婴', '育儿', '宝宝', '孩子']),
    (key: 'cat_other', keywords: ['其他', '其它', '杂项']),
  ];

  /// Suggests the best matching icon key for a category name (returns null if no keyword matches).
  static String? suggestCategoryIconKey(String? name, String kind) {
    if (name == null) return null;
    final clean = name.trim().toLowerCase();
    if (clean.isEmpty) return null;
    // Direct exact match against item labels first.
    for (final g in categoryIconGroups) {
      for (final item in g.items) {
        if (item.label.toLowerCase() == clean || item.key.toLowerCase() == clean) {
          return item.key;
        }
      }
    }
    for (final rule in _iconMatchRules) {
      for (final kw in rule.keywords) {
        if (clean.contains(kw)) {
          return rule.key;
        }
      }
    }
    return null;
  }

  /// Searches all icons across all groups by Chinese label, English key, group name or keywords.
  static List<({String group, String key, String label, IconData icon})>
      searchCategoryIcons(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return const [];
    final matchedKeys = <String>{};
    for (final rule in _iconMatchRules) {
      if (rule.keywords.any((kw) => kw.contains(q) || q.contains(kw))) {
        matchedKeys.add(rule.key);
      }
    }
    final out = <({String group, String key, String label, IconData icon})>[];
    for (final g in categoryIconGroups) {
      final groupMatch = g.group.toLowerCase().contains(q);
      for (final it in g.items) {
        if (groupMatch ||
            it.label.toLowerCase().contains(q) ||
            it.key.toLowerCase().contains(q) ||
            matchedKeys.contains(it.key)) {
          out.add((group: g.group, key: it.key, label: it.label, icon: it.icon));
        }
      }
    }
    return out;
  }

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
    Color(0xFFEA580C),
    Color(0xFF0D9488),
    Color(0xFF475569),
  ];

  static IconData forWallet(String? icon, String type) {
    if (icon != null && walletIcons.containsKey(icon)) {
      return walletIcons[icon]!;
    }
    return walletIcons[type] ?? Icons.account_balance_wallet_rounded;
  }

  static IconData forCategory(
    String? icon,
    String id,
    String kind, {
    String? name,
  }) {
    if (icon != null && categoryIcons.containsKey(icon)) {
      return categoryIcons[icon]!;
    }
    if (categoryIcons.containsKey(id)) {
      return categoryIcons[id]!;
    }
    final suggested = suggestCategoryIconKey(name, kind);
    if (suggested != null && categoryIcons.containsKey(suggested)) {
      return categoryIcons[suggested]!;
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
