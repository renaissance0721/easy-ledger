/// Lightweight pure-Dart Chinese pinyin / initials search helper.
/// Supports queries like `zs` / `zhaoshang` for 招商银行, `fwq` for 服务器,
/// and `cy` for 餐饮 without adding native plugin dependencies.
class PinyinSearch {
  PinyinSearch._();

  static const Map<String, String> _syllables = {
    '阿': 'a',     '爱': 'ai',     '安': 'an',     '澳': 'ao',     '八': 'ba',     '吧': 'ba',
    '白': 'bai',     '百': 'bai',     '包': 'bao',     '保': 'bao',     '宝': 'bao',     '报': 'bao',
    '北': 'bei',     '备': 'bei',     '本': 'ben',     '比': 'bi',     '币': 'bi',     '必': 'bi',
    '边': 'bian',     '变': 'bian',     '表': 'biao',     '别': 'bie',     '冰': 'bing',     '玻': 'bo',
    '波': 'bo',     '补': 'bu',     '不': 'bu',     '布': 'bu',     '部': 'bu',     '餐': 'can',
    '参': 'can',     '仓': 'cang',     '操': 'cao',     '草': 'cao',     '测': 'ce',     '茶': 'cha',
    '差': 'cha',     '车': 'che',     '成': 'cheng',     '城': 'cheng',     '程': 'cheng',     '充': 'chong',
    '储': 'chu',     '出': 'chu',     '初': 'chu',     '创': 'chuang',     '春': 'chun',     '词': 'ci',
    '次': 'ci',     '从': 'cong',     '促': 'cu',     '存': 'cun',     '大': 'da',     '达': 'da',
    '打': 'da',     '代': 'dai',     '带': 'dai',     '单': 'dan',     '当': 'dang',     '档': 'dang',
    '到': 'dao',     '德': 'de',     '的': 'de',     '等': 'deng',     '低': 'di',     '地': 'di',
    '第': 'di',     '点': 'dian',     '电': 'dian',     '店': 'dian',     '定': 'ding',     '东': 'dong',
    '动': 'dong',     '都': 'dou',     '度': 'du',     '短': 'duan',     '对': 'dui',     '多': 'duo',
    '额': 'e',     '二': 'er',     '发': 'fa',     '法': 'fa',     '饭': 'fan',     '方': 'fang',
    '房': 'fang',     '费': 'fei',     '分': 'fen',     '份': 'fen',     '风': 'feng',     '服': 'fu',
    '福': 'fu',     '付': 'fu',     '负': 'fu',     '附': 'fu',     '改': 'gai',     '概': 'gai',
    '干': 'gan',     '港': 'gang',     '高': 'gao',     '告': 'gao',     '格': 'ge',     '个': 'ge',
    '各': 'ge',     '工': 'gong',     '公': 'gong',     '共': 'gong',     '购': 'gou',     '古': 'gu',
    '股': 'gu',     '固': 'gu',     '关': 'guan',     '管': 'guan',     '光': 'guang',     '广': 'guang',
    '规': 'gui',     '贵': 'gui',     '国': 'guo',     '果': 'guo',     '过': 'guo',     '哈': 'ha',
    '韩': 'han',     '行': 'hang',     '好': 'hao',     '号': 'hao',     '合': 'he',     '和': 'he',
    '荷': 'he',     '黑': 'hei',     '红': 'hong',     '后': 'hou',     '湖': 'hu',     '户': 'hu',
    '花': 'hua',     '华': 'hua',     '划': 'hua',     '话': 'hua',     '怀': 'huai',     '还': 'huan',
    '换': 'huan',     '黄': 'huang',     '回': 'hui',     '汇': 'hui',     '会': 'hui',     '惠': 'hui',
    '活': 'huo',     '火': 'huo',     '伙': 'huo',     '货': 'huo',     '基': 'ji',     '机': 'ji',
    '积': 'ji',     '及': 'ji',     '吉': 'ji',     '级': 'ji',     '极': 'ji',     '集': 'ji',
    '计': 'ji',     '记': 'ji',     '技': 'ji',     '际': 'ji',     '加': 'jia',     '家': 'jia',
    '价': 'jia',     '假': 'jia',     '间': 'jian',     '检': 'jian',     '简': 'jian',     '见': 'jian',
    '建': 'jian',     '健': 'jian',     '将': 'jiang',     '交': 'jiao',     '教': 'jiao',     '较': 'jiao',
    '接': 'jie',     '街': 'jie',     '节': 'jie',     '结': 'jie',     '解': 'jie',     '借': 'jie',
    '今': 'jin',     '金': 'jin',     '进': 'jin',     '近': 'jin',     '京': 'jing',     '经': 'jing',
    '精': 'jing',     '警': 'jing',     '净': 'jing',     '竞': 'jing',     '境': 'jing',     '旧': 'jiu',
    '就': 'jiu',     '居': 'ju',     '局': 'ju',     '举': 'ju',     '具': 'ju',     '据': 'ju',
    '卡': 'ka',     '开': 'kai',     '看': 'kan',     '康': 'kang',     '考': 'kao',     '科': 'ke',
    '可': 'ke',     '克': 'ke',     '客': 'ke',     '课': 'ke',     '空': 'kong',     '口': 'kou',
    '库': 'ku',     '快': 'kuai',     '款': 'kuan',     '况': 'kuang',     '拉': 'la',     '来': 'lai',
    '兰': 'lan',     '老': 'lao',     '乐': 'le',     '类': 'lei',     '理': 'li',     '里': 'li',
    '力': 'li',     '历': 'li',     '立': 'li',     '利': 'li',     '例': 'li',     '连': 'lian',
    '联': 'lian',     '两': 'liang',     '量': 'liang',     '了': 'le',     '列': 'lie',     '临': 'lin',
    '零': 'ling',     '领': 'ling',     '另': 'ling',     '流': 'liu',     '留': 'liu',     '六': 'liu',
    '龙': 'long',     '楼': 'lou',     '录': 'lu',     '旅': 'lv',     '率': 'lv',     '绿': 'lv',
    '伦': 'lun',     '罗': 'luo',     '落': 'luo',     '马': 'ma',     '买': 'mai',     '卖': 'mai',
    '满': 'man',     '毛': 'mao',     '贸': 'mao',     '么': 'me',     '没': 'mei',     '美': 'mei',
    '每': 'mei',     '门': 'men',     '蒙': 'meng',     '米': 'mi',     '免': 'mian',     '面': 'mian',
    '民': 'min',     '名': 'ming',     '明': 'ming',     '模': 'mo',     '末': 'mo',     '墨': 'mo',
    '某': 'mou',     '母': 'mu',     '目': 'mu',     '内': 'nei',     '能': 'neng',     '年': 'nian',
    '纽': 'niu',     '农': 'nong',     '女': 'nv',     '欧': 'ou',     '排': 'pai',     '盘': 'pan',
    '旁': 'pang',     '配': 'pei',     '朋': 'peng',     '批': 'pi',     '片': 'pian',     '票': 'piao',
    '品': 'pin',     '平': 'ping',     '评': 'ping',     '苹': 'ping',     '期': 'qi',     '其': 'qi',
    '企': 'qi',     '起': 'qi',     '气': 'qi',     '器': 'qi',     '汽': 'qi',     '前': 'qian',
    '钱': 'qian',     '强': 'qiang',     '桥': 'qiao',     '切': 'qie',     '亲': 'qin',     '轻': 'qing',
    '清': 'qing',     '情': 'qing',     '请': 'qing',     '区': 'qu',     '取': 'qu',     '去': 'qu',
    '全': 'quan',     '券': 'quan',     '权': 'quan',     '缺': 'que',     '确': 'que',     '热': 're',
    '人': 'ren',     '认': 'ren',     '任': 'ren',     '日': 'ri',     '容': 'rong',     '如': 'ru',
    '软': 'ruan',     '瑞': 'rui',     '若': 'ruo',     '三': 'san',     '沙': 'sha',     '山': 'shan',
    '商': 'shang',     '上': 'shang',     '少': 'shao',     '社': 'she',     '设': 'she',     '申': 'shen',
    '深': 'shen',     '生': 'sheng',     '声': 'sheng',     '省': 'sheng',     '失': 'shi',     '师': 'shi',
    '时': 'shi',     '实': 'shi',     '识': 'shi',     '使': 'shi',     '市': 'shi',     '式': 'shi',
    '事': 'shi',     '试': 'shi',     '视': 'shi',     '收': 'shou',     '手': 'shou',     '首': 'shou',
    '书': 'shu',     '输': 'shu',     '数': 'shu',     '属': 'shu',     '刷': 'shua',     '双': 'shuang',
    '水': 'shui',     '税': 'shui',     '顺': 'shun',     '说': 'shuo',     '司': 'si',     '私': 'si',
    '四': 'si',     '搜': 'sou',     '苏': 'su',     '速': 'su',     '算': 'suan',     '随': 'sui',
    '岁': 'sui',     '所': 'suo',     '他': 'ta',     '台': 'tai',     '太': 'tai',     '态': 'tai',
    '泰': 'tai',     '谈': 'tan',     '套': 'tao',     '特': 'te',     '提': 'ti',     '题': 'ti',
    '体': 'ti',     '天': 'tian',     '添': 'tian',     '条': 'tiao',     '调': 'tiao',     '贴': 'tie',
    '铁': 'tie',     '听': 'ting',     '停': 'ting',     '通': 'tong',     '同': 'tong',     '统': 'tong',
    '头': 'tou',     '投': 'tou',     '图': 'tu',     '团': 'tuan',     '推': 'tui',     '退': 'tui',
    '托': 'tuo',     '外': 'wai',     '完': 'wan',     '万': 'wan',     '网': 'wang',     '往': 'wang',
    '望': 'wang',     '危': 'wei',     '微': 'wei',     '为': 'wei',     '未': 'wei',     '位': 'wei',
    '文': 'wen',     '问': 'wen',     '无': 'wu',     '五': 'wu',     '务': 'wu',     '物': 'wu',
    '西': 'xi',     '吸': 'xi',     '系': 'xi',     '细': 'xi',     '下': 'xia',     '夏': 'xia',
    '先': 'xian',     '现': 'xian',     '限': 'xian',     '线': 'xian',     '相': 'xiang',     '香': 'xiang',
    '详': 'xiang',     '项': 'xiang',     '消': 'xiao',     '小': 'xiao',     '效': 'xiao',     '些': 'xie',
    '写': 'xie',     '谢': 'xie',     '新': 'xin',     '心': 'xin',     '信': 'xin',     '星': 'xing',
    '兴': 'xing',     '修': 'xiu',     '需': 'xu',     '续': 'xu',     '选': 'xuan',     '学': 'xue',
    '雪': 'xue',     '压': 'ya',     '雅': 'ya',     '亚': 'ya',     '严': 'yan',     '研': 'yan',
    '言': 'yan',     '验': 'yan',     '阳': 'yang',     '养': 'yang',     '样': 'yang',     '要': 'yao',
    '药': 'yao',     '也': 'ye',     '业': 'ye',     '夜': 'ye',     '页': 'ye',     '一': 'yi',
    '衣': 'yi',     '医': 'yi',     '已': 'yi',     '以': 'yi',     '亿': 'yi',     '意': 'yi',
    '易': 'yi',     '益': 'yi',     '银': 'yin',     '英': 'ying',     '营': 'ying',     '影': 'ying',
    '映': 'ying',     '硬': 'ying',     '用': 'yong',     '优': 'you',     '游': 'you',     '友': 'you',
    '有': 'you',     '又': 'you',     '右': 'you',     '于': 'yu',     '余': 'yu',     '鱼': 'yu',
    '与': 'yu',     '语': 'yu',     '预': 'yu',     '域': 'yu',     '元': 'yuan',     '员': 'yuan',
    '原': 'yuan',     '远': 'yuan',     '院': 'yuan',     '月': 'yue',     '越': 'yue',     '云': 'yun',
    '运': 'yun',     '杂': 'za',     '再': 'zai',     '在': 'zai',     '早': 'zao',     '则': 'ze',
    '增': 'zeng',     '赠': 'zeng',     '扎': 'zha',     '粘': 'zhan',     '站': 'zhan',     '张': 'zhang',
    '账': 'zhang',     '招': 'zhao',     '找': 'zhao',     '照': 'zhao',     '折': 'zhe',     '这': 'zhe',
    '真': 'zhen',     '整': 'zheng',     '证': 'zheng',     '政': 'zheng',     '支': 'zhi',     '知': 'zhi',
    '值': 'zhi',     '职': 'zhi',     '只': 'zhi',     '纸': 'zhi',     '指': 'zhi',     '制': 'zhi',
    '质': 'zhi',     '中': 'zhong',     '终': 'zhong',     '种': 'zhong',     '重': 'zhong',     '周': 'zhou',
    '主': 'zhu',     '助': 'zhu',     '住': 'zhu',     '注': 'zhu',     '专': 'zhuan',     '转': 'zhuan',
    '装': 'zhuang',     '状': 'zhuang',     '准': 'zhun',     '资': 'zi',     '子': 'zi',     '字': 'zi',
    '自': 'zi',     '综': 'zong',     '总': 'zong',     '走': 'zou',     '租': 'zu',     '组': 'zu',
    '最': 'zui',     '左': 'zuo',     '作': 'zuo',     '座': 'zuo',     '讯': 'xun',     '饮': 'yin',
    '食': 'shi',     '牌': 'pai',     '宿': 'su',     '娱': 'yu',     '疗': 'liao',     '育': 'yu',
    '码': 'ma',     '订': 'ding',     '阅': 'yue',     '士': 'shi',     '兵': 'bing',     '陆': 'lu',
    '军': 'jun',     '海': 'hai',     '猫': 'mao',     '淘': 'tao',     '拼': 'pin',     '抖': 'dou',
    '音': 'yin',     '博': 'bo',     '频': 'pin',     '油': 'you',     '险': 'xian',     '煤': 'mei',
    '暖': 'nuan',     '宽': 'kuan',     '礼': 'li',     '入': 'ru',     '蓄': 'xu',     '息': 'xi',
    '菲': 'fei',     '律': 'lv',     '宾': 'bin',     '印': 'yin',     '尼': 'ni',     '南': 'nan',
    '土': 'tu',     '耳': 'er',     '俄': 'e',     '斯': 'si',     '哥': 'ge',     '巴': 'ba',
    '根': 'gen',     '廷': 'ting',     '智': 'zhi',     '埃': 'ai',     '非': 'fei',     '捷': 'jie',
    '匈': 'xiong',     '牙': 'ya',     '岛': 'dao',     '挪': 'nuo',     '威': 'wei',     '丹': 'dan',
    '麦': 'mai',     '葡': 'pu',     '萄': 'tao',     '希': 'xi',     '腊': 'la',     '奥': 'ao',
    '售': 'shou',     '诉': 'su',     '议': 'yi',     '反': 'fan',     '馈': 'kui',     '版': 'ban',
    '隐': 'yin',     '策': 'ce',     '协': 'xie',     '帮': 'bang',     '置': 'zhi',     '醒': 'xing',
    '恢': 'hui',     '复': 'fu',     '步': 'bu',     '导': 'dao',     '编': 'bian',     '辑': 'ji',
    '删': 'shan',     '除': 'chu',     '返': 'fan',     '暂': 'zan',     '择': 'ze',     '索': 'suo',
    '昵': 'ni',     '称': 'cheng',     '标': 'biao',     '颜': 'yan',     '色': 'se',     '习': 'xi',
    '待': 'dai',     '扣': 'kou',     '端': 'duan',     '迁': 'qian',     '移': 'yi',
  };

  static String fullPinyin(String text) {
    final out = StringBuffer();
    for (final rune in text.runes) {
      final ch = String.fromCharCode(rune);
      final lower = ch.toLowerCase();
      if (RegExp(r'^[a-z0-9]$').hasMatch(lower)) {
        out.write(lower);
      } else {
        final py = _syllables[ch];
        if (py != null) out.write(py);
      }
    }
    return out.toString();
  }

  static String initials(String text) {
    final out = StringBuffer();
    for (final rune in text.runes) {
      final ch = String.fromCharCode(rune);
      final lower = ch.toLowerCase();
      if (RegExp(r'^[a-z0-9]$').hasMatch(lower)) {
        out.write(lower);
      } else {
        final py = _syllables[ch];
        if (py != null && py.isNotEmpty) out.write(py[0]);
      }
    }
    return out.toString();
  }

  static bool matches(String text, String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return true;
    final lower = text.toLowerCase();
    if (lower.contains(q)) return true;
    if (fullPinyin(text).contains(q)) return true;
    if (initials(text).contains(q)) return true;
    // Token-level match: supports multi-word queries separated by spaces.
    final parts = q.split(RegExp(r'\s+')).where((e) => e.isNotEmpty).toList();
    if (parts.length > 1) {
      return parts.every(
        (p) =>
            lower.contains(p) ||
            fullPinyin(text).contains(p) ||
            initials(text).contains(p),
      );
    }
    return false;
  }
}
