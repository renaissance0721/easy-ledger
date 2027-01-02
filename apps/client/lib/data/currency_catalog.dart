import '../utils/pinyin_search.dart';

/// Built-in ISO-4217 world currency catalog for 1-tap currency search & add.
class PresetCurrency {
  final String code;
  final String name;
  final String symbol;
  final int digits;
  final String keywords;
  final bool onlineSupported;

  const PresetCurrency({
    required this.code,
    required this.name,
    required this.symbol,
    this.digits = 2,
    required this.keywords,
    this.onlineSupported = true,
  });

  bool matches(String q) {
    if (q.isEmpty) return true;
    final lower = q.toLowerCase();
    return code.toLowerCase().contains(lower) ||
        name.toLowerCase().contains(lower) ||
        symbol.toLowerCase().contains(lower) ||
        keywords.toLowerCase().contains(lower) ||
        PinyinSearch.matches(name, q);
  }
}

const List<PresetCurrency> kWorldCurrencyCatalog = [
  // Common Asia-Pacific & Major
  PresetCurrency(code: 'USD', name: '美元', symbol: '\$', keywords: '美国 meiyuan dollar usa'),
  PresetCurrency(code: 'EUR', name: '欧元', symbol: '€', keywords: '欧盟 欧洲 ouyuan euro'),
  PresetCurrency(code: 'JPY', name: '日元', symbol: '¥', digits: 0, keywords: '日本 riyuan yen japan'),
  PresetCurrency(code: 'HKD', name: '港币', symbol: 'HK\$', keywords: '香港 gangbi hongkong'),
  PresetCurrency(code: 'GBP', name: '英镑', symbol: '£', keywords: '英国 yingbang pound uk'),
  PresetCurrency(code: 'CAD', name: '加元', symbol: 'C\$', keywords: '加拿大 jiayuan canada'),
  PresetCurrency(code: 'AUD', name: '澳元', symbol: 'A\$', keywords: '澳大利亚 澳洲 aoyuan australia'),
  PresetCurrency(code: 'SGD', name: '新加坡元', symbol: 'S\$', keywords: '新加坡 新币 xinjiapo singapore'),
  PresetCurrency(code: 'KRW', name: '韩元', symbol: '₩', digits: 0, keywords: '韩国 hanyuan won korea'),
  PresetCurrency(code: 'CHF', name: '瑞士法郎', symbol: 'CHF', keywords: '瑞士 ruishi franc switzerland'),
  PresetCurrency(code: 'NZD', name: '新西兰元', symbol: 'NZ\$', keywords: '新西兰 纽币 xinxilan newzealand'),
  PresetCurrency(code: 'THB', name: '泰铢', symbol: '฿', keywords: '泰国 taizhu baht thailand'),
  PresetCurrency(code: 'MYR', name: '马来西亚林吉特', symbol: 'RM', keywords: '马来 马币 malaysia ringgit'),
  PresetCurrency(code: 'TWD', name: '新台币', symbol: 'NT\$', digits: 0, keywords: '台湾 台币 taiwan', onlineSupported: false),
  PresetCurrency(code: 'MOP', name: '澳门元', symbol: 'MOP\$', keywords: '澳门 葡币 macau', onlineSupported: false),
  PresetCurrency(code: 'PHP', name: '菲律宾比索', symbol: '₱', keywords: '菲律宾 feilvbin peso philippines'),
  PresetCurrency(code: 'IDR', name: '印尼盾', symbol: 'Rp', digits: 0, keywords: '印度尼西亚 印尼 yinni rupiah indonesia'),
  PresetCurrency(code: 'VND', name: '越南盾', symbol: '₫', digits: 0, keywords: '越南 yuenan dong vietnam', onlineSupported: false),
  PresetCurrency(code: 'INR', name: '印度卢比', symbol: '₹', keywords: '印度 yindu rupee india'),
  // Stablecoins & Cryptocurrencies
  PresetCurrency(code: 'USDT', name: '泰达币 (稳定币)', symbol: 'USDT', digits: 2, keywords: '泰达币 稳定币 美元 加密 u usdt tether crypto'),
  PresetCurrency(code: 'USDC', name: 'USD Coin (稳定币)', symbol: 'USDC', digits: 2, keywords: '稳定币 美元 加密 usdc circle crypto'),
  PresetCurrency(code: 'EURC', name: '欧元稳定币', symbol: 'EURC', digits: 2, keywords: '稳定币 欧元 加密 eurc euro crypto'),
  PresetCurrency(code: 'FDUSD', name: 'FDUSD (稳定币)', symbol: 'FDUSD', digits: 2, keywords: '稳定币 美元 加密 币安 fdusd crypto'),
  PresetCurrency(code: 'DAI', name: 'DAI (稳定币)', symbol: 'DAI', digits: 2, keywords: '稳定币 美元 加密 dai maker crypto'),
  PresetCurrency(code: 'BTC', name: '比特币', symbol: '₿', digits: 8, keywords: '比特币 加密 虚拟币 btc bitcoin crypto'),
  PresetCurrency(code: 'ETH', name: '以太坊', symbol: 'Ξ', digits: 6, keywords: '以太坊 以太币 加密 eth ethereum crypto'),
  PresetCurrency(code: 'SOL', name: 'Solana', symbol: 'SOL', digits: 4, keywords: '索拉纳 加密 sol solana crypto'),
  PresetCurrency(code: 'BNB', name: '币安币', symbol: 'BNB', digits: 4, keywords: '币安币 加密 bnb binance crypto'),
  PresetCurrency(code: 'TRX', name: '波场', symbol: 'TRX', digits: 2, keywords: '波场 加密 trx tron crypto'),
  PresetCurrency(code: 'TON', name: 'Toncoin', symbol: 'TON', digits: 4, keywords: '加密 电报 ton toncoin telegram crypto'),
  PresetCurrency(code: 'XRP', name: '瑞波币', symbol: 'XRP', digits: 4, keywords: '瑞波币 加密 xrp ripple crypto'),
  PresetCurrency(code: 'DOGE', name: '狗狗币', symbol: 'DOGE', digits: 2, keywords: '狗狗币 加密 doge dogecoin crypto'),
  // Europe
  PresetCurrency(code: 'SEK', name: '瑞典克朗', symbol: 'kr', keywords: '瑞典 ruidian sweden krona'),
  PresetCurrency(code: 'NOK', name: '挪威克朗', symbol: 'kr', keywords: '挪威 nuowei norway krone'),
  PresetCurrency(code: 'DKK', name: '丹麦克朗', symbol: 'kr', keywords: '丹麦 danmai denmark krone'),
  PresetCurrency(code: 'PLN', name: '波兰兹罗提', symbol: 'zł', keywords: '波兰 bolan poland zloty'),
  PresetCurrency(code: 'CZK', name: '捷克克朗', symbol: 'Kč', keywords: '捷克 jieke czech koruna'),
  PresetCurrency(code: 'HUF', name: '匈牙利福林', symbol: 'Ft', digits: 0, keywords: '匈牙利 xiongyali hungary forint'),
  PresetCurrency(code: 'RON', name: '罗马尼亚列伊', symbol: 'lei', keywords: '罗马尼亚 romania leu'),
  PresetCurrency(code: 'BGN', name: '保加利亚列弗', symbol: 'лв', keywords: '保加利亚 bulgaria lev'),
  PresetCurrency(code: 'ISK', name: '冰岛克朗', symbol: 'kr', digits: 0, keywords: '冰岛 bingdao iceland'),
  PresetCurrency(code: 'TRY', name: '土耳其里拉', symbol: '₺', keywords: '土耳其 tuerqi turkey lira'),
  PresetCurrency(code: 'RUB', name: '俄罗斯卢布', symbol: '₽', keywords: '俄罗斯 eluosi russia ruble', onlineSupported: false),
  PresetCurrency(code: 'UAH', name: '乌克兰格里夫纳', symbol: '₴', keywords: '乌克兰 ukraine', onlineSupported: false),
  // Americas
  PresetCurrency(code: 'MXN', name: '墨西哥比索', symbol: 'MX\$', keywords: '墨西哥 moxige mexico peso'),
  PresetCurrency(code: 'BRL', name: '巴西雷亚尔', symbol: 'R\$', keywords: '巴西 baxi brazil real'),
  PresetCurrency(code: 'ARS', name: '阿根廷比索', symbol: 'AR\$', keywords: '阿根廷 agenting argentina', onlineSupported: false),
  PresetCurrency(code: 'CLP', name: '智利比索', symbol: 'CL\$', digits: 0, keywords: '智利 zhili chile', onlineSupported: false),
  PresetCurrency(code: 'COP', name: '哥伦比亚比索', symbol: 'CO\$', digits: 0, keywords: '哥伦比亚 colombia', onlineSupported: false),
  PresetCurrency(code: 'PEN', name: '秘鲁索尔', symbol: 'S/', keywords: '秘鲁 peru sol', onlineSupported: false),
  // Middle East & Africa
  PresetCurrency(code: 'AED', name: '阿联酋迪拉姆', symbol: 'AED', keywords: '迪拜 阿联酋 dubai uae dirham', onlineSupported: false),
  PresetCurrency(code: 'SAR', name: '沙特里亚尔', symbol: 'SAR', keywords: '沙特 shate saudi riyal', onlineSupported: false),
  PresetCurrency(code: 'ILS', name: '以色列新谢克尔', symbol: '₪', keywords: '以色列 yiselie israel shekel'),
  PresetCurrency(code: 'ZAR', name: '南非兰特', symbol: 'R', keywords: '南非 nanfei south africa rand'),
  PresetCurrency(code: 'EGP', name: '埃及镑', symbol: 'E£', keywords: '埃及 aiji egypt', onlineSupported: false),
  PresetCurrency(code: 'QAR', name: '卡塔尔里亚尔', symbol: 'QR', keywords: '卡塔尔 qatar', onlineSupported: false),
  PresetCurrency(code: 'KWD', name: '科威特第纳尔', symbol: 'KD', digits: 3, keywords: '科威特 kuwait', onlineSupported: false),
  PresetCurrency(code: 'BHD', name: '巴林第纳尔', symbol: 'BD', digits: 3, keywords: '巴林 bahrain', onlineSupported: false),
  // Other Asia
  PresetCurrency(code: 'PKR', name: '巴基斯坦卢比', symbol: '₨', keywords: '巴基斯坦 pakistan', onlineSupported: false),
  PresetCurrency(code: 'BDT', name: '孟加拉塔卡', symbol: '৳', keywords: '孟加拉 bangladesh', onlineSupported: false),
  PresetCurrency(code: 'LKR', name: '斯里兰卡卢比', symbol: 'Rs', keywords: '斯里兰卡 srilanka', onlineSupported: false),
  PresetCurrency(code: 'KZT', name: '哈萨克斯坦坚戈', symbol: '₸', keywords: '哈萨克斯坦 kazakhstan', onlineSupported: false),
  PresetCurrency(code: 'MMK', name: '缅甸元', symbol: 'K', digits: 0, keywords: '缅甸 myanmar', onlineSupported: false),
  PresetCurrency(code: 'KHR', name: '柬埔寨瑞尔', symbol: '៛', digits: 0, keywords: '柬埔寨 cambodia', onlineSupported: false),
  PresetCurrency(code: 'LAK', name: '老挝基普', symbol: '₭', digits: 0, keywords: '老挝 laos', onlineSupported: false),
  PresetCurrency(code: 'MNT', name: '蒙古图格里克', symbol: '₮', digits: 0, keywords: '蒙古 mongolia', onlineSupported: false),
];
