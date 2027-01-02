import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../utils/pinyin_search.dart';

class BrandIconSpec {
  final String id;
  final String label;
  final String group; // 支付渠道 | 国内银行 | 余额储值 | 通用
  final String colorHex;
  final String? svgAsset;
  final IconData? fallbackIcon;
  final String keywords;

  const BrandIconSpec({
    required this.id,
    required this.label,
    required this.group,
    required this.colorHex,
    this.svgAsset,
    this.fallbackIcon,
    required this.keywords,
  });

  bool matches(String q) {
    if (q.isEmpty) return true;
    final lower = q.toLowerCase();
    return id.toLowerCase().contains(lower) ||
        label.toLowerCase().contains(lower) ||
        keywords.toLowerCase().contains(lower) ||
        PinyinSearch.matches(label, q);
  }
}

/// Unified minimalist app-style icon catalog backed by standard open-source local SVGs
/// (Simple Icons + Chinese bank emblems) tinted uniformly to match the app's design system.
class BrandIconCatalog {
  BrandIconCatalog._();

  static const String _assetPrefix = 'assets/icons/brands/';

  static const List<String> groups = ['全部', '支付渠道', '国内银行', '港澳银行', '余额储值', '通用'];

  static const List<BrandIconSpec> items = [
    // 支付渠道 & 跨境
    BrandIconSpec(
      id: 'wechat',
      label: '微信支付',
      group: '支付渠道',
      colorHex: '#16A34A',
      svgAsset: '${_assetPrefix}wechat.svg',
      keywords: 'weixin wechat 微信 零钱',
    ),
    BrandIconSpec(
      id: 'alipay',
      label: '支付宝',
      group: '支付渠道',
      colorHex: '#0284C7',
      svgAsset: '${_assetPrefix}alipay.svg',
      keywords: 'zhifubao alipay 支付宝 余额宝',
    ),
    BrandIconSpec(
      id: 'unionpay',
      label: '云闪付',
      group: '支付渠道',
      colorHex: '#DC2626',
      svgAsset: '${_assetPrefix}unionpay.svg',
      keywords: 'yunshanfu unionpay 银联 云闪付',
    ),
    BrandIconSpec(
      id: 'apple_pay',
      label: 'Apple Pay',
      group: '支付渠道',
      colorHex: '#1E293B',
      svgAsset: '${_assetPrefix}apple_pay.svg',
      keywords: 'apple pay 苹果支付 iphone',
    ),
    BrandIconSpec(
      id: 'google_pay',
      label: 'Google Pay',
      group: '支付渠道',
      colorHex: '#2563EB',
      svgAsset: '${_assetPrefix}google_pay.svg',
      keywords: 'google pay 谷歌支付 gpay',
    ),
    BrandIconSpec(
      id: 'wise',
      label: 'Wise',
      group: '支付渠道',
      colorHex: '#0D9488',
      svgAsset: '${_assetPrefix}wise.svg',
      keywords: 'wise transferwise 跨境 汇款',
    ),
    BrandIconSpec(
      id: 'paypal',
      label: 'PayPal',
      group: '支付渠道',
      colorHex: '#1D4ED8',
      svgAsset: '${_assetPrefix}paypal.svg',
      keywords: 'paypal 贝宝 外币',
    ),
    BrandIconSpec(
      id: 'link',
      label: 'Link',
      group: '支付渠道',
      colorHex: '#00B860',
      svgAsset: '${_assetPrefix}link.svg',
      keywords: 'link stripe 快捷支付',
    ),
    BrandIconSpec(
      id: 'stripe',
      label: 'Stripe',
      group: '支付渠道',
      colorHex: '#4F46E5',
      svgAsset: '${_assetPrefix}stripe.svg',
      keywords: 'stripe 支付 跨境',
    ),
    BrandIconSpec(
      id: 'visa',
      label: 'Visa',
      group: '支付渠道',
      colorHex: '#1E40AF',
      svgAsset: '${_assetPrefix}visa.svg',
      keywords: 'visa 维萨 信用卡 外币卡',
    ),
    BrandIconSpec(
      id: 'mastercard',
      label: 'Mastercard',
      group: '支付渠道',
      colorHex: '#EA580C',
      svgAsset: '${_assetPrefix}mastercard.svg',
      keywords: 'mastercard 万事达 信用卡',
    ),
    BrandIconSpec(
      id: 'meituan',
      label: '美团支付',
      group: '支付渠道',
      colorHex: '#D97706',
      svgAsset: '${_assetPrefix}meituan.svg',
      keywords: 'meituan 美团 外卖',
    ),
    BrandIconSpec(
      id: 'jd',
      label: '京东支付',
      group: '支付渠道',
      colorHex: '#DC2626',
      svgAsset: '${_assetPrefix}jd.svg',
      keywords: 'jd 京东 白条',
    ),
    BrandIconSpec(
      id: 'ucard',
      label: 'U卡',
      group: '支付渠道',
      colorHex: '#0EA5E9',
      fallbackIcon: Icons.credit_score_rounded,
      keywords: 'ucard u卡 加密卡 虚拟卡 redotpay pokepay dupay kast onekey bybit card bitget card',
    ),
    BrandIconSpec(
      id: 'binance',
      label: '币安 Binance',
      group: '支付渠道',
      colorHex: '#D97706',
      fallbackIcon: Icons.currency_exchange_rounded,
      keywords: 'binance 币安 bnb 交易所',
    ),
    BrandIconSpec(
      id: 'okx',
      label: '欧易 OKX',
      group: '支付渠道',
      colorHex: '#1E293B',
      fallbackIcon: Icons.currency_exchange_rounded,
      keywords: 'okx okex 欧易 交易所',
    ),
    BrandIconSpec(
      id: 'bybit',
      label: 'Bybit',
      group: '支付渠道',
      colorHex: '#EA580C',
      fallbackIcon: Icons.currency_exchange_rounded,
      keywords: 'bybit 交易所',
    ),
    BrandIconSpec(
      id: 'bitget',
      label: 'Bitget',
      group: '支付渠道',
      colorHex: '#0D9488',
      fallbackIcon: Icons.currency_exchange_rounded,
      keywords: 'bitget 交易所',
    ),
    BrandIconSpec(
      id: 'coinbase',
      label: 'Coinbase',
      group: '支付渠道',
      colorHex: '#2563EB',
      fallbackIcon: Icons.currency_exchange_rounded,
      keywords: 'coinbase 交易所',
    ),
    BrandIconSpec(
      id: 'kraken',
      label: 'Kraken',
      group: '支付渠道',
      colorHex: '#7C3AED',
      fallbackIcon: Icons.currency_exchange_rounded,
      keywords: 'kraken 海妖 交易所',
    ),

    // 国内主流银行
    BrandIconSpec(
      id: 'cmb',
      label: '招商银行',
      group: '国内银行',
      colorHex: '#DC2626',
      svgAsset: '${_assetPrefix}cmb.svg',
      keywords: 'cmb zhaoshang 招行 招商银行',
    ),
    BrandIconSpec(
      id: 'icbc',
      label: '工商银行',
      group: '国内银行',
      colorHex: '#B91C1C',
      svgAsset: '${_assetPrefix}icbc.svg',
      keywords: 'icbc gongshang 工行 工商银行 宇宙行',
    ),
    BrandIconSpec(
      id: 'ccb',
      label: '建设银行',
      group: '国内银行',
      colorHex: '#1D4ED8',
      svgAsset: '${_assetPrefix}ccb.svg',
      keywords: 'ccb jianshe 建行 建设银行',
    ),
    BrandIconSpec(
      id: 'abc',
      label: '农业银行',
      group: '国内银行',
      colorHex: '#0F766E',
      svgAsset: '${_assetPrefix}abc.svg',
      keywords: 'abc nongye 农行 农业银行',
    ),
    BrandIconSpec(
      id: 'boc',
      label: '中国银行',
      group: '国内银行',
      colorHex: '#991B1B',
      svgAsset: '${_assetPrefix}boc.svg',
      keywords: 'boc zhonghang 中行 中国银行',
    ),
    BrandIconSpec(
      id: 'bocom',
      label: '交通银行',
      group: '国内银行',
      colorHex: '#1E3A8A',
      svgAsset: '${_assetPrefix}bocom.svg',
      keywords: 'bocom jiaotong 交行 交通银行',
    ),
    BrandIconSpec(
      id: 'psbc',
      label: '邮储银行',
      group: '国内银行',
      colorHex: '#15803D',
      svgAsset: '${_assetPrefix}psbc.svg',
      keywords: 'psbc youchu 邮储 邮政银行',
    ),
    BrandIconSpec(
      id: 'citic',
      label: '中信银行',
      group: '国内银行',
      colorHex: '#DC2626',
      svgAsset: '${_assetPrefix}citic.svg',
      keywords: 'citic zhongxin 中信银行',
    ),
    BrandIconSpec(
      id: 'spdb',
      label: '浦发银行',
      group: '国内银行',
      colorHex: '#1D4ED8',
      svgAsset: '${_assetPrefix}spdb.svg',
      keywords: 'spdb pufa 浦发银行',
    ),
    BrandIconSpec(
      id: 'cib',
      label: '兴业银行',
      group: '国内银行',
      colorHex: '#0369A1',
      svgAsset: '${_assetPrefix}cib.svg',
      keywords: 'cib xingye 兴业银行',
    ),
    BrandIconSpec(
      id: 'cmbc',
      label: '民生银行',
      group: '国内银行',
      colorHex: '#0D9488',
      svgAsset: '${_assetPrefix}cmbc.svg',
      keywords: 'cmbc minsheng 民生银行',
    ),
    BrandIconSpec(
      id: 'ceb',
      label: '光大银行',
      group: '国内银行',
      colorHex: '#7C3AED',
      svgAsset: '${_assetPrefix}ceb.svg',
      keywords: 'ceb guangda 光大银行',
    ),
    BrandIconSpec(
      id: 'pab',
      label: '平安银行',
      group: '国内银行',
      colorHex: '#EA580C',
      svgAsset: '${_assetPrefix}pab.svg',
      keywords: 'pab pingan 平安银行',
    ),
    BrandIconSpec(
      id: 'cgb',
      label: '广发银行',
      group: '国内银行',
      colorHex: '#B91C1C',
      svgAsset: '${_assetPrefix}cgb.svg',
      keywords: 'cgb guangfa 广发银行',
    ),

    // 港澳银行
    BrandIconSpec(
      id: 'hsbc',
      label: '汇丰银行',
      group: '港澳银行',
      colorHex: '#DC2626',
      svgAsset: '${_assetPrefix}hsbc.svg',
      keywords: 'hsbc huifeng 汇丰 港卡 香港汇丰',
    ),
    BrandIconSpec(
      id: 'bochk',
      label: '中银香港',
      group: '港澳银行',
      colorHex: '#B91C1C',
      svgAsset: '${_assetPrefix}boc.svg',
      keywords: 'bochk bocmacau 中银香港 中银澳门 港卡',
    ),
    BrandIconSpec(
      id: 'hangseng',
      label: '恒生银行',
      group: '港澳银行',
      colorHex: '#0F766E',
      svgAsset: '${_assetPrefix}hangseng.svg',
      keywords: 'hangseng hase 恒生银行 港卡',
    ),
    BrandIconSpec(
      id: 'sc',
      label: '渣打银行',
      group: '港澳银行',
      colorHex: '#0284C7',
      svgAsset: '${_assetPrefix}sc.svg',
      keywords: 'sc standard chartered zhada 渣打银行 港卡',
    ),
    BrandIconSpec(
      id: 'bea',
      label: '东亚银行',
      group: '港澳银行',
      colorHex: '#DC2626',
      svgAsset: '${_assetPrefix}bea.svg',
      keywords: 'bea east asia dongya 东亚银行 港卡',
    ),
    BrandIconSpec(
      id: 'citibank',
      label: '花旗银行',
      group: '港澳银行',
      colorHex: '#1D4ED8',
      svgAsset: '${_assetPrefix}citibank.svg',
      keywords: 'citi citibank huaqi 花旗银行 港卡',
    ),
    BrandIconSpec(
      id: 'dbs',
      label: '星展银行',
      group: '港澳银行',
      colorHex: '#DC2626',
      svgAsset: '${_assetPrefix}dbs.svg',
      keywords: 'dbs xingzhan 星展银行 香港 新加坡',
    ),
    BrandIconSpec(
      id: 'dahsing',
      label: '大新银行',
      group: '港澳银行',
      colorHex: '#9D174D',
      svgAsset: '${_assetPrefix}dahsing.svg',
      keywords: 'dahsing daxin 大新银行 港卡',
    ),
    BrandIconSpec(
      id: 'ocbc_hk',
      label: '华侨银行',
      group: '港澳银行',
      colorHex: '#DC2626',
      svgAsset: '${_assetPrefix}ocbc_hk.svg',
      keywords: 'ocbc 华侨银行 华侨永亨 港卡',
    ),
    BrandIconSpec(
      id: 'ncb',
      label: '南洋商业银行',
      group: '港澳银行',
      colorHex: '#B91C1C',
      svgAsset: '${_assetPrefix}ncb.svg',
      keywords: 'ncb nanyang 南洋商业银行 港卡',
    ),
    BrandIconSpec(
      id: 'cncbi',
      label: '中信银行国际',
      group: '港澳银行',
      colorHex: '#DC2626',
      svgAsset: '${_assetPrefix}cncbi.svg',
      keywords: 'cncbi 信银国际 中信银行国际 港卡',
    ),
    BrandIconSpec(
      id: 'cmb_winglung',
      label: '招商永隆',
      group: '港澳银行',
      colorHex: '#DC2626',
      svgAsset: '${_assetPrefix}cmb.svg',
      keywords: 'winglung 永隆 招商永隆 港卡',
    ),
    BrandIconSpec(
      id: 'icbc_asia',
      label: '工银亚洲',
      group: '港澳银行',
      colorHex: '#B91C1C',
      svgAsset: '${_assetPrefix}icbc.svg',
      keywords: 'icbc asia macau 工银亚洲 工银澳门 港卡',
    ),
    BrandIconSpec(
      id: 'welab',
      label: '汇立银行',
      group: '港澳银行',
      colorHex: '#2563EB',
      svgAsset: '${_assetPrefix}welab.svg',
      keywords: 'welab 汇立银行 虚拟银行 港卡',
    ),
    BrandIconSpec(
      id: 'bcm',
      label: '澳门商业银行',
      group: '港澳银行',
      colorHex: '#0F766E',
      svgAsset: '${_assetPrefix}bcm.svg',
      keywords: 'bcm macau 澳门商业银行 澳门',
    ),

    // 余额储值
    BrandIconSpec(
      id: 'app_store',
      label: 'App Store',
      group: '余额储值',
      colorHex: '#2563EB',
      svgAsset: '${_assetPrefix}app_store.svg',
      keywords: 'app store apple id 土区 美区 日区 苹果余额',
    ),
    BrandIconSpec(
      id: 'google_play',
      label: 'Google Play',
      group: '余额储值',
      colorHex: '#16A34A',
      svgAsset: '${_assetPrefix}google_play.svg',
      keywords: 'google play 谷歌商店 礼品卡',
    ),
    BrandIconSpec(
      id: 'steam',
      label: 'Steam',
      group: '余额储值',
      colorHex: '#1E3A8A',
      svgAsset: '${_assetPrefix}steam.svg',
      keywords: 'steam 游戏 余额 蒸汽',
    ),
    BrandIconSpec(
      id: 'nintendo',
      label: 'Nintendo',
      group: '余额储值',
      colorHex: '#DC2626',
      svgAsset: '${_assetPrefix}nintendo.svg',
      keywords: 'nintendo switch 任天堂 eshop',
    ),
    BrandIconSpec(
      id: 'playstation',
      label: 'PlayStation',
      group: '余额储值',
      colorHex: '#1D4ED8',
      svgAsset: '${_assetPrefix}playstation.svg',
      keywords: 'ps4 ps5 psn playstation 索尼',
    ),
    BrandIconSpec(
      id: 'transit',
      label: '交通卡',
      group: '余额储值',
      colorHex: '#0284C7',
      fallbackIcon: Icons.directions_subway_rounded,
      keywords: 'transit bus metro 交通卡 公交卡 地铁卡 一卡通 suica',
    ),
    BrandIconSpec(
      id: 'coffee',
      label: '咖啡储值',
      group: '余额储值',
      colorHex: '#92400E',
      fallbackIcon: Icons.coffee_rounded,
      keywords: 'coffee starbucks luckin 咖啡 星巴克 瑞幸',
    ),
    BrandIconSpec(
      id: 'food_card',
      label: '餐饮储值',
      group: '余额储值',
      colorHex: '#EA580C',
      fallbackIcon: Icons.restaurant_rounded,
      keywords: 'restaurant food 餐饮 饭卡 食堂 馄饨 会员卡',
    ),
    BrandIconSpec(
      id: 'gift_card',
      label: '礼品卡',
      group: '余额储值',
      colorHex: '#7C3AED',
      fallbackIcon: Icons.card_giftcard_rounded,
      keywords: 'gift card 礼品卡 购物卡 京东e卡 亚马逊 amazon',
    ),
    BrandIconSpec(
      id: 'telecom',
      label: '通讯话费',
      group: '余额储值',
      colorHex: '#0284C7',
      fallbackIcon: Icons.cell_tower_rounded,
      keywords:
          'telecom carrier mobile sim esim 通讯 话费 运营商 手机卡 流量 移动 联通 电信 广电 中国移动 中国联通 中国电信 att t-mobile verizon vodafone giffgaff orange o2 softbank docomo singtel airalo',
    ),
    BrandIconSpec(
      id: 'vps',
      label: 'VPS 云服',
      group: '余额储值',
      colorHex: '#4F46E5',
      fallbackIcon: Icons.dns_rounded,
      keywords:
          'vps server cloud host 服务器 云主机 云服 云服务 搬瓦工 bandwagon dmit racknerd vultr hetzner digitalocean linode akamai ovh aws gcp azure oracle 阿里云 腾讯云 华为云 fly railway vercel',
    ),
    BrandIconSpec(
      id: 'domain',
      label: '域名服务',
      group: '余额储值',
      colorHex: '#0D9488',
      fallbackIcon: Icons.language_rounded,
      keywords:
          'domain dns registrar 域名 域名商 cloudflare namecheap godaddy porkbun namesilo spaceship gandi dynadot squarespace 万网',
    ),
    BrandIconSpec(
      id: 'ai_service',
      label: 'AI 服务',
      group: '余额储值',
      colorHex: '#7C3AED',
      fallbackIcon: Icons.auto_awesome_rounded,
      keywords:
          'ai llm gpt api openai chatgpt claude anthropic gemini deepseek grok xai perplexity openrouter cursor copilot midjourney kimi 智谱 硅基流动 poe',
    ),

    // 通用
    BrandIconSpec(
      id: 'bank',
      label: '银行卡',
      group: '通用',
      colorHex: '#0F766E',
      fallbackIcon: Icons.credit_card_rounded,
      keywords: 'bank card 银行卡 借记卡 信用卡',
    ),
    BrandIconSpec(
      id: 'bank_account',
      label: '银行账户',
      group: '通用',
      colorHex: '#0284C7',
      fallbackIcon: Icons.account_balance_rounded,
      keywords: 'bank account iban 银行账户 活期',
    ),
    BrandIconSpec(
      id: 'cash',
      label: '现金',
      group: '通用',
      colorHex: '#16A34A',
      fallbackIcon: Icons.payments_outlined,
      keywords: 'cash 现金 零花钱',
    ),
    BrandIconSpec(
      id: 'crypto_exchange',
      label: '交易所',
      group: '通用',
      colorHex: '#D97706',
      fallbackIcon: Icons.currency_exchange_rounded,
      keywords: 'exchange crypto 交易所 加密 数字货币',
    ),
    BrandIconSpec(
      id: 'crypto_card',
      label: 'U卡',
      group: '通用',
      colorHex: '#0EA5E9',
      fallbackIcon: Icons.credit_score_rounded,
      keywords: 'ucard crypto card u卡 加密卡',
    ),
    BrandIconSpec(
      id: 'merchant',
      label: '余额账户',
      group: '通用',
      colorHex: '#4F46E5',
      fallbackIcon: Icons.storefront_rounded,
      keywords: 'merchant 余额 储值 会员卡',
    ),
    BrandIconSpec(
      id: 'custom',
      label: '自定义钱包',
      group: '通用',
      colorHex: '#475569',
      fallbackIcon: Icons.account_balance_wallet_rounded,
      keywords: 'wallet custom 钱包 账户',
    ),
  ];

  static final Map<String, BrandIconSpec> _byId = {
    for (final item in items) item.id: item,
  };

  static BrandIconSpec? byId(String? id) => id == null ? null : _byId[id];

  static final RegExp _asciiTokenRe = RegExp(r'^[a-z0-9\-]+$');

  static bool _matchesKeyword(String lower, String kw) {
    if (kw.length < 2) return false;
    if (_asciiTokenRe.hasMatch(kw)) {
      return RegExp(
        '(^|[^a-z0-9])${RegExp.escape(kw)}(\$|[^a-z0-9])',
      ).hasMatch(lower);
    }
    return lower.contains(kw);
  }

  static String? suggestIconForName(String name) {
    final lower = name.trim().toLowerCase();
    if (lower.isEmpty) return null;
    for (final item in items) {
      if (item.group == '通用') continue;
      for (final kw in item.keywords.split(' ')) {
        if (_matchesKeyword(lower, kw)) {
          return item.id;
        }
      }
      if (lower.contains(item.label.toLowerCase())) return item.id;
    }
    return null;
  }
}

/// Renders a crisp open-source monochrome SVG (tinted uniformly to the app palette)
/// or Material fallback icon for wallets & payment channels.
class BrandIcon extends StatelessWidget {
  final String? iconKey;
  final String? fallbackType;
  final Color? color;
  final double size;

  const BrandIcon({
    super.key,
    this.iconKey,
    this.fallbackType,
    this.color,
    this.size = 21,
  });

  @override
  Widget build(BuildContext context) {
    final key = (iconKey != null && iconKey!.isNotEmpty)
        ? iconKey!
        : (fallbackType ?? 'custom');
    final spec = BrandIconCatalog.byId(key);
    final tint = color ??
        (spec != null
            ? LedgerIcons.parseColor(spec.colorHex)
            : Theme.of(context).colorScheme.primary);

    if (spec?.svgAsset != null) {
      return SvgPicture.asset(
        spec!.svgAsset!,
        width: size,
        height: size,
        fit: BoxFit.contain,
        colorFilter: ColorFilter.mode(tint, BlendMode.srcIn),
      );
    }

    if (spec?.fallbackIcon != null) {
      return Icon(spec!.fallbackIcon, color: tint, size: size);
    }

    return Icon(
      LedgerIcons.forWallet(iconKey, fallbackType ?? 'custom'),
      color: tint,
      size: size,
    );
  }
}

/// Compact categorized icon selector for Wallets & Payment Channels.
class BrandIconPicker extends StatefulWidget {
  final String selectedKey;
  final ValueChanged<BrandIconSpec> onSelected;
  final String initialGroup;

  const BrandIconPicker({
    super.key,
    required this.selectedKey,
    required this.onSelected,
    this.initialGroup = '全部',
  });

  @override
  State<BrandIconPicker> createState() => _BrandIconPickerState();
}

class _BrandIconPickerState extends State<BrandIconPicker> {
  late String _group;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _group = widget.initialGroup;
  }

  @override
  Widget build(BuildContext context) {
    final lc = context.ledgerColors;
    final cs = Theme.of(context).colorScheme;
    final filtered = BrandIconCatalog.items.where((it) {
      if (_query.isEmpty && _group != '全部' && it.group != _group) {
        return false;
      }
      return it.matches(_query);
    }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          onChanged: (v) => setState(() => _query = v.trim()),
          decoration: const InputDecoration(
            hintText: '搜索图标，如 招行 / 微信 / Wise / Steam / App Store...',
            prefixIcon: Icon(Icons.search_rounded, size: 18),
            isDense: true,
          ),
        ),
        const SizedBox(height: 8),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final g in BrandIconCatalog.groups) ...[
                ChoiceChip(
                  label: Text(g, style: const TextStyle(fontSize: 12)),
                  selected: _group == g,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) => setState(() => _group = g),
                ),
                const SizedBox(width: 6),
              ],
            ],
          ),
        ),
        const SizedBox(height: 8),
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 196),
          child: GridView.builder(
            shrinkWrap: true,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 4,
              mainAxisSpacing: 6,
              crossAxisSpacing: 6,
              childAspectRatio: 1.08,
            ),
            itemCount: filtered.length,
            itemBuilder: (_, i) {
              final spec = filtered[i];
              final sel = spec.id == widget.selectedKey;
              final accent = LedgerIcons.parseColor(spec.colorHex);
              return InkWell(
                borderRadius: BorderRadius.circular(11),
                onTap: () => widget.onSelected(spec),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                  decoration: BoxDecoration(
                    color: sel
                        ? cs.primary.withValues(alpha: 0.12)
                        : lc.surfaceSubtle,
                    borderRadius: BorderRadius.circular(11),
                    border: Border.all(
                      color: sel ? cs.primary : lc.borderSubtle,
                      width: sel ? 1.5 : 1,
                    ),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      BrandIcon(
                        iconKey: spec.id,
                        color: accent,
                        size: 22,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        spec.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: sel ? FontWeight.w700 : FontWeight.w500,
                          color: sel ? cs.primary : lc.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
